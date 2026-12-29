"""Random RV32I program generator, reference model and result checker.

  python3 rv32_model.py gen SEED    writes program.hex. Odd seeds are made for interrupts
  python3 rv32_model.py check MAX   runs program.hex on the model, writes expected.txt and
                                    compares it with actual.txt from the CPU
  python3 rv32_model.py hazards     prints how often each hazard was tested

The model is written from the RISC-V spec and does not look at the RTL.

Interrupts: the model can't know when the CPU takes one. So the check looks at actual.txt
for that, and only decides whether it was allowed or had to happen.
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

def csr_op(f3, rd, adr, src):                # src: register or 5-bit constant
    return enc_i(0x73, f3, rd, src, adr)


# ---------------------------------------------------------------- CSRs
MCYCLE, MCYCLEH, MINSTRET, MINSTRETH = 0xB00, 0xB80, 0xB02, 0xB82

# Machine mode CSRs: address -> (bits that can be written, bits that are always 1)
CSRS = {0x300: (0x00000088, 0x00001800),     # mstatus: MPIE and MIE, MPP is always 3
        0x301: (0, 0x40001100),              # misa: RV32IM
        0x304: (0x00000888, 0),              # mie: external, timer, software
        0x305: (0xFFFFFFFC, 0),              # mtvec: direct mode only
        0x310: (0, 0),                       # mstatush
        0x340: (MASK, 0),                    # mscratch
        0x341: (0xFFFFFFFC, 0),              # mepc: a multiple of 4
        0x342: (MASK, 0),                    # mcause
        0x343: (MASK, 0),                    # mtval
        0x344: (0, 0)}                       # mip: shows the interrupt inputs, see Csrs.mip
CSRS.update({a: (0, 0) for a in range(0xF11, 0xF16)})          # ID registers
CSRS.update({base + n: (0, 0) for base in (0xB00, 0xB80, 0x320) for n in range(3, 32)})
COUNTERS = (MCYCLE, MCYCLEH, MINSTRET, MINSTRETH)
MSTATUS, MTVEC, MSCRATCH, MEPC, MCAUSE, MTVAL = 0x300, 0x305, 0x340, 0x341, 0x342, 0x343
MIE, MPIE = 1 << 3, 1 << 7                   # Bits of mstatus
ECALL, EBREAK, MRET, WFI = 0x00000073, 0x00100073, 0x30200073, 0x10500073
MIP, CSR_MIE = 0x344, 0x304
EXTERNAL, TIMER, SOFTWARE = 11, 7, 3         # Interrupts: bit in mip and mie, and mcause
IRQ_DEVICE = 0xFFC                           # Only for make_hex.py, see tb/testbench.sv

class Csrs:
    def __init__(self):
        self.value = dict.fromkeys(CSRS, 0)
        self.count = {MCYCLE: 0, MINSTRET: 0}   # 64 bits each
        self.mip = 0                            # Interrupt inputs

    def legal(self, f3, adr, src):
        write = f3 & 3 == 1 or src != 0
        return (adr in CSRS or adr in COUNTERS) and not (write and adr >> 10 == 3)

    def read(self, adr):
        if adr in COUNTERS:
            return self.count[adr & ~0x80] >> (32 if adr & 0x80 else 0) & MASK
        if adr == MIP:
            return self.mip
        mask, ones = CSRS[adr]
        return self.value[adr] & mask | ones

    def write(self, adr, value):
        if adr in COUNTERS:
            low = adr & ~0x80
            old = self.count[low]
            self.count[low] = (value << 32 | old & MASK if adr & 0x80 else old >> 32 << 32 | value)
        else:
            self.value[adr] = value

    def step(self, trap, written):
        """One instruction is finished. The model has no pipeline, so its mcycle is wrong.

        written: address of the CSR that it writes, or None.
        """
        self.count[MCYCLE] += 1
        # Not counted: an instruction that traps, or that writes one half of minstret
        self.count[MINSTRET] += not trap and written not in (MINSTRET, MINSTRETH)

    def trap(self, pc, cause, tval):
        """Save where and why. Return the address of the trap handler."""
        status = self.value[MSTATUS]
        self.value[MSTATUS] = MPIE if status & MIE else 0
        self.value[MEPC], self.value[MCAUSE], self.value[MTVAL] = pc, cause, tval
        return self.read(MTVEC)

    def irq(self, waiting):
        """The interrupt that must be taken: external, then software, then timer. Or None."""
        if self.value[MSTATUS] & MIE:
            for cause in (EXTERNAL, SOFTWARE, TIMER):
                if waiting & self.read(CSR_MIE) & 1 << cause:
                    return cause
        return None

    def mret(self):
        status = self.value[MSTATUS]
        self.value[MSTATUS] = MPIE | (MIE if status & MPIE else 0)
        return self.read(MEPC)


def trap_name(w):
    """Reason of a trap, from the instruction that caused it."""
    op, f3 = w & 127, w >> 12 & 7
    if w == ECALL: return "ecall"
    if w == EBREAK: return "ebreak"
    if op == 0x03 and f3 in (1, 2, 5): return "misaligned load"
    if op == 0x23 and f3 in (1, 2): return "misaligned store"
    if op == 0x6F or op == 0x67 and f3 == 0 or op == 0x63 and f3 not in (2, 3): return "misaligned jump"
    return "illegal instruction"


# ---------------------------------------------------------------- generator
def generate(seed):
    """Return a list of 32-bit instructions.

    The program is a list of blocks. Jumps only land on the first instruction of
    a later block, so every program is guaranteed to finish.

    The program starts with a trap handler. After an exception it saves the reason in
    registers and goes on with the instruction after the one that has caused the trap.
    After an interrupt it changes no register, because an interrupt can come anywhere,
    and goes back to the same instruction.

    Half of the source registers are results of the last three instructions, because
    that is where a pipeline can go wrong: it needs a result before it is stored.
    """
    rnd = random.Random(seed)
    irq = seed % 2 == 1
    recent = [1, 2, 3]                       # Last destination registers, newest first
    last_csr = 0x340

    def reg():                               # Source register
        if rnd.random() < 0.5:
            return rnd.choice([recent[0], recent[0], recent[1], recent[2]])
        return rnd.randrange(32)

    def dst():                               # Destination. Never overwrite x30 or x31
        rd = recent[0] if rnd.random() < 0.15 else 0 if rnd.random() < 0.05 else rnd.randrange(30)
        recent.insert(0, rd)
        del recent[3:]
        return rd

    exception = [csr_op(2, reg, adr, 0) for reg, adr in
                 rnd.sample([(26, MCAUSE), (27, MTVAL), (28, MSTATUS), (29, MEPC)], rnd.randrange(5))]
    exception += [csr_op(2, TMP, MEPC, 0), addi(TMP, TMP, 4), csr_op(1, 0, MEPC, TMP), enc_j(0, 8)]
    # Multiply or divide here too: an interrupt may have stopped another one in the middle
    interrupt = [enc_r(1, rnd.randrange(8), TMP, TMP, BASE)] * rnd.randrange(2) + [enc_s(2, BASE, TMP, 1020)]
    handler = [csr_op(1, TMP, MSCRATCH, TMP),            # Keep x30 in mscratch
               csr_op(2, TMP, MCAUSE, 0), enc_b(4, TMP, 0, 4 + 4 * len(exception))]  # Negative: interrupt
    handler += exception + interrupt + [csr_op(1, TMP, MSCRATCH, TMP), MRET]
    blocks = [[enc_j(0, 4 + 4 * len(handler))] + handler,
              [addi(1, 0, 4), csr_op(1, 0, MTVEC, 1)],
              [addi(BASE, 0, 1024)]]
    if irq:                                  # Enable all interrupts
        blocks.append([addi(1, 0, -1), csr_op(1, 0, CSR_MIE, 1), csr_op(6, 0, MSTATUS, 8)])
    for i in range(1, 30):                   # Random start values
        blocks.append([enc_u(0x37, i, rnd.getrandbits(20)), addi(i, i, rnd.getrandbits(12))])

    size = sum(map(len, blocks))
    while size < NUM_INSTR:
        kind = rnd.choice(["op", "op", "op", "mul", "mul", "mul", "div", "div", "opi", "opi", "load", "load", "load", "store",
                           "store", "branch", "branch", "jal", "jalr", "upper", "loop", "other",
                           "pointer", "pointer", "csr", "csr", "mret", "mtvec", "other", "after"]
                          + ["enable", "enable", "wfi"] * irq)
        skip = rnd.randrange(1, 9)           # Jump this many blocks forward
        odd = 2 if rnd.random() < 0.1 else 0  # Misaligned jump target, causes a trap
        far = rnd.randrange(300, 560) if rnd.random() < 0.05 else skip  # Long jump
        if kind == "op":
            f3 = rnd.randrange(8)
            f7 = rnd.choice([0, 0x20]) if f3 in (0, 5) else 0
            rs1, rs2 = reg(), reg()          # Before dst(), which changes recent
            blk = [enc_r(f7, f3, dst(), rs1, rs2)]
        elif kind in ("mul", "div"):         # Sometimes with one of the numbers at a limit
            blk, rs1, rs2 = [], reg(), reg()
            if rnd.random() < 0.3:
                rs2 = rnd.randrange(1, 30)
                blk = [rnd.choice([enc_u(0x37, rs2, 0x80000), addi(rs2, 0, rnd.choice([-1, 0, 1]))])]
                rs1, rs2 = rnd.choice([(rs1, rs2), (rs2, rs1), (rs2, rs2)])
            elif kind == "div" and rnd.random() < 0.1:   # -2^31 / -1
                rs1, rs2 = rnd.sample(range(1, 30), 2)
                blk = [enc_u(0x37, rs1, 0x80000), addi(rs2, 0, -1)]
            elif kind == "div" and rnd.random() < 0.6:   # A small divisor, or the quotient is mostly 0 or 1
                rs2 = rnd.randrange(1, 30)
                blk = [addi(rs2, 0, rnd.choice([rnd.getrandbits(12), rnd.randrange(-16, 16)]))]
            blk.append(enc_r(1, rnd.randrange(4) + 4 * (kind == "div"), dst(), rs1, rs2))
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
            imm = rnd.randrange(-span, span)
            if rnd.random() < 0.9:           # Else any address, which can cause a trap
                imm &= ~((1 << (f3 & 3)) - 1)
            blk = [enc_i(0x03, f3, dst(), BASE, imm) if kind == "load"
                   else enc_s(f3, BASE, reg(), imm)]
        elif kind == "branch":
            rs1 = reg()
            rs2 = rs1 if rnd.random() < 0.25 else reg()
            blk = [("branch", rnd.choice([0, 1, 4, 5, 6, 7]), rs1, rs2, far, odd)]
        elif kind == "jal":
            blk = [("jal", dst(), far, odd)]
        elif kind == "jalr":                 # Odd targets test that bit 0 is cleared
            blk = [enc_u(0x17, TMP, 0)]
            if rnd.random() < 0.5:           # The address was just loaded, as in a return
                at = rnd.randrange(-16, 16) * 4
                blk += [enc_s(2, BASE, TMP, at), addi(TMP, 0, 0), enc_i(0x03, 2, TMP, BASE, at)]
            blk.append(("jalr", dst(), skip, rnd.randrange(2) + odd, 4 * len(blk)))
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
        elif kind == "csr":                  # Never mcycle: the model can't know its value
            blk = []
            for _ in range(rnd.choice([1, 1, 2, 3])):
                r = rnd.random()
                if r < 0.5:                  # Often the same CSR again
                    adr = last_csr
                elif r < 0.9:
                    adr = rnd.choice([0x300, 0x304, 0x340, 0x341, 0x342, 0x343, MINSTRET, MINSTRETH])
                else:                        # Read-only, always 0, or it does not exist
                    adr = rnd.choice([0x301, 0x310, 0x344, 0xF11, 0xF14, 0xF15, 0xB03, 0xB9F, 0x323,
                                      0x33F, 0x302, 0x306, 0x320, 0x345, 0x3A0, 0x7C0, 0xB01, 0xB81,
                                      0xC00, 0xF10, 0xF16, rnd.choice(range(0xC00))])
                    if adr in (MCYCLE, MCYCLEH, MTVEC):
                        adr = 0x340
                last_csr = adr
                f3 = rnd.choice([1, 2, 3, 5, 6, 7])
                src = 0 if rnd.random() < 0.2 else rnd.randrange(32) if f3 & 4 else reg()
                blk.append(csr_op(f3, dst(), adr, src))
        elif kind == "mret":                 # Without a trap: a jump to mepc, the next block
            # Interrupts are off first, because the handler would change mepc
            blk = [csr_op(7, 0, MSTATUS, 8), enc_u(0x17, TMP, 0), addi(TMP, TMP, 20), csr_op(1, 0, MEPC, TMP), MRET,
                   rnd.choice([addi(dst(), 0, 1), enc_s(2, BASE, reg(), 0), csr_op(5, 0, MSCRATCH, 1)])]
        elif kind == "after":                # Thrown away after a jump, so it must do nothing
            blk = [("jal", dst(), 1, 0), rnd.choice([MRET, enc_r(1, rnd.randrange(8), dst(), reg(), reg()), ECALL, EBREAK, 0, csr_op(1, dst(), MSCRATCH, reg()),
                                                     csr_op(5, 0, MEPC, 4), enc_s(2, BASE, reg(), 0)])]
        elif kind == "mtvec":                # Any value, and back to the handler at once
            rd = rnd.randrange(1, 30)
            blk = [csr_op(7, 0, MSTATUS, 8), csr_op(1, rd, MTVEC, reg()), csr_op(1, dst(), MTVEC, rd)]
        elif kind == "enable":               # Interrupts on, after random writes to mstatus and mie
            rd = rnd.randrange(1, 30)
            blk = [addi(rd, 0, rnd.choice([-1, 0x088, 0x008, 0x080])), csr_op(rnd.choice([1, 2]), 0, CSR_MIE, rd),
                   csr_op(6, 0, MSTATUS, 8)]
        elif kind == "wfi":                  # With at least one interrupt enabled, or it waits forever
            rd = rnd.randrange(1, 30)
            blk = [addi(rd, 0, rnd.choice([-1, 0x088, 0x008])), csr_op(1, 0, CSR_MIE, rd),
                   csr_op(rnd.choice([6, 7]), 0, MSTATUS, 8), WFI]
        else:                                # fence, ecall, ebreak or an illegal instruction
            blk = [rnd.choice([0x0000000F, 0x0000100F, ECALL, EBREAK, ECALL, EBREAK, 0x105000F3, 0x000000F3, 0x00108073,
                               0x00000000, 0xFFFFFFFF, 0x00003003, 0x00002063,
                               enc_r(rnd.choice([2, 3, 5, 9, 17, 33, 65]), rnd.randrange(8), 1, 2, 3)])]  # Wrong funct7
        blocks.append(blk)
        size += len(blk)
    num = len(blocks)
    # The end: read every CSR once more, then jal x0, 0 jumps to itself
    blocks.append([csr_op(2, 1 + n, adr, 0) for n, adr in enumerate(
        a for a in sorted(CSRS) if 0x300 <= a < 0x320 or a >> 4 == 0x34)]
        + [csr_op(2, 20, MINSTRET, 0), csr_op(2, 21, MINSTRETH, 0), enc_j(0, 0)])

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
                    ins = enc_b(ins[1], ins[2], ins[3], target(b, ins[4]) - pc + ins[5])
                elif ins[0] == "jal":
                    ins = enc_j(ins[1], target(b, ins[2]) - pc + ins[3])
                else:                        # jalr: x30 holds the address of the block
                    ins = enc_i(0x67, 0, ins[1], TMP, target(b, ins[2]) - (pc - ins[4]) + ins[3])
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

def multiply(f3, a, b):
    """mul, mulh, mulhsu, mulhu. Python numbers have no size limit."""
    if f3 == 0: return a * b & MASK
    if f3 == 1: return signed(a) * signed(b) >> 32 & MASK
    if f3 == 2: return signed(a) * b >> 32 & MASK
    return a * b >> 32

def divide(f3, a, b):
    """div, divu, rem, remu. Python rounds down, but RISC-V rounds towards 0."""
    if f3 in (4, 6):
        a, b = signed(a), signed(b)
    if b == 0:                               # No trap, but fixed results
        return MASK if f3 < 6 else a & MASK
    quotient = abs(a) // abs(b)
    if (a < 0) != (b < 0):
        quotient = -quotient
    return (quotient if f3 < 6 else a - quotient * b) & MASK

def taken(f3, a, b):
    return {0: a == b, 1: a != b, 4: signed(a) < signed(b), 5: signed(a) >= signed(b),
            6: a < b, 7: a >= b}[f3]

def check_irq(csrs, w, seen):
    """What the CPU had to do with interrupts. Return its cause, None or "wfi must wait".

    seen: what the CPU did, and which inputs were 1 at some time (ever) and all the time
    (always) in the last clock cycles before the instruction finished.
    """
    if w == WFI:
        return None if seen["ever"] & csrs.read(CSR_MIE) else "wfi must wait"
    cause = seen["irq"]
    if cause is not None and csrs.irq(seen["ever"] & 1 << cause) == cause \
            and csrs.irq(seen["always"] | 1 << cause) == cause:
        return cause
    return csrs.irq(seen["always"])

def run(prog, max_cycles, actual=None):
    """Execute the program. Return one trace line per instruction, and the final state.

    actual: for every instruction what the CPU did with interrupts, see check_irq. Without
    it, a store to IRQ_DEVICE raises interrupts, as in tb/testbench.sv, but its delay
    counts instructions.
    """
    x, mem, pc, trace, csrs = [0] * 32, bytearray(MEM_BYTES), 0, [], Csrs()
    lines = delay = 0                                      # Interrupts of IRQ_DEVICE
    for n in range(max_cycles):
        w = prog[pc // 4]
        if actual is None:
            delay = 1 if w == WFI and delay else delay
            csrs.mip = lines if delay == 1 else csrs.mip
            delay -= delay > 0
            seen = {"ever": csrs.mip, "always": csrs.mip, "irq": None}
            irq = csrs.irq(csrs.mip) if w != WFI else None
        else:
            seen = actual[n] if n < len(actual) else {"ever": 0, "always": 0, "irq": None, "value": 0}
            irq = check_irq(csrs, w, seen)
            # mip: the value that the CPU has read, if it is possible
            csrs.mip = seen["value"] if seen["value"] & ~seen["ever"] == 0 == ~seen["value"] & seen["always"] else seen["always"]
        op, rd, f3, f7 = w & 127, w >> 7 & 31, w >> 12 & 7, w >> 25
        a, b = x[w >> 15 & 31], x[w >> 20 & 31]
        imm_i, nxt = signed(w >> 20, 12), (pc + 4) & MASK
        result = store = csr_new = None
        trap = None                                        # (cause, tval)
        if irq is not None:                                # The instruction is not executed
            trap = (1 << 31 | irq, 0) if irq != "wfi must wait" else (0, 0)
        elif op == 0x33 and (f7 == 0 or (f7 == 0x20 and f3 in (0, 5))):
            result = alu(f3, a, b, f7 == 0x20)
        elif op == 0x33 and f7 == 1:
            result = multiply(f3, a, b) if f3 < 4 else divide(f3, a, b)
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
            if adr % size:
                trap = (4, adr)
            else:
                val = int.from_bytes(mem[adr:adr + size], "little")
                result = val if f3 & 4 else signed(val, 8 * size) & MASK
        elif op == 0x23 and f3 < 3:                        # stores
            adr, size = (a + signed(f7 << 5 | rd, 12)) & MASK, 1 << f3
            if adr % size:
                trap = (6, adr)
            else:
                mem[adr:adr + size] = (b & ((1 << 8 * size) - 1)).to_bytes(size, "little")
                store = (adr, b)
        elif op == 0x73 and f3 & 3 and csrs.legal(f3, w >> 20, w >> 15 & 31):  # CSR instructions
            src = w >> 15 & 31
            operand = src if f3 & 4 else a
            result = csrs.read(w >> 20)
            if f3 & 3 == 1:
                csr_new = operand
            elif src != 0:
                csr_new = result | operand if f3 & 3 == 2 else result & ~operand
        elif op == 0x0F and f3 < 2:                        # fence, fence.i
            pass
        elif w in (ECALL, EBREAK):
            trap = (11 if w == ECALL else 3, 0)
        elif w == MRET:
            nxt = csrs.mret()
        elif w == WFI:
            pass
        else:                                              # Illegal instruction
            trap = (2, 0)
        if nxt & 3 and trap is None:                       # Misaligned jump target
            trap = (0, nxt)
        if trap:                                           # The instruction changes nothing
            result, nxt = None, csrs.trap(pc, *trap)
        we = result is not None
        if actual is None and store and store[0] == IRQ_DEVICE:
            lines = sum(1 << cause for bit, cause in enumerate((SOFTWARE, TIMER, EXTERNAL)) if store[1] >> bit & 1)
            delay = (store[1] >> 8 & 255) + 1
        trace.append("%08x %08x %d %2d %08x %d %08x %08x %d %d %2d %03x %03x" % (
            pc, w, we, rd if we else 0, result if we else 0,
            store is not None, *(store or (0, 0)), trap is not None,
            irq is not None, trap[0] & 15 if trap else 0, seen["ever"], seen["always"]))
        if we and rd:
            x[rd] = result
        csrs.step(trap, w >> 20 if csr_new is not None else None)
        if csr_new is not None:
            csrs.write(w >> 20, csr_new)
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
           "taken branch or jump", "CSR written, then read at once",
           "old CSR value used at once", "new value for a CSR used at once",
           "load, used at once as jump address", "product used at once",
           "new value multiplied at once", "loaded value multiplied at once",
           "quotient or remainder used at once", "new value divided at once", "loaded value divided at once",
           "division by 0", "division -2^31 / -1"]
TRAPS = ["illegal instruction", "ecall", "ebreak", "misaligned load", "misaligned store", "misaligned jump",
         "external interrupt", "timer interrupt", "software interrupt", "interrupt instead of a multiplication",
         "interrupt instead of a division"]

def count_hazards(trace):
    """Count the cases in which a pipeline needs a result before it is stored.

    Only cases that can show a bug count: the old value of the register must be
    different from the result.
    """
    count, x = [0] * (len(HAZARDS) + len(TRAPS)), [0] * 32
    last = []                                # (rd, opcode, value, value is new), newest first
    csr_before = None                        # CSR written by the instruction before
    for n, line in enumerate(trace):
        f = line.split()
        w, op = int(f[1], 16), int(f[1], 16) & 127
        muldiv = None if op != 0x33 or w >> 25 != 1 else "div" if w >> 14 & 1 else "mul"
        rs1 = w >> 15 & 31 if op in (0x33, 0x13, 0x03, 0x23, 0x63, 0x67) or op == 0x73 and w >> 12 & 7 in (1, 2, 3) else None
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
                count[4 if op == 0x63 else 14 if op == 0x67 else 6 if op in (0x03, 0x23) and not is_rs2
                      else 5 if op == 0x23 else 3] += 1
            count[9] += ahead[0] == 0 and last[0][1] in (0x6F, 0x67)
            count[12] += ahead[0] == 0 and last[0][1] == 0x73
            count[13] += ahead[0] == 0 and op == 0x73
            count[15] += ahead[0] == 0 and last[0][1] == "mul"
            count[18] += ahead[0] == 0 and last[0][1] == "div"
            if muldiv and ahead[0] == 0:
                count[16 if muldiv == "mul" else 19] += 1
                count[17 if muldiv == "mul" else 20] += last[0][1] == 0x03
        if f[8] == "1":
            name = trap_name(w)
            if f[9] == "1":
                name = {"11": "external", "7": "timer"}.get(f[10], "software") + " interrupt"
            count[len(HAZARDS) + TRAPS.index(name)] += 1
            count[-2] += f[9] == "1" and muldiv == "mul"
            count[-1] += f[9] == "1" and muldiv == "div"
        elif muldiv == "div":
            count[21] += x[rs2] == 0
            count[22] += w >> 12 & 1 == 0 and x[rs1] == 1 << 31 and x[rs2] == MASK
        if n + 1 < len(trace):
            count[10] += int(trace[n + 1].split()[0], 16) != int(f[0], 16) + 4
        is_csr = op == 0x73 and f[8] == "0"
        count[11] += is_csr and csr_before == w >> 20
        csr_before = w >> 20 if is_csr and (w >> 12 & 3 == 1 or w >> 15 & 31) else None
        rd, value = int(f[3]) if f[2] == "1" else None, int(f[4], 16)
        last.insert(0, (rd, muldiv or op, value, rd is not None and x[rd] != value))
        del last[3:]
        if rd:
            x[rd] = value
    return count

def print_hazards():
    rows = [list(map(int, l.split())) for l in open("hazards.txt")]
    print("How often each pipeline hazard and trap was tested:")
    for name, n in zip(HAZARDS + ["trap: " + t for t in TRAPS], map(sum, zip(*rows))):
        print("  %-43s %6d%s" % (name, n, "" if n else "  <-- not tested"))


# ---------------------------------------------------------------- checker
FIELDS = ["pc", "instr", "reg_write", "rd", "wb_data", "mem_write", "mem_addr", "store_data", "trap",
          "interrupt", "cause", "irq_ever", "irq_always"]

def check(max_cycles):
    act = open("actual.txt").read().splitlines()
    seen = []
    for f in map(str.split, act):
        if len(f) == len(FIELDS):
            seen.append({"irq": int(f[10]) if f[9] == "1" else None, "value": int(f[4], 16) if "x" not in f[4] else 0,
                         "ever": int(f[11], 16), "always": int(f[12], 16)})
    program = [int(line, 16) for line in open("program.hex")]
    trace, state = run(program, max_cycles, seen)
    exp = trace + state
    open("expected.txt", "w").write("\n".join(exp) + "\n")
    open("hazards.txt", "a").write(" ".join(map(str, count_hazards(trace))) + "\n")
    if exp == act:
        print(len(trace))
        return 0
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


if __name__ == "__main__":
    if sys.argv[1] == "gen":
        program = generate(int(sys.argv[2]))
        open("program.hex", "w").write("\n".join("%08x" % i for i in program) + "\n")
    elif sys.argv[1] == "hazards":
        print_hazards()
    else:
        sys.exit(check(int(sys.argv[2])))
