//------------------------------------------------------------------------------
// Block       : rv32_if_id_reg
// Type        : Sequential
// Instantiates: dff
// Description :
//   Pipeline register between fetch and decode.
//   The instruction itself is not here: a memory read takes one clock cycle, so
//   the instruction memory already gives it out in decode.
//------------------------------------------------------------------------------
module rv32_if_id_reg (
  input  logic        clk,         // Clock
  input  logic        rst_n,       // Active-low asynchronous reset
  input  logic        en,          // 0: the instruction in decode waits, keep everything
  input  logic        flush,       // 1: throw away the fetched instruction
  input  logic [31:0] if_pc,       // Address of the fetched instruction
  input  logic [31:0] if_pc_plus4, // Address after it
  output logic        id_valid,    // 1: there is an instruction in decode
  output logic [31:0] id_pc,       // Address of the instruction in decode
  output logic [31:0] id_pc_plus4  // Address after it
);

  // Logic 1: Valid bit
  // 0 means that decode is empty: after reset, and after a taken jump. An empty
  // stage must not write a register or memory, or jump.
  dff # (
    .FLOP_WIDTH  ( 1 ),
    .RESET_VALUE ( 1'd0 )
  ) u_valid (
    .clk   ( clk   ),
    .rst_n ( rst_n ),
    .en    ( en    ),
    .d     ( ~flush   ),
    .q     ( id_valid )
  );

  // Logic 2: Addresses
  // PC for auipc, branches and jal. PC + 4 for the return address of jal and jalr.
  dff # (
    .FLOP_WIDTH  ( 64 ),
    .RESET_VALUE ( 64'd0 )
  ) u_data (
    .clk   ( clk   ),
    .rst_n ( rst_n ),
    .en    ( en    ),
    .d     ( {if_pc[31:0], if_pc_plus4[31:0]} ),
    .q     ( {id_pc[31:0], id_pc_plus4[31:0]} )
  );

endmodule
