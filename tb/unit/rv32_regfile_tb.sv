`timescale 1ns/1ps
module rv32_regfile_tb;
  logic        clk = 0, rst_n = 1, we = 0;
  logic [4:0]  rs1_addr = 0, rs2_addr = 0, wr_addr = 0;
  logic [31:0] wr_data = 0, rs1_data, rs2_data;
  int errors = 0;

  rv32_regfile dut (.*);
  always #5 clk = ~clk;

  // Drive on the falling edge so inputs are stable at the rising edge
  task write_reg(input logic [4:0] a, input logic [31:0] d, input logic en);
    @(negedge clk); we = en; wr_addr = a; wr_data = d;
    @(negedge clk); we = 0;
  endtask

  task check(input string name, input logic [31:0] got, input logic [31:0] exp);
    if (got !== exp) begin
      errors++;
      $display("FAIL %s: got %h, expected %h", name, got, exp);
    end
  endtask

  function automatic logic [31:0] pat(input int i);
    return 32'hA5A5_0000 ^ (i * 32'h0101_0101);
  endfunction

  task check_all_zero(input string name);
    for (int i = 0; i < 32; i++) begin
      rs1_addr = i[4:0]; rs2_addr = i[4:0]; #0.1;
      check(name, rs1_data, 32'd0);
      check(name, rs2_data, 32'd0);
    end
  endtask

  initial begin
    // 0. Reset clears every register
    #2 rst_n = 0; #1;
    check_all_zero("after reset");
    @(negedge clk); rst_n = 1;

    // 1. x0 reads 0, even after a write to it
    write_reg(5'd0, 32'hFFFF_FFFF, 1'b1);
    rs1_addr = 0; rs2_addr = 0; #1;
    check("x0 port1", rs1_data, 32'd0);
    check("x0 port2", rs2_data, 32'd0);

    // 2. Write every register, then read all back on both ports
    for (int i = 1; i < 32; i++) write_reg(i[4:0], pat(i), 1'b1);
    for (int i = 1; i < 32; i++) begin
      rs1_addr = i[4:0]; rs2_addr = 5'd31 - i[4:0]; #1;
      check("port1", rs1_data, pat(i));
      check("port2", rs2_data, (i == 31) ? 32'd0 : pat(31 - i));
    end

    // 3. we = 0 must not write
    write_reg(5'd7, 32'hDEAD_BEEF, 1'b0);
    rs1_addr = 7; #1;
    check("we=0", rs1_data, pat(7));

    // 4. Bypass: a read in the same cycle as the write gives the new value
    @(negedge clk); we = 1; wr_addr = 9; wr_data = 32'h1234_5678; rs1_addr = 9; rs2_addr = 10; #1;
    check("bypass port1",         rs1_data, 32'h1234_5678);
    check("port2 not affected",   rs2_data, pat(10));
    rs1_addr = 10; rs2_addr = 9; #1;
    check("bypass port2",         rs2_data, 32'h1234_5678);
    check("port1 not affected",   rs1_data, pat(10));
    we = 0; #1;
    check("no bypass with we=0",  rs2_data, pat(9));
    we = 1;
    @(posedge clk); #1; we = 0; #1;
    check("stored after edge",    rs2_data, 32'h1234_5678);
    //    x0 is never bypassed
    @(negedge clk); we = 1; wr_addr = 0; wr_data = 32'hFFFF_FFFF; rs1_addr = 0; rs2_addr = 0; #1;
    check("x0 no bypass port1",   rs1_data, 32'd0);
    check("x0 no bypass port2",   rs2_data, 32'd0);
    we = 0;

    // 5. Reset clears written data without waiting for a clock edge,
    //    and blocks a write while it is active
    @(negedge clk); rst_n = 0; #0.1;
    rs1_addr = 9; #0.1;
    check("async reset", rs1_data, 32'd0);
    we = 1; wr_addr = 3; wr_data = 32'hFFFF_FFFF;
    @(posedge clk); #1; we = 0;
    check_all_zero("write during reset");
    rst_n = 1;

    if (errors == 0) $display("PASS: all register file checks passed");
    else             $display("FAILED with %0d errors", errors);
    $finish;
  end
endmodule
