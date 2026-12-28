# RV32I CPU project. Run "make help" for the list of commands.

HEX   ?= programs/full_test.hex
SEEDS ?= 100

RTL       := $(addprefix rtl/,$(shell cat rtl/files.f))
TB        := tb/testbench.sv
LINT_OFF  := -Wno-DECLFILENAME -Wno-MULTITOP -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM

.PHONY: help all lint test unit random wave hex synth clean

help:
	@echo "make all                 lint, unit tests, both programs, random test"
	@echo "make lint                check the RTL with Verilator"
	@echo "make test                run programs/full_test.hex with all the checkers"
	@echo "make test HEX=file.hex   run another program"
	@echo "make unit                register file and ALU testbenches"
	@echo "make random SEEDS=1000   random programs, compared with the Python model"
	@echo "make wave                run the test, then open GTKWave"
	@echo "make hex SRC=programs/x.s   turn assembly into programs/x.hex"
	@echo "make synth               LUT and flop count with Yosys (needs sv2v)"
	@echo "make clean               delete build/"

all: lint unit
	@$(MAKE) --no-print-directory test HEX=programs/basic_test.hex
	@$(MAKE) --no-print-directory test HEX=programs/full_test.hex
	@$(MAKE) --no-print-directory random
	@echo "ALL PASSED"

lint:
	verilator --lint-only -Wall $(LINT_OFF) --top-module rv32_top $(RTL)
	@echo "LINT PASSED"

build:
	@mkdir -p build

build/sim.out: $(RTL) $(TB) | build
	iverilog -g2012 -s testbench -o $@ $(RTL) $(TB)

# The full log is in build/test.log. Only the end is printed.
test: build/sim.out
	@cp $(HEX) build/program.hex
	@cd build && vvp sim.out > test.log 2>&1; true
	@grep -E "ERROR|Coverage|Not used|taken" build/test.log | grep -v " ok " || true
	@grep -q "TEST PASSED" build/test.log || { tail -5 build/test.log; exit 1; }
	@echo "$(HEX): $$(grep 'TEST PASSED' build/test.log)"

unit: | build
	@iverilog -g2012 -s rv32_regfile_tb -o build/regfile.out rtl/standard_macros.sv rtl/rv32_regfile.sv tb/unit/rv32_regfile_tb.sv
	@iverilog -g2012 -s rv32_alu_tb -o build/alu.out rtl/rv32_pkg.sv rtl/rv32_alu.sv tb/unit/rv32_alu_tb.sv
	@vvp build/regfile.out | tee build/regfile.log
	@vvp build/alu.out | tee build/alu.log
	@grep -q PASS build/regfile.log && grep -q PASS build/alu.log && ! grep -qi FAIL build/regfile.log build/alu.log

random:
	@random_test/run.sh 1 $(SEEDS)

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
