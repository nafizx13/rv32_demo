//------------------------------------------------------------------------------
// Block       : rv32_hazard_unit
// Type        : Combinational
// Instantiates: None
// Description :
//   Keeps the pipeline correct, in two situations:
//   - Stall: the instruction in decode needs the value of a load that is now in
//     execute or memory. It waits until the load is in write-back, and bubbles go
//     into execute.
//   - Flush: the instruction in execute jumps. The two instructions after it were
//     fetched by mistake and are thrown away.
//   All other results come in time through the forwarding unit. A loaded value is
//   not forwarded to the ALU, because memory and ALU in one cycle would make the
//   clock slow. The register file passes it on in write-back (bypass).
//------------------------------------------------------------------------------
module rv32_hazard_unit
  import rv32_pkg::*;
(
  input  logic        pipe_en,      // 0: a memory is not ready, the whole pipeline stands still
  input  logic        id_valid,     // There is an instruction in decode
  input  logic        id_illegal,   // It is not valid
  input  logic [4:0]  id_rs1,       // Its first source register
  input  logic [4:0]  id_rs2,       // Its second source register
  input  logic [1:0]  id_alu_a_sel, // ALU input A, A_*
  input  logic        id_alu_b_sel, // ALU input B, B_*
  input  logic        id_mem_write, // It is a store
  input  logic        id_branch,    // It is a conditional branch
  input  logic        ex_mem_read,  // The instruction in execute is a load
  input  logic [4:0]  ex_rd,        // Its destination register
  input  logic        mem_mem_read, // The instruction in memory is a load
  input  logic [4:0]  mem_rd,       // Its destination register
  input  logic        ex_pc_sel,    // The instruction in execute jumps
  output logic        fetch_en,     // 0: PC, instruction memory and IF/ID keep their value
  output logic        id_flush,     // 1: throw away the fetched instruction
  output logic        ex_bubble     // 1: put an empty instruction into execute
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

  // Logic 2: Is the register one that is being loaded?
  // If the instruction in execute overwrites a register that the one in memory is
  // loading, decode waits one cycle although it would not have to. That is rare,
  // and the result is still correct.
  logic rs1_loading;
  logic rs2_loading;

  assign rs1_loading = (ex_mem_read  & (ex_rd[4:0]  == id_rs1[4:0]))
                     | (mem_mem_read & (mem_rd[4:0] == id_rs1[4:0]));
  assign rs2_loading = (ex_mem_read  & (ex_rd[4:0]  == id_rs2[4:0]))
                     | (mem_mem_read & (mem_rd[4:0] == id_rs2[4:0]));

  // Logic 3: Stall
  logic stall;

  assign stall = (needs_rs1 & rs1_loading) | (needs_rs2 & rs2_loading);

  // Logic 4: Outputs
  // A jump is more important than a stall: the waiting instruction is one of the
  // two that are thrown away, and the PC must take the jump target now.
  // pipe_en = 0 is the most important: then nothing moves at all. id_flush and
  // ex_bubble do not need it, because their registers have it as an enable.
  assign fetch_en  = pipe_en & (~stall | ex_pc_sel);
  assign id_flush  = ex_pc_sel;
  assign ex_bubble = ~id_valid | stall | ex_pc_sel;

endmodule
