"""Model parameters. Baseline values from docs/power-system.md Part 1 and docs/architecture.md."""
from dataclasses import dataclass, field


@dataclass(frozen=True)
class Plant:
    L: float = 22e-6        # H
    C: float = 47e-6        # F
    esr: float = 0.010      # ohm, output cap ESR (output only, not in the state equations)
    rl: float = 0.030       # ohm, inductor DCR + switch on-resistance
    vd: float = 0.7         # V, body-diode drop during dead time


@dataclass(frozen=True)
class Timing:
    fclk: float = 50e6      # TT clock
    period: int = 250       # PWM_PERIOD counts (200 kHz)
    dt_rise: int = 5        # DEADTIME.rise counts
    dt_fall: int = 5        # DEADTIME.fall counts
    dither: bool = True     # CTRL.dither_en

    @property
    def tclk(self):
        return 1.0 / self.fclk

    @property
    def tsw(self):
        return self.period / self.fclk


@dataclass(frozen=True)
class Adc:
    """One ADC path (SAR model or external ADC). Codes are normalized to 12 bits (left-aligned)."""
    bits: int = 8
    v_fs: float = 15.0      # V at full-scale code
    i_fs: float = 3.0       # A at full-scale code
    conv_clks: int = 13     # clk per conversion (tt06-sar ~4 MS/s -> ~250 ns)
    sample_point: int = 125 # ADC_CFG.sample_point: clk counts into the period for ch0 (Vout)
    offset_lsb: float = 0.0 # offset error, native LSB
    gain_err: float = 0.0   # relative gain error
    noise_lsb: float = 0.0  # rms noise, native LSB
    seed: int = 1


@dataclass(frozen=True)
class Mapping:
    """Mode FSM registers (docs/ai/contract-drafts/mode_fsm.md). Integers; see dpwm.ModeMapper.

    With period 250: T1 = 16 * (250 - 25) = 3600 (90 %), T2 = T1 + 16 * 50 = 4400 (110 %)."""
    buck_bb: int = 25           # MODE_HYST.buck_bb: buck-leg off margin in bb mode, clk counts
    bb_boost: int = 50          # MODE_HYST.bb_boost: boost-leg duty span of the bb region, clk counts
    hyst: int = 40              # HYST generic: mode hysteresis, u-LSB (1 % of 16 * 250)
    mode_force: int = 0         # CTRL.mode_force: 0 auto, 1 buck, 2 bb, 3 boost


@dataclass(frozen=True)
class Gains:
    """Fixed-point PI(D) gains for one loop in one mode. Applied as (k * e) >> shift."""
    kp: int
    ki: int
    kd: int = 0


@dataclass(frozen=True)
class Format:
    """Fixed-point format of the controller (to be frozen in regmap.yaml)."""
    kp_shift: int = 8       # u-LSB per code = KP / 2^kp_shift
    ki_shift: int = 12      # u-LSB per code per period = KI / 2^ki_shift
    kd_shift: int = 6
    gain_bits: int = 8      # register width of KP/KI/KD
    int_limit: int = 7000   # integrator clamp, u-LSB = 2 * INT_LIMIT register (cv_cc contract)
    u_max: int = 7000       # max controller output, u-LSB (D2 = 0.75 in boost: 4000 + 3000)


@dataclass(frozen=True)
class Controller:
    fmt: Format = field(default_factory=Format)
    # Gain sets per mode: {"buck"|"bb"|"boost": Gains}
    v_gains: dict = field(default_factory=dict)
    i_gains: dict = field(default_factory=dict)   # legacy CC loop only (cv_only = False)
    cv_only: bool = True    # silicon (D-20261118-area-cuts); False = legacy CV/CC min-select
    ss_rate: int = 8        # SS_RATE: VSET ramp, codes per period
    compute_clks: int = 100 # serial-MAC time after the last conversion
