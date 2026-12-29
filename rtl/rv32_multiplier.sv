//------------------------------------------------------------------------------
// Block       : rv32_multiplier
// Type        : Sequential
// Instantiates: dff
// Description :
//   Multiplies two 32-bit numbers in three clock cycles:
//     Cycle 1, MUL_IDLE : store both numbers
//     Cycle 2, MUL_BUSY : multiply, and store the half of the result that is needed
//     Cycle 3, MUL_DONE : the result is ready, and stays until the instruction leaves
//   The instruction waits in execute during cycles 1 and 2.
//
//   The numbers must be stored in cycle 1. They can be forwarded from the instructions
//   in memory and write-back, which move on while the multiplication waits.
//
//   A product has 64 bits, but a register only 32. So there are four instructions:
//     funct3  Instruction  Half   rs1       rs2
//     000     mul          lower  any       any
//     001     mulh         upper  signed    signed
//     010     mulhsu       upper  signed    unsigned
//     011     mulhu        upper  unsigned  unsigned
//   The lower half is the same for signed and unsigned numbers.
//------------------------------------------------------------------------------
module rv32_multiplier
  import rv32_pkg::*;
(
  input  logic        clk,       // Clock
  input  logic        rst_n,     // Active-low asynchronous reset
  input  logic        mul,       // A multiply instruction is in execute
  input  logic        leave,     // It leaves execute at the next clock edge
  input  logic [2:0]  funct3,    // Which multiply instruction, see above
  input  logic [31:0] rs1_value, // First number, only valid in cycle 1
  input  logic [31:0] rs2_value, // Second number, only valid in cycle 1
  output logic        done,      // 1: result is ready
  output logic [31:0] result     // Lower or upper half of the product
);

  // Logic 1: State
  // An interrupt can replace the instruction in any cycle. Then leave is 1 before the
  // result is ready, and the multiplication starts again after the trap handler.
  logic [1:0] state;
  logic [1:0] state_step; // Next state if the instruction stays in execute
  logic [1:0] state_next;

  always @(*) begin
    casez (state[1:0])
      MUL_IDLE: state_step[1:0] = mul ? MUL_BUSY : MUL_IDLE;
      MUL_BUSY: state_step[1:0] = MUL_DONE;
      MUL_DONE: state_step[1:0] = MUL_DONE;
      default:  state_step[1:0] = 2'bx;
    endcase
  end

  assign state_next[1:0] = leave ? MUL_IDLE : state_step[1:0];

  dff # (
    .FLOP_WIDTH  ( 2        ),
    .RESET_VALUE ( MUL_IDLE )
  ) u_state (
    .clk   ( clk             ),
    .rst_n ( rst_n           ),
    .en    ( 1'b1            ),
    .d     ( state_next[1:0] ),
    .q     ( state[1:0]      )
  );

  assign done = state[1:0] == MUL_DONE;

  // Logic 2: Cycle 1, store the numbers
  // One more bit in front makes a single signed multiplication enough for all four
  // instructions: it is the sign of a signed number, and 0 for an unsigned one.
  logic        rs1_signed;
  logic        rs2_signed;
  logic        load;
  logic [32:0] a;
  logic [32:0] b;
  logic [32:0] a_q;
  logic [32:0] b_q;

  assign rs1_signed = funct3[1:0] != 2'b11; // Not mulhu
  assign rs2_signed = funct3[1:0] == 2'b01; // Only mulh
  assign a[32:0]    = {rs1_signed & rs1_value[31], rs1_value[31:0]};
  assign b[32:0]    = {rs2_signed & rs2_value[31], rs2_value[31:0]};
  assign load       = mul & (state[1:0] == MUL_IDLE);

  dff # (
    .FLOP_WIDTH  ( 33    ),
    .RESET_VALUE ( 33'd0 )
  ) u_a (
    .clk   ( clk       ),
    .rst_n ( rst_n     ),
    .en    ( load      ),
    .d     ( a[32:0]   ),
    .q     ( a_q[32:0] )
  );

  dff # (
    .FLOP_WIDTH  ( 33    ),
    .RESET_VALUE ( 33'd0 )
  ) u_b (
    .clk   ( clk       ),
    .rst_n ( rst_n     ),
    .en    ( load      ),
    .d     ( b[32:0]   ),
    .q     ( b_q[32:0] )
  );

  // Logic 3: Cycle 2, multiply
  // An FPGA has ready-made multipliers, and synthesis uses them for the *.
  // 33 x 33 bits give 66 bits. The upper two are copies of the sign and not needed.
  logic        upper;    // 1: upper half of the product
  logic        multiply;
  logic [65:0] product;
  logic [31:0] half;

  assign product[65:0] = $signed(a_q[32:0]) * $signed(b_q[32:0]);
  assign upper         = funct3[1:0] != 2'b00;
  assign half[31:0]    = upper ? product[63:32] : product[31:0];
  assign multiply      = state[1:0] == MUL_BUSY;

  dff # (
    .FLOP_WIDTH  ( 32    ),
    .RESET_VALUE ( 32'd0 )
  ) u_result (
    .clk   ( clk          ),
    .rst_n ( rst_n        ),
    .en    ( multiply     ),
    .d     ( half[31:0]   ),
    .q     ( result[31:0] )
  );

endmodule
