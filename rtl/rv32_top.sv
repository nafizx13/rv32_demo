//------------------------------------------------------------------------------
// Block       : rv32_top
// Type        : Structural, wires only
// Instantiates: rv32_core, rv32_imem, rv32_dmem
// Description :
//   Connects the CPU to its instruction and data memories. The program starts
//   when rst_n goes to 1.
//   pc and trap are outputs so that the CPU can be watched from outside.
//   The retire_ outputs exist only when RV32_RETIRE_PORT is defined. They report
//   every finished instruction to the testbenches.
//------------------------------------------------------------------------------
module rv32_top # (
  parameter IMEM_WORD_ADDR_WIDTH = 10,
  parameter DMEM_WORD_ADDR_WIDTH = 10,
  parameter INIT_FILE            = "program.hex"
)(
  input  logic        clk,              // Clock
  input  logic        rst_n,            // Active-low asynchronous reset
  input  logic        irq_external,     // Interrupts. Each one must stay 1 until the trap
  input  logic        irq_timer,        // handler has dealt with it. They must be synchronous
  input  logic        irq_software,     // to clk
  output logic [31:0] pc,               // Address of the instruction in fetch
`ifdef RV32_RETIRE_PORT
  output logic        retire_valid,     // An instruction finishes in this cycle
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
  output logic [31:0] retire_mem_data,  // Value of rs2, to be stored
`endif
  output logic        trap              // The instruction in execute causes a trap
);

  logic        imem_en;
  logic        imem_ready;
  logic [31:0] imem_instr;
  logic        dmem_en;
  logic        dmem_ready;
  logic        dmem_read;
  logic        dmem_write;
  logic [2:0]  dmem_funct3;
  logic [31:0] dmem_addr;
  logic [31:0] dmem_store_data;
  logic [31:0] dmem_load_data;

  rv32_core # (
    .RESET_PC ( 32'h0000_0000 )
  ) u_core (
    .clk              ( clk                    ),
    .rst_n            ( rst_n                  ),
    .imem_en          ( imem_en                ),
    .imem_ready       ( imem_ready             ),
    .imem_addr        ( pc[31:0]               ),
    .imem_instr       ( imem_instr[31:0]       ),
    .dmem_en          ( dmem_en                ),
    .dmem_ready       ( dmem_ready             ),
    .dmem_read        ( dmem_read              ),
    .dmem_write       ( dmem_write             ),
    .dmem_funct3      ( dmem_funct3[2:0]       ),
    .dmem_addr        ( dmem_addr[31:0]        ),
    .dmem_store_data  ( dmem_store_data[31:0]  ),
    .dmem_load_data   ( dmem_load_data[31:0]   ),
    .irq_external     ( irq_external           ),
    .irq_timer        ( irq_timer              ),
    .irq_software     ( irq_software           ),
`ifdef RV32_RETIRE_PORT
    .retire_valid     ( retire_valid           ),
    .retire_pc        ( retire_pc[31:0]        ),
    .retire_instr     ( retire_instr[31:0]     ),
    .retire_next_pc   ( retire_next_pc[31:0]   ),
    .retire_trap      ( retire_trap            ),
    .retire_irq       ( retire_irq             ),
    .retire_cause     ( retire_cause[3:0]      ),
    .retire_reg_write ( retire_reg_write       ),
    .retire_rd        ( retire_rd[4:0]         ),
    .retire_rd_data   ( retire_rd_data[31:0]   ),
    .retire_mem_write ( retire_mem_write       ),
    .retire_mem_addr  ( retire_mem_addr[31:0]  ),
    .retire_mem_data  ( retire_mem_data[31:0]  ),
`endif
    .trap             ( trap                   )
  );

  rv32_imem # (
    .WORD_ADDR_WIDTH ( IMEM_WORD_ADDR_WIDTH ),
    .INIT_FILE       ( INIT_FILE            )
  ) u_imem (
    .clk   ( clk              ),
    .rst_n ( rst_n            ),
    .en    ( imem_en          ),
    .addr  ( pc[31:0]         ),
    .ready ( imem_ready       ),
    .instr ( imem_instr[31:0] )
  );

  rv32_dmem # (
    .WORD_ADDR_WIDTH ( DMEM_WORD_ADDR_WIDTH )
  ) u_dmem (
    .clk        ( clk                   ),
    .rst_n      ( rst_n                 ),
    .en         ( dmem_en               ),
    .mem_read   ( dmem_read             ),
    .mem_write  ( dmem_write            ),
    .funct3     ( dmem_funct3[2:0]      ),
    .addr       ( dmem_addr[31:0]       ),
    .store_data ( dmem_store_data[31:0] ),
    .ready      ( dmem_ready            ),
    .load_data  ( dmem_load_data[31:0]  )
  );

endmodule
