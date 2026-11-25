"""Baseline gains picked by design.tune() (python3 hil/model/first_numbers.py --tune).

Format: params.Format defaults (kp_shift 8, ki_shift 12, 8-bit gains). 8-bit SAR, 200 kHz,
50 MHz, 2-period control delay (sample at count 125 + 2 conversions + 100-clk MAC).
Tuned for a 10 -> 90 % load step at each OP_POINTS entry.
"""
from .params import Gains

V_GAINS = {
    "buck": Gains(kp=16, ki=8),
    "bb": Gains(kp=8, ki=8),
    "boost": Gains(kp=32, ki=4),
}
I_GAINS = dict(V_GAINS)
