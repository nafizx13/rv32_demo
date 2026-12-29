# RV32I CPU project. Run "make help" for the list of commands.

HEX   ?= programs/full_test.hex
SEEDS ?= 100

RTL       := $(addprefix rtl/,$(shell cat rtl/files.f))
TB        := tb/testbench.sv
# The retire port is only for the testbenches. Synthesis does not define it.
RETIRE    := -DRV32_RETIRE_PORT
# WAIT=1: both memories wait 0 to 3 cycles at random. The names of the logs then end
# with _wait
SLOW      := -DRV32_RANDOM_WAIT
SUFFIX    := $(if $(WAIT),_wait)
DEFINES   := $(RETIRE) $(if $(WAIT),$(SLOW))
LINT_OFF  := -Wno-DECLFILENAME -Wno-MULTITOP -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM

.PHONY: help all lint test unit random official wave hex synth clean

help:
	@echo "make all                 lint, unit tests, seven programs, random and official"
	@echo "                         tests, with fast and with slow memories"
	@echo "                         every log is kept in logs/, start with logs/summary.log"
	@echo "make lint                check the RTL with Verilator"
	@echo "make test                run programs/full_test.hex with all the checkers"
	@echo "make test HEX=file.hex   run another program"
	@echo "make unit                register file and ALU testbenches"
	@echo "make random SEEDS=1000   random programs, compared with the Python model"
	@echo "make official            official RISC-V tests for RV32I (needs clang and lld)"
	@echo "make test WAIT=1         slow memories. Also for random, official and wave"
	@echo "make wave                run the test, then open GTKWave"
	@echo "make hex SRC=programs/x.s   turn assembly into programs/x.hex"
	@echo "make synth               LUT and flop count with Yosys (needs sv2v)"
	@echo "make clean               delete build/, keep logs/"

# A failed test also deletes the summary, which would still say ALL PASSED.
FAILED := rm -f logs/summary.log; exit 1

# Every test keeps its log in logs/. "make all" deletes its old logs first, so an
# old PASSED cannot be mistaken for a new one when a step fails.
ALL_LOGS := $(addprefix logs/,lint.log unit_regfile.log unit_alu.log basic_test.log full_test.log csr_test.log trap_test.log irq_test.log mul_test.log div_test.log random.log official.log \
              basic_test_wait.log full_test_wait.log csr_test_wait.log trap_test_wait.log \
              irq_test_wait.log mul_test_wait.log div_test_wait.log random_wait.log official_wait.log summary.log)

all: | logs
	@rm -f $(ALL_LOGS)
	@$(MAKE) --no-print-directory lint
	@$(MAKE) --no-print-directory unit
	@$(MAKE) --no-print-directory test HEX=programs/basic_test.hex
	@$(MAKE) --no-print-directory test HEX=programs/full_test.hex
	@$(MAKE) --no-print-directory test HEX=programs/csr_test.hex
	@$(MAKE) --no-print-directory test HEX=programs/trap_test.hex
	@$(MAKE) --no-print-directory test HEX=programs/irq_test.hex
	@$(MAKE) --no-print-directory test HEX=programs/mul_test.hex
	@$(MAKE) --no-print-directory test HEX=programs/div_test.hex
	@$(MAKE) --no-print-directory random
	@$(MAKE) --no-print-directory official
	@$(MAKE) --no-print-directory test HEX=programs/basic_test.hex WAIT=1
	@$(MAKE) --no-print-directory test HEX=programs/full_test.hex WAIT=1
	@$(MAKE) --no-print-directory test HEX=programs/csr_test.hex WAIT=1
	@$(MAKE) --no-print-directory test HEX=programs/trap_test.hex WAIT=1
	@$(MAKE) --no-print-directory test HEX=programs/irq_test.hex WAIT=1
	@$(MAKE) --no-print-directory test HEX=programs/mul_test.hex WAIT=1
	@$(MAKE) --no-print-directory test HEX=programs/div_test.hex WAIT=1
	@$(MAKE) --no-print-directory random WAIT=1
	@$(MAKE) --no-print-directory official WAIT=1
	@tail -qn 1 logs/lint.log > logs/summary.log
	@grep -h PASS logs/unit_regfile.log logs/unit_alu.log >> logs/summary.log
	@grep -H "TEST PASSED" logs/basic_test.log logs/full_test.log logs/csr_test.log logs/trap_test.log logs/irq_test.log logs/mul_test.log logs/div_test.log \
	  logs/basic_test_wait.log logs/full_test_wait.log logs/csr_test_wait.log logs/trap_test_wait.log logs/irq_test_wait.log logs/mul_test_wait.log logs/div_test_wait.log >> logs/summary.log
	@tail -qn 1 logs/random.log logs/random_wait.log logs/official.log logs/official_wait.log >> logs/summary.log
	@echo "ALL PASSED" | tee -a logs/summary.log

# Three versions: with the retire port for simulation, the same with slow memories, and
# without both for synthesis
lint: | logs
	@rm -f logs/lint.log
	@for defines in "$(RETIRE)" "$(RETIRE) $(SLOW)" ""; do \
	  cmd="verilator --lint-only -Wall $$defines $(LINT_OFF) --top-module rv32_top $(RTL)"; \
	  echo "$$cmd" >> logs/lint.log; \
	  $$cmd >> logs/lint.log 2>&1 || { echo "LINT FAILED" >> logs/lint.log; cat logs/lint.log; $(FAILED); }; \
	done
	@echo "LINT PASSED" | tee -a logs/lint.log

build logs:
	@mkdir -p $@

build/sim$(SUFFIX).out: $(RTL) $(TB) | build
	iverilog -g2012 $(DEFINES) -s testbench -o $@ $(RTL) $(TB)

# The full log is kept in logs/, named after the program. Only the end is printed.
test: build/sim$(SUFFIX).out | logs
	@cp $(HEX) build/program.hex
	@cd build && vvp sim$(SUFFIX).out > test.log 2>&1; true
	@cp build/test.log logs/$(basename $(notdir $(HEX)))$(SUFFIX).log
	@grep -E "ERROR|Coverage|Not used|taken" build/test.log | grep -vE " ok |^-- " || true
	@grep -q "TEST PASSED" build/test.log || { tail -5 build/test.log; $(FAILED); }
	@echo "$(HEX)$(if $(WAIT), with slow memories): $$(grep 'TEST PASSED' build/test.log)"

unit: | build logs
	@iverilog -g2012 -s rv32_regfile_tb -o build/regfile.out rtl/standard_macros.sv rtl/rv32_regfile.sv tb/unit/rv32_regfile_tb.sv
	@iverilog -g2012 -s rv32_alu_tb -o build/alu.out rtl/rv32_pkg.sv rtl/rv32_alu.sv tb/unit/rv32_alu_tb.sv
	@vvp build/regfile.out | tee logs/unit_regfile.log
	@vvp build/alu.out | tee logs/unit_alu.log
	@{ grep -q PASS logs/unit_regfile.log && grep -q PASS logs/unit_alu.log && ! grep -qi FAIL logs/unit_regfile.log logs/unit_alu.log; } || { $(FAILED); }

random: | logs
	@WAIT=$(WAIT) random_test/run.sh 1 $(SEEDS) > logs/random$(SUFFIX).log 2>&1 || { tail -30 logs/random$(SUFFIX).log; $(FAILED); }
	@tail -n 1 logs/random$(SUFFIX).log

official: | logs
	@WAIT=$(WAIT) official_tests/run.sh > logs/official$(SUFFIX).log 2>&1 || { tail -30 logs/official$(SUFFIX).log; $(FAILED); }
	@tail -n 1 logs/official$(SUFFIX).log

wave: test
	gtkwave build/dump.vcd

hex:
	python3 tools/make_hex.py $(SRC) $(SRC:.s=.hex)

synth: | build
	sv2v $(RTL) > build/rv32_top.v
	yosys -q -p "read_verilog build/rv32_top.v; synth_xilinx -flatten -top rv32_core; tee -o build/synth.txt stat"
	@cat build/synth.txt

clean:
	rm -rf build
