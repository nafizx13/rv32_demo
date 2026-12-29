// Start code for the official RISC-V tests on this CPU.
//
// It defines how a test starts and ends:
//   gp (x3) = number of the current test case, set by every test case
//   Passed: gp = 1, then a jump to itself
//   Failed: gp = 2 * number of the wrong test case + 1, then a jump to itself
// The tests for machine mode have their own trap handler, called mtvec_handler. In a test
// without one, a trap is a failure.
#ifndef RISCV_TEST_H
#define RISCV_TEST_H

#define RVTEST_RV32U
#define RVTEST_RV64U
#define RVTEST_RV32M
#define TESTNUM gp

#define RVTEST_CODE_BEGIN            \
        .section .text.init;         \
        .globl _start;               \
        .weak mtvec_handler;         \
_start: li gp, 0;                    \
        la t0, mtvec_handler;        \
        bnez t0, set_mtvec;          \
        la t0, no_handler;           \
set_mtvec:                           \
        csrw mtvec, t0;              \
        j test_start;                \
        .align 2;                    \
no_handler:                          \
        RVTEST_FAIL_LOOP(no_handler_end) \
test_start:

#define RVTEST_CODE_END

#define RVTEST_PASS        \
        li gp, 1;          \
        j .;

#define RVTEST_FAIL_LOOP(label) \
        slli gp, gp, 1;    \
        ori gp, gp, 1;     \
label:  j label;

#define RVTEST_FAIL RVTEST_FAIL_LOOP(fail_end)

#define RVTEST_DATA_BEGIN
#define RVTEST_DATA_END

// Numbers from the RISC-V privileged specification that the tests use
#define PRV_S                       1
#define MSTATUS_MIE                 0x00000008
#define MSTATUS_MPP                 0x00001800
#define MSTATUS_FS                  0x00006000
#define MSTATUS_TVM                 0x00100000
#define MSTATUS_TSR                 0x00400000
#define SSTATUS_SPIE                0x00000020
#define SSTATUS_SPP                 0x00000100
#define SSTATUS_SUM                 0x00040000
#define SSTATUS_MXR                 0x00080000
#define MIP_SSIP                    0x00000002
#define CAUSE_MISALIGNED_FETCH      0
#define CAUSE_ILLEGAL_INSTRUCTION   2
#define CAUSE_BREAKPOINT            3
#define CAUSE_MISALIGNED_LOAD       4
#define CAUSE_LOAD_ACCESS           5
#define CAUSE_MISALIGNED_STORE      6
#define CAUSE_STORE_ACCESS          7
#define CAUSE_USER_ECALL            8
#define CAUSE_MACHINE_ECALL         11

#endif
