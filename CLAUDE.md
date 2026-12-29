# RV32I CPU project

Single-cycle RV32I CPU in SystemVerilog, written by an RTL engineer who is learning
CPU design by building one. Stage 1 is finished. See README.md for the module list,
commands, limits and roadmap.

## Commands

- `make all`: lint, unit tests, both programs, 100 random programs. Run it after every
  RTL change. It must end with `ALL PASSED`
- `make lint`, `make test HEX=...`, `make unit`, `make random SEEDS=N`
- One failing random program: `random_test/run.sh SEED SEED 5000 +wave`
- Logs: `logs/`, one per test, `logs/summary.log` first. Commit them with the change they
  tested. Waveforms: `build/dump.vcd`

## How to work with me

- Teach while building. Explain in short, plain sentences with small examples
- Explaining a module: code first, then the waveform, then the waveform step by step
- Show only correct behavior in waveforms, no wrong inputs on purpose
- Work on one module at a time. Say what will change before a large change
- I know digital design and UVM. Skip basics like what a flop is
- Do not add new testbench files unless I ask. Extending the existing ones is fine
- Say what was tested and what was not

## RTL coding rules

- `.sv` files, one module per file, file name = module name. Exceptions:
  `standard_macros.sv` and `rv32_pkg.sv`
- Every module and file starts with `rv32_`, except the standard macros
- No `always_ff` or `always_comb`. Use `always @(posedge clk or negedge rst_n)` and
  `always @(*)`
- Flops, muxes, decoders and memories are instantiated from `standard_macros.sv`. Do
  not write clocked always blocks in design modules
- Module header: `module name # (` parameters `)(` ports `);`. All ports are `logic`,
  one per line, each with a comment
- Parameters are UPPERCASE and have default values. Flops have `FLOP_WIDTH` and
  `RESET_VALUE`
- Instances start with `u_`, generate blocks with `gen_`
- Use `?:` instead of if-else. The only `if` is the reset inside a flop macro. No
  nested `?:`; split it into wires
- Write bit widths on both sides of every assignment
- `casez` always has a `default` that drives `'bx`
- FSM: states as `localparam`, state register as an instantiated `dff`, outputs with
  `assign`
- Reset is `rst_n`, active low and asynchronous
- Every block starts with a header comment: Block, Type, Instantiates, Description
- Number the parts of a module in comments: `// Logic 1: ...`, and say why, not only what
- Testbenches do not have to follow these rules

## Names

- `we` = write enable of the whole register file; `wr_en` = one enable per register
- `wr_addr`, `wr_data` = register write port. Do not use `rd_` for "read": `rd` is the
  RISC-V destination register
- `store_data`, `load_data` = data memory

## Design decisions

- The ALU calculates every jump target (PC + imm or rs1 + imm). `rv32_branch_unit` does
  the comparison. There is no separate target adder
- Next PC = `pc_sel ? {alu_result[31:1], 1'b0} : PC + 4`
- `alu_op` = `{instr[30], funct3}`. `instr[30]` is used only for register arithmetic and
  right shifts, because in `addi` it is part of the constant
- Decoder: one 13-bit control table, then a separate check for legal instructions. An
  illegal instruction forces reg_write, mem_read, mem_write, branch and jump to 0
- `rv32_imm_gen` takes `instr[24:0]`, connected to instruction bits 31:7
- x1 to x31 are reset to 0. x0 is a constant, not a flop
- `rv32_dmem` is four byte-wide RAMs with one write enable each
- `$clog2` is fine for calculated widths
- The memories are outside `rv32_core`, so the bus can replace them later

## Tests

- `tb/testbench.sv` has its own model of RV32I and reads `program.hex`. A new program
  needs no testbench change, but must end with a jump to itself
- `random_test/rv32_model.py` is a second model. Both are written from the RISC-V spec.
  Never copy logic from the RTL into a model, and never change a model only to make a
  test pass
- A pass covers only the instructions the program uses. Check the coverage report
- After changing a test, plant a bug in a copy of the RTL and make sure the test fails
- The testbenches look inside the CPU with paths such as `dut.u_core.alu_result`.
  Update them when a signal or instance is renamed
- `.hex` files in `programs/` are generated. Edit the `.s` file and run `make hex`

## Next: Stage 2, five-stage pipeline

- Stages: fetch, decode, execute, memory, write-back
- Needs forwarding, a load-use stall, a flush after taken branches, and a register file
  bypass (today a read in the same cycle as a write returns the old value)
- Memories change to one-cycle synchronous reads with a `ready` signal, so AHB-Lite is
  only a wrapper in Stage 4
- Add a port that reports each finished instruction. The testbenches compare one
  instruction per cycle today, and have to compare finished instructions instead
- In Stage 4 the byte and halfword logic of `rv32_dmem` moves into the core
- Keep Stage 1 working, for example with a git tag, before starting
