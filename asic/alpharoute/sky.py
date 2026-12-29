"""Reads the files from OpenROAD and turns guide boxes into GCells"""
import collections, os, sys, numpy as np
LAY = ['li1', 'met1', 'met2', 'met3', 'met4', 'met5']
DIR = [1, 0, 1, 0, 1, 0]
TRK = [0, 20, 15, 10, 6, 2]          # full tracks of a GCell
INF = 1e9                             # slack of a pin with no timing path, in seconds
ORI = {'R0': (1, 0, 0, 1), 'R180': (-1, 0, 0, -1), 'MX': (1, 0, 0, -1), 'MY': (-1, 0, 0, 1),
       'R90': (0, -1, 1, 0), 'R270': (0, 1, -1, 0), 'MXR90': (0, 1, 1, 0), 'MYR90': (0, -1, -1, 0)}


def grid(d):
    X = Y = die = None; C = U = None
    for l in open(f'{d}/grid.txt'):
        t = l.split()
        if t[0] == 'X': X = list(map(int, t[1:]))
        elif t[0] == 'Y': Y = list(map(int, t[1:])); C = np.zeros((6, len(Y), len(X)), int); U = C.copy()
        elif t[0] == 'DIE': die = tuple(map(int, t[1:]))
        else:
            z, y = LAY.index(t[0]), int(t[1])
            for x, v in enumerate(t[2:]):
                a, b = map(int, v.split('/')); C[z, y, x] = a; U[z, y, x] = b - 65536 if b > 32767 else b
    return X, Y, die, C, U


class Grid:
    def __init__(s, d):
        s.X, s.Y, s.die, s.C, s.U = grid(d)
        s.W, s.H, s.g = len(s.X), len(s.Y), s.X[1] - s.X[0]
        s.HW = s.H * s.W

    def cell(s, x, y): return min(x // s.g, s.W - 1), min(y // s.g, s.H - 1)

    def box(s, z, x0, y0, x1, y1):
        hx = s.die[0] if x1 == s.W - 1 else (x1 + 1) * s.g
        hy = s.die[1] if y1 == s.H - 1 else (y1 + 1) * s.g
        return f'{x0 * s.g} {y0 * s.g} {hx} {hy} {LAY[z]}'


def read_guide(p, g):
    """net -> list of (z, x0, y0, x1, y1) in GCells, raw lines kept by name"""
    out, raw, it = {}, {}, iter(open(p))
    for l in it:
        n = l.rstrip('\n'); next(it); r = []; q = []
        for l in it:
            if l.strip() == ')': break
            q.append(l); t = l.split(); a, b = g.cell(int(t[0]), int(t[1])); c, d = g.cell(int(t[2]) - 1, int(t[3]) - 1)
            r.append((LAY.index(t[4]), a, b, c, d))
        out[n], raw[n] = r, q
    return out, raw


def edges_of(r):
    """planar edges (z, y, x) of a net from its guide boxes"""
    e = set()
    for z, a, b, c, d in r:
        if DIR[z] == 0: e.update((z, y, x) for y in range(b, d + 1) for x in range(a, c))
        else: e.update((z, y, x) for x in range(a, c + 1) for y in range(b, d))
    return e


def cells_of(r):
    return {(z, y, x) for z, a, b, c, d in r for y in range(b, d + 1) for x in range(a, c + 1)}


def wires(G, g):
    W = np.zeros((6, g.H, g.W), int)
    for r in G.values():
        for e in edges_of(r): W[e] += 1
    return W


def free_edges(g, G):
    """tracks left for wires on each edge after what OpenROAD blocks for rails"""
    red = g.U - wires(G, g); F = g.C - red
    return F, red


def pins(d):
    N, typ, cur = {}, {}, None
    for l in open(f'{d}/pins.txt'):
        t = l.rstrip('\n').split(' ')
        if t[0] == 'NET': cur = t[2]; N[cur] = []; typ[cur] = t[1]
        else:
            k, io, i, p, m, ox, oy, o = t[:8]; a, b, c, e = ORI[o]; ox, oy = int(ox), int(oy); s = []
            for q in t[8:]:
                if not q: continue
                ly, x0, y0, x1, y1 = q.split(':'); x0, y0, x1, y1 = map(int, (x0, y0, x1, y1))
                u = sorted((a * x0 + b * y0 + ox, a * x1 + b * y1 + ox)); v = sorted((c * x0 + e * y0 + oy, c * x1 + e * y1 + oy))
                s.append((ly, u[0], v[0], u[1], v[1]))
            N[cur].append((k, io, i, p, m, s))
    return N, typ


def slacks(d):
    S = {}
    f = lambda v: float('inf') if v in ('inf', 'INF', 'NA') else -float('inf') if v == '-inf' else float(v)
    for l in open(f'{d}/slack.txt'):
        n, a, b = l.rsplit(None, 2); S[n.replace('\\', '')] = min(f(a), f(b))
    return S
