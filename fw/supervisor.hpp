// Portable host-side supervision for the round-three externally controlled PSU.
// Port contract and pin assignments are in fw/README.md.
#ifndef TTSKY26D_SUPERVISOR_HPP
#define TTSKY26D_SUPERVISOR_HPP

#include <stdint.h>
#include "../rtl/regmap/gen/regmap.h"

namespace psu {

enum class Sensor { external, sar };
enum class State { idle, prepared, rising, running, stopped };
struct Edge { uint64_t count, tick; };
struct Pair { uint16_t voltage, current; };
struct Timing {
    uint16_t period, sample_point;
    uint8_t sar_div;
    bool use_sar;
    uint16_t min_acquisition;  // Board-qualified minimum SAR sampling clocks.
};
struct Limits {
    uint16_t ovp, ocp, uvp, arm_above;  // External ADC codes, not physical units.
    uint32_t maximum_age;              // Core clocks, includes conversion/readout latency.
};

// Check each 10.4 command at the largest carry the dither accumulator can produce.
inline bool valid_live_duties(uint16_t buck, uint16_t boost, uint16_t period,
                              uint8_t rise, uint8_t fall) {
    if (period == 0 || period > REG_PWM_PERIOD_PERIOD_MASK ||
        rise == 0 || rise > 31 || fall == 0 || fall > 31 || fall >= period) return false;
    const unsigned max_count = period - fall;
    return (unsigned(buck) + 15) / 16 <= max_count &&
           (unsigned(boost) + 15) / 16 <= max_count;
}

struct SarCalibration {
    uint8_t low_code, high_code;
    uint32_t low_mv, high_mv;          // Known voltages at the regulated board output.

    bool millivolts(uint8_t code, uint32_t &mv) const {
        if (high_code <= low_code || high_mv <= low_mv ||
            code < low_code || code > high_code) return false;
        const uint32_t span = high_code - low_code;
        mv = low_mv + ((uint64_t)(code - low_code) * (high_mv - low_mv) + span / 2) / span;
        return true;
    }
};

template <class Port> class Supervisor {
    Port &port;
    State mode = State::idle;
    Timing timing{};
    Limits limits{};
    uint16_t control = 0;
    uint64_t external_baseline = 0, sar_baseline = 0;
    uint64_t startup_tick = 0;
    uint32_t startup_budget = 0;

    bool stop() {
        // Operates independently of host SPI, even if the last transfer failed halfway.
        port.hold_off();
        mode = State::stopped;
        return false;
    }
    bool set(uint8_t addr, uint16_t value) {
        uint16_t readback;
        return port.write(addr, value) && port.read(addr, readback) && readback == value;
    }
    bool fault_free() {
        uint16_t flags;
        return port.read(REG_STATUS_ADDR, flags) && flags == 0;
    }

    bool snapshot(Sensor source, uint16_t &v, uint16_t &i, uint32_t budget) {
        const uint64_t start = port.now();
        uint64_t &baseline = source == Sensor::external ? external_baseline : sar_baseline;
        while (port.now() - start < budget) {
            const Edge a = port.edge(source);
            if (a.count != baseline && port.now() - a.tick <= limits.maximum_age) {
                uint16_t voltage, current = 0;
                if (!port.read(source == Sensor::external ? REG_EXT_V_ADDR : REG_SAR_V_ADDR, voltage) ||
                    (source == Sensor::external && !port.read(REG_EXT_I_ADDR, current))) return false;
                const Edge b = port.edge(source);
                const uint64_t now = port.now();
                if (a.count == b.count && now - b.tick <= limits.maximum_age &&
                    now - start <= budget) {
                    baseline = b.count;
                    v = voltage;
                    i = current;
                    return true;
                }
            }
            port.delay(1);
        }
        return false;
    }

public:
    explicit Supervisor(Port &io) : port(io) {}
    State state() const { return mode; }

    // Always disables switching. It never clears fault flags or releases a board inhibit.
    bool prepare(const Timing &t, const Limits &l) {
        // The default external ADC needs 32 * 2 * DIV clocks for data, plus framing
        // and the documented strobe/valid latencies. Use DIV=3 for this candidate.
        constexpr unsigned min_period = 2 + 3 + 32 * 2 * 3 + 3 + 4 + 1;
        const unsigned sar_low = 16 + 2 * (unsigned)t.sar_div;
        if (mode == State::stopped || t.period < min_period || t.period > REG_PWM_PERIOD_PERIOD_MASK ||
            t.sample_point >= t.period || t.sar_div > 15 ||
            (t.use_sar && (t.min_acquisition == 0 || sar_low + t.min_acquisition > t.period)) ||
            l.maximum_age == 0 || l.uvp == 0 || l.ovp >= 0xff0 || l.ocp >= 0xff0 ||
            ((l.uvp | l.ovp | l.ocp) & 15) != 0 || l.arm_above < l.uvp ||
            l.arm_above > (l.ovp | 15)) return stop();
        if (!port.read(REG_CTRL_ADDR, control)) return stop();
        control &= REG_CTRL_DITHER_EN_MASK;
        if (!set(REG_CTRL_ADDR, control) || port.enabled() || !fault_free()) return stop();

        // Separate old and new sample windows. Disabling gates alone doesn't stop the ADCs.
        if (!set(REG_ADC_CFG_ADDR, 0)) return stop();
        port.delay(2 * REG_PWM_PERIOD_PERIOD_MASK + 64);
        if (!set(REG_PWM_PERIOD_ADDR, t.period) ||
            !set(REG_DUTY_BUCK_ADDR, 0) || !set(REG_DUTY_BOOST_ADDR, 0) ||
            !set(REG_OVP_LIM_ADDR, l.ovp) || !set(REG_OCP_LIM_ADDR, l.ocp) ||
            !set(REG_UVP_LIM_ADDR, 0)) return stop();
        port.delay(2 * REG_PWM_PERIOD_PERIOD_MASK);
        const uint16_t cfg = t.sample_point | (uint16_t(t.sar_div) << REG_ADC_CFG_SAR_DIV_LSB) |
                             (t.use_sar ? REG_ADC_CFG_CH_EN_MASK : 0);
        if (!set(REG_ADC_CFG_ADDR, cfg)) return stop();
        // Discard any in-flight external frame and first acquisition after enabling the SAR.
        port.delay(2 * t.period + 64);
        external_baseline = port.edge(Sensor::external).count;
        sar_baseline = port.edge(Sensor::sar).count;
        limits = l;
        timing = t;
        mode = State::prepared;
        return true;
    }

    bool read_external(Pair &pair, uint32_t budget) {
        if (mode == State::idle || mode == State::stopped) return false;
        return snapshot(Sensor::external, pair.voltage, pair.current, budget);
    }
    bool read_sar(uint16_t &code, uint32_t budget) {
        uint16_t unused;
        if (!timing.use_sar || mode == State::idle || mode == State::stopped) return false;
        if (snapshot(Sensor::sar, code, unused, budget)) return true;
        if (mode == State::rising || mode == State::running) return stop();
        return false;
    }

    bool read_sar_millivolts(const SarCalibration &calibration, uint32_t &mv, uint32_t budget) {
        uint16_t code;
        if (!read_sar(code, budget)) return false;
        if (calibration.millivolts(uint8_t(code), mv)) return true;
        if (mode == State::rising || mode == State::running) return stop();
        return false;
    }

    // The caller advances its soft-start controller between service() calls.
    bool start(uint32_t rise_deadline, uint32_t read_budget) {
        if (mode != State::prepared || rise_deadline == 0) return stop();
        Pair pair;
        if (!read_external(pair, read_budget) || !fault_free() ||
            pair.voltage > (limits.ovp | 15) || pair.current > (limits.ocp | 15)) return stop();
        startup_tick = port.now();
        startup_budget = rise_deadline;
        if (!port.write(REG_LOCK_ADDR, REG_UNLOCK_KEY) ||
            !set(REG_CTRL_ADDR, control | REG_CTRL_ENABLE_MASK) || !port.enabled()) return stop();
        mode = State::rising;
        return true;
    }

    bool service(Pair &pair, uint32_t read_budget) {
        if (mode != State::rising && mode != State::running) return false;
        if (!port.enabled() || !fault_free() || !read_external(pair, read_budget) ||
            pair.voltage > (limits.ovp | 15) || pair.current > (limits.ocp | 15)) return stop();
        if (mode == State::rising) {
            if (port.now() - startup_tick >= startup_budget) return stop();
            if (pair.voltage >= limits.arm_above) {
                if (!set(REG_UVP_LIM_ADDR, limits.uvp) || !port.enabled() ||
                    !fault_free() || port.now() - startup_tick >= startup_budget) return stop();
                mode = State::running;
            }
        }
        return true;
    }
};
} // namespace psu
#endif
