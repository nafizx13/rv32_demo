#!/usr/bin/env python3
"""Turn a small RISC-V assembly file into a commented hex file.

  python3 tools/make_hex.py programs/full_test.s programs/full_test.hex

Needs llvm-mc and llvm-objdump (package: llvm). Every line of the hex file shows
the address, the instruction, and the result calculated by the Python model in
random_test/rv32_model.py.

Source format: one instruction per line, with an optional "label:" in front.
  ## text            goes to the top of the hex file
  # text             starts a section
  .word 0x... # text  raw instruction, with a description
  .org 0x...         continue at this byte address
The program must end with a jump to itself: "stop: jal x0, stop"
"""
import os
import re
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "random_test"))
import rv32_model as model

MEM_WORDS = 1024


def assemble(lines):
    """Return {byte address: 32-bit code}."""
    text = "\n".join("" if l.startswith("#") else l for l in lines) + "\n"
    with tempfile.TemporaryDirectory() as tmp:
        src, obj = os.path.join(tmp, "p.s"), os.path.join(tmp, "p.o")
        with open(src, "w") as f:
            f.write(text)
        subprocess.run(["llvm-mc", "-triple=riscv32", "-mattr=+m,-relax", "-filetype=obj",
                        src, "-o", obj], check=True)
        dump = subprocess.run(["llvm-objdump", "-s", "-j", ".text", obj],
                              check=True, capture_output=True, text=True).stdout
    data = {}
    for line in dump.splitlines():
        found = re.match(r" ([0-9a-f]+) ((?:[0-9a-f]{8} ?){1,4})", line)
        if found:
            for n, word in enumerate(found[2].split()):
                data[int(found[1], 16) + 4 * n] = int.from_bytes(bytes.fromhex(word), "little")
    return data


def result_text(code, pc, runs, next_pc):
    """Describe what the instruction did, using the model's trace."""
    if pc not in runs:
        return "skipped"
    if len(runs[pc]) > 1:
        return "runs %d times" % len(runs[pc])
    f = runs[pc][0]
    if f[9] == "1":
        return "an interrupt comes first"
    if f[8] == "1":
        return "trap: " + model.trap_name(code)
    op, parts = code & 127, []
    if f[5] == "1":
        size = {0: 0xFF, 1: 0xFFFF, 2: 0xFFFFFFFF}[code >> 12 & 7]
        parts.append("memory[%d] = 0x%X" % (int(f[6], 16), int(f[7], 16) & size))
    elif op == 0x73 and code >> 20 in (0xB00, 0xB80) and f[3] != "0":
        parts.append("x%s = clock cycles" % f[3])   # The model does not know them
    elif f[2] == "1" and f[3] != "0":
        value = model.signed(int(f[4], 16))
        parts.append("x%s = %s" % (f[3], value if abs(value) < 100000 else "0x" + f[4].upper()))
    elif code == model.MRET:
        parts.append("back to %04X" % next_pc[pc])
    elif op == 0x73:
        parts.append("writes only the CSR")
    elif f[2] == "1" and op not in (0x6F, 0x67):
        parts.append("x0 stays 0")
    if op in (0x63, 0x6F, 0x67):
        target = next_pc[pc]
        parts.append("end: jumps to itself" if target == pc else
                     "not taken" if op == 0x63 and target == pc + 4 else "jump to %04X" % target)
    return ", ".join(parts)


def main(source, output):
    with open(source) as f:
        lines = [l.rstrip() for l in f]
    code = assemble(lines)
    trace, _ = model.run([code.get(4 * i, 0) for i in range(MEM_WORDS)], 5000)
    trace = [t.split() for t in trace]
    runs, next_pc = {}, {}
    for n, t in enumerate(trace):
        pc = int(t[0], 16)
        runs.setdefault(pc, []).append(t)
        next_pc[pc] = int(trace[n + 1][0], 16) if n + 1 < len(trace) else pc

    out = ["// " + l[2:].strip() for l in lines if l.startswith("##")]
    out.append("// Code      Address  Instruction                  Result")
    pc, label, jump_to, count = 0, "", None, 0
    for line in lines:
        if line.startswith("##") or not line.strip():
            continue
        if line.startswith("#"):
            out += ["", "// " + line[1:].strip()]
            continue
        if line.startswith(".org"):
            pc = int(line.split()[1], 0)
            jump_to = pc
            continue
        found = re.match(r"(\w+):\s*(.*)", line)
        if found:
            label, line = found[1], found[2]
            if not line:
                continue
        text, _, note = line.partition("#")
        text = note.strip() or re.sub(r"\s+", " ", text).strip()
        if jump_to is not None:
            out.append("@%X" % (jump_to // 4))   # $readmemh: continue at this word
            jump_to = None
        out.append(("%08X // %04X  %-7s %-28s %s" % (
            code[pc], pc, label + ":" if label else "", text,
            result_text(code[pc], pc, runs, next_pc))).rstrip())
        label, pc, count = "", pc + 4, count + 1
    with open(output, "w") as f:
        f.write("\n".join(out) + "\n")
    print("%s: %d instructions, runs %d cycles" % (output, count, len(trace)))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
