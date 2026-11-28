"""Firmware constant current (D-20261118-area-cuts): the silicon is CV-only, so the host MCU
reads the external ADC (ADC_I / EXT_I, and EXT_V from the same pair) every few PWM periods and
lowers VSET to keep Iout <= a limit. This module models that firmware loop in register codes.

Timing per poll (one poll every `poll` periods, at period k with k % poll == 0):
  - the values read are the external ADC pair from period k - read_lag (the pair is ready
    about 325 clk into the period after the sample, then the SPI register reads);
  - the new VSET lands `write_lag` periods later (compute + one SPI register write).
Defaults (poll 10, read_lag 2, write_lag 3): a 50 us host loop at 200 kHz, with the VSET
change applied about 15 periods after the sample it is based on.

Control laws, per poll (integers, as MCU firmware would do them; i, v, ILIM are 12-bit ext
ADC codes, VSET is the 12-bit VSET code, same scale as v):
  "ratio" (default): over the limit, VSET = min(VSET, v * ILIM / i), the voltage that would
      give ILIM into the present load if it were resistive. It is computed from the measured
      v, not from VSET, so it doesn't wind down while the CV loop is still slewing.
      Under the limit, VSET += (kup * (ILIM - i)) >> 8, up to the user's VSET.
  "int": VSET += (k * (ILIM - i)) >> 8 with k = kdn over the limit (at least 1 code) and kup
      under it. A plain integrator on VSET; kept to show why "ratio" is the default (it
      winds VSET to 0 while the CV loop is still slewing down).
"""
from dataclasses import dataclass

from .adc import AdcModel
from .params import Adc


@dataclass(frozen=True)
class FirmwareCc:
    ilim: float = 2.0           # A, current limit
    poll: int = 10              # periods between reads
    read_lag: int = 2           # periods: ext ADC sample -> value seen by the read
    write_lag: int = 3          # periods: read -> VSET write applied
    law: str = "ratio"          # "ratio" or "int" (see the module docstring)
    kdn: int = 96               # "int" only: VSET codes per ADC_I code over the limit, /256
    kup: int = 32               # VSET codes per ADC_I code under the limit, /256
    adc: Adc = Adc(bits=12)     # the external ADC (same full scales as the SAR model; 12 bits)


class FirmwareCcState:
    """Runs alongside Simulator.run: `applied` is the VSET code in effect; call step() once per
    period with that period's Vout and Iout."""

    def __init__(self, fw: FirmwareCc):
        if fw.law not in ("ratio", "int"):
            raise ValueError("law must be 'ratio' or 'int'")
        self.fw = fw
        self.adc = AdcModel(fw.adc)
        self.ilim_code = min(4095, int(fw.ilim / fw.adc.i_fs * 4096))
        self.hist = []          # (v_code, i_code) per period
        self.writes = []        # (period to apply, vset code)
        self.vset = None        # firmware's VSET (code); None until the first period
        self.applied = None

    def step(self, k, v_volts, i_amps, vset_user):
        """Period k is done; vset_user is the user's CV target code. Updates `applied` for
        the next controller update."""
        fw = self.fw
        self.hist.append((self.adc.v_code(v_volts), self.adc.i_code(i_amps)))
        if self.vset is None:
            self.vset = self.applied = vset_user
        if k % fw.poll == 0 and k >= fw.read_lag:
            v, i = self.hist[k - fw.read_lag]
            e = self.ilim_code - i
            new = self.vset
            if e < 0:
                if fw.law == "ratio":
                    new = min(new, v * self.ilim_code // i)
                else:
                    new += min(-1, (fw.kdn * e) >> 8)
            elif e > 0:
                new += (fw.kup * e) >> 8
            self.vset = max(0, min(vset_user, new))
            self.writes.append((k + fw.write_lag, self.vset))
        while self.writes and self.writes[0][0] <= k:
            self.applied = self.writes.pop(0)[1]
        # A lower user VSET applies at once (firmware writes min(user, CC target)).
        self.applied = min(self.applied, vset_user)
        self.vset = min(self.vset, vset_user)
