//------------------------------------------------------------------------------
// Block       : rv32_random_wait
// Type        : Sequential
// Instantiates: dff
// Description :
//   Only for simulation. Makes a memory slow: after every access, ready stays 0
//   for 0 to 3 clock cycles. This tests that the CPU can wait for a memory, as it
//   must for a bus. A bus does not allow a new access while ready = 0. If the CPU
//   does it, ready becomes x, and every test fails.
//   The memories use it only when RV32_RANDOM_WAIT is defined. The numbers look
//   random, but every run gives the same ones, so an error can be repeated.
//------------------------------------------------------------------------------
module rv32_random_wait # (
  parameter [15:0] SEED = 16'hACE1 // Any value except 0
)(
  input  logic clk,   // Clock
  input  logic rst_n, // Active-low asynchronous reset
  input  logic start, // The memory takes a new access at this clock edge
  output logic ready  // 1: the last access is finished
);

  // Logic 1: Random number
  // A shift register with feedback (LFSR). It changes in every clock cycle.
  logic [15:0] random;
  logic [15:0] random_next;
  logic        feedback;

  assign feedback          = random[15] ^ random[13] ^ random[12] ^ random[10];
  assign random_next[15:0] = {random[14:0], feedback};

  dff # (
    .FLOP_WIDTH  ( 16   ),
    .RESET_VALUE ( SEED )
  ) u_random (
    .clk   ( clk               ),
    .rst_n ( rst_n             ),
    .en    ( 1'b1              ),
    .d     ( random_next[15:0] ),
    .q     ( random[15:0]      )
  );

  // Logic 2: Wait counter
  // A new access loads the number of cycles to wait. Then it counts down to 0.
  // random[4] = 0 gives no wait, so more than half of the accesses are fast.
  logic [1:0] wait_random; // Random number of cycles
  logic [1:0] wait_new;    // Cycles to wait for a new access, x if it is not allowed
  logic [1:0] count;       // Cycles left
  logic [1:0] count_down;  // One less, but not below 0
  logic [1:0] count_next;

  assign wait_random[1:0] = {random[14], random[9]} & {2{random[4]}};
  assign wait_new[1:0]    = ready ? wait_random[1:0] : 2'bx;
  assign count_down[1:0]  = count[1:0] - {1'b0, ~ready};
  assign count_next[1:0]  = start ? wait_new[1:0] : count_down[1:0];

  dff # (
    .FLOP_WIDTH  ( 2    ),
    .RESET_VALUE ( 2'd0 )
  ) u_count (
    .clk   ( clk             ),
    .rst_n ( rst_n           ),
    .en    ( 1'b1            ),
    .d     ( count_next[1:0] ),
    .q     ( count[1:0]      )
  );

  // Logic 3: Ready
  assign ready = (count[1:0] == 2'd0);

endmodule
