#!/usr/bin/env python3
"""Check LibreLane's final metrics and TT power-pin geometry. Run from the repository root."""
import argparse
from decimal import Decimal, InvalidOperation
import json
import math
from pathlib import Path
import re
import sys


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


def valid_stripe(macro, net, width, height):
    block = named_block(macro, "PIN", net)
    ports = re.findall(r"^[ \t]*PORT\s*$([\s\S]*?)^[ \t]*END[ \t]*$", block, re.MULTILINE)
    if not ports or len(ports) != len(re.findall(r"\bPORT\b", block)):
        return False
    for port in ports:
        layer = None
        rectangles = 0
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
                    return False
                rectangles += 1
            else:
                # Magic pin-only LEFs use rectangles. An unrecognized shape is unverified.
                return False
        if not rectangles:
            return False
    return True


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
    except (OSError, ValueError, InvalidOperation) as error:
        for net in ("vdpwr", "vgnd"):
            report(f"stripes_{net}", False, str(error))
    else:
        for net in ("VDPWR", "VGND"):
            try:
                report(f"stripes_{net.lower()}", valid_stripe(macro, net, width, height))
            except (ValueError, InvalidOperation) as error:
                report(f"stripes_{net.lower()}", False, str(error))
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
