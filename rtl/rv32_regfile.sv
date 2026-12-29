//------------------------------------------------------------------------------
// Block       : rv32_regfile
// Type        : Sequential write, combinational read
// Instantiates: decoder_w_en, dff, mux
// Description :
//   RV32I register file: x0 to x31, 32 bits each, with two read ports and one
//   write port.
//   - Write: wr_data is stored in register wr_addr at the rising clock edge
//     when we = 1.
//   - Read : rs1_data and rs2_data follow their addresses in the same cycle.
//     Reading a register while it is being written returns the new value: it is
//     taken directly from wr_data (bypass).
//   - x0   : tied to 0 and has no flops, so writes to it are ignored.
//   - Reset: x1 to x31 are cleared to 0.
//------------------------------------------------------------------------------
module rv32_regfile # (
  parameter DATA_WIDTH = 32,
  parameter ADDR_WIDTH = 5
)(
  input  logic                  clk,      // Clock
  input  logic                  rst_n,    // Active-low asynchronous reset
  input  logic                  we,       // Write enable
  input  logic [ADDR_WIDTH-1:0] rs1_addr, // Read port 1 register number
  input  logic [ADDR_WIDTH-1:0] rs2_addr, // Read port 2 register number
  input  logic [ADDR_WIDTH-1:0] wr_addr,  // Write port register number (rd field)
  input  logic [DATA_WIDTH-1:0] wr_data,  // Write data
  output logic [DATA_WIDTH-1:0] rs1_data, // Read port 1 data
  output logic [DATA_WIDTH-1:0] rs2_data  // Read port 2 data
);

  // Logic 1: Sizes and signals
  // A 5-bit register number selects one of 2**5 = 32 registers.
  // regs[3] is the full 32-bit value of x3.
  localparam REG_COUNT = 2**ADDR_WIDTH;

  logic [REG_COUNT-1:0][DATA_WIDTH-1:0] regs;
  logic [REG_COUNT-1:0]                 wr_en; // One write enable per register

  // Logic 2: Write decoder
  // Turns wr_addr into one enable per register. At most one bit of wr_en is 1,
  // and all bits are 0 when we = 0.
  decoder_w_en # (
    .IN_WIDTH ( ADDR_WIDTH )
  ) u_wr_decoder (
    .en  ( we                      ),
    .in  ( wr_addr[ADDR_WIDTH-1:0] ),
    .out ( wr_en[REG_COUNT-1:0]    )
  );

  // Logic 3: x0 is a constant 0
  // It has no flop and wr_en[0] is not connected, so writes to x0 are ignored.
  assign regs[0][DATA_WIDTH-1:0] = {DATA_WIDTH{1'b0}};

  // Logic 4: Registers x1 to x31, one dff each
  // All of them see the same wr_data. Only the one whose wr_en bit is 1 loads
  // it at the rising clock edge; the others hold their value.
  genvar i;
  generate
    for (i = 1; i < REG_COUNT; i = i + 1) begin : gen_reg
      dff # (
        .FLOP_WIDTH  ( DATA_WIDTH         ),
        .RESET_VALUE ( {DATA_WIDTH{1'b0}} )
      ) u_reg (
        .clk   ( clk                     ),
        .rst_n ( rst_n                   ),
        .en    ( wr_en[i]                ),
        .d     ( wr_data[DATA_WIDTH-1:0] ),
        .q     ( regs[i][DATA_WIDTH-1:0] )
      );
    end
  endgenerate

  // Logic 5: Read ports
  // Two 32-to-1 muxes with no clock: the data follows the address in the same
  // cycle. x0 needs no special case because regs[0] is always 0.
  logic [DATA_WIDTH-1:0] rs1_reg; // Stored value of rs1
  logic [DATA_WIDTH-1:0] rs2_reg; // Stored value of rs2

  mux # (
    .DATA_WIDTH ( DATA_WIDTH ),
    .SEL_WIDTH  ( ADDR_WIDTH )
  ) u_rs1_mux (
    .in  ( regs                     ),
    .sel ( rs1_addr[ADDR_WIDTH-1:0] ),
    .out ( rs1_reg[DATA_WIDTH-1:0]  )
  );

  mux # (
    .DATA_WIDTH ( DATA_WIDTH ),
    .SEL_WIDTH  ( ADDR_WIDTH )
  ) u_rs2_mux (
    .in  ( regs                     ),
    .sel ( rs2_addr[ADDR_WIDTH-1:0] ),
    .out ( rs2_reg[DATA_WIDTH-1:0]  )
  );

  // Logic 6: Bypass
  // The register changes only at the next clock edge. If the register that is
  // read is being written now, the new value is taken directly from wr_data. So
  // an instruction in decode does not have to wait for one in write-back.
  // x0 is excluded: a write to it is ignored, so it must still read 0.
  logic wr_real;    // A register other than x0 is being written
  logic rs1_bypass; // It is rs1
  logic rs2_bypass; // It is rs2

  assign wr_real    = we & (wr_addr[ADDR_WIDTH-1:0] != {ADDR_WIDTH{1'b0}});
  assign rs1_bypass = wr_real & (wr_addr[ADDR_WIDTH-1:0] == rs1_addr[ADDR_WIDTH-1:0]);
  assign rs2_bypass = wr_real & (wr_addr[ADDR_WIDTH-1:0] == rs2_addr[ADDR_WIDTH-1:0]);

  assign rs1_data[DATA_WIDTH-1:0] = rs1_bypass ? wr_data[DATA_WIDTH-1:0] : rs1_reg[DATA_WIDTH-1:0];
  assign rs2_data[DATA_WIDTH-1:0] = rs2_bypass ? wr_data[DATA_WIDTH-1:0] : rs2_reg[DATA_WIDTH-1:0];

endmodule
