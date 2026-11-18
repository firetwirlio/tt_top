"""Baseline gains, in register form (cv_cc contract, accepted 2026-11-17).

Format: params.Format defaults (kp_shift 8, ki_shift 12, 8-bit gains). 8-bit SAR, 200 kHz,
50 MHz, 2-period control delay (sample at count 125 + 2 conversions + 100-clk MAC).
The tuner (design.tune) picked buck (16, 8), bb (8, 8), boost (32, 4) for a 10 -> 90 % load
step at each OP_POINTS entry. The regmap has one KP/KI pair per loop plus GAIN_BOOST, so bb runs
at the buck gains (16, 8) (checked in hil/model/README.md, finding 4) and boost is
(16 << 1, 8 >> 1) = (32, 4).
"""
from .controller import int_clamp, mode_gains

KP_V, KI_V = 16, 8
KP_I, KI_I = 16, 8          # legacy CC loop only (not in silicon since D-20261118-area-cuts)
GAIN_BOOST = 0x11           # GAIN_BOOST.scale: KP << 1, KI >> 1 in boost
INT_LIMIT = 3500            # INT_LIMIT.limit: clamp 2 * 3500 = 7000 u-LSB (Format.int_limit)

V_GAINS = mode_gains(KP_V, KI_V, GAIN_BOOST)
I_GAINS = mode_gains(KP_I, KI_I, GAIN_BOOST)
assert int_clamp(INT_LIMIT) == 7000
