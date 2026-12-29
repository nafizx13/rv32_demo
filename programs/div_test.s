## Test program for the divide instructions: div, divu, rem, remu.
## Division by 0 and -2^31 / -1 cause no trap. Part 9 tests interrupts during a division,
## which takes 34 clock cycles.

# 1. 43 / 5, with all signs. The quotient is rounded towards 0
addi x1, x0, 43
addi x2, x0, 5
addi x3, x0, -43
addi x4, x0, -5
div  x5, x1, x2
rem  x6, x1, x2
div  x5, x3, x2
rem  x6, x3, x2
div  x5, x1, x4
rem  x6, x1, x4
div  x5, x3, x4
rem  x6, x3, x4
# 2. The same bits as unsigned numbers: -43 is 4294967253
divu x5, x1, x2
remu x6, x1, x2
divu x5, x3, x2
remu x6, x3, x2
divu x5, x1, x4
remu x6, x1, x4
divu x5, x3, x4
remu x6, x3, x4
# 3. Division by 0: the quotient is all ones, the remainder is the dividend
div  x5, x1, x0
rem  x6, x1, x0
div  x5, x3, x0
rem  x6, x3, x0
divu x5, x3, x0
remu x6, x3, x0
div  x5, x0, x0
rem  x6, x0, x0
# 4. -2^31 / -1 does not fit into 32 bits: the quotient is -2^31, the remainder is 0
lui  x7, 0x80000
addi x8, x0, -1
div  x5, x7, x8
rem  x6, x7, x8
divu x5, x7, x8
remu x6, x7, x8
# 5. The result is used 1, 2 and 3 instructions later
div  x9, x1, x2
addi x10, x9, 1
rem  x9, x1, x2
addi x11, x0, 1
add  x10, x9, x11
divu x9, x1, x11
addi x11, x0, 2
addi x12, x0, 3
add  x10, x9, x11
# 6. Both numbers come from 1 and 2 instructions before, and then change
addi x1, x0, 1000
addi x2, x0, 7
div  x3, x1, x2
addi x1, x0, 9
addi x2, x0, 2000
rem  x3, x2, x1
addi x1, x0, 100
addi x2, x0, 3
mul  x1, x1, x1
div  x1, x1, x2
rem  x1, x1, x2
mul  x1, x1, x2
div  x1, x2, x1
# 7. Loaded, stored, as address, condition and jump target
addi x5, x0, 321
sw   x5, 0(x0)
addi x5, x0, 0
lw   x5, 0(x0)
div  x6, x5, x2
sw   x6, 4(x0)
lw   x7, 4(x0)
rem  x8, x5, x7
addi x1, x0, 400
addi x2, x0, 4
div  x3, x1, x2
sw   x1, 0(x3)
div  x3, x1, x2
lw   x4, 0(x3)
div  x3, x1, x2
beq  x3, x1, wrong
addi x5, x0, 1
auipc x6, 0
addi x7, x0, 1
divu x6, x6, x7
jalr x8, 16(x6)
addi x5, x5, 100
# 8. After a taken jump, a division must do nothing. x0 stays 0. One division counts as
# one instruction
jal  x0, over
wrong: div x5, x1, x2
rem  x5, x1, x1
over: div x0, x1, x2
add  x9, x0, x0
csrrs x10, minstret, x0
div  x3, x1, x2
rem  x3, x3, x2
csrrs x11, minstret, x0
sub  x12, x11, x10
# 9. An interrupt comes one cycle later each time, so it hits every cycle of a division.
# The trap handler divides too. x9 = 0xFFC raises the interrupt, see tb/testbench.sv
lui  x9, 0x1
addi x9, x9, -4
jal  x1, setup
csrrs x20, mcause, x0
csrrs x21, mepc, x0
addi x25, x25, 1
sw   x0, 0(x9)
divu x24, x8, x25
addi x0, x0, 0
mret
setup: csrrw x0, mtvec, x1
addi x8, x0, -1
csrrw x0, mie, x8
addi x25, x0, 0
addi x12, x0, 0
addi x15, x0, 0
addi x10, x0, 2
addi x11, x0, 45
addi x13, x0, 7
csrrsi x0, mstatus, 8
loop: addi x12, x12, 1
sw   x10, 0(x9)
addi x14, x12, 1000
div  x16, x14, x13
rem  x17, x14, x13
add  x15, x15, x16
add  x15, x15, x17
wait: addi x0, x0, 0
blt  x25, x12, wait
addi x10, x10, 0x100
addi x11, x11, -1
bne  x11, x0, loop
sw   x15, 8(x0)
sw   x25, 12(x0)
csrrci x0, mstatus, 8
# 10. All pairs of eight numbers, 64 in total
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
lui  x1, 0x0
addi x1, x1, 7
sw   x1, 20(x20)
lui  x1, 0xFFFF0
addi x1, x1, 1
sw   x1, 24(x20)
lui  x1, 0x89ABD
addi x1, x1, -529
sw   x1, 28(x20)
addi x21, x20, 32
addi x22, x20, 0
first: lw x1, 0(x22)
addi x23, x20, 0
second: lw x2, 0(x23)
div  x3, x1, x2
rem  x4, x1, x2
divu x5, x1, x2
remu x6, x1, x2
addi x23, x23, 4
bne  x23, x21, second
addi x22, x22, 4
bne  x22, x21, first
# 11. The end
stop: jal x0, stop
