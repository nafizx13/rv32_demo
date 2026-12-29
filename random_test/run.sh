#!/bin/bash
# Usage: random_test/run.sh [FIRST_SEED] [LAST_SEED] [MAX_CYCLES] [+wave]
# Runs random programs on the CPU and on the Python model, and stops at the
# first difference. All output files go to build/random/.
# With WAIT=1 in front, both memories wait 0 to 3 cycles at random.
FIRST=${1:-1}; LAST=${2:-20}; MAX=${3:-5000}; WAVE=$4
ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
MODEL=$ROOT/random_test/rv32_model.py
DEFINES=-DRV32_RETIRE_PORT; NOTE=
if [ "$WAIT" = 1 ]; then DEFINES="$DEFINES -DRV32_RANDOM_WAIT"; NOTE=", slow memories"; fi
mkdir -p "$ROOT/build/random" && cd "$ROOT/build/random" || exit 1

(cd "$ROOT/rtl" && iverilog -g2012 $DEFINES -s rv32_top_tb -o ../build/random/sim.out \
  $(cat files.f) ../random_test/rv32_top_tb.sv) || exit 1

TOTAL=0
rm -f hazards.txt
for SEED in $(seq "$FIRST" "$LAST"); do
  python3 -B "$MODEL" gen "$SEED" || exit 1
  rm -f actual.txt
  # Odd seeds: random interrupts
  vvp sim.out +max="$MAX" +irq=$((SEED % 2 * SEED)) $WAVE > sim.log 2>&1
  if ! N=$(python3 -B "$MODEL" check "$MAX"); then
    echo "$N"
    echo "FAIL: seed $SEED. See program.hex, expected.txt and actual.txt in build/random/"
    exit 1
  fi
  echo "seed $SEED: $N instructions, ok"
  TOTAL=$((TOTAL + N))
done
python3 -B "$MODEL" hazards
echo "PASS: seeds $FIRST to $LAST, $TOTAL instructions, no differences$NOTE"
