//------------------------------------------------------------------------------
// Block       : rv32_top_tb
// Description :
//   Runs program.hex on rv32_top and writes one line per clock cycle to
//   actual.txt, followed by the final registers and data memory. The format is
//   the same as expected.txt from rv32_model.py.
//   Options: +max=N  stop after N cycles (use the same N as the model)
//            +wave   write rv32_top_tb.vcd for GTKWave
//------------------------------------------------------------------------------
`timescale 1ns/1ps
module rv32_top_tb;

  logic        clk;
  logic        rst_n;
  logic [31:0] pc;
  logic        illegal;

  integer file;
  integer max_cycles;
  integer cycle;
  integer i;
  logic   done;

  rv32_top # (
    .INIT_FILE ( "program.hex" )
  ) dut (
    .clk     ( clk     ),
    .rst_n   ( rst_n   ),
    .pc      ( pc      ),
    .illegal ( illegal )
  );

  // Clock: rising edges at 5, 15, 25 ns...
  initial clk = 1'b0;
  always #5 clk = ~clk;

  initial begin
    if (!$value$plusargs("max=%d", max_cycles)) max_cycles = 5000;
    if ($test$plusargs("wave")) begin
      $dumpfile("rv32_top_tb.vcd");
      $dumpvars(0, rv32_top_tb);
    end

    // The model starts with an empty memory, so clear the RAMs too
    for (i = 0; i < 1024; i = i + 1) begin
      dut.u_dmem.gen_byte[0].u_ram.mem[i] = 8'd0;
      dut.u_dmem.gen_byte[1].u_ram.mem[i] = 8'd0;
      dut.u_dmem.gen_byte[2].u_ram.mem[i] = 8'd0;
      dut.u_dmem.gen_byte[3].u_ram.mem[i] = 8'd0;
    end

    file  = $fopen("actual.txt", "w");
    cycle = 0;
    done  = 1'b0;
    rst_n = 1'b0;
    @(negedge clk);
    rst_n = 1'b1;

    while (!done) begin
      // Record this cycle in the clock's low phase, before the rising edge that
      // finishes the instruction
      #1;
      cycle = cycle + 1;
      $fdisplay(file, "%08x %08x %0d %2d %08x %0d %08x %08x %0d",
        pc, dut.imem_instr,
        dut.u_core.reg_write,
        dut.u_core.reg_write ? dut.u_core.rd      : 5'd0,
        dut.u_core.reg_write ? dut.u_core.wb_data : 32'd0,
        dut.dmem_write,
        dut.dmem_write ? dut.dmem_addr       : 32'd0,
        dut.dmem_write ? dut.dmem_store_data : 32'd0,
        illegal);
      // Finished: the instruction jumps to itself, or the cycle limit is reached
      done = (dut.u_core.pc_next === pc) || (cycle >= max_cycles);
      @(negedge clk);
    end

    for (i = 0; i < 32; i = i + 1)
      $fdisplay(file, "x%0d %08x", i, dut.u_core.u_regfile.regs[i]);
    for (i = 0; i < 1024; i = i + 1)
      $fdisplay(file, "mem %08x %02x%02x%02x%02x", 4*i,
        dut.u_dmem.gen_byte[3].u_ram.mem[i], dut.u_dmem.gen_byte[2].u_ram.mem[i],
        dut.u_dmem.gen_byte[1].u_ram.mem[i], dut.u_dmem.gen_byte[0].u_ram.mem[i]);
    $fclose(file);
    $finish;
  end

endmodule
