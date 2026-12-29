//------------------------------------------------------------------------------
// Block       : rv32_imem
// Type        : Sequential read
// Instantiates: rom, rv32_random_wait (simulation only)
// Description :
//   Instruction memory. Holds the program and gives out the 32-bit instruction
//   at the address in the PC. A read takes one clock cycle: the address is given
//   in fetch, and the instruction is there in decode. The CPU can't write to it.
//   ready = 0 means that the instruction is not there yet. This memory is always
//   ready, but a memory behind a bus will not be.
//   Size: 2**WORD_ADDR_WIDTH instructions. The default is 1024 (4 KB).
//   Addresses above the size wrap around to the start.
//------------------------------------------------------------------------------
module rv32_imem # (
  parameter WORD_ADDR_WIDTH = 10,
  parameter INIT_FILE       = "program.hex"
)(
  input  logic        clk,   // Clock
  input  logic        rst_n, // Active-low asynchronous reset
  input  logic        en,    // Read enable. 0: keep the old instruction
  input  logic [31:0] addr,  // Byte address, from the PC
  output logic        ready, // 1: instr is valid, and a new address can be given
  output logic [31:0] instr  // Instruction, one clock edge later
);

  // Logic 1: Word address
  // The PC counts bytes, but the memory counts 4-byte words. Dropping addr[1:0]
  // divides by 4: PC = 0, 4, 8 becomes word 0, 1, 2.
  logic [WORD_ADDR_WIDTH-1:0] word_addr;

  assign word_addr[WORD_ADDR_WIDTH-1:0] = addr[WORD_ADDR_WIDTH+1:2];

  // Logic 2: Program storage
  // INIT_FILE is a text file with one instruction per line, in hex.
  logic [31:0] rom_q;

  rom # (
    .DATA_WIDTH ( 32              ),
    .ADDR_WIDTH ( WORD_ADDR_WIDTH ),
    .INIT_FILE  ( INIT_FILE       )
  ) u_rom (
    .clk  ( clk                            ),
    .en   ( en                             ),
    .addr ( word_addr[WORD_ADDR_WIDTH-1:0] ),
    .q    ( rom_q[31:0]                    )
  );

  // Logic 3: Ready
  // With RV32_RANDOM_WAIT, the memory is slow, and gives x until it is ready.
`ifdef RV32_RANDOM_WAIT
  rv32_random_wait # (
    .SEED ( 16'hACE1 )
  ) u_random_wait (
    .clk   ( clk   ),
    .rst_n ( rst_n ),
    .start ( en    ),
    .ready ( ready )
  );

  assign instr[31:0] = ready ? rom_q[31:0] : 32'bx;
`else
  assign ready       = 1'b1;
  assign instr[31:0] = rom_q[31:0];
`endif

endmodule
