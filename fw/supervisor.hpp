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
struct GateTiming {
    uint8_t rise, fall;             // Dead time in core clocks.
    uint16_t watchdog_register;     // WDOG_MAX readback encoding, bits 11:4.
};
constexpr GateTiming reset_gate_timing{
    (REG_DEADTIME_RESET & REG_DEADTIME_RISE_MASK) >> REG_DEADTIME_RISE_LSB,
    (REG_DEADTIME_RESET & REG_DEADTIME_FALL_MASK) >> REG_DEADTIME_FALL_LSB,
    REG_WDOG_MAX_RESET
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
    // Round-two firmware boost clamp, expressed in 10.4 command units (3/4 * 16).
    return boost <= 12u * period &&
           (unsigned(buck) + 15) / 16 <= max_count &&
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
    GateTiming gates{};
    uint16_t control = 0;
    uint64_t external_baseline = 0, sar_baseline = 0;
    uint64_t startup_tick = 0;
    uint32_t startup_budget = 0;

    bool active() const { return mode == State::rising || mode == State::running; }
    bool stop() {
        // Operates independently of host SPI, even if the last transfer failed halfway.
        if (mode != State::stopped) port.hold_off();
        mode = State::stopped;
        return false;
    }
    static bool room(uint64_t elapsed, uint32_t limit, uint32_t reserve) {
        return elapsed < limit && reserve < limit - elapsed;
    }
    bool guard(Sensor source, uint32_t reserve) {
        if (!active()) return true;
        const Edge ext = port.edge(Sensor::external);
        const Edge sample = source == Sensor::sar ? port.edge(source) : ext;
        const uint64_t now = port.now();
        // Read the timer after the capture registers (an edge can arrive at any time).
        if (!ext.count || !sample.count ||
            !room(now - ext.tick, limits.maximum_age, reserve) ||
            !room(now - sample.tick, limits.maximum_age, reserve) ||
            (mode == State::rising && !room(now - startup_tick, startup_budget, reserve)))
            return stop();
        return true;
    }
    template <class Transfer> bool transfer(Sensor source, Transfer perform) {
        const uint32_t bound = port.spi_bound();
        if (!guard(source, bound)) return false;
        const uint64_t before = port.now();
        const bool ok = perform();
        if (active() && (!ok || port.now() - before > bound)) return stop();
        return ok && guard(source, 0);
    }
    bool read(uint8_t addr, uint16_t &word, Sensor source = Sensor::external) {
        return transfer(source, [&]{ return port.read(addr, word); });
    }
    bool write(uint8_t addr, uint16_t word) {
        return transfer(Sensor::external, [&]{ return port.write(addr, word); });
    }
    bool set(uint8_t addr, uint16_t value) {
        uint16_t readback;
        return write(addr, value) && read(addr, readback) && readback == value;
    }
    bool fault_free() {
        uint16_t flags;
        return read(REG_STATUS_ADDR, flags) && flags == 0;
    }

    bool snapshot(Sensor source, uint16_t &v, uint16_t &i, uint32_t budget) {
        const uint64_t start = port.now();
        uint64_t &baseline = source == Sensor::external ? external_baseline : sar_baseline;
        uint64_t skip_generation = baseline;
        const uint32_t frame_bound = port.spi_bound();
        const uint64_t sample_bound = uint64_t(frame_bound) * (source == Sensor::external ? 2 : 1);
        while (port.now() - start < budget) {
            if ((active() && !port.enabled()) || !guard(source, 0)) return false;
            const Edge a = port.edge(source);
            if (a.count != skip_generation && port.now() - a.tick <= limits.maximum_age) {
                const uint64_t elapsed = port.now() - start;
                if (elapsed >= budget || sample_bound > budget - elapsed) return false;
                uint16_t voltage, current = 0;
                if (!read(source == Sensor::external ? REG_EXT_V_ADDR : REG_SAR_V_ADDR, voltage, source))
                    return false;
                if (source == Sensor::external) {
                    const uint64_t used = port.now() - start;
                    if (used >= budget || frame_bound > budget - used || !read(REG_EXT_I_ADDR, current))
                        return false;
                }
                const Edge b = port.edge(source);
                const uint64_t now = port.now();
                if (active() && !port.enabled()) return false;
                if (a.count == b.count && now - b.tick <= limits.maximum_age &&
                    now - start <= budget) {
                    baseline = b.count;
                    v = voltage;
                    i = current;
                    return true;
                }
                // A torn read can repeat at the same carrier phase indefinitely. Start
                // the retry at the next captured edge to use a full conversion interval.
                skip_generation = b.count;
            }
            port.delay(1);
        }
        return false;
    }

public:
    explicit Supervisor(Port &io) : port(io) {}
    State state() const { return mode; }

    // Always disables switching. It never clears fault flags or releases a board inhibit.
    bool prepare(const Timing &t, const Limits &l, GateTiming g = reset_gate_timing) {
        // The default external ADC needs 32 * 2 * DIV clocks for data, plus framing
        // and the documented strobe/valid latencies. Use DIV=3 for this candidate.
        constexpr unsigned min_period = 2 + 3 + 32 * 2 * 3 + 3 + 4 + 1;
        const unsigned sar_low = 16 + 2 * (unsigned)t.sar_div;
        const uint64_t pair_bound = uint64_t(port.spi_bound()) * 2;
        if (mode == State::stopped || t.period < min_period || t.period > REG_PWM_PERIOD_PERIOD_MASK ||
            t.sample_point >= t.period || t.sar_div > 15 ||
            !valid_live_duties(0, 0, t.period, g.rise, g.fall) ||
            (g.watchdog_register & ~REG_WDOG_MAX_MAX_ON_MASK) != 0 ||
            (t.use_sar && (t.min_acquisition == 0 || sar_low + t.min_acquisition > t.period)) ||
            pair_bound == 0 || pair_bound >= t.period || pair_bound >= l.maximum_age ||
            l.uvp == 0 || l.ovp >= 0xff0 || l.ocp >= 0xff0 ||
            ((l.uvp | l.ovp | l.ocp) & 15) != 0 || l.arm_above < l.uvp ||
            l.arm_above > (l.ovp | 15)) return stop();
        if (!read(REG_CTRL_ADDR, control)) return stop();
        control &= REG_CTRL_DITHER_EN_MASK;
        if (!set(REG_CTRL_ADDR, control) || port.enabled()) return stop();
        mode = State::idle;
        if (!fault_free()) return stop();

        // Separate old and new sample windows. Disabling gates alone doesn't stop the ADCs.
        if (!set(REG_ADC_CFG_ADDR, 0)) return stop();
        port.delay(2 * REG_PWM_PERIOD_PERIOD_MASK + 64);
        const uint16_t deadtime = (uint16_t(g.fall) << REG_DEADTIME_FALL_LSB) |
                                  (uint16_t(g.rise) << REG_DEADTIME_RISE_LSB);
        if (!set(REG_DEADTIME_ADDR, deadtime) || !set(REG_WDOG_MAX_ADDR, g.watchdog_register) ||
            !set(REG_PWM_PERIOD_ADDR, t.period) ||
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
        gates = g;
        mode = State::prepared;
        return true;
    }

    bool read_external(Pair &pair, uint32_t budget) {
        if (mode == State::idle || mode == State::stopped) return false;
        if (snapshot(Sensor::external, pair.voltage, pair.current, budget)) return true;
        return active() ? stop() : false;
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
        mode = State::rising;
        // OVP is always programmed away from reset. A reset before LOCK leaves the
        // wrong OVP; a reset after LOCK also invalidates the pending enable key.
        uint16_t ovp;
        if (!write(REG_LOCK_ADDR, REG_UNLOCK_KEY) || !read(REG_OVP_LIM_ADDR, ovp) || ovp != limits.ovp ||
            !set(REG_CTRL_ADDR, control | REG_CTRL_ENABLE_MASK) || !port.enabled()) return stop();
        return true;
    }

    // These are two live registers. A hardware watchdog/inhibit must still cover a halted MCU.
    bool set_duties(uint16_t buck, uint16_t boost) {
        if (!active()) return false;
        const unsigned peak = (unsigned(buck > boost ? buck : boost) + 15) / 16;
        const unsigned max_on = gates.watchdog_register | 15;
        if (!port.enabled() || !valid_live_duties(buck, boost, timing.period, gates.rise, gates.fall) ||
            peak > max_on + gates.rise) return stop();
        uint16_t actual_buck, actual_boost;
        if (!write(REG_DUTY_BUCK_ADDR, buck) || !port.enabled() ||
            !write(REG_DUTY_BOOST_ADDR, boost) || !port.enabled() ||
            !read(REG_DUTY_BUCK_ADDR, actual_buck) || actual_buck != buck ||
            !read(REG_DUTY_BOOST_ADDR, actual_boost) || actual_boost != boost ||
            !port.enabled()) return stop();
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
