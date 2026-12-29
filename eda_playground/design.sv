// Single-cycle RV32I CPU. Order matters: rv32_pkg first, rv32_top last.
`timescale 1ns/1ps

// The testbench needs the retire port
`define RV32_RETIRE_PORT

`include "rv32_pkg.sv"
`include "standard_macros.sv"
`include "rv32_regfile.sv"
`include "rv32_alu.sv"
`include "rv32_imm_gen.sv"
`include "rv32_instruction_decoder.sv"
`include "rv32_branch_unit.sv"
`include "rv32_imem.sv"
`include "rv32_dmem.sv"
`include "rv32_core.sv"
`include "rv32_top.sv"
