## Test program for the CSRs: the six CSR instructions, every CSR, the bits that
## can't be written, the counters, forwarding, and illegal accesses.

# 1. Values after reset
csrrs x1, mstatus, x0
csrrs x2, misa, x0
csrrs x3, mie, x0
csrrs x4, mtvec, x0
csrrs x5, mscratch, x0
csrrs x6, mepc, x0
csrrs x7, mcause, x0
csrrs x8, mtval, x0
csrrs x9, mip, x0
csrrs x10, mhartid, x0
csrrs x11, mvendorid, x0
csrrs x12, mstatush, x0
# 2. The six instructions
addi x1, x0, 0x0F0
csrrw x2, mscratch, x1
addi x3, x0, 0x00F
csrrs x4, mscratch, x3
addi x5, x0, 0x03C
csrrc x6, mscratch, x5
csrrwi x7, mscratch, 21
csrrsi x8, mscratch, 10
csrrci x9, mscratch, 3
csrrs x10, mscratch, x0
# 3. Set and clear with rs1 = 0 only read, but csrrw x0 writes 0
addi x1, x0, -1
csrrw x0, mscratch, x1
csrrs x2, mscratch, x0
csrrc x3, mscratch, x0
csrrsi x4, mscratch, 0
csrrci x5, mscratch, 0
csrrw x6, mscratch, x0
csrrs x7, mscratch, x0
# 4. Bits that can't be written
csrrw x0, mstatus, x1
csrrs x2, mstatus, x0
csrrw x0, misa, x0
csrrs x3, misa, x0
csrrw x0, mie, x1
csrrs x4, mie, x0
csrrw x0, mtvec, x1
csrrs x5, mtvec, x0
csrrw x0, mepc, x1
csrrs x6, mepc, x0
csrrw x0, mcause, x1
csrrs x7, mcause, x0
csrrw x0, mtval, x1
csrrs x8, mtval, x0
csrrw x0, mip, x1
csrrs x9, mip, x0
csrrw x0, mhpmcounter3, x1
csrrs x10, mhpmcounter3, x0
csrrw x0, mhpmevent31, x1
csrrs x11, mhpmevent31, x0
csrrci x12, mstatus, 8
csrrs x13, mstatus, x0
# 5. Forwarding: the old value is used at once, and a new value was just made
addi x1, x0, 100
csrrw x0, mscratch, x1
csrrs x2, mscratch, x0
add  x3, x2, x2
addi x4, x3, 1
csrrw x5, mscratch, x4
csrrw x6, mscratch, x5
csrrw x7, mscratch, x6
csrrs x8, mscratch, x7
sw   x8, 64(x0)
lw   x9, 64(x0)
csrrw x10, mscratch, x9
beq  x10, x8, ok
csrrwi x0, mscratch, 31
ok: csrrs x11, mscratch, x0
# 6. minstret: exact, and a jump does not count what it throws away
csrrs x1, minstret, x0
csrrs x2, minstret, x0
sub  x3, x2, x1
jal  x0, skip
addi x4, x0, 1
addi x4, x0, 2
skip: csrrs x5, minstret, x0
sub  x6, x5, x2
csrrwi x0, minstret, 0
csrrs x7, minstret, x0
addi x8, x0, -1
csrrw x0, minstret, x8
csrrs x9, minstret, x0
csrrs x10, minstret, x0
csrrs x11, minstreth, x0
# A write to one half: the instruction does not count itself in the other half either
csrrw x0, minstret, x8
csrrw x0, minstreth, x8
csrrs x9, minstret, x0
csrrs x10, minstret, x0
csrrs x11, minstreth, x0
csrrw x0, minstret, x8
csrrwi x0, minstret, 5
csrrs x9, minstreth, x0
csrrs x10, minstret, x0
# 7. mcycle: counts all the time
csrrs x1, mcycle, x0
csrrs x2, mcycle, x0
sltu x3, x1, x2
csrrs x4, mcycleh, x0
csrrwi x0, mcycle, 0
csrrs x5, mcycle, x0
sltiu x6, x5, 20
# 8. Illegal: these cause a trap, and the handler skips them
jal  x28, traps
csrrs x28, mepc, x0
addi x28, x28, 4
csrrw x0, mepc, x28
mret
traps: csrrw x0, mtvec, x28
addi x1, x0, 77
csrrw x0, mscratch, x1
.word 0xF1409073 # csrrw x0, mhartid, x1: read-only
.word 0xF1416173 # csrrsi x2, mhartid, 2: read-only
.word 0x7C009173 # csrrw x2, 0x7C0, x1: does not exist
.word 0x30202173 # csrrs x2, medeleg, x0: does not exist
.word 0xB0102173 # csrrs x2, 0xB01, x0: does not exist
.word 0xC0002173 # csrrs x2, cycle, x0: does not exist
.word 0x3400C173 # funct3 = 4: not an instruction
csrrs x3, mscratch, x0
csrrs x4, minstret, x0
stop: jal x0, stop
