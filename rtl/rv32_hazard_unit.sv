//------------------------------------------------------------------------------
// Block       : rv32_hazard_unit
// Type        : Combinational
// Instantiates: None
// Description :
//   Keeps the pipeline correct, in two situations:
//   - Stall: the instruction in decode needs a register that an earlier instruction
//     has not written yet. It waits, and bubbles go into execute.
//   - Flush: the instruction in execute jumps. The two instructions after it were
//     fetched by mistake and are thrown away.
//   This version has no forwarding: decode waits until the value is in the register
//   file. The register file gives the old value while it is being written, so decode
//   also waits for an instruction in write-back.
//------------------------------------------------------------------------------
module rv32_hazard_unit
  import rv32_pkg::*;
(
  input  logic        id_valid,      // There is an instruction in decode
  input  logic        id_illegal,    // It is not valid
  input  logic [4:0]  id_rs1,        // Its first source register
  input  logic [4:0]  id_rs2,        // Its second source register
  input  logic [1:0]  id_alu_a_sel,  // ALU input A, A_*
  input  logic        id_alu_b_sel,  // ALU input B, B_*
  input  logic        id_mem_write,  // It is a store
  input  logic        id_branch,     // It is a conditional branch
  input  logic        ex_reg_write,  // The instruction in execute writes a register
  input  logic [4:0]  ex_rd,         // Its destination register
  input  logic        mem_reg_write, // The instruction in memory writes a register
  input  logic [4:0]  mem_rd,        // Its destination register
  input  logic        wb_reg_write,  // The instruction in write-back writes a register
  input  logic [4:0]  wb_rd,         // Its destination register
  input  logic        ex_pc_sel,     // The instruction in execute jumps
  output logic        fetch_en,      // 0: PC, instruction memory and IF/ID keep their value
  output logic        id_flush,      // 1: throw away the fetched instruction
  output logic        ex_bubble      // 1: put an empty instruction into execute
);

  // Logic 1: Which registers does the instruction in decode need?
  //   rs1: ALU input A, or a branch comparison
  //   rs2: ALU input B, a branch comparison, or the value of a store
  // Other instructions have a part of their constant in these bits, and must not
  // wait. x0 is always 0, so nobody waits for it.
  logic valid;
  logic needs_rs1;
  logic needs_rs2;

  assign valid     = id_valid & ~id_illegal;
  assign needs_rs1 = valid & (id_rs1[4:0] != 5'd0) & ((id_alu_a_sel[1:0] == A_RS1) | id_branch);
  assign needs_rs2 = valid & (id_rs2[4:0] != 5'd0) & ((id_alu_b_sel == B_RS2) | id_branch | id_mem_write);

  // Logic 2: Is the register still on its way?
  // Compares it with the destination of the three instructions ahead.
  logic rs1_busy;
  logic rs2_busy;

  assign rs1_busy = (ex_reg_write  & (ex_rd[4:0]  == id_rs1[4:0]))
                  | (mem_reg_write & (mem_rd[4:0] == id_rs1[4:0]))
                  | (wb_reg_write  & (wb_rd[4:0]  == id_rs1[4:0]));
  assign rs2_busy = (ex_reg_write  & (ex_rd[4:0]  == id_rs2[4:0]))
                  | (mem_reg_write & (mem_rd[4:0] == id_rs2[4:0]))
                  | (wb_reg_write  & (wb_rd[4:0]  == id_rs2[4:0]));

  // Logic 3: Stall
  logic stall;

  assign stall = (needs_rs1 & rs1_busy) | (needs_rs2 & rs2_busy);

  // Logic 4: Outputs
  // A jump is more important than a stall: the waiting instruction is one of the
  // two that are thrown away, and the PC must take the jump target now.
  assign fetch_en  = ~stall | ex_pc_sel;
  assign id_flush  = ex_pc_sel;
  assign ex_bubble = ~id_valid | stall | ex_pc_sel;

endmodule
