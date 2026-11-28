"""Waveform parser regressions. Run with python3 -m unittest discover -s analog/sim/sar."""
import tempfile
import unittest
from pathlib import Path

from replay import VOLTAGES, check_transfer, read_conversions


class FullPeriodTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.waveform = Path(temp.name) / "probe.dat"

    def fixture(self, *, extra_done=False, corrupt_data=False, swapped_labels=False, nan=False):
        labels = ["time", "v(cks)", "v(ip)", "v(done)", "v(xdut.ref)"]
        labels += [f"v(d{i})" for i in range(8)]
        if swapped_labels:
            labels[-2], labels[-1] = labels[-1], labels[-2]
        lines = [" ".join(labels)]
        previous_bits = [0] * 8
        for i, voltage in enumerate(VOLTAGES):
            code = round(voltage * 100)
            # 0.85 V crosses the 0.8 V receiver threshold at the 1.60 V rail.
            bits = [0.85 if ((code ^ 0x7f) >> bit) & 1 else 0 for bit in range(8)]
            for offset in (-10, 0, 1, 40, 41, 310, 321, 322, 2999, 3000, 3001, 4900):
                time = (2000 + 5000*i + offset) * 1e-9
                clk = 0 if 1 <= offset <= 321 else 1.6
                done = 1.6 if 41 <= offset <= 321 else 0
                if extra_done and i == 1 and offset == 3000:
                    done = 1.6
                data = list(previous_bits if offset <= 40 else bits)
                if corrupt_data and i == 1 and offset == 3000:
                    data[0] = 1.6 if data[0] == 0 else 0
                if nan and i == 1 and offset == 3000:
                    data[1] = float("nan")
                row = [time, clk, voltage, done, 1.1, *data]
                lines.append(" ".join(map(str, row)))
            previous_bits = bits
        self.waveform.write_text("\n".join(lines) + "\n")

    def read(self):
        return read_conversions(self.waveform, "ss_100C_1v60")

    def test_full_cycle_and_rail_relative_threshold(self):
        self.fixture()
        self.assertEqual([r["mapped_code"] for r in self.read()], [round(v*100) for v in VOLTAGES])

    def test_resistive_source_records_actual_pin_voltage(self):
        self.fixture()
        header, *body = self.waveform.read_text().splitlines()
        lines = [header + " v(vsource)"]
        for line in body:
            row = line.split()
            row.append(row[2])
            row[2] = "0.79"
            lines.append(" ".join(row))
        self.waveform.write_text("\n".join(lines) + "\n")
        rows = read_conversions(self.waveform, "ss_100C_1v60", source_ohms=50000)
        self.assertEqual([r["mapped_code"] for r in rows], [round(v*100) for v in VOLTAGES])
        self.assertTrue(all(r["pin_at_sample_V"] == 0.79 for r in rows))

    def test_extra_done_during_reacquisition(self):
        self.fixture(extra_done=True)
        with self.assertRaisesRegex(ValueError, "expected one DONE pulse"):
            self.read()

    def test_data_glitch_between_read_and_next_conversion(self):
        self.fixture(corrupt_data=True)
        with self.assertRaisesRegex(ValueError, "data changed after"):
            self.read()

    def test_wrong_bit_assignment(self):
        self.fixture(swapped_labels=True)
        with self.assertRaisesRegex(ValueError, "Unexpected SAR voltage traces"):
            self.read()

    def test_nonfinite_data(self):
        self.fixture(nan=True)
        with self.assertRaisesRegex(ValueError, "nonfinite waveform"):
            self.read()


class TransferTest(unittest.TestCase):
    def test_interior_and_repeated_inputs(self):
        # An endpoint dictionary would discard the earlier incorrect 0.70 V conversion.
        rows = [dict(corner="ss", input_V=v, mapped_code=code)
                for v, code in ((0.70, 169), (1.20, 142), (1.45, 162), (0.70, 90))]
        with self.assertRaisesRegex(ValueError, "reversed transfer"):
            check_transfer(rows, reference_points=False)

    def test_nominal_reference_remains_required(self):
        rows = [dict(corner="tt", input_V=v, mapped_code=code)
                for v, code in ((0.80, 93), (1.60, 142), (0.70, 85), (1.45, 151))]
        with self.assertRaisesRegex(ValueError, "Reference code mismatch"):
            check_transfer(rows, reference_points=True)


if __name__ == "__main__":
    unittest.main()
