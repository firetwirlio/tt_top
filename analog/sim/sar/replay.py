"""Extract the actual ADC macro and check its conversion waveform. Run via make sar-pex."""
import argparse
import csv
import hashlib
import json
import math
import os
from pathlib import Path
from shutil import copyfile
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
GDS = ROOT / "layout/gds/sar_adc_wrap.gds"
# Existing fixed-rail replay plus the fast and slow SKY130 HD timing-library conditions.
CORNERS = {"tt": ("tt", 27, 1.80), "ff": ("ff", -40, 1.80), "ss": ("ss", 125, 1.80),
           "ff_n40C_1v95": ("ff", -40, 1.95), "ss_100C_1v60": ("ss", 100, 1.60)}
VOLTAGES = (0.80, 1.60, 0.70, 1.20, 1.45, 1.55, 1.60)
BOARD_RANGE = (0.70, 0.85, 1.00, 1.15, 1.30, 1.45, 0.70, 1.45, 0.70, 1.20, 0.80)
PINS = {"VPWR": "dd", "VGND": "0", "in_vout": "ip", "in_iout": "0",
        "sar_start": "en", "sar_ch": "0", "sar_clk": "cks", "sar_done": "done",
        **{f"sar_data[{i}]": f"d{i}" for i in range(8)}}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(args, work, log, env):
    with (work / log).open("w") as stream:
        subprocess.run(args, cwd=work, env=env, stdout=stream, stderr=subprocess.STDOUT, check=True)


def parse_pex(path):
    lines = re.sub(r"\n\+\s*", " ", path.read_text()).splitlines()
    signature, = [line.split()[2:] for line in lines if line.startswith(".subckt sar_flat ")]
    if len(signature) != len(PINS) or set(signature) != PINS.keys():
        raise ValueError(f"Unexpected SAR macro pins: {signature}")
    # The two xhigh poly divider resistors share the internal reference node and a bulk rail.
    resistors = [line.split() for line in lines
                 if " sky130_fd_pr__res_xhigh_po_0p35 " in line and line.startswith("X")]
    if len(resistors) != 2:
        raise ValueError("Cannot identify the extracted reference divider")
    shared = (set(resistors[0][1:4]) & set(resistors[1][1:4])) - {"VPWR", "VGND"}
    ref, = shared
    # The Magic import and export lambda must agree. Device lengths were off by
    # 0.16 µm when the 5 nm layout was exported in a fresh 10 nm session.
    divider = {}
    for words in resistors:
        params = dict(word.split("=", 1) for word in words[5:])
        divider[frozenset(words[1:3])] = (words[3], float(params["l"]))
    expected = {frozenset(("VPWR", ref)): ("VGND", 2.07), frozenset((ref, "VGND")): ("VGND", 4.1)}
    if divider != expected:
        raise ValueError(f"Extracted reference divider differs from the handoff: {divider}")
    # The shipped 5 pF reference uses six polarized MIM devices in parallel.
    mim = [line.split() for line in lines if line.startswith("X") and " sky130_fd_pr__cap_mim_" in line]
    if len(mim) != 6:
        raise ValueError(f"Expected six reference MIM capacitors, found {len(mim)}")
    for words in mim:
        params = dict(word.split("=", 1) for word in words[4:])
        if (words[1:4] != [ref, "VGND", "sky130_fd_pr__cap_mim_m3_1"]
                or float(params["l"]) != 30 or float(params["w"]) != 14
                or float(params.get("m", 1)) != 1):
            raise ValueError(f"Unexpected reference capacitor: {' '.join(words)}")
    caps = sum(bool(re.match(r"^C\d+\s", line)) for line in lines)
    if not caps:
        raise ValueError("Expected explicit extracted capacitors; check extraction settings")
    return " ".join(PINS[p] for p in signature), ref, caps


def write_warning_report(work):
    """Match Magic feedback positions to MOS records in the flattened extraction."""
    devices = {}
    for line in (work / "sar_flat.ext").read_text().splitlines():
        if line.startswith("device msubckt "):
            words = line.split()
            devices[tuple(map(int, words[3:5]))] = (words[2], re.findall(r'"([^"]*)"', line))
    feedback = (work / "extraction.feedback").read_text()
    warnings = re.findall(r'box (-?\d+) (-?\d+) -?\d+ -?\d+\nfeedback add "([^"]*)"', feedback)
    with (work / "warning-devices.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["grid_x", "grid_y", "warning", "model", "bulk", "gate", "source", "drain"])
        for x, y, message in warnings:
            model, terminals = devices.get((int(x), int(y)), ("", []))
            writer.writerow([x, y, " ".join(message.split()), model, *terminals])
    return feedback.count("feedback add")


def write_deck(work, models, corner, pinlist, ref, method, source_ohms, shunt_nf, voltages):
    # Start each new input transition one microsecond after the previous conversion edge.
    steps = [f"0 {voltages[0]}"]
    for i, (v0, v1) in enumerate(zip(voltages, voltages[1:])):
        steps.append(f"{3+5*i}u {v0} {3.01+5*i:.2f}u {v1}")
    raw = " ".join(f"v(d{i})" for i in range(8))
    signals = f"v(cks) v(ip) v(done) v(xdut.{ref}) {raw}"
    source_node = "vsource" if source_ohms else "ip"
    source = f"VINPUT {source_node} 0 PWL({' '.join(steps)})"
    if source_ohms:
        source += f"\nRSOURCE vsource ip {source_ohms:g}"
        signals += " v(vsource)"
    if shunt_nf:
        source += f"\nCSHUNT ip 0 {shunt_nf:g}n"
    process, temp, supply = CORNERS[corner]
    deck = f"""SKY130A SAR conversion, {corner}, source {source_ohms:g} ohm and shunt {shunt_nf:g} nF
.lib "{models}" {process}
.include sar_pex.spice
.option scale=1u method={method} reltol=.0005 klu rshunt=1e14 numdgt=10
.temp {temp}
.param half_vdd={supply/2:g}
VDD dd 0 {supply:g}
{source}
VCK cks 0 PULSE({supply:g} 0 2u .5n .5n 320n 5u)
VEN en 0 PWL(0 0 .1u 0 .102u {supply:g})
XDUT {pinlist} sar_flat
.save {signals}
.include nominal.meas
.tran 5n {7+5*(len(voltages)-1)}u
.control
run
set wr_vecnames
set wr_singlescale
wrdata {corner}.dat {signals}
quit
.endc
.end
"""
    path = work / f"{corner}.cir"
    path.write_text(deck)
    return path


def crossing(t0, v0, t1, v1, threshold):
    return t0 + (threshold - v0) * (t1 - t0) / (v1 - v0)


def read_conversions(path, corner, source_ohms=0, voltages=VOLTAGES):
    process, temp, supply = CORNERS[corner]
    threshold = supply / 2
    with path.open() as f:
        header = next(f).lower().split()
        columns = 14 if source_ohms else 13
        if (header[:4] != ["time", "v(cks)", "v(ip)", "v(done)"]
                or len(header) != columns or not header[4].startswith("v(xdut.")
                or header[5:13] != [f"v(d{i})" for i in range(8)]
                or (source_ohms and header[-1] != "v(vsource)")):
            raise ValueError(f"Unexpected SAR voltage traces in {path}: {header}")
        data = [list(map(float, line.split())) for line in f]
    if any(len(row) != columns or not all(map(math.isfinite, row)) for row in data):
        raise ValueError(f"{corner}: incomplete or nonfinite waveform sample")
    edges = list(zip(data, data[1:]))
    if any(a[0] >= b[0] for a, b in edges):
        raise ValueError(f"{corner}: waveform times must increase")
    if not data or data[-1][0] < (6.9 + 5 * (len(voltages) - 1)) * 1e-6:
        raise ValueError(f"{corner}: transient terminated early")

    def crossings(column):
        return [(crossing(a[0], a[column], b[0], b[column], threshold), b[column] >= threshold)
                for a, b in edges if (a[column] >= threshold) != (b[column] >= threshold)]

    clocks = [time for time, rising in crossings(1) if not rising]
    if len(clocks) != len(voltages):
        raise ValueError(f"{corner}: expected {len(voltages)} conversion edges, found {len(clocks)}")
    done_edges = crossings(3)
    changes = sorted(time for bit in range(5, 13) for time, _ in crossings(bit))
    results = []
    for i, (applied, clk, next_clk) in enumerate(zip(voltages, clocks, clocks[1:] + [data[-1][0]])):
        t = (2 + 5*i)*1e-6
        if abs(clk-t) > 2e-9:
            raise ValueError(f"{corner} sample {i}: unexpected conversion clock edge {clk}")
        points = [p for p in data if t-40e-9 <= p[0] <= t+800e-9]
        pulse = [(time, rising) for time, rising in done_edges if clk <= time < next_clk]
        if len(pulse) != 2 or not pulse[0][1] or pulse[1][1]:
            raise ValueError(f"{corner} sample {i}: expected one DONE pulse during the full period")
        done, end = pulse[0][0], pulse[1][0]
        if not clk < done < end or end-done < 60e-9:
            raise ValueError(f"{corner} sample {i}: missing or short DONE pulse")
        before = max((r for r in points if r[0] <= clk), key=lambda r:r[0])
        sampled = min(points, key=lambda r:abs(r[0]-clk-310e-9))
        after = min(data, key=lambda r: abs(r[0] - clk - 4.9e-6))
        command = before[13] if source_ohms else before[2]
        if abs(command - applied) > 1e-5:
            raise ValueError(f"{corner} sample {i}: unexpected stimulus {command}")
        code = sum((v >= threshold) << bit for bit,v in enumerate(sampled[5:13])) ^ 0x7f
        # The first change can precede DONE. Keep a blank when the bus never changes.
        transitions = [tr for tr in changes if clk <= tr < next_clk]
        if transitions and transitions[-1] > sampled[0]:
            raise ValueError(f"{corner} sample {i}: data changed after the conversion was read")
        results.append(dict(corner=corner, process=process, temperature_C=temp, supply_V=supply,
                            input_V=applied, pin_at_sample_V=before[2], mapped_code=code,
                            done_delay_ns=(done-clk)*1e9, done_high_ns=(end-done)*1e9,
                            last_data_minus_done_ns=(max(transitions)-done)*1e9 if transitions else None,
                            ref_before_V=before[4], ref_min_V=min(p[4] for p in points),
                            ref_max_V=max(p[4] for p in points), ref_before_next_sample_V=after[4]))
    return results


def check_transfer(rows, reference_points):
    for corner in sorted({r["corner"] for r in rows}):
        normal = [r for r in rows if r["corner"] == corner and 0.70 <= r["input_V"] <= 1.45]
        for low in normal:
            for high in normal:
                if low["input_V"] < high["input_V"] and low["mapped_code"] > high["mapped_code"]:
                    raise ValueError(f"{corner}: reversed transfer, {low['input_V']} V reads "
                                     f"{low['mapped_code']}, {high['input_V']} V reads {high['mapped_code']}")
        if max(r["mapped_code"] for r in normal) == min(r["mapped_code"] for r in normal):
            raise ValueError(f"{corner}: output did not increase across the commanded normal input range")
    # Reported typical values for the project clocking, issue #6. Allow one quantizer step
    # for the independent extraction, as in the first replay. This is a regression guard.
    for row in [r for r in rows if r["corner"] == "tt" and reference_points][:2]:
        expected = {0.8:92, 1.6:163}[row["input_V"]]
        if abs(row["mapped_code"]-expected) > 1:
            raise ValueError(f"Reference code mismatch: {row}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--corners", nargs="+", choices=CORNERS, default=["tt", "ff", "ss"])
    parser.add_argument("--method", choices=("gear", "trap"), default="gear",
                        help="ngspice transient integration method (default: gear)")
    parser.add_argument("--source-ohms", type=float, default=0, help="Thevenin source resistance in ohms")
    parser.add_argument("--shunt-nf", type=float, default=0, help="added pin capacitance in nF")
    parser.add_argument("--board-range", action="store_true",
                        help="repeat a 0.70 to 1.45 V sequence including full-range steps")
    args = parser.parse_args()
    voltages = BOARD_RANGE if args.board_range else VOLTAGES
    if not all(math.isfinite(x) and x >= 0 for x in (args.source_ohms, args.shunt_nf)):
        parser.error("source resistance and shunt capacitance must be finite and nonnegative")
    pdk = Path(os.environ["PDK_ROOT"]).resolve() / "sky130A"
    tech = Path(os.environ.get("MAGIC_TECH", pdk / "libs.tech/magic/sky130A.tech")).resolve()
    models = Path(os.environ.get("SKY130_MODELS", pdk / "libs.tech/ngspice/sky130.lib.spice")).resolve()
    dest = ROOT / "build/sar-pex"
    dest.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="run-", dir=dest))
    print(f"ADC extraction and simulation outputs: {work}", flush=True)
    env = dict(os.environ, SAR_GDS=str(GDS))
    run([env.get("MAGIC", "magic"), "-dnull", "-noconsole", "-T", str(tech),
         str(ROOT / "layout/scripts/extract_sar.tcl")], work, "extraction.log", env)
    pex = work / "sar_pex.spice"
    pins, ref, caps = parse_pex(pex)
    # Match ngspice's upstream SKY130 model compatibility mode even outside the container.
    (work / ".spiceinit").write_text("set ngbehavior=hsa\nset skywaterpdk\nset ng_nomodcheck\n")
    provenance = {str(p): sha(p) for p in (GDS, tech, models, pex)}
    (work / "inputs.json").write_text(json.dumps({"sha256":provenance, "coupling_threshold_fF":0.01,
                                                  "explicit_capacitors":caps, "integration_method":args.method,
                                                  "source_ohms":args.source_ohms, "shunt_nF":args.shunt_nf,
                                                  "stimulus_V":voltages}, indent=2)+"\n")
    warnings = write_warning_report(work)
    print(f"Extracted {caps} capacitors; {warnings} feedback items require review.", flush=True)
    rows = []
    copyfile(Path(__file__).with_name("nominal.meas"), work / "nominal.meas")
    for corner in args.corners:
        deck = write_deck(work, models, corner, pins, ref, args.method, args.source_ohms, args.shunt_nf, voltages)
        run([env.get("NGSPICE", "ngspice"), "-b", deck.name], work, f"{corner}.log", env)
        rows.extend(read_conversions(work/f"{corner}.dat",corner,args.source_ohms,voltages))
    with (work / "measurements.csv").open("w", newline="") as f:
        writer = csv.DictWriter(f, rows[0].keys())
        writer.writeheader()
        writer.writerows(rows)
    check_transfer(rows, reference_points=not args.board_range)
    print(f"Completed {len(rows)} conversions. See {work/'measurements.csv'}")


if __name__ == "__main__":
    main()
