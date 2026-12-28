# layout pictures from the final GDS, metal layers only
import pya
v = pya.LayoutView(); v.load_layout(gds, True); v.max_hier()
for k, x in (("background-color", "#000000"), ("grid-visible", "false"), ("text-visible", "false"), ("cell-box-visible", "false")): v.set_config(k, x)
v.clear_layers()
col = [(66,20,0xd03030,1), (67,20,0x4a6a9a,1), (68,20,0x3f6fe0,5), (69,20,0xc040c0,5), (70,20,0x30c0a0,5), (71,20,0xe0a030,5), (72,20,0xe8e060,9)]
def show(only):
    v.clear_layers()
    for l, d, c, p in col:
        if l not in only: continue
        n = pya.LayerPropertiesNode(); n.source_layer = l; n.source_datatype = d
        n.fill_color = c; n.frame_color = c; n.dither_pattern = p; n.width = 1; n.transparent = False
        v.insert_layer(v.end_layers(), n)
show([68, 69, 70, 71, 72]); v.zoom_fit(); v.save_image(out + "/layout_full.png", 2400, 2400)
show([66, 67, 68, 69, 70, 71]); v.zoom_box(pya.DBox(200, 200, 230, 230)); v.save_image(out + "/layout_zoom.png", 2000, 2000)
