# drop the cells in dont_use.txt so yosys cannot pick them
import re, sys
bad = set(open(sys.argv[2]).read().split()); out = []; skip = d = 0
for ln in open(sys.argv[1]):
    m = re.match(r'\s*cell\s*\(\s*"?(\w+)', ln)
    if not skip and m and m.group(1) in bad: skip = 1; d = 0
    if skip:
        d += ln.count('{') - ln.count('}')
        if d == 0: skip = 0
        continue
    out.append(ln)
open(sys.argv[3], 'w').write(''.join(out))
