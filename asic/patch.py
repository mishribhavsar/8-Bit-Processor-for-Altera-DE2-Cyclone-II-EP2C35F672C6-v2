# add metal 3 where a stub is under the 0.24 um2 minimum area
import pya, re
l = pya.Layout(); l.read(ingds); t = l.cell('processor_pipe')
m3 = l.layer(70, 20); r = pya.Region(t.begin_shapes_rec(m3)).merged()
bad = r.with_area(0, int(0.24e6), False); n = f = 0
add = pya.Region()
for p in bad.each():
    b = p.bbox(); w = max(b.height(), 330); need = int(0.25e6 / w) + 5; ok = None
    need += need % 5 and 5 - need % 5
    for dl in [0, need - b.width()] + list(range(0, max(need - b.width(), 5), 5)):
        c = pya.Box(b.left - dl, b.bottom, b.left - dl + max(need, b.width()), b.top)
        near = r & pya.Region(c.enlarged(300, 300))
        if (near - pya.Region(p)).is_empty(): ok = c; break
    if ok: add.insert(ok); n += 1
    else: f += 1
t.shapes(m3).insert(add); print('stubs', bad.count(), 'patched', n, 'left', f)
l.write(outgds)
