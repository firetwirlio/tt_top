"""Trim the sar_adc_wrap GDS outline to 190 x 209 um without Magic.

Cuts the VPWR/VGND met4 strips (71/20 drawing, 71/16 pin) at y = 209 and
redraws the prBoundary (235/4) at 190 x 211 (2 um empty halo on top). Nothing else is touched, so the
urpm marker (79/20, 1.27 um) and all devices stay byte-for-byte as they were.
Magic is not used because it writes prBoundary doubled and re-derives urpm.

Usage: python3 trim_sar_gds.py in.gds out.gds   (needs: pip install klayout)
"""
import sys
import klayout.db as db

W, H = 190.0, 209.0  # H: top of drawn content
BND_H = 211.0       # outline: 2 um built-in halo above the content
src, out = sys.argv[1], sys.argv[2]
ly = db.Layout()
ly.read(src)
top = ly.cell("sar_adc_wrap")
hd = int(round(H / ly.dbu))
for l, d in [(71, 20), (71, 16)]:
    shapes = top.shapes(ly.layer(l, d))
    for s in list(shapes.each()):
        b = s.bbox()
        if b.top > hd:
            assert s.polygon.area() == b.area(), "strip is not a rectangle"
            shapes.erase(s)
            shapes.insert(db.Box(b.left, b.bottom, b.right, hd))
bnd = top.shapes(ly.layer(235, 4))
bnd.clear()
bnd.insert(db.DBox(0, 0, W, BND_H))
# Nothing else may stick out above the new outline.
for li in ly.layer_indexes():
    if ly.get_info(li).layer == 235:
        continue
    it = top.begin_shapes_rec(li)
    while not it.at_end():
        assert it.shape().bbox().transformed(it.trans()).top <= hd, ly.get_info(li)
        it.next()
ly.write(out)
print("wrote", out, top.dbbox())
