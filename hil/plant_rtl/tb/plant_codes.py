"""Physical value <-> port code for buckboost_plant (verifier side).

Written from the LSB table in docs/ai/contract-drafts/hil_plant.md only. All ports are
two's complement; a code is the physical value divided by the LSB, rounded to nearest.
"""
TCLK = 20e-9        # s, one plant step per 50 MHz clock

# port: (width in bits, fractional bits); LSB = 2^-frac
PORTS = {
    "vin": (27, 20), "v_d": (27, 20),
    "k_l": (18, 24), "k_c": (18, 24),          # dt/L (A/V/clk), dt/C (V/A/clk)
    "r_l": (18, 16), "esr": (18, 16),
    "g_load": (27, 20), "i_load": (27, 20),
    "il": (27, 20), "vc": (27, 20), "vout": (27, 20), "iout": (27, 20),
}

# Parameter inputs in the order the stimulus file and the testbench use.
PARAMS = ("vin", "v_d", "k_l", "k_c", "r_l", "esr", "g_load", "i_load")


def lsb(name):
    return 2.0 ** -PORTS[name][1]


def code_range(name):
    w = PORTS[name][0]
    return -(1 << (w - 1)), (1 << (w - 1)) - 1


def encode(name, value):
    code = int(round(value / lsb(name)))
    lo, hi = code_range(name)
    if not lo <= code <= hi:
        raise ValueError(f"{name} = {value} does not fit in {PORTS[name][0]} bits")
    return code


def decode(name, code):
    return code * lsb(name)


def param_codes(vin, r_load, i_load=0.0, L=22e-6, C=47e-6, rl=0.030, esr=0.010, vd=0.7):
    """Parameter codes (PARAMS order) for physical values; r_load = inf means g_load = 0."""
    g = 0.0 if r_load == float("inf") else 1.0 / r_load
    return (encode("vin", vin), encode("v_d", vd), encode("k_l", TCLK / L), encode("k_c", TCLK / C),
            encode("r_l", rl), encode("esr", esr), encode("g_load", g), encode("i_load", i_load))


def decode_params(codes):
    """{name: physical value} for a PARAMS-ordered code tuple."""
    return {n: decode(n, c) for n, c in zip(PARAMS, codes)}
