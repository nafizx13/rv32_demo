//------------------------------------------------------------------------------
// Block       : rv32_retire_pipe
// Type        : Sequential
// Instantiates: dff
// Description :
//   Only for simulation. Reports every finished instruction to the testbenches on
//   the retire port. The CPU does not need this information in write-back, so this
//   block carries it through the pipeline in its own flops.
//   rv32_core uses it only when RV32_RETIRE_PORT is defined.
//------------------------------------------------------------------------------
module rv32_retire_pipe (
  input  logic        clk,              // Clock
  input  logic        rst_n,            // Active-low asynchronous reset
  input  logic        en,               // 0: a memory is not ready, keep everything
  input  logic        ex_en,            // 0: execute keeps its instruction
  input  logic        ex_wait,          // Execute: the instruction is not finished
  input  logic [31:0] id_instr,         // Decode: the instruction
  input  logic        ex_bubble,        // Decode: 1 puts an empty instruction into execute
  input  logic [31:0] ex_pc,            // Execute: address of the instruction
  input  logic [31:0] ex_next_pc,       // Execute: address of the instruction after it
  input  logic        ex_trap,          // Execute: the instruction causes a trap
  input  logic        ex_irq,           // Execute: the trap is an interrupt
  input  logic [3:0]  ex_cause,         // Execute: reason of the trap
  input  logic        mem_write,        // Memory: store
  input  logic [31:0] mem_addr,         // Memory: store address
  input  logic [31:0] mem_store_data,   // Memory: value of rs2
  input  logic        wb_reg_write,     // Write-back: write rd
  input  logic [4:0]  wb_rd,            // Write-back: register number
  input  logic [31:0] wb_data,          // Write-back: value
  output logic        retire_valid,     // An instruction finishes in this cycle, or has caused a trap
  output logic [31:0] retire_pc,        // Its address
  output logic [31:0] retire_instr,     // The instruction itself
  output logic [31:0] retire_next_pc,   // Address of the instruction after it
  output logic        retire_trap,      // It has caused a trap and changes nothing
  output logic        retire_irq,       // The trap is an interrupt
  output logic [3:0]  retire_cause,     // Reason of the trap
  output logic        retire_reg_write, // It writes a register
  output logic [4:0]  retire_rd,        // Register number
  output logic [31:0] retire_rd_data,   // Value written to the register
  output logic        retire_mem_write, // It is a store
  output logic [31:0] retire_mem_addr,  // Store address
  output logic [31:0] retire_mem_data   // Value of rs2, to be stored
);

  // Logic 1: Decode to execute
  // valid is 0 for a bubble, so only real instructions are reported.
  logic        ex_valid;
  logic [31:0] ex_instr;

  logic [32:0] ex_info;   // What goes to execute
  logic [32:0] ex_info_q; // The same signals, one clock edge later

  assign ex_info[32:0] = {~ex_bubble, id_instr[31:0]};

  dff # (
    .FLOP_WIDTH  ( 33    ),
    .RESET_VALUE ( 33'd0 )
  ) u_ex (
    .clk   ( clk             ),
    .rst_n ( rst_n           ),
    .en    ( ex_en           ),
    .d     ( ex_info[32:0]   ),
    .q     ( ex_info_q[32:0] )
  );

  assign {ex_valid, ex_instr[31:0]} = ex_info_q[32:0];

  // Logic 2: Execute to memory
  logic        mem_valid;
  logic        ex_leaves; // The instruction goes to memory now
  logic [5:0]  ex_reason;
  logic [5:0]  mem_reason;
  logic [31:0] mem_instr;
  logic [31:0] mem_pc;
  logic [31:0] mem_next_pc;

  assign ex_leaves      = ex_valid & ~ex_wait;
  assign ex_reason[5:0] = {ex_trap, ex_irq, ex_cause[3:0]};

  logic [102:0] mem_info;   // What goes to memory
  logic [102:0] mem_info_q; // The same signals, one clock edge later

  assign mem_info[102:0] = {ex_leaves, ex_reason[5:0], ex_instr[31:0], ex_pc[31:0],
                            ex_next_pc[31:0]};

  dff # (
    .FLOP_WIDTH  ( 103    ),
    .RESET_VALUE ( 103'd0 )
  ) u_mem (
    .clk   ( clk              ),
    .rst_n ( rst_n            ),
    .en    ( en               ),
    .d     ( mem_info[102:0]   ),
    .q     ( mem_info_q[102:0] )
  );

  assign {mem_valid, mem_reason[5:0], mem_instr[31:0], mem_pc[31:0], mem_next_pc[31:0]} = mem_info_q[102:0];

  // Logic 3: Memory to write-back
  logic         wb_valid;
  logic         wb_trap;
  logic         wb_irq;
  logic         wb_mem_write;

  logic [167:0] wb_info;   // What goes to write-back
  logic [167:0] wb_info_q; // The same signals, one clock edge later

  assign wb_info[167:0] = {mem_valid, mem_reason[5:0], mem_instr[31:0], mem_pc[31:0],
                           mem_next_pc[31:0], mem_write, mem_addr[31:0],
                           mem_store_data[31:0]};

  dff # (
    .FLOP_WIDTH  ( 168    ),
    .RESET_VALUE ( 168'd0 )
  ) u_wb (
    .clk   ( clk              ),
    .rst_n ( rst_n            ),
    .en    ( en               ),
    .d     ( wb_info[167:0]   ),
    .q     ( wb_info_q[167:0] )
  );

  assign {wb_valid, wb_trap, wb_irq, retire_cause[3:0], retire_instr[31:0], retire_pc[31:0],
          retire_next_pc[31:0], wb_mem_write, retire_mem_addr[31:0],
          retire_mem_data[31:0]} = wb_info_q[167:0];

  // An instruction finishes only when the pipeline moves. Otherwise it would be
  // reported again in every cycle that it waits for a memory.
  assign retire_valid     = wb_valid     & en;
  assign retire_trap      = wb_trap      & en;
  assign retire_irq       = wb_irq       & en;
  assign retire_mem_write = wb_mem_write & en;

  // Logic 4: Register write
  // Already in write-back, so no flops are needed.
  assign retire_reg_write     = wb_reg_write;
  assign retire_rd[4:0]       = wb_rd[4:0];
  assign retire_rd_data[31:0] = wb_data[31:0];

endmodule
