//------------------------------------------------------------------------------
// Block       : rv32_forward_unit
// Type        : Combinational
// Instantiates: None
// Description :
//   Finds the newest value of rs1 and rs2 for the instruction in execute. Decode
//   may have read a register before an earlier instruction wrote it. Then the
//   value is taken directly from that instruction:
//   - 1 instruction ahead : it is in memory now
//   - 2 instructions ahead: it is in write-back now
//   - 3 instructions ahead: not here, the bypass in rv32_regfile has done it
//   Only ALU results are forwarded. The hazard unit makes sure that nobody in
//   execute needs a value that is still being loaded.
//------------------------------------------------------------------------------
module rv32_forward_unit
  import rv32_pkg::*;
(
  input  logic [4:0] ex_rs1,        // First source register of the instruction in execute
  input  logic [4:0] ex_rs2,        // Its second source register
  input  logic       mem_reg_write, // The instruction in memory writes a register
  input  logic [4:0] mem_rd,        // Its destination register
  input  logic       wb_reg_write,  // The instruction in write-back writes a register
  input  logic [4:0] wb_rd,         // Its destination register
  output logic [1:0] ex_rs1_sel,    // Where rs1 comes from, FWD_*
  output logic [1:0] ex_rs2_sel     // Where rs2 comes from, FWD_*
);

  // Logic 1: Which stages have a value to give?
  // x0 is excluded: a write to it is ignored, so it must stay 0.
  logic mem_gives;
  logic wb_gives;

  assign mem_gives = mem_reg_write & (mem_rd[4:0] != 5'd0);
  assign wb_gives  = wb_reg_write  & (wb_rd[4:0]  != 5'd0);

  // Logic 2: Is it the register that execute needs?
  logic rs1_in_mem;
  logic rs1_in_wb;
  logic rs2_in_mem;
  logic rs2_in_wb;

  assign rs1_in_mem = mem_gives & (mem_rd[4:0] == ex_rs1[4:0]);
  assign rs1_in_wb  = wb_gives  & (wb_rd[4:0]  == ex_rs1[4:0]);
  assign rs2_in_mem = mem_gives & (mem_rd[4:0] == ex_rs2[4:0]);
  assign rs2_in_wb  = wb_gives  & (wb_rd[4:0]  == ex_rs2[4:0]);

  // Logic 3: The newest value wins
  // If both stages write the same register, the one in memory is newer.
  logic [1:0] rs1_older; // Without looking at the memory stage
  logic [1:0] rs2_older;

  assign rs1_older[1:0]  = rs1_in_wb  ? FWD_WB  : FWD_REG;
  assign rs2_older[1:0]  = rs2_in_wb  ? FWD_WB  : FWD_REG;
  assign ex_rs1_sel[1:0] = rs1_in_mem ? FWD_MEM : rs1_older[1:0];
  assign ex_rs2_sel[1:0] = rs2_in_mem ? FWD_MEM : rs2_older[1:0];

endmodule
