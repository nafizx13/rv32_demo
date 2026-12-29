#!/bin/bash
# Usage: official_tests/run.sh [TEST...]
# Runs the official RISC-V tests, for example "add div", or all of them: RV32I (rv32ui),
# multiply and divide (rv32um) and machine mode (rv32mi). Every test
# checks its own results. The testbench also checks every instruction with its model.
# With WAIT=1 in front, both memories wait 0 to 3 cycles at random.
# All output files go to build/official/, one folder per test.
ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
export HERE=$ROOT/official_tests
export SRC=$HERE/riscv-tests/isa
OUT=$ROOT/build/official
DEFINES=-DRV32_RETIRE_PORT; NOTE=
if [ "$WAIT" = 1 ]; then DEFINES="$DEFINES -DRV32_RANDOM_WAIT"; NOTE=", slow memories"; fi

# Assembles and runs one test, and writes one line about it to result.txt
run_test() {
  mkdir -p "$1" && cd "$1" || return
  echo "$1 FAILED: it could not be assembled" > result.txt
  clang --target=riscv32-unknown-elf -march=rv32im_zicsr_zifencei -mabi=ilp32 -mno-relax -nostdlib \
    -I"$HERE" -I"$SRC/macros/scalar" -fuse-ld=lld -Wl,-T,"$HERE/link.ld" \
    "$SRC"/rv32[ium]?/"$1.S" -o "$1.elf" || return
  python3 -B "$HERE/elf_to_hex.py" "$1.elf" || return
  vvp ../sim.out +official > test.log 2>&1
  if grep -q "TEST PASSED" test.log; then
    printf '%-16s %s\n' "$1" "$(grep 'TEST PASSED' test.log | sed 's/TEST PASSED: /ok, /')" > result.txt
  else
    { echo "$1 FAILED, see build/official/$1/test.log"; grep "ERROR:" test.log | head -5; } > result.txt
  fi
}
export -f run_test

# These are not possible on this CPU, so they run only when they are named
SKIP="fence_i ma_data breakpoint pmpaddr zicntr"
if [ $# = 0 ]; then
  TESTS=$(cd "$SRC" && ls rv32ui/*.S rv32um/*.S rv32mi/*.S | sed 's/.*\///; s/\.S$//' | grep -vxF "$(echo "$SKIP" | tr ' ' '\n')")
  echo "fence_i          skipped: it changes its own program, but the program memory can't be written"
  echo "ma_data          skipped: it uses misaligned addresses without a trap handler"
  echo "breakpoint       skipped: it needs the optional debug registers"
  echo "pmpaddr          skipped: it needs the optional memory protection (PMP)"
  echo "zicntr           skipped: it needs the optional counters for user programs"
else
  TESTS=$*
fi

mkdir -p "$OUT" && cd "$ROOT/rtl" || exit 1
iverilog -g2012 $DEFINES -s testbench -o "$OUT/sim.out" $(cat files.f) ../tb/testbench.sv || exit 1

# Several tests at the same time, one per processor
cd "$OUT" || exit 1
echo "$TESTS" | tr ' ' '\n' | xargs -P "$(nproc)" -I{} bash -c 'run_test {}'

COUNT=0; FAILED=0
for TEST in $TESTS; do
  cat "$TEST/result.txt"
  COUNT=$((COUNT + 1))
  if ! grep -q "ok, .* 0 errors" "$TEST/result.txt"; then FAILED=$((FAILED + 1)); fi
done
if [ $FAILED != 0 ]; then echo "FAIL: $FAILED of $COUNT official tests failed"; exit 1; fi
echo "PASS: all $COUNT official tests passed$NOTE"
