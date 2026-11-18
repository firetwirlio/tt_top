#!/usr/bin/env python3
"""Fast self-test for the Python reference model. Prints one @@CHECK line per test."""
import pathlib
import random
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from psumodel import gains  # noqa: E402
from psumodel.adc import AdcModel  # noqa: E402
from psumodel.controller import CvCcController, int_clamp, mode_gains  # noqa: E402
from psumodel.dpwm import BB, BOOST, BUCK, ModeMapper, dithered, leg_segments, period_segments  # noqa: E402
from psumodel.params import Adc, Controller, Format, Gains, Mapping, Timing  # noqa: E402
from psumodel.plant import ACTIVE, COMP  # noqa: E402
from psumodel.sim import Scenario, Simulator  # noqa: E402

ZERO = {m: Gains(0, 0) for m in (BUCK, BB, BOOST)}


class DpwmTests(unittest.TestCase):
    def test_dead_time_separates_hs_and_ls(self):
        for d in (0, 1, 3, 5, 6, 100, 244, 245, 249, 250):
            segs = leg_segments(d, 250, 5, 5)
            self.assertEqual(segs[0][0], 0)
            self.assertEqual(segs[-1][1], 250)
            for (_, e1, s1), (s2, _, st2) in zip(segs, segs[1:]):
                self.assertEqual(e1, s2)
                self.assertFalse({s1, st2} == {ACTIVE, COMP}, f"d={d}: no dead time between A and C")

    def test_dither_average(self):
        for duty16 in (16 * 100, 16 * 100 + 1, 16 * 100 + 7, 16 * 100 + 15):
            mean = sum(dithered(duty16, k, True) for k in range(16)) / 16
            self.assertAlmostEqual(mean, duty16 / 16)

    def test_mode_ratio_step_at_t2(self):
        # Accepted deviation (mode_fsm Q1/Q3, 2026-11-17): boost uses d1 = F - 16 and
        # d2 = u - F with no continuity offset, so M is no longer continuous at T2. It steps
        # from 0.9 / 0.8 = 1.125 (bb) to (3984/4000) / 0.9 = 1.1067 (boost): -1.63 %.
        m = ModeMapper()
        f = m.full
        self.assertEqual((m.t1, m.t2, m.h), (3600, 4400, 40))
        m.mode = BB
        self.assertEqual(m.duties(m.t2), (3600, 800))
        bb = ModeMapper.ratio(*m.duties(m.t2), f)
        m.mode = BOOST
        self.assertEqual(m.duties(m.t2), (3984, 400))
        step = ModeMapper.ratio(*m.duties(m.t2), f) / bb - 1
        self.assertAlmostEqual(step, -0.0163, places=4)

    def test_mode_duty_limits(self):
        # Q1 never on for a full period (d1 <= F - 16) and d2 <= 0.75 F, in every mode.
        rng = random.Random(7)
        for _ in range(10000):
            t = Timing(period=rng.randrange(32, 1024))
            m = ModeMapper(t, Mapping(buck_bb=rng.randrange(256), bb_boost=rng.randrange(256)))
            f = m.full
            u = rng.randrange(1 << 13)
            for mode in (BUCK, BB, BOOST):
                m.mode = mode
                d1, d2 = m.duties(u)
                self.assertTrue(0 <= d1 <= f - 16, (mode, u, d1, f))
                self.assertTrue(0 <= d2 <= f - (f >> 2), (mode, u, d2, f))

    def test_mode_force(self):
        m = ModeMapper(m=Mapping(mode_force=3))
        for u in (0, 3600, 8000):
            self.assertEqual(m.update_mode(u), BOOST)
        m.force = None                     # back to auto: resumes from the current mode
        self.assertEqual(m.update_mode(4400 - 41), BB)

    def test_mode_hysteresis(self):
        m = ModeMapper()
        m.update_mode(m.t1 + m.h + 1)
        self.assertEqual(m.mode, BB)
        m.update_mode(m.t1)
        self.assertEqual(m.mode, BB)
        m.update_mode(m.t1 - m.h - 1)
        self.assertEqual(m.mode, BUCK)

    def test_segments_cover_period(self):
        segs = period_segments(150, 40, Timing())
        self.assertEqual(sum(e - s for s, e, _, _ in segs), 250)


class AdcTests(unittest.TestCase):
    def test_quantization_and_alignment(self):
        a = AdcModel(Adc(bits=8))
        self.assertEqual(a.v_code(7.5), 128 << 4)
        self.assertEqual(a.v_code(-1.0), 0)
        self.assertEqual(a.v_code(99.0), 255 << 4)


class ControllerTests(unittest.TestCase):
    def test_min_select_and_tracking(self):
        g = {m: Gains(16, 16) for m in (BUCK, BB, BOOST)}
        c = CvCcController(Controller(v_gains=g, i_gains=g, ss_rate=4095), vset=2000, iset=1000)
        for _ in range(50):
            c.step(1500, 500, BUCK)        # both below target: CV limits (lower demand)
        self.assertFalse(c.cc_active)
        u = c.u
        c.step(1500, 1500, BUCK)           # current over ISET: CC takes over, u drops
        self.assertTrue(c.cc_active)
        self.assertLess(c.u, u)

    def test_output_clamped(self):
        c = CvCcController(Controller(v_gains={BUCK: Gains(255, 255)}, i_gains={BUCK: Gains(255, 255)},
                                      ss_rate=4095), vset=4095)
        for _ in range(2000):
            c.step(0, 0, BUCK)
        self.assertEqual(c.u, Format().u_max)

    def test_gain_boost_schedule(self):
        # Accepted deviation (cv_cc Q2, 2026-11-17): bb uses the buck gains (16, 8), not (8, 8);
        # GAIN_BOOST 0x11 gives boost (32, 4).
        self.assertEqual(gains.V_GAINS, {BUCK: Gains(16, 8), BB: Gains(16, 8), BOOST: Gains(32, 4)})
        self.assertEqual(mode_gains(5, 200, 0x23)[BOOST], Gains(40, 50))   # 5 << 3, 200 >> 2
        self.assertEqual(int_clamp(gains.INT_LIMIT), Format().int_limit)

    def test_baseline_gains_fit_registers(self):
        for d in (gains.V_GAINS, gains.I_GAINS):
            for g in d.values():
                self.assertTrue(CvCcController.fits(g, Format().gain_bits))


class PlantTests(unittest.TestCase):
    def test_open_loop_buck_ratio(self):
        tr = Simulator(Controller(v_gains=ZERO, i_gains=ZERO)).run(
            Scenario(periods=3000, vin=20.0, r_load=10.0, open_loop_u=0.6 * 4000))
        v = tr.vout[-200:].mean()
        self.assertTrue(11.0 < v < 12.0, v)     # 12 V ideal, minus dead-time and DCR losses

    def test_closed_loop_buck_regulates(self):
        ctrl = Controller(v_gains=dict(gains.V_GAINS), i_gains=dict(gains.I_GAINS))
        tr = Simulator(ctrl).run(Scenario(periods=3000, vin=20.0, vset=12.0, r_load=6.0))
        self.assertLess(abs(tr.vout[-300:].mean() - 12.0), 0.1)


class CheckResult(unittest.TextTestResult):
    def addSuccess(self, test):
        super().addSuccess(test)
        print(f"@@CHECK model.{test._testMethodName} PASS")

    def addFailure(self, test, err):
        super().addFailure(test, err)
        print(f"@@CHECK model.{test._testMethodName} FAIL")

    def addError(self, test, err):
        super().addError(test, err)
        print(f"@@CHECK model.{test._testMethodName} FAIL")


if __name__ == "__main__":
    suite = unittest.defaultTestLoader.loadTestsFromModule(sys.modules[__name__])
    result = unittest.TextTestRunner(resultclass=CheckResult, stream=sys.stderr, verbosity=0).run(suite)
    sys.exit(0 if result.wasSuccessful() else 1)
