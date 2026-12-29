/* Program at address 0 and data at 0x1000. The data memory has 4 KB and uses only the
   lowest 12 address bits, so 0x1000 is its first byte. */
OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS
{
  . = 0x0000;
  .text : { *(.text.init) *(.text .text.*) }
  . = 0x1000;
  .data : { *(.data .data.*) *(.rodata .rodata.*) *(.bss .bss.*) }
}
