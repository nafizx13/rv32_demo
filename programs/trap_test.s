## Test program for traps: every reason, mret, and what happens to the
## instructions around a trap. The handler counts the traps in x24, saves the CSRs
## in x20 to x23, and goes on after the instruction that caused the trap.

# 1. The trap handler, and its address in mtvec
jal  x1, main
csrrs x20, mcause, x0
csrrs x21, mtval, x0
csrrs x22, mepc, x0
csrrs x23, mstatus, x0
addi x24, x24, 1
addi x25, x22, 4
csrrw x0, mepc, x25
mret
main: csrrw x0, mtvec, x1
addi x8, x0, 64
lui  x9, 0x12345
addi x9, x9, 0x678
sw   x9, 0(x8)
sw   x9, 4(x8)
# 2. On purpose: ecall and ebreak
ecall
ebreak
# 3. Illegal instructions
.word 0x00000000 # all zeros
.word 0xFFFFFFFF # all ones
.word 0x061080B3 # neither add nor mul: funct7 = 3
.word 0x7C009173 # CSR 0x7C0 does not exist
.word 0x000000F3 # ecall with rd = x1
.word 0x00108073 # ebreak with rs1 = x1
.word 0x30201073 # csrrw x0, medeleg, x0: does not exist
# 4. Misaligned loads: rd keeps its value
addi x10, x0, 77
lh   x10, 1(x8)
lh   x10, 3(x8)
lhu  x10, 1(x8)
lw   x10, 1(x8)
lw   x10, 2(x8)
lw   x10, 3(x8)
lh   x11, 2(x8)
lb   x12, 3(x8)
lbu  x13, 1(x8)
# 5. Misaligned stores: the memory keeps its value
sh   x0, 1(x8)
sh   x0, 3(x8)
sw   x0, 1(x8)
sw   x0, 2(x8)
sw   x0, 3(x8)
lw   x11, 0(x8)
lw   x12, 4(x8)
sb   x0, 3(x8)
sh   x0, 6(x8)
lw   x11, 0(x8)
lw   x12, 4(x8)
# 6. Misaligned jump targets: rd keeps its value
addi x14, x0, 88
.word 0x00A0076F # jal x14, 10 bytes forward
beq  x0, x0, next
next: .word 0x00000563 # beq x0, x0, 10 bytes forward: taken
.word 0x00001563 # bne x0, x0, 10 bytes forward: not taken, no trap
auipc x15, 0
jalr x14, 14(x15)
auipc x15, 0
jalr x14, 15(x15)
auipc x15, 0
jalr x14, 9(x15)
# 7. mstatus: MIE goes to MPIE and back
csrrsi x0, mstatus, 8
ecall
csrrs x16, mstatus, x0
csrrci x0, mstatus, 8
ecall
csrrs x16, mstatus, x0
# 8. The instructions after a trap start again, and nothing happens twice
addi x17, x0, 1
sw   x17, 8(x8)
ecall
addi x17, x17, 1
sw   x17, 12(x8)
ebreak
sw   x17, 16(x8)
csrrwi x0, mscratch, 5
ecall
csrrsi x18, mscratch, 2
csrrs x18, mscratch, x0
ecall
jal  x0, skip
addi x17, x17, 100
skip: lw x19, 12(x8)
jal  x0, skip2
mret
skip2: beq x0, x0, skip3
ecall
skip3: addi x17, x17, 1
# 9. The wrong address was just loaded or calculated
addi x5, x8, 1
lw   x10, 0(x5)
sw   x5, 20(x8)
lw   x6, 20(x8)
lw   x10, 0(x6)
sw   x10, 0(x6)
jalr x14, 1(x6)
# 10. Older instructions finish before the trap
lw   x7, 12(x8)
ecall
addi x7, x7, 1
sw   x7, 24(x8)
ecall
lw   x7, 24(x8)
# 11. mtvec and mepc are used right after they were written
jal  x2, setup
addi x3, x0, 33
jal  x0, done
setup: csrrw x1, mtvec, x2
ecall
done: csrrw x0, mtvec, x1
auipc x4, 0
addi x4, x4, 20
csrrw x0, mepc, x4
mret
addi x3, x3, 100
# 12. minstret: an instruction that causes a trap does not count
csrrs x1, minstret, x0
ecall
csrrs x2, minstret, x0
sub  x3, x2, x1
sw   x3, 28(x8)
sw   x24, 32(x8)
stop: jal x0, stop
