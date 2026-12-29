//------------------------------------------------------------------------------
// Block       : rv32_top_tb
// Description :
//   Runs program.hex on rv32_top and writes one line per finished instruction
//   to actual.txt, followed by the final registers and data memory. The format is
//   the same as expected.txt from rv32_model.py.
//   Options: +max=N  stop after N instructions (use the same N as the model)
//            +wave   write rv32_top_tb.vcd for GTKWave
//            +irq=N  random interrupts, with N as the first random number. 0: none
//------------------------------------------------------------------------------
`timescale 1ns/1ps
module rv32_top_tb;

  logic        clk;
  logic        rst_n;
  logic [31:0] pc;
  logic        trap;
  logic [2:0]  irq_lines;         // external, timer, software
  logic        retire_valid;
  logic [31:0] retire_pc;
  logic [31:0] retire_instr;
  logic [31:0] retire_next_pc;
  logic        retire_trap;
  logic        retire_irq;
  logic [3:0]  retire_cause;
  logic        retire_reg_write;
  logic [4:0]  retire_rd;
  logic [31:0] retire_rd_data;
  logic        retire_mem_write;
  logic [31:0] retire_mem_addr;
  logic [31:0] retire_mem_data;

  integer file;
  integer max_instr;
  integer cycle;
  integer finished;   // Finished instructions
  integer i;
  integer irq_seed;

  // Interrupt inputs in the last IRQ_WINDOW cycles. The model needs to know which ones
  // were 1 at some time, and which ones all the time
  localparam IRQ_WINDOW = 12;
  logic [2:0]  irq_history [0:IRQ_WINDOW-1];
  logic [2:0]  irq_ever;
  logic [2:0]  irq_always;

  function [11:0] mip_bits(input logic [2:0] lines);
    mip_bits = {lines[2], 3'd0, lines[1], 3'd0, lines[0], 3'd0};
  endfunction

  // Each input goes to 1 about every 64 cycles, and back to 0 after about 8
  function next_line(input logic line);
    next_line = line ? ($random(irq_seed) & 7) != 0 : ($random(irq_seed) & 63) == 0;
  endfunction
  logic   done;

  rv32_top # (
    .INIT_FILE ( "program.hex" )
  ) dut (
    .clk              ( clk              ),
    .rst_n            ( rst_n            ),
    .irq_external     ( irq_lines[2]     ),
    .irq_timer        ( irq_lines[1]     ),
    .irq_software     ( irq_lines[0]     ),
    .pc               ( pc               ),
    .trap             ( trap             ),
    .retire_valid     ( retire_valid     ),
    .retire_pc        ( retire_pc        ),
    .retire_instr     ( retire_instr     ),
    .retire_next_pc   ( retire_next_pc   ),
    .retire_trap      ( retire_trap      ),
    .retire_irq       ( retire_irq       ),
    .retire_cause     ( retire_cause     ),
    .retire_reg_write ( retire_reg_write ),
    .retire_rd        ( retire_rd        ),
    .retire_rd_data   ( retire_rd_data   ),
    .retire_mem_write ( retire_mem_write ),
    .retire_mem_addr  ( retire_mem_addr  ),
    .retire_mem_data  ( retire_mem_data  )
  );

  // Clock: rising edges at 5, 15, 25 ns...
  initial clk = 1'b0;
  always #5 clk = ~clk;

  initial begin
    if (!$value$plusargs("max=%d", max_instr)) max_instr = 5000;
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

    if (!$value$plusargs("irq=%d", irq_seed)) irq_seed = 0;
    irq_lines = 3'b000;
    for (i = 0; i < IRQ_WINDOW; i = i + 1) irq_history[i] = 3'b000;

    file  = $fopen("actual.txt", "w");
    cycle = 0;
    finished = 0;
    done  = 1'b0;
    rst_n = 1'b0;
    @(negedge clk);
    rst_n = 1'b1;

    while (!done) begin
      // Look in the clock's low phase, before the rising edge that finishes the
      // instruction
      #1;
      cycle = cycle + 1;
      for (i = IRQ_WINDOW - 1; i > 0; i = i - 1) irq_history[i] = irq_history[i-1];
      irq_history[0] = irq_lines;
      irq_ever   = 3'b000;
      irq_always = 3'b111;
      for (i = 0; i < IRQ_WINDOW; i = i + 1) begin
        irq_ever   = irq_ever   | irq_history[i];
        irq_always = irq_always & irq_history[i];
      end
      if (retire_valid === 1'b1) begin
        finished = finished + 1;
        $fdisplay(file, "%08x %08x %0d %2d %08x %0d %08x %08x %0d %0d %2d %03x %03x",
          retire_pc, retire_instr,
          retire_reg_write,
          retire_reg_write ? retire_rd       : 5'd0,
          retire_reg_write ? retire_rd_data  : 32'd0,
          retire_mem_write,
          retire_mem_write ? retire_mem_addr : 32'd0,
          retire_mem_write ? retire_mem_data : 32'd0,
          retire_trap, retire_irq,
          retire_trap ? retire_cause : 4'd0,
          mip_bits(irq_ever), mip_bits(irq_always));
        // Finished: the instruction jumps to itself, or the limit is reached
        done = (retire_next_pc === retire_pc) || (finished >= max_instr);
      end
      // An empty write-back stage must not report anything. This extra line makes
      // the check fail
      else if ({retire_valid, retire_trap, retire_irq, retire_reg_write, retire_mem_write} !== 5'b00000)
        $fdisplay(file, "output without an instruction in cycle %0d", cycle);
      // A CPU that stopped: actual.txt is too short, and the check fails
      if (cycle >= 10 * max_instr) done = 1'b1;
      @(negedge clk);
      if (irq_seed != 0) begin
        irq_lines[2] = next_line(irq_lines[2]);
        irq_lines[1] = next_line(irq_lines[1]);
        irq_lines[0] = next_line(irq_lines[0]);
      end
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
