// gate_safety contract testbench (docs/ai/contract-drafts/gate_safety.md, REQ-gate_safety-01..12,
// answers recorded 2026-11-17 and 2026-11-18). Written from the contract only; the DUT is a black box. Prints
// one "@@CHECK REQ-gate_safety-NN.<name> PASS|FAIL value=<n>" line per check (value = error
// count unless stated) and "tb: ..." detail lines for the first failures.
//
// Interpretation used here (see the PR body, "Contract questions"):
//   - q = interlock(pwm_q) AND gate_allow, combinationally, where interlock() clears both bits of
//     a leg that asks for HS and LS together (REQ-06, answered Q1), and
//     gate_allow = rst_n & ena & hw_kill_n_raw & ocp_n_raw & enable & ~fault_in & ~(any flag).
//     A continuous monitor checks exactly this whenever any input or output changes (10 ps
//     settle), in every test, with or without clock edges.
//   - fault_n = ~(fault_kill | fault_ocp | fault_wdog | fault_in), combinationally, while
//     rst_n = 1. While rst_n = 0, fault_n = 0 combinationally (REQ-01, answered 11-18), and q and
//     the three flags must be 0.
//   - REQ-07/08: a pin low at 3 consecutive clk rising edges sets the flag by the falling edge
//     after the 3rd of those edges. A flag may only rise if its pin was low at some time in the
//     last 4 clk (no spurious set, e.g. synchronizers reset to the asserted level).
//   - Clears: a clear strobe is high for exactly one clk (one rising edge). The flag must be 0 by
//     the falling edge after the next rising edge, if the cause was gone (pin high at the last 5
//     edges and the next one). A flag may only fall within 1 clk of a clear strobe or in reset.
//     With the pin low at the last 5 edges, a clear must leave the flag set (REQ-11).
//   - REQ-09: the watchdog counts rising clk edges at which q[0] (or q[2]) is 1, consecutively,
//     each gate on its own counter. With q[0] rising just after edge 0 and staying high,
//     fault_wdog is 0 after edges 1..wdog_max and 1 after edge wdog_max + 1 (exact), and q is
//     0000 from that edge on. Q2 and Q4 never trip it (answered Q3). wdog_max = 0 is not an off
//     value: the trip is after edge 1 (answered 11-18).
//
// Stimulus timing: synchronous inputs (pwm_q, ena, enable, fault_in, clears) change 1 ns after a
// rising edge; asynchronous ones (pins, rst_n assertion) at a random integer ns 1..18 after a
// rising edge, never on the falling edge. Nothing changes within 1 ns before a rising edge, so
// the value "at an edge" is unambiguous. Combinational tests stop the clock.
`timescale 1ns / 1ps

module tb_gate_safety;
    localparam real TCLK = 20.0;          // 50 MHz; rising edges at 10 + 20k ns

    // ---------------------------------------------------------------- clock (stoppable)
    logic clk = 0;
    bit   clk_run = 1;                    // 0: clk stays low after the next falling edge
    always begin
        #(TCLK / 2);
        if (clk_run || clk) clk = ~clk;
    end

    // ---------------------------------------------------------------- DUT
    logic        rst_n = 0, ena = 0, hw_kill_n_raw = 1, ocp_n_raw = 1, enable = 0, fault_in = 0;
    logic [3:0]  pwm_q = '0;
    logic [11:0] wdog_max = 12'hFFF;
    logic        clear_kill = 0, clear_ocp = 0, clear_wdog = 0;
    logic [3:0]  q;
    logic        fault_kill, fault_ocp, fault_wdog, fault_n;

    gate_safety dut (
        .clk(clk), .rst_n(rst_n), .ena(ena), .hw_kill_n_raw(hw_kill_n_raw),
        .ocp_n_raw(ocp_n_raw), .pwm_q(pwm_q), .enable(enable), .fault_in(fault_in),
        .wdog_max(wdog_max), .clear_kill(clear_kill), .clear_ocp(clear_ocp),
        .clear_wdog(clear_wdog), .q(q), .fault_kill(fault_kill), .fault_ocp(fault_ocp),
        .fault_wdog(fault_wdog), .fault_n(fault_n));

    // ---------------------------------------------------------------- reporting
    int fails = 0, ndetail = 0;
    task automatic check(string name, bit ok, longint value);
        $display("@@CHECK %s %s value=%0d", name, ok ? "PASS" : "FAIL", value);
        if (!ok) fails++;
    endtask
    function automatic void detail(string s);
        if (ndetail++ < 60) $display("tb: %s at %0t", s, $time);
    endfunction

    // Leg interlock: a leg asking for both of its switches gets neither.
    function automatic logic [3:0] il(logic [3:0] p);
        return {p[3] & ~p[2], p[2] & ~p[3], p[1] & ~p[0], p[0] & ~p[1]};
    endfunction

    function automatic string st();
        return $sformatf("pwm_q=%b q=%b rst_n=%b ena=%b kill=%b ocp=%b enable=%b fault_in=%b flags k/o/w=%b%b%b fault_n=%b",
                         pwm_q, q, rst_n, ena, hw_kill_n_raw, ocp_n_raw, enable, fault_in,
                         fault_kill, fault_ocp, fault_wdog, fault_n);
    endfunction

    // ---------------------------------------------------------------- continuous monitor
    // Evaluated 10 ps after every change of any DUT input or output, for the whole run.
    int mon_n = 0, mon_overlap = 0, mon_off = 0, mon_follow = 0, mon_faultn = 0, mon_rstflags = 0;
    int mon_rstfaultn = 0;
    event chk_e;
    always @(q or pwm_q or rst_n or ena or hw_kill_n_raw or ocp_n_raw or enable or fault_in
             or fault_kill or fault_ocp or fault_wdog or fault_n)
        fork
            #0.01 -> chk_e;
        join_none
    always @(chk_e) comb_check();

    function automatic void comb_check();
        logic flags, allow;
        mon_n++;
        if ((q[0] === 1'b1 && q[1] === 1'b1) || (q[2] === 1'b1 && q[3] === 1'b1)) begin
            mon_overlap++;
            detail({"REQ-06 overlap: ", st()});
        end
        flags = fault_kill | fault_ocp | fault_wdog;
        allow = rst_n & ena & hw_kill_n_raw & ocp_n_raw & enable & ~fault_in & ~flags;
        if (allow !== 1'b1) begin
            if (q !== 4'b0000) begin
                mon_off++;
                detail({"q not forced low: ", st()});
            end
        end else if (q !== il(pwm_q)) begin
            mon_follow++;
            detail({"REQ-12 q != interlock(pwm_q): ", st()});
        end
        if (rst_n === 1'b0) begin
            if (fault_kill !== 1'b0 || fault_ocp !== 1'b0 || fault_wdog !== 1'b0) begin
                mon_rstflags++;
                detail({"REQ-01 flag set in reset: ", st()});
            end
            if (fault_n !== 1'b0) begin
                mon_rstfaultn++;
                detail({"REQ-01 fault_n not 0 in reset: ", st()});
            end
        end else if (fault_n !== ~(flags | fault_in)) begin
            mon_faultn++;
            detail({"REQ-10 fault_n: ", st()});
        end
    endfunction

    // Snapshot of the monitor counters, to attribute monitor errors to one test.
    function automatic int mon_sum();
        return mon_overlap + mon_off + mon_follow + mon_faultn + mon_rstflags + mon_rstfaultn;
    endfunction

    // ---------------------------------------------------------------- helpers
    task automatic edge_plus(input real ns = 1.0);   // next rising edge + ns
        @(posedge clk);
        #(ns);
    endtask

    task automatic stop_clock();                      // returns with clk low and stopped
        @(negedge clk);
        clk_run = 0;
        #(TCLK);
    endtask

    task automatic start_clock();                     // returns 1 ns after the first new rising edge
        clk_run = 1;
        edge_plus(1);
    endtask

    // Reset with everything inactive, release 1 ns after a rising edge, settle 6 clk.
    task automatic do_reset(input bit en_after);
        edge_plus(3);
        rst_n = 0;
        pwm_q = '0; enable = 0; fault_in = 0; ena = 1;
        hw_kill_n_raw = 1; ocp_n_raw = 1;
        clear_kill = 0; clear_ocp = 0; clear_wdog = 0;
        repeat (4) edge_plus(1);
        rst_n = 1;
        repeat (6) edge_plus(1);
        enable = en_after;
    endtask

    // One-clk clear strobe(s), driven 1 ns after a rising edge.
    task automatic pulse_clear(input bit k, input bit o, input bit w);
        edge_plus(1);
        clear_kill = k; clear_ocp = o; clear_wdog = w;
        edge_plus(1);
        clear_kill = 0; clear_ocp = 0; clear_wdog = 0;
    endtask

    task automatic clear_all();
        pwm_q = '0;
        pulse_clear(1, 1, 1);
        repeat (2) edge_plus(1);
    endtask

    // Poll q == 0 every 0.5 ns for dur ns; returns the number of violations.
    task automatic poll_zero(input real dur, inout int err);
        for (real t = 0; t < dur; t += 0.5) begin
            #0.5;
            if (q !== 4'b0000) begin
                err++;
                detail({"q not low while forced: ", st()});
            end
        end
    endtask

    // fault_n must be 0 for the whole window (reset held, REQ-01)
    task automatic poll_fault_n_low(input real dur, inout int err);
        for (real t = 0; t < dur; t += 0.5) begin
            #0.5;
            if (fault_n !== 1'b0) begin
                err++;
                detail({"REQ-01 fault_n not 0 in reset: ", st()});
            end
        end
    endtask

    // ---------------------------------------------------------------- random-phase checker
    // Used by the random sequence test. Pre-samples at 0.5 ns before every rising edge, checks at
    // the falling edge after it. Index k = edge number (ring of 16).
    bit rnd_on = 0;
    int cyc = 0;
    bit s_rst [16], s_kill [16], s_ocp [16], s_ck [16], s_co [16], s_cw [16];
    bit kill_any [16], ocp_any [16], hit_w [16];
    logic [3:0] s_q [16];
    bit kill_seen = 0, ocp_seen = 0;
    int lr_kill = 0, lr_ocp = 0, hr_kill = 0, hr_ocp = 0, cnt1 = 0, cnt3 = 0;
    logic pf_kill = 0, pf_ocp = 0, pf_wdog = 0, pf2_kill = 0, pf2_ocp = 0;
    int r_kill_set = 0, r_kill_spur = 0, r_kill_fall = 0, r_kill_clr = 0, r_kill_act = 0;
    int r_ocp_set = 0, r_ocp_spur = 0, r_ocp_fall = 0, r_ocp_clr = 0, r_ocp_act = 0;
    int r_w_set = 0, r_w_exact = 0, r_w_fall = 0, r_w_clr = 0, r_trips = 0, r_kill_n = 0, r_ocp_n = 0;
    int r_clr_act = 0, r_clr_gone = 0;

    always @(hw_kill_n_raw) if (hw_kill_n_raw !== 1'b1) kill_seen = 1;
    always @(ocp_n_raw) if (ocp_n_raw !== 1'b1) ocp_seen = 1;

    function automatic int ix(int k);
        return ((k % 16) + 16) % 16;
    endfunction

    always @(negedge clk) if (rnd_on) begin
        if (cyc > 8) post_check();
        else begin
            pf_kill = fault_kill; pf_ocp = fault_ocp; pf_wdog = fault_wdog;
        end
        #(TCLK / 2 - 0.5);
        cyc++;
        pre_sample(cyc);
    end

    function automatic void pre_sample(int k);
        int i = ix(k);
        s_rst[i] = (rst_n === 1'b1);
        s_kill[i] = (hw_kill_n_raw === 1'b1);
        s_ocp[i] = (ocp_n_raw === 1'b1);
        s_ck[i] = (clear_kill === 1'b1);
        s_co[i] = (clear_ocp === 1'b1);
        s_cw[i] = (clear_wdog === 1'b1);
        s_q[i] = q;
        kill_any[i] = kill_seen || (hw_kill_n_raw !== 1'b1);
        ocp_any[i] = ocp_seen || (ocp_n_raw !== 1'b1);
        kill_seen = (hw_kill_n_raw !== 1'b1);
        ocp_seen = (ocp_n_raw !== 1'b1);
    endfunction

    // Pin flag rules for one of kill / ocp at edge k. lr = consecutive low edges (rst_n high),
    // hr = consecutive high edges.
    function automatic void pin_rules(int k, logic f, logic pf, int lr, int hr, bit any [16],
                                      bit clr [16], inout int e_set, inout int e_spur,
                                      inout int e_fall, inout int e_clr, inout int e_act,
                                      input string nm);
        bit clr_now = clr[ix(k)] || clr[ix(k - 1)];
        bit low_recent = any[ix(k)] || any[ix(k - 1)] || any[ix(k - 2)] || any[ix(k - 3)];
        if (lr >= 5 && f !== 1'b1) begin
            e_act++;
            detail($sformatf("REQ-11 %s flag low with the pin low at %0d edges (clear=%0b)", nm, lr, clr_now));
        end else if (lr >= 3 && !clr_now && f !== 1'b1) begin
            e_set++;
            detail($sformatf("REQ-07/08 %s flag not set after %0d low edges", nm, lr));
        end
        if (pf === 1'b0 && f === 1'b1 && !low_recent) begin
            e_spur++;
            detail($sformatf("%s flag rose with the pin high for 4 clk", nm));
        end
        if (pf === 1'b1 && f !== 1'b1 && !clr_now) begin
            e_fall++;
            detail($sformatf("%s flag fell without a clear", nm));
        end
        // a clear at edge k-1 with the cause gone (pin high at edges k-6..k) must clear by now
        if (clr[ix(k - 1)] && hr >= 7 && f !== 1'b0) begin
            e_clr++;
            detail($sformatf("%s flag still set 1 clk after a clear with the pin high", nm));
        end
    endfunction

    function automatic void post_check();
        int k = cyc, i = ix(cyc);
        int m = wdog_max;
        bit hit, over;
        if (!s_rst[i] || rst_n !== 1'b1) begin
            // edge in reset (or reset asserted since): everything restarts
            lr_kill = 0; lr_ocp = 0; hr_kill = 0; hr_ocp = 0; cnt1 = 0; cnt3 = 0;
            hit_w[i] = 0;
            if (fault_kill !== 1'b0 || fault_ocp !== 1'b0 || fault_wdog !== 1'b0) mon_rstflags++;
            pf_kill = 0; pf_ocp = 0; pf_wdog = 0;
            return;
        end
        lr_kill = s_kill[i] ? 0 : lr_kill + 1;
        hr_kill = s_kill[i] ? hr_kill + 1 : 0;
        lr_ocp = s_ocp[i] ? 0 : lr_ocp + 1;
        hr_ocp = s_ocp[i] ? hr_ocp + 1 : 0;
        cnt1 = (s_q[i][0] === 1'b1) ? cnt1 + 1 : 0;
        cnt3 = (s_q[i][2] === 1'b1) ? cnt3 + 1 : 0;
        if (lr_kill == 3) r_kill_n++;
        if (lr_ocp == 3) r_ocp_n++;
        if ((lr_kill >= 5 || lr_ocp >= 5) && (s_ck[i] || s_co[i])) r_clr_act++;
        pin_rules(k, fault_kill, pf_kill, lr_kill, hr_kill, kill_any, s_ck,
                  r_kill_set, r_kill_spur, r_kill_fall, r_kill_clr, r_kill_act, "kill");
        pin_rules(k, fault_ocp, pf_ocp, lr_ocp, hr_ocp, ocp_any, s_co,
                  r_ocp_set, r_ocp_spur, r_ocp_fall, r_ocp_clr, r_ocp_act, "ocp");
        // a set flag (before the clear edge k-1) cleared with the cause gone
        if ((s_ck[ix(k - 1)] && hr_kill >= 7 && pf2_kill === 1'b1) ||
            (s_co[ix(k - 1)] && hr_ocp >= 7 && pf2_ocp === 1'b1)) r_clr_gone++;
        // watchdog, exact
        hit = (cnt1 == m + 1) || (cnt3 == m + 1);
        over = (cnt1 >= m + 1) || (cnt3 >= m + 1);
        hit_w[i] = hit;
        if (hit) r_trips++;
        if (over && !s_cw[i] && fault_wdog !== 1'b1) begin
            r_w_set++;
            detail($sformatf("REQ-09 no trip: Q1 %0d / Q3 %0d edges high, wdog_max %0d", cnt1, cnt3, m));
        end
        if (pf_wdog === 1'b0 && fault_wdog === 1'b1 && !hit) begin
            r_w_exact++;
            detail($sformatf("REQ-09 trip off the exact count: Q1 %0d / Q3 %0d edges high, wdog_max %0d", cnt1, cnt3, m));
        end
        if (pf_wdog === 1'b1 && fault_wdog !== 1'b1 && !s_cw[i] && !s_cw[ix(k - 1)]) begin
            r_w_fall++;
            detail("fault_wdog fell without a clear");
        end
        if (s_cw[ix(k - 1)] && !hit_w[ix(k - 1)] && !hit && fault_wdog !== 1'b0) begin
            r_w_clr++;
            detail("fault_wdog still set 1 clk after a clear");
        end
        if (over) begin
            // the DUT forced q low at the trip, so the count restarts in the model
            if (cnt1 >= m + 1) cnt1 = 0;
            if (cnt3 >= m + 1) cnt3 = 0;
        end
        pf2_kill = pf_kill; pf2_ocp = pf_ocp;
        pf_kill = fault_kill; pf_ocp = fault_ocp; pf_wdog = fault_wdog;
    endfunction

    // ---------------------------------------------------------------- watchdog sequence
    // pats[j] is driven 1 ns after edge j (j = 0..N-1), so edge k (1..N) samples pats[k-1].
    // Returns the edge after which fault_wdog first read 1 (-1: never), and counts q errors
    // (q must follow until the trip and be 0000 from the trip on).
    task automatic wdog_seq(input int m, input logic [3:0] pats [$], output int trip,
                            inout int qerr);
        wdog_max = 12'(m);
        pwm_q = '0;
        repeat (3) edge_plus(1);
        trip = -1;
        for (int k = 1; k <= pats.size(); k++) begin
            pwm_q = pats[k - 1];
            @(negedge clk);       // before edge k: q follows
            if (trip < 0 && q !== il(pats[k - 1])) begin
                qerr++;
                detail($sformatf("REQ-09 q before trip (edge %0d, wdog_max %0d): %s", k, m, st()));
            end
            edge_plus(1);         // edge k
            if (trip < 0 && fault_wdog === 1'b1) trip = k;
            if (trip > 0 && (q !== 4'b0000 || fault_n !== 1'b0)) begin
                qerr++;
                detail($sformatf("REQ-09/10 q or fault_n after trip (edge %0d): %s", k, st()));
            end
        end
        pwm_q = '0;
    endtask

    function automatic void rep(ref logic [3:0] qq [$], input logic [3:0] p, input int n);
        for (int j = 0; j < n; j++) qq.push_back(p);
    endfunction

    // ---------------------------------------------------------------- pin pulse (directed)
    // Drive pin low from (edge e0 + ph ns) for n clk; return the edge count from the first low
    // edge to the falling edge at which the flag first reads 1 (-1: not within n + 3 edges).
    task automatic pin_pulse(input bit is_ocp, input int ph, input int n, output int lat);
        int k = 0;
        lat = -1;
        @(posedge clk);
        #(ph);
        if (is_ocp) ocp_n_raw = 0; else hw_kill_n_raw = 0;
        fork
            begin
                #(n * TCLK);
                if (is_ocp) ocp_n_raw = 1; else hw_kill_n_raw = 1;
            end
            begin
                for (k = 1; k <= n + 3; k++) begin
                    @(posedge clk);
                    @(negedge clk);
                    if (lat < 0 && (is_ocp ? fault_ocp : fault_kill) === 1'b1) lat = k;
                end
            end
        join
    endtask

    // ---------------------------------------------------------------- watchdog timer
    initial begin
        #(200ms);
        $display("@@CHECK gate_safety.tb_watchdog FAIL value=0 simulation did not finish");
        $finish;
    end

    // ---------------------------------------------------------------- tests
    initial begin
        int e, e2, e3, m0, lat, trip, qerr;
        logic [3:0] pats [$];
        process::self().srandom(20261117);

        // ============ REQ-01: q and flags low in reset, from time 0, with the clock running
        e = 0; e2 = 0; e3 = 0;
        ena = 1; enable = 1;
        fork
            begin
                repeat (8) begin
                    edge_plus(1);
                    pwm_q = 4'($urandom());
                end
            end
            poll_zero(8 * TCLK, e);
            poll_fault_n_low(8 * TCLK, e3);
        join
        if (fault_kill !== 1'b0 || fault_ocp !== 1'b0 || fault_wdog !== 1'b0) e2++;
        check("REQ-gate_safety-01.reset_with_clock", e == 0, e);
        check("REQ-gate_safety-01.flags_low_in_reset", e2 == 0, e2);
        check("REQ-gate_safety-01.fault_n_low_in_reset_with_clock", e3 == 0, e3);

        // ============ REQ-05: after reset q stays 0 until enable; no spurious fault
        m0 = mon_sum();
        do_reset(0);
        e = 0; e2 = 0;
        for (int i = 0; i < 200; i++) begin
            pwm_q = 4'($urandom());
            if (fault_kill !== 1'b0 || fault_ocp !== 1'b0 || fault_wdog !== 1'b0 || fault_n !== 1'b1) e2++;
            fork
                poll_zero(TCLK - 2, e);
            join
            edge_plus(1);
        end
        check("REQ-gate_safety-05.low_until_enable", e == 0 && mon_sum() == m0, e + mon_sum() - m0);
        check("REQ-gate_safety-12.no_spurious_fault_after_reset", e2 == 0, e2);
        // enable: q follows at once
        e = 0;
        pwm_q = 4'b0001;
        enable = 1;
        #1 if (q !== 4'b0001) begin e++; detail({"REQ-05/12 q after enable: ", st()}); end
        edge_plus(1);
        pwm_q = 4'b0100;
        #1 if (q !== 4'b0100) begin e++; detail({"REQ-05/12 q after enable: ", st()}); end
        check("REQ-gate_safety-05.follows_after_enable", e == 0, e);
        // enable dropped again (disable needs nothing): gates low
        e = 0;
        edge_plus(1);
        enable = 0;
        #0.5 if (q !== 4'b0000) e++;
        edge_plus(1);
        enable = 1;
        check("REQ-gate_safety-05.enable_low_forces_low", e == 0, e);

        // ============ REQ-12 / REQ-06: no clock, every pwm_q, all terms allow
        wdog_max = 12'hFFF;
        clear_all();
        stop_clock();
        e = 0; e2 = 0;
        for (int p = 0; p < 16; p++) begin
            pwm_q = 4'(p);
            #1;
            if (q !== il(4'(p))) begin e++; detail({"REQ-12 no clock: ", st()}); end
            if ((q[0] && q[1]) || (q[2] && q[3])) e2++;
        end
        check("REQ-gate_safety-12.no_clock_all_patterns", e == 0, e);
        check("REQ-gate_safety-06.no_clock_all_patterns", e2 == 0, e2);

        // ============ REQ-01..04, REQ-05 (enable), REQ-10 (fault_in): combinational, clock stopped
        begin
            automatic int er [6] = '{0, 0, 0, 0, 0, 0};    // rst_n, ena, kill, ocp, enable, fault_in
            automatic int rel = 0, fn = 0, rfn = 0;
            for (int t = 0; t < 6; t++)
                for (int p = 1; p < 16; p++) begin
                    if (il(4'(p)) == 4'b0000) continue;
                    pwm_q = 4'(p);
                    #1;
                    case (t)
                        0: rst_n = 0;
                        1: ena = 0;
                        2: hw_kill_n_raw = 0;
                        3: ocp_n_raw = 0;
                        4: enable = 0;
                        5: fault_in = 1;
                    endcase
                    #0.1;
                    if (q !== 4'b0000) begin er[t]++; detail($sformatf("term %0d, no clock: %s", t, st())); end
                    if (t == 5 && fault_n !== 1'b0) fn++;
                    if (t == 0 && fault_n !== 1'b0) begin rfn++; detail({"REQ-01 fault_n in reset, no clock: ", st()}); end
                    #2;
                    if (q !== 4'b0000) er[t]++;
                    if (t == 0 && fault_n !== 1'b0) rfn++;
                    case (t)
                        0: rst_n = 1;
                        1: ena = 1;
                        2: hw_kill_n_raw = 1;
                        3: ocp_n_raw = 1;
                        4: enable = 1;
                        5: fault_in = 0;
                    endcase
                    #1;
                    // no clock edge, so nothing latched: q returns at once (not after a reset)
                    if (t != 0 && q !== il(4'(p))) begin rel++; detail($sformatf("term %0d released, no clock: %s", t, st())); end
                    if (t == 5 && fault_n !== 1'b1) fn++;
                end
            check("REQ-gate_safety-01.no_clock", er[0] == 0, er[0]);
            check("REQ-gate_safety-01.fault_n_low_no_clock", rfn == 0, rfn);
            check("REQ-gate_safety-02.no_clock", er[1] == 0, er[1]);
            check("REQ-gate_safety-03.no_clock", er[2] == 0, er[2]);
            check("REQ-gate_safety-04.no_clock", er[3] == 0, er[3]);
            check("REQ-gate_safety-05.enable_no_clock", er[4] == 0, er[4]);
            check("REQ-gate_safety-10.fault_in_no_clock", er[5] == 0 && fn == 0, er[5] + fn);
            check("REQ-gate_safety-12.no_clock_release", rel == 0, rel);
        end
        start_clock();
        clear_all();          // rst_n pulsed without a clock above; start clean

        // ============ REQ-02..04, REQ-01: with the clock running and random pwm_q; random phase
        begin
            automatic int er [4] = '{0, 0, 0, 0};          // rst_n, ena, kill, ocp
            automatic int rfn_clk = 0;
            for (int t = 0; t < 4; t++)
                for (int r = 0; r < 12; r++) begin
                    automatic int ph = $urandom_range(18, 1);
                    automatic int n = $urandom_range(6, 1);
                    if (ph == 10) ph = 11;
                    @(posedge clk);
                    #(ph);
                    pwm_q = 4'b0101;
                    case (t)
                        0: rst_n = 0;
                        1: ena = 0;
                        2: hw_kill_n_raw = 0;
                        3: ocp_n_raw = 0;
                    endcase
                    fork
                        poll_zero(n * TCLK - 0.5, er[t]);
                        if (t == 0) poll_fault_n_low(n * TCLK - 0.5, rfn_clk);
                        repeat (n) begin
                            edge_plus(1);
                            pwm_q = 4'($urandom());
                        end
                    join
                    case (t)
                        0: rst_n = 1;
                        1: ena = 1;
                        2: hw_kill_n_raw = 1;
                        3: ocp_n_raw = 1;
                    endcase
                    clear_all();
                    if (t == 0) begin enable = 1; end
                end
            check("REQ-gate_safety-01.with_clock", er[0] == 0, er[0]);
            check("REQ-gate_safety-01.fault_n_low_with_clock", rfn_clk == 0, rfn_clk);
            check("REQ-gate_safety-02.with_clock", er[1] == 0, er[1]);
            check("REQ-gate_safety-03.with_clock", er[2] == 0, er[2]);
            check("REQ-gate_safety-04.with_clock", er[3] == 0, er[3]);
        end

        // ============ REQ-06: every pattern with the clock running; pwm_q = 1111 held
        clear_all();
        m0 = mon_sum();
        e = 0;
        for (int r = 0; r < 4; r++)
            for (int p = 0; p < 16; p++) begin
                edge_plus(1);
                pwm_q = 4'(p);
                #2 if (q !== il(4'(p))) begin e++; detail({"REQ-06 pattern: ", st()}); end
            end
        check("REQ-gate_safety-06.all_patterns_clocked", e == 0, e);
        e = 0;
        edge_plus(1);
        pwm_q = 4'b1111;
        poll_zero(200 * TCLK, e);
        e2 = (fault_wdog !== 1'b0) ? 1 : 0;       // q stayed 0, so nothing to count
        check("REQ-gate_safety-06.pwm_1111_held", e == 0 && mon_sum() == m0, e + mon_sum() - m0);
        check("REQ-gate_safety-06.pwm_1111_no_wdog", e2 == 0, e2);
        e = 0;
        begin
            automatic logic [3:0] both [4] = '{4'b0011, 4'b1100, 4'b0111, 4'b1011};
            foreach (both[j]) begin
                edge_plus(1);
                pwm_q = both[j];
                #2 if (q !== il(both[j])) begin e++; detail({"REQ-06 one leg overlap: ", st()}); end
            end
        end
        check("REQ-gate_safety-06.one_leg_overlap", e == 0, e);
        pwm_q = '0;

        // ============ REQ-07 / REQ-08: 3-clk pulses at every phase, sticky, clear, REQ-10
        for (int w = 0; w < 2; w++) begin
            automatic int lat_max = -1, miss = 0, sticky = 0, clr = 0, other = 0;
            automatic string nm = w ? "08" : "07";
            for (int ph = 1; ph <= 18; ph++) begin
                if (ph == 10) continue;
                clear_all();
                edge_plus(1);
                pwm_q = 4'b0101;
                pin_pulse(w, ph, 3, lat);
                if (lat < 0 || lat > 3) begin
                    miss++;
                    detail($sformatf("REQ-%s 3-clk pulse at phase %0d ns: flag at edge %0d", nm, ph, lat));
                end
                if (lat > lat_max) lat_max = lat;
                // sticky with the pin high again: flag, q = 0, fault_n = 0 for 20 clk
                for (int c = 0; c < 20; c++) begin
                    edge_plus(1);
                    pwm_q = 4'($urandom());
                    #1;
                    if ((w ? fault_ocp : fault_kill) !== 1'b1 || q !== 4'b0000 || fault_n !== 1'b0) sticky++;
                    if ((w ? fault_kill : fault_ocp) !== 1'b0) other++;
                end
                // clear: flag 0 within 1 clk, q follows again
                pulse_clear(!w, w, 0);
                edge_plus(1);                     // clears may take effect 1 clk later
                if ((w ? fault_ocp : fault_kill) !== 1'b0 || fault_n !== 1'b1) clr++;
                pwm_q = 4'b1001;
                #1 if (q !== 4'b1001) clr++;
            end
            check($sformatf("REQ-gate_safety-%s.latched_3clk_all_phases", nm), miss == 0, miss);
            check($sformatf("REQ-gate_safety-%s.latency_max_edges", nm), lat_max >= 1 && lat_max <= 3, lat_max);
            check($sformatf("REQ-gate_safety-%s.sticky_after_pin_high", nm), sticky == 0, sticky);
            check($sformatf("REQ-gate_safety-%s.other_flag_untouched", nm), other == 0, other);
            check($sformatf("REQ-gate_safety-%s.clear_releases", nm), clr == 0, clr);
        end

        // long pulses (10 and 50 clk) also latch
        e = 0; e2 = 0;
        for (int w = 0; w < 2; w++)
            for (int j = 0; j < 2; j++) begin
                automatic int n = j ? 50 : 10;
                clear_all();
                pin_pulse(w, $urandom_range(9, 1), n, lat);
                if (lat < 1 || lat > 3) begin
                    if (w) e2++; else e++;
                end
            end
        check("REQ-gate_safety-07.long_pulses", e == 0, e);
        check("REQ-gate_safety-08.long_pulses", e2 == 0, e2);

        // ============ REQ-11: clear while the pin is still low leaves the flag set
        for (int w = 0; w < 2; w++) begin
            automatic int kept = 0, gone = 0;
            automatic string nm = w ? "ocp" : "kill";
            for (int r = 0; r < 6; r++) begin
                clear_all();
                edge_plus(5);
                if (w) ocp_n_raw = 0; else hw_kill_n_raw = 0;
                repeat (6 + r) edge_plus(1);            // cause active for >= 6 edges
                pulse_clear(!w, w, 0);
                repeat (4) begin
                    @(negedge clk);
                    if ((w ? fault_ocp : fault_kill) !== 1'b1 || q !== 4'b0000) kept++;
                end
                // a clear of every flag at once, still active
                pulse_clear(1, 1, 1);
                @(negedge clk);
                if ((w ? fault_ocp : fault_kill) !== 1'b1) kept++;
                // the pin returns high: the flag is still there until the next clear
                edge_plus(5);
                if (w) ocp_n_raw = 1; else hw_kill_n_raw = 1;
                repeat (8) edge_plus(1);
                if ((w ? fault_ocp : fault_kill) !== 1'b1) kept++;
                pulse_clear(!w, w, 0);
                edge_plus(1);
                if ((w ? fault_ocp : fault_kill) !== 1'b0) gone++;
            end
            check($sformatf("REQ-gate_safety-11.%s_clear_while_active", nm), kept == 0, kept);
            check($sformatf("REQ-gate_safety-11.%s_clear_after_cause_gone", nm), gone == 0, gone);
        end

        // ============ REQ-10: each latched flag holds q low and fault_n low (both pins + wdog)
        clear_all();
        e = 0;
        edge_plus(5);
        hw_kill_n_raw = 0; ocp_n_raw = 0;
        repeat (5) edge_plus(1);
        hw_kill_n_raw = 1; ocp_n_raw = 1;
        repeat (6) edge_plus(1);
        if (fault_kill !== 1'b1 || fault_ocp !== 1'b1) e++;
        pulse_clear(1, 0, 0);                         // ocp still latched
        for (int c = 0; c < 10; c++) begin
            pwm_q = 4'($urandom());
            #2 if (q !== 4'b0000 || fault_n !== 1'b0 || fault_ocp !== 1'b1) e++;
            edge_plus(1);
        end
        pulse_clear(0, 1, 0);
        edge_plus(1);
        if (fault_n !== 1'b1) e++;
        // fault_in with the clock running: q low at once, back at once
        for (int c = 0; c < 20; c++) begin
            edge_plus($urandom_range(9, 1));
            pwm_q = 4'b0001;
            fault_in = 1;
            #0.1 if (q !== 4'b0000 || fault_n !== 1'b0) e++;
            #3 fault_in = 0;
            #0.1 if (q !== 4'b0001 || fault_n !== 1'b1) e++;
        end
        check("REQ-gate_safety-10.flags_and_fault_in_force_low", e == 0, e);

        // ============ REQ-09: watchdog trip count, exact, for several wdog_max and patterns
        begin
            automatic int dev_max = 0, nerr = 0, qe = 0, exempt = 0, resets = 0, own = 0, cont = 0, sticky = 0, clr = 0;
            automatic int z_err = 0, z_n = 0;
            automatic int ms [10] = '{0, 1, 2, 3, 5, 17, 64, 250, 1023, 4095};
            automatic logic [3:0] pp [5] = '{4'b0001, 4'b0100, 4'b0101, 4'b1001, 4'b0110};
            clear_all();
            foreach (ms[a])
                foreach (pp[b]) begin
                    if (ms[a] >= 1023 && b > 1) continue;      // long runs: Q1 and Q3 only
                    pats.delete();
                    rep(pats, pp[b], ms[a] + 3);
                    wdog_seq(ms[a], pats, trip, qe);
                    if (ms[a] == 0) begin
                        z_n++;
                        if (trip != 1) begin
                            z_err++;
                            detail($sformatf("REQ-09 wdog_max 0 pwm_q %b: trip after edge %0d, expected 1", pp[b], trip));
                        end
                    end
                    if (trip != ms[a] + 1) begin
                        nerr++;
                        detail($sformatf("REQ-09 wdog_max %0d pwm_q %b: trip after edge %0d, expected %0d", ms[a], pp[b], trip, ms[a] + 1));
                    end
                    if (trip < 0) dev_max = 99999;
                    else if (trip > ms[a] + 1 && trip - ms[a] - 1 > dev_max) dev_max = trip - ms[a] - 1;
                    else if (trip < ms[a] + 1 && ms[a] + 1 - trip > dev_max) dev_max = ms[a] + 1 - trip;
                    // sticky for 30 clk with pwm_q low, then a clear releases it
                    repeat (30) begin
                        edge_plus(1);
                        if (fault_wdog !== 1'b1 || fault_n !== 1'b0) sticky++;
                    end
                    pulse_clear(0, 0, 1);
                    edge_plus(1);
                    if (fault_wdog !== 1'b0 || fault_n !== 1'b1) clr++;
                end
            check("REQ-gate_safety-09.trip_at_max_plus_1", nerr == 0, nerr);
            check("REQ-gate_safety-09.wdog_max_0_trips_after_1_clk", z_err == 0 && z_n == 5, z_err);
            check("REQ-gate_safety-09.trip_deviation_clk", dev_max == 0, dev_max);
            check("REQ-gate_safety-09.q_follows_then_forced_low", qe == 0, qe);
            check("REQ-gate_safety-09.sticky_until_clear", sticky == 0, sticky);
            check("REQ-gate_safety-09.clear_releases", clr == 0, clr);

            // Q2 / Q4 exempt: held for 3 * wdog_max + 20 edges, never trips
            for (int a = 0; a < 3; a++) begin
                automatic int mm = (a == 0) ? 1 : (a == 1) ? 7 : 40;
                automatic logic [3:0] ex [3] = '{4'b0010, 4'b1000, 4'b1010};
                foreach (ex[b]) begin
                    pats.delete();
                    rep(pats, ex[b], 3 * mm + 20);
                    wdog_seq(mm, pats, trip, qe);
                    if (trip != -1) begin exempt++; detail($sformatf("REQ-09 Q2/Q4 %b tripped (wdog_max %0d)", ex[b], mm)); clear_all(); end
                end
            end
            check("REQ-gate_safety-09.q2_q4_exempt", exempt == 0, exempt);

            // Counter restarts when the gate goes low: pulses of exactly wdog_max edges never trip
            for (int a = 0; a < 3; a++) begin
                automatic int mm = (a == 0) ? 1 : (a == 1) ? 3 : 50;
                automatic logic [3:0] g [2] = '{4'b0001, 4'b0100};
                foreach (g[b]) begin
                    pats.delete();
                    repeat (10) begin rep(pats, g[b], mm); rep(pats, 4'b0000, 1); end
                    wdog_seq(mm, pats, trip, qe);
                    if (trip != -1) begin resets++; clear_all(); end
                    // one edge longer trips on the first pulse
                    pats.delete();
                    rep(pats, g[b], mm + 1); rep(pats, 4'b0000, 3);
                    wdog_seq(mm, pats, trip, qe);
                    if (trip != mm + 1) resets++;
                    clear_all();
                end
            end
            check("REQ-gate_safety-09.counter_restarts", resets == 0, resets);

            // Own counter per gate: Q1 and Q3 alternate in blocks of wdog_max edges, no gap.
            // Together they are high for far more than wdog_max edges; neither alone is.
            for (int a = 0; a < 3; a++) begin
                automatic int mm = (a == 0) ? 1 : (a == 1) ? 4 : 30;
                pats.delete();
                repeat (6) begin rep(pats, 4'b0001, mm); rep(pats, 4'b0100, mm); end
                wdog_seq(mm, pats, trip, qe);
                if (trip != -1) begin own++; detail($sformatf("REQ-09 alternating Q1/Q3 blocks of %0d tripped", mm)); clear_all(); end
            end
            check("REQ-gate_safety-09.own_counter_per_gate", own == 0, own);

            // One gate held while the other toggles: the held one trips at wdog_max + 1
            for (int a = 0; a < 2; a++) begin
                automatic int mm = a ? 9 : 2;
                for (int g = 0; g < 2; g++) begin
                    pats.delete();
                    for (int j = 0; j < mm + 3; j++)
                        pats.push_back(g ? ((j % 2) ? 4'b0101 : 4'b0100) : ((j % 2) ? 4'b0101 : 4'b0001));
                    wdog_seq(mm, pats, trip, qe);
                    if (trip != mm + 1) begin cont++; detail($sformatf("REQ-09 held %s, wdog_max %0d: trip %0d", g ? "Q3" : "Q1", mm, trip)); end
                    clear_all();
                end
            end
            check("REQ-gate_safety-09.held_gate_trips_while_other_toggles", cont == 0, cont);
            wdog_max = 12'hFFF;
        end

        // ============ Random sequences: all inputs, invariants + exact watchdog model
        begin
            automatic int seg_m [12] = '{0, 1, 2, 3, 5, 8, 13, 20, 4095, 2, 7, 4095};
            automatic int base_m = mon_sum();
            automatic bit kill_busy = 0, ocp_busy = 0, rst_busy = 0;
            automatic int hold = 0;
            do_reset(1);
            clear_all();
            foreach (seg_m[s]) begin
                // quiet segment change: gates low for 3 edges, then the new limit
                rnd_on = 0;
                pwm_q = '0;
                repeat (3) edge_plus(1);
                wdog_max = 12'(seg_m[s]);
                cyc = 0; pf_kill = fault_kill; pf_ocp = fault_ocp; pf_wdog = fault_wdog;
                lr_kill = 0; lr_ocp = 0; hr_kill = 0; hr_ocp = 0; cnt1 = 0; cnt3 = 0;
                foreach (s_rst[i]) begin
                    s_rst[i] = 1; s_kill[i] = 1; s_ocp[i] = 1; s_ck[i] = 0; s_co[i] = 0; s_cw[i] = 0;
                    kill_any[i] = 1; ocp_any[i] = 1; hit_w[i] = 0; s_q[i] = '0;
                end
                // 8 settle edges are not judged (cyc <= 8) but are sampled
                rnd_on = 1;
                for (int c = 0; c < 4000; c++) begin
                    edge_plus(1);
                    clear_kill = 0; clear_ocp = 0; clear_wdog = 0;
                    if (hold <= 0) begin
                        automatic int sel = $urandom_range(9, 0);
                        pwm_q = 4'($urandom());
                        if (sel < 2) hold = $urandom_range(seg_m[s] + 3, seg_m[s] > 2 ? seg_m[s] - 1 : 1);
                        else hold = $urandom_range(8, 1);
                        if (hold > 4100) hold = 4100;
                    end
                    hold--;
                    if ($urandom_range(11, 0) == 0) clear_kill = 1;
                    if ($urandom_range(11, 0) == 0) clear_ocp = 1;
                    // only while tripped: q is then 0, so no trip can coincide with the clear
                    if (fault_wdog === 1'b1 && $urandom_range(5, 0) == 0) clear_wdog = 1;
                    if (ena === 1'b1 ? ($urandom_range(299, 0) == 0) : ($urandom_range(9, 0) == 0)) ena = ~ena;
                    if (enable === 1'b1 ? ($urandom_range(299, 0) == 0) : ($urandom_range(9, 0) == 0)) enable = ~enable;
                    if (fault_in === 1'b1 ? ($urandom_range(3, 0) == 0) : ($urandom_range(149, 0) == 0)) fault_in = ~fault_in;
                    // pin pulses: whole clk (random phase) or sub-clk glitches
                    if (!kill_busy && $urandom_range(69, 0) == 0) begin
                        automatic int ph = $urandom_range(17, 0);
                        automatic int n = $urandom_range(7, 0);
                        kill_busy = 1;
                        fork
                            begin
                                automatic int g = $urandom_range(8, 1);
                                if (ph >= 9) ph++;           // never the falling edge (+9 from here)
                                #(ph);
                                hw_kill_n_raw = 0;
                                if (ph + 1 + g == 10) g++;     // never ends on the falling edge
                                if (n == 0 && ph < 9) #(g);  // glitch inside the clk
                                else #(n * TCLK);
                                hw_kill_n_raw = 1;
                                kill_busy = 0;
                            end
                        join_none
                    end
                    if (!ocp_busy && $urandom_range(69, 0) == 0) begin
                        automatic int ph = $urandom_range(17, 0);
                        automatic int n = $urandom_range(7, 0);
                        ocp_busy = 1;
                        fork
                            begin
                                automatic int g = $urandom_range(8, 1);
                                if (ph >= 9) ph++;
                                #(ph);
                                ocp_n_raw = 0;
                                if (ph + 1 + g == 10) g++;
                                if (n == 0 && ph < 9) #(g);
                                else #(n * TCLK);
                                ocp_n_raw = 1;
                                ocp_busy = 0;
                            end
                        join_none
                    end
                    if (!rst_busy && $urandom_range(1499, 0) == 0) begin
                        automatic int ph = $urandom_range(17, 0);
                        automatic int n = $urandom_range(3, 1);
                        rst_busy = 1;
                        fork
                            begin
                                if (ph >= 9) ph++;
                                #(ph);
                                rst_n = 0;
                                #((n + 1) * TCLK - ph);      // release 1 ns after an edge
                                rst_n = 1;
                                rst_busy = 0;
                            end
                        join_none
                    end
                end
                rnd_on = 0;
                wait (!kill_busy && !ocp_busy && !rst_busy);
                clear_kill = 0; clear_ocp = 0; clear_wdog = 0;
            end
            check("REQ-gate_safety-07.random_set_within_3clk", r_kill_set == 0, r_kill_set);
            check("REQ-gate_safety-07.random_no_spurious_set", r_kill_spur == 0, r_kill_spur);
            check("REQ-gate_safety-07.random_sticky", r_kill_fall == 0, r_kill_fall);
            check("REQ-gate_safety-07.random_clear_works", r_kill_clr == 0, r_kill_clr);
            check("REQ-gate_safety-07.random_events", r_kill_n >= 20, r_kill_n);
            check("REQ-gate_safety-08.random_set_within_3clk", r_ocp_set == 0, r_ocp_set);
            check("REQ-gate_safety-08.random_no_spurious_set", r_ocp_spur == 0, r_ocp_spur);
            check("REQ-gate_safety-08.random_sticky", r_ocp_fall == 0, r_ocp_fall);
            check("REQ-gate_safety-08.random_clear_works", r_ocp_clr == 0, r_ocp_clr);
            check("REQ-gate_safety-08.random_events", r_ocp_n >= 20, r_ocp_n);
            check("REQ-gate_safety-11.random_clear_while_active", r_kill_act + r_ocp_act == 0, r_kill_act + r_ocp_act);
            check("REQ-gate_safety-11.random_clears_while_active", r_clr_act >= 10, r_clr_act);
            check("REQ-gate_safety-11.random_clears_after_cause_gone", r_clr_gone >= 10, r_clr_gone);
            check("REQ-gate_safety-09.random_trips_when_due", r_w_set == 0, r_w_set);
            check("REQ-gate_safety-09.random_trip_exact", r_w_exact == 0, r_w_exact);
            check("REQ-gate_safety-09.random_sticky", r_w_fall == 0, r_w_fall);
            check("REQ-gate_safety-09.random_clear_works", r_w_clr == 0, r_w_clr);
            check("REQ-gate_safety-09.random_trips", r_trips >= 20, r_trips);
            check("REQ-gate_safety-12.random_monitor", mon_sum() == base_m, mon_sum() - base_m);
        end

        // ============ whole-run monitor results (every test, every input change)
        check("REQ-gate_safety-06.whole_run_no_overlap", mon_overlap == 0, mon_overlap);
        check("REQ-gate_safety-10.whole_run_forced_low", mon_off == 0, mon_off);
        check("REQ-gate_safety-10.whole_run_fault_n", mon_faultn == 0, mon_faultn);
        check("REQ-gate_safety-12.whole_run_follows", mon_follow == 0, mon_follow);
        check("REQ-gate_safety-01.whole_run_flags_low_in_reset", mon_rstflags == 0, mon_rstflags);
        check("REQ-gate_safety-01.whole_run_fault_n_low_in_reset", mon_rstfaultn == 0, mon_rstfaultn);
        check("REQ-gate_safety-12.monitor_evaluations", mon_n > 10000, mon_n);

        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
