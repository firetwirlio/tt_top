"""Add the SAR macro's top-level hookups to a top-cell GDS (KLayout, no Magic).

1. Power: the SAR's met4 strips (VPWR x 154-157, VGND x 160-163) end at y 209 inside
   the macro. TT needs power pins that run y 5 to 220.76, so this draws met4 strips on the
   same x from y 5 to 220.76 in the top cell (overlapping the macro's own strips) and
   labels them VDPWR / VGND as pins.
2. Analog inputs: two via3 cuts join each ua pin (met4, bottom edge) to the SAR input pin
   right under it (met3): ua[0] -> in_vout at x ~152.26, ua[1] -> in_iout at x ~132.94.
   Skip this part (--no-ua) if the router already connected them.

The SAR instance must be at (0, 0), orientation N, as in config.yaml.
Usage: python3 sar_top_hookup.py in.gds out.gds [top_cell] [--no-ua]
"""
import sys
import klayout.db as db

args = [a for a in sys.argv[1:] if not a.startswith("--")]
src, out = args[0], args[1]
ly = db.Layout()
ly.read(src)
top = ly.cell(args[2]) if len(args) > 2 else ly.top_cell()
M4, M4PIN, M4LBL, VIA3 = (71, 20), (71, 16), (71, 5), (70, 44)
L = lambda ld: ly.layer(*ld)

for name, x0, x1 in (("VDPWR", 154.0, 157.0), ("VGND", 160.0, 163.0)):
    box = db.DBox(x0, 5.0, x1, 220.76)
    top.shapes(L(M4)).insert(box)
    top.shapes(L(M4PIN)).insert(box)
    top.shapes(L(M4LBL)).insert(db.DText(name, db.DTrans(box.center().x, 112.88)))

if "--no-ua" not in sys.argv:
    for xc in (152.26, 132.94):          # ua[0], ua[1] pin centres (tt_analog_2x2.def)
        for y0 in (0.15, 0.55):
            top.shapes(L(VIA3)).insert(db.DBox(xc - 0.1, y0, xc + 0.1, y0 + 0.2))

ly.write(out)
print("sar_top_hookup: wrote", out)
