#!/usr/bin/env python3
"""Turn an official test into the two files that the testbench loads.

  python3 official_tests/elf_to_hex.py add.elf

program.hex: one instruction per line, with its address and assembly for the log.
data.hex   : the data section, one byte per line, for the start of the data memory.
Both are written to the current folder.
"""
import re
import subprocess
import sys

MEM_BYTES = 4096


def section(elf, name):
    """Contents of one section of the ELF file."""
    subprocess.run(["llvm-objcopy", "-O", "binary", f"--only-section={name}", elf, "section.bin"], check=True)
    with open("section.bin", "rb") as f:
        data = f.read()
    if len(data) > MEM_BYTES:
        sys.exit(f"{elf}: {name} has {len(data)} bytes, but the memory has only {MEM_BYTES}")
    return data


def main():
    elf = sys.argv[1]
    text = section(elf, ".text")
    data = section(elf, ".data")

    # Assembly text and labels, only for the log
    dump = subprocess.run(["llvm-objdump", "-d", "--no-show-raw-insn", "-M", "numeric", elf],
                          check=True, capture_output=True, text=True).stdout
    asm, labels = {}, {}
    for line in dump.splitlines():
        m = re.match(r"([0-9a-f]+) <(\w+)>:", line)
        if m:
            labels[int(m[1], 16)] = m[2]
        m = re.match(r"\s*([0-9a-f]+):\s+(\S.*)", line)
        if m:
            asm[int(m[1], 16)] = " ".join(re.sub(r"\s*<.*?>", "", m[2]).split())

    with open("program.hex", "w") as f:
        for adr in range(0, len(text), 4):
            word = int.from_bytes(text[adr:adr + 4], "little")
            label = labels.get(adr, "")
            label = label + ":" if 0 < len(label) < 8 else ""
            f.write(f"{word:08X} // {adr:04X}  {label:<8}{asm.get(adr, '')}\n")
    with open("data.hex", "w") as f:
        f.write("".join(f"{byte:02X}\n" for byte in data) or "00\n")


main()
