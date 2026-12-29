//------------------------------------------------------------------------------
// Block       : rv32_instruction_decoder
// Type        : Combinational
// Instantiates: None
// Description :
//   Turns an RV32IM instruction into the control signals for the datapath,
//   in six parts:
//     Logic 1: Control table, one row per instruction group
//     Logic 2: ALU operation
//     Logic 3: CSR check
//     Logic 4: Legal instruction check
//     Logic 5: Outputs, an illegal instruction must not change anything
//     Logic 6: Which source registers are used
//------------------------------------------------------------------------------
module rv32_instruction_decoder
  import rv32_pkg::*;
(
  input  logic [6:0] opcode,    // instr[6:0]
  input  logic [2:0] funct3,    // instr[14:12]
  input  logic [6:0] funct7,    // instr[31:25]
  input  logic [4:0] rd,        // instr[11:7],  only to check SYSTEM instructions
  input  logic [4:0] rs1,       // instr[19:15], only to check SYSTEM instructions
  input  logic [4:0] rs2,       // instr[24:20], only to check SYSTEM instructions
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
  output logic       csr,       // Read and write a CSR
  output logic       mul,       // Multiply
  output logic       div,       // Divide
  output logic       ecall,     // ecall
  output logic       ebreak,    // ebreak
  output logic       mret,      // Return from the trap handler
  output logic       wfi,       // Wait for an interrupt
  output logic       uses_rs1,  // Needs the value of rs1, for the hazard unit
  output logic       uses_rs2,  // Needs the value of rs2, for the hazard unit
  output logic       illegal    // Not a valid instruction
);

  // Logic 1: Control table
  // The opcode selects one row. Each row holds the 10 control signals of one
  // instruction group, 14 bits in total:
  //
  //   Bits    Signal     Values
  //   [13:11] imm_sel    0: I, 1: S, 2: B, 3: U, 4: J
  //   [10:9]  alu_a_sel  0: rs1, 1: PC, 2: zero
  //   [8]     alu_b_sel  0: rs2, 1: immediate
  //   [7:6]   wb_sel     0: ALU or CSR result, 1: memory data, 2: PC + 4
  //   [5]     reg_write  1: write rd
  //   [4]     mem_read   1: load
  //   [3]     mem_write  1: store
  //   [2]     branch     1: jump only if the condition is true
  //   [1]     jump       1: always jump
  //   [0]     csr        1: read and write a CSR
  //
  // CSR instructions: the immediate is the CSR address. The ALU result is not used.
  // Multiply and divide instructions have the opcode OPC_OP too. They use the same row,
  // because they also read rs1 and rs2 and write rd. Only their result comes from the
  // multiplier or the divider.
  logic [13:0] ctrl;
  logic        reg_write_int;
  logic        mem_read_int;
  logic        mem_write_int;
  logic        branch_int;
  logic        jump_int;
  logic        csr_int;

  always @(*) begin
    casez (opcode[6:0])
      //                        imm    alu_a   alu_b  wb       reg   mem   mem   branch jump  csr
      //                        sel    sel     sel    sel      write read  write
      //                       [13:11] [10:9]  [8]    [7:6]    [5]   [4]   [3]   [2]    [1]   [0]
      OPC_OP:     ctrl[13:0] = {IMM_I, A_RS1,  B_RS2, WB_ALU,  1'b1, 1'b0, 1'b0, 1'b0,  1'b0, 1'b0};
      OPC_OP_IMM: ctrl[13:0] = {IMM_I, A_RS1,  B_IMM, WB_ALU,  1'b1, 1'b0, 1'b0, 1'b0,  1'b0, 1'b0};
      OPC_LOAD:   ctrl[13:0] = {IMM_I, A_RS1,  B_IMM, WB_MEM,  1'b1, 1'b1, 1'b0, 1'b0,  1'b0, 1'b0};
      OPC_STORE:  ctrl[13:0] = {IMM_S, A_RS1,  B_IMM, WB_ALU,  1'b0, 1'b0, 1'b1, 1'b0,  1'b0, 1'b0};
      OPC_BRANCH: ctrl[13:0] = {IMM_B, A_PC,   B_IMM, WB_ALU,  1'b0, 1'b0, 1'b0, 1'b1,  1'b0, 1'b0};
      OPC_JAL:    ctrl[13:0] = {IMM_J, A_PC,   B_IMM, WB_PC4,  1'b1, 1'b0, 1'b0, 1'b0,  1'b1, 1'b0};
      OPC_JALR:   ctrl[13:0] = {IMM_I, A_RS1,  B_IMM, WB_PC4,  1'b1, 1'b0, 1'b0, 1'b0,  1'b1, 1'b0};
      OPC_LUI:    ctrl[13:0] = {IMM_U, A_ZERO, B_IMM, WB_ALU,  1'b1, 1'b0, 1'b0, 1'b0,  1'b0, 1'b0};
      OPC_AUIPC:  ctrl[13:0] = {IMM_U, A_PC,   B_IMM, WB_ALU,  1'b1, 1'b0, 1'b0, 1'b0,  1'b0, 1'b0};
      OPC_FENCE:  ctrl[13:0] = {IMM_I, A_RS1,  B_IMM, WB_ALU,  1'b0, 1'b0, 1'b0, 1'b0,  1'b0, 1'b0};
      OPC_SYSTEM: ctrl[13:0] = {IMM_I, A_RS1,  B_IMM, WB_ALU,  1'b1, 1'b0, 1'b0, 1'b0,  1'b0, 1'b1};
      default:    ctrl[13:0] = 14'bx; // Illegal: the outputs are blocked in Logic 5
    endcase
  end

  // Same order as the table columns
  assign {imm_sel[2:0], alu_a_sel[1:0], alu_b_sel, wb_sel[1:0], reg_write_int,
          mem_read_int, mem_write_int, branch_int, jump_int, csr_int} = ctrl[13:0];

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

  // Logic 3: CSR check
  // The CSR address is instr[31:20]. A CSR instruction is illegal if the CSR does not
  // exist, or if it writes a read-only CSR (address bits 11:10 = 11).
  // Set and clear with rs1 = 0 do not write.
  logic [11:0] csr_addr;
  logic        csr_trap;     // Trap and interrupt registers, misa
  logic        csr_counter;  // mcycle, minstret, counters 3 to 31, and their upper halves
  logic        csr_event;    // mhpmevent3 to 31, always 0
  logic        csr_id;       // mvendorid, marchid, mimpid, mhartid, mconfigptr
  logic        csr_exists;
  logic        csr_write;
  logic        csr_readonly;

  assign csr_addr[11:0] = {funct7[6:0], rs2[4:0]};
  assign csr_trap       = (csr_addr[11:0] == CSR_MSTATUS)  | (csr_addr[11:0] == CSR_MISA)
                        | (csr_addr[11:0] == CSR_MIE)      | (csr_addr[11:0] == CSR_MTVEC)
                        | (csr_addr[11:0] == CSR_MSTATUSH) | (csr_addr[11:0] == CSR_MSCRATCH)
                        | (csr_addr[11:0] == CSR_MEPC)     | (csr_addr[11:0] == CSR_MCAUSE)
                        | (csr_addr[11:0] == CSR_MTVAL)    | (csr_addr[11:0] == CSR_MIP);
  assign csr_counter    = ((csr_addr[11:5] == 7'b1011_000) | (csr_addr[11:5] == 7'b1011_100))
                        & (csr_addr[4:0] != 5'd1);                                // B00-B1F, B80-B9F
  assign csr_event      = (csr_addr[11:5] == 7'b0011_001) & (csr_addr[4:0] >= 5'd3); // 323-33F
  assign csr_id         = (csr_addr[11:0] >= 12'hF11) & (csr_addr[11:0] <= 12'hF15);
  assign csr_exists     = csr_trap | csr_counter | csr_event | csr_id;
  assign csr_write      = (funct3[1:0] == 2'b01) | (rs1[4:0] != 5'd0);
  assign csr_readonly   = csr_addr[11:10] == 2'b11;

  // Logic 4: Legal instruction check
  // One ok_ line per instruction group. The instruction is legal if any is 1.
  // Written as logic, not a case, because an unknown opcode must give 0, not x.
  logic f7_base;      // funct7 = 0000000
  logic f7_alt;       // funct7 = 0100000: sub, sra, srai
  logic f7_muldiv;    // funct7 = 0000001: multiply and divide
  logic ok_op;
  logic ok_mul;       // mul, mulh, mulhsu, mulhu: funct3 = 0 to 3
  logic ok_div;       // div, divu, rem, remu: funct3 = 4 to 7
  logic ok_op_imm;
  logic ok_load;
  logic ok_store;
  logic ok_branch;
  logic ok_jalr;
  logic ok_fence;
  logic ok_csr;
  logic ok_ecall;
  logic ok_ebreak;
  logic ok_mret;
  logic ok_wfi;
  logic system_fixed; // All bits except the opcode and instr[31:20] are 0
  logic ok_other;     // No funct3 or funct7 to check
  logic legal;

  assign f7_base   = funct7[6:0] == 7'b0000000;
  assign f7_alt    = funct7[6:0] == 7'b0100000;
  assign f7_muldiv = funct7[6:0] == 7'b0000001;

  assign ok_op     = is_op & (f7_base | (f7_alt & (f3_add_sub | f3_sr)));
  assign ok_mul    = is_op & f7_muldiv & ~funct3[2];
  assign ok_div    = is_op & f7_muldiv & funct3[2];
  assign ok_op_imm = is_op_imm & ((~f3_sll & ~f3_sr) | f7_base | (f7_alt & f3_sr));
  assign ok_load   = (opcode[6:0] == OPC_LOAD)   & (funct3[2:0] != 3'b011) & (funct3[2:1] != 2'b11);
  assign ok_store  = (opcode[6:0] == OPC_STORE)  & (funct3[2:0] <= 3'b010);
  assign ok_branch = (opcode[6:0] == OPC_BRANCH) & (funct3[2:1] != 2'b01);
  assign ok_jalr   = (opcode[6:0] == OPC_JALR)   & (funct3[2:0] == 3'b000);
  assign ok_fence  = (opcode[6:0] == OPC_FENCE)  & (funct3[2:1] == 2'b00);
  assign ok_csr    = (opcode[6:0] == OPC_SYSTEM) & (funct3[1:0] != 2'b00) & csr_exists & ~(csr_write & csr_readonly);

  // ecall, ebreak, mret and wfi have no operands: every bit is fixed
  assign system_fixed = (opcode[6:0] == OPC_SYSTEM) & (funct3[2:0] == 3'b000) & (rd[4:0] == 5'd0) & (rs1[4:0] == 5'd0);
  assign ok_ecall     = system_fixed & ({funct7[6:0], rs2[4:0]} == 12'h000);
  assign ok_ebreak    = system_fixed & ({funct7[6:0], rs2[4:0]} == 12'h001);
  assign ok_mret      = system_fixed & ({funct7[6:0], rs2[4:0]} == 12'h302);
  assign ok_wfi       = system_fixed & ({funct7[6:0], rs2[4:0]} == 12'h105);

  assign ok_other  = (opcode[6:0] == OPC_JAL) | (opcode[6:0] == OPC_LUI) | (opcode[6:0] == OPC_AUIPC);

  assign legal = ok_op | ok_mul | ok_div | ok_op_imm | ok_load | ok_store | ok_branch | ok_jalr | ok_fence | ok_csr
               | ok_ecall | ok_ebreak | ok_mret | ok_wfi | ok_other;

  // Logic 5: Outputs
  // An illegal instruction must not write a register or memory, or jump, so
  // these six signals are forced to 0.
  assign illegal   = ~legal;
  assign reg_write = legal & reg_write_int & ~system_fixed; // Not ecall, ebreak, mret, wfi
  assign mem_read  = legal & mem_read_int;
  assign mem_write = legal & mem_write_int;
  assign branch    = legal & branch_int;
  assign jump      = legal & jump_int;
  assign csr       = legal & csr_int & ~system_fixed;
  assign mul       = ok_mul;
  assign div       = ok_div;
  assign ecall     = ok_ecall;
  assign ebreak    = ok_ebreak;
  assign mret      = ok_mret;
  assign wfi       = ok_wfi;

  // Logic 6: Which source registers are used
  // The hazard unit needs this early in the clock cycle, so it is as simple as possible:
  // - Bits 1:0 of a valid opcode are always 11, so only bits 6:2 are compared
  // - It does not depend on legal
  // An illegal instruction may then wait for a register that it does not need, which does
  // no harm.
  // The rs1 field of csrrwi, csrrsi and csrrci (funct3[2] = 1) is a constant.
  logic [4:0] group; // Instruction group

  assign group[4:0] = opcode[6:2];

  assign uses_rs1 = (group[4:0] == OPC_OP[6:2])     | (group[4:0] == OPC_OP_IMM[6:2])
                  | (group[4:0] == OPC_LOAD[6:2])   | (group[4:0] == OPC_STORE[6:2])
                  | (group[4:0] == OPC_BRANCH[6:2]) | (group[4:0] == OPC_JALR[6:2])
                  | ((group[4:0] == OPC_SYSTEM[6:2]) & ~funct3[2]);
  assign uses_rs2 = (group[4:0] == OPC_OP[6:2])     | (group[4:0] == OPC_STORE[6:2])
                  | (group[4:0] == OPC_BRANCH[6:2]);

endmodule
