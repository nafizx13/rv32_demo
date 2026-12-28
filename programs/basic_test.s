## Short test program: arithmetic, one store, one load and one branch.

# Seven instructions, one skipped line, and the end
addi x1, x0, 5
addi x2, x0, 7
add  x3, x1, x2
sw   x3, 0(x0)
lw   x4, 0(x0)
sub  x5, x4, x1
beq  x3, x4, stop
addi x5, x0, 99
stop: jal x0, stop
