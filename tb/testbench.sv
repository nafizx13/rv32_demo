//------------------------------------------------------------------------------
// Block       : testbench
// Description :
//   Self-checking testbench for rv32_top. It reads the same program.hex as the
//   CPU, works out the correct result of every instruction with a reference
//   model, and compares it with the CPU.
//
//   The CPU reports every finished instruction on its retire port. The testbench
//   checks an instruction when retire_valid = 1, so it does not matter how many
//   cycles an instruction takes.
//   Checkers for every finished instruction:
//     1. Which one   : PC, PC is a multiple of 4, instruction, trap
//     2. Register    : write enable, register number and value
//     3. Store       : write enable, address and value
//     4. Next PC     : every branch, jump, trap and mret
//     5. After the clock edge: all 32 registers
//   In a cycle without a finished instruction: the CPU reports nothing
//   Checkers outside the program:
//     6. Reset       : PC and all registers are 0
//     7. End         : the whole data memory
//     8. Time        : the CPU does not stop, and the program ends
//   At the end it also reports which instructions the program used. Only used
//   instructions are tested.
//
//   It stops at the first cycle with an error, because everything after that
//   would be wrong too. A program must end with a jump to itself (0000006f).
//   Waveforms go to dump.vcd for EPWave.
//
//   Interrupts: a program raises them itself, with a store to address FFC (hex):
//     bits 2:0 = new values of irq_external, irq_timer, irq_software
//     bits 15:8 = clock cycles to wait before the change
//   The model can't know in which cycle the CPU takes an interrupt. So the CPU reports
//   it, and the testbench checks that it was allowed at that moment, and that the CPU
//   never ignores an interrupt for more than IRQ_WINDOW cycles.
//
//   Option +official, for the tests in official_tests/: data.hex is loaded into the
//   data memory, and x3 must be 1 at the end. These tests check their own results,
//   so they also find a mistake that the CPU and the model have in common.
//------------------------------------------------------------------------------
`timescale 1ns/1ps
module testbench;

  localparam MAX_CYCLES = 40000; // Stop a program that never ends
  localparam MAX_WAIT   = 100;   // Stop if no instruction finishes for this many cycles
  localparam MAX_PRINT  = 500;   // Print only this many instructions
  localparam MCYCLE_TOL = 12;    // mcycle is read before the instruction finishes. It may be
                                 // this many cycles away from the count of the testbench

  localparam IRQ_WINDOW = 12;    // An instruction reads the interrupts at most this many
                                 // cycles before it finishes
  localparam IRQ_DEVICE = 32'hFFC; // A store to this address changes the interrupt inputs

  // --------------------------------------------------------------------------
  // CPU
  // --------------------------------------------------------------------------
  logic        clk;
  logic        rst_n;
  logic [31:0] pc;
  logic        trap;
  logic        irq_external;
  logic        irq_timer;
  logic        irq_software;
  logic        retire_valid;
  logic [31:0] retire_pc;
  logic [31:0] retire_instr;
  logic [31:0] retire_next_pc;
  logic        retire_trap;
  logic        retire_irq;
  logic [3:0]  retire_cause;
  logic        retire_reg_write;
  logic [4:0]  retire_rd;
  logic [31:0] retire_rd_data;
  logic        retire_mem_write;
  logic [31:0] retire_mem_addr;
  logic [31:0] retire_mem_data;

  rv32_top # (
    .INIT_FILE ( "program.hex" )
  ) dut (
    .clk              ( clk              ),
    .rst_n            ( rst_n            ),
    .irq_external     ( irq_external     ),
    .irq_timer        ( irq_timer        ),
    .irq_software     ( irq_software     ),
    .pc               ( pc               ),
    .trap             ( trap             ),
    .retire_valid     ( retire_valid     ),
    .retire_pc        ( retire_pc        ),
    .retire_instr     ( retire_instr     ),
    .retire_next_pc   ( retire_next_pc   ),
    .retire_trap      ( retire_trap      ),
    .retire_irq       ( retire_irq       ),
    .retire_cause     ( retire_cause     ),
    .retire_reg_write ( retire_reg_write ),
    .retire_rd        ( retire_rd        ),
    .retire_rd_data   ( retire_rd_data   ),
    .retire_mem_write ( retire_mem_write ),
    .retire_mem_addr  ( retire_mem_addr  ),
    .retire_mem_data  ( retire_mem_data  )
  );

  initial clk = 1'b0;
  always #5 clk = ~clk;

  // --------------------------------------------------------------------------
  // Reference model: written from the RISC-V spec, not from the RTL
  // --------------------------------------------------------------------------
  logic [31:0] m_prog [0:1023]; // The program, from program.hex
  logic [31:0] m_x    [0:31];   // Registers
  logic [7:0]  m_mem  [0:4095]; // Data memory, one byte per address
  logic [31:0] m_pc;
  logic [31:0] m_csr  [0:4095]; // Written value of every CSR, except the counters
  logic [63:0] m_instret;       // Finished instructions
  logic signed [63:0] m_cycle_base; // mcycle = m_cycle_base + cycles since m_cycle_start
  integer      m_cycle_start;

  // Expected result of the current instruction
  logic [31:0] e_pc;
  logic [31:0] e_instr;
  logic        e_illegal;
  logic        e_reg_write;
  logic [4:0]  e_rd;
  logic [31:0] e_rd_value;
  logic        e_mem_write;
  logic [31:0] e_mem_addr;
  logic [31:0] e_mem_value;     // Only the bytes that are stored
  integer      e_mem_size;      // 1, 2 or 4 bytes
  logic        e_misaligned;
  logic        e_trap;          // Causes a trap, so it changes nothing else
  logic [31:0] e_cause;         // For mcause
  logic [31:0] e_tval;          // For mtval
  logic        e_mret;
  logic        e_wfi;
  logic        e_irq;           // The CPU has taken an interrupt instead of the instruction
  logic        e_jump;          // The CPU must jump
  logic [31:0] e_next_pc;
  logic        e_csr;           // CSR instruction
  logic        e_csr_write;     // It also writes the CSR
  logic [11:0] e_csr_addr;
  logic [31:0] e_csr_value;     // New value
  string       e_name;          // Instruction name, for messages

  localparam MCYCLE = 12'hB00, MCYCLEH = 12'hB80, MINSTRET = 12'hB02, MINSTRETH = 12'hB82;

  // Does the CSR exist? Machine mode only
  function csr_exists(input logic [11:0] adr);
    case (adr)
      12'h300, 12'h301, 12'h304, 12'h305, 12'h310, 12'h340, 12'h341, 12'h342, 12'h343, 12'h344,
      MCYCLE, MCYCLEH, MINSTRET, MINSTRETH,
      12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hF15: csr_exists = 1'b1;
      default: csr_exists = (adr >= 12'hB03 && adr <= 12'hB1F) || (adr >= 12'hB83 && adr <= 12'hB9F)
                         || (adr >= 12'h323 && adr <= 12'h33F);
    endcase
  endfunction

  // Interrupt inputs in the last IRQ_WINDOW cycles, as bits of mip
  logic [2:0]  irq_history [0:IRQ_WINDOW-1];
  logic [31:0] irq_ever;        // 1 in at least one of these cycles
  logic [31:0] irq_always;      // 1 in all of them

  function [31:0] mip_bits(input logic [2:0] lines); // external, timer, software
    mip_bits = {20'd0, lines[2], 3'd0, lines[1], 3'd0, lines[0], 3'd0};
  endfunction

  // mcycle as the testbench counts it, for the instruction that finishes now
  function [63:0] cycle_count(input integer offset);
    cycle_count = m_cycle_base + cycle - m_cycle_start + offset;
  endfunction

  // Value that a program reads. Some bits can't be written
  function [31:0] csr_value(input logic [11:0] adr);
    case (adr)
      12'h300:   csr_value = (m_csr[adr] & 32'h0000_0088) | 32'h0000_1800; // mstatus: MPP is always 3
      12'h301:   csr_value = 32'h4000_1100;                                // misa: RV32IM
      12'h304:   csr_value = m_csr[adr] & 32'h0000_0888;                   // mie
      12'h305:   csr_value = m_csr[adr] & 32'hFFFF_FFFC;                   // mtvec: direct mode only
      12'h341:   csr_value = m_csr[adr] & 32'hFFFF_FFFC;                   // mepc
      12'h340, 12'h342, 12'h343: csr_value = m_csr[adr];                   // mscratch, mcause, mtval
      MINSTRET:  csr_value = m_instret[31:0];
      MINSTRETH: csr_value = m_instret[63:32];
      // The model does not know how long the CPU takes, so it uses the value of the CPU.
      // check_instruction looks if it is possible. The same for the interrupt inputs in mip
      MCYCLE, MCYCLEH, 12'h344: csr_value = retire_rd_data;
      default:   csr_value = 32'd0;
    endcase
  endfunction

  task model_predict;
    logic        [31:0] w;
    logic        [31:0] a;      // rs1
    logic        [31:0] b;      // rs2
    logic signed [31:0] sa;
    logic signed [31:0] sb;
    logic        [31:0] imm_i;
    logic        [31:0] imm_s;
    logic        [31:0] imm_b;
    logic        [31:0] imm_u;
    logic        [31:0] imm_j;
    logic signed [31:0] simm_i;
    logic        [31:0] adr;
    logic        [31:0] value;
    logic signed [63:0] sa64;   // rs1 with 64 bits, signed
    logic signed [63:0] sb64;
    logic        [63:0] ua64;   // rs1 with 64 bits, unsigned
    logic        [63:0] ub64;
    logic        [63:0] product;
    logic signed [31:0] quotient;
    logic signed [31:0] remainder;
    begin
      w      = m_prog[m_pc[11:2]];
      a      = m_x[w[19:15]];
      b      = m_x[w[24:20]];
      sa     = a;
      sb     = b;
      imm_i  = {{20{w[31]}}, w[31:20]};
      imm_s  = {{20{w[31]}}, w[31:25], w[11:7]};
      imm_b  = {{19{w[31]}}, w[31], w[7], w[30:25], w[11:8], 1'b0};
      imm_u  = {w[31:12], 12'd0};
      imm_j  = {{11{w[31]}}, w[31], w[19:12], w[20], w[30:21], 1'b0};
      simm_i = imm_i;
      sa64   = sa;
      sb64   = sb;
      ua64   = {32'd0, a};
      ub64   = {32'd0, b};

      // Default: an illegal instruction, which changes nothing
      e_name       = "illegal";
      e_pc         = m_pc;
      e_instr      = w;
      e_illegal    = 1'b0;
      e_reg_write  = 1'b0;
      e_rd         = w[11:7];
      e_rd_value   = 32'd0;
      e_mem_write  = 1'b0;
      e_mem_addr   = 32'd0;
      e_mem_value  = 32'd0;
      e_mem_size   = 4;
      e_misaligned = 1'b0;
      e_trap       = 1'b0;
      e_cause      = 32'd0;
      e_tval       = 32'd0;
      e_mret       = 1'b0;
      e_wfi        = 1'b0;
      e_irq        = 1'b0;
      e_csr        = 1'b0;
      e_csr_write  = 1'b0;
      e_csr_addr   = w[31:20];
      e_csr_value  = 32'd0;
      e_next_pc    = m_pc + 32'd4;

      casez (w)
        // Register arithmetic
        32'b0000000_?????_?????_000_?????_0110011: begin e_name = "add";  e_reg_write = 1; e_rd_value = a + b;            end
        32'b0100000_?????_?????_000_?????_0110011: begin e_name = "sub";  e_reg_write = 1; e_rd_value = a - b;            end
        32'b0000000_?????_?????_001_?????_0110011: begin e_name = "sll";  e_reg_write = 1; e_rd_value = a << b[4:0];      end
        32'b0000000_?????_?????_010_?????_0110011: begin e_name = "slt";  e_reg_write = 1; e_rd_value = (sa < sb);        end
        32'b0000000_?????_?????_011_?????_0110011: begin e_name = "sltu"; e_reg_write = 1; e_rd_value = (a < b);          end
        32'b0000000_?????_?????_100_?????_0110011: begin e_name = "xor";  e_reg_write = 1; e_rd_value = a ^ b;            end
        32'b0000000_?????_?????_101_?????_0110011: begin e_name = "srl";  e_reg_write = 1; e_rd_value = a >> b[4:0];      end
        32'b0100000_?????_?????_101_?????_0110011: begin e_name = "sra";  e_reg_write = 1; value = sa >>> b[4:0]; e_rd_value = value; end
        32'b0000000_?????_?????_110_?????_0110011: begin e_name = "or";   e_reg_write = 1; e_rd_value = a | b;            end
        32'b0000000_?????_?????_111_?????_0110011: begin e_name = "and";  e_reg_write = 1; e_rd_value = a & b;            end

        // Multiply. A product modulo 2^64 is the same for signed and unsigned 64-bit numbers
        32'b0000001_?????_?????_000_?????_0110011: begin e_name = "mul";    e_reg_write = 1; product = ua64 * ub64; e_rd_value = product[31:0];  end
        32'b0000001_?????_?????_001_?????_0110011: begin e_name = "mulh";   e_reg_write = 1; product = sa64 * sb64; e_rd_value = product[63:32]; end
        32'b0000001_?????_?????_010_?????_0110011: begin e_name = "mulhsu"; e_reg_write = 1; product = sa64 * ub64; e_rd_value = product[63:32]; end
        32'b0000001_?????_?????_011_?????_0110011: begin e_name = "mulhu";  e_reg_write = 1; product = ua64 * ub64; e_rd_value = product[63:32]; end

        // Divide. Two results are fixed by the spec: division by 0, and -2^31 / -1
        32'b0000001_?????_?????_100_?????_0110011: begin
          e_name = "div";  e_reg_write = 1;
          if (b == 32'd0)                                          quotient = -1;
          else if (a == 32'h8000_0000 && b == 32'hFFFF_FFFF)       quotient = a;
          else                                                     quotient = sa / sb;
          e_rd_value = quotient;
        end
        32'b0000001_?????_?????_110_?????_0110011: begin
          e_name = "rem";  e_reg_write = 1;
          if (b == 32'd0)                                          remainder = a;
          else if (a == 32'h8000_0000 && b == 32'hFFFF_FFFF)       remainder = 0;
          else                                                     remainder = sa % sb;
          e_rd_value = remainder;
        end
        32'b0000001_?????_?????_101_?????_0110011: begin e_name = "divu"; e_reg_write = 1; e_rd_value = (b == 0) ? 32'hFFFF_FFFF : a / b; end
        32'b0000001_?????_?????_111_?????_0110011: begin e_name = "remu"; e_reg_write = 1; e_rd_value = (b == 0) ? a : a % b;             end

        // Immediate arithmetic
        32'b????????????_?????_000_?????_0010011:  begin e_name = "addi";  e_reg_write = 1; e_rd_value = a + imm_i;       end
        32'b????????????_?????_010_?????_0010011:  begin e_name = "slti";  e_reg_write = 1; e_rd_value = (sa < simm_i);   end
        32'b????????????_?????_011_?????_0010011:  begin e_name = "sltiu"; e_reg_write = 1; e_rd_value = (a < imm_i);     end
        32'b????????????_?????_100_?????_0010011:  begin e_name = "xori";  e_reg_write = 1; e_rd_value = a ^ imm_i;       end
        32'b????????????_?????_110_?????_0010011:  begin e_name = "ori";   e_reg_write = 1; e_rd_value = a | imm_i;       end
        32'b????????????_?????_111_?????_0010011:  begin e_name = "andi";  e_reg_write = 1; e_rd_value = a & imm_i;       end
        32'b0000000_?????_?????_001_?????_0010011: begin e_name = "slli";  e_reg_write = 1; e_rd_value = a << w[24:20];   end
        32'b0000000_?????_?????_101_?????_0010011: begin e_name = "srli";  e_reg_write = 1; e_rd_value = a >> w[24:20];   end
        32'b0100000_?????_?????_101_?????_0010011: begin e_name = "srai";  e_reg_write = 1; value = sa >>> w[24:20]; e_rd_value = value; end

        // Upper immediates
        32'b????????????????????_?????_0110111:    begin e_name = "lui";   e_reg_write = 1; e_rd_value = imm_u;           end
        32'b????????????????????_?????_0010111:    begin e_name = "auipc"; e_reg_write = 1; e_rd_value = m_pc + imm_u;    end

        // Jumps: rd gets the return address
        32'b????????????????????_?????_1101111: begin
          e_name = "jal";  e_reg_write = 1; e_rd_value = m_pc + 4; e_next_pc = m_pc + imm_j;
        end
        32'b????????????_?????_000_?????_1100111: begin
          e_name = "jalr"; e_reg_write = 1; e_rd_value = m_pc + 4; e_next_pc = (a + imm_i) & 32'hFFFF_FFFE;
        end

        // Branches
        32'b???????_?????_?????_000_?????_1100011: begin e_name = "beq";  if (a == b)   e_next_pc = m_pc + imm_b; end
        32'b???????_?????_?????_001_?????_1100011: begin e_name = "bne";  if (a != b)   e_next_pc = m_pc + imm_b; end
        32'b???????_?????_?????_100_?????_1100011: begin e_name = "blt";  if (sa < sb)  e_next_pc = m_pc + imm_b; end
        32'b???????_?????_?????_101_?????_1100011: begin e_name = "bge";  if (sa >= sb) e_next_pc = m_pc + imm_b; end
        32'b???????_?????_?????_110_?????_1100011: begin e_name = "bltu"; if (a < b)    e_next_pc = m_pc + imm_b; end
        32'b???????_?????_?????_111_?????_1100011: begin e_name = "bgeu"; if (a >= b)   e_next_pc = m_pc + imm_b; end

        // Loads
        32'b????????????_?????_000_?????_0000011: begin e_name = "lb";  e_reg_write = 1; e_mem_size = 1; end
        32'b????????????_?????_001_?????_0000011: begin e_name = "lh";  e_reg_write = 1; e_mem_size = 2; end
        32'b????????????_?????_010_?????_0000011: begin e_name = "lw";  e_reg_write = 1; e_mem_size = 4; end
        32'b????????????_?????_100_?????_0000011: begin e_name = "lbu"; e_reg_write = 1; e_mem_size = 1; end
        32'b????????????_?????_101_?????_0000011: begin e_name = "lhu"; e_reg_write = 1; e_mem_size = 2; end

        // Stores
        32'b???????_?????_?????_000_?????_0100011: begin e_name = "sb"; e_mem_write = 1; e_mem_size = 1; e_mem_value = {24'd0, b[7:0]};  end
        32'b???????_?????_?????_001_?????_0100011: begin e_name = "sh"; e_mem_write = 1; e_mem_size = 2; e_mem_value = {16'd0, b[15:0]}; end
        32'b???????_?????_?????_010_?????_0100011: begin e_name = "sw"; e_mem_write = 1; e_mem_size = 4; e_mem_value = b;                end

        // fence and fence.i do nothing in this CPU
        32'b????????????_?????_00?_?????_0001111: e_name = "fence";

        // CSR instructions
        32'b????????????_?????_001_?????_1110011: begin e_name = "csrrw";  e_csr = 1; end
        32'b????????????_?????_010_?????_1110011: begin e_name = "csrrs";  e_csr = 1; end
        32'b????????????_?????_011_?????_1110011: begin e_name = "csrrc";  e_csr = 1; end
        32'b????????????_?????_101_?????_1110011: begin e_name = "csrrwi"; e_csr = 1; a = {27'd0, w[19:15]}; end
        32'b????????????_?????_110_?????_1110011: begin e_name = "csrrsi"; e_csr = 1; a = {27'd0, w[19:15]}; end
        32'b????????????_?????_111_?????_1110011: begin e_name = "csrrci"; e_csr = 1; a = {27'd0, w[19:15]}; end

        // Traps on purpose, and the way back
        32'h0000_0073: begin e_name = "ecall";  e_trap = 1; e_cause = 32'd11; end
        32'h0010_0073: begin e_name = "ebreak"; e_trap = 1; e_cause = 32'd3;  end
        32'h3020_0073: begin e_name = "mret";   e_mret = 1; e_next_pc = csr_value(12'h341); end
        32'h1050_0073: begin e_name = "wfi";    e_wfi = 1;  end

        default: e_illegal = 1'b1;
      endcase

      // CSR instructions: rd gets the old value. Set and clear with rs1 = 0 do not write.
      // Illegal: the CSR does not exist, or a write to a read-only one (address C00 to FFF)
      if (e_csr) begin
        e_csr_write = (w[13:12] == 2'b01) || (w[19:15] != 5'd0);
        if (!csr_exists(e_csr_addr) || (e_csr_write && e_csr_addr[11:10] == 2'b11)) begin
          e_name      = "illegal";
          e_illegal   = 1'b1;
          e_csr       = 1'b0;
          e_csr_write = 1'b0;
        end
        else begin
          e_reg_write = 1'b1;
          e_rd_value  = csr_value(e_csr_addr);
          case (w[13:12])
            2'b01:   e_csr_value = a;
            2'b10:   e_csr_value = e_rd_value | a;
            default: e_csr_value = e_rd_value & ~a;
          endcase
        end
      end

      // Loads: read the bytes one by one, lowest address first
      if (w[6:0] == 7'b0000011 && !e_illegal) begin
        adr   = a + imm_i;
        value = {m_mem[(adr + 3) & 32'hFFF], m_mem[(adr + 2) & 32'hFFF],
                 m_mem[(adr + 1) & 32'hFFF], m_mem[adr & 32'hFFF]};
        if (e_mem_size == 1) value = w[14] ? {24'd0, value[7:0]}  : {{24{value[7]}},  value[7:0]};
        if (e_mem_size == 2) value = w[14] ? {16'd0, value[15:0]} : {{16{value[15]}}, value[15:0]};
        e_rd_value   = value;
        e_misaligned = (adr % e_mem_size) != 0;
      end

      if (e_mem_write) begin
        e_mem_addr   = a + imm_s;
        e_misaligned = (e_mem_addr % e_mem_size) != 0;
      end

      // Does it jump? For the log and the coverage report
      e_jump = 1'b0;
      if (!e_illegal && (w[6:0] == 7'b1101111 || w[6:0] == 7'b1100111)) e_jump = 1'b1;  // jal, jalr
      if (!e_illegal && w[6:0] == 7'b1100011)                                           // Branches
        case (w[14:12])
          3'b000:  e_jump = (a == b);
          3'b001:  e_jump = (a != b);
          3'b100:  e_jump = (sa < sb);
          3'b101:  e_jump = (sa >= sb);
          3'b110:  e_jump = (a < b);
          default: e_jump = (a >= b);
        endcase

      // Traps: the instruction changes nothing, and the program goes on at mtvec
      if (e_illegal) begin
        e_trap = 1'b1;  e_cause = 32'd2;
      end
      if (e_misaligned) begin
        e_trap = 1'b1;  e_cause = e_mem_write ? 32'd6 : 32'd4;  e_tval = e_mem_write ? e_mem_addr : adr;
      end
      if (e_jump && e_next_pc[1:0] != 2'b00) begin
        e_trap = 1'b1;  e_cause = 32'd0;  e_tval = e_next_pc;
      end
      // Interrupt: the instruction is not executed at all. check_instruction looks if the
      // CPU was allowed to take it
      if (retire_irq === 1'b1) begin
        e_irq       = 1'b1;  e_trap = 1'b1;  e_cause = {1'b1, 27'd0, retire_cause};  e_tval = 32'd0;
        e_csr       = 1'b0;  e_mret = 1'b0;  e_wfi   = 1'b0;
        e_csr_write = 1'b0;
      end
      if (e_trap) begin
        e_reg_write = 1'b0;
        e_mem_write = 1'b0;
        e_jump      = 1'b0;
        e_next_pc   = csr_value(12'h305);
      end
    end
  endtask

  // Move the model to the next instruction
  task model_update;
    integer k;
    begin
      if (e_reg_write && e_rd != 5'd0) m_x[e_rd] = e_rd_value;
      if (e_mem_write)
        for (k = 0; k < e_mem_size; k = k + 1)
          m_mem[(e_mem_addr + k) & 32'hFFF] = e_mem_value[8*k +: 8];
      // An instruction that writes minstret or minstreth does not count itself
      if (!e_trap && !(e_csr_write && (e_csr_addr == MINSTRET || e_csr_addr == MINSTRETH)))
        m_instret = m_instret + 64'd1;
      if (e_trap) begin
        m_csr[12'h341] = m_pc;
        m_csr[12'h342] = e_cause;
        m_csr[12'h343] = e_tval;
        m_csr[12'h300] = m_csr[12'h300][3] ? 32'h80 : 32'h0;  // MPIE = MIE, MIE = 0
      end
      if (e_mret) m_csr[12'h300] = m_csr[12'h300][7] ? 32'h88 : 32'h80; // MIE = MPIE, MPIE = 1
      if (e_csr_write)
        case (e_csr_addr)
          MINSTRET:        m_instret[31:0]  = e_csr_value;
          MINSTRETH:       m_instret[63:32] = e_csr_value;
          MCYCLE, MCYCLEH: begin
            m_cycle_base  = cycle_count(0);
            m_cycle_start = cycle;
            if (e_csr_addr == MCYCLE) m_cycle_base[31:0]  = e_csr_value;
            else                      m_cycle_base[63:32] = e_csr_value;
          end
          default:         m_csr[e_csr_addr] = e_csr_value;
        endcase
      m_pc = e_next_pc;
    end
  endtask

  // --------------------------------------------------------------------------
  // Checkers
  // --------------------------------------------------------------------------
  integer checks;
  integer errors;

  // === also catches x and z, which == does not
  task check(input string what, input logic [31:0] actual, input logic [31:0] expected);
    begin
      checks = checks + 1;
      if (actual !== expected) begin
        errors = errors + 1;
        $display("  ERROR: %s is %08x, expected %08x", what, actual, expected);
      end
    end
  endtask

  // Interrupts that can be taken now: mstatus.MIE = 1, and enabled in mie
  function [31:0] irq_enabled(input integer unused);
    irq_enabled = (csr_value(12'h300) & 32'h8) != 0 ? csr_value(12'h304) : 32'd0;
  endfunction

  // The interrupt that wins: external, then software, then timer. 0 if there is none
  function [31:0] irq_winner(input logic [31:0] waiting);
    irq_winner = waiting[11] ? 32'd11 : waiting[3] ? 32'd3 : waiting[7] ? 32'd7 : 32'd0;
  endfunction

  task check_interrupt;
    logic [31:0] ever;
    logic [31:0] always_1;
    begin
      ever     = irq_ever   & irq_enabled(0);
      always_1 = irq_always & irq_enabled(0);
      if (e_irq) begin
        check("interrupt was waiting and enabled", {31'd0, ever[e_cause[4:0]]}, 32'd1);
        // One that wins over it must not have been there all the time
        check("interrupt has the right order",
              {31'd0, irq_winner(always_1 | (32'd1 << e_cause[4:0])) == {28'd0, e_cause[3:0]}}, 32'd1);
      end
      else if (!e_wfi)
        check("interrupt that was ignored", irq_winner(always_1), 32'd0);
      else // wfi goes on when an interrupt is enabled in mie. mstatus.MIE does not matter
        check("wfi has a reason to go on", {31'd0, (irq_ever & csr_value(12'h304)) != 0}, 32'd1);
      if (e_csr && e_csr_addr == 12'h344)
        check("mip shows the interrupt inputs",
              {31'd0, (retire_rd_data & ~irq_ever) == 0 && (~retire_rd_data & irq_always) == 0}, 32'd1);
    end
  endtask

  // Checks before the clock edge that finishes the instruction
  task check_instruction;
    logic [31:0] mask;
    begin
      // 1. Which instruction
      check("PC",                    retire_pc,                      m_pc);
      check("PC lowest 2 bits",      {30'd0, retire_pc[1:0]},        32'd0);
      check("instruction",           retire_instr,                   e_instr);
      check("trap",                  {31'd0, retire_trap},           {31'd0, e_trap});
      if (e_trap)
        check("cause of the trap",   {28'd0, retire_cause},          {28'd0, e_cause[3:0]});
      check_interrupt;

      // 2. Register write
      check("register write enable", {31'd0, retire_reg_write},      {31'd0, e_reg_write});
      if (e_reg_write) begin
        check("register number",     {27'd0, retire_rd},             {27'd0, e_rd});
        check("register value",      retire_rd_data,                 e_rd_value);
      end

      // mcycle: the model uses the value of the CPU, so it must be close to the cycles
      // that the testbench has counted
      if (e_csr && e_csr_addr == MCYCLE)
        check("mcycle is close", {31'd0, retire_rd_data - cycle_count(-MCYCLE_TOL) <= 32'd2 * MCYCLE_TOL}, 32'd1);
      if (e_csr && e_csr_addr == MCYCLEH)
        check("mcycleh is close", {31'd0, retire_rd_data === (cycle_count(-MCYCLE_TOL) >> 32)
                                       || retire_rd_data === (cycle_count(MCYCLE_TOL) >> 32)}, 32'd1);

      // 3. Store
      check("memory write enable",   {31'd0, retire_mem_write},      {31'd0, e_mem_write});
      if (e_mem_write) begin
        mask = (e_mem_size == 1) ? 32'h0000_00FF : (e_mem_size == 2) ? 32'h0000_FFFF : 32'hFFFF_FFFF;
        check("store address",       retire_mem_addr,                e_mem_addr);
        check("store value",         retire_mem_data & mask,         e_mem_value);
      end

      // 4. Next PC: every branch, jump, trap and mret
      check("next PC",               retire_next_pc,                 e_next_pc);
    end
  endtask

  // No instruction finishes in this cycle, so the CPU must not report anything
  task check_empty;
    begin
      check("retire_valid without an instruction", {31'd0, retire_valid},     32'd0);
      check("trap without an instruction",         {31'd0, retire_trap},      32'd0);
      check("interrupt without an instruction",    {31'd0, retire_irq},       32'd0);
      check("register write without instruction",  {31'd0, retire_reg_write}, 32'd0);
      check("store without an instruction",        {31'd0, retire_mem_write}, 32'd0);
    end
  endtask

  // One word of the CPU's data memory
  function [31:0] dut_mem_word(input integer k);
    dut_mem_word = {dut.u_dmem.gen_byte[3].u_ram.mem[k], dut.u_dmem.gen_byte[2].u_ram.mem[k],
                    dut.u_dmem.gen_byte[1].u_ram.mem[k], dut.u_dmem.gen_byte[0].u_ram.mem[k]};
  endfunction

  // Checks after the clock edge: did the CPU store the result, and nothing else?
  task check_after_edge;
    integer k;
    begin
      // 5. All registers, so a write to a wrong register is found at once
      for (k = 0; k < 32; k = k + 1)
        check($sformatf("x%0d after the clock edge", k), dut.u_core.u_regfile.regs[k], m_x[k]);
    end
  endtask

  // 7. The whole data memory, so a store to a wrong address is found
  task check_final_memory;
    integer k;
    begin
      for (k = 0; k < 1024; k = k + 1)
        check($sformatf("final memory word at address %0d", 4*k), dut_mem_word(k),
              {m_mem[4*k+3], m_mem[4*k+2], m_mem[4*k+1], m_mem[4*k]});
    end
  endtask

  // --------------------------------------------------------------------------
  // Assembly text for the log, from the comments that make_hex.py writes in
  // program.hex. It is only printed, never used in a check. An instruction
  // without a comment is printed with its name only.
  //   00500093 // 0000  label:  addi x1, x0, 5               x1 = 5
  //   column:     12    18      26                           55
  // --------------------------------------------------------------------------
  string m_asm     [0:1023]; // Label and assembly of each instruction
  string m_section [0:1023]; // Title of the section it belongs to
  string last_section;       // Last title that was printed

  task load_assembly;
    integer      file;
    integer      k;
    logic [31:0] code;
    logic [31:0] adr;
    logic [1600:1] raw;         // One line of the file. Icarus cannot read into a string
    string       line;
    string       section;
    logic        after_empty; // The line before this one was empty
    begin
      for (k = 0; k < 1024; k = k + 1) begin
        m_asm[k]     = "";
        m_section[k] = "";
      end
      section      = "";
      last_section = "";
      after_empty  = 1'b0;
      file = $fopen("program.hex", "r");
      while (file != 0 && $fgets(raw, file) != 0) begin
        line = $sformatf("%0s", raw);
        // Remove the line end: \n, or \015 and \n in a file made on Windows
        if (line.len() > 0 && line.substr(line.len() - 1, line.len() - 1) == "\n") line = line.substr(0, line.len() - 2);
        if (line.len() > 0 && line.substr(line.len() - 1, line.len() - 1) == "\015") line = line.substr(0, line.len() - 2);
        if (line.len() > 3 && line.substr(0, 2) == "// ") begin
          if (after_empty) section = line.substr(3, line.len() - 1); // A title follows an empty line
        end
        else if (line.len() > 18 && $sscanf(line, "%h // %h", code, adr) == 2) begin
          m_asm[adr[11:2]]     = line.substr(18, (line.len() > 54) ? 53 : line.len() - 1);
          m_section[adr[11:2]] = section;
        end
        after_empty = (line.len() == 0);
      end
      if (file != 0) $fclose(file);
    end
  endtask

  task print_instruction;
    string text;
    begin
      text = m_asm[e_pc[11:2]];
      if (text == "") text = {"        ", e_name};
      if (m_section[e_pc[11:2]] != last_section) begin
        last_section = m_section[e_pc[11:2]];
        $display("-- %s", last_section);
      end
      $write("%5d  %08x  %08x  %-36s  ", cycle, e_pc, e_instr, text);
      $write("%s", (errors == 0) ? "ok    " : "ERROR ");
      if (e_reg_write && e_rd != 5'd0) $write("x%0d = %0d ", e_rd, $signed(e_rd_value));
      if (e_mem_write)                 $write("memory[%0d] = %0d ", e_mem_addr, $signed(e_mem_value));
      if (e_csr_write)                 $write("CSR %03x = %08x ", e_csr_addr, e_csr_value);
      if (e_jump)                      $write("jump to %08x", e_next_pc);
      if (e_irq)                       $write("INTERRUPT %0d instead, handler at %08x", e_cause[3:0], e_next_pc);
      else if (e_trap)                 $write("trap %0d, handler at %08x", e_cause, e_next_pc);
      if (e_mem_write && e_mem_addr == IRQ_DEVICE)
        $write("-> interrupts %03b after %0d cycles", e_mem_value[2:0], e_mem_value[15:8]);
      if (e_mret)                      $write("back to %08x", e_next_pc);
      $write("\n");
    end
  endtask

  // --------------------------------------------------------------------------
  // Coverage: which instructions did the program use?
  // --------------------------------------------------------------------------
  localparam NUM_NAMES = 45;

  integer used     [0:NUM_NAMES-1]; // How many times each instruction ran
  integer taken    [0:NUM_NAMES-1]; // Branches only
  integer n_fence;
  integer n_csr;
  integer n_trap;
  integer n_irq;
  integer cpu_traps;  // Cycles with trap = 1, the output of rv32_top

  // The 45 instructions, 6 letters each, with branches as numbers 0 to 5
  localparam [8*6*NUM_NAMES-1:0] NAMES = {
    "beq   ", "bne   ", "blt   ", "bge   ", "bltu  ", "bgeu  ",
    "add   ", "sub   ", "sll   ", "slt   ", "sltu  ", "xor   ", "srl   ", "sra   ", "or    ", "and   ",
    "mul   ", "mulh  ", "mulhsu", "mulhu ", "div   ", "divu  ", "rem   ", "remu  ",
    "addi  ", "slti  ", "sltiu ", "xori  ", "ori   ", "andi  ", "slli  ", "srli  ", "srai  ",
    "lui   ", "auipc ", "jal   ", "jalr  ",
    "lb    ", "lh    ", "lw    ", "lbu   ", "lhu   ", "sb    ", "sh    ", "sw    "};

  function [47:0] name_of(input integer k);
    name_of = NAMES[48*(NUM_NAMES-1-k) +: 48];
  endfunction

  task count_instruction;
    integer      k;
    logic [47:0] this_name;
    begin
      $sformat(this_name, "%-6s", e_name);
      if (e_irq) this_name = "-     "; // Replaced by an interrupt, so it was not used
      for (k = 0; k < NUM_NAMES; k = k + 1)
        if (name_of(k) == this_name) begin
          used[k] = used[k] + 1;
          if (e_jump) taken[k] = taken[k] + 1;
        end
      if (e_name == "fence" && !e_irq) n_fence   = n_fence + 1;
      if (e_csr)             n_csr     = n_csr + 1;
      if (e_trap)            n_trap    = n_trap + 1;
      if (e_irq)             n_irq     = n_irq + 1;
    end
  endtask

  task print_coverage;
    integer k;
    integer n_used;
    begin
      n_used = 0;
      for (k = 0; k < NUM_NAMES; k = k + 1) if (used[k] != 0) n_used = n_used + 1;
      $display("Coverage: %0d of %0d instructions used, plus %0d fence, %0d CSR, %0d traps and %0d interrupts",
               n_used, NUM_NAMES, n_fence, n_csr, n_trap - n_irq, n_irq);
      if (n_used != NUM_NAMES) begin
        $write("  Not used, so not tested:");
        for (k = 0; k < NUM_NAMES; k = k + 1) if (used[k] == 0) $write(" %0s", name_of(k));
        $write("\n");
      end
      for (k = 0; k < 6; k = k + 1)
        if (used[k] != 0) begin
          $write("  %s taken %0d, not taken %0d", name_of(k), taken[k], used[k] - taken[k]);
          if (taken[k] == 0 || taken[k] == used[k]) $write("  <-- only one direction tested");
          $write("\n");
        end
    end
  endtask

  // --------------------------------------------------------------------------
  // Test
  // --------------------------------------------------------------------------
  integer i;
  integer cycle;      // Clock cycles
  integer finished;   // Finished instructions
  integer waiting;    // Cycles since the last one
  logic   done;
  logic [2:0] irq_lines; // external, timer, software
  logic [2:0] irq_next;  // Their values after irq_delay cycles
  integer     irq_delay; // 0: nothing to change

  assign {irq_external, irq_timer, irq_software} = irq_lines;

  logic   official;   // Option +official
  logic [31:0] verdict; // x3 at the end of an official test

  initial begin
    $dumpfile("dump.vcd");
`ifdef RV32_SHORT_WAVES
    `include "signals.sv"
`else
    $dumpvars(0, testbench);
`endif

    // Load the model, and start both data memories with the same values so that they
    // can be compared: 0, or the data of an official test
    $readmemh("program.hex", m_prog);
    load_assembly;
    m_pc = 32'd0;
    for (i = 0; i < 32; i = i + 1)   m_x[i]   = 32'd0;
    for (i = 0; i < 4096; i = i + 1) m_mem[i] = 8'd0;
    for (i = 0; i < 4096; i = i + 1) m_csr[i] = 32'd0;
    m_instret     = 64'd0;
    m_cycle_base  = 64'd0;
    m_cycle_start = 0;
    official = $test$plusargs("official") != 0;
    if (official) $readmemh("data.hex", m_mem);
    for (i = 0; i < 1024; i = i + 1) begin
      dut.u_dmem.gen_byte[0].u_ram.mem[i] = m_mem[4*i];
      dut.u_dmem.gen_byte[1].u_ram.mem[i] = m_mem[4*i+1];
      dut.u_dmem.gen_byte[2].u_ram.mem[i] = m_mem[4*i+2];
      dut.u_dmem.gen_byte[3].u_ram.mem[i] = m_mem[4*i+3];
    end

    for (i = 0; i < NUM_NAMES; i = i + 1) begin
      used[i]  = 0;
      taken[i] = 0;
    end
    n_fence   = 0;
    n_csr     = 0;
    n_trap    = 0;
    n_irq     = 0;
    irq_lines = 3'b000;
    irq_next  = 3'b000;
    irq_delay = 0;
    for (i = 0; i < IRQ_WINDOW; i = i + 1) irq_history[i] = 3'b000;
    cpu_traps = 0;

    checks = 0;
    errors = 0;
    cycle  = 0;
    finished = 0;
    waiting  = 0;
    done   = 1'b0;

    rst_n = 1'b0;
    @(negedge clk);
    // 6. Reset
    check("PC during reset", pc, 32'd0);
    for (i = 0; i < 32; i = i + 1)
      check($sformatf("x%0d during reset", i), dut.u_core.u_regfile.regs[i], 32'd0);
    rst_n = 1'b1;

    $display("");
    $display("cycle  pc        instr     label   assembly                      check expected result");
    while (!done) begin
      #1; // Middle of the cycle: all signals are stable
      cycle   = cycle + 1;
      waiting = waiting + 1;
      if (trap !== 1'b0) cpu_traps = cpu_traps + 1;

      for (i = IRQ_WINDOW - 1; i > 0; i = i - 1) irq_history[i] = irq_history[i-1];
      irq_history[0] = irq_lines;
      irq_ever   = 32'd0;
      irq_always = 32'hFFFF_FFFF;
      for (i = 0; i < IRQ_WINDOW; i = i + 1) begin
        irq_ever   = irq_ever   | mip_bits(irq_history[i]);
        irq_always = irq_always & mip_bits(irq_history[i]);
      end

      if (retire_valid === 1'b1) begin
        finished = finished + 1;
        waiting  = 0;
        model_predict;

        if (^e_instr === 1'bx) begin
          errors = errors + 1;
          $display("  ERROR: no instruction at address %08x. End the program with 0000006f", m_pc);
        end
        else begin
          check_instruction;
          count_instruction;
          if (e_trap && e_next_pc == 32'd0) begin
            errors = errors + 1;
            $display("  ERROR: trap %0d, but the program has not set the address of a trap handler in mtvec", e_cause);
          end
          if (finished <= MAX_PRINT || errors != 0) print_instruction;
          if (finished == MAX_PRINT) $display("  ... more instructions are checked but not printed");
        end

        if (e_next_pc == m_pc && !e_trap) done = 1'b1; // Jump to itself: end of the program
        if (e_mem_write && e_mem_addr == IRQ_DEVICE) begin
          irq_next  = e_mem_value[2:0];
          irq_delay = e_mem_value[15:8] + 1;
        end
        model_update;
      end
      else check_empty;

      if (errors != 0) done = 1'b1;
      if (waiting == MAX_WAIT) begin
        errors = errors + 1;
        done   = 1'b1;
        $display("  ERROR: no instruction finished in the last %0d cycles", MAX_WAIT);
      end
      if (cycle == MAX_CYCLES && !done) begin
        errors = errors + 1;
        done   = 1'b1;
        $display("  ERROR: the program did not end in %0d cycles", MAX_CYCLES);
      end

      @(negedge clk);
      if (irq_delay > 0) begin
        irq_delay = irq_delay - 1;
        if (irq_delay == 0) irq_lines = irq_next;
      end
      if (errors == 0) begin
        check_after_edge;
        if (errors != 0) begin
          $display("  The error above was found after this instruction:");
          print_instruction;
          done = 1'b1;
        end
      end
    end

    if (errors == 0) check_final_memory;
    if (errors == 0) check("number of cycles with trap = 1", cpu_traps, n_trap);

    // The verdict of an official test, see official_tests/riscv_test.h
    verdict = dut.u_core.u_regfile.regs[3];
    if (official && errors == 0 && verdict !== 32'd1) begin
      errors = errors + 1;
      $display("  ERROR: the official test found a wrong result in its test case %0d", verdict >> 1);
    end

    $display("");
    if (errors == 0) begin
      for (i = 1; i < 32; i = i + 1)
        if (m_x[i] != 32'd0) $display("x%0d = %0d", i, $signed(m_x[i]));
      print_coverage;
      $display("TEST PASSED: %0d instructions in %0d cycles, %0d checks, 0 errors", finished, cycle, checks);
    end
    else
      $display("TEST FAILED: %0d errors, stopped at cycle %0d", errors, cycle);
    $finish;
  end

endmodule
