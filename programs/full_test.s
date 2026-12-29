## Test program for rv32_top: uses all 37 RV32I instructions, fence, and
## seven instructions that cause a trap. x31 counts wrong branch paths until section 14, then
## becomes the sum of x1 to x30.

# 1. Constants (addi, lui)
addi x1, x0, 100
addi x2, x0, -7
lui  x3, 0x12345
addi x3, x3, 0x678
lui  x4, 0x80000
addi x5, x0, -1
addi x6, x0, 3
# 2. Register arithmetic (all 10)
add  x10, x1, x2
sub  x11, x1, x2
sll  x12, x3, x6
slt  x13, x2, x1
slt  x13, x1, x2
sltu x14, x2, x1
sltu x14, x1, x2
xor  x15, x3, x5
srl  x16, x4, x6
sra  x17, x4, x6
or   x18, x3, x4
and  x19, x3, x5
add  x20, x5, x6
sub  x21, x4, x6
sll  x22, x6, x5
# 3. Immediate arithmetic (all 9)
addi  x10, x1, -101
slti  x11, x2, -6
slti  x11, x2, -8
sltiu x12, x2, 5
sltiu x12, x1, -1
xori  x13, x3, -1
ori   x14, x3, 0x700
andi  x15, x3, 0xFF
slli  x16, x3, 4
srli  x17, x4, 31
srai  x18, x4, 31
srai  x19, x2, 1
srli  x20, x2, 1
# 4. x0 must stay 0, and auipc
addi x0, x0, 5
add  x21, x0, x0
auipc x22, 0
auipc x23, 0xFFFFF
# 5. Stores: word, halfword and byte, at every position
addi x8, x0, 64
lui  x9, 0x89ABC
addi x9, x9, 0x5EF
sw   x9, 0(x8)
sw   x3, 4(x8)
sw   x5, -4(x8)
sb   x1, 4(x8)
sb   x2, 5(x8)
sb   x6, 6(x8)
sb   x0, 7(x8)
sh   x2, 8(x8)
sh   x3, 10(x8)
sb   x9, -1(x8)
# 6. Loads: signed and unsigned, at every position
lw   x10, 0(x8)
lb   x11, 0(x8)
lb   x12, 1(x8)
lb   x13, 2(x8)
lb   x14, 3(x8)
lbu  x15, 0(x8)
lbu  x16, 1(x8)
lbu  x17, 2(x8)
lbu  x18, 3(x8)
lh   x19, 0(x8)
lh   x20, 2(x8)
lhu  x21, 0(x8)
lhu  x22, 2(x8)
lw   x23, 4(x8)
lw   x24, 8(x8)
lw   x25, -4(x8)
# 7. Branches: each one taken, then not taken. x31 counts wrong paths
addi x31, x0, 0
beq  x1, x1, b1
addi x31, x31, 1
b1: beq x1, x2, bad
bne  x1, x2, b2
addi x31, x31, 1
b2: bne x1, x1, bad
blt  x2, x1, b3
addi x31, x31, 1
b3: blt x1, x2, bad
blt  x1, x1, bad
bge  x1, x2, b4
addi x31, x31, 1
b4: bge x2, x1, bad
bge  x1, x1, b5
addi x31, x31, 1
b5: bltu x1, x2, b6
addi x31, x31, 1
b6: bltu x2, x1, bad
bgeu x2, x1, b7
addi x31, x31, 1
b7: bgeu x1, x2, bad
bgeu x1, x1, b8
bad: addi x31, x31, 1
b8: addi x0, x0, 0
# 8. Jumps: call a function twice, then jalr to an odd address
addi x10, x0, 21
jal  x1, double
addi x11, x10, 0
jal  x1, double
addi x12, x10, 0
jal  x0, after
double: add x10, x10, x10
jalr x0, 0(x1)
after: auipc x5, 0
jalr x7, 13(x5)
addi x31, x31, 1
addi x13, x0, 1
# 9. Loop: 1 + 2 + ... + 10 = 55
addi x5, x0, 10
addi x6, x0, 0
sum: add x6, x6, x5
addi x5, x5, -1
bne  x5, x0, sum
# 10. Loop: 10 Fibonacci numbers in memory, from address 128
addi x5, x0, 128
addi x6, x0, 0
addi x7, x0, 1
addi x9, x0, 168
fib: sw x6, 0(x5)
add  x10, x6, x7
addi x6, x7, 0
addi x7, x10, 0
addi x5, x5, 4
blt  x5, x9, fib
lw   x14, -4(x5)
# 11. Bubble sort: 5, -3, 9, 0, -8 at address 256
addi x20, x0, 256
addi x5, x0, 5
sw   x5, 0(x20)
addi x5, x0, -3
sw   x5, 4(x20)
addi x5, x0, 9
sw   x5, 8(x20)
sw   x0, 12(x20)
addi x5, x0, -8
sw   x5, 16(x20)
addi x21, x20, 16
outer: addi x22, x20, 0
inner: lw x5, 0(x22)
lw   x6, 4(x22)
bge  x6, x5, noswap
sw   x6, 0(x22)
sw   x5, 4(x22)
noswap: addi x22, x22, 4
bltu x22, x21, inner
addi x21, x21, -4
bne  x21, x20, outer
lw   x15, 0(x20)
lw   x16, 4(x20)
lw   x17, 8(x20)
lw   x18, 12(x20)
lw   x19, 16(x20)
# 12. fence does nothing. The others cause a trap. The handler skips them
fence rw, rw
jal  x28, traps
csrrs x28, mepc, x0
addi x28, x28, 4
csrrw x0, mepc, x28
mret
traps: csrrw x0, mtvec, x28
.word 0x021080B3 # mul x1, x1, x1 (not yet)
ecall
.word 0x00002063 # branch with funct3 = 2
.word 0x00003003 # load with funct3 = 3
.word 0x00003023 # store with funct3 = 3
.word 0x40001033 # sll with a wrong funct7
.word 0x00000000 # all zeros
# 13. Long jumps, which use immediate bit 11
beq  x0, x0, far
addi x31, x31, 1
back: addi x26, x26, 1
jal  x0, regs
# 14. Every register: write a different value to each, then add them all
regs:
addi x1, x0, -563
addi x2, x0, -526
addi x3, x0, -489
addi x4, x0, -452
addi x5, x0, -415
addi x6, x0, -378
addi x7, x0, -341
addi x8, x0, -304
addi x9, x0, -267
addi x10, x0, -230
addi x11, x0, -193
addi x12, x0, -156
addi x13, x0, -119
addi x14, x0, -82
addi x15, x0, -45
addi x16, x0, -8
addi x17, x0, 29
addi x18, x0, 66
addi x19, x0, 103
addi x20, x0, 140
addi x21, x0, 177
addi x22, x0, 214
addi x23, x0, 251
addi x24, x0, 288
addi x25, x0, 325
addi x26, x0, 362
addi x27, x0, 399
addi x28, x0, 436
addi x29, x0, 473
addi x30, x0, 510
add x31, x31, x1
add x31, x31, x2
add x31, x31, x3
add x31, x31, x4
add x31, x31, x5
add x31, x31, x6
add x31, x31, x7
add x31, x31, x8
add x31, x31, x9
add x31, x31, x10
add x31, x31, x11
add x31, x31, x12
add x31, x31, x13
add x31, x31, x14
add x31, x31, x15
add x31, x31, x16
add x31, x31, x17
add x31, x31, x18
add x31, x31, x19
add x31, x31, x20
add x31, x31, x21
add x31, x31, x22
add x31, x31, x23
add x31, x31, x24
add x31, x31, x25
add x31, x31, x26
add x31, x31, x27
add x31, x31, x28
add x31, x31, x29
add x31, x31, x30
# 15. End: jump to itself
stop: jal x0, stop
.org 0xC00
# 16. Far section, reached from section 13 (address 0C00 = word 300 in hex)
far: addi x26, x0, 41
jal x1, far2
addi x31, x31, 1
far2: jal x0, back
