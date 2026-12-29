// Signals for the waveform, one per line. Add or remove lines as you like.
// tb/testbench.sv includes this file when RV32_SHORT_WAVES is defined, which
// design.sv does. Without it, the waveform contains every signal.
$dumpvars(0, clk);
$dumpvars(0, rst_n);
// Address of the instruction in each stage
$dumpvars(0, dut.u_core.if_pc);
$dumpvars(0, dut.u_core.id_pc);
$dumpvars(0, dut.u_core.ex_pc);
$dumpvars(0, dut.u_core.u_retire_pipe.mem_pc);
$dumpvars(0, retire_pc);
// Is there an instruction in the stage?
$dumpvars(0, dut.u_core.id_valid);
$dumpvars(0, dut.u_core.u_retire_pipe.ex_valid);
$dumpvars(0, dut.u_core.u_retire_pipe.mem_valid);
$dumpvars(0, retire_valid);
// Stand still, stall and flush
$dumpvars(0, dut.u_core.pipe_en);
$dumpvars(0, dut.u_core.fetch_en);
$dumpvars(0, dut.u_core.ex_bubble);
$dumpvars(0, dut.u_core.ex_redirect);
$dumpvars(0, dut.u_core.ex_trap);
// Results
$dumpvars(0, dut.u_core.ex_alu_result);
$dumpvars(0, dut.u_core.ex_mul);
$dumpvars(0, dut.u_core.ex_div);
$dumpvars(0, dut.u_core.ex_wait);
$dumpvars(0, dut.u_core.ex_mul_result);
$dumpvars(0, dut.u_core.ex_div_result);
$dumpvars(0, dut.u_core.ex_result);
$dumpvars(0, dut.u_core.dmem_write);
$dumpvars(0, dut.u_core.wb_reg_write);
$dumpvars(0, dut.u_core.wb_rd);
$dumpvars(0, dut.u_core.wb_data);
