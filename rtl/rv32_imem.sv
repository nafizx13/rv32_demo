//------------------------------------------------------------------------------
// Block       : rv32_imem
// Type        : Combinational read
// Instantiates: rom
// Description :
//   Instruction memory. Holds the program and gives out the 32-bit instruction
//   at the address in the PC, in the same cycle. The CPU can't write to it.
//   Size: 2**WORD_ADDR_WIDTH instructions. The default is 1024 (4 KB).
//   Addresses above the size wrap around to the start.
//------------------------------------------------------------------------------
module rv32_imem # (
  parameter WORD_ADDR_WIDTH = 10,
  parameter INIT_FILE       = "program.hex"
)(
  input  logic [31:0] addr, // Byte address, from the PC
  output logic [31:0] instr // Instruction at that address
);

  // Logic 1: Word address
  // The PC counts bytes, but the memory counts 4-byte words. Dropping addr[1:0]
  // divides by 4: PC = 0, 4, 8 becomes word 0, 1, 2.
  logic [WORD_ADDR_WIDTH-1:0] word_addr;

  assign word_addr[WORD_ADDR_WIDTH-1:0] = addr[WORD_ADDR_WIDTH+1:2];

  // Logic 2: Program storage
  // INIT_FILE is a text file with one instruction per line, in hex.
  rom # (
    .DATA_WIDTH ( 32              ),
    .ADDR_WIDTH ( WORD_ADDR_WIDTH ),
    .INIT_FILE  ( INIT_FILE       )
  ) u_rom (
    .addr ( word_addr[WORD_ADDR_WIDTH-1:0] ),
    .q    ( instr[31:0]                    )
  );

endmodule
