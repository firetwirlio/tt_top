"""Exercise multiplicity on the two levels of the extracted reference netlist."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from check_reference import layout_devices


class MultiplicityTest(unittest.TestCase):
    def devices(self, cap="", bank="", resistor=""):
        spice = f""".subckt sky130_fd_pr__bank p n
Xcap p n sky130_fd_pr__cap_mim_m3_1 w=14 l=30 {cap}
.ends
.subckt sar_ref vdd vref vss
XC1 vref vss sky130_fd_pr__bank {bank}
XR1 vdd vref vss sky130_fd_pr__res_xhigh_po_0p35 l=2.07 {resistor}
.ends
"""
        with TemporaryDirectory() as temp:
            path = Path(temp) / "reference.spice"
            path.write_text(spice)
            return layout_devices(path)

    def test_primitive_and_parent_multiplicity(self):
        devices = self.devices(cap="m=2", bank="m=3", resistor="mult=2")
        self.assertEqual(devices[("cap_mim_m3_1", "vref", "vss", 14, 30)], 6)
        self.assertEqual(devices[("res_xhigh_po_0p35", "vdd", "vref", "vss", 2.07)], 2)

    def test_equal_aliases_count_once(self):
        self.assertEqual(sum(self.devices(cap="MF=6 M=6", resistor="mult=2 m=2").values()), 8)

    def test_unknown_or_ambiguous_multiplicity(self):
        for value in ("mf=2 m=3", "m=0", "m=2.5", "m=nan", "m={copies}", "multipler=2"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                self.devices(cap=value)


if __name__ == "__main__":
    unittest.main()
