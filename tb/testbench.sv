//------------------------------------------------------------------------------
// Block       : testbench
// Description :
//   Self-checking testbench for rv32_top. It reads the same program.hex as the
//   CPU, works out the correct result of every instruction with a reference
//   model, and compares it with the CPU in every clock cycle.
//
//   Checkers in every cycle:
//     1. Fetch      : PC, PC is a multiple of 4, instruction
//     2. Decode     : illegal, register write, memory read, memory write, jump
//     3. Operands   : rs1 value, rs2 value, immediate
//     4. ALU        : result, address or jump target
//     5. Memory     : address, stored value, loaded value
//     6. Write-back : register number and value
//     7. Next PC
//     8. After the clock edge: all 32 registers, and the stored memory word
//   Checkers outside the program:
//     9. Reset      : PC and all registers are 0
//    10. End        : the whole data memory
//   At the end it also reports which instructions the program used. Only used
//   instructions are tested.
//
//   It stops at the first cycle with an error, because everything after that
//   would be wrong too. A program must end with a jump to itself (0000006f).
//   Waveforms go to dump.vcd for EPWave.
//------------------------------------------------------------------------------
`timescale 1ns/1ps
module testbench;

  localparam MAX_CYCLES   = 5000; // Stop a program that never ends
  localparam PRINT_CYCLES = 500;  // Print only this many cycles

  // --------------------------------------------------------------------------
  // CPU
  // --------------------------------------------------------------------------
  logic        clk;
  logic        rst_n;
  logic [31:0] pc;
  logic        illegal;

  rv32_top # (
    .INIT_FILE ( "program.hex" )
  ) dut (
    .clk     ( clk     ),
    .rst_n   ( rst_n   ),
    .pc      ( pc      ),
    .illegal ( illegal )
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
  logic        e_mem_read;
  logic        e_uses_rs1;
  logic        e_uses_rs2;
  logic        e_uses_imm;
  logic [31:0] e_rs1;
  logic [31:0] e_rs2;
  logic [31:0] e_imm;
  logic        e_uses_alu;      // 0 for fence and illegal instructions
  logic [31:0] e_alu;
  logic        e_jump;          // The CPU must jump
  logic [31:0] e_next_pc;
  string       e_name;          // Instruction name, for messages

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
      e_next_pc    = m_pc + 32'd4;
      e_mem_read   = 1'b0;
      e_rs1        = a;
      e_rs2        = b;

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

        default: e_illegal = 1'b1;
      endcase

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

      // What happens inside the CPU: operands, immediate, ALU result and jump
      e_uses_rs1 = 1'b0;
      e_uses_rs2 = 1'b0;
      e_uses_imm = 1'b1;
      e_uses_alu = 1'b1;
      e_imm      = imm_i;
      e_alu      = e_rd_value;
      e_jump     = 1'b0;
      case (w[6:0])
        7'b0110011: begin e_uses_rs1 = 1; e_uses_rs2 = 1; e_uses_imm = 0; end                // Register
        7'b0010011: begin e_uses_rs1 = 1; end                                                // Immediate
        7'b0000011: begin e_uses_rs1 = 1; e_alu = a + imm_i; e_mem_read = 1; end             // Load
        7'b0100011: begin e_uses_rs1 = 1; e_uses_rs2 = 1; e_imm = imm_s; e_alu = a + imm_s; end // Store
        7'b1100011: begin                                                                    // Branch
          e_uses_rs1 = 1;
          e_uses_rs2 = 1;
          e_imm      = imm_b;
          e_alu      = m_pc + imm_b;
          case (w[14:12])
            3'b000:  e_jump = (a == b);
            3'b001:  e_jump = (a != b);
            3'b100:  e_jump = (sa < sb);
            3'b101:  e_jump = (sa >= sb);
            3'b110:  e_jump = (a < b);
            default: e_jump = (a >= b);
          endcase
        end
        7'b1101111: begin e_imm = imm_j; e_alu = m_pc + imm_j; e_jump = 1; end               // jal
        7'b1100111: begin e_uses_rs1 = 1; e_alu = a + imm_i; e_jump = 1; end                 // jalr
        7'b0110111,
        7'b0010111: e_imm = imm_u;                                                           // lui, auipc
        default:    begin e_uses_imm = 0; e_uses_alu = 0; end                                // fence
      endcase
      if (e_illegal) begin
        e_uses_rs1 = 1'b0;
        e_uses_rs2 = 1'b0;
        e_uses_imm = 1'b0;
        e_uses_alu = 1'b0;
        e_mem_read = 1'b0;
        e_jump     = 1'b0;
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

  // Checks before the clock edge that finishes the instruction
  task check_cycle;
    logic [31:0] mask;
    begin
      // 1. Fetch
      check("PC",                    pc,                             m_pc);
      check("PC lowest 2 bits",      {30'd0, pc[1:0]},               32'd0);
      check("instruction",           dut.imem_instr,                 e_instr);

      // 2. Decode
      check("illegal",               {31'd0, illegal},               {31'd0, e_illegal});
      check("register write enable", {31'd0, dut.u_core.reg_write},  {31'd0, e_reg_write});
      check("memory read enable",    {31'd0, dut.dmem_read},         {31'd0, e_mem_read});
      check("memory write enable",   {31'd0, dut.dmem_write},        {31'd0, e_mem_write});
      check("jump decision pc_sel",  {31'd0, dut.u_core.pc_sel},     {31'd0, e_jump});

      // 3. Operands
      if (e_uses_rs1) check("rs1 value", dut.u_core.rs1_data,        e_rs1);
      if (e_uses_rs2) check("rs2 value", dut.u_core.rs2_data,        e_rs2);
      if (e_uses_imm) check("immediate", dut.u_core.imm,             e_imm);

      // 4. ALU
      if (e_uses_alu) check("ALU result", dut.u_core.alu_result,     e_alu);

      // 5. Memory
      if (e_mem_write) begin
        mask = (e_mem_size == 1) ? 32'h0000_00FF : (e_mem_size == 2) ? 32'h0000_FFFF : 32'hFFFF_FFFF;
        check("store address",       dut.dmem_addr,                  e_mem_addr);
        check("store value",         dut.dmem_store_data & mask,     e_mem_value);
      end
      if (e_mem_read) check("loaded value", dut.dmem_load_data,      e_rd_value);

      // 6. Write-back
      if (e_reg_write) begin
        check("register number",     {27'd0, dut.u_core.rd},         {27'd0, e_rd});
        check("register value",      dut.u_core.wb_data,             e_rd_value);
      end

      // 7. Next PC
      check("next PC",               dut.u_core.pc_next,             e_next_pc);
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
      // 8. All registers, so a write to a wrong register is found at once
      for (k = 0; k < 32; k = k + 1)
        check($sformatf("x%0d after the clock edge", k), dut.u_core.u_regfile.regs[k], m_x[k]);
      if (e_mem_write) begin
        k = e_mem_addr[11:2];
        check($sformatf("memory word at address %0d after the clock edge", 4*k), dut_mem_word(k),
              {m_mem[4*k+3], m_mem[4*k+2], m_mem[4*k+1], m_mem[4*k]});
      end
    end
  endtask

  // 10. The whole data memory, so a store to a wrong address is found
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

  task print_cycle;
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
      if (e_jump)                      $write("jump to %08x", e_next_pc);
      $write("\n");
    end
  endtask

  // --------------------------------------------------------------------------
  // Coverage: which instructions did the program use?
  // --------------------------------------------------------------------------
  localparam NUM_NAMES = 37;

  integer used     [0:NUM_NAMES-1]; // How many times each instruction ran
  integer taken    [0:NUM_NAMES-1]; // Branches only
  integer n_fence;
  integer n_illegal;

  // The 37 instructions, 5 letters each, with branches as numbers 0 to 5
  localparam [8*5*NUM_NAMES-1:0] NAMES = {
    "beq  ", "bne  ", "blt  ", "bge  ", "bltu ", "bgeu ",
    "add  ", "sub  ", "sll  ", "slt  ", "sltu ", "xor  ", "srl  ", "sra  ", "or   ", "and  ",
    "addi ", "slti ", "sltiu", "xori ", "ori  ", "andi ", "slli ", "srli ", "srai ",
    "lui  ", "auipc", "jal  ", "jalr ",
    "lb   ", "lh   ", "lw   ", "lbu  ", "lhu  ", "sb   ", "sh   ", "sw   "};

  function [39:0] name_of(input integer k);
    name_of = NAMES[40*(NUM_NAMES-1-k) +: 40];
  endfunction

  task count_instruction;
    integer      k;
    logic [39:0] this_name;
    begin
      $sformat(this_name, "%-5s", e_name);
      for (k = 0; k < NUM_NAMES; k = k + 1)
        if (name_of(k) == this_name) begin
          used[k] = used[k] + 1;
          if (e_jump) taken[k] = taken[k] + 1;
        end
      if (e_illegal)         n_illegal = n_illegal + 1;
      if (e_name == "fence") n_fence   = n_fence + 1;
    end
  endtask

  task print_coverage;
    integer k;
    integer n_used;
    begin
      n_used = 0;
      for (k = 0; k < NUM_NAMES; k = k + 1) if (used[k] != 0) n_used = n_used + 1;
      $display("Coverage: %0d of %0d instructions used, plus %0d fence and %0d illegal",
               n_used, NUM_NAMES, n_fence, n_illegal);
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
  integer cycle;
  logic   done;

  initial begin
    $dumpfile("dump.vcd");
    $dumpvars(0, testbench);

    // Load the model, and start both data memories at 0 so they can be compared
    $readmemh("program.hex", m_prog);
    load_assembly;
    m_pc = 32'd0;
    for (i = 0; i < 32; i = i + 1)   m_x[i]   = 32'd0;
    for (i = 0; i < 4096; i = i + 1) m_mem[i] = 8'd0;
    for (i = 0; i < 1024; i = i + 1) begin
      dut.u_dmem.gen_byte[0].u_ram.mem[i] = 8'd0;
      dut.u_dmem.gen_byte[1].u_ram.mem[i] = 8'd0;
      dut.u_dmem.gen_byte[2].u_ram.mem[i] = 8'd0;
      dut.u_dmem.gen_byte[3].u_ram.mem[i] = 8'd0;
    end

    for (i = 0; i < NUM_NAMES; i = i + 1) begin
      used[i]  = 0;
      taken[i] = 0;
    end
    n_fence   = 0;
    n_illegal = 0;

    checks = 0;
    errors = 0;
    cycle  = 0;
    done   = 1'b0;

    rst_n = 1'b0;
    @(negedge clk);
    // 9. Reset
    check("PC during reset", pc, 32'd0);
    for (i = 0; i < 32; i = i + 1)
      check($sformatf("x%0d during reset", i), dut.u_core.u_regfile.regs[i], 32'd0);
    rst_n = 1'b1;

    $display("");
    $display("cycle  pc        instr     label   assembly                      check expected result");
    while (!done) begin
      #1; // Middle of the cycle: all signals are stable
      cycle = cycle + 1;
      model_predict;

      if (^e_instr === 1'bx) begin
        errors = errors + 1;
        $display("  ERROR: no instruction at address %08x. End the program with 0000006f", m_pc);
      end
      else begin
        check_cycle;
        count_instruction;
        if (e_misaligned) begin
          errors = errors + 1;
          $display("  ERROR: the program uses a misaligned address, which the CPU does not support yet");
        end
        if (cycle <= PRINT_CYCLES || errors != 0) print_cycle;
        if (cycle == PRINT_CYCLES) $display("  ... more cycles are checked but not printed");
      end

      if (e_next_pc == m_pc) done = 1'b1; // Jump to itself: end of the program
      if (errors != 0)       done = 1'b1;
      if (cycle == MAX_CYCLES && !done) begin
        errors = errors + 1;
        done   = 1'b1;
        $display("  ERROR: the program did not end in %0d cycles", MAX_CYCLES);
      end

      model_update;
      @(negedge clk);
      if (errors == 0) begin
        check_after_edge;
        if (errors != 0) begin
          $display("  The error above was made by this instruction:");
          print_cycle;
          done = 1'b1;
        end
      end
    end

    if (errors == 0) check_final_memory;

    $display("");
    if (errors == 0) begin
      for (i = 1; i < 32; i = i + 1)
        if (m_x[i] != 32'd0) $display("x%0d = %0d", i, $signed(m_x[i]));
      print_coverage;
      $display("TEST PASSED: %0d cycles, %0d checks, 0 errors", cycle, checks);
    end
    else
      $display("TEST FAILED: %0d errors, stopped at cycle %0d", errors, cycle);
    $finish;
  end

endmodule
