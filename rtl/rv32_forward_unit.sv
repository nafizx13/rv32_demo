//------------------------------------------------------------------------------
// Block       : rv32_forward_unit
// Type        : Combinational
// Instantiates: None
// Description :
//   Finds out where the newest value of rs1 and rs2 will be when the instruction in
//   decode reaches execute, one clock cycle later. By then, the older instructions
//   have moved on by one stage too:
//   - 1 instruction ahead : in execute now, in memory then
//   - 2 instructions ahead: in memory now, in write-back then
//   - 3 instructions ahead: not here, the bypass in rv32_regfile does it now
//   The answer is stored in rv32_id_ex_reg. So execute can use it at once, without
//   comparing register numbers first. That makes the clock faster.
//   Only ALU results are forwarded. The hazard unit makes sure that an instruction
//   does not go to execute while a value that it needs is still being loaded.
//------------------------------------------------------------------------------
module rv32_forward_unit
  import rv32_pkg::*;
(
  input  logic [4:0] id_rs1,        // First source register of the instruction in decode
  input  logic [4:0] id_rs2,        // Its second source register
  input  logic       ex_reg_write,  // The instruction in execute writes a register
  input  logic [4:0] ex_rd,         // Its destination register
  input  logic       mem_reg_write, // The instruction in memory writes a register
  input  logic [4:0] mem_rd,        // Its destination register
  output logic [1:0] id_rs1_sel,    // Where rs1 will come from, FWD_*
  output logic [1:0] id_rs2_sel     // Where rs2 will come from, FWD_*
);

  // Logic 1: Which stages have a value to give?
  // x0 is excluded: a write to it is ignored, so it must stay 0.
  // If the instruction in execute causes a trap, it writes nothing. But then the
  // instruction in decode is thrown away, so the answer does not matter.
  logic ex_gives;
  logic mem_gives;

  assign ex_gives  = ex_reg_write  & (ex_rd[4:0]  != 5'd0);
  assign mem_gives = mem_reg_write & (mem_rd[4:0] != 5'd0);

  // Logic 2: Is it the register that decode needs?
  logic rs1_in_ex;
  logic rs1_in_mem;
  logic rs2_in_ex;
  logic rs2_in_mem;

  assign rs1_in_ex  = ex_gives  & (ex_rd[4:0]  == id_rs1[4:0]);
  assign rs1_in_mem = mem_gives & (mem_rd[4:0] == id_rs1[4:0]);
  assign rs2_in_ex  = ex_gives  & (ex_rd[4:0]  == id_rs2[4:0]);
  assign rs2_in_mem = mem_gives & (mem_rd[4:0] == id_rs2[4:0]);

  // Logic 3: The newest value wins
  // If both stages write the same register, the one in execute is newer.
  logic [1:0] rs1_older; // Without looking at the execute stage
  logic [1:0] rs2_older;

  assign rs1_older[1:0]  = rs1_in_mem ? FWD_WB  : FWD_REG;
  assign rs2_older[1:0]  = rs2_in_mem ? FWD_WB  : FWD_REG;
  assign id_rs1_sel[1:0] = rs1_in_ex  ? FWD_MEM : rs1_older[1:0];
  assign id_rs2_sel[1:0] = rs2_in_ex  ? FWD_MEM : rs2_older[1:0];

endmodule
