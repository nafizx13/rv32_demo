//------------------------------------------------------------------------------
// Block       : rv32_alu
// Type        : Combinational
// Instantiates: None
// Description :
//   Arithmetic logic unit. Performs one of the 10 RV32I operations on a and b,
//   selected by alu_op: add, sub, sll, slt, sltu, xor, srl, sra, or, and.
//   Besides arithmetic instructions, it computes:
//   - load and store addresses (rs1 + imm)
//   - branch and jal targets   (PC + imm)
//   - jalr targets             (rs1 + imm)
//   Add and subtract wrap around; there are no carry or overflow flags.
//------------------------------------------------------------------------------
module rv32_alu
  import rv32_pkg::*;
# (
  parameter DATA_WIDTH = 32
)(
  input  logic [DATA_WIDTH-1:0] a,      // Operand A
  input  logic [DATA_WIDTH-1:0] b,      // Operand B
  input  logic [3:0]            alu_op, // Operation, ALU_* in rv32_pkg
  output logic [DATA_WIDTH-1:0] result  // Result
);

  // Shift amount width. $clog2(32) = 5, because 5 bits can count from 0 to 31.
  localparam SHAMT_WIDTH = $clog2(DATA_WIDTH);

  logic [SHAMT_WIDTH-1:0] shamt; // Shifts use only the low bits of b
  logic                   lt_s;  // a < b, signed
  logic                   lt_u;  // a < b, unsigned
  logic [DATA_WIDTH-1:0]  sra;   // Shift right, copy the sign bit

  // Logic 1: Shift amount
  // A 32-bit value can shift by 0 to 31, so only the low 5 bits of b are used.
  assign shamt[SHAMT_WIDTH-1:0] = b[SHAMT_WIDTH-1:0];

  // Logic 2: Less-than comparisons
  // The same bits can give different answers: 32'hFFFF_FFF8 is -8 when signed
  // but a very large number when unsigned.
  assign lt_s                   = $signed(a[DATA_WIDTH-1:0]) < $signed(b[DATA_WIDTH-1:0]);
  assign lt_u                   = a[DATA_WIDTH-1:0] < b[DATA_WIDTH-1:0];

  // Logic 3: Arithmetic shift right
  // >>> fills the left side with the sign bit, but only if a is signed. This
  // keeps a negative number negative.
  assign sra[DATA_WIDTH-1:0]    = $signed(a[DATA_WIDTH-1:0]) >>> shamt[SHAMT_WIDTH-1:0];

  // Logic 4: Operation select
  // A 10-to-1 selection: alu_op picks which operation drives result. An unused
  // code gives x, so a wrong alu_op is easy to see in simulation.
  always @(*) begin
    casez (alu_op[3:0])
      ALU_ADD:  result[DATA_WIDTH-1:0] = a[DATA_WIDTH-1:0] + b[DATA_WIDTH-1:0];
      ALU_SUB:  result[DATA_WIDTH-1:0] = a[DATA_WIDTH-1:0] - b[DATA_WIDTH-1:0];
      ALU_SLL:  result[DATA_WIDTH-1:0] = a[DATA_WIDTH-1:0] << shamt[SHAMT_WIDTH-1:0];
      ALU_SLT:  result[DATA_WIDTH-1:0] = {{(DATA_WIDTH-1){1'b0}}, lt_s};
      ALU_SLTU: result[DATA_WIDTH-1:0] = {{(DATA_WIDTH-1){1'b0}}, lt_u};
      ALU_XOR:  result[DATA_WIDTH-1:0] = a[DATA_WIDTH-1:0] ^ b[DATA_WIDTH-1:0];
      ALU_SRL:  result[DATA_WIDTH-1:0] = a[DATA_WIDTH-1:0] >> shamt[SHAMT_WIDTH-1:0];
      ALU_SRA:  result[DATA_WIDTH-1:0] = sra[DATA_WIDTH-1:0];
      ALU_OR:   result[DATA_WIDTH-1:0] = a[DATA_WIDTH-1:0] | b[DATA_WIDTH-1:0];
      ALU_AND:  result[DATA_WIDTH-1:0] = a[DATA_WIDTH-1:0] & b[DATA_WIDTH-1:0];
      default:  result[DATA_WIDTH-1:0] = {DATA_WIDTH{1'bx}};
    endcase
  end

endmodule
