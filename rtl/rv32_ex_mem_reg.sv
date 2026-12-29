//------------------------------------------------------------------------------
// Block       : rv32_ex_mem_reg
// Type        : Sequential
// Instantiates: dff
// Description :
//   Pipeline register between execute and memory.
//   The jump is decided in execute, so branch and jump are not needed any more.
//------------------------------------------------------------------------------
module rv32_ex_mem_reg (
  input  logic        clk,            // Clock
  input  logic        rst_n,          // Active-low asynchronous reset
  input  logic        en,             // 0: a memory is not ready, keep everything
  input  logic        ex_reg_write,   // Write rd
  input  logic        ex_mem_read,    // Load
  input  logic        ex_mem_write,   // Store
  input  logic        ex_illegal,     // Not a valid instruction
  input  logic [1:0]  ex_wb_sel,      // Value written to rd, WB_* in rv32_pkg
  input  logic [2:0]  ex_funct3,      // Load and store size
  input  logic [4:0]  ex_rd,          // Destination register
  input  logic [31:0] ex_pc_plus4,    // Return address of jal and jalr
  input  logic [31:0] ex_alu_result,  // Result, or load and store address
  input  logic [31:0] ex_rs2_data,    // Value to store
  output logic        mem_reg_write,  // Write rd
  output logic        mem_mem_read,   // Load
  output logic        mem_mem_write,  // Store
  output logic        mem_illegal,    // Not a valid instruction
  output logic [1:0]  mem_wb_sel,     // Value written to rd, WB_* in rv32_pkg
  output logic [2:0]  mem_funct3,     // Load and store size
  output logic [4:0]  mem_rd,         // Destination register
  output logic [31:0] mem_pc_plus4,   // Return address of jal and jalr
  output logic [31:0] mem_alu_result, // Result, or load and store address
  output logic [31:0] mem_rs2_data    // Value to store
);

  // Logic 1: Signals that can change something
  logic [3:0] control;   // All control signals together
  logic [3:0] control_q; // The same signals, one clock edge later

  assign control[3:0] = {ex_reg_write, ex_mem_read, ex_mem_write, ex_illegal};

  dff # (
    .FLOP_WIDTH  ( 4    ),
    .RESET_VALUE ( 4'd0 )
  ) u_control (
    .clk   ( clk            ),
    .rst_n ( rst_n          ),
    .en    ( en             ),
    .d     ( control[3:0]   ),
    .q     ( control_q[3:0] )
  );

  assign {mem_reg_write, mem_mem_read, mem_mem_write, mem_illegal} = control_q[3:0];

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
