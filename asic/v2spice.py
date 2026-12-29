"""converts the gate netlist with power pins to SPICE for LVS. Usage v2spice.py netlist.v cells.spice ef.spice... out.spice"""
import re, sys
v, *libs, out = sys.argv[1:]
ports, lib = {}, ''
for f in libs:
    t = open(f).read(); lib += t + '\n'
    for m in re.finditer(r'^\.subckt\s+(\S+)\s+((?:.*\n(?:\+.*\n)*))', t, re.M | re.I):
        ports[m[1]] = m[2].replace('\n+', ' ').split()
s = open(v).read()
s = re.sub(r'//.*|/\*.*?\*/|\(\*.*?\*\)', '', s, flags=re.S if 0 else 0)
top = re.search(r'module\s+(\w+)\s*\((.*?)\);', s, re.S)
nm = lambda x: x.strip().lstrip('\\').strip()
w = {}
for m in re.finditer(r'^\s*(input|output|inout)\s*(?:\[(\d+):(\d+)\])?\s*([^;]+);', s, re.M):
    for n in m[4].split(','):
        n = nm(n)
        w[n] = [f'{n}[{i}]' for i in range(int(m[3]), int(m[2]) + 1)] if m[2] else [n]
pins = [p for n in w for p in w[n]]
o = [lib, f'.subckt {top[1]} ' + ' '.join(pins)]
k = 0
used = set()
for m in re.finditer(r'^\s*(sky130_\w+)\s+(\\\S+\s|\S+)\s*\((.*?)\);', s, re.M | re.S):
    c = dict((a, nm(b)) for a, b in re.findall(r'\.(\w+)\s*\(\s*(\\\S+\s*|[^()\s]*)\s*\)', m[3]))
    if m[1] not in ports: sys.exit('no subckt ' + m[1])
    row = []
    for p in ports[m[1]]:
        q = c.get(p) or {'VPB': 'VPWR', 'VNB': 'VGND', 'VPWR': 'VPWR', 'VGND': 'VGND'}.get(p)
        if not q: q = f'nc_{k}_{p}'
        row.append(q)
    o.append(f'X{k} ' + ' '.join(row) + ' ' + m[1]); k += 1; used.add(m[1])
o.append('.ends\n')
open(out, 'w').write('\n'.join(o)); print('cells', k, 'types', len(used), 'pins', len(pins))
