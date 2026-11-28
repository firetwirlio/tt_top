"""ADC model: bits, full scale, offset/gain error, noise. Output codes normalized to 12 bits."""
import random

from .params import Adc

CODE_BITS = 12


class AdcModel:
    def __init__(self, params=Adc()):
        if not 1 <= params.bits <= CODE_BITS:
            raise ValueError("bits must be 1..12")
        self.p = params
        self.rng = random.Random(params.seed)

    def convert(self, x, full_scale):
        """Native code for input x (same units as full_scale), then left-aligned to 12 bits."""
        p = self.p
        levels = 1 << p.bits
        raw = x / full_scale * levels * (1.0 + p.gain_err) + p.offset_lsb
        if p.noise_lsb:
            raw += self.rng.gauss(0.0, p.noise_lsb)
        code = min(max(int(raw), 0), levels - 1)   # truncating quantizer, like a SAR
        return code << (CODE_BITS - p.bits)

    def voltage_setpoint_ceiling(self, ovp_write=None):
        """Highest reachable target code below saturation, with a usable OVP trip.

        OVP compares strictly above (write[11:4] << 4) | 15. A full-scale
        reading must exceed that threshold. The regulator may target at most
        the last native code at or below it. This models setpoint preparation;
        real hardware still requires firmware to program the matching limit.
        """
        stride = 1 << (CODE_BITS - self.p.bits)
        top_code = (1 << CODE_BITS) - stride
        if ovp_write is None:
            # Largest effective register threshold strictly below top_code.
            effective = (top_code // 16) * 16 - 1
        else:
            if not 0 <= ovp_write < (1 << CODE_BITS):
                raise ValueError("OVP register write must fit in 12 bits")
            effective = ovp_write | 15
            if effective >= top_code:
                raise ValueError("OVP must be reachable before sensor saturation")
        return (effective // stride) * stride

    def v_code(self, v):
        return self.convert(v, self.p.v_fs)

    def i_code(self, i):
        return self.convert(i, self.p.i_fs)

    def v_from_code(self, code):
        return code / (1 << CODE_BITS) * self.p.v_fs

    def i_from_code(self, code):
        return code / (1 << CODE_BITS) * self.p.i_fs
