"""Load-current compensation may adjust voltage demand only within the current-loop ceiling."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from psumodel.controller import CvCcController
from psumodel.params import Controller, Gains


class VoltageCompensationTests(unittest.TestCase):
    def new_controller(self, iset=1000):
        unity = {"boost": Gains(kp=128, ki=0)}
        return CvCcController(Controller(v_gains=unity, i_gains=unity, ss_rate=4096),
                              vset=100, iset=iset)

    def test_trim_changes_voltage_demand(self):
        c = self.new_controller()
        self.assertEqual(c.step(0, 0, "boost", cv_trim=32), 82)
        self.assertFalse(c.cc_active)

    def test_positive_trim_cannot_exceed_current_demand(self):
        c = self.new_controller(iset=120)
        self.assertEqual(c.step(0, 0, "boost", cv_trim=1000), 60)
        self.assertTrue(c.cc_active)

    def test_negative_trim_cannot_underflow(self):
        c = self.new_controller()
        self.assertEqual(c.step(0, 0, "boost", cv_trim=-500), 0)


if __name__ == "__main__":
    unittest.main()
