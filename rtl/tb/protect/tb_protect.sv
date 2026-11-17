// protect contract testbench (docs/ai/contract-drafts/protect.md, REQ-protect-01..07, answers
// recorded 2026-11-17: N = 2). Written from the contract only; the DUT is a black box. Prints
// one "@@CHECK REQ-protect-NN.<name> PASS|FAIL value=<n>" line per check (value = error count
// unless stated) and "tb: ..." detail lines for the first failures.
//
// Interpretation used here (see the PR body, "Contract questions"):
//   - A sample is the (adc_v, adc_i) pair at a rising edge with adc_valid = 1. adc_valid is high
//     for one clk per sample, with at least one idle clk between samples. Only valid samples
//     count: data on the ADC inputs while adc_valid = 0 is ignored (REQ-06 junk test).
//   - Comparisons are strict: OVP adc_v > ovp_lim, OCP adc_i > ocp_lim, UVP adc_v < uvp_lim
//     (code equal to the limit is in limits). Idle clk between samples don't break "consecutive".
//   - "Latched on sample N" (latency 0): the flag reads 1 at the falling edge right after the
//     rising edge that takes the 2nd consecutive out-of-limit sample, and 0 after the 1st.
//   - Clears (one clk, at least 2 clk away from any sample): "condition gone" = the latest valid
//     sample was within that limit; the flag must then read 0 one clk after the clear edge at the
//     latest. "Condition persists" = the latest 2 valid samples were out of the limit; the flag
//     must stay 1. Other states (only the latest sample out, or the limit changed since the
//     latest sample) are not judged until the next sample.
//   - uvp_arm only changes right after a sample that is within the UVP limit, so whether
//     unarmed samples count toward N does not matter here. With uvp_arm = 0 fault_uvp never rises.
//   - fault_out is checked against the OR of the flags 10 ps after every change (no clock).
//   - Flags read 0 while rst_n = 0.
`timescale 1ns / 1ps

module tb_protect;
    localparam real TCLK = 20.0;          // 50 MHz; rising edges at 10 + 20k ns

    logic clk = 0;
    always #(TCLK / 2) clk = ~clk;

    logic        rst_n = 0;
    logic [11:0] adc_v = '0, adc_i = '0;
    logic        adc_valid = 0;
    logic [11:0] ovp_lim = 12'hFFF, uvp_lim = 12'h000, ocp_lim = 12'hFFF;
    logic        uvp_arm = 0;
    logic        clear_ovp = 0, clear_uvp = 0, clear_ocp_dig = 0;
    logic        fault_ovp, fault_uvp, fault_ocp_dig, fault_out;

    protect dut (
        .clk(clk), .rst_n(rst_n), .adc_v(adc_v), .adc_i(adc_i), .adc_valid(adc_valid),
        .ovp_lim(ovp_lim), .uvp_lim(uvp_lim), .ocp_lim(ocp_lim), .uvp_arm(uvp_arm),
        .clear_ovp(clear_ovp), .clear_uvp(clear_uvp), .clear_ocp_dig(clear_ocp_dig),
        .fault_ovp(fault_ovp), .fault_uvp(fault_uvp), .fault_ocp_dig(fault_ocp_dig),
        .fault_out(fault_out));

    // ---------------------------------------------------------------- reporting
    int fails = 0, ndetail = 0;
    task automatic check(string name, bit ok, longint value);
        $display("@@CHECK %s %s value=%0d", name, ok ? "PASS" : "FAIL", value);
        if (!ok) fails++;
    endtask
    function automatic void detail(string s);
        if (ndetail++ < 60) $display("tb: %s at %0t", s, $time);
    endfunction
    function automatic string st();
        return $sformatf("v=%0d i=%0d valid=%b lim ovp/uvp/ocp=%0d/%0d/%0d arm=%b flags ovp/uvp/ocp=%b%b%b out=%b",
                         adc_v, adc_i, adc_valid, ovp_lim, uvp_lim, ocp_lim, uvp_arm,
                         fault_ovp, fault_uvp, fault_ocp_dig, fault_out);
    endfunction

    // ---------------------------------------------------------------- REQ-05 monitor
    int or_n = 0, or_err = 0, rst_err = 0;
    event chk_e;
    always @(fault_ovp or fault_uvp or fault_ocp_dig or fault_out or rst_n)
        fork
            #0.01 -> chk_e;
        join_none
    always @(chk_e) begin
        or_n++;
        if (fault_out !== (fault_ovp | fault_uvp | fault_ocp_dig) || $isunknown(fault_out)) begin
            or_err++;
            detail({"REQ-05 fault_out: ", st()});
        end
        if (rst_n === 1'b0 && (fault_ovp !== 1'b0 || fault_uvp !== 1'b0 || fault_ocp_dig !== 1'b0)) begin
            rst_err++;
            detail({"flag set in reset: ", st()});
        end
    end

    // ---------------------------------------------------------------- stimulus helpers
    task automatic edge_plus(input real ns = 1.0);
        @(posedge clk);
        #(ns);
    endtask

    // One valid sample; returns 1 ns after the rising edge that took it (flags already updated).
    // gap idle clk before it; junk = 1 drives random data on the ADC inputs while not valid.
    task automatic sample(input logic [11:0] v, input logic [11:0] i, input int gap = 1,
                          input bit junk = 0);
        for (int g = 0; g < gap; g++) begin
            edge_plus(1);
            adc_valid = 0;
            if (junk) begin
                adc_v = 12'($urandom()); adc_i = 12'($urandom());
            end
        end
        edge_plus(1);
        adc_v = v; adc_i = i; adc_valid = 1;
        edge_plus(1);                     // this edge takes the sample
        adc_valid = 0;
    endtask

    task automatic idle(input int n);
        repeat (n) edge_plus(1);
    endtask

    // One-clk clear strobe(s) with idle clk around; returns 1 ns after the 2nd edge after it.
    task automatic pulse_clear(input bit o, input bit u, input bit c);
        idle(2);
        clear_ovp = o; clear_uvp = u; clear_ocp_dig = c;
        edge_plus(1);                     // the clear edge
        clear_ovp = 0; clear_uvp = 0; clear_ocp_dig = 0;
        edge_plus(1);                     // one clk of latency allowed
    endtask

    function automatic logic [2:0] flags();
        return {fault_ocp_dig, fault_uvp, fault_ovp};   // bit 0 ovp, 1 uvp, 2 ocp
    endfunction
    function automatic logic fbit(int f);
        logic [2:0] x = flags();
        return x[f];
    endfunction

    task automatic do_reset();
        edge_plus(3);
        rst_n = 0;
        adc_valid = 0; clear_ovp = 0; clear_uvp = 0; clear_ocp_dig = 0;
        idle(4);
        rst_n = 1;
        idle(3);
    endtask

    // Bring all flags back to 0 with in-limit samples and a clear of all three.
    task automatic clean(input logic [11:0] v, input logic [11:0] i);
        sample(v, i); sample(v, i);
        pulse_clear(1, 1, 1);
    endtask

    // Flag f of the three (0 ovp, 1 uvp, 2 ocp): out-of-limit and in-limit sample values for
    // limit l. Returns {v, i} pairs that leave the other two flags alone (limits chosen so).
    function automatic logic [23:0] out_pair(int f, logic [11:0] l, logic [11:0] mid);
        case (f)
            0: return {l + 12'd1, mid};
            1: return {l - 12'd1, mid};
            default: return {mid, l + 12'd1};
        endcase
    endfunction
    function automatic logic [23:0] in_pair(int f, logic [11:0] l, logic [11:0] mid);
        return (f == 2) ? {mid, l} : {l, mid};
    endfunction

    // Set the limit of flag f to l and the other limits so mid is inside them.
    task automatic set_lim(int f, logic [11:0] l);
        ovp_lim = 12'hFFF; uvp_lim = 12'h000; ocp_lim = 12'hFFF;
        case (f)
            0: ovp_lim = l;
            1: uvp_lim = l;
            default: ocp_lim = l;
        endcase
    endtask

    // ---------------------------------------------------------------- random-test model
    // Inputs captured at each rising edge (stimulus changes 1 ns after edges), judged at the
    // falling edge after it.
    bit rnd_on = 0;
    logic        e_valid, e_rst, e_arm;
    logic [11:0] e_v, e_i, e_ol, e_ul, e_cl;
    logic [2:0]  e_clr;
    always @(posedge clk) begin
        e_valid = adc_valid; e_rst = rst_n; e_arm = uvp_arm;
        e_v = adc_v; e_i = adc_i; e_ol = ovp_lim; e_ul = uvp_lim; e_cl = ocp_lim;
        e_clr = {clear_ocp_dig, clear_uvp, clear_ovp};
    end

    // Per flag: cnt = consecutive out-of-limit samples, cls = class of the latest sample
    // (0 in, 1 out, 2 unknown), state = 0 / 1 / 2 (unknown), pend = cleared with cause gone.
    int m_cnt [3], m_cls [3], m_state [3];
    bit m_pend [3];
    int r_set [3], r_early [3], r_fall [3], r_clr [3], r_act [3], r_trips [3], r_clr_ok [3], r_clr_act [3];
    logic [11:0] last_l [3];

    function automatic void model_reset();
        for (int f = 0; f < 3; f++) begin
            m_cnt[f] = 0; m_cls[f] = 2; m_state[f] = 0; m_pend[f] = 0;
        end
    endfunction

    always @(negedge clk) if (rnd_on) model_step();

    function automatic void model_step();
        logic [2:0] fl = flags();
        if (e_rst !== 1'b1 || rst_n !== 1'b1) begin
            model_reset();
            return;
        end
        for (int f = 0; f < 3; f++) begin
            logic [11:0] l = (f == 0) ? e_ol : (f == 1) ? e_ul : e_cl;
            if (l !== last_l[f]) m_cls[f] = 2;             // limit changed: latest class unknown
            last_l[f] = l;
            if (m_pend[f]) begin
                m_pend[f] = 0;
                if (fl[f] !== 1'b0) begin
                    r_clr[f]++;
                    detail($sformatf("REQ-04 flag %0d still set 1 clk after a clear with the cause gone", f));
                end
                m_state[f] = 0;
            end
            if (e_valid === 1'b1) begin
                int cls;
                case (f)
                    0: cls = (e_v > l) ? 1 : 0;
                    1: cls = (e_v < l) ? (e_arm ? 1 : 2) : 0;
                    default: cls = (e_i > l) ? 1 : 0;
                endcase
                m_cls[f] = cls;
                m_cnt[f] = (cls == 1) ? m_cnt[f] + 1 : 0;
                if (m_cnt[f] == 2) r_trips[f]++;
                if (m_cnt[f] >= 2) begin
                    if (fl[f] !== 1'b1) begin
                        r_set[f]++;
                        detail($sformatf("REQ-01..03 flag %0d not set after %0d samples out: %s", f, m_cnt[f], st()));
                    end
                    m_state[f] = 1;
                end else if (m_state[f] == 0 && fl[f] !== 1'b0) begin
                    r_early[f]++;
                    detail($sformatf("REQ-06 flag %0d set after %0d samples out: %s", f, m_cnt[f], st()));
                    m_state[f] = 1;
                end else if (m_state[f] == 1 && fl[f] !== 1'b1) begin
                    r_fall[f]++;
                    detail($sformatf("REQ-04 flag %0d fell without a clear", f));
                    m_state[f] = 0;
                end else if (m_state[f] == 2) m_state[f] = fl[f];
            end else if (e_clr[f] === 1'b1) begin
                if (m_cls[f] == 0) begin
                    m_pend[f] = 1;                      // judged at the next falling edge
                    if (m_state[f] == 1) r_clr_ok[f]++;
                end else if (m_cnt[f] >= 2) begin
                    r_clr_act[f]++;
                    if (fl[f] !== 1'b1) begin
                        r_act[f]++;
                        detail($sformatf("REQ-04 flag %0d cleared while the condition persists", f));
                    end
                    m_state[f] = 1;
                end else m_state[f] = 2;
            end else begin
                if (m_state[f] == 0 && fl[f] !== 1'b0) begin
                    r_early[f]++;
                    detail($sformatf("flag %0d rose without a sample", f));
                    m_state[f] = 1;
                end else if (m_state[f] == 1 && fl[f] !== 1'b1) begin
                    r_fall[f]++;
                    detail($sformatf("REQ-04 flag %0d fell without a clear", f));
                    m_state[f] = 0;
                end
            end
        end
    endfunction

    // ---------------------------------------------------------------- watchdog
    initial begin
        #(100ms);
        $display("@@CHECK protect.tb_watchdog FAIL value=0 simulation did not finish");
        $finish;
    end

    // ---------------------------------------------------------------- tests
    initial begin
        int e, e2, e3;
        logic [23:0] po, pi;
        automatic logic [11:0] mid = 12'h800;
        automatic string nm [3] = '{"01", "03", "02"};
        automatic string fn [3] = '{"ovp", "uvp", "ocp"};
        process::self().srandom(20261118);

        // ============ reset state; REQ-07: reset limits never trip (armed, full code range)
        e = 0;
        idle(3);
        if (flags() !== 3'b000) e++;
        rst_n = 1;
        idle(3);
        if (flags() !== 3'b000 || fault_out !== 1'b0) e++;
        check("REQ-protect-07.flags_low_after_reset", e == 0, e);
        e = 0;
        uvp_arm = 1;
        for (int s = 0; s < 2000; s++) begin
            automatic logic [11:0] v, i;
            case (s % 4)
                0: begin v = 12'hFFF; i = 12'hFFF; end
                1: begin v = 12'h000; i = 12'h000; end
                default: begin v = 12'($urandom()); i = 12'($urandom()); end
            endcase
            sample(v, i, $urandom_range(3, 1));
            if (flags() !== 3'b000) begin e++; detail({"REQ-07 trip at reset limits: ", st()}); end
        end
        check("REQ-protect-07.reset_limits_never_trip", e == 0, e);

        // ============ REQ-01..03: trip on exactly the 2nd consecutive sample, boundaries
        for (int f = 0; f < 3; f++) begin
            automatic logic [11:0] lims [6];
            automatic int early = 0, late = 0, eq = 0, other = 0;
            lims = '{12'd1, 12'd100, 12'd2047, 12'd3000, 12'd4094, 12'($urandom_range(4094, 1))};
            uvp_arm = 1;
            foreach (lims[a]) begin
                set_lim(f, lims[a]);
                po = out_pair(f, lims[a], mid);
                pi = in_pair(f, lims[a], mid);
                clean(pi[23:12], pi[11:0]);
                // equal to the limit: in limits, 4 samples, no trip
                repeat (4) begin
                    sample(pi[23:12], pi[11:0], $urandom_range(4, 1));
                    if (flags() !== 3'b000) eq++;
                end
                // first out-of-limit sample: no flag; second: flag (exact)
                sample(po[23:12], po[11:0], $urandom_range(20, 1));
                if (flags() !== 3'b000) begin early++; detail($sformatf("REQ-%s set on sample 1: %s", nm[f], st())); end
                sample(po[23:12], po[11:0], $urandom_range(20, 1));
                if (flags() !== (3'b001 << f)) begin
                    if (fbit(f) !== 1'b1) late++; else other++;
                    detail($sformatf("REQ-%s after sample 2: %s", nm[f], st()));
                end
                // the extreme code also trips (0xFFF over 0xFFE, 0 under 1)
            end
            set_lim(f, (f == 1) ? 12'd1 : 12'hFFE);
            po = (f == 0) ? {12'hFFF, mid} : (f == 1) ? {12'h000, mid} : {mid, 12'hFFF};
            clean(mid, mid);
            sample(po[23:12], po[11:0]);
            sample(po[23:12], po[11:0]);
            if (fbit(f) !== 1'b1) late++;
            check($sformatf("REQ-protect-%s.no_flag_on_sample_1", nm[f]), early == 0, early);
            check($sformatf("REQ-protect-%s.flag_on_sample_2", nm[f]), late == 0, late);
            check($sformatf("REQ-protect-%s.equal_to_limit_no_trip", nm[f]), eq == 0, eq);
            check($sformatf("REQ-protect-%s.other_flags_untouched", nm[f]), other == 0, other);
        end
        // ovp limit 0: any code above 0 trips; uvp limit 0xFFF: any code below trips
        e = 0;
        set_lim(0, 12'h000); clean(12'h000, mid);
        sample(12'h001, mid); sample(12'h001, mid);
        if (fault_ovp !== 1'b1) e++;
        set_lim(1, 12'hFFF); uvp_arm = 1; clean(12'hFFF, mid);
        sample(12'hFFE, mid); sample(12'hFFE, mid);
        if (fault_uvp !== 1'b1) e++;
        check("REQ-protect-01.limit_extremes", e == 0, e);

        // long idle gaps between the two samples still count as consecutive
        e = 0;
        for (int f = 0; f < 3; f++) begin
            set_lim(f, 12'd2000);
            pi = in_pair(f, 12'd2000, mid); po = out_pair(f, 12'd2000, mid);
            clean(pi[23:12], pi[11:0]);
            sample(po[23:12], po[11:0], 1);
            sample(po[23:12], po[11:0], 300);
            if (fbit(f) !== 1'b1) e++;
        end
        check("REQ-protect-01.consecutive_across_idle_gaps", e == 0, e);

        // ============ REQ-03: unarmed UVP never sets
        e = 0;
        set_lim(1, 12'd1500);
        uvp_arm = 1;
        clean(12'd1500, mid);
        uvp_arm = 0;
        for (int s = 0; s < 100; s++) begin
            sample(12'($urandom_range(1499, 0)), mid, $urandom_range(3, 1));
            if (fault_uvp !== 1'b0) e++;
        end
        check("REQ-protect-03.unarmed_never_sets", e == 0, e);
        // armed again (after an in-limit sample): trips on the 2nd sample
        e = 0;
        sample(12'd1500, mid);
        uvp_arm = 1;
        sample(12'd1000, mid);
        if (fault_uvp !== 1'b0) e++;
        sample(12'd1000, mid);
        if (fault_uvp !== 1'b1) e++;
        check("REQ-protect-03.armed_trips_on_sample_2", e == 0, e);

        // ============ REQ-06: single out-of-limit samples between in-limit ones never trip
        for (int f = 0; f < 3; f++) begin
            automatic int ft = 0, fj = 0;
            uvp_arm = 1;
            set_lim(f, 12'd2048);
            pi = in_pair(f, 12'd2048, mid);
            clean(pi[23:12], pi[11:0]);
            for (int s = 0; s < 200; s++) begin
                automatic logic [11:0] d = 12'($urandom_range(2047, 1));
                automatic logic [23:0] o, n;
                o = (f == 0) ? {12'd2048 + d, mid} : (f == 1) ? {12'd2048 - d, mid} : {mid, 12'd2048 + d};
                n = (f == 0) ? {12'd2048 - d, mid} : (f == 1) ? {12'd2048 + d - 12'd1, mid} : {mid, 12'd2048 - d};
                sample(s % 2 ? o[23:12] : n[23:12], s % 2 ? o[11:0] : n[11:0], $urandom_range(5, 1));
                if (flags() !== 3'b000) ft++;
            end
            // in-limit samples with out-of-limit junk on the inputs while adc_valid = 0
            for (int s = 0; s < 200; s++) begin
                sample(pi[23:12], pi[11:0], $urandom_range(5, 1), 1);
                if (flags() !== 3'b000) fj++;
            end
            check($sformatf("REQ-protect-06.%s_single_glitch_no_trip", fn[f]), ft == 0, ft);
            check($sformatf("REQ-protect-06.%s_junk_while_not_valid", fn[f]), fj == 0, fj);
        end

        // ============ REQ-04: sticky, clear refused while the condition persists, then clears
        for (int f = 0; f < 3; f++) begin
            automatic int sticky = 0, act = 0, gone = 0, other = 0;
            uvp_arm = 1;
            for (int r = 0; r < 8; r++) begin
                automatic logic [11:0] l = 12'($urandom_range(3000, 1000));
                set_lim(f, l);
                pi = in_pair(f, l, mid); po = out_pair(f, l, mid);
                clean(pi[23:12], pi[11:0]);
                sample(po[23:12], po[11:0]); sample(po[23:12], po[11:0]);
                // condition persists (latest 2 out): a clear leaves the flag set
                pulse_clear(f == 0, f == 1, f == 2);
                idle(3);
                if (fbit(f) !== 1'b1) begin act++; detail($sformatf("REQ-04 %s cleared while active", fn[f])); end
                pulse_clear(1, 1, 1);
                if (fbit(f) !== 1'b1) act++;
                // back in limits: still set (sticky) for many samples and clk
                repeat (5) begin
                    sample(pi[23:12], pi[11:0], $urandom_range(10, 1));
                    if (fbit(f) !== 1'b1) sticky++;
                end
                idle(50);
                if (fbit(f) !== 1'b1 || fault_out !== 1'b1) sticky++;
                // clearing another flag leaves this one set
                pulse_clear(f != 0, f != 1, f != 2);
                if (fbit(f) !== 1'b1) other++;
                // its own clear, condition gone: cleared within 1 clk
                pulse_clear(f == 0, f == 1, f == 2);
                if (flags() !== 3'b000 || fault_out !== 1'b0) begin gone++; detail($sformatf("REQ-04 %s clear with the cause gone: %s", fn[f], st())); end
            end
            check($sformatf("REQ-protect-04.%s_clear_while_active_keeps", fn[f]), act == 0, act);
            check($sformatf("REQ-protect-04.%s_sticky", fn[f]), sticky == 0, sticky);
            check($sformatf("REQ-protect-04.%s_other_clear_keeps", fn[f]), other == 0, other);
            check($sformatf("REQ-protect-04.%s_clear_after_cause_gone", fn[f]), gone == 0, gone);
        end
        // all three at once, each cleared independently
        e = 0;
        ovp_lim = 12'd3000; uvp_lim = 12'd1000; ocp_lim = 12'd1000; uvp_arm = 1;
        clean(12'd2000, 12'd1000);
        sample(12'd3200, 12'd1200); sample(12'd3200, 12'd1200);   // over OVP, over OCP
        if (flags() !== 3'b101) e++;
        sample(12'd500, 12'd1200); sample(12'd500, 12'd1200);     // under UVP, over OCP
        if (flags() !== 3'b111) e++;
        pulse_clear(1, 1, 1);                                     // only OVP is gone
        if (flags() !== 3'b110) e++;
        sample(12'd3000, 12'd1000);                               // all in limits (equal)
        pulse_clear(1, 1, 1);
        if (flags() !== 3'b000) e++;
        check("REQ-protect-04.three_flags_independent", e == 0, e);

        // ============ Random sequences against the model
        begin
            automatic int nsteps = 30000;
            do_reset();
            model_reset();
            foreach (last_l[f]) last_l[f] = 'x;
            ovp_lim = 12'd3000; uvp_lim = 12'd1000; ocp_lim = 12'd2000; uvp_arm = 0;
            idle(2);
            rnd_on = 1;
            for (int s = 0; s < nsteps; s++) begin
                automatic int kind = $urandom_range(99, 0);
                if (kind < 70) begin
                    automatic logic [11:0] v, i;
                    automatic int pick = $urandom_range(9, 0);
                    v = (pick < 4) ? 12'(ovp_lim + $urandom_range(6, 0) - 3)
                      : (pick < 8) ? 12'(uvp_lim + $urandom_range(6, 0) - 3) : 12'($urandom());
                    i = ($urandom_range(3, 0) != 0) ? 12'(ocp_lim + $urandom_range(6, 0) - 3) : 12'($urandom());
                    sample(v, i, $urandom_range(3, 1));
                    // arm changes only right after a sample within the UVP limit
                    if (v >= uvp_lim && $urandom_range(19, 0) == 0) uvp_arm = ~uvp_arm;
                end else if (kind < 92) begin
                    pulse_clear($urandom_range(1, 0), $urandom_range(1, 0), $urandom_range(1, 0));
                end else if (kind < 99) begin
                    idle(2);
                    case ($urandom_range(2, 0))
                        0: ovp_lim = 12'($urandom_range(4094, 1));
                        1: uvp_lim = 12'($urandom_range(4094, 1));
                        default: ocp_lim = 12'($urandom_range(4094, 1));
                    endcase
                    idle(2);
                end else begin
                    idle(1);
                    #($urandom_range(18, 2));
                    rst_n = 0;
                    idle($urandom_range(3, 1));
                    rst_n = 1;
                    idle(2);
                end
            end
            idle(4);
            rnd_on = 0;
            for (int f = 0; f < 3; f++) begin
                check($sformatf("REQ-protect-%s.random_set_on_sample_2", nm[f]), r_set[f] == 0, r_set[f]);
                check($sformatf("REQ-protect-06.random_%s_no_early_or_spurious", fn[f]), r_early[f] == 0, r_early[f]);
                check($sformatf("REQ-protect-04.random_%s_sticky", fn[f]), r_fall[f] == 0, r_fall[f]);
                check($sformatf("REQ-protect-04.random_%s_clear_works", fn[f]), r_clr[f] == 0, r_clr[f]);
                check($sformatf("REQ-protect-04.random_%s_clear_while_active", fn[f]), r_act[f] == 0, r_act[f]);
                check($sformatf("REQ-protect-%s.random_trips", nm[f]), r_trips[f] >= 50, r_trips[f]);
                check($sformatf("REQ-protect-04.random_%s_clears_judged", fn[f]), r_clr_ok[f] >= 20 && r_clr_act[f] >= 20, r_clr_ok[f]);
            end
        end

        // ============ whole-run monitor results
        check("REQ-protect-05.fault_out_is_or", or_err == 0, or_err);
        check("REQ-protect-05.monitor_evaluations", or_n > 500, or_n);
        check("REQ-protect-04.flags_low_in_reset", rst_err == 0, rst_err);

        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
