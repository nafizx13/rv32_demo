// Start code for the official RISC-V tests on this CPU.
//
// The official version of this file needs CSRs and traps, which the CPU does not have
// yet. This one only defines how a test starts and ends:
//   gp (x3) = number of the current test case, set by every test case
//   Passed: gp = 1, then a jump to itself
//   Failed: gp = 2 * number of the wrong test case + 1, then a jump to itself
#ifndef RISCV_TEST_H
#define RISCV_TEST_H

#define RVTEST_RV32U
#define RVTEST_RV64U
#define TESTNUM gp

#define RVTEST_CODE_BEGIN  \
        .section .text.init; \
        .globl _start;     \
_start: li gp, 0;

#define RVTEST_CODE_END

#define RVTEST_PASS        \
        li gp, 1;          \
pass_end: j pass_end;

#define RVTEST_FAIL        \
        slli gp, gp, 1;    \
        ori gp, gp, 1;     \
fail_end: j fail_end;

#define RVTEST_DATA_BEGIN
#define RVTEST_DATA_END

#endif
