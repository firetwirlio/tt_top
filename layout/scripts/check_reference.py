"""Compare the reference divider's Xschem drawing to the devices in its extracted SPICE view.

This deliberately supports the unrotated R/C divider in sar_ref.sch. It is a block-level
property regression, not a general Xschem netlister or full-macro LVS.
"""
from argparse import ArgumentParser
from collections import Counter
import os
from pathlib import Path
import re
import shlex

ROOT = Path(__file__).resolve().parents[2]


def attrs(text):
    return dict(entry.split("=", 1) for entry in shlex.split(text))


def canonical(model, nets, params):
    if model == "cap_mim_m3_1" or model == "cap_mim_m3_2":
        # Capacitor terminal order distinguishes the two physical plates.
        return model, *nets, float(params["w"]), float(params["l"])
    if model == "res_xhigh_po_0p35":
        return model, *sorted(nets[:2]), nets[2], float(params["l"])
    raise ValueError(f"Unexpected primitive {model}")


def schematic_devices(path, symbols):
    text = path.read_text()
    components = re.findall(r"^C \{([^}]+)\} (\d+) (-?\d+) (\d+) (\d+) \{([^}]+)\}", text, re.M)
    wires = []
    for coords in re.findall(r"^N (\d+) (-?\d+) (\d+) (-?\d+) ", text, re.M):
        x,y,xx,yy = map(int, coords)
        if x != xx and y != yy:
            raise ValueError("Expected orthogonal reference divider wiring")
        wires.append(((x,y), (xx,yy)))

    def touches(segment, point):
        (a,b), (c,d) = segment
        x,y = point
        return min(a,c) <= x <= max(a,c) and min(b,d) <= y <= max(b,d)

    # Derive nets from the geometry and external pin labels, ignoring cached lab= on wires.
    pins = {(int(x), int(y)): attrs(prop)["lab"].strip()
            for sym,x,y,_,_,prop in components if sym == "iopin.sym"}
    def net(point):
        ends = {point}
        while True:
            more = {end for wire in wires if any(touches(wire,p) for p in ends) for end in wire}
            if more <= ends:
                break
            ends.update(more)
        labels = {label for p,label in pins.items() if p in ends}
        if len(labels) != 1:
            raise ValueError(f"Expected one labeled net at {point}, found {labels}")
        return labels.pop()

    result = Counter()
    for sym,x,y,rotation,mirror,prop in components:
        if sym == "iopin.sym":
            continue
        if rotation != "0" or mirror != "0":
            raise ValueError("Rotated component needs a symbol transform")
        fields = {k.lower():v for k,v in attrs(prop).items()}
        symbol = (symbols / sym).read_text()
        ends = []
        # The PDK symbols emit @pinlist in pin-box order.
        for row in re.findall(r"^B 5 ([^{}]+)\{", symbol, re.M):
            a,b,c,d = map(float,row.split())
            ends.append(net((int(x)+(a+c)/2, int(y)+(b+d)/2)))
        result[canonical(fields["model"], ends, fields)] += int(fields.get("mf",fields.get("mult",1)))
    return result


def layout_devices(path):
    text = re.sub(r"\n\+\s*", " ", path.read_text())
    blocks = {}
    for header, body in re.findall(r"^\.subckt (.+)\n([\s\S]*?)^\.ends\b", text, re.M | re.I):
        block, *pins = header.split()
        blocks[block] = (pins, body)
    result = Counter()
    def expand(name, ports, copies):
        pins,body = blocks[name]
        if len(pins) != len(ports):
            raise ValueError(f"Bad port count for {name}")
        nets = dict(zip(pins,ports))
        for line in body.splitlines():
            if not line.strip() or line.startswith("*"):
                continue
            name, *words = line.split()
            if not name.startswith("X"):
                raise ValueError(f"Unexpected extracted reference element {line}")
            idx = next(i for i,w in enumerate(words) if w.startswith("sky130_fd_pr__"))
            model = words[idx]
            terminals = [nets[w] for w in words[:idx]]
            params = {k.lower(): v for k, v in attrs(" ".join(words[idx+1:])).items()}
            aliases = {"m"}
            if model in blocks:
                allowed = aliases
            elif "__cap_mim_" in model:
                aliases.add("mf")
                allowed = aliases | {"l", "w"}
            else:
                aliases.add("mult")
                allowed = aliases | {"l"}
            unsupported = params.keys() - allowed
            if unsupported:
                raise ValueError(f"Unsupported reference parameters for {model}: {sorted(unsupported)}")
            # Xschem emits both the PDK alias and m for a repeated primitive.
            counts = {float(params[key]) for key in aliases if key in params}
            if len(counts) > 1:
                raise ValueError(f"Inconsistent instance multiplicity in {line}")
            count = counts.pop() if counts else 1.0
            if not count.is_integer() or count <= 0:
                raise ValueError(f"Expected a positive integral instance multiplicity in {line}")
            total = copies * int(count)
            if model in blocks:
                expand(model, terminals, total)
            else:
                result[canonical(model.removeprefix("sky130_fd_pr__"), terminals, params)] += total
    expand("sar_ref", blocks["sar_ref"][0], 1)
    return result


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--schematic", type=Path, default=ROOT/"analog/xschem/sar/sar_ref.sch")
    parser.add_argument("--layout", type=Path, default=ROOT/"layout/spice/sar_adc_wrap.spice")
    parser.add_argument("--symbols", type=Path, help="PDK directory containing sky130_fd_pr/*.sym")
    args = parser.parse_args()
    symbols = args.symbols or Path(os.environ["PDK_ROOT"])/"sky130A/libs.tech/xschem"
    schematic = schematic_devices(args.schematic, symbols)
    extracted = layout_devices(args.layout)
    if schematic != extracted or sum(extracted.values()) != 8:
        raise SystemExit(f"Reference device mismatch. Schematic {schematic}. Layout {extracted}.")
    for device,count in sorted(extracted.items()):
        print(count, *device)


if __name__ == "__main__":
    main()
