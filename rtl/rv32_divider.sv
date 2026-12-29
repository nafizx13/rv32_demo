//------------------------------------------------------------------------------
// Block       : rv32_divider
// Type        : Sequential
// Instantiates: dff
// Description :
//   Divides two 32-bit numbers in 34 clock cycles:
//     Cycle 1,       DIV_IDLE : store both numbers without their signs
//     Cycle 2 to 33, DIV_BUSY : calculate one bit of the quotient per cycle
//     Cycle 34,      DIV_DONE : the result is ready, and stays until the instruction leaves
//   The instruction waits in execute during cycles 1 to 33.
//
//   It works like long division on paper, but with binary digits. Example, 13 / 3:
//     1101 / 11   Take the digits of 1101 from the left, one per step:
//     1           11 does not fit                  -> quotient digit 0, remainder 1
//     11          11 fits, 11 - 11 = 0             -> quotient digit 1, remainder 0
//     00          11 does not fit                  -> quotient digit 0, remainder 0
//     001         11 does not fit                  -> quotient digit 0, remainder 1
//     Result: quotient 0100 = 4, remainder 1
//
//   There are four instructions:
//     funct3  Instruction  Result     Numbers
//     100     div          quotient   signed
//     101     divu         quotient   unsigned
//     110     rem          remainder  signed
//     111     remu         remainder  unsigned
//   Two special cases, which cause no trap:
//     Division by 0 : the quotient is all ones, and the remainder is the dividend
//     -2^31 / -1    : the quotient is -2^31, and the remainder is 0
//------------------------------------------------------------------------------
module rv32_divider
  import rv32_pkg::*;
(
  input  logic        clk,       // Clock
  input  logic        rst_n,     // Active-low asynchronous reset
  input  logic        div,       // A divide instruction is in execute
  input  logic        leave,     // It leaves execute at the next clock edge
  input  logic [2:0]  funct3,    // Which divide instruction, see above
  input  logic [31:0] rs1_value, // Dividend, only valid in cycle 1
  input  logic [31:0] rs2_value, // Divisor, only valid in cycle 1
  output logic        done,      // 1: result is ready
  output logic [31:0] result     // Quotient or remainder
);

  // Logic 1: State
  // An interrupt can replace the instruction in any cycle. Then leave is 1 before the
  // result is ready, and the division starts again after the trap handler.
  logic [1:0] state;
  logic [1:0] state_step; // Next state if the instruction stays in execute
  logic [1:0] state_next;
  logic       last_step;  // From Logic 2

  always @(*) begin
    casez (state[1:0])
      DIV_IDLE: state_step[1:0] = div ? DIV_BUSY : DIV_IDLE;
      DIV_BUSY: state_step[1:0] = last_step ? DIV_DONE : DIV_BUSY;
      DIV_DONE: state_step[1:0] = DIV_DONE;
      default:  state_step[1:0] = 2'bx;
    endcase
  end

  assign state_next[1:0] = leave ? DIV_IDLE : state_step[1:0];

  dff # (
    .FLOP_WIDTH  ( 2        ),
    .RESET_VALUE ( DIV_IDLE )
  ) u_state (
    .clk   ( clk             ),
    .rst_n ( rst_n           ),
    .en    ( 1'b1            ),
    .d     ( state_next[1:0] ),
    .q     ( state[1:0]      )
  );

  logic load; // Cycle 1
  logic step; // Cycles 2 to 33

  assign load = div & (state[1:0] == DIV_IDLE);
  assign step = state[1:0] == DIV_BUSY;
  assign done = state[1:0] == DIV_DONE;

  // Logic 2: Step counter
  // Counts the 32 steps. Outside of DIV_BUSY it is 0, so the next division starts right.
  logic [4:0] count;
  logic [4:0] count_next;

  assign count_next[4:0] = step ? count[4:0] + 5'd1 : 5'd0;
  assign last_step       = count[4:0] == 5'd31;

  dff # (
    .FLOP_WIDTH  ( 5    ),
    .RESET_VALUE ( 5'd0 )
  ) u_count (
    .clk   ( clk             ),
    .rst_n ( rst_n           ),
    .en    ( 1'b1            ),
    .d     ( count_next[4:0] ),
    .q     ( count[4:0]      )
  );

  // Logic 3: Cycle 1, signs
  // The steps work with unsigned numbers. So negative numbers are made positive first,
  // and the result gets its sign at the end (Logic 6):
  // - The quotient is negative if the signs are different: -7 / 2 = -3
  // - The remainder has the sign of the dividend:          -7 rem 2 = -1
  // Division by 0 must give all ones. The steps do that, but the sign must not change it.
  logic        is_signed;
  logic        rs1_negative;
  logic        rs2_negative;
  logic        rs2_zero;
  logic [31:0] dividend_abs;
  logic [31:0] divisor_abs;
  logic [1:0]  negate;   // {quotient, remainder}. 1: must become negative
  logic [1:0]  negate_q;
  logic [31:0] divisor;

  assign is_signed          = ~funct3[0];
  assign rs1_negative       = is_signed & rs1_value[31];
  assign rs2_negative       = is_signed & rs2_value[31];
  assign rs2_zero           = rs2_value[31:0] == 32'd0;
  assign dividend_abs[31:0] = rs1_negative ? 32'd0 - rs1_value[31:0] : rs1_value[31:0];
  assign divisor_abs[31:0]  = rs2_negative ? 32'd0 - rs2_value[31:0] : rs2_value[31:0];
  assign negate[1]          = (rs1_negative ^ rs2_negative) & ~rs2_zero;
  assign negate[0]          = rs1_negative;

  dff # (
    .FLOP_WIDTH  ( 2    ),
    .RESET_VALUE ( 2'd0 )
  ) u_negate (
    .clk   ( clk           ),
    .rst_n ( rst_n         ),
    .en    ( load          ),
    .d     ( negate[1:0]   ),
    .q     ( negate_q[1:0] )
  );

  dff # (
    .FLOP_WIDTH  ( 32    ),
    .RESET_VALUE ( 32'd0 )
  ) u_divisor (
    .clk   ( clk               ),
    .rst_n ( rst_n             ),
    .en    ( load              ),
    .d     ( divisor_abs[31:0] ),
    .q     ( divisor[31:0]     )
  );

  // Logic 4: One step
  // Take the next digit of the dividend, and look if the divisor fits. The difference has
  // one more bit than the numbers: it is 1 if the divisor was too large.
  logic [31:0] remainder;
  logic [31:0] quotient;   // See Logic 5
  logic [32:0] partial;    // Remainder with the next digit behind it
  logic [32:0] difference;
  logic        fits;
  logic [31:0] remainder_step;
  logic [31:0] quotient_step;

  assign partial[32:0]        = {remainder[31:0], quotient[31]};
  assign difference[32:0]     = partial[32:0] - {1'b0, divisor[31:0]};
  assign fits                 = ~difference[32];
  assign remainder_step[31:0] = fits ? difference[31:0] : partial[31:0];
  assign quotient_step[31:0]  = {quotient[30:0], fits};

  // Logic 5: Remainder and quotient
  // The quotient register starts with the dividend. Every step takes one digit out on the
  // left and puts one digit of the quotient in on the right, so one register is enough.
  logic        update;
  logic [31:0] remainder_next;
  logic [31:0] quotient_next;

  assign update               = load | step;
  assign remainder_next[31:0] = load ? 32'd0 : remainder_step[31:0];
  assign quotient_next[31:0]  = load ? dividend_abs[31:0] : quotient_step[31:0];

  dff # (
    .FLOP_WIDTH  ( 32    ),
    .RESET_VALUE ( 32'd0 )
  ) u_remainder (
    .clk   ( clk                  ),
    .rst_n ( rst_n                ),
    .en    ( update               ),
    .d     ( remainder_next[31:0] ),
    .q     ( remainder[31:0]      )
  );

  dff # (
    .FLOP_WIDTH  ( 32    ),
    .RESET_VALUE ( 32'd0 )
  ) u_quotient (
    .clk   ( clk                 ),
    .rst_n ( rst_n               ),
    .en    ( update              ),
    .d     ( quotient_next[31:0] ),
    .q     ( quotient[31:0]      )
  );

  // Logic 6: Cycle 34, choose the result and give it its sign
  logic        want_remainder;
  logic        result_negate;
  logic [31:0] result_abs;

  assign want_remainder   = funct3[1];
  assign result_abs[31:0] = want_remainder ? remainder[31:0] : quotient[31:0];
  assign result_negate    = want_remainder ? negate_q[0] : negate_q[1];
  assign result[31:0]     = result_negate ? 32'd0 - result_abs[31:0] : result_abs[31:0];

endmodule
