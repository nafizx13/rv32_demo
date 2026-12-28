//------------------------------------------------------------------------------
// Block       : rv32_instruction_decoder
// Type        : Combinational
// Instantiates: None
// Description :
//   Turns an RV32I instruction into the control signals for the datapath,
//   in four parts:
//     Logic 1: Control table, one row per instruction group
//     Logic 2: ALU operation
//     Logic 3: Legal instruction check
//     Logic 4: Outputs, an illegal instruction must not change anything
//   SYSTEM instructions (ecall, ebreak, CSR) and the M extension are added in
//   Stage 3; until then they decode as illegal.
//------------------------------------------------------------------------------
module rv32_instruction_decoder
  import rv32_pkg::*;
(
  input  logic [6:0] opcode,    // instr[6:0]
  input  logic [2:0] funct3,    // instr[14:12]
  input  logic [6:0] funct7,    // instr[31:25]
  output logic [2:0] imm_sel,   // Immediate format, IMM_*
  output logic [1:0] alu_a_sel, // ALU input A, A_*
  output logic       alu_b_sel, // ALU input B, B_*
  output logic [3:0] alu_op,    // ALU operation, ALU_*
  output logic [1:0] wb_sel,    // Value written to rd, WB_*
  output logic       reg_write, // Write rd
  output logic       mem_read,  // Load
  output logic       mem_write, // Store
  output logic       branch,    // Jump only if the condition is true
  output logic       jump,      // Always jump
  output logic       illegal    // Not a valid instruction
);

  // Logic 1: Control table
  // The opcode selects one row. Each row holds the 9 control signals of one
  // instruction group, 13 bits in total:
  //
  //   Bits    Signal     Values
  //   [12:10] imm_sel    0: I, 1: S, 2: B, 3: U, 4: J
  //   [9:8]   alu_a_sel  0: rs1, 1: PC, 2: zero
  //   [7]     alu_b_sel  0: rs2, 1: immediate
  //   [6:5]   wb_sel     0: ALU result, 1: memory data, 2: PC + 4
  //   [4]     reg_write  1: write rd
  //   [3]     mem_read   1: load
  //   [2]     mem_write  1: store
  //   [1]     branch     1: jump only if the condition is true
  //   [0]     jump       1: always jump
  logic [12:0] ctrl;
  logic        reg_write_int;
  logic        mem_read_int;
  logic        mem_write_int;
  logic        branch_int;
  logic        jump_int;

  always @(*) begin
    casez (opcode[6:0])
      //                        imm    alu_a   alu_b  wb       reg   mem   mem   branch jump
      //                        sel    sel     sel    sel      write read  write
      //                       [12:10] [9:8]   [7]    [6:5]    [4]   [3]   [2]   [1]    [0]
      OPC_OP:     ctrl[12:0] = {IMM_I, A_RS1,  B_RS2, WB_ALU,  1'b1, 1'b0, 1'b0, 1'b0,  1'b0};
      OPC_OP_IMM: ctrl[12:0] = {IMM_I, A_RS1,  B_IMM, WB_ALU,  1'b1, 1'b0, 1'b0, 1'b0,  1'b0};
      OPC_LOAD:   ctrl[12:0] = {IMM_I, A_RS1,  B_IMM, WB_MEM,  1'b1, 1'b1, 1'b0, 1'b0,  1'b0};
      OPC_STORE:  ctrl[12:0] = {IMM_S, A_RS1,  B_IMM, WB_ALU,  1'b0, 1'b0, 1'b1, 1'b0,  1'b0};
      OPC_BRANCH: ctrl[12:0] = {IMM_B, A_PC,   B_IMM, WB_ALU,  1'b0, 1'b0, 1'b0, 1'b1,  1'b0};
      OPC_JAL:    ctrl[12:0] = {IMM_J, A_PC,   B_IMM, WB_PC4,  1'b1, 1'b0, 1'b0, 1'b0,  1'b1};
      OPC_JALR:   ctrl[12:0] = {IMM_I, A_RS1,  B_IMM, WB_PC4,  1'b1, 1'b0, 1'b0, 1'b0,  1'b1};
      OPC_LUI:    ctrl[12:0] = {IMM_U, A_ZERO, B_IMM, WB_ALU,  1'b1, 1'b0, 1'b0, 1'b0,  1'b0};
      OPC_AUIPC:  ctrl[12:0] = {IMM_U, A_PC,   B_IMM, WB_ALU,  1'b1, 1'b0, 1'b0, 1'b0,  1'b0};
      OPC_FENCE:  ctrl[12:0] = {IMM_I, A_RS1,  B_IMM, WB_ALU,  1'b0, 1'b0, 1'b0, 1'b0,  1'b0};
      default:    ctrl[12:0] = 13'bx; // Illegal: the outputs are blocked in Logic 4
    endcase
  end

  // Same order as the table columns
  assign {imm_sel[2:0], alu_a_sel[1:0], alu_b_sel, wb_sel[1:0], reg_write_int,
          mem_read_int, mem_write_int, branch_int, jump_int} = ctrl[12:0];

  // Logic 2: ALU operation
  // Arithmetic instructions use funct3 and funct7. All others just add, to get
  // an address or a jump target.
  logic f3_add_sub;   // add, sub, addi
  logic f3_sll;       // sll, slli
  logic f3_sr;        // srl, sra, srli, srai
  logic is_op;        // Register arithmetic
  logic is_op_imm;    // Immediate arithmetic
  logic alu_alt;      // Selects sub instead of add, sra instead of srl

  assign f3_add_sub = funct3[2:0] == 3'b000;
  assign f3_sll     = funct3[2:0] == 3'b001;
  assign f3_sr      = funct3[2:0] == 3'b101;
  assign is_op      = opcode[6:0] == OPC_OP;
  assign is_op_imm  = opcode[6:0] == OPC_OP_IMM;

  // alu_alt: two pairs of operations share a funct3, and funct7[5] separates them
  //   funct3 = 000 -> 0: add, 1: sub
  //   funct3 = 101 -> 0: srl, 1: sra
  // funct7[5] is only used when it is a real funct7 bit:
  //   is_op : register arithmetic always has a funct7
  //   f3_sr : srli and srai have one too, as their shift amount needs only 5 bits
  // In other immediate instructions this bit is part of the constant. Example:
  // addi x1, x0, -1 has funct7[5] = 1, but it must add, not subtract.
  //
  // alu_op: {alu_alt, funct3} for arithmetic. Loads, stores, branches and jumps
  // use ALU_ADD, because their funct3 has another meaning or is not used.
  assign alu_alt     = funct7[5] & (is_op | f3_sr);
  assign alu_op[3:0] = (is_op | is_op_imm) ? {alu_alt, funct3[2:0]} : ALU_ADD;

  // Logic 3: Legal instruction check
  // One ok_ line per instruction group. The instruction is legal if any is 1.
  // Written as logic, not a case, because an unknown opcode must give 0, not x.
  logic f7_base;      // funct7 = 0000000
  logic f7_alt;       // funct7 = 0100000: sub, sra, srai
  logic ok_op;
  logic ok_op_imm;
  logic ok_load;
  logic ok_store;
  logic ok_branch;
  logic ok_jalr;
  logic ok_fence;
  logic ok_other;     // No funct3 or funct7 to check
  logic legal;

  assign f7_base = funct7[6:0] == 7'b0000000;
  assign f7_alt  = funct7[6:0] == 7'b0100000;

  assign ok_op     = is_op & (f7_base | (f7_alt & (f3_add_sub | f3_sr)));
  assign ok_op_imm = is_op_imm & ((~f3_sll & ~f3_sr) | f7_base | (f7_alt & f3_sr));
  assign ok_load   = (opcode[6:0] == OPC_LOAD)   & (funct3[2:0] != 3'b011) & (funct3[2:1] != 2'b11);
  assign ok_store  = (opcode[6:0] == OPC_STORE)  & (funct3[2:0] <= 3'b010);
  assign ok_branch = (opcode[6:0] == OPC_BRANCH) & (funct3[2:1] != 2'b01);
  assign ok_jalr   = (opcode[6:0] == OPC_JALR)   & (funct3[2:0] == 3'b000);
  assign ok_fence  = (opcode[6:0] == OPC_FENCE)  & (funct3[2:1] == 2'b00);
  assign ok_other  = (opcode[6:0] == OPC_JAL) | (opcode[6:0] == OPC_LUI) | (opcode[6:0] == OPC_AUIPC);

  assign legal = ok_op | ok_op_imm | ok_load | ok_store | ok_branch | ok_jalr | ok_fence | ok_other;

  // Logic 4: Outputs
  // An illegal instruction must not write a register or memory, or jump, so
  // these five signals are forced to 0.
  assign illegal   = ~legal;
  assign reg_write = legal & reg_write_int;
  assign mem_read  = legal & mem_read_int;
  assign mem_write = legal & mem_write_int;
  assign branch    = legal & branch_int;
  assign jump      = legal & jump_int;

endmodule
