#!/usr/bin/env python3
"""Check LibreLane's final metrics and TT power-pin geometry. Run from the repository root."""
import argparse
from decimal import Decimal, InvalidOperation
import json
import math
from pathlib import Path
import re
import sys

import yaml


ZERO_METRICS = {
    "drc_magic": "magic__drc_error__count",
    "drc_klayout": "klayout__drc_error__count",
    "drc_route": "route__drc_errors",
    "lvs": "design__lvs_error__count",
    "antenna": "antenna__violating__nets",
    "setup": "timing__setup_vio__count",
    "hold": "timing__hold_vio__count",
    "max_slew": "design__max_slew_violation__count",
    "max_cap": "design__max_cap_violation__count",
}
VALUES = {
    "stdcell_area": "design__instance__area__stdcell",
    "instance_count": "design__instance__count",
    "setup_ws": "timing__setup__ws",
}


def named_block(text, kind, name):
    """Select exactly one named LEF block, bounded by its own END statement."""
    token = re.escape(name)
    pattern = rf"^[ \t]*{kind}\s+{token}\s*$([\s\S]*?)^[ \t]*END[ \t]+{token}\s*$"
    blocks = re.findall(pattern, text, re.MULTILINE)
    if len(blocks) != 1:
        raise ValueError(f"expected one {kind} {name}")
    return blocks[0]


def stripe_rectangles(macro, net, width, height):
    block = named_block(macro, "PIN", net)
    ports = re.findall(r"^[ \t]*PORT\s*$([\s\S]*?)^[ \t]*END[ \t]*$", block, re.MULTILINE)
    if not ports or len(ports) != len(re.findall(r"\bPORT\b", block)):
        raise ValueError(f"{net}: missing or incomplete PORT")
    shapes = []
    for port in ports:
        layer = None
        before = len(shapes)
        for statement in port.split(";"):
            words = statement.split()
            if not words:
                continue
            if words[0] == "LAYER" and len(words) == 2:
                layer = words[1]
            elif words[0] == "RECT" and layer == "met4" and len(words) == 5:
                x0, y0, x1, y1 = map(Decimal, words[1:])
                if not (0 <= x0 < x1 <= width and 0 <= y0 < y1 <= height
                        and x1 - x0 >= Decimal("1.2") and y0 <= 10 and y1 >= height - 10):
                    raise ValueError(f"{net}: invalid stripe dimensions {words[1:]}")
                shapes.append((x0, y0, x1, y1))
            else:
                # Magic pin-only LEFs use rectangles. An unrecognized shape is unverified.
                raise ValueError(f"{net}: missing or unsupported met4 stripe geometry")
        if len(shapes) == before:
            raise ValueError(f"{net}: empty PORT")
    return shapes


def sar_straps(design, width, height):
    config = Path("layout/digital") / design / "config.yaml"
    macro = yaml.safe_load(config.read_text())["MACROS"]["sar_adc_wrap"]
    placement = macro["instances"]["u_sar"]
    if placement["orientation"] != "N":
        raise ValueError("SAR power-pin transform requires orientation N")
    dx, dy = (Decimal(str(value)) for value in placement["location"])
    [view] = macro["lef"]
    if not view.startswith("dir::"):
        raise ValueError("expected a config-relative SAR LEF")
    text = (config.parent / view.removeprefix("dir::")).read_text()
    abstract = named_block(re.sub(r"#[^\n]*", "", text), "MACRO", "sar_adc_wrap")
    origins = re.findall(r"\bORIGIN\s+(\S+)\s+(\S+)\s*;", abstract)
    if len(origins) != 1 or any(Decimal(n) != 0 for n in origins[0]):
        raise ValueError("expected a zero-origin SAR LEF")
    straps = {}
    for net, pin in (("VDPWR", "VPWR"), ("VGND", "VGND")):
        block = named_block(abstract, "PIN", pin)
        # The pinned abstract exposes one met4 rectangle on each supply.
        ports = re.findall(r"^\s*PORT\s*$([\s\S]*?)^\s*END[ \t]*$", block, re.MULTILINE)
        if len(ports) != 1:
            raise ValueError(f"{pin}: expected one SAR supply port")
        rect = re.fullmatch(r"\s*LAYER\s+met4\s*;\s*RECT\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s*;\s*", ports[0])
        if not rect:
            raise ValueError(f"{pin}: expected a single met4 supply rectangle")
        x0, y0, x1, y1 = map(Decimal, rect.groups())
        if not (0 <= dx + x0 < dx + x1 <= width and 0 <= dy + y0 < dy + y1 <= height):
            raise ValueError(f"{pin}: placed SAR supply lies outside the top")
        straps[net] = (dx + x0, dx + x1)
    return straps


def check(final, design):
    failures = []

    def report(name, passed, detail=""):
        print(f"@@CHECK harden.{name} {'PASS' if passed else 'FAIL'} {detail}".rstrip())
        if not passed:
            failures.append(name)

    metrics = json.loads((final / "metrics.json").read_text())
    for name, key in ZERO_METRICS.items():
        value = metrics.get(key)
        report(name, type(value) in (float, int) and value == 0, f"{key}={value}")
    for name, key in VALUES.items():
        value = metrics.get(key)
        report(name, type(value) in (float, int) and math.isfinite(value), f"value={value}")

    gds = final / "gds" / f"{design}.gds"
    report("gds", gds.is_file() and gds.stat().st_size > 0, str(gds))
    lef = final / "lef" / f"{design}.lef"
    try:
        text = re.sub(r"#[^\n]*", "", lef.read_text())
        macro = named_block(text, "MACRO", design)
        sizes = re.findall(r"\bSIZE\s+(\S+)\s+BY\s+(\S+)\s*;", macro)
        if len(sizes) != 1:
            raise ValueError("missing or ambiguous MACRO SIZE")
        width, height = map(Decimal, sizes[0])
        if not (width.is_finite() and height.is_finite() and width > 0 and height > 0):
            raise ValueError("invalid MACRO SIZE")
        straps = sar_straps(design, width, height) if design == "tt_um_cdbn_psu" else {}
    except (OSError, KeyError, TypeError, ValueError, InvalidOperation, yaml.YAMLError) as error:
        for net in ("vdpwr", "vgnd"):
            report(f"stripes_{net}", False, str(error))
    else:
        shapes = {}
        for net in ("VDPWR", "VGND"):
            try:
                shapes[net] = stripe_rectangles(macro, net, width, height)
                if net in straps:
                    left, right = straps[net]
                    if not any(x0 <= left and right <= x1 and y0 == 0 and y1 == height
                               for x0, y0, x1, y1 in shapes[net]):
                        raise ValueError(f"{net}: missing full-height SAR power connection at x={left}..{right}")
                report(f"stripes_{net.lower()}", True)
            except (ValueError, InvalidOperation) as error:
                report(f"stripes_{net.lower()}", False, str(error))
        if "VDPWR" in shapes and "VGND" in shapes:
            # Touching met4 rectangles are electrically connected even when the overlap
            # has zero area. Check the digital-region stripes as well as the SAR pair.
            touches = any(px0 <= gx1 and gx0 <= px1 and py0 <= gy1 and gy0 <= py1
                          for px0, py0, px1, py1 in shapes["VDPWR"]
                          for gx0, gy0, gx1, gy1 in shapes["VGND"])
            report("stripes_isolated", not touches, "VDPWR and VGND must be disjoint")
    return not failures


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("final", type=Path)
    parser.add_argument("design")
    args = parser.parse_args()
    try:
        ok = check(args.final, args.design)
    except (OSError, ValueError, AttributeError) as error:
        print(f"@@CHECK harden.metrics FAIL {error}")
        ok = False
    sys.exit(0 if ok else 1)
