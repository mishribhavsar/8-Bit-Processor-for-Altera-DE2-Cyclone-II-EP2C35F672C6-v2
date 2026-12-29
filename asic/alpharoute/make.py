"""Writes the .cap and .net files for AlphaRoute. Usage make.py folder route.guide outdir name"""
import sys; sys.path.insert(0, __file__.rsplit('/', 1)[0]); from sky import *
d, gp, o, nm = sys.argv[1:5]; NL = int(os.environ.get('NL', 6)); g = Grid(d); G, raw = read_guide(gp, g); F, red = free_edges(g, G); N, typ = pins(d); S = slacks(d)
C = np.zeros((6, g.H, g.W), int); C[0] = 1000          # li1 holds pins only, so it must never count as congested
for z in range(1, 6):
    C[z] = np.clip(F[z], 0, TRK[z])
    if DIR[z] == 0: C[z, :, -1] = C[z, :, -2]
    else: C[z, -1, :] = C[z, -2, :]
C = C[:NL]; raw_c = C.copy()
clk = [n for n in G if typ[n] == 'CLOCK']
for n in clk:
    for c in cells_of(G[n]):
        if c[0]: C[c] -= 1
os.makedirs(o, exist_ok=True); sig = [n for n in G if typ[n] == 'SIGNAL']
hx = [g.g] * (g.W - 2) + [(g.die[0] - g.X[-1]) // 2 + g.g // 2]; hy = [g.g] * (g.H - 2) + [(g.die[1] - g.Y[-1]) // 2 + g.g // 2]
with open(f'{o}/{nm}.cap', 'w') as f:
    f.write(f'{NL} {g.W} {g.H}\n1 4 ' + ' '.join(['500'] * NL) + '\n' + ' '.join(map(str, hx)) + '\n' + ' '.join(map(str, hy)) + '\n')
    for z in range(NL): f.write(f'{LAY[z]} {DIR[z]} 0\n' + '\n'.join(' '.join(map(str, r)) for r in C[z]) + '\n')
miss = 0; W = []
with open(f'{o}/{nm}.net', 'w') as f:
    for n in sig:
        f.write(f'{n}\n(\n')
        for k, io, i, p, m, s in N[n]:
            t = f'{i}/{p}' if k == 'I' else i; v = S.get(t.replace('\\', '')); miss += v is None
            v = INF if v is None or np.isinf(v) else v * 1e-9
            q = [x for x in s if x[0] in LAY]; z = min(LAY.index(x[0]) for x in q); c = collections.OrderedDict()
            for x in q:
                if LAY.index(x[0]) == z: h = g.cell((x[1] + x[3]) // 2, (x[2] + x[4]) // 2); c[h] = c.get(h, 0) + 1
            b = max(c.values()); h = next(a for a in c if c[a] == b)
            f.write(f'{t}, {v:.6g}, [({z}, {h[0]}, {h[1]})]\n'); W.append(v)
        f.write(')\n')
W = np.array(W); W = W[W < 1]
print(nm, 'signal nets', len(sig), 'clock nets', len(clk), 'pins without slack', miss, 'worst slack ns', round(W.min() * 1e9, 3), 'failing pins', int((W < 0).sum()))
print('mean free tracks per GCell, before clock', [round(float(raw_c[z].mean()), 2) for z in range(1, NL)], 'after clock', [round(float(C[z].mean()), 2) for z in range(1, NL)], 'cells below 0 from clock alone', int((C < 0).sum()))
# read back with the parser of AlphaRoute
sys.path.insert(0, os.environ['AR']); from utils import read_cap, read_net
a, b = read_cap(f'{o}/{nm}.cap'), read_net(f'{o}/{nm}.net')
assert (a['cap'] == C).all() and a['layerNames'] == LAY[:NL] and a['layerDirections'] == DIR[:NL] and list(b) == sig
assert all(len(b[n]) == len(N[n]) for n in sig) and len(a['x_centers']) == g.W - 1
print('read back ok', len(b), 'nets', sum(map(len, b.values())), 'pins')
