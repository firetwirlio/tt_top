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

    def v_code(self, v):
        return self.convert(v, self.p.v_fs)

    def i_code(self, i):
        return self.convert(i, self.p.i_fs)

    def v_from_code(self, code):
        return code / (1 << CODE_BITS) * self.p.v_fs

    def i_from_code(self, code):
        return code / (1 << CODE_BITS) * self.p.i_fs
