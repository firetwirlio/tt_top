"""Drive the real SPI host frames with the repository's reference controller and mapper."""
from dataclasses import replace
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from psumodel import gains
from psumodel.adc import AdcModel
from psumodel.controller import CvCcController
from psumodel.dpwm import BB, BOOST, BUCK, ModeMapper
from psumodel.params import Adc, Controller


def run(binary, cadence, *, sim_args=(), report_line=None, v_gains=None, boost_trim=None):
    """Run a startup in boost, a load step, then a return to buck."""
    model = AdcModel(Adc(bits=12, v_fs=16.5, i_fs=4.0))

    def scaled(gain_set):
        return {mode: replace(gain, ki=gain.ki * cadence) for mode, gain in gain_set.items()}

    config = Controller(v_gains=scaled(gains.V_GAINS if v_gains is None else v_gains), i_gains=scaled(gains.I_GAINS),
                        ss_rate=8 * cadence)
    control = CvCcController(config, iset=3072)
    mapper = ModeMapper()
    line_start = 12000 if "+release_load" in sim_args else 10000
    modes = []
    completed = False
    with subprocess.Popen([binary, f"+k={cadence}", *sim_args], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          text=True, bufsize=1) as proc:
        for line in proc.stdout:
            if line.startswith("ADC "):
                _, k, v, i = line.split()
                if "+pause_line" in sim_args and line_start <= int(k) * cadence < line_start + 2000:
                    proc.stdin.write("0 0\n")
                    proc.stdin.flush()
                    continue
                target = 15.0 if int(k) * cadence < line_start else 12.0
                control.vset = min(model.voltage_setpoint_ceiling(), int(4096 * target / 16.5))
                if boost_trim is not None and mapper.mode == BOOST:
                    u = control.step(int(v), int(i), mapper.mode, cv_trim=boost_trim(int(i)))
                else:
                    u = control.step(int(v), int(i), mapper.mode)
                mode = mapper.update_mode(u)
                if not modes or mode != modes[-1]:
                    modes.append(mode)
                d1, d2 = mapper.duties(u)
                proc.stdin.write(f"{d1} {d2}\n")
                proc.stdin.flush()
            elif line.startswith("HOST_RESET") and "+pause_line" in sim_args:
                control = CvCcController(config, iset=3072)
                mapper = ModeMapper()
            elif line.startswith("EXPECTED_OVP "):
                print(line, end="")
                phase = line.split()[1]
                if f"+expect_ovp={phase}" not in sim_args:
                    raise RuntimeError(f"unexpected OVP control: {line.strip()}")
                if report_line is not None:
                    report_line(line)
                completed = True
            elif line.startswith("QUALIFY ") and report_line is not None:
                report_line(line)
            elif line.startswith("SUMMARY "):
                _, rate, high, minimum, low, q1_clocks, frames, status = line.split()
                print(f"K={rate} high={high} V low={low} V min_after_step={minimum} V "
                      f"Q1_max={q1_clocks} clocks frames={frames} STATUS={status}; modes={modes}")
                if int(status) != 0 or int(frames) < 15999 or int(q1_clocks) > 238:
                    raise RuntimeError(f"unexpected drive, watchdog or ADC result: {line.strip()}")
                if abs(float(high) - 15.0) >= 0.117 or abs(float(low) - 12.0) >= 0.117:
                    raise RuntimeError(f"steady-state voltage outside tolerance: {line.strip()}")
                transitions = list(zip(modes, modes[1:]))
                if modes[0] != BUCK or modes[-1] != BUCK or (BB, BOOST) not in transitions:
                    raise RuntimeError(f"missing boost startup or buck return: {modes}")
                if "+pause_line" not in sim_args and (BOOST, BB) not in transitions:
                    raise RuntimeError(f"missing continuous transition out of boost: {modes}")
                completed = True
            else:
                print(line, end="")
    if proc.returncode or not completed:
        raise RuntimeError(f"simulator did not finish successfully ({proc.returncode})")


if __name__ == "__main__":
    for period_count in (10, 20):
        run(sys.argv[1], period_count)
