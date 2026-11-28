#!/usr/bin/env python3
"""Fast self-test for the Python reference model. Prints one @@CHECK line per test."""
import math
import pathlib
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from psumodel import gains  # noqa: E402
from psumodel.adc import AdcModel  # noqa: E402
from psumodel.controller import CvCcController  # noqa: E402
from psumodel.dpwm import BB, BOOST, BUCK, ModeMapper, dithered, leg_segments, period_segments  # noqa: E402
from psumodel.params import Adc, Controller, Format, Gains, Mapping, Timing  # noqa: E402
from psumodel.plant import ACTIVE, COMP, DEAD, BuckBoostPlant  # noqa: E402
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

    def test_mode_ratio_continuous(self):
        m = ModeMapper()
        f = m.full
        m.mode = BB
        d1, d2 = m.duties(m.t2)
        bb = ModeMapper.ratio(d1, d2, f)
        m.mode = BOOST
        d1, d2 = m.duties(m.t2)
        self.assertAlmostEqual(bb, ModeMapper.ratio(d1, d2, f), places=2)

    def test_duty_caps_survive_dither_and_watchdog(self):
        for timing in (Timing(), Timing(period=17, dt_fall=1),
                       Timing(period=512), Timing(period=512, wdog_max=511)):
            mapper = ModeMapper(timing, Mapping(d_buck_hard=1.0, d_boost_max=1.0))
            limit = min(timing.period - max(1, timing.dt_fall), timing.wdog_max)
            for mode in (BUCK, BB, BOOST):
                mapper.mode = mode
                for u in (0, mapper.t1, mapper.t2, 16 * timing.period * 2):
                    for duty in mapper.duties(u):
                        for phase in range(16):
                            self.assertLessEqual(dithered(duty, phase, True), limit)

    def test_documented_boost_transition(self):
        mapper = ModeMapper()
        for u, mode in ((0, BUCK), (4100, BB), (6500, BOOST), (4100, BB), (0, BUCK)):
            self.assertEqual(mapper.update_mode(u), mode)
            d1, d2 = mapper.duties(u)
            self.assertLessEqual(d1, 3800)
            self.assertLessEqual(d2, 3000)
            if mode == BOOST:
                self.assertEqual(d1, 3800)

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


    def test_ovp_quantization_and_target_ceiling(self):
        for bits in range(1, 13):
            adc = AdcModel(Adc(bits=bits))
            stride = 1 << (12 - bits)
            ceiling = adc.voltage_setpoint_ceiling()
            self.assertEqual(ceiling % stride, 0)
            self.assertLess(ceiling, adc.v_code(15))
            self.assertLessEqual(ceiling, 0xFEF)
            with self.assertRaises(ValueError):
                adc.voltage_setpoint_ceiling(0xFFF)
        self.assertEqual(AdcModel().voltage_setpoint_ceiling(0xEA0), 0xEA0)
        self.assertEqual(AdcModel(Adc(bits=12)).voltage_setpoint_ceiling(0xEA0), 0xEAF)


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

    def test_baseline_gains_fit_registers(self):
        for d in (gains.V_GAINS, gains.I_GAINS):
            for g in d.values():
                self.assertTrue(CvCcController.fits(g, Format().gain_bits))


class PlantTests(unittest.TestCase):
    def test_blocked_diodes_hold_zero_and_cap_discharges_into_load(self):
        for buck, boost in ((DEAD, DEAD), (DEAD, COMP), (COMP, DEAD)):
            for load in (10.0, float("inf")):
                with self.subTest(buck=buck, boost=boost, load=load):
                    plant = BuckBoostPlant(vc0=12.0)
                    plant.step(buck, boost, 20.0, load, 0.0, 250, 20e-9)
                    self.assertEqual(plant.il, 0.0)
                    self.assertAlmostEqual(plant.vc, 12.0 * math.exp(-5e-6 / (load * plant.p.C)))

    def test_constant_current_load_releases_an_empty_capacitor(self):
        empty = BuckBoostPlant()
        empty.step(DEAD, DEAD, 20.0, float("inf"), 1.0, 250, 20e-9)
        self.assertEqual((empty.il, empty.vc, empty.iout(float("inf"), 1.0)), (0, 0, 0))
        tiny_charge = BuckBoostPlant(vc0=1e-4)
        tiny_charge.step(DEAD, DEAD, 20.0, float("inf"), 1.0, 250, 20e-9)
        self.assertLessEqual(abs(tiny_charge.vc), 20e-9 / tiny_charge.p.C)
        self.assertEqual(tiny_charge.iout(float("inf"), 1.0), 0)

    def test_diodes_stop_at_zero_and_allow_forward_bias(self):
        for current in (-0.03, 0.03):
            plant = BuckBoostPlant(il0=current, vc0=12.0)
            plant.step(DEAD, DEAD, 20.0, float("inf"), 0.0, 250, 20e-9)
            self.assertEqual(plant.il, 0.0)
        for vin, precharge, direction in ((20.0, 12.0, 1), (5.0, 12.0, -1)):
            plant = BuckBoostPlant(vc0=precharge)
            buck, boost = (ACTIVE, DEAD) if direction > 0 else (DEAD, COMP)
            plant.step(buck, boost, vin, float("inf"), 0, 5, 20e-9)
            self.assertGreater(direction * plant.il, 0)

    def test_esr_drop_follows_conducting_boost_diode(self):
        for current in (-2, 0, 2):
            plant = BuckBoostPlant(il0=current, vc0=12.0)
            cap_current = max(0, current) - 1.0
            self.assertAlmostEqual(plant.vout(DEAD, 12.0, 0.0), 12.0 + plant.p.esr * cap_current)

    def test_sample_pair_across_pwm_boundary(self):
        for point, spacing in ((0, 13), (235, 13), (236, 13), (237, 13),
                               (249, 13), (0, 250), (249, 251)):
            with self.subTest(point=point, spacing=spacing):
                sim = Simulator(Controller(v_gains=ZERO, i_gains=ZERO),
                                adc=Adc(sample_point=point, conv_clks=spacing))
                scenario = Scenario(periods=8, vc0=8, il0=1, r_load=6)
                with patch.object(CvCcController, "step", return_value=0) as step:
                    tr = sim.run(scenario)
                lag, current_clock = divmod(point + spacing, 250)
                self.assertEqual(tr.meta["current_sample_lag_periods"], lag)
                expected = BuckBoostPlant(vc0=8, il0=1)
                elapsed = 0
                for k, measured in enumerate(tr.iout):
                    if k < lag:
                        self.assertTrue(math.isnan(measured))  # no earlier frame exists
                        continue
                    when = k * 250 + current_clock
                    expected.step(COMP, COMP, 12, 6, 0, when - elapsed, 20e-9)
                    elapsed = when
                    self.assertAlmostEqual(measured, expected.iout(6, 0), places=9)
                self.assertEqual([call.args[:2] for call in step.call_args_list],
                                 list(zip(tr.v_code[:8-lag], tr.i_code[lag:])))
                scenario.open_loop_u = lambda k: 100 if k == 0 else 0
                applied = sim.run(scenario).u
                self.assertEqual(list(applied).count(100), 1)
                self.assertEqual(applied[sim.delay_periods()], 100)

    def test_missing_sample_strobe_is_reported(self):
        for point in (-1, 250, 1023):
            with self.assertRaisesRegex(ValueError, "sample strobe"):
                Simulator(Controller(), adc=Adc(sample_point=point)).run(Scenario(periods=1))
        for spacing in (-1, 0):
            with self.assertRaisesRegex(ValueError, "conv_clks"):
                Simulator(Controller(), adc=Adc(conv_clks=spacing)).run(Scenario(periods=1))

    def test_open_loop_buck_ratio(self):
        tr = Simulator(Controller(v_gains=ZERO, i_gains=ZERO)).run(
            Scenario(periods=3000, vin=20.0, r_load=10.0, open_loop_u=0.6 * 4000))
        v = tr.vout[-200:].mean()
        self.assertTrue(11.0 < v < 12.0, v)     # 12 V ideal, minus dead-time and DCR losses

    def test_fullscale_boost_target_preserves_feedback_headroom(self):
        ctrl = Controller(v_gains=dict(gains.V_GAINS), i_gains=dict(gains.I_GAINS))
        tr = Simulator(ctrl, adc=Adc(bits=8, v_fs=15.0)).run(
            Scenario(periods=8000, vin=5.0, vset=15.0, r_load=15.0 / 0.9))
        self.assertEqual(tr.mode[-1], BOOST)
        self.assertAlmostEqual(tr.vout[-16:].mean(), 15.0, delta=0.15)
        self.assertLess(tr.vmax.max(), 15.2)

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
