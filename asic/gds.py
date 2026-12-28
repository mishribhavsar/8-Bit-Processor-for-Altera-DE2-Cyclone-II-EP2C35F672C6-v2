import pya
P, lef, odef, out = pdk, lefs.split(','), indef, outgds
o = pya.LoadLayoutOptions()
c = o.lefdef_config
c.map_file = P + '/libs.tech/klayout/tech/sky130A.map'
c.lef_files = lef
c.read_lef_with_def = False
c.dbu = 0.001
c.macro_resolution_mode = 1
l = pya.Layout(); l.read(odef, o)
l.read(P + '/libs.ref/sky130_fd_sc_hd/gds/sky130_fd_sc_hd.gds')
t = l.cell('processor_pipe')
for x in [x for x in l.top_cells() if x.name != 'processor_pipe']: x.prune_cell()
e = [x.name for x in l.each_cell() if x.is_empty() and x.name != 'processor_pipe']
print('empty cells', e[:5], len(e)); print('box um', t.dbbox())
l.write(out)
