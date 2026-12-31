# RV32IM CPU

A 32-bit RISC-V CPU in SystemVerilog, built step by step for learning. The plan is
to grow it into a small SoC with an AHB-Lite and APB bus.

**Status: Stage 3 is finished.** The CPU is a five-stage pipeline. It
runs all 37 main RV32I instructions, plus `fence`, the six CSR instructions and the eight
instructions of the M extension (multiply and divide). ALU results are forwarded, so an
instruction waits only for a value that is just being loaded, or for a slow memory.
Illegal instructions, misaligned addresses, `ecall` and `ebreak` cause a trap, and `mret`
returns from it. There are three interrupt inputs, and `wfi` waits for them. For the
finished single-cycle CPU, use `git checkout stage1`.

## Start

Install the tools on Ubuntu or WSL:

    sudo apt install make iverilog verilator python3 llvm clang lld gtkwave

Tested with Icarus Verilog 12.0, Verilator 5.020 and Python 3. Older versions of
Icarus may not accept all of the SystemVerilog used here.

Then, in this folder:

    make all        # lint and every test, about one minute

`make all` must end with `ALL PASSED`.

## Commands

| Command | What it does |
| --- | --- |
| `make lint` | Checks the RTL with Verilator |
| `make test` | Runs `programs/full_test.hex` with all the checkers |
| `make test HEX=programs/basic_test.hex` | Runs another program |
| `make test WAIT=1` | The same with slow memories, which wait 0 to 3 cycles at random. Also for `random`, `official` and `wave` |
| `make unit` | Runs the register file and ALU testbenches |
| `make random SEEDS=1000` | Runs random programs, compared with a Python model |
| `make official` | Runs the official RISC-V tests |
| `make wave` | Runs the test and opens the waveform in GTKWave |
| `make hex SRC=programs/x.s` | Turns assembly into `programs/x.hex` |
| `make synth` | LUT and flop count. Needs `yosys` and [sv2v](https://github.com/zachjs/sv2v) |
| `make clean` | Deletes `build/`, keeps `logs/` |

Every test keeps its log in `logs/`: start with `logs/summary.log`, then open for example
`logs/full_test.log`, which shows the assembly line and the result of each cycle. Logs
with slow memories end with `_wait.log`. The
next run replaces them, and git keeps the old versions. Waveforms go to `build/`.

## Files

    rtl/              The CPU. files.f lists the files in compile order
    tb/testbench.sv   Self-checking testbench, works with any program
    tb/unit/          Small testbenches for the register file and the ALU
    programs/         Test programs: .s is the source, .hex is generated from it
    random_test/      Random program generator and Python model of RV32IM
    official_tests/   Official RISC-V tests, with the start code for this CPU
    tools/make_hex.py Assembly to commented hex
    eda_playground/   design.sv and the waveform signals for edaplayground.com
    docs/             Documents, see the list at the end
    logs/             Logs of the latest test runs
    PROJECT_RULES.md  Coding rules and design decisions

## How the CPU works

Up to five instructions are in progress at once, one in each stage:

    Fetch      PC -> rv32_imem
    Decode     rv32_instruction_decoder, rv32_regfile (read), rv32_imm_gen, rv32_hazard_unit,
               rv32_forward_unit
    Execute    rv32_alu, rv32_multiplier, rv32_divider, rv32_csr, rv32_branch_unit,
               rv32_trap_unit
    Memory     rv32_dmem
    Write-back write-back mux -> rv32_regfile (write)

- **Forwarding:** decode finds out where the newest value of a register will be, and execute
  takes a new ALU result directly from the instruction in memory or in write-back. If that
  instruction is 3 ahead, the register file passes the value on (bypass).
- **Stall:** a loaded value is not forwarded to the ALU, because memory and ALU in one cycle
  would make the clock slow. An instruction that needs it waits in decode until the load is
  in write-back: 2 cycles directly after the load, 1 cycle if one instruction is between.
- **Flush:** a jump is decided in execute. The two instructions after a taken jump are
  thrown away.
- **Ready:** `imem_ready` and `dmem_ready` say that a memory has finished. As long as one of
  them is 0, the whole pipeline stands still. The memories here are always ready, but
  memories behind a bus will not be.
- **Trap:** an instruction that can't be executed changes nothing. The CPU saves its address
  in `mepc` and the reason in `mcause` and `mtval`, and goes on at the trap handler, whose
  address is in `mtvec`. `mret` goes back to `mepc`. The pipeline treats both like a jump.
- **Interrupt:** the inputs `irq_external`, `irq_timer` and `irq_software` appear in `mip`. An
  interrupt is taken if it is enabled in `mie` and `mstatus`. It replaces the instruction
  that is in execute at that moment, which is done after the trap handler.
- **Execute can wait:** `wfi` stays in execute until there is an interrupt. The older
  instructions finish.
- **Multiply:** a multiplication stays in execute for 3 cycles: store both numbers, multiply,
  pass the result on.
- **Divide:** a division stays in execute for 34 cycles and calculates one bit per cycle, like
  long division on paper. Division by 0 causes no trap: the quotient is all ones, and the
  remainder is the dividend.
- An interrupt does not wait for a multiplication or a division. It stops them, and they start
  again after the trap handler.
- **CSRs:** the special registers are read and written in execute. The old value goes to rd
  and is forwarded like an ALU result.
- In the code, a signal name starts with its stage: `if_`, `id_`, `ex_`, `mem_`, `wb_`.

| Module | Job |
| --- | --- |
| `rv32_pkg` | Opcodes and control codes used by several modules |
| `standard_macros` | `dff`, `mux`, `decoder_w_en`, `rom`, `ram` |
| `rv32_regfile` | Registers x0 to x31 |
| `rv32_alu` | Ten operations; also calculates addresses and jump targets |
| `rv32_multiplier` | Multiplies two 32-bit numbers in 3 cycles |
| `rv32_divider` | Divides two 32-bit numbers in 34 cycles |
| `rv32_imm_gen` | Builds the 32-bit constant from the instruction |
| `rv32_instruction_decoder` | Sets every control signal |
| `rv32_branch_unit` | Decides whether to jump |
| `rv32_trap_unit` | Finds traps, and decides where the PC goes next |
| `rv32_csr` | Special registers for machine mode (CSRs), and two counters |
| `rv32_hazard_unit` | Decides when to wait and which instructions to throw away |
| `rv32_forward_unit` | Finds out where the newest value of rs1 and rs2 will be |
| `rv32_if_id_reg`, `rv32_id_ex_reg` | Pipeline registers after fetch and after decode |
| `rv32_ex_mem_reg`, `rv32_mem_wb_reg` | Pipeline registers after execute and after memory |
| `rv32_retire_pipe` | Reports finished instructions, only for simulation |
| `rv32_random_wait` | Makes the memories slow, only for simulation |
| `rv32_imem` | Program memory, 4 KB. A read takes one clock cycle |
| `rv32_dmem` | Data memory, 4 KB: bytes, halfwords and words. A read takes one clock cycle |
| `rv32_core` | The pipeline: the CPU without its memories |
| `rv32_top` | The core and the two memories |

The `retire_` outputs of `rv32_top` report every finished instruction: its address, the
register or memory it writes, and the next address. The testbenches check this port, so
they also work for a CPU that needs more than one cycle for an instruction. The CPU itself
does not need it: the port exists only when `RV32_RETIRE_PORT` is defined, which the
Makefile does for simulation but not for synthesis.

Every file explains its logic in numbered comments ("Logic 1", "Logic 2"...).

## Test results

- `full_test.hex`: 392 instructions in 542 cycles, 22,929 checks, 0 errors. Uses all 37
  instructions. With slow memories: 995 cycles
- `csr_test.hex`: 138 instructions in 176 cycles, 8,245 checks, 0 errors
- `trap_test.hex`: 397 instructions in 571 cycles, 24,050 checks, 0 errors. 38 traps
- Random test: 1,000 programs, 987,078 instructions, no differences, with fast and with slow
  memories. Every second program gets random interrupts, about 31,000 in total. The
  programs often use a result directly after it was calculated or loaded, because that is
  where a pipeline can go wrong. `logs/random.log` counts these cases and the traps
- Official RISC-V tests: 62 tests pass, with fast and with slow memories: 41 for RV32I, 8
  for multiply and divide, and 13 for machine mode. Five more can't run here: `fence_i`
  writes to its own program, `ma_data` needs misaligned loads and stores, and `breakpoint`,
  `pmpaddr` and `zicntr` test optional parts that this CPU does not have
- The official test `instret_overflow` found a mistake that the CPU and both of our models
  had in common: an instruction that writes `minstreth` counted itself in `minstret`. It is
  corrected
- 33 pipeline bugs were planted on purpose. The random test found all of them, the official
  tests 31 and `full_test.hex` 25
- `irq_test.hex`: 2,499 instructions in 3,694 cycles, 149,416 checks, 0 errors. 50
  interrupts. One part runs the same code 40 times, and the interrupt comes one cycle later
  each time
- 32 bugs were planted in the interrupts and in the waiting of execute. `irq_test.hex` and
  the random test together found all of them
- `mul_test.hex`: 1,399 instructions in 2,850 cycles, 113,121 checks, 0 errors. All pairs of
  eight special numbers, and 30 interrupts, 12 of them during a multiplication
- 25 harmful bugs were planted in the multiplier and its connections. The random test found
  all of them, `mul_test.hex` 23
- `div_test.hex`: 1,510 instructions in 17,076 cycles, 640,004 checks, 0 errors. All signs,
  division by 0, all pairs of eight special numbers, and an interrupt in every cycle of a
  division
- 25 harmful bugs were planted in the divider and its connections. The random test found all
  of them, `div_test.hex` 22
- 34 bugs were planted in the traps. `trap_test.hex` and the random test each found 33 of
  them, and together all
- 27 bugs were planted in the CSRs and in the waiting for registers. `csr_test.hex` and the
  random test together found all of them
- 16 more bugs were planted in the waiting for a memory. The random test with slow memories
  found all of them, `full_test.hex` with slow memories 15, but with fast memories only 1
- In 102 random programs, the number of cycles was exactly as calculated (Stage 2, fast
  memories)
- Speed: 61.6 to 66.3 MHz on a Lattice ECP5 FPGA with both memories (twelve runs of
  nextpnr, 64.1 on average). The single-cycle CPU reached 27.6 MHz
- Size: 4,582 LUTs, 1,969 flops, 4 hardware multipliers, and 6 block RAMs for both memories.
  No latches

Not tested yet: real hardware.

## Known limits

- These optional parts of RISC-V are not there: debug registers, memory protection (PMP), and
  the counters `cycle` and `instret` for user programs. `mcycle` and `minstret` exist
- An interrupt input must be synchronous to the clock and stay 1 until the trap handler has
  dealt with it
- Misaligned loads and stores are not done by the hardware. They cause a trap
- `mtval` is 0 after an illegal instruction, which the RISC-V specification allows
- Addresses above 4 KB wrap around
- While one memory is not ready, everything waits, even an instruction that does not need it
- If a loaded value is overwritten by the next instruction without being used, an instruction
  directly after that waits one cycle too long. The result is still correct

## Write your own program

1. Copy `programs/basic_test.s` and change it. It must end with `stop: jal x0, stop`.
2. `make hex SRC=programs/my_test.s`
3. `make test HEX=programs/my_test.hex`

A program can raise interrupts itself with a store to address `0xFFC`, see the start of
`tb/testbench.sv` and `programs/irq_test.s`.

If an instruction can cause a trap, the program must first write the address of a trap
handler to `mtvec`, see `programs/trap_test.s`.

The testbench calculates the correct results by itself, so it needs no changes. The
coverage report shows which instructions the program did not use.

## Official tests

`official_tests/riscv-tests/` is a copy of tests from
[riscv-software-src/riscv-tests](https://github.com/riscv-software-src/riscv-tests)
(commit d11abcf, BSD license, see `LICENSE` there). They are not changed. Only the start
code, `official_tests/riscv_test.h`, is our own. The three groups are `rv32ui` (RV32I),
`rv32um` (multiply and divide) and `rv32mi` (machine mode).

Every test checks its own results, so it also finds a mistake that the CPU and our models
have in common. To run only some of them: `official_tests/run.sh add div csr`.

## EDA Playground

Paste `eda_playground/design.sv` and `tb/testbench.sv` into the two panes. Then add
`eda_playground/signals.sv`, all the `.sv` files from `rtl/`, and one program renamed to
`program.hex`. Choose the newest Icarus Verilog with `-g2012`.

The waveform contains only the signals listed in `signals.sv`. Edit that file to change
them. To see slow memories, remove the `//` in front of `` `define RV32_RANDOM_WAIT `` in
`design.sv`.

## Roadmap

| Stage | Goal |
| --- | --- |
| 1. Single-cycle CPU | **Done** |
| 2. Five-stage pipeline | **Done.** Forwarding, stalls, flushes, memories with `ready` |
| 3. Traps and M | **Done.** CSRs, exceptions, interrupts, multiply, divide, official tests |
| 4. SoC | **Next.** AHB-Lite bus, AHB-to-APB bridge, APB peripherals |
| 5. Finish | Full verification and FPGA |

## Documents

- [Stage 1 microarchitecture](docs/RV32I%20CPU%20Stage%201%20microarchitecture.pdf):
  block diagrams, signals, waveforms and registers of every module. It describes the
  `stage1` version, without the retire port
- [Stage 2 microarchitecture](docs/RV32I%20CPU%20Stage%202%20microarchitecture.pdf): the
  same for the five-stage pipeline
- [Stage 3 microarchitecture](docs/RV32IM%20CPU%20Stage%203%20microarchitecture.pdf): the
  CPU as it is now, with traps, interrupts, CSRs, multiply and divide
- [Understanding the CPU, sessions 1 to 3](docs/Understanding%20the%20CPU,%20sessions%201%20to%203.pdf):
  follow single instructions through the pipeline, with code, waveforms and exercises
- [Why the CPU needs a pipeline](docs/Why%20the%20CPU%20needs%20a%20pipeline.pdf): measured
  clock speed, the longest path, and the bugs a pipeline must avoid.
  [Word version](docs/Why%20the%20CPU%20needs%20a%20pipeline.docx)
- [RV32IM instruction summary](docs/RV32IM%20instruction%20summary.pdf): the encoding
  and operation of every instruction
