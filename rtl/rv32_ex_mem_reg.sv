//------------------------------------------------------------------------------
// Block       : rv32_ex_mem_reg
// Type        : Sequential
// Instantiates: dff
// Description :
//   Pipeline register between execute and memory.
//   bubble = 1 puts an empty instruction into memory. An instruction that causes a
//   trap is replaced in this way, so it changes nothing. While an instruction waits in
//   execute, bubbles follow the older instructions.
//   The jump is decided in execute, so branch and jump are not needed any more.
//------------------------------------------------------------------------------
module rv32_ex_mem_reg (
  input  logic        clk,            // Clock
  input  logic        rst_n,          // Active-low asynchronous reset
  input  logic        en,             // 0: a memory is not ready, keep everything
  input  logic        bubble,         // 1: put an empty instruction into memory
  input  logic        ex_reg_write,   // Write rd
  input  logic        ex_mem_read,    // Load
  input  logic        ex_mem_write,   // Store
  input  logic [1:0]  ex_wb_sel,      // Value written to rd, WB_* in rv32_pkg
  input  logic [2:0]  ex_funct3,      // Load and store size
  input  logic [4:0]  ex_rd,          // Destination register
  input  logic [31:0] ex_pc_plus4,    // Return address of jal and jalr
  input  logic [31:0] ex_alu_result,  // Result, or load and store address
  input  logic [31:0] ex_rs2_data,    // Value to store
  output logic        mem_reg_write,  // Write rd
  output logic        mem_mem_read,   // Load
  output logic        mem_mem_write,  // Store
  output logic [1:0]  mem_wb_sel,     // Value written to rd, WB_* in rv32_pkg
  output logic [2:0]  mem_funct3,     // Load and store size
  output logic [4:0]  mem_rd,         // Destination register
  output logic [31:0] mem_pc_plus4,   // Return address of jal and jalr
  output logic [31:0] mem_alu_result, // Result, or load and store address
  output logic [31:0] mem_rs2_data    // Value to store
);

  // Logic 1: Signals that can change something
  logic [2:0] control;   // All control signals together
  logic [2:0] control_q; // The same signals, one clock edge later

  assign control[2:0] = {ex_reg_write, ex_mem_read, ex_mem_write} & {3{~bubble}};

  dff # (
    .FLOP_WIDTH  ( 3    ),
    .RESET_VALUE ( 3'd0 )
  ) u_control (
    .clk   ( clk            ),
    .rst_n ( rst_n          ),
    .en    ( en             ),
    .d     ( control[2:0]   ),
    .q     ( control_q[2:0] )
  );

  assign {mem_reg_write, mem_mem_read, mem_mem_write} = control_q[2:0];

  // Logic 2: Everything else
  logic [105:0] data;   // All other signals together
  logic [105:0] data_q; // The same signals, one clock edge later

  assign data[105:0] = {ex_wb_sel[1:0], ex_funct3[2:0], ex_rd[4:0],
                        ex_pc_plus4[31:0], ex_alu_result[31:0],
                        ex_rs2_data[31:0]};

  dff # (
    .FLOP_WIDTH  ( 106    ),
    .RESET_VALUE ( 106'd0 )
  ) u_data (
    .clk   ( clk           ),
    .rst_n ( rst_n         ),
    .en    ( en            ),
    .d     ( data[105:0]   ),
    .q     ( data_q[105:0] )
  );

  assign {mem_wb_sel[1:0], mem_funct3[2:0], mem_rd[4:0], mem_pc_plus4[31:0],
          mem_alu_result[31:0], mem_rs2_data[31:0]} = data_q[105:0];

endmodule
