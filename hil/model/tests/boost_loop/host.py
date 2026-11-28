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
    modes = []
    completed = False
    with subprocess.Popen([binary, f"+k={cadence}", *sim_args], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          text=True, bufsize=1) as proc:
        for line in proc.stdout:
            if line.startswith("ADC "):
                _, k, v, i = line.split()
                target = 15.0 if int(k) * cadence < 10000 else 12.0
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
            elif line.startswith("QUALIFY ") and report_line is not None:
                report_line(line)
            elif line.startswith("SUMMARY "):
                _, rate, high, minimum, low, q1_clocks, frames, status = line.split()
                print(f"K={rate} high={high} V low={low} V min_after_step={minimum} V "
                      f"Q1_max={q1_clocks} clocks frames={frames} STATUS={status}; modes={modes}")
                assert int(status) == 0 and int(frames) >= 15999 and int(q1_clocks) <= 238
                assert abs(float(high) - 15.0) < 0.117 and abs(float(low) - 12.0) < 0.117
                assert BOOST in modes and modes[0] == BUCK and modes[-1] == BUCK
                assert (BB, BOOST) in zip(modes, modes[1:]) and (BOOST, BB) in zip(modes, modes[1:])
                completed = True
            else:
                print(line, end="")
    if proc.returncode or not completed:
        raise RuntimeError(f"simulator did not finish successfully ({proc.returncode})")


if __name__ == "__main__":
    for period_count in (10, 20):
        run(sys.argv[1], period_count)
