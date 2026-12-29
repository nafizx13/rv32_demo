//------------------------------------------------------------------------------
// Block       : rv32_top_tb
// Description :
//   Runs program.hex on rv32_top and writes one line per finished instruction
//   to actual.txt, followed by the final registers and data memory. The format is
//   the same as expected.txt from rv32_model.py.
//   Options: +max=N  stop after N instructions (use the same N as the model)
//            +wave   write rv32_top_tb.vcd for GTKWave
//------------------------------------------------------------------------------
`timescale 1ns/1ps
module rv32_top_tb;

  logic        clk;
  logic        rst_n;
  logic [31:0] pc;
  logic        illegal;
  logic        retire_valid;
  logic [31:0] retire_pc;
  logic [31:0] retire_instr;
  logic [31:0] retire_next_pc;
  logic        retire_illegal;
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
  logic   done;

  rv32_top # (
    .INIT_FILE ( "program.hex" )
  ) dut (
    .clk              ( clk              ),
    .rst_n            ( rst_n            ),
    .pc               ( pc               ),
    .illegal          ( illegal          ),
    .retire_valid     ( retire_valid     ),
    .retire_pc        ( retire_pc        ),
    .retire_instr     ( retire_instr     ),
    .retire_next_pc   ( retire_next_pc   ),
    .retire_illegal   ( retire_illegal   ),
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
      if (retire_valid === 1'b1) begin
        finished = finished + 1;
        $fdisplay(file, "%08x %08x %0d %2d %08x %0d %08x %08x %0d",
          retire_pc, retire_instr,
          retire_reg_write,
          retire_reg_write ? retire_rd       : 5'd0,
          retire_reg_write ? retire_rd_data  : 32'd0,
          retire_mem_write,
          retire_mem_write ? retire_mem_addr : 32'd0,
          retire_mem_write ? retire_mem_data : 32'd0,
          retire_illegal);
        // Finished: the instruction jumps to itself, or the limit is reached
        done = (retire_next_pc === retire_pc) || (finished >= max_instr);
      end
      // An empty write-back stage must not report anything. This extra line makes
      // the check fail
      else if ({retire_valid, illegal, retire_reg_write, retire_mem_write} !== 4'b0000)
        $fdisplay(file, "output without an instruction in cycle %0d", cycle);
      // A CPU that stopped: actual.txt is too short, and the check fails
      if (cycle >= 10 * max_instr) done = 1'b1;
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
