//------------------------------------------------------------------------------
// Block       : rv32_core
// Type        : Sequential (PC and registers), the rest is combinational
// Instantiates: dff, mux, rv32_instruction_decoder, rv32_regfile, rv32_imm_gen,
//               rv32_alu, rv32_branch_unit
// Description :
//   Single-cycle RV32I CPU. Every instruction is fetched, decoded, executed and
//   finished in one clock cycle.
//   This block holds the PC and connects all the other blocks. The instruction
//   and data memories are outside, connected through the imem_ and dmem_ ports.
//   An illegal instruction sets illegal = 1, changes nothing, and the CPU
//   continues at PC + 4. Traps are added in Stage 3.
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
  output logic [31:0] imem_addr,        // Address of the instruction (the PC)
  input  logic [31:0] imem_instr,       // Instruction at that address
  output logic        dmem_read,        // Load
  output logic        dmem_write,       // Store
  output logic [2:0]  dmem_funct3,      // Load or store size, signed or unsigned
  output logic [31:0] dmem_addr,        // Load or store address
  output logic [31:0] dmem_store_data,  // Value to store
  input  logic [31:0] dmem_load_data,   // Loaded value
`ifdef RV32_RETIRE_PORT
  output logic        retire_valid,     // An instruction finishes in this cycle
  output logic [31:0] retire_pc,        // Its address
  output logic [31:0] retire_instr,     // The instruction itself
  output logic [31:0] retire_next_pc,   // Address of the instruction after it
  output logic        retire_illegal,   // It is not valid and changes nothing
  output logic        retire_reg_write, // It writes a register
  output logic [4:0]  retire_rd,        // Register number
  output logic [31:0] retire_rd_data,   // Value written to the register
  output logic        retire_mem_write, // It is a store
  output logic [31:0] retire_mem_addr,  // Store address
  output logic [31:0] retire_mem_data,  // Value of rs2, to be stored
`endif
  output logic        illegal           // Current instruction is not valid
);

  // Logic 1: Program counter
  // Holds the address of the current instruction. It takes the next address at
  // every rising clock edge, and starts at RESET_PC.
  logic [31:0] pc;
  logic [31:0] pc_next;

  dff # (
    .FLOP_WIDTH  ( 32       ),
    .RESET_VALUE ( RESET_PC )
  ) u_pc (
    .clk   ( clk           ),
    .rst_n ( rst_n         ),
    .en    ( 1'b1          ),
    .d     ( pc_next[31:0] ),
    .q     ( pc[31:0]      )
  );

  // Logic 2: Fetch
  // The PC goes to the instruction memory, and the instruction comes back in the
  // same cycle. It is split into the fields that RISC-V defines.
  logic [31:0] instr;
  logic [6:0]  opcode;
  logic [4:0]  rd;
  logic [2:0]  funct3;
  logic [4:0]  rs1;
  logic [4:0]  rs2;
  logic [6:0]  funct7;

  assign imem_addr[31:0] = pc[31:0];
  assign instr[31:0]     = imem_instr[31:0];

  assign opcode[6:0] = instr[6:0];
  assign rd[4:0]     = instr[11:7];
  assign funct3[2:0] = instr[14:12];
  assign rs1[4:0]    = instr[19:15];
  assign rs2[4:0]    = instr[24:20];
  assign funct7[6:0] = instr[31:25];

  // Logic 3: Decode
  // Sets all the control signals for this instruction.
  logic [2:0] imm_sel;
  logic [1:0] alu_a_sel;
  logic       alu_b_sel;
  logic [3:0] alu_op;
  logic [1:0] wb_sel;
  logic       reg_write;
  logic       branch;
  logic       jump;

  rv32_instruction_decoder u_instruction_decoder (
    .opcode    ( opcode[6:0]    ),
    .funct3    ( funct3[2:0]    ),
    .funct7    ( funct7[6:0]    ),
    .imm_sel   ( imm_sel[2:0]   ),
    .alu_a_sel ( alu_a_sel[1:0] ),
    .alu_b_sel ( alu_b_sel      ),
    .alu_op    ( alu_op[3:0]    ),
    .wb_sel    ( wb_sel[1:0]    ),
    .reg_write ( reg_write      ),
    .mem_read  ( dmem_read      ),
    .mem_write ( dmem_write     ),
    .branch    ( branch         ),
    .jump      ( jump           ),
    .illegal   ( illegal        )
  );

  // Logic 4: Read the registers and build the immediate
  logic [31:0] rs1_data;
  logic [31:0] rs2_data;
  logic [31:0] wb_data; // Value written to rd, from Logic 8
  logic [31:0] imm;

  rv32_regfile # (
    .DATA_WIDTH ( 32 ),
    .ADDR_WIDTH ( 5  )
  ) u_regfile (
    .clk      ( clk            ),
    .rst_n    ( rst_n          ),
    .we       ( reg_write      ),
    .rs1_addr ( rs1[4:0]       ),
    .rs2_addr ( rs2[4:0]       ),
    .wr_addr  ( rd[4:0]        ),
    .wr_data  ( wb_data[31:0]  ),
    .rs1_data ( rs1_data[31:0] ),
    .rs2_data ( rs2_data[31:0] )
  );

  rv32_imm_gen u_imm_gen (
    .instr   ( instr[31:7]  ),
    .imm_sel ( imm_sel[2:0] ),
    .imm     ( imm[31:0]    )
  );

  // Logic 5: Execute
  // Two muxes choose the ALU inputs. In a mux, the last item in { } is input 0.
  //   alu_a_sel: 0 = rs1, 1 = PC, 2 = zero, 3 = not used
  //   alu_b_sel: 0 = rs2, 1 = immediate
  logic [31:0] alu_a;
  logic [31:0] alu_b;
  logic [31:0] alu_result;

  mux # (
    .DATA_WIDTH ( 32 ),
    .SEL_WIDTH  ( 2  )
  ) u_alu_a_mux (
    .in  ( {32'd0, 32'd0, pc[31:0], rs1_data[31:0]} ),
    .sel ( alu_a_sel[1:0]                           ),
    .out ( alu_a[31:0]                              )
  );

  mux # (
    .DATA_WIDTH ( 32 ),
    .SEL_WIDTH  ( 1  )
  ) u_alu_b_mux (
    .in  ( {imm[31:0], rs2_data[31:0]} ),
    .sel ( alu_b_sel                   ),
    .out ( alu_b[31:0]                 )
  );

  rv32_alu # (
    .DATA_WIDTH ( 32 )
  ) u_alu (
    .a      ( alu_a[31:0]      ),
    .b      ( alu_b[31:0]      ),
    .alu_op ( alu_op[3:0]      ),
    .result ( alu_result[31:0] )
  );

  // Logic 6: Next PC
  // pc_sel = 0: PC + 4, the next instruction
  // pc_sel = 1: the jump target from the ALU. Bit 0 is cleared, as RISC-V
  //             requires for jalr.
  logic [31:0] pc_plus4;
  logic        pc_sel;

  assign pc_plus4[31:0] = pc[31:0] + 32'd4;

  rv32_branch_unit # (
    .DATA_WIDTH ( 32 )
  ) u_branch_unit (
    .rs1_data ( rs1_data[31:0] ),
    .rs2_data ( rs2_data[31:0] ),
    .funct3   ( funct3[2:0]    ),
    .branch   ( branch         ),
    .jump     ( jump           ),
    .pc_sel   ( pc_sel         )
  );

  mux # (
    .DATA_WIDTH ( 32 ),
    .SEL_WIDTH  ( 1  )
  ) u_pc_mux (
    .in  ( {{alu_result[31:1], 1'b0}, pc_plus4[31:0]} ),
    .sel ( pc_sel                                     ),
    .out ( pc_next[31:0]                              )
  );

  // Logic 7: Data memory access
  // The ALU gives the address, and rs2 gives the value to store.
  assign dmem_funct3[2:0]      = funct3[2:0];
  assign dmem_addr[31:0]       = alu_result[31:0];
  assign dmem_store_data[31:0] = rs2_data[31:0];

  // Logic 8: Write-back
  // Chooses the value written to rd.
  //   wb_sel: 0 = ALU result, 1 = loaded value, 2 = PC + 4, 3 = not used
  mux # (
    .DATA_WIDTH ( 32 ),
    .SEL_WIDTH  ( 2  )
  ) u_wb_mux (
    .in  ( {32'd0, pc_plus4[31:0], dmem_load_data[31:0], alu_result[31:0]} ),
    .sel ( wb_sel[1:0]                                                     ),
    .out ( wb_data[31:0]                                                   )
  );

`ifdef RV32_RETIRE_PORT
  // Logic 9: Retire port
  // Only for simulation: the CPU itself does not use it, and it does not exist
  // unless RV32_RETIRE_PORT is defined.
  // Reports the instruction that finishes in this cycle. The testbenches check
  // this port, so they do not need to know how many cycles an instruction takes.
  // In a single-cycle CPU one instruction finishes in every cycle, so
  // retire_valid is always 1.
  assign retire_valid          = 1'b1;
  assign retire_pc[31:0]       = pc[31:0];
  assign retire_instr[31:0]    = instr[31:0];
  assign retire_next_pc[31:0]  = pc_next[31:0];
  assign retire_illegal        = illegal;
  assign retire_reg_write      = reg_write;
  assign retire_rd[4:0]        = rd[4:0];
  assign retire_rd_data[31:0]  = wb_data[31:0];
  assign retire_mem_write      = dmem_write;
  assign retire_mem_addr[31:0] = dmem_addr[31:0];
  assign retire_mem_data[31:0] = dmem_store_data[31:0];
`endif

endmodule
