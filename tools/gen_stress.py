#!/usr/bin/env python3
"""gen_stress.py -- random programs built from templates that stress the
out-of-order memory and recovery logic (aliasing stores, store addresses that
arrive late, store data that arrives late, load addresses that arrive late,
slow ops holding the ROB head, wrong-path loads, short loops).

usage: python3 gen_stress.py out.hex [count] [seed]
Writes count programs of 256 words each, back to back.
"""
import random
import sys

OPS = {"ADD": 0, "SUB": 1, "AND": 2, "OR": 3, "XOR": 4, "NOT": 5, "CMP": 6, "LSL": 7, "LSR": 8,
       "ROR": 9, "ROL": 10, "INC": 11, "DEC": 12, "MUL": 13, "DIV": 14, "NOP": 15, "LDI": 16,
       "LD": 17, "ST": 18, "LDR": 19, "STR": 20, "JMP": 21, "BEQ": 22, "BNE": 23, "HLT": 24}
ADDRS = [0, 1, 2, 3, 0xFE, 0xFF]


def enc(op, rd=0, rs=0, imm=0):
    o = OPS[op]
    if op in ("LDI", "LD", "ST", "JMP", "BEQ", "BNE"):
        return (o << 11) | (rd << 9) | (imm & 0xFF)
    return (o << 11) | (rd << 9) | (rs << 7)


def program(rng):
    code = []
    regs = [0, 1, 2, 3]
    addr = lambda: rng.choice(ADDRS[:4] * 3 + ADDRS[4:])
    while len(code) < 240:
        a, b, c, d = rng.sample(regs, 4)
        t = rng.randrange(10)
        if t == 0:      # store address produced by a slow op, then a load to the same address
            x = addr()
            code += [("LDI", a, 0, x), ("LDI", b, 0, 1), (rng.choice(["MUL", "DIV"]), a, b, 0),
                     ("LDI", c, 0, rng.randrange(256)), ("STR", c, a, 0),
                     ("LDI", d, 0, x if rng.random() < 0.7 else addr()), ("LDR", b, d, 0)]
        elif t == 1:    # slow op at the ROB head, two stores to one address, then a load
            x = addr()
            code += [("LDI", b, 0, rng.randrange(1, 9)), ("DIV", a, b, 0),
                     ("LDI", c, 0, rng.randrange(256)), ("ST", c, 0, x),
                     ("LDI", c, 0, rng.randrange(256)), ("ST", c, 0, x if rng.random() < 0.8 else addr()),
                     ("LD", d, 0, x)]
        elif t == 2:    # store data from a slow op, load must wait for it
            x = addr()
            code += [("LDI", a, 0, rng.randrange(256)), ("LDI", b, 0, 3), ("MUL", a, b, 0),
                     ("ST", a, 0, x), ("LD", c, 0, x), ("ADD", c, a, 0)]
        elif t == 3:    # data-dependent forward branch with loads on both paths
            k = rng.randrange(1, 4)
            pc = len(code)
            code += [("LD", a, 0, addr()), ("LDI", b, 0, rng.randrange(4)), ("CMP", a, b, 0),
                     (rng.choice(["BEQ", "BNE"]), 0, 0, pc + 4 + k)]
            for _ in range(k):
                code.append(rng.choice([("LD", c, 0, addr()), ("ST", c, 0, addr()), ("INC", c, 0, 0),
                                        ("LDR", d, b, 0), ("MUL", c, b, 0)]))
        elif t == 4:    # short counted loop with a fused DEC + BNE
            n = rng.randrange(1, 5)
            code += [("LDI", a, 0, n)]
            top = len(code)
            code += [("LD", b, 0, addr()), ("INC", b, 0, 0), ("ST", b, 0, addr()), ("DEC", a, 0, 0),
                     ("BNE", 0, 0, top)]
        elif t == 5:    # loop whose exit depends on memory, slow op inside
            code += [("LDI", a, 0, rng.randrange(1, 4)), ("ST", a, 0, 3)]
            top = len(code)
            code += [("LDI", b, 0, 2), ("MUL", c, b, 0), ("LD", a, 0, 3), ("DEC", a, 0, 0),
                     ("ST", a, 0, 3), ("BNE", 0, 0, top)]
        elif t == 6:    # output port traffic
            code += [("LDI", a, 0, rng.randrange(256)), ("ST", a, 0, 0xFE), ("LD", b, 0, 0xFE),
                     ("LD", c, 0, 0xFF), ("STR", b, d, 0)]
        elif t == 8:    # store data from a slow op, then a load whose address arrives late (from memory)
            x, y = rng.sample([1, 2, 3], 2)
            code += [("LDI", c, 0, x), ("ST", c, 0, y), ("LDI", a, 0, rng.randrange(1, 256)),
                     ("LDI", b, 0, 3), ("MUL", a, b, 0), ("ST", a, 0, x), ("LD", d, 0, y), ("LDR", b, d, 0)]
        else:           # a few random instructions
            for _ in range(rng.randrange(1, 4)):
                op = rng.choice(list(OPS)[:15] + ["LDI", "LD", "ST", "LDR", "STR"])
                imm = addr() if op in ("LD", "ST") else rng.randrange(256)
                code.append((op, rng.randrange(4), rng.randrange(4), imm))
    code = code[:250] + [("HLT", 0, 0, 0)]
    words = [enc(*i) for i in code]
    return words + [OPS["NOP"] << 11] * (256 - len(words))


def main():
    out = sys.argv[1]
    n = int(sys.argv[2]) if len(sys.argv) > 2 else 400
    rng = random.Random(int(sys.argv[3]) if len(sys.argv) > 3 else 1)
    with open(out, "w") as f:
        for _ in range(n):
            f.write("\n".join(f"{w:04X}" for w in program(rng)) + "\n")


if __name__ == "__main__":
    main()
