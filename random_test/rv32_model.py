"""Random RV32I program generator, reference model and result checker.

  python3 rv32_model.py gen SEED MAX_CYCLES   writes program.hex and expected.txt
  python3 rv32_model.py check                 compares expected.txt with actual.txt
  python3 rv32_model.py hazards               prints how often each hazard was tested

The model is written from the RISC-V spec and does not look at the RTL.
"""
import random
import sys

MASK = 0xFFFFFFFF
NUM_INSTR = 900      # Program length (rv32_imem holds 1024)
MEM_BYTES = 4096     # Data memory size, same as rv32_dmem
TMP, BASE = 30, 31   # x30: loops and jalr. x31: load/store base address


def signed(value, bits=32):
    value &= (1 << bits) - 1
    return value - (1 << bits) if value >> (bits - 1) else value


# ---------------------------------------------------------------- encoders
def enc_r(f7, f3, rd, rs1, rs2):
    return f7 << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | rd << 7 | 0x33

def enc_i(op, f3, rd, rs1, imm):
    return (imm & 0xFFF) << 20 | rs1 << 15 | f3 << 12 | rd << 7 | op

def enc_s(f3, rs1, rs2, imm):
    imm &= 0xFFF
    return (imm >> 5) << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | (imm & 31) << 7 | 0x23

def enc_b(f3, rs1, rs2, imm):
    imm &= 0x1FFF
    return ((imm >> 12) << 31 | (imm >> 5 & 63) << 25 | rs2 << 20 | rs1 << 15 | f3 << 12
            | (imm >> 1 & 15) << 8 | (imm >> 11 & 1) << 7 | 0x63)

def enc_u(op, rd, imm20):
    return imm20 << 12 | rd << 7 | op

def enc_j(rd, imm):
    imm &= 0x1FFFFF
    return ((imm >> 20) << 31 | (imm >> 1 & 0x3FF) << 21 | (imm >> 11 & 1) << 20
            | (imm >> 12 & 0xFF) << 12 | rd << 7 | 0x6F)

def addi(rd, rs1, imm):
    return enc_i(0x13, 0, rd, rs1, imm)


# ---------------------------------------------------------------- generator
def generate(seed):
    """Return a list of 32-bit instructions.

    The program is a list of blocks. Jumps only land on the first instruction of
    a later block, so every program is guaranteed to finish.

    Half of the source registers are results of the last three instructions, because
    that is where a pipeline can go wrong: it needs a result before it is stored.
    """
    rnd = random.Random(seed)
    recent = [1, 2, 3]                       # Last destination registers, newest first

    def reg():                               # Source register
        if rnd.random() < 0.5:
            return rnd.choice([recent[0], recent[0], recent[1], recent[2]])
        return rnd.randrange(32)

    def dst():                               # Destination. Never overwrite x30 or x31
        rd = recent[0] if rnd.random() < 0.15 else 0 if rnd.random() < 0.05 else rnd.randrange(30)
        recent.insert(0, rd)
        del recent[3:]
        return rd

    blocks = [[addi(BASE, 0, 1024)]]
    for i in range(1, 30):                   # Random start values
        blocks.append([enc_u(0x37, i, rnd.getrandbits(20)), addi(i, i, rnd.getrandbits(12))])

    size = sum(map(len, blocks))
    while size < NUM_INSTR:
        kind = rnd.choice(["op", "op", "op", "opi", "opi", "load", "load", "load", "store",
                           "store", "branch", "branch", "jal", "jalr", "upper", "loop", "other",
                           "pointer", "pointer"])
        skip = rnd.randrange(1, 9)           # Jump this many blocks forward
        far = rnd.randrange(300, 560) if rnd.random() < 0.05 else skip  # Long jump
        if kind == "op":
            f3 = rnd.randrange(8)
            f7 = rnd.choice([0, 0x20]) if f3 in (0, 5) else 0
            rs1, rs2 = reg(), reg()          # Before dst(), which changes recent
            blk = [enc_r(f7, f3, dst(), rs1, rs2)]
        elif kind == "opi":
            f3, imm = rnd.randrange(8), rnd.getrandbits(12)
            if f3 == 1:
                imm &= 31
            if f3 == 5:
                imm = imm & 31 | rnd.choice([0, 0x400])
            rs1 = reg()
            blk = [enc_i(0x13, f3, dst(), rs1, imm)]
        elif kind in ("load", "store"):
            f3 = rnd.choice([0, 1, 2, 4, 5] if kind == "load" else [0, 1, 2])
            # Mostly near x31, so that loads often read what was stored before
            span = 1024 if rnd.random() < 0.2 else 32
            imm = rnd.randrange(-span, span) & ~((1 << (f3 & 3)) - 1)  # Aligned
            blk = [enc_i(0x03, f3, dst(), BASE, imm) if kind == "load"
                   else enc_s(f3, BASE, reg(), imm)]
        elif kind == "branch":
            rs1 = reg()
            rs2 = rs1 if rnd.random() < 0.25 else reg()
            blk = [("branch", rnd.choice([0, 1, 4, 5, 6, 7]), rs1, rs2, far)]
        elif kind == "jal":
            blk = [("jal", dst(), far)]
        elif kind == "jalr":                 # Odd targets test that bit 0 is cleared
            blk = [enc_u(0x17, TMP, 0), ("jalr", dst(), skip, rnd.randrange(2))]
        elif kind == "upper":
            blk = [enc_u(rnd.choice([0x37, 0x17]), dst(), rnd.getrandbits(20))]
        elif kind == "loop":                 # Runs 2 to 5 times, branches backward
            rs1, rs2 = reg(), reg()
            rd = dst()
            blk = [addi(TMP, 0, rnd.randrange(2, 6)),
                   enc_r(0, rnd.randrange(8), rd, rs1, rs2),
                   addi(TMP, TMP, -1), enc_b(1, TMP, 0, -8)]
        elif kind == "pointer":              # An address that was just calculated or loaded
            ptr, val, old = rnd.sample(range(1, 30), 3)
            adr, at = rnd.randrange(64, 1024) & ~3, rnd.randrange(-16, 16) * 4
            f3 = rnd.choice([0, 1, 2])
            off = rnd.randrange(-32, 32) & ~((1 << f3) - 1)
            blk = [enc_i(0x13, 0, ptr, 0, adr)]
            if rnd.random() < 0.7:           # Store the address and load it back
                blk += [enc_s(2, BASE, ptr, at), enc_i(0x03, 2, old, BASE, at)]
                ptr = old                    # Another register: its old value is a wrong address
            blk += [enc_i(0x03, f3, val, ptr, off) if rnd.random() < 0.5
                    else enc_s(f3, ptr, reg(), off)]
            recent[:] = [val, ptr, recent[0]]
        else:                                # fence, or an illegal instruction
            blk = [rnd.choice([0x0000000F, 0x0000100F, 0x00000073, 0x00100073,
                               0x02208133, 0x00000000, 0xFFFFFFFF, 0x00003003, 0x00002063])]
        blocks.append(blk)
        size += len(blk)
    num = len(blocks)
    blocks.append([enc_j(0, 0)])             # The end: jal x0, 0 jumps to itself

    start, pos = [], 0
    for blk in blocks:
        start.append(pos * 4)
        pos += len(blk)
    prog = []
    target = lambda b, n: start[min(b + n, num)]
    for b, blk in enumerate(blocks):
        for ins in blk:
            pc = len(prog) * 4
            if isinstance(ins, tuple):
                if ins[0] == "branch":
                    ins = enc_b(ins[1], ins[2], ins[3], target(b, ins[4]) - pc)
                elif ins[0] == "jal":
                    ins = enc_j(ins[1], target(b, ins[2]) - pc)
                else:                        # jalr: x30 holds pc - 4
                    ins = enc_i(0x67, 0, ins[1], TMP, target(b, ins[2]) - (pc - 4) + ins[3])
            prog.append(ins)
    return prog


# ---------------------------------------------------------------- model
def alu(f3, a, b, alt):
    sh = b & 31
    if f3 == 0: return (a - b if alt else a + b) & MASK
    if f3 == 1: return (a << sh) & MASK
    if f3 == 2: return int(signed(a) < signed(b))
    if f3 == 3: return int(a < b)
    if f3 == 4: return a ^ b
    if f3 == 5: return (signed(a) >> sh if alt else a >> sh) & MASK
    if f3 == 6: return a | b
    return a & b

def taken(f3, a, b):
    return {0: a == b, 1: a != b, 4: signed(a) < signed(b), 5: signed(a) >= signed(b),
            6: a < b, 7: a >= b}[f3]

def run(prog, max_cycles):
    """Execute the program. Return one trace line per instruction, and the final state."""
    x, mem, pc, trace = [0] * 32, bytearray(MEM_BYTES), 0, []
    for _ in range(max_cycles):
        w = prog[pc // 4]
        op, rd, f3, f7 = w & 127, w >> 7 & 31, w >> 12 & 7, w >> 25
        a, b = x[w >> 15 & 31], x[w >> 20 & 31]
        imm_i, nxt = signed(w >> 20, 12), (pc + 4) & MASK
        result = store = None
        illegal = 0
        if op == 0x33 and (f7 == 0 or (f7 == 0x20 and f3 in (0, 5))):
            result = alu(f3, a, b, f7 == 0x20)
        elif op == 0x13 and (f3 not in (1, 5) or f7 == 0 or (f7 == 0x20 and f3 == 5)):
            result = alu(f3, a, imm_i & MASK, f3 == 5 and f7 == 0x20)
        elif op == 0x37:                                   # lui
            result = w & 0xFFFFF000
        elif op == 0x17:                                   # auipc
            result = (pc + (w & 0xFFFFF000)) & MASK
        elif op == 0x6F:                                   # jal
            off = (w >> 31) << 20 | (w >> 12 & 255) << 12 | (w >> 20 & 1) << 11 | (w >> 21 & 1023) << 1
            result, nxt = nxt, (pc + signed(off, 21)) & MASK
        elif op == 0x67 and f3 == 0:                       # jalr
            result, nxt = nxt, (a + imm_i) & MASK & ~1
        elif op == 0x63 and f3 not in (2, 3):              # branches
            off = (w >> 31) << 12 | (w >> 7 & 1) << 11 | (w >> 25 & 63) << 5 | (w >> 8 & 15) << 1
            if taken(f3, a, b):
                nxt = (pc + signed(off, 13)) & MASK
        elif op == 0x03 and f3 in (0, 1, 2, 4, 5):         # loads
            adr, size = (a + imm_i) & MASK, 1 << (f3 & 3)
            val = int.from_bytes(mem[adr:adr + size], "little")
            result = val if f3 & 4 else signed(val, 8 * size) & MASK
        elif op == 0x23 and f3 < 3:                        # stores
            adr, size = (a + signed(f7 << 5 | rd, 12)) & MASK, 1 << f3
            mem[adr:adr + size] = (b & ((1 << 8 * size) - 1)).to_bytes(size, "little")
            store = (adr, b)
        elif op == 0x0F and f3 < 2:                        # fence, fence.i
            pass
        else:
            illegal = 1
        we = result is not None
        trace.append("%08x %08x %d %2d %08x %d %08x %08x %d" % (
            pc, w, we, rd if we else 0, result if we else 0,
            store is not None, *(store or (0, 0)), illegal))
        if we and rd:
            x[rd] = result
        if nxt == pc:                                      # jal x0, 0: finished
            break
        pc = nxt
    state = ["x%d %08x" % (i, v) for i, v in enumerate(x)]
    state += ["mem %08x %s" % (i, mem[i:i + 4][::-1].hex()) for i in range(0, MEM_BYTES, 4)]
    return trace, state


# ---------------------------------------------------------------- hazards
HAZARDS = ["result used 1 instruction later", "result used 2 instructions later",
           "result used 3 instructions later", "load, used at once by the ALU",
           "load, used at once by a branch", "load, used at once as store value",
           "load, used at once as address", "written twice, then read (newest wins)",
           "x0 written, then read (must be 0)", "return address used at once",
           "taken branch or jump"]

def count_hazards(trace):
    """Count the cases in which a pipeline needs a result before it is stored.

    Only cases that can show a bug count: the old value of the register must be
    different from the result.
    """
    count, x = [0] * len(HAZARDS), [0] * 32
    last = []                                # (rd, opcode, value, value is new), newest first
    for n, line in enumerate(trace):
        f = line.split()
        w, op = int(f[1], 16), int(f[1], 16) & 127
        rs1 = w >> 15 & 31 if op in (0x33, 0x13, 0x03, 0x23, 0x63, 0x67) else None
        rs2 = w >> 20 & 31 if op in (0x33, 0x23, 0x63) else None
        for is_rs2, reg in enumerate((rs1, rs2)):
            ahead = [k for k, old in enumerate(last) if old[0] == reg]
            if reg is None or f[8] == "1" or not ahead:
                continue
            if reg == 0:
                count[8] += any(last[k][2] != 0 for k in ahead)
                continue
            if not last[ahead[0]][3]:
                continue
            count[ahead[0]] += 1
            count[7] += len(ahead) > 1 and last[ahead[0]][2] != last[ahead[1]][2]
            if ahead[0] == 0 and last[0][1] == 0x03:
                count[4 if op == 0x63 else 6 if op in (0x03, 0x23) and not is_rs2
                      else 5 if op == 0x23 else 3] += 1
            count[9] += ahead[0] == 0 and last[0][1] in (0x6F, 0x67)
        if n + 1 < len(trace):
            count[10] += int(trace[n + 1].split()[0], 16) != int(f[0], 16) + 4
        rd, value = int(f[3]) if f[2] == "1" else None, int(f[4], 16)
        last.insert(0, (rd, op, value, rd is not None and x[rd] != value))
        del last[3:]
        if rd:
            x[rd] = value
    return count

def print_hazards():
    rows = [list(map(int, l.split())) for l in open("hazards.txt")]
    print("How often each pipeline hazard was tested:")
    for name, n in zip(HAZARDS, map(sum, zip(*rows))):
        print("  %-40s %6d%s" % (name, n, "" if n else "  <-- not tested"))


# ---------------------------------------------------------------- checker
FIELDS = ["pc", "instr", "reg_write", "rd", "wb_data", "mem_write", "mem_addr", "store_data", "illegal"]

def check():
    exp, act = (open(f).read().splitlines() for f in ("expected.txt", "actual.txt"))
    for n, (e, a) in enumerate(zip(exp, act)):
        if e != a:
            print("  First difference at line %d of expected.txt" % (n + 1))
            if len(e.split()) == len(a.split()) == len(FIELDS):
                for name, ev, av in zip(FIELDS, e.split(), a.split()):
                    print("    %-10s expected %-8s  actual %-8s%s" % (name, ev, av, "  <--" if ev != av else ""))
            else:
                print("    expected: %s\n    actual  : %s" % (e, a))
            return 1
    if len(exp) != len(act):
        print("  Different lengths: expected %d lines, actual %d lines" % (len(exp), len(act)))
        return 1
    return 0


if __name__ == "__main__":
    if sys.argv[1] == "gen":
        program = generate(int(sys.argv[2]))
        trace, state = run(program, int(sys.argv[3]))
        open("program.hex", "w").write("\n".join("%08x" % i for i in program) + "\n")
        open("expected.txt", "w").write("\n".join(trace + state) + "\n")
        open("hazards.txt", "a").write(" ".join(map(str, count_hazards(trace))) + "\n")
        print(len(trace))
    elif sys.argv[1] == "hazards":
        print_hazards()
    else:
        sys.exit(check())
