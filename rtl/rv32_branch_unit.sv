//------------------------------------------------------------------------------
// Block       : rv32_branch_unit
// Type        : Combinational
// Instantiates: None
// Description :
//   Decides whether the CPU jumps. Compares rs1 with rs2 as selected by funct3
//   and sets pc_sel:
//   - jal, jalr          : always 1
//   - conditional branch : 1 if the comparison is true
//   - anything else      : 0, continue at PC + 4
//   The jump target itself comes from the ALU.
//------------------------------------------------------------------------------
module rv32_branch_unit # (
  parameter DATA_WIDTH = 32
)(
  input  logic [DATA_WIDTH-1:0] rs1_data, // First value to compare
  input  logic [DATA_WIDTH-1:0] rs2_data, // Second value to compare
  input  logic [2:0]            funct3,   // Which comparison
  input  logic                  branch,   // Conditional branch, from the decoder
  input  logic                  jump,     // jal or jalr, from the decoder
  output logic                  pc_sel    // 1: jump to the target, 0: PC + 4
);

  logic eq;        // rs1 == rs2
  logic lt_s;      // rs1 < rs2, signed
  logic lt_u;      // rs1 < rs2, unsigned
  logic condition; // The selected comparison is true

  // Logic 1: Comparisons
  // Three comparisons are enough for all six branches, because the other three
  // are their opposites.
  assign eq   = rs1_data[DATA_WIDTH-1:0] == rs2_data[DATA_WIDTH-1:0];
  assign lt_s = $signed(rs1_data[DATA_WIDTH-1:0]) < $signed(rs2_data[DATA_WIDTH-1:0]);
  assign lt_u = rs1_data[DATA_WIDTH-1:0] < rs2_data[DATA_WIDTH-1:0];

  // Logic 2: Condition select
  // funct3 says which branch it is. An opposite is made with ~, for example bge
  // (greater or equal) is "not less than".
  always @(*) begin
    casez (funct3[2:0])
      3'b000:  condition = eq;    // beq
      3'b001:  condition = ~eq;   // bne
      3'b100:  condition = lt_s;  // blt
      3'b101:  condition = ~lt_s; // bge
      3'b110:  condition = lt_u;  // bltu
      3'b111:  condition = ~lt_u; // bgeu
      default: condition = 1'bx;  // Not a branch: branch is 0, so unused
    endcase
  end

  // Logic 3: Jump decision
  // jump = 1 always jumps. branch = 1 jumps only if the condition is true. If
  // both are 0, condition is ignored and the CPU continues at PC + 4.
  assign pc_sel = jump | (branch & condition);

endmodule
