//------------------------------------------------------------------------------
// Block       : rv32_core
// Type        : Sequential
// Instantiates: dff, mux, rv32_if_id_reg, rv32_id_ex_reg, rv32_ex_mem_reg,
//               rv32_mem_wb_reg, rv32_hazard_unit, rv32_forward_unit,
//               rv32_instruction_decoder, rv32_regfile, rv32_imm_gen, rv32_alu,
//               rv32_multiplier, rv32_divider, rv32_branch_unit, rv32_trap_unit, rv32_csr,
//               rv32_retire_pipe (simulation only)
// Description :
//   Five-stage RV32IM pipeline: fetch, decode, execute, memory, write-back. Up to
//   five instructions are in progress at once, one in each stage. The name of a
//   signal starts with its stage: if_, id_, ex_, mem_, wb_.
//   - Results go from memory and write-back directly to execute (forwarding)
//   - An instruction waits in decode only for a loaded value (stall)
//   - Jumps and traps are decided in execute. The two instructions after them are
//     thrown away (flush)
//   The instruction and data memories are outside, connected through the imem_ and
//   dmem_ ports. Their reads take one clock cycle, or more: as long as one of them
//   is not ready, the whole pipeline stands still.
//   An instruction that can't be executed causes a trap: it changes nothing, the
//   reason is saved in the CSRs, and the CPU goes on at the trap handler (mtvec).
//   An interrupt does the same to the instruction that is in execute at that moment.
//   wfi waits in execute until there is an interrupt, a multiplication for two
//   cycles, and a division for 33.
//   The retire_ outputs exist only when RV32_RETIRE_PORT is defined. They report
//   every finished instruction to the testbenches.
//------------------------------------------------------------------------------
module rv32_core
  import rv32_pkg::*;
# (
  parameter [31:0] RESET_PC = 32'h0000_0000
)(
  input  logic        clk,              // Clock
  input  logic        rst_n,            // Active-low asynchronous reset
  output logic        imem_en,          // 0: the instruction memory keeps its output
  input  logic        imem_ready,       // 1: imem_instr is valid
  output logic [31:0] imem_addr,        // Address of the next instruction (the PC)
  input  logic [31:0] imem_instr,       // Instruction, one clock edge after its address
  output logic        dmem_en,          // 0: the data memory does nothing and keeps its output
  input  logic        dmem_ready,       // 1: the last load or store is finished
  output logic        dmem_read,        // Load
  output logic        dmem_write,       // Store
  output logic [2:0]  dmem_funct3,      // Load or store size, signed or unsigned
  output logic [31:0] dmem_addr,        // Load or store address
  output logic [31:0] dmem_store_data,  // Value to store
  input  logic [31:0] dmem_load_data,   // Loaded value, one clock edge after its address
  input  logic        irq_external,     // Interrupts. Each one must stay 1 until the trap
  input  logic        irq_timer,        // handler has dealt with it. They must be synchronous
  input  logic        irq_software,     // to clk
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

  // Logic 1: Pipeline control
  // pipe_en = 0: a memory is not ready, so the whole pipeline stands still. Nothing
  // moves, no register is written, and no new memory access starts. The memory that
  // is ready keeps its output until the other one is ready too.
  // ex_wait = 1: the instruction in execute needs more time. Execute, decode and fetch
  // stand still, but the older instructions in memory and write-back go on.
  // The other signals are driven by the hazard unit in Logic 5, and by the trap unit
  // in Logic 9.
  logic       pipe_en;     // 1: both memories are ready
  logic       ex_wait;     // 1: the instruction in execute is not finished, from Logic 11
  logic       ex_en;       // 1: execute can take a new instruction
  logic       id_stall;    // 1: the instruction in decode waits for a loaded value
  logic       fetch_en;    // 0: the instruction in decode stays there
  logic       id_flush;    // 1: throw away the fetched instruction
  logic       ex_bubble;   // 1: put an empty instruction into execute
  logic       ex_redirect; // 1: execute sends the PC to another address
  logic [1:0] ex_pc_sel;   // Which address, PC_*

  assign pipe_en = imem_ready & dmem_ready;
  assign ex_en   = pipe_en & ~ex_wait;

  // Logic 2: Fetch
  // The PC is the address of the next instruction. It normally moves to PC + 4. The
  // instruction in execute can send it to a jump target, to the trap handler, or back
  // from there. Bit 0 of a jump target is cleared, as RISC-V requires for jalr.
  // During a stall, the mux gives the old PC, unless execute sends it away.
  logic [31:0] if_pc;
  logic [31:0] if_pc_plus4;
  logic [31:0] if_pc_next;
  logic [31:0] ex_alu_result; // Jump target, from Logic 8
  logic [31:0] ex_mtvec_pc;   // Trap handler, from Logic 11
  logic [31:0] ex_mepc_pc;    // Back to the program, from Logic 11

  dff # (
    .FLOP_WIDTH  ( 32       ),
    .RESET_VALUE ( RESET_PC )
  ) u_pc (
    .clk   ( clk              ),
    .rst_n ( rst_n            ),
    .en    ( ex_en            ),
    .d     ( if_pc_next[31:0] ),
    .q     ( if_pc[31:0]      )
  );

  assign if_pc_plus4[31:0] = if_pc[31:0] + 32'd4;

  logic [3:0][31:0] pc_mux_in;

  assign pc_mux_in[0][31:0] = id_stall ? if_pc[31:0] : if_pc_plus4[31:0]; // PC_PLUS4
  assign pc_mux_in[1][31:0] = {ex_alu_result[31:1], 1'b0}; // PC_JUMP
  assign pc_mux_in[2][31:0] = ex_mtvec_pc[31:0];           // PC_TRAP
  assign pc_mux_in[3][31:0] = ex_mepc_pc[31:0];            // PC_MRET

  mux # (
    .DATA_WIDTH ( 32 ),
    .SEL_WIDTH  ( 2  )
  ) u_pc_mux (
    .in  ( pc_mux_in        ),
    .sel ( ex_pc_sel[1:0]   ),
    .out ( if_pc_next[31:0] )
  );

  assign imem_en         = fetch_en;
  assign imem_addr[31:0] = if_pc[31:0];

  // Logic 3: Fetch to decode
  logic        id_valid;
  logic [31:0] id_pc;
  logic [31:0] id_pc_plus4;

  rv32_if_id_reg u_if_id_reg (
    .clk         ( clk               ),
    .rst_n       ( rst_n             ),
    .en          ( fetch_en          ),
    .flush       ( id_flush          ),
    .if_pc       ( if_pc[31:0]       ),
    .if_pc_plus4 ( if_pc_plus4[31:0] ),
    .id_valid    ( id_valid          ),
    .id_pc       ( id_pc[31:0]       ),
    .id_pc_plus4 ( id_pc_plus4[31:0] )
  );

  // Logic 4: Decode
  // The instruction memory gives out the instruction now. It is split into the
  // fields that RISC-V defines, the registers are read, and the constant is built.
  logic [31:0] id_instr;
  logic [4:0]  id_rs1;
  logic [4:0]  id_rs2;
  logic [2:0]  id_imm_sel;
  logic        id_reg_write;
  logic        id_mem_read;
  logic        id_mem_write;
  logic        id_branch;
  logic        id_jump;
  logic        id_csr;
  logic        id_mul;
  logic        id_div;
  logic        id_ecall;
  logic        id_ebreak;
  logic        id_mret;
  logic        id_wfi;
  logic        id_uses_rs1;
  logic        id_uses_rs2;
  logic        id_illegal;
  logic [1:0]  id_alu_a_sel;
  logic        id_alu_b_sel;
  logic [3:0]  id_alu_op;
  logic [1:0]  id_wb_sel;
  logic [2:0]  id_funct3;
  logic [4:0]  id_rd;
  logic [31:0] id_rs1_data;
  logic [31:0] id_rs2_data;
  logic [31:0] id_imm;

  assign id_instr[31:0] = imem_instr[31:0];
  assign id_rd[4:0]     = id_instr[11:7];
  assign id_funct3[2:0] = id_instr[14:12];
  assign id_rs1[4:0]    = id_instr[19:15];
  assign id_rs2[4:0]    = id_instr[24:20];

  rv32_instruction_decoder u_instruction_decoder (
    .opcode    ( id_instr[6:0]     ),
    .funct3    ( id_funct3[2:0]    ),
    .funct7    ( id_instr[31:25]   ),
    .rd        ( id_rd[4:0]        ),
    .rs1       ( id_rs1[4:0]       ),
    .rs2       ( id_rs2[4:0]       ),
    .imm_sel   ( id_imm_sel[2:0]   ),
    .alu_a_sel ( id_alu_a_sel[1:0] ),
    .alu_b_sel ( id_alu_b_sel      ),
    .alu_op    ( id_alu_op[3:0]    ),
    .wb_sel    ( id_wb_sel[1:0]    ),
    .reg_write ( id_reg_write      ),
    .mem_read  ( id_mem_read       ),
    .mem_write ( id_mem_write      ),
    .branch    ( id_branch         ),
    .jump      ( id_jump           ),
    .csr       ( id_csr            ),
    .mul       ( id_mul            ),
    .div       ( id_div            ),
    .ecall     ( id_ecall          ),
    .ebreak    ( id_ebreak         ),
    .mret      ( id_mret           ),
    .wfi       ( id_wfi            ),
    .uses_rs1  ( id_uses_rs1       ),
    .uses_rs2  ( id_uses_rs2       ),
    .illegal   ( id_illegal        )
  );

  rv32_imm_gen u_imm_gen (
    .instr   ( id_instr[31:7]  ),
    .imm_sel ( id_imm_sel[2:0] ),
    .imm     ( id_imm[31:0]    )
  );

  // The write port belongs to the instruction in write-back, see Logic 14.
  logic        wb_reg_write;
  logic        wb_we;         // Write the register now
  logic [1:0]  wb_wb_sel;
  logic [4:0]  wb_rd;
  logic [31:0] wb_pc_plus4;
  logic [31:0] wb_alu_result;
  logic [31:0] wb_data;

  rv32_regfile # (
    .DATA_WIDTH ( 32 ),
    .ADDR_WIDTH ( 5  )
  ) u_regfile (
    .clk      ( clk               ),
    .rst_n    ( rst_n             ),
    .we       ( wb_we             ),
    .rs1_addr ( id_rs1[4:0]       ),
    .rs2_addr ( id_rs2[4:0]       ),
    .wr_addr  ( wb_rd[4:0]        ),
    .wr_data  ( wb_data[31:0]     ),
    .rs1_data ( id_rs1_data[31:0] ),
    .rs2_data ( id_rs2_data[31:0] )
  );

  // Logic 5: Decode, hazard unit and forward unit
  // Both compare the source registers of the instruction in decode with the destination
  // of the older ones. The hazard unit looks for loads: then the instruction waits. The
  // forward unit finds out where execute will get its values from.
  logic        ex_reg_write;
  logic        ex_mem_read;
  logic        ex_mem_write;
  logic        ex_branch;
  logic        ex_jump;
  logic        ex_csr;
  logic        ex_mul;
  logic        ex_div;
  logic        ex_ecall;
  logic        ex_ebreak;
  logic        ex_mret;
  logic        ex_wfi;
  logic        ex_illegal;
  logic        ex_valid;
  logic [1:0]  ex_alu_a_sel;
  logic        ex_alu_b_sel;
  logic [3:0]  ex_alu_op;
  logic [1:0]  ex_wb_sel;
  logic [2:0]  ex_funct3;
  logic [4:0]  ex_rd;
  logic [4:0]  ex_rs1;
  logic [1:0]  id_rs1_sel;
  logic [1:0]  id_rs2_sel;
  logic [1:0]  ex_rs1_sel;
  logic [1:0]  ex_rs2_sel;
  logic [31:0] ex_pc;
  logic [31:0] ex_pc_plus4;
  logic [31:0] ex_rs1_data;
  logic [31:0] ex_rs2_data;
  logic [31:0] ex_imm;

  logic        mem_reg_write;
  logic        mem_mem_read;
  logic        mem_mem_write;
  logic [1:0]  mem_wb_sel;
  logic [2:0]  mem_funct3;
  logic [4:0]  mem_rd;
  logic [31:0] mem_pc_plus4;
  logic [31:0] mem_alu_result;
  logic [31:0] mem_rs2_data;

  rv32_hazard_unit u_hazard_unit (
    .ex_en        ( ex_en        ),
    .id_valid     ( id_valid     ),
    .id_rs1       ( id_rs1[4:0]  ),
    .id_rs2       ( id_rs2[4:0]  ),
    .id_uses_rs1  ( id_uses_rs1  ),
    .id_uses_rs2  ( id_uses_rs2  ),
    .ex_mem_read  ( ex_mem_read  ),
    .ex_rd        ( ex_rd[4:0]   ),
    .mem_mem_read ( mem_mem_read ),
    .mem_rd       ( mem_rd[4:0]  ),
    .ex_redirect  ( ex_redirect  ),
    .id_stall     ( id_stall     ),
    .fetch_en     ( fetch_en     ),
    .id_flush     ( id_flush     ),
    .ex_bubble    ( ex_bubble    )
  );

  rv32_forward_unit u_forward_unit (
    .id_rs1        ( id_rs1[4:0]     ),
    .id_rs2        ( id_rs2[4:0]     ),
    .ex_reg_write  ( ex_reg_write    ),
    .ex_rd         ( ex_rd[4:0]      ),
    .mem_reg_write ( mem_reg_write   ),
    .mem_rd        ( mem_rd[4:0]     ),
    .id_rs1_sel    ( id_rs1_sel[1:0] ),
    .id_rs2_sel    ( id_rs2_sel[1:0] )
  );

  // Logic 6: Decode to execute
  rv32_id_ex_reg u_id_ex_reg (
    .clk          ( clk               ),
    .rst_n        ( rst_n             ),
    .en           ( ex_en             ),
    .bubble       ( ex_bubble         ),
    .id_reg_write ( id_reg_write      ),
    .id_mem_read  ( id_mem_read       ),
    .id_mem_write ( id_mem_write      ),
    .id_branch    ( id_branch         ),
    .id_jump      ( id_jump           ),
    .id_csr       ( id_csr            ),
    .id_mul       ( id_mul            ),
    .id_div       ( id_div            ),
    .id_ecall     ( id_ecall          ),
    .id_ebreak    ( id_ebreak         ),
    .id_mret      ( id_mret           ),
    .id_wfi       ( id_wfi            ),
    .id_illegal   ( id_illegal        ),
    .id_alu_a_sel ( id_alu_a_sel[1:0] ),
    .id_alu_b_sel ( id_alu_b_sel      ),
    .id_alu_op    ( id_alu_op[3:0]    ),
    .id_wb_sel    ( id_wb_sel[1:0]    ),
    .id_funct3    ( id_funct3[2:0]    ),
    .id_rd        ( id_rd[4:0]        ),
    .id_rs1       ( id_rs1[4:0]       ),
    .id_rs1_sel   ( id_rs1_sel[1:0]   ),
    .id_rs2_sel   ( id_rs2_sel[1:0]   ),
    .id_pc        ( id_pc[31:0]       ),
    .id_pc_plus4  ( id_pc_plus4[31:0] ),
    .id_rs1_data  ( id_rs1_data[31:0] ),
    .id_rs2_data  ( id_rs2_data[31:0] ),
    .id_imm       ( id_imm[31:0]      ),
    .ex_reg_write ( ex_reg_write      ),
    .ex_mem_read  ( ex_mem_read       ),
    .ex_mem_write ( ex_mem_write      ),
    .ex_branch    ( ex_branch         ),
    .ex_jump      ( ex_jump           ),
    .ex_csr       ( ex_csr            ),
    .ex_mul       ( ex_mul            ),
    .ex_div       ( ex_div            ),
    .ex_ecall     ( ex_ecall          ),
    .ex_ebreak    ( ex_ebreak         ),
    .ex_mret      ( ex_mret           ),
    .ex_wfi       ( ex_wfi            ),
    .ex_illegal   ( ex_illegal        ),
    .ex_valid     ( ex_valid          ),
    .ex_alu_a_sel ( ex_alu_a_sel[1:0] ),
    .ex_alu_b_sel ( ex_alu_b_sel      ),
    .ex_alu_op    ( ex_alu_op[3:0]    ),
    .ex_wb_sel    ( ex_wb_sel[1:0]    ),
    .ex_funct3    ( ex_funct3[2:0]    ),
    .ex_rd        ( ex_rd[4:0]        ),
    .ex_rs1       ( ex_rs1[4:0]       ),
    .ex_rs1_sel   ( ex_rs1_sel[1:0]   ),
    .ex_rs2_sel   ( ex_rs2_sel[1:0]   ),
    .ex_pc        ( ex_pc[31:0]       ),
    .ex_pc_plus4  ( ex_pc_plus4[31:0] ),
    .ex_rs1_data  ( ex_rs1_data[31:0] ),
    .ex_rs2_data  ( ex_rs2_data[31:0] ),
    .ex_imm       ( ex_imm[31:0]      )
  );

  // Logic 7: Execute, forwarding
  // Two muxes choose the newest value of rs1 and rs2. Decode has already found out
  // where it is (Logic 5). Only ALU results are forwarded. That is enough:
  // - Loaded value: the instruction that needs it waits in decode (Logic 5)
  // - PC + 4 of a jal or jalr: the two instructions after a taken jump are thrown
  //   away, so nobody needs it before it can be read from the register file
  logic [3:0][31:0] rs1_mux_in;
  logic [3:0][31:0] rs2_mux_in;
  logic [31:0]      ex_rs1_value; // Newest value of rs1
  logic [31:0]      ex_rs2_value; // Newest value of rs2

  assign rs1_mux_in[0][31:0] = ex_rs1_data[31:0];    // FWD_REG
  assign rs1_mux_in[1][31:0] = mem_alu_result[31:0]; // FWD_MEM
  assign rs1_mux_in[2][31:0] = wb_alu_result[31:0];  // FWD_WB
  assign rs1_mux_in[3][31:0] = 32'd0;                // Not used
  assign rs2_mux_in[0][31:0] = ex_rs2_data[31:0];    // FWD_REG
  assign rs2_mux_in[1][31:0] = mem_alu_result[31:0]; // FWD_MEM
  assign rs2_mux_in[2][31:0] = wb_alu_result[31:0];  // FWD_WB
  assign rs2_mux_in[3][31:0] = 32'd0;                // Not used

  mux # (
    .DATA_WIDTH ( 32 ),
    .SEL_WIDTH  ( 2  )
  ) u_rs1_mux (
    .in  ( rs1_mux_in         ),
    .sel ( ex_rs1_sel[1:0]    ),
    .out ( ex_rs1_value[31:0] )
  );

  mux # (
    .DATA_WIDTH ( 32 ),
    .SEL_WIDTH  ( 2  )
  ) u_rs2_mux (
    .in  ( rs2_mux_in         ),
    .sel ( ex_rs2_sel[1:0]    ),
    .out ( ex_rs2_value[31:0] )
  );

  // Logic 8: Execute, the ALU
  // Two muxes choose the ALU inputs.
  logic [3:0][31:0] alu_a_mux_in;
  logic [1:0][31:0] alu_b_mux_in;
  logic [31:0]      ex_alu_a;
  logic [31:0]      ex_alu_b;

  assign alu_a_mux_in[0][31:0] = ex_rs1_value[31:0]; // A_RS1
  assign alu_a_mux_in[1][31:0] = ex_pc[31:0];        // A_PC
  assign alu_a_mux_in[2][31:0] = 32'd0;              // A_ZERO
  assign alu_a_mux_in[3][31:0] = 32'd0;              // Not used
  assign alu_b_mux_in[0][31:0] = ex_rs2_value[31:0]; // B_RS2
  assign alu_b_mux_in[1][31:0] = ex_imm[31:0];       // B_IMM

  mux # (
    .DATA_WIDTH ( 32 ),
    .SEL_WIDTH  ( 2  )
  ) u_alu_a_mux (
    .in  ( alu_a_mux_in      ),
    .sel ( ex_alu_a_sel[1:0] ),
    .out ( ex_alu_a[31:0]    )
  );

  mux # (
    .DATA_WIDTH ( 32 ),
    .SEL_WIDTH  ( 1  )
  ) u_alu_b_mux (
    .in  ( alu_b_mux_in   ),
    .sel ( ex_alu_b_sel   ),
    .out ( ex_alu_b[31:0] )
  );

  rv32_alu # (
    .DATA_WIDTH ( 32 )
  ) u_alu (
    .a      ( ex_alu_a[31:0]      ),
    .b      ( ex_alu_b[31:0]      ),
    .alu_op ( ex_alu_op[3:0]      ),
    .result ( ex_alu_result[31:0] )
  );

  // Logic 9: Execute, the next PC
  // The branch unit decides about jumps. The trap unit adds traps and mret, and tells
  // the PC mux in Logic 2 where to go. If this is not PC + 4 (ex_redirect = 1), the
  // hazard unit throws away the instructions in fetch and decode.
  // A trap also puts a bubble into memory, so the instruction changes nothing. The
  // older instructions in memory and write-back finish normally.
  logic        ex_jump_taken; // 1: the instruction jumps
  logic        ex_trap;       // 1: the instruction causes a trap
  logic [3:0]  ex_trap_cause;
  logic [31:0] ex_trap_tval;
  logic [1:0]  ex_addr_low;   // Lowest two bits of the ALU sum
  logic        ex_irq;        // 1: an interrupt is taken instead of the instruction
  logic        irq_request;   // An interrupt must be taken, from Logic 11
  logic [3:0]  irq_cause;

  assign ex_addr_low[1:0] = ex_alu_a[1:0] + ex_alu_b[1:0];

  // An interrupt needs an instruction in execute, whose address goes to mepc. If execute
  // is empty, it waits for the next one. wfi is not replaced but finishes, so that the
  // program goes on behind it.
  assign ex_irq = irq_request & ex_valid & ~ex_wfi;

  rv32_branch_unit # (
    .DATA_WIDTH ( 32 )
  ) u_branch_unit (
    .rs1_data ( ex_rs1_value[31:0] ),
    .rs2_data ( ex_rs2_value[31:0] ),
    .funct3   ( ex_funct3[2:0]     ),
    .branch   ( ex_branch          ),
    .jump     ( ex_jump            ),
    .pc_sel   ( ex_jump_taken      )
  );

  rv32_trap_unit u_trap_unit (
    .irq        ( ex_irq              ),
    .irq_cause  ( irq_cause[3:0]      ),
    .illegal    ( ex_illegal          ),
    .ecall      ( ex_ecall            ),
    .ebreak     ( ex_ebreak           ),
    .mret       ( ex_mret             ),
    .mem_read   ( ex_mem_read         ),
    .mem_write  ( ex_mem_write        ),
    .funct3     ( ex_funct3[2:0]      ),
    .jump_taken ( ex_jump_taken       ),
    .addr_low   ( ex_addr_low[1:0]    ),
    .alu_result ( ex_alu_result[31:0] ),
    .trap       ( ex_trap             ),
    .cause      ( ex_trap_cause[3:0]  ),
    .tval       ( ex_trap_tval[31:0]  ),
    .redirect   ( ex_redirect         ),
    .pc_sel     ( ex_pc_sel[1:0]      )
  );

  // Only while the pipeline moves. Otherwise a trap would be seen several times.
  assign trap = ex_trap & pipe_en;

  // Logic 10: Execute, multiply and divide
  // A multiplication needs 3 cycles and a division 34. The instruction waits in execute
  // until the last one. Both units also work while a memory is not ready.
  logic        ex_mul_done;
  logic [31:0] ex_mul_result;
  logic        ex_div_done;
  logic [31:0] ex_div_result;

  rv32_multiplier u_multiplier (
    .clk       ( clk                 ),
    .rst_n     ( rst_n               ),
    .mul       ( ex_mul              ),
    .leave     ( ex_en               ),
    .funct3    ( ex_funct3[2:0]      ),
    .rs1_value ( ex_rs1_value[31:0]  ),
    .rs2_value ( ex_rs2_value[31:0]  ),
    .done      ( ex_mul_done         ),
    .result    ( ex_mul_result[31:0] )
  );

  rv32_divider u_divider (
    .clk       ( clk                 ),
    .rst_n     ( rst_n               ),
    .div       ( ex_div              ),
    .leave     ( ex_en               ),
    .funct3    ( ex_funct3[2:0]      ),
    .rs1_value ( ex_rs1_value[31:0]  ),
    .rs2_value ( ex_rs2_value[31:0]  ),
    .done      ( ex_div_done         ),
    .result    ( ex_div_result[31:0] )
  );

  // Logic 11: Execute, CSRs and the result
  // The CSR address is in the immediate, and the constant of csrrwi, csrrsi and
  // csrrci is in the rs1 field. So a CSR instruction needs no new data signals.
  // The old value of the CSR, the product or the result of a division takes the place of
  // the ALU result. From here on it is treated like one, so it is also forwarded.
  // mem_alu_result and wb_alu_result hold any of the four.
  // wfi waits until an interrupt is waiting that is enabled in mie. mstatus.MIE does not
  // matter for that, as RISC-V requires.
  // Multiply and divide wait until they are done. An interrupt does not wait for
  // them, but replaces them. They have changed nothing yet, so they can start again later.
  logic             irq_waiting;
  logic             mem_bubble;    // Nothing goes to memory: a trap, or execute waits
  logic             ex_done;       // An instruction leaves execute without a trap
  logic [31:0]      ex_csr_data;   // Old value of the CSR
  logic             wfi_wait;
  logic             mul_wait;
  logic             div_wait;
  logic [1:0]       result_sel;
  logic [3:0][31:0] result_mux_in;
  logic [31:0]      ex_result;

  assign wfi_wait   = ex_wfi & ~irq_waiting;
  assign mul_wait   = ex_mul & ~ex_mul_done & ~ex_irq;
  assign div_wait   = ex_div & ~ex_div_done & ~ex_irq;
  assign ex_wait    = wfi_wait | mul_wait | div_wait;
  assign mem_bubble = ex_trap | ex_wait;
  assign ex_done    = ex_valid & ~mem_bubble & pipe_en;

  rv32_csr u_csr (
    .clk          ( clk                ),
    .rst_n        ( rst_n              ),
    .en           ( pipe_en            ),
    .csr          ( ex_csr             ),
    .addr         ( ex_imm[11:0]       ),
    .funct3       ( ex_funct3[2:0]     ),
    .rs1          ( ex_rs1[4:0]        ),
    .rs1_value    ( ex_rs1_value[31:0] ),
    .instr_done   ( ex_done            ),
    .irq_external ( irq_external       ),
    .irq_timer    ( irq_timer          ),
    .irq_software ( irq_software       ),
    .irq_waiting  ( irq_waiting        ),
    .irq_request  ( irq_request        ),
    .irq_cause    ( irq_cause[3:0]     ),
    .irq          ( ex_irq             ),
    .trap         ( ex_trap            ),
    .mret         ( ex_mret            ),
    .trap_pc      ( ex_pc[31:0]        ),
    .trap_cause   ( ex_trap_cause[3:0] ),
    .trap_tval    ( ex_trap_tval[31:0] ),
    .mtvec_pc     ( ex_mtvec_pc[31:0]  ),
    .mepc_pc      ( ex_mepc_pc[31:0]   ),
    .read_data    ( ex_csr_data[31:0]  )
  );

  assign result_mux_in[0][31:0] = ex_alu_result[31:0];
  assign result_mux_in[1][31:0] = ex_csr_data[31:0];
  assign result_mux_in[2][31:0] = ex_mul_result[31:0];
  assign result_mux_in[3][31:0] = ex_div_result[31:0];
  assign result_sel[1]          = ex_mul | ex_div;
  assign result_sel[0]          = ex_csr | ex_div;

  mux # (
    .DATA_WIDTH ( 32 ),
    .SEL_WIDTH  ( 2  )
  ) u_result_mux (
    .in  ( result_mux_in   ),
    .sel ( result_sel[1:0] ),
    .out ( ex_result[31:0] )
  );

  // Logic 12: Execute to memory
  rv32_ex_mem_reg u_ex_mem_reg (
    .clk            ( clk                  ),
    .rst_n          ( rst_n                ),
    .en             ( pipe_en              ),
    .bubble         ( mem_bubble           ),
    .ex_reg_write   ( ex_reg_write         ),
    .ex_mem_read    ( ex_mem_read          ),
    .ex_mem_write   ( ex_mem_write         ),
    .ex_wb_sel      ( ex_wb_sel[1:0]       ),
    .ex_funct3      ( ex_funct3[2:0]       ),
    .ex_rd          ( ex_rd[4:0]           ),
    .ex_pc_plus4    ( ex_pc_plus4[31:0]    ),
    .ex_alu_result  ( ex_result[31:0]      ),
    .ex_rs2_data    ( ex_rs2_value[31:0]   ),
    .mem_reg_write  ( mem_reg_write        ),
    .mem_mem_read   ( mem_mem_read         ),
    .mem_mem_write  ( mem_mem_write        ),
    .mem_wb_sel     ( mem_wb_sel[1:0]      ),
    .mem_funct3     ( mem_funct3[2:0]      ),
    .mem_rd         ( mem_rd[4:0]          ),
    .mem_pc_plus4   ( mem_pc_plus4[31:0]   ),
    .mem_alu_result ( mem_alu_result[31:0] ),
    .mem_rs2_data   ( mem_rs2_data[31:0]   )
  );

  // Logic 13: Memory
  // The ALU result is the address, and rs2 is the value to store. A store is
  // written at the next clock edge. A loaded value arrives in write-back.
  assign dmem_en               = pipe_en;
  assign dmem_read             = mem_mem_read;
  assign dmem_write            = mem_mem_write;
  assign dmem_funct3[2:0]      = mem_funct3[2:0];
  assign dmem_addr[31:0]       = mem_alu_result[31:0];
  assign dmem_store_data[31:0] = mem_rs2_data[31:0];

  rv32_mem_wb_reg u_mem_wb_reg (
    .clk            ( clk                  ),
    .rst_n          ( rst_n                ),
    .en             ( pipe_en              ),
    .mem_reg_write  ( mem_reg_write        ),
    .mem_wb_sel     ( mem_wb_sel[1:0]      ),
    .mem_rd         ( mem_rd[4:0]          ),
    .mem_pc_plus4   ( mem_pc_plus4[31:0]   ),
    .mem_alu_result ( mem_alu_result[31:0] ),
    .wb_reg_write   ( wb_reg_write         ),
    .wb_wb_sel      ( wb_wb_sel[1:0]       ),
    .wb_rd          ( wb_rd[4:0]           ),
    .wb_pc_plus4    ( wb_pc_plus4[31:0]    ),
    .wb_alu_result  ( wb_alu_result[31:0]  )
  );

  // Logic 14: Write-back
  // Chooses the value written to rd.
  logic [3:0][31:0] wb_mux_in;

  assign wb_mux_in[0][31:0] = wb_alu_result[31:0];  // WB_ALU
  assign wb_mux_in[1][31:0] = dmem_load_data[31:0]; // WB_MEM
  assign wb_mux_in[2][31:0] = wb_pc_plus4[31:0];    // WB_PC4
  assign wb_mux_in[3][31:0] = 32'd0;                // Not used

  mux # (
    .DATA_WIDTH ( 32 ),
    .SEL_WIDTH  ( 2  )
  ) u_wb_mux (
    .in  ( wb_mux_in      ),
    .sel ( wb_wb_sel[1:0] ),
    .out ( wb_data[31:0]  )
  );

  // While the pipeline stands still, a loaded value may not be there yet.
  assign wb_we = wb_reg_write & pipe_en;

`ifdef RV32_RETIRE_PORT
  // Logic 15: Retire port
  // Only for simulation: the CPU itself does not use it, and it does not exist
  // unless RV32_RETIRE_PORT is defined.
  logic [31:0] ex_next_pc;

  assign ex_next_pc[31:0] = ex_redirect ? if_pc_next[31:0] : ex_pc_plus4[31:0];

  rv32_retire_pipe u_retire_pipe (
    .clk              ( clk                   ),
    .rst_n            ( rst_n                 ),
    .en               ( pipe_en               ),
    .ex_en            ( ex_en                 ),
    .ex_wait          ( ex_wait               ),
    .id_instr         ( id_instr[31:0]        ),
    .ex_bubble        ( ex_bubble             ),
    .ex_pc            ( ex_pc[31:0]           ),
    .ex_next_pc       ( ex_next_pc[31:0]      ),
    .ex_trap          ( ex_trap               ),
    .ex_irq           ( ex_irq                ),
    .ex_cause         ( ex_trap_cause[3:0]    ),
    .mem_write        ( mem_mem_write         ),
    .mem_addr         ( mem_alu_result[31:0]  ),
    .mem_store_data   ( mem_rs2_data[31:0]    ),
    .wb_reg_write     ( wb_we                 ),
    .wb_rd            ( wb_rd[4:0]            ),
    .wb_data          ( wb_data[31:0]         ),
    .retire_valid     ( retire_valid          ),
    .retire_pc        ( retire_pc[31:0]       ),
    .retire_instr     ( retire_instr[31:0]    ),
    .retire_next_pc   ( retire_next_pc[31:0]  ),
    .retire_trap      ( retire_trap           ),
    .retire_irq       ( retire_irq            ),
    .retire_cause     ( retire_cause[3:0]     ),
    .retire_reg_write ( retire_reg_write      ),
    .retire_rd        ( retire_rd[4:0]        ),
    .retire_rd_data   ( retire_rd_data[31:0]  ),
    .retire_mem_write ( retire_mem_write      ),
    .retire_mem_addr  ( retire_mem_addr[31:0] ),
    .retire_mem_data  ( retire_mem_data[31:0] )
  );
`endif

endmodule
