//------------------------------------------------------------------------------
// Block       : rv32_dmem
// Type        : Sequential write, sequential read
// Instantiates: decoder_w_en, dff, mux, ram, rv32_random_wait (simulation only)
// Description :
//   Data memory for loads and stores of bytes, halfwords and words.
//   - Store: sb, sh, sw write at the rising clock edge when mem_write = 1
//            and en = 1
//   - Load : lb, lh, lw, lbu, lhu give load_data one clock cycle later. The
//            address is given in the memory stage, and the value is there in
//            write-back
//   ready = 0 means that the last load or store is not finished. This memory is
//   always ready, but a memory behind a bus will not be.
//   Little-endian: the lowest byte of a word is at the lowest address.
//   Size: 2**WORD_ADDR_WIDTH words. The default is 1024 (4 KB). Addresses above
//   the size wrap around to the start.
//   Limit: misaligned accesses are not detected. Halfwords ignore addr[0] and
//   words ignore addr[1:0].
//------------------------------------------------------------------------------
module rv32_dmem # (
  parameter WORD_ADDR_WIDTH = 10
)(
  input  logic        clk,        // Clock
  input  logic        rst_n,      // Active-low asynchronous reset
  input  logic        en,         // 0: do nothing and keep the old load_data
  input  logic        mem_read,   // Load, from the decoder
  input  logic        mem_write,  // Store, from the decoder
  input  logic [2:0]  funct3,     // Size, and signed or unsigned
  input  logic [31:0] addr,       // Byte address, from the ALU
  input  logic [31:0] store_data, // Value to store, from rs2
  output logic        ready,      // 1: the last access is finished, and a new one can start
  output logic [31:0] load_data   // Loaded value, extended to 32 bits, one clock edge later
);

  // Logic 1: Address split
  // The upper part selects a 4-byte word. The lowest 2 bits, offset, select a
  // byte inside that word.
  logic [WORD_ADDR_WIDTH-1:0] word_addr;
  logic [1:0]                 offset;

  assign word_addr[WORD_ADDR_WIDTH-1:0] = addr[WORD_ADDR_WIDTH+1:2];
  assign offset[1:0]                    = addr[1:0];

  // Logic 2: Store alignment
  // The stored value is always in the lowest bits of rs2, but it may belong to
  // another byte of the word. Example: sb of 8'hF5 to address 1.
  //   byte_we   = 4'b0010       : only byte 1 is written
  //   ram_wdata = 32'h0000_F500 : value moved left by 8 bits, the rest is 0
  // One byte is 8 bits, so the value moves left by offset x 8.
  // The RAMs still need byte_we. Without it, the zeros would be stored too and
  // erase the other bytes.
  logic [3:0]  byte_sel;  // The one byte that offset points to
  logic [3:0]  byte_en;   // Bytes used by this access
  logic [3:0]  byte_we;   // Bytes written now
  logic [31:0] ram_wdata; // Store value at its own position, 0 elsewhere

  decoder_w_en # (
    .IN_WIDTH ( 2 )
  ) u_byte_decoder (
    .en  ( 1'b1          ),
    .in  ( offset[1:0]   ),
    .out ( byte_sel[3:0] )
  );

  always @(*) begin
    casez (funct3[1:0])
      2'b00:   byte_en[3:0] = byte_sel[3:0];                                  // sb
      2'b01:   byte_en[3:0] = {offset[1], offset[1], ~offset[1], ~offset[1]}; // sh
      2'b10:   byte_en[3:0] = 4'b1111;                                        // sw
      default: byte_en[3:0] = 4'bx;
    endcase
  end

  always @(*) begin
    casez (funct3[1:0])
      2'b00:   ram_wdata[31:0] = {24'd0, store_data[7:0]} << {offset[1:0], 3'b000}; // sb: 0, 8, 16, 24
      2'b01:   ram_wdata[31:0] = {16'd0, store_data[15:0]} << {offset[1], 4'b0000}; // sh: 0, 16
      2'b10:   ram_wdata[31:0] = store_data[31:0];                                  // sw: no shift
      default: ram_wdata[31:0] = 32'bx;
    endcase
  end

  assign byte_we[3:0] = byte_en[3:0] & {4{mem_write & en}};

  // Logic 3: Storage
  // Four RAMs side by side, one per byte of the word, each with its own write
  // enable. All four are read together.
  logic [31:0] ram_rdata; // The whole word at word_addr

  genvar i;
  generate
    for (i = 0; i < 4; i = i + 1) begin : gen_byte
      ram # (
        .DATA_WIDTH ( 8               ),
        .ADDR_WIDTH ( WORD_ADDR_WIDTH )
      ) u_ram (
        .clk  ( clk                            ),
        .en   ( en                             ),
        .we   ( byte_we[i]                     ),
        .addr ( word_addr[WORD_ADDR_WIDTH-1:0] ),
        .d    ( ram_wdata[8*i +: 8]            ),
        .q    ( ram_rdata[8*i +: 8]            )
      );
    end
  endgenerate

  // Logic 4: Remember the load
  // The RAMs answer one clock cycle later. By then the address belongs to the next
  // instruction, so everything that the load still needs is kept until en = 1 again.
  logic       mem_read_q;
  logic [2:0] funct3_q;
  logic [1:0] offset_q;

  logic [5:0] load_info;   // What the load still needs
  logic [5:0] load_info_q; // The same signals, one clock edge later

  assign load_info[5:0] = {mem_read, funct3[2:0], offset[1:0]};

  dff # (
    .FLOP_WIDTH  ( 6    ),
    .RESET_VALUE ( 6'd0 )
  ) u_load_info (
    .clk   ( clk              ),
    .rst_n ( rst_n            ),
    .en    ( en               ),
    .d     ( load_info[5:0]   ),
    .q     ( load_info_q[5:0] )
  );

  assign {mem_read_q, funct3_q[2:0], offset_q[1:0]} = load_info_q[5:0];

  // Logic 5: Load select
  // Picks the byte or halfword that offset_q points to.
  logic [7:0]  load_byte;
  logic [15:0] load_half;

  mux # (
    .DATA_WIDTH ( 8 ),
    .SEL_WIDTH  ( 2 )
  ) u_byte_mux (
    .in  ( ram_rdata[31:0] ),
    .sel ( offset_q[1:0]   ),
    .out ( load_byte[7:0]  )
  );

  mux # (
    .DATA_WIDTH ( 16 ),
    .SEL_WIDTH  ( 1  )
  ) u_half_mux (
    .in  ( ram_rdata[31:0] ),
    .sel ( offset_q[1]     ),
    .out ( load_half[15:0] )
  );

  // Logic 6: Load extension
  // funct3_q[2] = 0 (lb, lh): fill the upper bits with the sign bit.
  // funct3_q[2] = 1 (lbu, lhu): fill them with 0.
  logic        byte_fill;
  logic        half_fill;
  logic [31:0] load_ext;
  logic [31:0] load_value; // Loaded value, or 0 if it is not a load

  assign byte_fill = load_byte[7]  & ~funct3_q[2];
  assign half_fill = load_half[15] & ~funct3_q[2];

  always @(*) begin
    casez (funct3_q[1:0])
      2'b00:   load_ext[31:0] = {{24{byte_fill}}, load_byte[7:0]};  // lb, lbu
      2'b01:   load_ext[31:0] = {{16{half_fill}}, load_half[15:0]}; // lh, lhu
      2'b10:   load_ext[31:0] = ram_rdata[31:0];                    // lw
      default: load_ext[31:0] = 32'bx;
    endcase
  end

  assign load_value[31:0] = mem_read_q ? load_ext[31:0] : 32'd0;

  // Logic 7: Ready
  // With RV32_RANDOM_WAIT, the memory is slow, and gives x until it is ready.
`ifdef RV32_RANDOM_WAIT
  logic start; // A load or store starts at this clock edge

  assign start = en & (mem_read | mem_write);

  rv32_random_wait # (
    .SEED ( 16'h5EED )
  ) u_random_wait (
    .clk   ( clk   ),
    .rst_n ( rst_n ),
    .start ( start ),
    .ready ( ready )
  );

  assign load_data[31:0] = ready ? load_value[31:0] : 32'bx;
`else
  assign ready           = 1'b1;
  assign load_data[31:0] = load_value[31:0];
`endif

endmodule
