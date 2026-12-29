"""Turns the AlphaRoute routes into a guide file. Usage guide.py folder openroad.guide net_file cells.pkl out.guide"""
import sys, pickle; sys.path.insert(0, __file__.rsplit('/', 1)[0]); from sky import *


def boxes(u, g):
    """merge the cells of a net into runs along the layer direction"""
    r = collections.defaultdict(list); out = []
    for i in u:
        z, q = divmod(int(i), g.HW); y, x = divmod(q, g.W)
        r[(z, y) if DIR[z] == 0 else (z, x)].append(x if DIR[z] == 0 else y)
    for (z, k), v in sorted(r.items()):
        v.sort(); a = b = v[0]
        for t in v[1:] + [None]:
            if t == b + 1 and z: b = t; continue
            out.append((z, a, k, b, k) if DIR[z] == 0 else (z, k, a, k, b)); a = b = t
    return out


def linked(u, g):
    """every cell of the net reachable from the first one"""
    S = set(map(int, u)); q = [next(iter(S))]; s = {q[0]}
    while q:
        c = q.pop(); z = c // g.HW
        for d in ((1, -1) if DIR[z] == 0 else (g.W, -g.W)) + (g.HW, -g.HW):
            n = c + d
            if n in S and n not in s and not (abs(d) < g.HW and z == 0): s.add(n); q.append(n)
    return len(s) == len(S)


if __name__ == '__main__':
    d, gp, nf, cf, out = sys.argv[1:6]; g = Grid(d); G, raw = read_guide(gp, g); C = pickle.load(open(cf, 'rb'))
    sys.path.insert(0, os.environ['AR']); from utils import read_net
    import io, contextlib
    with contextlib.redirect_stderr(io.StringIO()): N = read_net(nf)
    opn = pinmiss = loc = 0
    with open(out, 'w') as f:
        for n in G:
            f.write(f'{n}\n(\n')
            if n in C:
                u = set(map(int, C[n])); pc = {(p[2][0][0] * g.H + p[2][0][2]) * g.W + p[2][0][1] for p in N[n]}
                pinmiss += len(pc - u); opn += not linked(u, g)
                loc += len(pc) == 1
                f.write('\n'.join(g.box(*b) for b in boxes(u, g)) + '\n')
            else: f.write(''.join(raw[n]))
            f.write(')\n')
    print(out, 'nets', len(G), 'from AlphaRoute', len(C), 'kept from OpenROAD', len(G) - len(C), 'open nets', opn, 'pin cells missing', pinmiss, 'one-GCell nets', loc)
