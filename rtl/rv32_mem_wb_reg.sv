//------------------------------------------------------------------------------
// Block       : rv32_mem_wb_reg
// Type        : Sequential
// Instantiates: dff
// Description :
//   Pipeline register between memory and write-back.
//   The loaded value is not here: a memory read takes one clock cycle, so the data
//   memory already gives it out in write-back.
//------------------------------------------------------------------------------
module rv32_mem_wb_reg (
  input  logic        clk,            // Clock
  input  logic        rst_n,          // Active-low asynchronous reset
  input  logic        mem_reg_write,  // Write rd
  input  logic        mem_illegal,    // Not a valid instruction
  input  logic [1:0]  mem_wb_sel,     // Value written to rd, WB_* in rv32_pkg
  input  logic [4:0]  mem_rd,         // Destination register
  input  logic [31:0] mem_pc_plus4,   // Return address of jal and jalr
  input  logic [31:0] mem_alu_result, // Result of the ALU
  output logic        wb_reg_write,   // Write rd
  output logic        wb_illegal,     // Not a valid instruction
  output logic [1:0]  wb_wb_sel,      // Value written to rd, WB_* in rv32_pkg
  output logic [4:0]  wb_rd,          // Destination register
  output logic [31:0] wb_pc_plus4,    // Return address of jal and jalr
  output logic [31:0] wb_alu_result   // Result of the ALU
);

  // Logic 1: Signals that can change something
  dff # (
    .FLOP_WIDTH  ( 2 ),
    .RESET_VALUE ( 2'd0 )
  ) u_control (
    .clk   ( clk   ),
    .rst_n ( rst_n ),
    .en    ( 1'b1  ),
    .d     ( {mem_reg_write, mem_illegal} ),
    .q     ( {wb_reg_write, wb_illegal} )
  );

  // Logic 2: Everything else
  dff # (
    .FLOP_WIDTH  ( 71 ),
    .RESET_VALUE ( 71'd0 )
  ) u_data (
    .clk   ( clk   ),
    .rst_n ( rst_n ),
    .en    ( 1'b1  ),
    .d     ( {mem_wb_sel[1:0], mem_rd[4:0], mem_pc_plus4[31:0],
              mem_alu_result[31:0]} ),
    .q     ( {wb_wb_sel[1:0], wb_rd[4:0], wb_pc_plus4[31:0],
              wb_alu_result[31:0]} )
  );

endmodule
