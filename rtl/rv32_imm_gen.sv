//------------------------------------------------------------------------------
// Block       : rv32_imm_gen
// Type        : Combinational
// Instantiates: None
// Description :
//   Immediate generator. Collects the constant's bits from the instruction,
//   puts them in order and extends them to 32 bits. imm_sel selects the
//   format: I, S, B, U or J.
//   The input is the instruction without its opcode: connect instr[31:7].
//   So bit N here is bit N+7 of the full instruction.
//------------------------------------------------------------------------------
module rv32_imm_gen
  import rv32_pkg::*;
(
  input  logic [24:0] instr,   // Instruction bits 31:7
  input  logic [2:0]  imm_sel, // Immediate format, IMM_* in rv32_pkg
  output logic [31:0] imm      // 32-bit immediate
);

  // Logic 1: Sign extension
  // instr[24] is the sign bit of the constant. It is copied into the upper bits
  // so negative values stay negative (-1 becomes 32'hFFFF_FFFF, not
  // 32'h0000_0FFF).
  //
  // Logic 2: Format select
  // The constant is stored in different places in each format. imm_sel picks
  // the line that collects its bits in the right order.
  always @(*) begin
    casez (imm_sel[2:0])
      // I: 12 bits in one piece (addi, lw, jalr)
      IMM_I:   imm[31:0] = {{20{instr[24]}}, instr[24:13]};
      // S: 12 bits in two pieces, because rd's place holds the low 5 bits (sw)
      IMM_S:   imm[31:0] = {{20{instr[24]}}, instr[24:18], instr[4:0]};
      // B: like S, but bit 11 moves and bit 0 is always 0 (beq)
      IMM_B:   imm[31:0] = {{19{instr[24]}}, instr[24], instr[0], instr[23:18], instr[4:1], 1'b0};
      // U: 20 upper bits, so no sign extension; low 12 bits are 0 (lui, auipc)
      IMM_U:   imm[31:0] = {instr[24:5], 12'd0};
      // J: 20 bits in mixed order, and bit 0 is always 0 (jal)
      IMM_J:   imm[31:0] = {{11{instr[24]}}, instr[24], instr[12:5], instr[13], instr[23:14], 1'b0};
      default: imm[31:0] = 32'bx;
    endcase
  end

endmodule
