#include "Vcore_top.h"
#include "../supervisor.hpp"
#include <cassert>
#include <cstdio>

using psu::Sensor;
using psu::State;

// Executes real 24-bit mode-0 SPI frames against the synthesized VHDL. GPIO
// edge counting models a hardware capture unit clocked from the DUT clock.
struct Board {
    Vcore_top dut;
    uint64_t tick = 0, held_at = 0, lock_at = 0;
    psu::Edge ext{}, sar{};
    unsigned bit = 0, din_bit = 0, adc_channel = 0, adc_request = 0;
    unsigned current_in_voltage_slot = 0;
    uint16_t adc_code = 0;
    uint16_t voltage = 0x300, current = 0xc00;
    bool alternate = false, ack = true, held = false, capture_ext = true;
    bool fail_current = false, inject_interrupt = false, trip_on_current = false;
    int failed_write = -1, dropped_write = -1, reset_on_frame = -1;
    unsigned reset_clocks = 0;
    bool reset_read_only = false;
    uint16_t sar_delay = 0;
    unsigned ext_reads = 0, cur_reads = 0, q1_run = 0, longest_q1 = 0;

    Board() {
        dut.ui_in = 0x52; dut.uio_in = 0; dut.ena = 1;
        dut.clk = 0; dut.rst_n = 0; dut.sar_done = 0; dut.sar_data = 0x31;
        dut.eval(); delay(8); dut.rst_n = 1; delay(6);
    }
    void pin(unsigned n, bool value) {
        dut.ui_in = (dut.ui_in & ~(1u << n)) | (unsigned(value) << n);
    }
    void delay(unsigned n) {
        while (n--) {
            dut.clk = 0; dut.eval();
            const auto old = dut.uo_out;
            const bool was_high = dut.sar_clk;
            dut.clk = 1; dut.eval(); ++tick;
            q1_run = (dut.uo_out & 2) ? q1_run + 1 : 0;
            if (q1_run > longest_q1) longest_q1 = q1_run;
            if (reset_clocks && --reset_clocks == 0) dut.rst_n = 1;
            // The independently powered ADC retains its channel through controller reset.
            // SCLK rising edges load the next-word address. Falling edge four of each
            // word ends acquisition; the first four DOUT bits are zero.
            if (dut.uo_out & 64) {
                bit = 0;
                din_bit = 0;
            } else if (!(old & 32) && (dut.uo_out & 32)) {
                if (din_bit >= 2 && din_bit <= 4)
                    adc_request = ((adc_request << 1) | (dut.uio_out & 1)) & 7;
                if (din_bit == 15) adc_channel = adc_request;
                din_bit = (din_bit + 1) % 16;
            } else if ((old & 32) && !(dut.uo_out & 32)) {
                const unsigned slot = bit % 16;
                if (bit == 0 && alternate) {
                    const auto previous_voltage = voltage;
                    voltage = current;
                    current = previous_voltage;
                }
                if (slot == 3) {
                    assert(adc_channel <= 1);
                    if (bit == 3 && adc_channel == 1) ++current_in_voltage_slot;
                    adc_code = adc_channel == 0 ? voltage : current;
                }
                pin(3, slot >= 4 && ((adc_code >> (15 - slot)) & 1));
                bit = (bit + 1) % 32;
            }
            if (was_high && !dut.sar_clk && ack) sar_delay = 3;
            if (sar_delay && --sar_delay == 0) dut.sar_done = 1;
            if (dut.sar_clk || !ack) dut.sar_done = 0;
            if (capture_ext && (dut.uio_out & 64)) ext = {ext.count + 1, tick};
            if (dut.uio_out & 8) sar = {sar.count + 1, tick};
            dut.eval();
        }
    }
    uint64_t now() const { return tick; }
    psu::Edge edge(Sensor s) const { return s == Sensor::external ? ext : sar; }
    bool enabled() const { return (dut.uio_out & 0x80) != 0; }
    uint32_t spi_bound() const { return 107; }
    void hold_off() { held_at = tick; held = true; pin(6, false); dut.eval(); }
    uint16_t frame(bool read_op, unsigned addr, uint16_t payload) {
        if (int(addr) == reset_on_frame && (!reset_read_only || read_op)) {
            reset_on_frame = -1;
            dut.rst_n = 0;
            reset_clocks = 8;
        }
        uint32_t cmd = (uint32_t(read_op) << 23) | (addr << 16) | payload;
        uint16_t rx = 0;
        pin(1,false); delay(3);
        for (int k = 23; k >= 0; --k) {
            pin(2, (cmd >> k) & 1); delay(2);
            if (k < 16) rx = (rx << 1) | (dut.uo_out & 1);
            pin(0,true); delay(2); pin(0,false);
        }
        delay(3); pin(1,true); delay(5);
        return rx;
    }
    bool write(uint8_t addr, uint16_t value) {
        if (addr == failed_write) return false;
        if (addr == dropped_write) return true;
        if (addr == REG_LOCK_ADDR) lock_at = tick;
        frame(false, addr, value);
        return true;
    }
    bool read(uint8_t addr, uint16_t &value) {
        if (addr == REG_EXT_I_ADDR) {
            ++cur_reads;
            if (trip_on_current) pin(4, false);
        }
        if (addr == REG_EXT_I_ADDR && fail_current) return false;
        value = frame(true, addr, 0);
        if (addr == REG_EXT_V_ADDR) {
            ++ext_reads;
            if (inject_interrupt) { delay(351); inject_interrupt = false; }
        }
        return true;
    }
};

using Driver = psu::Supervisor<Board>;
const psu::Timing timing{250, 125, 0, true, 100};
const psu::Limits limits{0xf00, 0xf00, 0x200, 0x300, 525};

int main() {
    for (bool silence_old_sampling : {false, true}) {
        Board b; Driver d(b);
        b.voltage = 0x456; b.current = 0xabc;
        if (silence_old_sampling) {
            // Model an idle bus whose last client left an out-of-range sample point.
            b.write(REG_PWM_PERIOD_ADDR, 0x3ff);
            b.write(REG_ADC_CFG_ADDR, 0x3ff);
            b.delay(3 * 0x3ff);
            const auto n = b.ext.count;
            b.delay(2 * 0x3ff);
            assert(b.ext.count == n);
            // Independent converter last completed a CH1 request on another bus owner.
            b.adc_channel = 1;
        } else {
            // Abort after the address sent in word one has taken effect, before word two.
            for (unsigned t = 0; t < 500 && !(b.bit == 16 && b.din_bit == 0 && b.adc_channel == 1); ++t)
                b.delay(1);
            assert(b.bit == 16 && b.din_bit == 0 && b.adc_channel == 1);
            b.dut.rst_n = 0; b.delay(8); b.dut.rst_n = 1;
        }
        const auto wrong = b.current_in_voltage_slot;
        auto l = limits; l.ovp = 0x600;  // Using the first I/I frame would reject startup.
        assert(d.prepare(timing,l) && b.current_in_voltage_slot > wrong);
        assert(d.start(25000,5000));
        psu::Pair p{};
        assert(d.service(p,5000) && p.voltage == 0x456 && p.current == 0xabc);
    }
    std::puts("host discarded initial I/I frame after word-one reset and previously silenced sampling");

    {
        for (unsigned phase = 0; phase < 5; ++phase) {
            Board b; Driver d(b);
            assert(d.prepare(timing,limits));
            if (phase == 0) {
                b.dut.rst_n = 0; b.delay(10); b.dut.rst_n = 1; b.delay(1200);
            } else {
                const int arm_frames[] = {REG_LOCK_ADDR, REG_OVP_LIM_ADDR, REG_CTRL_ADDR, REG_CTRL_ADDR};
                b.reset_on_frame = arm_frames[phase-1];
                b.reset_read_only = phase == 4;
            }
            assert(!d.start(25000,5000) && b.held && !b.enabled());
            assert(b.frame(true,REG_OVP_LIM_ADDR,0) == REG_OVP_LIM_RESET);
        }
        std::puts("ASIC reset before arm or during LOCK, OVP read, CTRL write or readback stopped startup");
    }
    {
        for (bool running : {false, true}) {
            Board b; Driver d(b); psu::Pair p{};
            assert(d.prepare(timing,limits) && d.start(25000,5000));
            if (running) assert(d.service(p,5000) && d.state()==State::running);
            b.dut.rst_n = 0; b.delay(10); b.dut.rst_n = 1; b.delay(1200);
            assert(!d.service(p,5000) && b.held && !b.enabled());
            assert(!d.start(25000,5000));
        }
        std::puts("ASIC reset during rise and normal service kept gates inhibited");
    }
    {
        Board b; Driver d(b); psu::Pair p{12,13}; uint16_t code = 99;
        assert(d.prepare(timing,limits));
        b.delay(timing.period);
        const auto before = b.now();
        assert(!d.read_external(p,1) && !d.read_sar(code,1));
        assert(b.now() == before && p.voltage == 12 && p.current == 13 && code == 99);
        std::puts("unserviceable read budgets returned before starting SPI");
    }
    {
        Board b; Driver d(b);
        b.write(REG_DEADTIME_ADDR, 0);
        b.write(REG_WDOG_MAX_ADDR, 0xff0);
        assert(d.prepare(timing,limits));
        auto dt = b.frame(true,REG_DEADTIME_ADDR,0);
        auto wdog = b.frame(true,REG_WDOG_MAX_ADDR,0);
        assert(d.start(25000,5000));
        std::printf("takeover with drive re-enabled, confirmed DEADTIME=0x%x WDOG_MAX=0x%x\n", dt, wdog);
        assert(dt == REG_DEADTIME_RESET && wdog == REG_WDOG_MAX_RESET);
    }

    {
        Board b; Driver d(b); auto t = timing;
        t.period = 215;  // Two 107-clock transfers, with one clock to spare.
        assert(d.prepare(t,limits));
        b.alternate = true;
        for (unsigned phase = 0; phase < t.period; ++phase) {
            b.delay(t.period - unsigned(b.now() - b.ext.tick) + phase);
            psu::Pair p{};
            assert(d.read_external(p, 4 * t.period));
            assert((p.voltage == 0x300 && p.current == 0xc00) ||
                   (p.voltage == 0xc00 && p.current == 0x300));
        }
        std::puts("coherent V/I at shortest supported board period, all 215 phases");
    }
    {
        for (unsigned test = 0; test < 4; ++test) {
            Board b; Driver d(b); auto t = timing; auto l = limits; auto g = psu::reset_gate_timing;
            if (test == 0) t.period = 214;
            if (test == 1) l.maximum_age = 214;
            if (test == 2) g.rise = 0;
            if (test == 3) g.watchdog_register = 0x101;
            assert(!d.prepare(t,l,g) && b.held && !b.enabled());
        }
    }
    {
        const psu::GateTiming g{2, 8, 0x10};  // Effective max-on = 31 clocks.
        Board b; Driver d(b);
        assert(d.prepare(timing,limits,g) && d.start(25000,5000));
        assert(d.set_duties(33*16, 10*16));
        assert(b.frame(true,REG_DUTY_BUCK_ADDR,0) == 33*16);
        assert(b.frame(true,REG_DUTY_BOOST_ADDR,0) == 10*16);
        assert(b.frame(true,REG_DEADTIME_ADDR,0) == (8u << 5 | 2u));
        assert(b.enabled());
        // One fractional LSB can add one whole on-clock and trip the watchdog.
        assert(!d.set_duties(33*16+1, 0) && b.held && !(b.dut.uo_out & 0x1e));
    }
    {
        for (bool silent : {false, true}) {
            Board b; Driver d(b);
            assert(d.prepare(timing,limits) && d.start(25000,5000));
            if (silent) b.dropped_write = REG_DUTY_BOOST_ADDR;
            else b.failed_write = REG_DUTY_BOOST_ADDR;
            assert(!d.set_duties(50*16,25*16) && b.held && !(b.dut.uo_out & 0x1e));
            assert(b.frame(true,REG_DUTY_BUCK_ADDR,0) == 50*16);
            assert(b.frame(true,REG_DUTY_BOOST_ADDR,0) == 0);
        }
        std::puts("live duty guard, watchdog carry boundary, second-frame error and dropped write");
    }
    {
        Board b; Driver d(b); psu::Pair pair{9, 10};
        assert(d.prepare(timing,limits) && d.start(25000,5000));
        b.trip_on_current = true;
        assert(!d.read_external(pair,5000) && b.held && !b.enabled());
        assert(pair.voltage == 9 && pair.current == 10);
        std::puts("hardware fault in a coherent current read returned no sample and held inhibit");
    }
    {
        Board b; Driver d(b);
        assert(d.prepare(timing,limits));
        b.alternate = true; b.delay(500);
        for (int phase = 0; phase < 250; ++phase) {
            b.delay(phase);
            if (phase & 1) b.inject_interrupt = true;
            psu::Pair p{1,2};
            assert(d.read_external(p, 5500));
            assert((p.voltage == 0x300 && p.current == 0xc00) ||
                   (p.current == 0x300 && p.voltage == 0xc00));
        }
        assert(b.ext_reads > 250);
        // Re-reading a recently completed but consumed generation must not deliver it again.
        b.capture_ext = false;
        psu::Pair already_read{185,186};
        assert(!d.read_external(already_read, 8));
        assert(already_read.voltage==185 && already_read.current==186);
        b.capture_ext = true;
        psu::Pair unchanged{17,27}; b.fail_current = true;
        assert(!d.read_external(unchanged,5000));
        assert(unchanged.voltage == 17 && unchanged.current == 27);
        std::printf("coherent V/I: 250 clock offsets, 125 injected stalls; %u voltage reads\n",b.ext_reads);
        uint16_t sar;
        assert(d.read_sar(sar, 2000) && sar == (0x31 ^ 0x7f));
        b.ack = false;
        uint16_t duplicate=0xa55a;
        assert(!d.read_sar(duplicate,8) && duplicate==0xa55a);
        b.delay(2000);
        assert(!d.read_sar(sar,800)); b.ack = true;
        assert(d.read_sar(sar,2000));
        std::puts("SAR: held DONE timed out during setup and conversion resumed");
        uint32_t mv=0;
        const psu::SarCalibration cal{50, 150, 2000, 7000};
        assert(d.read_sar_millivolts(cal,mv,2500) && mv==3400);
        b.fail_current = false;
        assert(d.start(25000,5000));
        b.ack=false; b.delay(1000);
        assert(!d.read_sar(sar,1000) && b.held && d.state()==State::stopped);
    }
    {
        Board b; Driver d(b);
        b.voltage = 0;
        assert(d.prepare(timing,limits) && d.start(18000,5000));
        psu::Pair p;
        for (int i=0; i<4; ++i) {
            b.voltage = uint16_t(i * 0x80);
            assert(d.service(p, 4000) && d.state() == State::rising);
        }
        b.voltage = 0x500; b.delay(600);
        assert(d.service(p,4000) && d.state()==State::running);
        assert(b.frame(true, REG_UVP_LIM_ADDR, 0) == limits.uvp);
        b.voltage = 0x100; b.delay(900);
        assert(b.frame(true,REG_STATUS_ADDR,0) & REG_STATUS_FAULT_UVP_MASK);
        assert(!d.service(p,4000) && !b.enabled() && b.held);
        assert(!d.start(18000,4000));
        std::puts("startup: slow rise, UVP armed on threshold, undervoltage shutdown, no automatic restart");
    }
    {
        Board b; Driver d(b); psu::Pair p;
        b.voltage=0;
        assert(d.prepare(timing,limits) && d.start(2400,4000));
        while (d.service(p,4000)) {}
        assert(d.state()==State::stopped && b.held && (b.dut.uo_out & 0x1e)==0);
        b.delay(5); assert(!b.enabled());
        std::puts("startup: stalled output reached deadline and asserted independent inhibit");
    }
    {
        for (unsigned test=0; test<3; ++test) {
            Board b; Driver d(b);
            auto t=timing;
            if (test==0) t.sample_point=t.period;
            if (test==1) t.period=197;
            if (test==2) t.min_acquisition=240;
            assert(!d.prepare(t,limits) && b.held && !b.enabled());
        }
        Board b; Driver d(b);
        assert(d.prepare(timing,limits) && d.start(25000,5000));
        auto moved=timing; moved.sample_point=249;
        assert(d.prepare(moved,limits) && !b.enabled());
        moved.sample_point=0;
        assert(d.prepare(moved,limits) && !b.enabled());
        assert(d.start(25000,5000));
        std::puts("timing: rejects invalid phase, short ADC frames and short acquisition; retiming gates off");
    }
    {
        Board b; Driver d(b); psu::Pair p;
        assert(d.prepare(timing,limits) && d.start(25000,5000));
        assert(d.service(p,5000) && d.state()==State::running);
        // Out-of-band programmer reproduces the silenced ADC while gates remain enabled.
        b.write(REG_ADC_CFG_ADDR, 250);
        b.delay(1250);
        const auto before=b.ext.count;
        const auto late_entry = b.now();
        assert(!d.service(p,100000) && b.held && (b.dut.uo_out & 0x1e)==0);
        assert(b.ext.count == before && b.held_at == late_entry);
        std::puts("missing external frames: fail-stop on next service, raw gates forced off");
    }
    {
        // No further captured events. Even a very large caller retry budget must
        // never postpone the independent inhibit beyond the active age/deadline.
        for (unsigned sensor=0; sensor<2; ++sensor) {
            Board b; Driver d(b); psu::Pair p; uint16_t sr;
            assert(d.prepare(timing,limits) && d.start(25000,5000));
            assert(d.service(p,5000) && d.state()==State::running);
            if (sensor == 0) {
                b.capture_ext=false;
                while (d.read_external(p,100000)) {}
            } else {
                b.ack=false;
                while (d.read_sar(sr,100000)) {}
            }
            const auto last = sensor==0 ? b.ext.tick : b.sar.tick;
            assert(b.held && b.held_at - last <= limits.maximum_age);
            std::printf("sensor %u missing: inhibit %llu clocks after last completion (limit %u)\n",
                sensor, static_cast<unsigned long long>(b.held_at-last), limits.maximum_age);
        }
        Board b; Driver d(b); psu::Pair p;
        b.voltage=0;
        assert(d.prepare(timing,limits) && d.start(465,5000));
        assert(!d.service(p,100000) && b.held && b.held_at-b.lock_at<=465);
        std::printf("short startup: inhibit %llu clocks after LOCK began (limit 465)\n",
            static_cast<unsigned long long>(b.held_at-b.lock_at));
    }
    {
        Board b; Driver d(b); psu::Pair p{};
        assert(d.prepare(timing,limits) && d.start(25000,5000));
        const auto currents=b.cur_reads;
        b.inject_interrupt=true;  // transport deliberately violates its declared WCET.
        assert(!d.read_external(p,100000) && b.held && b.cur_reads==currents);
        std::puts("transport overrun during V read: inhibit before I read");
    }
    {
        Board b; Driver d(b);
        assert(d.prepare(timing,limits) && d.start(25000,5000));
        assert(d.set_duties(200 * 16, 187 * 16 + 8));
        assert(!d.set_duties(200 * 16, 187 * 16 + 9) && b.held);
        assert(b.frame(true, REG_DUTY_BOOST_ADDR, 0) == 187 * 16 + 8);
    }
    {
        for (unsigned encoding : {0xf0, 0x100, 0x110, 0xff0}) {
            Board test;
            test.write(REG_WDOG_MAX_ADDR, encoding);
            assert(test.frame(true, REG_WDOG_MAX_ADDR, 0) == encoding);
            test.write(REG_DUTY_BUCK_ADDR, 250 * 16);  // Full on, bypassing host caps.
            test.delay(500);
            test.write(REG_LOCK_ADDR, REG_UNLOCK_KEY);
            test.write(REG_CTRL_ADDR, REG_CTRL_ENABLE_MASK);
            test.delay((encoding | 15) + 32);
            assert(test.frame(true, REG_STATUS_ADDR, 0) == REG_STATUS_FAULT_WDOG_MASK);
            assert(test.longest_q1 == (encoding | 15) + 1);
            std::printf("WDOG_MAX 0x%03x, Q1 held high for %u clocks before trip\n", encoding, test.longest_q1);
        }
        assert(psu::valid_live_duties(245 * 16, 0, 250, 5, 5));
        assert(!psu::valid_live_duties(245 * 16 + 1, 0, 250, 5, 5));
        assert(!psu::valid_live_duties(0, 250 * 16, 250, 5, 5));
        assert(!psu::valid_live_duties(0, 0, 250, 0, 5));
        psu::SarCalibration c{50, 150, 2000, 7000};
        uint32_t mv=0;
        assert(c.millivolts(75,mv) && mv==3250);
        assert(c.millivolts(150,mv) && mv==7000);
        assert(!c.millivolts(0,mv));
        c.high_code=c.low_code;
        assert(!c.millivolts(c.low_code,mv));
    }
}
