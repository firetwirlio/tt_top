"""Replay the pre-route shutdown path and negative-control tests with GHDL, Yosys and OpenSTA."""
import argparse
import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]
TOP = "tt_um_cdbn_psu"
CONFIG = Path("layout/digital") / TOP
BENCH = Path("verif/physical")
CORNERS = ("ss_100C_1v60", "tt_025C_1v80", "ff_n40C_1v95")
OUT = Path("build/mapped-shutdown")
NETLIST = OUT / "mapped.v"


def map_top(typical):
    inputs = [line.strip() for line in (CONFIG / "sources.txt").read_text().splitlines()
              if line.strip() and not line.lstrip().startswith("#")]
    rtl = OUT / "design.v"
    subprocess.run(["bash", "scripts/vhdl2v.sh", TOP, rtl, *inputs], check=True)
    # Use the same library for mapping every run. Analyze the resulting netlist at each corner.
    script = OUT / "map.ys"
    script.write_text(f"""read_verilog -lib {CONFIG}/sar_adc_wrap_bb.v
read_verilog {rtl}
hierarchy -check -top {TOP}
synth -top {TOP} -flatten -noabc
dfflibmap -liberty "{typical}"
abc -liberty "{typical}"
clean
write_verilog -noattr -noexpr -nohex -nodec {NETLIST}
""")
    with (OUT / "yosys.log").open("w") as log:
        subprocess.run(["yosys", "-s", script], stdout=log, stderr=subprocess.STDOUT, check=True)


def measure(lib, load, io, negative=False):
    env = dict(os.environ, SCRIPTS_DIR=str(BENCH), SHUTDOWN_LIB=str(lib),
               SHUTDOWN_NETLIST=str(NETLIST), SHUTDOWN_LOAD=str(load), SHUTDOWN_IO=str(io),
               SHUTDOWN_NEGATIVE=str(int(negative)))
    name = "negative-control" if negative else f"{lib.stem}-{load}pF-{io}ns"
    log = OUT / f"{name}.log"
    with log.open("w") as stream:
        run = subprocess.run(["sta", "-no_init", "-exit", BENCH / "mapped_shutdown.tcl"],
                             env=env, stdout=stream, stderr=subprocess.STDOUT)
    text = log.read_text()
    if negative:
        if run.returncode == 0 or text.count("maximum-delay slack ") != 16:
            raise RuntimeError(f"expected 16 reported violations and a failed command in {log}")
        print("Negative control rejected all 16 failing maximum-delay paths")
        return
    if run.returncode:
        raise RuntimeError(f"OpenSTA failed, see {log}")
    reports = re.split(r"^Shutdown ([^\n]+)\n", text, flags=re.MULTILINE)
    if len(set(reports[1::2])) != 32 or len(reports) != 65:
        raise ValueError(f"expected min/max reports for all 16 input/output pairs in {log}")
    arrivals = []
    for label, body in zip(reports[1::2], reports[2::2]):
        arrival = re.search(r"^\s*([\d.]+)\s+data arrival time", body, re.MULTILINE)
        if not arrival:
            raise ValueError(f"missing arrival for {label} in {log}")
        if label.endswith("(max)"):
            arrivals.append(float(arrival.group(1)))
    print(f"{name}: 32 reports, worst max data arrival {max(arrivals):.3f} ns")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("lib_dir", type=Path, help="directory with the Sky130 HD .lib files")
    libs = parser.parse_args().lib_dir.resolve()
    os.chdir(ROOT)
    OUT.mkdir(parents=True, exist_ok=True)
    corners = [libs / f"sky130_fd_sc_hd__{corner}.lib" for corner in CORNERS]
    for lib in corners:
        if not lib.is_file():
            parser.error(f"missing {lib}")
    map_top(corners[1])
    for lib in corners:
        for load in (0.03, 0.1, 0.5):
            for io in (0, 4):
                measure(lib, load, io)
    measure(corners[0], 0.03, 0, negative=True)


if __name__ == "__main__":
    main()
