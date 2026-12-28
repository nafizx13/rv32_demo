`timescale 1ns/1ps
module rv32_alu_tb;
  import rv32_pkg::*;
  logic [31:0] a, b, result;
  logic [3:0]  alu_op;
  int errors = 0, checks = 0;

  rv32_alu dut (.*);

  task check(input logic [3:0] op, input logic [31:0] x, y, exp);
    alu_op = op; a = x; b = y; #1;
    checks++;
    if (result !== exp) begin
      errors++;
      $display("FAIL op=%b a=%h b=%h: got %h, expected %h", op, x, y, result, exp);
    end
  endtask

  // Reference model, written differently from the RTL on purpose
  function automatic logic [31:0] model(input logic [3:0] op, input logic [31:0] x, y);
    logic [63:0] sx;
    logic        ltu;
    sx  = {{32{x[31]}}, x};
    ltu = ({1'b0, x} - {1'b0, y}) >> 32;             // borrow out
    case (op)
      4'b0000: model = x + y;
      4'b1000: model = x + ~y + 32'd1;
      4'b0001: begin model = x; repeat (y[4:0]) model = {model[30:0], 1'b0}; end
      4'b0010: model = (x[31] != y[31]) ? {31'd0, x[31]} : {31'd0, ltu};
      4'b0011: model = {31'd0, ltu};
      4'b0100: model = (x & ~y) | (~x & y);
      4'b0101: begin model = x; repeat (y[4:0]) model = {1'b0, model[31:1]}; end
      4'b1101: begin repeat (y[4:0]) sx = {1'b0, sx[63:1]}; model = sx[31:0]; end
      4'b0110: model = ~(~x & ~y);
      4'b0111: model = ~(~x | ~y);
      default: model = 32'd0;
    endcase
  endfunction

  logic [31:0] corner [0:6];
  logic [31:0] ra, rb;

  initial begin
    // 1. Directed cases, expected values worked out by hand
    check(ALU_ADD,  32'd5,         32'd7,         32'd12);
    check(ALU_ADD,  32'hFFFF_FFFF, 32'd1,         32'd0);          // wraps
    check(ALU_SUB,  32'd5,         32'd7,         32'hFFFF_FFFE);  // -2
    check(ALU_SLT,  32'hFFFF_FFFF, 32'd1,         32'd1);          // -1 < 1
    check(ALU_SLTU, 32'hFFFF_FFFF, 32'd1,         32'd0);          // max > 1
    check(ALU_SLT,  32'h8000_0000, 32'h7FFF_FFFF, 32'd1);          // min < max
    check(ALU_SRL,  32'h8000_0000, 32'd4,         32'h0800_0000);  // fill 0
    check(ALU_SRA,  32'h8000_0000, 32'd4,         32'hF800_0000);  // copy sign
    check(ALU_SLL,  32'd1,         32'd33,        32'd2);          // 33 -> 1
    check(ALU_XOR,  32'hFF00_FF00, 32'h0F0F_0F0F, 32'hF00F_F00F);
    check(ALU_OR,   32'hFF00_0000, 32'h0000_00FF, 32'hFF00_00FF);
    check(ALU_AND,  32'hFF00_FF00, 32'h0F0F_0F0F, 32'h0F00_0F00);

    // 2. Every pair of corner values, then random values, on all 10 operations
    corner[0] = 0;             corner[1] = 1;             corner[2] = 32'hFFFF_FFFF;
    corner[3] = 32'h7FFF_FFFF; corner[4] = 32'h8000_0000; corner[5] = 31;
    corner[6] = 32;
    for (int op = 0; op < 16; op++) begin
      // Codes 9-12, 14 and 15 are unused
      if ((op < 9) || (op == 13)) begin
      for (int i = 0; i < 7; i++)
        for (int j = 0; j < 7; j++)
          check(op[3:0], corner[i], corner[j],
                model(op[3:0], corner[i], corner[j]));
      for (int n = 0; n < 1000; n++) begin
        ra = $urandom; rb = $urandom;
        check(op[3:0], ra, rb, model(op[3:0], ra, rb));
      end
      end
    end

    if (errors == 0) $display("PASS: all %0d ALU checks passed", checks);
    else             $display("FAILED: %0d of %0d checks", errors, checks);
    $finish;
  end
endmodule
