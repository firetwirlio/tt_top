#!/usr/bin/env python3
"""Run the merged contract benches on GHDL-synthesized RTL using Verilator."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[2]
CONFIGS = [
    ("core_top", {}, 70), ("dpwm", {}, 55), ("gate_safety", {}, 79),
    ("protect", {}, 61), ("regfile", {}, 51), ("spi_slave", {}, 23),
    ("sar_if", {"CODE_XOR": 127, "SAR_TIMEOUT": 64}, 39),
    ("sar_if", {"CODE_XOR": 0, "SAR_TIMEOUT": 64}, 37),
    ("sar_if", {"CODE_XOR": 255, "SAR_TIMEOUT": 54}, 37),
    ("spi_master", {"DIV": 3}, 23), ("spi_master", {"DIV": 4}, 23),
]
MARKER = re.compile(r"^@@CHECK\s+(\S+)\s+(PASS|FAIL)\b", re.MULTILINE)


def run(command, cwd, log, stdout=None, timeout=300):
    with log.open("w") as stream:
        try:
            result = subprocess.run(command, cwd=cwd, stdout=stdout or stream, stderr=stream,
                                    timeout=timeout)
        except subprocess.TimeoutExpired as error:
            raise RuntimeError(f"{command[0]} timed out after {timeout}s; see {log}") from error
    if result.returncode:
        raise RuntimeError(f"{command[0]} exited {result.returncode}; see {log}")


def exercise(config, results):
    block, params, expected = config
    work = results / (block + "".join(f"_{v}" for v in params.values()))
    work.mkdir()
    dut = work / "dut.v"
    bench = "tb_" + block
    generics = [f"-g{k}={v}" for k, v in params.items()]
    with dut.open("w") as verilog:
        run(["ghdl", "--synth", "--std=08", f"--workdir={results / 'work'}",
             "--out=verilog", *generics, block], work, work / "synth.log", verilog)
    if params:
        # GHDL specializes the DUT. Keep exactly the same named parameter bindings
        # on its Verilog interface so the original SystemVerilog bench elaborates.
        header = ", ".join(f"parameter {k}={v}" for k, v in params.items())
        emitted, count = re.subn(r"^module " + block + r"\b", f"module {block} #({header})",
                                 dut.read_text(), flags=re.MULTILINE)
        if count != 1:
            raise RuntimeError(f"Expected one declaration of {block} in {dut}")
        dut.write_text(emitted)
    run(["verilator", "--binary", "--timing", "-Wno-fatal", "--build-jobs", "2",
         "--top-module", bench, *[f"-G{k}={v}" for k, v in params.items()], dut,
         ROOT / "rtl/tb" / block / f"{bench}.sv"], work, work / "compile.log", timeout=2400)

    for seed in (None, 11, 27):
        for reduced in ([False, True] if block == "core_top" else [False]):
            arguments = [work / "obj_dir" / ("V" + bench)]
            if seed is not None:
                arguments.append(f"+verilator+seed+{seed}")
            if reduced:
                arguments.append("+only16")
            if block == "dpwm":
                arguments.append(f"+vec={results / 'vectors.txt'}")
            log = work / f"{'reduced' if reduced else 'full'}-{seed or 'default'}.log"
            run(arguments, work, log)
            output = log.read_text()
            checks = MARKER.findall(output)
            if (len(checks) != (11 if reduced else expected)
                    or any(state != "PASS" for _, state in checks)
                    or not re.search(r"^tb: done", output, re.MULTILINE)):
                raise RuntimeError(f"Incomplete or failing checks; see {log}")
    return work.name


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, default=2, help="concurrent configurations")
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    output = ROOT / "build/portable-contracts"
    output.mkdir(parents=True, exist_ok=True)
    results = Path(tempfile.mkdtemp(prefix="run-", dir=output))
    print(f"Logs: {results}", flush=True)
    run(["git", "rev-parse", "HEAD"], ROOT, results / "commit.log")
    run(["ghdl", "--version"], ROOT, results / "ghdl-version.log")
    run(["verilator", "--version"], ROOT, results / "verilator-version.log")
    work = results / "work"
    work.mkdir()
    source_list = ROOT / "layout/digital/tt_um_cdbn_psu/sources.txt"
    sources = [ROOT / line.strip() for line in source_list.read_text().splitlines()
               if line.strip() and not line.lstrip().startswith("#")]
    run(["ghdl", "-a", "--std=08", *sources], work, results / "analysis.log")
    run([sys.executable, ROOT / "rtl/tb/dpwm/dpwm_vectors.py", results / "vectors.txt",
         "1000", "9"], results, results / "vectors.log")
    table = results / "register-table.log"
    run([sys.executable, ROOT / "rtl/tb/regfile/regfile_table.py", "--check"], ROOT, table)
    if MARKER.findall(table.read_text()) != [("regfile.tb_table_matches_regmap", "PASS")]:
        raise RuntimeError(f"Missing register table check; see {table}")
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        for name in pool.map(lambda c: exercise(c, results), CONFIGS):
            print(f"PASS {name}", flush=True)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError) as exc:
        sys.exit(str(exc))
