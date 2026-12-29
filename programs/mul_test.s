## Test program for the multiply instructions: mul, mulh, mulhsu, mulhu.
## An instruction directly after a multiplication, or directly before it, is where the
## pipeline can go wrong. Part 10 tests interrupts during a multiplication.

# 1. The four instructions, with small numbers
addi x1, x0, 7
addi x2, x0, 6
mul  x3, x1, x2
addi x4, x0, -7
mul  x5, x4, x2
mulh x6, x4, x2
mulhsu x7, x4, x2
mulhu x8, x4, x2
# 2. The other way round: only mulhsu gives another result
mulh x9, x2, x4
mulhsu x10, x2, x4
mulhu x11, x2, x4
# 3. Both negative, and the limits of 32 bits
mul  x12, x4, x4
mulh x13, x4, x4
mulhu x14, x4, x4
lui  x15, 0x80000
mulh x16, x15, x15
mulhsu x17, x15, x15
mulhu x18, x15, x15
mul  x19, x15, x15
# 4. The product is used 1, 2 and 3 instructions later
mul  x3, x1, x2
addi x20, x3, 1
mul  x3, x1, x1
addi x21, x0, 1
add  x20, x3, x21
mul  x3, x2, x2
addi x21, x0, 2
addi x22, x0, 3
add  x20, x3, x21
# 5. Both numbers come from 1 and 2 instructions before, and then change
addi x1, x0, 11
addi x2, x0, 13
mul  x3, x1, x2
addi x1, x0, 17
addi x2, x0, 19
mul  x3, x2, x1
addi x1, x0, 100
mul  x1, x1, x1
mul  x1, x1, x1
mul  x1, x1, x1
mulhu x2, x1, x1
# 6. A loaded value is multiplied at once, and the product is stored at once
addi x5, x0, 321
sw   x5, 0(x0)
addi x5, x0, 0
lw   x5, 0(x0)
mul  x6, x5, x5
sw   x6, 4(x0)
lw   x7, 4(x0)
mulhu x8, x7, x7
# 7. The product is an address, a condition and a jump target
addi x1, x0, 4
addi x2, x0, 25
mul  x3, x1, x2
sw   x1, 0(x3)
mul  x3, x1, x2
lw   x4, 0(x3)
mul  x3, x1, x2
beq  x3, x2, wrong
addi x5, x0, 1
auipc x6, 0
addi x7, x0, 1
mul  x6, x6, x7
jalr x8, 16(x6)
addi x5, x5, 100
# 8. A multiplication after a taken jump must do nothing
jal  x0, over
wrong: mul x5, x2, x2
mul  x5, x1, x1
over: mul x0, x2, x2
add  x9, x0, x0
# 9. The CPU counts a multiplication as one instruction
csrrs x10, minstret, x0
mul  x3, x1, x2
mul  x3, x3, x2
csrrs x11, minstret, x0
sub  x12, x11, x10
# 10. An interrupt comes one cycle later each time, so it also hits the middle of a
# multiplication. x9 = 0xFFC raises it, see tb/testbench.sv
lui  x9, 0x1
addi x9, x9, -4
jal  x1, setup
csrrs x20, mcause, x0
csrrs x21, mepc, x0
addi x25, x25, 1
sw   x0, 0(x9)
mul  x24, x25, x25
addi x0, x0, 0
addi x0, x0, 0
addi x0, x0, 0
mret
setup: csrrw x0, mtvec, x1
addi x8, x0, -1
csrrw x0, mie, x8
addi x25, x0, 0
addi x12, x0, 0
addi x15, x0, 0
addi x10, x0, 2
addi x11, x0, 30
addi x13, x0, 3
csrrsi x0, mstatus, 8
loop: addi x12, x12, 1
sw   x10, 0(x9)
addi x14, x12, 5
mul  x16, x14, x13
mul  x16, x16, x14
mulhu x17, x8, x16
add  x15, x15, x17
lw   x18, 0(x0)
mul  x18, x18, x12
add  x15, x15, x18
wait: addi x0, x0, 0
blt  x25, x12, wait
addi x10, x10, 0x100
addi x11, x11, -1
bne  x11, x0, loop
sw   x15, 8(x0)
sw   x25, 12(x0)
csrrci x0, mstatus, 8
# 11. All pairs of eight numbers, 64 in total
addi x20, x0, 256
lui  x1, 0x0
addi x1, x1, 0
sw   x1, 0(x20)
lui  x1, 0x0
addi x1, x1, 1
sw   x1, 4(x20)
lui  x1, 0x0
addi x1, x1, -1
sw   x1, 8(x20)
lui  x1, 0x80000
addi x1, x1, 0
sw   x1, 12(x20)
lui  x1, 0x80000
addi x1, x1, -1
sw   x1, 16(x20)
lui  x1, 0x10
addi x1, x1, -1
sw   x1, 20(x20)
lui  x1, 0x10
addi x1, x1, 0
sw   x1, 24(x20)
lui  x1, 0x89ABD
addi x1, x1, -529
sw   x1, 28(x20)
addi x21, x20, 32
addi x22, x20, 0
first: lw x1, 0(x22)
addi x23, x20, 0
second: lw x2, 0(x23)
mul  x3, x1, x2
mulh x4, x1, x2
mulhsu x5, x1, x2
mulhu x6, x1, x2
addi x23, x23, 4
bne  x23, x21, second
addi x22, x22, 4
bne  x22, x21, first
# 12. The end
stop: jal x0, stop
