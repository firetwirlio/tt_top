"""Qualify boost load-step response using the register-level reference host and FPGA plant."""
import argparse
import math
import sys
from dataclasses import dataclass, replace
from pathlib import Path

# Run as a script beside first_numbers.py, using the same libraries as the bench.
sys.path.insert(0, str(Path(__file__).resolve().parent / "tests" / "boost_loop"))
from host import run
from psumodel import gains
from psumodel.adc import AdcModel
from psumodel.params import Adc


@dataclass(frozen=True)
class Response:
    settled_mean: float
    minimum: float
    settling_ms: float
    startup_peak: float
    load_peak: float

    @classmethod
    def from_report(cls, line):
        tag, *fields = line.split()
        if tag != "QUALIFY" or len(fields) != 5:
            raise ValueError(f"unexpected simulator report {line!r}")
        return cls(*map(float, fields))

    def checks(self):
        # Proposed Q8 limits in docs/reviews/2026-11-20/pdr-cdr.md.
        return {
            "final_16_period_mean": abs(self.settled_mean - 15.0) <= 0.117,
            "load_step_dip": 15.0 - self.minimum <= 2.2,
            "settling_time": self.settling_ms <= 5.0,
        }


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("simulator", type=Path, help="Vtb_boost_loop built with tests/boost_loop/run.sh")
    p.add_argument("--kp", type=int, default=gains.V_GAINS["boost"].kp)
    p.add_argument("--ki", type=int, default=gains.V_GAINS["boost"].ki,
                   help="per-PWM-period integral coefficient, scaled by the host cadence")
    p.add_argument("--kd", type=int, default=gains.V_GAINS["boost"].kd)
    p.add_argument("--load-feedforward", type=int, default=0, metavar="COUNTS_PER_AMP",
                   help="experimental boost CV command offset per amp of measured load")
    p.add_argument("--cap-uf", type=float, default=47.0, help="effective output capacitance in µF")
    p.add_argument("--ind-uh", type=float, default=22.0, help="effective inductance in µH")
    p.add_argument("--load-phase", type=int, default=0, metavar="PWM_PERIODS",
                   help="offset the load increase within the host update interval")
    p.add_argument("--ovp-write", type=lambda v: int(v, 0),
                   help="program this reachable OVP_LIM value over SPI before enabling")
    p.add_argument("--cadence", nargs="+", type=int, choices=(10, 20), default=(10, 20),
                   help="PWM periods per host update (default: both)")
    p.add_argument("--expect-ovp", choices=("load", "release", "return"),
                   help="check that the selected phase ends in a hardware OVP shutdown")
    p.add_argument("--release-load", action="store_true",
                   help="apply a 90% to 10% boost load release at 50 ms, then wait 10 ms before the line slew")
    p.add_argument("--pause-line", action="store_true",
                   help="run a separate test with gates disabled during the scripted input slew")
    args = p.parse_args()
    sim_args = ["+qualify"]
    # At 50 MHz, the signed 18-bit plant inputs encode (20 ns / L or C) * 2^24.
    for opt, value in (("cap_uf", args.cap_uf), ("ind_uh", args.ind_uh)):
        if not math.isfinite(value) or value <= 0:
            p.error(f"{opt} must be finite and positive")
        code = round((0.02 / value) * (1 << 24))
        if not 1 <= code < (1 << 17):
            p.error(f"{opt} is outside the HIL plant coefficient range")
        sim_args.append(f"+{opt}_code={code}")
    if not 0 <= args.load_phase < min(args.cadence):
        p.error("--load-phase must be inside each selected host cadence")
    sim_args.append(f"+load_phase={args.load_phase}")
    if args.release_load:
        sim_args.append("+release_load")
    if args.expect_ovp:
        if args.expect_ovp == "release" and not args.release_load:
            p.error("--expect-ovp release requires --release-load")
        if args.ovp_write is None:
            p.error("--expect-ovp requires a programmed threshold")
        sim_args.append(f"+expect_ovp={args.expect_ovp}")
    if args.pause_line:
        sim_args.append("+pause_line")
    if args.ovp_write is not None:
        sensor = AdcModel(Adc(bits=12, v_fs=16.5, i_fs=4.0))
        ceiling = sensor.voltage_setpoint_ceiling(args.ovp_write)
        if int(4096 * 15.0 / 16.5) > ceiling:
            p.error("15 V test setpoint exceeds the chosen OVP ceiling")
        sim_args.append(f"+ovp_write={args.ovp_write}")
    if not all(0 <= coefficient <= 255 for coefficient in (args.kp, args.ki, args.kd)):
        p.error("unscaled coefficients must be integers from 0 through 255")
    trial_gains = dict(gains.V_GAINS)
    trial_gains["boost"] = replace(trial_gains["boost"], kp=args.kp, ki=args.ki, kd=args.kd)
    def boost_trim(current_code):
        # The bench ADC is 4 A at code 4096. The reference duty command uses
        # 1/16 clock units; at a period of 250, 200 command units are 5%.
        return round(args.load_feedforward * current_code * 4 / 4096)

    passed = True
    for cadence in args.cadence:
        records = []
        run(str(args.simulator.resolve()), cadence, sim_args=sim_args,
            report_line=records.append, v_gains=trial_gains, boost_trim=boost_trim)
        if len(records) != 1:
            raise RuntimeError("expected exactly one physical-voltage qualification report")
        if args.expect_ovp:
            fields = records[0].split()
            if fields[:2] != ["EXPECTED_OVP", args.expect_ovp]:
                raise RuntimeError(f"expected {args.expect_ovp} OVP shutdown, got {records[0]!r}")
            print(f"@@CHECK fw.boost.k{cadence}.expected_{args.expect_ovp}_ovp PASS")
            continue
        response = Response.from_report(records[0])
        checks = response.checks()
        print(f"K={cadence} terminal_mean={response.settled_mean:.3f} V "
              f"dip={15.0-response.minimum:.3f} V settle={response.settling_ms:.3f} ms "
              f"startup_peak={response.startup_peak:.3f} V load_peak={response.load_peak:.3f} V")
        for name, ok in checks.items():
            print(f"@@CHECK fw.boost.k{cadence}.{name} {'PASS' if ok else 'FAIL'}")
        passed &= all(checks.values())
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
