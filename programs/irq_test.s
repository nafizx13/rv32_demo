## Test program for interrupts and wfi. A store to address 0xFFC raises the interrupt
## inputs, see tb/testbench.sv: bits 2:0 = external, timer, software, bits 15:8 = delay
## in clock cycles. x9 = 0xFFC. The handler counts interrupts in x25 and exceptions
## in x24, and takes the next values of the inputs from the table at x27.

# 1. The trap handler
jal  x1, main
csrrs x20, mcause, x0
csrrs x22, mepc, x0
csrrs x23, mstatus, x0
blt  x20, x0, irq
addi x24, x24, 1
addi x22, x22, 4
csrrw x0, mepc, x22
mret
irq: addi x25, x25, 1
csrrs x21, mip, x0
lw   x26, 0(x27)
addi x27, x27, 4
sw   x26, 0(x9)
csrrs x21, mtval, x0
addi x0, x0, 0
addi x0, x0, 0
mret
main: csrrw x0, mtvec, x1
lui  x9, 0x1
addi x9, x9, -4
addi x27, x0, 512
addi x8, x0, -1
csrrw x0, mie, x8
csrrsi x0, mstatus, 8
# 2. Each interrupt alone, in the middle of other instructions
addi x10, x0, 0x304
sw   x10, 0(x9)
addi x1, x0, 1
addi x1, x1, 1
addi x1, x1, 1
addi x1, x1, 1
addi x1, x1, 1
addi x1, x1, 1
addi x1, x1, 1
addi x10, x0, 0x202
sw   x10, 0(x9)
addi x1, x1, 1
addi x1, x1, 1
addi x1, x1, 1
addi x1, x1, 1
addi x1, x1, 1
addi x1, x1, 1
addi x10, x0, 0x101
sw   x10, 0(x9)
addi x1, x1, 1
addi x1, x1, 1
addi x1, x1, 1
addi x1, x1, 1
addi x1, x1, 1
sw   x1, 0(x0)
sw   x25, 4(x0)
# 3. All three wait at once: external, then software, then timer
addi x27, x0, 256
addi x2, x0, 3
sw   x2, 256(x0)
addi x2, x0, 2
sw   x2, 260(x0)
sw   x0, 264(x0)
csrrci x0, mstatus, 8
addi x10, x0, 7
sw   x10, 0(x9)
addi x3, x0, 0
more: addi x3, x3, 1
slti x4, x3, 6
bne  x4, x0, more
csrrsi x0, mstatus, 8
addi x3, x3, 1
addi x3, x3, 1
addi x3, x3, 1
addi x3, x3, 1
addi x3, x3, 1
sw   x3, 8(x0)
sw   x25, 12(x0)
addi x27, x0, 512
# 4. Off in mstatus: the interrupt waits, and comes right after it is switched on
csrrci x0, mstatus, 8
addi x10, x0, 4
sw   x10, 0(x9)
addi x4, x0, 1
addi x4, x4, 1
addi x4, x4, 1
addi x4, x4, 1
addi x4, x4, 1
addi x4, x4, 1
csrrs x5, mip, x0
sw   x25, 16(x0)
csrrsi x0, mstatus, 8
addi x4, x4, 1
sw   x25, 20(x0)
# 5. Off in mie: the same
addi x6, x0, 0x80
csrrc x0, mie, x6
addi x10, x0, 2
sw   x10, 0(x9)
addi x4, x4, 1
addi x4, x4, 1
addi x4, x4, 1
addi x4, x4, 1
addi x4, x4, 1
addi x4, x4, 1
csrrs x5, mip, x0
sw   x25, 24(x0)
csrrs x7, mie, x6
addi x4, x4, 1
sw   x25, 28(x0)
# 6. wfi: waits for the interrupt, and the program goes on behind it
addi x10, x0, 0x702
sw   x10, 0(x9)
wfi
addi x4, x4, 1
sw   x25, 32(x0)
# 7. wfi with interrupts off in mstatus: goes on without a trap
csrrci x0, mstatus, 8
addi x10, x0, 0x704
sw   x10, 0(x9)
wfi
addi x4, x4, 1
csrrs x5, mip, x0
wfi
sw   x0, 0(x9)
addi x4, x4, 1
addi x4, x4, 1
addi x4, x4, 1
csrrs x5, mip, x0
csrrsi x0, mstatus, 8
addi x4, x4, 1
sw   x25, 36(x0)
# 8. Sweep: the same instructions 40 times, and the interrupt comes one cycle later each
# time. The numbers at the end show if an instruction was lost or done twice
addi x10, x0, 2
addi x11, x0, 40
addi x12, x25, 0
addi x15, x0, 0
sw   x0, 128(x0)
csrrw x0, mscratch, x0
loop: addi x12, x12, 1
addi x27, x0, 512
sw   x10, 0(x9)
lw   x13, 128(x0)
addi x13, x13, 1
sw   x13, 128(x0)
beq  x0, x0, over
addi x15, x15, 100
over: csrrsi x14, mscratch, 1
csrrs x14, mscratch, x0
addi x14, x14, 2
csrrw x16, mscratch, x14
ecall
addi x15, x15, 1
lh   x13, 129(x0)
jal  x17, func
addi x15, x15, 1
lw   x18, 128(x0)
add  x15, x15, x18
wait: addi x0, x0, 0
blt  x25, x12, wait
addi x10, x10, 0x100
addi x11, x11, -1
bne  x11, x0, loop
sw   x15, 40(x0)
sw   x14, 44(x0)
sw   x24, 48(x0)
sw   x25, 52(x0)
jal  x0, done
func: addi x15, x15, 1
jalr x0, 0(x17)
# 9. An interrupt instead of mret. It has its own handler, which goes on at x6
done: csrrci x0, mstatus, 8
jal  x2, setup
csrrs x5, mepc, x0
sw   x0, 0(x9)
csrrw x0, mepc, x6
addi x25, x25, 1
addi x0, x0, 0
addi x0, x0, 0
mret
setup: csrrw x0, mtvec, x2
auipc x6, 0
addi x6, x6, 64
addi x10, x0, 1
sw   x10, 0(x9)
addi x3, x0, 0
more2: addi x3, x3, 1
slti x4, x3, 6
bne  x4, x0, more2
auipc x7, 0
addi x7, x7, 28
csrrw x0, mepc, x7
csrrsi x0, mstatus, 8
mret
addi x25, x25, 100
addi x25, x25, 200
addi x25, x25, 400
sw   x25, 56(x0)
# 10. The end, with interrupts off
csrrci x0, mstatus, 8
lw   x1, 128(x0)
stop: jal x0, stop
