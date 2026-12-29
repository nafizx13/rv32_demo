// Five-stage RV32I pipeline. Order matters: rv32_pkg first, rv32_top last.
`timescale 1ns/1ps

// The testbench needs the retire port
`define RV32_RETIRE_PORT

// The waveform contains only the signals listed in signals.sv. Remove this line to
// record every signal
`define RV32_SHORT_WAVES

// Slow memories: remove the // to let both memories wait 0 to 3 cycles at random
// `define RV32_RANDOM_WAIT

`include "rv32_pkg.sv"
`include "standard_macros.sv"
`include "rv32_regfile.sv"
`include "rv32_alu.sv"
`include "rv32_multiplier.sv"
`include "rv32_divider.sv"
`include "rv32_imm_gen.sv"
`include "rv32_instruction_decoder.sv"
`include "rv32_branch_unit.sv"
`include "rv32_csr.sv"
`include "rv32_trap_unit.sv"
`include "rv32_random_wait.sv"
`include "rv32_imem.sv"
`include "rv32_dmem.sv"
`include "rv32_if_id_reg.sv"
`include "rv32_id_ex_reg.sv"
`include "rv32_ex_mem_reg.sv"
`include "rv32_mem_wb_reg.sv"
`include "rv32_hazard_unit.sv"
`include "rv32_forward_unit.sv"
`include "rv32_retire_pipe.sv"
`include "rv32_core.sv"
`include "rv32_top.sv"
