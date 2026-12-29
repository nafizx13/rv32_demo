//------------------------------------------------------------------------------
// Block       : rv32_id_ex_reg
// Type        : Sequential
// Instantiates: dff
// Description :
//   Pipeline register between decode and execute.
//   bubble = 1 puts an empty instruction into execute. It moves through the
//   pipeline like any other instruction, but changes nothing.
//------------------------------------------------------------------------------
module rv32_id_ex_reg (
  input  logic        clk,          // Clock
  input  logic        rst_n,        // Active-low asynchronous reset
  input  logic        en,           // 0: the instruction in execute waits, keep everything
  input  logic        bubble,       // 1: put an empty instruction into execute
  input  logic        id_reg_write, // Write rd
  input  logic        id_mem_read,  // Load
  input  logic        id_mem_write, // Store
  input  logic        id_branch,    // Jump only if the condition is true
  input  logic        id_jump,      // Always jump
  input  logic        id_csr,       // Read and write a CSR
  input  logic        id_mul,       // Multiply
  input  logic        id_div,       // Divide
  input  logic        id_ecall,     // ecall
  input  logic        id_ebreak,    // ebreak
  input  logic        id_mret,      // Return from the trap handler
  input  logic        id_wfi,       // Wait for an interrupt
  input  logic        id_illegal,   // Not a valid instruction
  input  logic [1:0]  id_alu_a_sel, // ALU input A, A_* in rv32_pkg
  input  logic        id_alu_b_sel, // ALU input B, B_*
  input  logic [3:0]  id_alu_op,    // ALU operation, ALU_*
  input  logic [1:0]  id_wb_sel,    // Value written to rd, WB_*
  input  logic [2:0]  id_funct3,    // Kind of branch, load, store, CSR, multiply or divide
  input  logic [4:0]  id_rd,        // Destination register
  input  logic [4:0]  id_rs1,       // rs1 field, the constant of some CSR instructions
  input  logic [1:0]  id_rs1_sel,   // Where rs1 will come from, FWD_*
  input  logic [1:0]  id_rs2_sel,   // Where rs2 will come from, FWD_*
  input  logic [31:0] id_pc,        // Address of the instruction
  input  logic [31:0] id_pc_plus4,  // Address after it
  input  logic [31:0] id_rs1_data,  // Value of rs1
  input  logic [31:0] id_rs2_data,  // Value of rs2
  input  logic [31:0] id_imm,       // Constant
  output logic        ex_reg_write, // Write rd
  output logic        ex_mem_read,  // Load
  output logic        ex_mem_write, // Store
  output logic        ex_branch,    // Jump only if the condition is true
  output logic        ex_jump,      // Always jump
  output logic        ex_csr,       // Read and write a CSR
  output logic        ex_mul,       // Multiply
  output logic        ex_div,       // Divide
  output logic        ex_ecall,     // ecall
  output logic        ex_ebreak,    // ebreak
  output logic        ex_mret,      // Return from the trap handler
  output logic        ex_wfi,       // Wait for an interrupt
  output logic        ex_illegal,   // Not a valid instruction
  output logic        ex_valid,     // 0: execute is empty
  output logic [1:0]  ex_alu_a_sel, // ALU input A, A_* in rv32_pkg
  output logic        ex_alu_b_sel, // ALU input B, B_*
  output logic [3:0]  ex_alu_op,    // ALU operation, ALU_*
  output logic [1:0]  ex_wb_sel,    // Value written to rd, WB_*
  output logic [2:0]  ex_funct3,    // Kind of branch, load, store, CSR, multiply or divide
  output logic [4:0]  ex_rd,        // Destination register
  output logic [4:0]  ex_rs1,       // rs1 field, the constant of some CSR instructions
  output logic [1:0]  ex_rs1_sel,   // Where rs1 comes from, FWD_*
  output logic [1:0]  ex_rs2_sel,   // Where rs2 comes from, FWD_*
  output logic [31:0] ex_pc,        // Address of the instruction
  output logic [31:0] ex_pc_plus4,  // Address after it
  output logic [31:0] ex_rs1_data,  // Value of rs1
  output logic [31:0] ex_rs2_data,  // Value of rs2
  output logic [31:0] ex_imm        // Constant
);

  // Logic 1: Signals that can change something
  // A bubble sets them to 0, so the instruction cannot write a register or memory,
  // cannot jump, and cannot cause a trap.
  // ex_valid is 1 for every instruction and 0 for a bubble.
  logic [13:0] control;   // All control signals together
  logic [13:0] control_q; // The same signals, one clock edge later

  assign control[13:0] = {id_reg_write, id_mem_read, id_mem_write, id_branch,
                          id_jump, id_csr, id_mul, id_div, id_ecall, id_ebreak,
                          id_mret, id_wfi, id_illegal, 1'b1}
                         & {14{~bubble}};

  dff # (
    .FLOP_WIDTH  ( 14    ),
    .RESET_VALUE ( 14'd0 )
  ) u_control (
    .clk   ( clk             ),
    .rst_n ( rst_n           ),
    .en    ( en              ),
    .d     ( control[13:0]   ),
    .q     ( control_q[13:0] )
  );

  assign {ex_reg_write, ex_mem_read, ex_mem_write, ex_branch, ex_jump, ex_csr,
          ex_mul, ex_div, ex_ecall, ex_ebreak, ex_mret, ex_wfi, ex_illegal, ex_valid} = control_q[13:0];

  // Logic 2: Everything else
  // In a bubble these values are not used, so they need no special case.
  logic [185:0] data;   // All other signals together
  logic [185:0] data_q; // The same signals, one clock edge later

  assign data[185:0] = {id_alu_a_sel[1:0], id_alu_b_sel, id_alu_op[3:0],
                        id_wb_sel[1:0], id_funct3[2:0], id_rd[4:0],
                        id_rs1[4:0], id_rs1_sel[1:0], id_rs2_sel[1:0], id_pc[31:0],
                        id_pc_plus4[31:0], id_rs1_data[31:0],
                        id_rs2_data[31:0], id_imm[31:0]};

  dff # (
    .FLOP_WIDTH  ( 186    ),
    .RESET_VALUE ( 186'd0 )
  ) u_data (
    .clk   ( clk           ),
    .rst_n ( rst_n         ),
    .en    ( en            ),
    .d     ( data[185:0]   ),
    .q     ( data_q[185:0] )
  );

  assign {ex_alu_a_sel[1:0], ex_alu_b_sel, ex_alu_op[3:0], ex_wb_sel[1:0],
          ex_funct3[2:0], ex_rd[4:0], ex_rs1[4:0], ex_rs1_sel[1:0], ex_rs2_sel[1:0], ex_pc[31:0],
          ex_pc_plus4[31:0], ex_rs1_data[31:0], ex_rs2_data[31:0], ex_imm[31:0]} = data_q[185:0];

endmodule
