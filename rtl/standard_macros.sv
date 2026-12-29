//------------------------------------------------------------------------------
// File        : standard_macros.sv
// Type        : Library of basic digital blocks
// Instantiates: None
// Description :
//   Contains dff, mux, decoder_w_en, rom and ram. Design modules instantiate
//   these instead of writing their own always blocks.
//------------------------------------------------------------------------------

//------------------------------------------------------------------------------
// Block       : dff
// Type        : Sequential
// Instantiates: None
// Description :
//   D flip-flop register, FLOP_WIDTH bits wide. Loads d at the rising clock
//   edge when en = 1, otherwise holds its value. rst_n = 0 sets it to
//   RESET_VALUE at once, without waiting for the clock.
//------------------------------------------------------------------------------
module dff # (
  parameter                  FLOP_WIDTH  = 1,
  parameter [FLOP_WIDTH-1:0] RESET_VALUE = 'b0
)(
  input  logic                  clk,   // Clock
  input  logic                  rst_n, // Active-low asynchronous reset
  input  logic                  en,    // Load enable
  input  logic [FLOP_WIDTH-1:0] d,     // Data in
  output logic [FLOP_WIDTH-1:0] q      // Data out
);

  always @(posedge clk or negedge rst_n) begin
    if (~rst_n) begin
      q[FLOP_WIDTH-1:0] <= RESET_VALUE[FLOP_WIDTH-1:0];
    end
    else begin
      q[FLOP_WIDTH-1:0] <= en ? d[FLOP_WIDTH-1:0] : q[FLOP_WIDTH-1:0];
    end
  end

endmodule

//------------------------------------------------------------------------------
// Block       : mux
// Type        : Combinational
// Instantiates: None
// Description :
//   N-to-1 multiplexer, N = 2**SEL_WIDTH. Drives out with the input number
//   given by sel. Each input is DATA_WIDTH bits wide.
//------------------------------------------------------------------------------
module mux # (
  parameter DATA_WIDTH = 1,
  parameter SEL_WIDTH  = 2
)(
  input  logic [(2**SEL_WIDTH)-1:0][DATA_WIDTH-1:0] in,  // Data inputs
  input  logic [SEL_WIDTH-1:0]                      sel, // Input select
  output logic [DATA_WIDTH-1:0]                     out  // Selected input
);

  assign out[DATA_WIDTH-1:0] = in[sel[SEL_WIDTH-1:0]];

endmodule

//------------------------------------------------------------------------------
// Block       : decoder_w_en
// Type        : Combinational
// Instantiates: None
// Description :
//   Standard decoder with enable: IN_WIDTH inputs, 2**IN_WIDTH outputs.
//   en = 1: only output number in is 1. en = 0: all outputs are 0.
//------------------------------------------------------------------------------
module decoder_w_en # (
  parameter IN_WIDTH = 2
)(
  input  logic                     en,  // Enable. 0: all outputs are 0
  input  logic [IN_WIDTH-1:0]      in,  // Number of the output to set
  output logic [(2**IN_WIDTH)-1:0] out  // Decoded outputs
);

  localparam OUT_WIDTH = 2**IN_WIDTH;

  genvar i;
  generate
    for (i = 0; i < OUT_WIDTH; i = i + 1) begin : gen_out
      assign out[i] = en & (in[IN_WIDTH-1:0] == IN_WIDTH'(i));
    end
  endgenerate

endmodule

//------------------------------------------------------------------------------
// Block       : rom
// Type        : Sequential read
// Instantiates: None
// Description :
//   Read-only memory with 2**ADDR_WIDTH words, DATA_WIDTH bits each. The
//   contents are loaded from INIT_FILE, one hex word per line.
//   A read takes one clock cycle: q changes at the rising clock edge after addr.
//   en = 0 keeps the old q. Like a real memory, q has no reset.
//------------------------------------------------------------------------------
module rom # (
  parameter DATA_WIDTH = 32,
  parameter ADDR_WIDTH = 10,
  parameter INIT_FILE  = "program.hex"
)(
  input  logic                  clk,  // Clock
  input  logic                  en,   // Read enable. 0: keep the old q
  input  logic [ADDR_WIDTH-1:0] addr, // Word number
  output logic [DATA_WIDTH-1:0] q     // Data out, one clock edge later
);

  logic [DATA_WIDTH-1:0] mem [0:(2**ADDR_WIDTH)-1];

  // Words that are not in the file are 0, as in the block RAM of an FPGA. Otherwise the
  // instruction that is fetched after the end of a program would be x.
  integer i;

  initial begin
    for (i = 0; i < 2**ADDR_WIDTH; i = i + 1) mem[i] = {DATA_WIDTH{1'b0}};
    $readmemh(INIT_FILE, mem);
  end

  always @(posedge clk) begin
    q[DATA_WIDTH-1:0] <= en ? mem[addr[ADDR_WIDTH-1:0]] : q[DATA_WIDTH-1:0];
  end

endmodule

//------------------------------------------------------------------------------
// Block       : ram
// Type        : Sequential write, sequential read
// Instantiates: None
// Description :
//   Memory with 2**ADDR_WIDTH words, DATA_WIDTH bits each. Stores d at the
//   rising clock edge when we = 1. A read takes one clock cycle: q changes at the
//   rising clock edge after addr when en = 1. Reading a word while it is being
//   written gives the old value. Like a real memory, it has no reset: the contents are unknown
//   until written.
//------------------------------------------------------------------------------
module ram # (
  parameter DATA_WIDTH = 8,
  parameter ADDR_WIDTH = 10
)(
  input  logic                  clk,  // Clock
  input  logic                  en,   // Read enable. 0: keep the old q
  input  logic                  we,   // Write enable
  input  logic [ADDR_WIDTH-1:0] addr, // Word number, for read and write
  input  logic [DATA_WIDTH-1:0] d,    // Data in
  output logic [DATA_WIDTH-1:0] q     // Data out, one clock edge later
);

  logic [DATA_WIDTH-1:0] mem [0:(2**ADDR_WIDTH)-1];

  // An if without else, not ?:, so that the FPGA tool can use block RAM. With ?: the
  // old word would be read and written back in the same cycle, which block RAM can't.
  always @(posedge clk) begin
    if (we) mem[addr[ADDR_WIDTH-1:0]] <= d[DATA_WIDTH-1:0];
    q[DATA_WIDTH-1:0] <= en ? mem[addr[ADDR_WIDTH-1:0]] : q[DATA_WIDTH-1:0];
  end

endmodule
