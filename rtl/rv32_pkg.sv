//------------------------------------------------------------------------------
// Package     : rv32_pkg
// Type        : Constants only, no hardware
// Instantiates: None
// Description :
//   Constants shared by the CPU modules: opcodes, ALU operations, multiply and divide states,
//   immediate formats, ALU input selects, forwarding selects, write-back selects,
//   next PC selects, trap reasons and CSR addresses.
//   Compile this file before the modules that import it.
//------------------------------------------------------------------------------
package rv32_pkg;

  // Instruction groups, instr[6:0]
  localparam logic [6:0] OPC_LOAD   = 7'b0000011;
  localparam logic [6:0] OPC_FENCE  = 7'b0001111;
  localparam logic [6:0] OPC_OP_IMM = 7'b0010011;
  localparam logic [6:0] OPC_AUIPC  = 7'b0010111;
  localparam logic [6:0] OPC_STORE  = 7'b0100011;
  localparam logic [6:0] OPC_OP     = 7'b0110011;
  localparam logic [6:0] OPC_LUI    = 7'b0110111;
  localparam logic [6:0] OPC_BRANCH = 7'b1100011;
  localparam logic [6:0] OPC_JALR   = 7'b1100111;
  localparam logic [6:0] OPC_JAL    = 7'b1101111;
  localparam logic [6:0] OPC_SYSTEM = 7'b1110011;  // CSR instructions, ecall, ebreak, mret, wfi

  // ALU operation: {instr[30], funct3}, so R-type maps directly
  localparam logic [3:0] ALU_ADD  = 4'b0_000;
  localparam logic [3:0] ALU_SUB  = 4'b1_000;
  localparam logic [3:0] ALU_SLL  = 4'b0_001;
  localparam logic [3:0] ALU_SLT  = 4'b0_010;
  localparam logic [3:0] ALU_SLTU = 4'b0_011;
  localparam logic [3:0] ALU_XOR  = 4'b0_100;
  localparam logic [3:0] ALU_SRL  = 4'b0_101;
  localparam logic [3:0] ALU_SRA  = 4'b1_101;
  localparam logic [3:0] ALU_OR   = 4'b0_110;
  localparam logic [3:0] ALU_AND  = 4'b0_111;

  // States of the multiplier
  localparam logic [1:0] MUL_IDLE = 2'd0;  // Waits for a multiply instruction
  localparam logic [1:0] MUL_BUSY = 2'd1;  // Multiplies
  localparam logic [1:0] MUL_DONE = 2'd2;  // The result is ready

  // States of the divider
  localparam logic [1:0] DIV_IDLE = 2'd0;  // Waits for a divide instruction
  localparam logic [1:0] DIV_BUSY = 2'd1;  // Calculates one bit per cycle
  localparam logic [1:0] DIV_DONE = 2'd2;  // The result is ready

  // Immediate format
  localparam logic [2:0] IMM_I = 3'd0;
  localparam logic [2:0] IMM_S = 3'd1;
  localparam logic [2:0] IMM_B = 3'd2;
  localparam logic [2:0] IMM_U = 3'd3;
  localparam logic [2:0] IMM_J = 3'd4;

  // ALU input A
  localparam logic [1:0] A_RS1  = 2'd0;
  localparam logic [1:0] A_PC   = 2'd1;  // auipc, jal, branches
  localparam logic [1:0] A_ZERO = 2'd2;  // lui

  // ALU input B
  localparam logic B_RS2 = 1'b0;
  localparam logic B_IMM = 1'b1;

  // Where execute gets a register value from (forwarding)
  localparam logic [1:0] FWD_REG = 2'd0;  // Register file, read in decode
  localparam logic [1:0] FWD_MEM = 2'd1;  // Result of the instruction in memory
  localparam logic [1:0] FWD_WB  = 2'd2;  // Result of the instruction in write-back

  // Value written back to rd
  localparam logic [1:0] WB_ALU = 2'd0;
  localparam logic [1:0] WB_MEM = 2'd1;  // loads
  localparam logic [1:0] WB_PC4 = 2'd2;  // jal, jalr: return address

  // Next PC
  localparam logic [1:0] PC_PLUS4 = 2'd0;  // Next instruction
  localparam logic [1:0] PC_JUMP  = 2'd1;  // Jump target
  localparam logic [1:0] PC_TRAP  = 2'd2;  // Trap handler, mtvec
  localparam logic [1:0] PC_MRET  = 2'd3;  // Back to the program, mepc

  // Reason of a trap, for mcause
  localparam logic [3:0] CAUSE_JUMP    = 4'd0;   // Misaligned jump target
  localparam logic [3:0] CAUSE_ILLEGAL = 4'd2;   // Illegal instruction
  localparam logic [3:0] CAUSE_EBREAK  = 4'd3;   // ebreak
  localparam logic [3:0] CAUSE_LOAD    = 4'd4;   // Misaligned load
  localparam logic [3:0] CAUSE_STORE   = 4'd6;   // Misaligned store
  localparam logic [3:0] CAUSE_ECALL   = 4'd11;  // ecall in machine mode

  // Reason of an interrupt. mcause bit 31 is 1 then
  localparam logic [3:0] IRQ_SOFTWARE = 4'd3;
  localparam logic [3:0] IRQ_TIMER    = 4'd7;
  localparam logic [3:0] IRQ_EXTERNAL = 4'd11;

  // CSR addresses, instr[31:20]
  localparam logic [11:0] CSR_MSTATUS   = 12'h300;  // Interrupt enable
  localparam logic [11:0] CSR_MISA      = 12'h301;  // Which instructions the CPU has
  localparam logic [11:0] CSR_MIE       = 12'h304;  // Interrupt enable for each kind
  localparam logic [11:0] CSR_MTVEC     = 12'h305;  // Address of the trap handler
  localparam logic [11:0] CSR_MSTATUSH  = 12'h310;  // Always 0
  localparam logic [11:0] CSR_MSCRATCH  = 12'h340;  // Free for the trap handler
  localparam logic [11:0] CSR_MEPC      = 12'h341;  // Address of the trapped instruction
  localparam logic [11:0] CSR_MCAUSE    = 12'h342;  // Reason of the trap
  localparam logic [11:0] CSR_MTVAL     = 12'h343;  // More about the trap
  localparam logic [11:0] CSR_MIP       = 12'h344;  // Waiting interrupts
  localparam logic [11:0] CSR_MCYCLE    = 12'hB00;  // Clock cycles, bits 31:0
  localparam logic [11:0] CSR_MINSTRET  = 12'hB02;  // Finished instructions, bits 31:0
  localparam logic [11:0] CSR_MCYCLEH   = 12'hB80;  // Clock cycles, bits 63:32
  localparam logic [11:0] CSR_MINSTRETH = 12'hB82;  // Finished instructions, bits 63:32

  // misa: 32 bits wide, base instructions (I, bit 8), multiply and divide (M, bit 12)
  localparam logic [31:0] MISA_VALUE = 32'h4000_1100;

endpackage
