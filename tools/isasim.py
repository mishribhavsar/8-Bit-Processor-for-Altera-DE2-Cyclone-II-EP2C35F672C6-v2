#!/usr/bin/env python3
"""isasim.py -- instruction-level simulator of the ISA (same semantics as tb/ref_cpu.vh).

usage: python3 isasim.py program.hex [input] [--trace] [--dump lo hi]
Prints the output port, registers, instruction count and branch statistics.
"""
import sys


def alu(op, a, b):
    cf = of = af = 0
    if op in (0x0, 0xB):
        if op == 0xB:
            b = 1
        t = a + b
        r = t & 0xFF
        cf = t > 255
        s = sx(a) + sx(b)
        of = not -128 <= s <= 127
        af = (a & 15) + (b & 15) > 15
    elif op in (0x1, 0x6, 0xC):
        if op == 0xC:
            b = 1
        r = (a - b) & 0xFF
        cf = a < b
        s = sx(a) - sx(b)
        of = not -128 <= s <= 127
        af = (a & 15) < (b & 15)
    elif op == 0x2:
        r = a & b
    elif op == 0x3:
        r = a | b
    elif op == 0x4:
        r = a ^ b
    elif op == 0x5:
        r = ~a & 0xFF
    elif op == 0x7:
        r = (a << 1) & 0xFF
        cf = a >= 128
        of = (a >= 128) != (r >= 128)
    elif op == 0x8:
        r = a >> 1
        cf = a & 1
        of = a >= 128
    elif op == 0x9:
        r = (a >> 1) | ((a & 1) << 7)
        cf = a & 1
    elif op == 0xA:
        r = ((a << 1) & 0xFF) | (a >> 7)
        cf = a >= 128
    elif op == 0xD:
        t = a * b
        r = t & 0xFF
        cf = of = t > 255
    elif op == 0xE:
        if b == 0:
            r, of = 0, 1
        else:
            r = a // b
    else:
        r = 0
    zf = r == 0
    pf = bin(r).count("1") % 2 == 0
    flags = int(zf) | int(pf) << 1 | int(cf) << 2 | int(of) << 3 | int(af) << 4
    return r, flags


def sx(v):
    return v - 256 if v > 127 else v


def run(rom, io_in=0, trace=False, limit=100000):
    r = [0] * 4
    mem = [0] * 256
    pc = flags = out = 0
    n = br = taken = 0
    mix = {"alu": 0, "md": 0, "ld": 0, "st": 0, "br": 0, "jmp": 0, "other": 0}
    while n < limit:
        ir = rom[pc]
        op, d, s, imm = ir >> 11, (ir >> 9) & 3, (ir >> 7) & 3, ir & 0xFF
        if trace:
            print(f"{n:5d} pc={pc:02X} {ir:04X} R={r[0]:02X} {r[1]:02X} {r[2]:02X} {r[3]:02X} ZF={flags & 1}")
        if op == 0x18:
            break
        n += 1
        npc = (pc + 1) & 0xFF
        if op <= 0x0E:
            res, flags = alu(op, r[d], r[s])
            if op != 0x06:
                r[d] = res
            mix["md" if op in (0xD, 0xE) else "alu"] += 1
        elif op == 0x10:
            r[d] = imm
            mix["other"] += 1
        elif op in (0x11, 0x13):
            a = imm if op == 0x11 else r[s]
            r[d] = io_in if a == 0xFF else out if a == 0xFE else mem[a]
            mix["ld"] += 1
        elif op in (0x12, 0x14):
            a = imm if op == 0x12 else r[s]
            if a == 0xFE:
                out = r[d]
            elif a != 0xFF:
                mem[a] = r[d]
            mix["st"] += 1
        elif op == 0x15:
            npc = imm
            mix["jmp"] += 1
        elif op in (0x16, 0x17):
            t = (flags & 1) == (op == 0x16)
            br += 1
            taken += t
            if t:
                npc = imm
            mix["br"] += 1
        else:
            mix["other"] += 1
        pc = npc
    return dict(out=out, regs=r, flags=flags, mem=mem, instr=n, branches=br, taken=taken, mix=mix,
                halted=n < limit)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not args:
        sys.exit(__doc__)
    rom = [int(l, 16) for l in open(args[0]) if l.strip()]
    rom += [0x0F << 11] * (256 - len(rom))
    io_in = int(args[1], 0) if len(args) > 1 else 0
    res = run(rom, io_in, "--trace" in sys.argv)
    print(f"out={res['out']:02X} regs={' '.join(f'{x:02X}' for x in res['regs'])} "
          f"instr={res['instr']} branches={res['branches']} taken={res['taken']} halted={res['halted']}")
    print("mix:", res["mix"])
    if "--dump" in sys.argv:
        i = sys.argv.index("--dump")
        lo, hi = int(sys.argv[i + 1], 0), int(sys.argv[i + 2], 0)
        print(" ".join(f"{x:02X}" for x in res["mem"][lo:hi]))


if __name__ == "__main__":
    main()
