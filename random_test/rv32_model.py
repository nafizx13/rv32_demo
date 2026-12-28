"""Random RV32I program generator, reference model and result checker.

  python3 rv32_model.py gen SEED MAX_CYCLES   writes program.hex and expected.txt
  python3 rv32_model.py check                 compares expected.txt with actual.txt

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
    """
    rnd = random.Random(seed)
    reg = lambda: rnd.randrange(32)
    dst = lambda: rnd.randrange(30)          # Never overwrite x30 or x31
    blocks = [[addi(BASE, 0, 1024)]]
    for i in range(1, 30):                   # Random start values
        blocks.append([enc_u(0x37, i, rnd.getrandbits(20)), addi(i, i, rnd.getrandbits(12))])

    size = sum(map(len, blocks))
    while size < NUM_INSTR:
        kind = rnd.choice(["op", "op", "op", "opi", "opi", "load", "store",
                           "branch", "jal", "jalr", "upper", "loop", "other"])
        skip = rnd.randrange(1, 9)           # Jump this many blocks forward
        far = rnd.randrange(300, 560) if rnd.random() < 0.05 else skip  # Long jump
        if kind == "op":
            f3 = rnd.randrange(8)
            f7 = rnd.choice([0, 0x20]) if f3 in (0, 5) else 0
            blk = [enc_r(f7, f3, dst(), reg(), reg())]
        elif kind == "opi":
            f3, imm = rnd.randrange(8), rnd.getrandbits(12)
            if f3 == 1:
                imm &= 31
            if f3 == 5:
                imm = imm & 31 | rnd.choice([0, 0x400])
            blk = [enc_i(0x13, f3, dst(), reg(), imm)]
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
            blk = [addi(TMP, 0, rnd.randrange(2, 6)),
                   enc_r(0, rnd.randrange(8), dst(), reg(), reg()),
                   addi(TMP, TMP, -1), enc_b(1, TMP, 0, -8)]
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
        print(len(trace))
    else:
        sys.exit(check())
