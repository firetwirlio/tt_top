// cv_cc contract testbench (docs/ai/contract-drafts/cv_cc.md, REQ-cv_cc-01..07; Blake accepted
// every proposal on 2026-11-17). Written from the contract only; the DUT is a black box.
// Prints one "@@CHECK REQ-cv_cc-NN.<name> PASS|FAIL value=<n>" line per check (value = error
// count unless stated) and "tb: ..." detail lines for the first failures.
//
// Golden numbers come from the reference model below (class CvCcRef), a line-by-line copy of
// the contract's "Arithmetic" section (steps 1..7), not from hil/model.
//
// Timing interpretation:
//   - Every output is sampled once per clk at the falling edge; inputs change 1 ns after a
//     falling edge.
//   - pair_valid is a one-clk pulse. All inputs (ADC codes, registers, mode) are presented with
//     it and held until the next pair, except in the "mode perturbation" runs of REQ-02, where
//     `mode` changes 1 clk after pair_valid (the contract samples mode at pair_valid).
//   - Latency = falling edges from the one that drives pair_valid to the first one that sees
//     u_valid = 1 (a registered response on the next edge is latency 1).
//   - Pairs are never closer than MAC_MAX + 1 clk (the contract gives no minimum spacing; the
//     system rate is one pair per PWM period, 250 clk).
//   - INT_LIMIT is held constant during a run (the contract doesn't say whether a lowered limit
//     re-clamps an integrator that skips integration; see PR questions).
//   - REQ-07 "in the next clk": the falling edge one clk after run is driven low must already
//     see u = 0, cc_active = 0, ss_done = 0.
`timescale 1ns / 1ps

module tb_cv_cc;
    localparam real TCLK    = 20.0;       // 50 MHz
    localparam int  U_MAX   = 7000;      // contract generic default (draft 898e01f)
    localparam int  MAC_MAX = 100;

    logic clk = 0;
    always #(TCLK / 2) clk = ~clk;

    logic        rst_n = 0, run = 0, pair_valid = 0;
    logic [11:0] adc_v = '0, adc_i = '0, vset = '0, iset = '0, int_limit = '0;
    logic [7:0]  kp_v = '0, ki_v = '0, kp_i = '0, ki_i = '0, gain_boost = '0, ss_rate = '0;
    logic [1:0]  mode = 2'd1;
    logic [12:0] u;
    logic        u_valid, cc_active, ss_done;

    cv_cc #(.U_MAX(U_MAX), .MAC_MAX(MAC_MAX)) dut (
        .clk(clk), .rst_n(rst_n), .run(run), .pair_valid(pair_valid),
        .adc_v(adc_v), .adc_i(adc_i), .vset(vset), .iset(iset),
        .kp_v(kp_v), .ki_v(ki_v), .kp_i(kp_i), .ki_i(ki_i), .gain_boost(gain_boost),
        .int_limit(int_limit), .ss_rate(ss_rate), .mode(mode),
        .u(u), .u_valid(u_valid), .cc_active(cc_active), .ss_done(ss_done));

    // ---------------------------------------------------------------- reporting
    int fails = 0, ndetail = 0;
    task automatic check(string name, bit ok, longint value);
        $display("@@CHECK %s %s value=%0d", name, ok ? "PASS" : "FAIL", value);
        if (!ok) fails++;
    endtask
    function automatic void detail(string s);
        if (ndetail++ < 60) $display("tb: %s", s);
    endfunction

    // ---------------------------------------------------------------- reference model
    // Contract "Arithmetic", one update. All values as plain integers; >>> on a signed longint
    // is an arithmetic shift with floor, as the contract requires.
    class CvCcRef;
        longint vref, acc_v, acc_i;
        int     u;
        bit     cc, ssd;
        longint uraw;                     // u_raw of the last step (for property checks)

        function void reset();
            vref = 0; acc_v = 0; acc_i = 0; u = 0; cc = 0; ssd = 0; uraw = 0;
        endfunction

        function longint next_vref(int vs, int ss);
            if (vref < vs) return (vref + ss > vs) ? vs : vref + ss;
            if (vref > vs) return (vref - ss < vs) ? vs : vref - ss;
            return vref;
        endfunction

        function void step(int vs, int is, int kpv, int kiv, int kpi, int kii, int gb, int il,
                           int ss, int md, int av, int ai);
            longint kpv2, kiv2, kpi2, kii2, ev, ei, L, lim, ov, oi, e, ki, a, lo;
            // 1. soft start
            vref = next_vref(vs, ss);
            // 2. gains
            kpv2 = kpv; kiv2 = kiv; kpi2 = kpi; kii2 = kii;
            if (md == 3) begin
                kpv2 = longint'(kpv) << (gb & 3);
                kpi2 = longint'(kpi) << (gb & 3);
                kiv2 = longint'(kiv) >> ((gb >> 4) & 3);
                kii2 = longint'(kii) >> ((gb >> 4) & 3);
            end
            // 3. errors
            ev = vref - av;
            ei = longint'(is) - ai;
            // 4. per loop
            L   = 2 * longint'(il);
            lim = L * 4096;
            ov  = ((kpv2 * ev) >>> 8) + (acc_v >>> 12);
            oi  = ((kpi2 * ei) >>> 8) + (acc_i >>> 12);
            // 5. min-select, tie to CV
            cc   = (oi < ov);
            uraw = cc ? oi : ov;
            u    = (uraw < 0) ? 0 : (uraw > U_MAX) ? U_MAX : int'(uraw);
            // 6. winner integrates unless anti-windup holds it
            if (cc) begin e = ei; ki = kii2; a = acc_i; end
            else    begin e = ev; ki = kiv2; a = acc_v; end
            if (!((uraw >= U_MAX && e > 0) || (uraw <= 0 && e < 0))) begin
                a = a + ki * e;
                if (a > lim)  a = lim;
                if (a < -lim) a = -lim;
            end
            // 7. loser tracks
            lo = ((u < L) ? u : L) * 4096;
            if (cc) begin acc_i = a; acc_v = lo; end
            else    begin acc_v = a; acc_i = lo; end
            ssd = (vref == vs);
        endfunction
    endclass

    CvCcRef rm = new();

    // ---------------------------------------------------------------- monitor (REQ-01, REQ-07)
    longint ncnt = 0;                     // falling edges so far
    longint pair_at = -1;                 // ncnt of the edge that drove the pending pair
    bit     pair_pending = 0;
    int     lat_max = 0, lat_viol = 0, n_extra = 0, n_missing = 0, n_chg = 0, n_x = 0;
    int     n_uv_off = 0, n_rst_out = 0, n_uv = 0;
    logic [12:0] pu = '0;
    logic   pcc = 0, pssd = 0;
    bit     got = 0;                      // set by the monitor when u_valid is seen
    int     got_u;
    bit     got_cc, got_ssd;
    longint got_lat;
    logic   run_pos = 0;                  // run as sampled at the last rising edge
    bit     rst_seen = 0;
    always @(posedge clk) run_pos = run;
    always @(negedge rst_n) rst_seen = 1;

    always @(negedge clk) begin
        ncnt++;
        if (rst_n !== 1'b1 || rst_seen) begin
            if (rst_n !== 1'b1 && ({u, cc_active, ss_done} !== '0 || u_valid !== 1'b0)) begin
                n_rst_out++;
                detail($sformatf("reset: u=%0d cc=%b ssd=%b u_valid=%b while rst_n=0 at %0t",
                                 u, cc_active, ss_done, u_valid, $time));
            end
            rst_seen     = (rst_n !== 1'b1);
            pair_pending = 0;
        end else begin
            if (run_pos !== 1'b1) pair_pending = 0;
            if (u_valid === 1'b1) begin
                n_uv++;
                if (run_pos !== 1'b1) begin
                    n_uv_off++;
                    detail($sformatf("u_valid with run=0 at %0t", $time));
                end else if (!pair_pending) begin
                    n_extra++;
                    detail($sformatf("u_valid without a pending pair_valid at %0t", $time));
                end else begin
                    got_lat = ncnt - pair_at;
                    if (got_lat > lat_max) lat_max = got_lat;
                    if (got_lat > MAC_MAX) lat_viol++;
                    pair_pending = 0;
                end
                got = 1; got_u = u; got_cc = cc_active; got_ssd = ss_done;
            end else if (u_valid !== 1'b0) begin
                n_x++;
            end else if ({u, cc_active, ss_done} !== {pu, pcc, pssd}) begin
                // Allowed only as the run-low reset to 0 (REQ-07).
                if (!(run_pos === 1'b0 && u === '0 && cc_active === 1'b0 && ss_done === 1'b0)) begin
                    n_chg++;
                    detail($sformatf("outputs changed without u_valid: u %0d->%0d cc %b->%b ssd %b->%b at %0t",
                                     pu, u, pcc, cc_active, pssd, ss_done, $time));
                end
            end
            if ($isunknown({u, cc_active, ss_done})) n_x++;
            if (pair_pending && ncnt - pair_at > MAC_MAX) begin
                n_missing++;
                pair_pending = 0;
                detail($sformatf("no u_valid within %0d clk of pair_valid at %0t", MAC_MAX, $time));
            end
        end
        pu = u; pcc = cc_active; pssd = ss_done;
    end

    // ---------------------------------------------------------------- driver
    longint last_pair = -1000;
    int     gap_min = MAC_MAX + 1, gap_max = MAC_MAX + 1;
    bit     perturb_mode = 0;
    int     mis = 0;                      // model mismatches, reset by each test
    int     n_upd_missing = 0;

    task automatic tick();
        @(negedge clk);
        #1;
    endtask

    task automatic set_run(bit r);
        tick();
        run = r;
        if (!r) rm.reset();
    endtask

    // One update: present av/ai with pair_valid (all other inputs as currently driven), wait
    // for u_valid, step the model with the inputs seen at pair_valid, compare.
    // ok = u_valid came; the DUT outputs are in got_u/got_cc/got_ssd.
    task automatic update(input int av, input int ai, output bit ok);
        int g;
        int s_vs, s_is, s_kpv, s_kiv, s_kpi, s_kii, s_gb, s_il, s_ss, s_md;
        g = (gap_max > gap_min) ? $urandom_range(gap_max, gap_min) : gap_min;
        while (ncnt < last_pair + g) tick();
        adc_v = av; adc_i = ai;
        s_vs = vset; s_is = iset; s_kpv = kp_v; s_kiv = ki_v; s_kpi = kp_i; s_kii = ki_i;
        s_gb = gain_boost; s_il = int_limit; s_ss = ss_rate; s_md = mode;
        pair_valid = 1;
        pair_at = ncnt; last_pair = ncnt; pair_pending = 1; got = 0;
        tick();
        pair_valid = 0;
        if (perturb_mode) mode = 2'($urandom_range(3, 1));
        for (int k = 0; k < MAC_MAX + 2 && !got; k++) tick();
        ok = got;
        if (perturb_mode) mode = 2'(s_md);
        rm.step(s_vs, s_is, s_kpv, s_kiv, s_kpi, s_kii, s_gb, s_il, s_ss, s_md, av, ai);
        if (!ok) begin
            n_upd_missing++;
            mis++;
            detail($sformatf("update missing (no u_valid) at %0t", $time));
        end else if (got_u !== rm.u || got_cc !== rm.cc || got_ssd !== rm.ssd) begin
            mis++;
            detail($sformatf("model mismatch at %0t: dut u=%0d cc=%b ssd=%b, ref u=%0d cc=%b ssd=%b (vref=%0d av=%0d ai=%0d vset=%0d iset=%0d kp/ki v=%0d/%0d i=%0d/%0d gb=%0h il=%0d ss=%0d mode=%0d)",
                             $time, got_u, got_cc, got_ssd, rm.u, rm.cc, rm.ssd, rm.vref, av, ai,
                             s_vs, s_is, s_kpv, s_kiv, s_kpi, s_kii, s_gb, s_il, s_ss, s_md));
        end
    endtask

    function automatic int clip12(longint x);
        return (x < 0) ? 0 : (x > 4095) ? 4095 : int'(x);
    endfunction

    // Fresh run: run low (model reset), registers as given, run high.
    task automatic start_run(int vs, int is, int kpv, int kiv, int kpi, int kii, int gb, int il,
                             int ss, int md);
        set_run(0);
        vset = 12'(vs); iset = 12'(is); kp_v = 8'(kpv); ki_v = 8'(kiv); kp_i = 8'(kpi);
        ki_i = 8'(kii); gain_boost = 8'(gb); int_limit = 12'(il); ss_rate = 8'(ss); mode = 2'(md);
        repeat (3) tick();
        set_run(1);
        repeat (3) tick();
    endtask

    // ---------------------------------------------------------------- watchdog
    initial begin
        #(4s);
        $display("@@CHECK cv_cc.tb_watchdog FAIL value=0 simulation did not finish");
        $finish;
    end

    // ---------------------------------------------------------------- tests
    initial begin
        bit ok;
        rm.reset();

        // ---------------- reset: outputs 0, no u_valid, even with run = 1 and pairs
        rst_n = 0; run = 1;
        repeat (5) tick();
        for (int k = 0; k < 3; k++) begin
            pair_valid = 1; tick(); pair_valid = 0; repeat (20) tick();
        end
        run = 0;
        tick();
        rst_n = 1;
        repeat (5) tick();

        // ======================================================== REQ-01 (extra stimulus)
        // pairs with run = 0 never give u_valid; idle run = 1 gives none either; pairs at the
        // minimum spacing and at the system rate.
        begin
            automatic int uv0 = n_uv;
            for (int k = 0; k < 5; k++) begin
                tick(); pair_valid = 1; tick(); pair_valid = 0; repeat (MAC_MAX + 10) tick();
            end
            check("REQ-cv_cc-01.no_uv_run_low", n_uv == uv0, n_uv - uv0);
            start_run(2000, 4095, 20, 10, 255, 0, 0, 3500, 10, 1);
            uv0 = n_uv;
            repeat (2000) tick();
            check("REQ-cv_cc-01.no_uv_idle", n_uv == uv0, n_uv - uv0);
            mis = 0;
            gap_min = MAC_MAX + 1; gap_max = MAC_MAX + 1;
            for (int k = 0; k < 200; k++) update($urandom_range(2500, 1500), $urandom_range(500), ok);
            gap_min = 250; gap_max = 250;
            for (int k = 0; k < 200; k++) update($urandom_range(2500, 1500), $urandom_range(500), ok);
            check("REQ-cv_cc-01.spacing_model", mis == 0, mis);
        end

        // ======================================================== REQ-02 model, 20 x 2000
        begin
            automatic int n_umax = 0, n_u0 = 0, n_cc = 0, n_cross = 0, n_vchg = 0, n_boost = 0, n_mid = 0;
            int prev_cc;
            int av, ai, pol;
            longint pv, pi_;
            mis = 0;
            for (int r = 0; r < 20; r++) begin
                automatic int kpv = (r % 3 == 0) ? $urandom_range(255) : $urandom_range(48);
                automatic int kiv = (r % 3 == 1) ? $urandom_range(255) : $urandom_range(24);
                automatic int kpi = (r % 4 == 0) ? $urandom_range(255) : $urandom_range(48);
                automatic int kii = $urandom_range(32);
                automatic int il  = (r % 5 == 0) ? 3500 : (r % 5 == 1) ? 4095 : (r % 5 == 2) ? 0 : $urandom_range(4095);
                automatic int ss  = (r == 7) ? 0 : (r % 4 == 1) ? 255 : $urandom_range(64, 1);
                automatic int vs  = $urandom_range(4095);
                automatic int is  = (r % 4 == 3) ? $urandom_range(400) : $urandom_range(4095);
                automatic int md  = $urandom_range(3, 1);
                pol = r % 5;
                // "extremes" runs: strong CV loop, full integrator range, CC out of the way,
                // so u is driven into U_MAX (adc_v = 0) and 0 (adc_v = 4095)
                if (pol == 3) begin kpv = 255; il = 4095; is = 4095; vs = 4095; end
                perturb_mode = (r % 3 == 1);
                gap_min = (r < 2) ? 250 : MAC_MAX + 1;
                gap_max = (r < 2) ? 250 : 220;
                start_run(vs, is, kpv, kiv, kpi, kii, $urandom_range(255), il, ss, md);
                av = $urandom_range(4095); ai = $urandom_range(4095);
                prev_cc = -1;
                for (int k = 0; k < 2000; k++) begin
                    // mode policy
                    if (r % 4 != 0 && $urandom_range(9) == 0) mode = 2'($urandom_range(3, 1));
                    // VSET changes during the run
                    if ((r % 2 == 1 && k == 1000) || (r % 4 == 2 && k % 250 == 249)) begin
                        vset = 12'($urandom_range(4095)); n_vchg++;
                    end
                    // occasional gain / gain_boost changes (INT_LIMIT stays constant)
                    if (r % 6 == 5 && k % 400 == 399) begin
                        kp_v = 8'($urandom_range(64)); ki_v = 8'($urandom_range(64));
                        gain_boost = 8'($urandom_range(255));
                    end
                    // ADC policy
                    case (pol)
                        0: begin av = $urandom_range(4095); ai = $urandom_range(4095); end
                        1: begin av = clip12(av + $signed($urandom_range(64)) - 32);
                                 ai = clip12(ai + $signed($urandom_range(64)) - 32); end
                        2: begin  // crude first-order plant on u
                                 av = clip12(av + ((longint'(rm.u) * 4095 / U_MAX - av) >>> 3)
                                             + $signed($urandom_range(8)) - 4);
                                 ai = clip12((rm.u >> 2) + $urandom_range(16));
                           end
                        3: begin  // extremes: drive both saturation ends
                                 av = ((k / 150) % 2) ? 4095 : 0;
                                 ai = ((k / 330) % 2) ? 4095 : $urandom_range(50); end
                        default: begin  // CC heavy
                                 av = $urandom_range(500); ai = clip12(iset + $signed($urandom_range(400)) - 100); end
                    endcase
                    update(av, ai, ok);
                    if (ok) begin
                        if (got_u == U_MAX) n_umax++;
                        if (got_u == 0) n_u0++;
                        if (got_u > 0 && got_u < U_MAX) n_mid++;
                        if (got_cc) n_cc++;
                        if (prev_cc >= 0 && prev_cc != got_cc) n_cross++;
                        prev_cc = got_cc;
                    end
                    if (mode == 3) n_boost++;
                end
            end
            perturb_mode = 0;
            check("REQ-cv_cc-02.model", mis == 0, mis);
            $display("tb: REQ-02 coverage u=U_MAX %0d, u=0 %0d, mid %0d, cc wins %0d, crossovers %0d, vset changes %0d, boost updates %0d",
                     n_umax, n_u0, n_mid, n_cc, n_cross, n_vchg, n_boost);
            check("REQ-cv_cc-02.cover_sat_umax", n_umax > 0, n_umax);
            check("REQ-cv_cc-02.cover_sat_zero", n_u0 > 0, n_u0);
            check("REQ-cv_cc-02.cover_cc_win", n_cc > 0, n_cc);
            check("REQ-cv_cc-02.cover_crossover", n_cross > 0, n_cross);
            check("REQ-cv_cc-02.cover_vset_change", n_vchg > 0, n_vchg);
        end

        // ======================================================== REQ-03 anti-windup
        // KP_V = 0, KI_V = 255, ev = +1000 (KI_V*ev = 255000 >= 4096) held constant by
        // following the reference vref; CC held losing by a large P term (KP_I = 255, ei = 4095).
        gap_min = MAC_MAX + 1; gap_max = MAC_MAX + 1;
        begin
            automatic int ils[2] = '{1000, 4095};
            automatic int durs[4] = '{10, 100, 1000, 10000};
            mis = 0;
            foreach (ils[a]) foreach (durs[b]) begin
                automatic int il = ils[a], dur = durs[b];
                automatic int level = (2 * il < U_MAX) ? 2 * il : U_MAX;
                automatic int prev_u = 0, rise_bad = 0, hold_bad = 0, cc_bad = 0, n = 0, leave = -1;
                automatic bit reached = 0;
                string nm;
                start_run(2048, 4095, 0, 255, 255, 0, 0, il, 255, 1);
                // rise
                while (!reached && n < 3000) begin
                    update(clip12(rm.next_vref(vset, ss_rate) - 1000), 0, ok);
                    n++;
                    if (got_u < prev_u) rise_bad++;
                    if (got_cc) cc_bad++;
                    prev_u = got_u;
                    reached = (got_u == level);
                end
                // hold
                for (int k = 0; k < dur; k++) begin
                    update(clip12(rm.next_vref(vset, ss_rate) - 1000), 0, ok);
                    if (got_u != level) hold_bad++;
                    if (got_cc) cc_bad++;
                end
                // reverse: ev = -1000
                for (int k = 1; k <= 5 && leave < 0; k++) begin
                    update(int'(rm.next_vref(vset, ss_rate)) + 1000, 0, ok);
                    if (ok && got_u < level) leave = k;
                end
                nm = $sformatf("REQ-cv_cc-03.L%0d_sat%0d", 2 * il, dur);
                if (!reached || rise_bad || hold_bad || cc_bad)
                    detail($sformatf("%s: reached=%0d rise_bad=%0d hold_bad=%0d cc_bad=%0d", nm,
                                     reached, rise_bad, hold_bad, cc_bad));
                check(nm, reached && rise_bad == 0 && hold_bad == 0 && cc_bad == 0
                          && leave >= 1 && leave <= 2, leave);
            end
            check("REQ-cv_cc-03.model", mis == 0, mis);
        end

        // ======================================================== REQ-04 bumpless crossover
        // KP_V = KP_I = 0, L = 8190 >= U_MAX, random-walk errors around zero, random modes and
        // KI shifts. At every update where cc_active changes, u must equal the previous u.
        begin
            automatic int n_up = 0, n_down = 0, bad = 0, prev_u, prev_cc, av, ai;
            mis = 0;
            gap_min = MAC_MAX + 1; gap_max = 160;
            for (int r = 0; r < 4; r++) begin
                start_run(2000, 1000, 0, $urandom_range(255, 1), 0, $urandom_range(255, 1),
                          $urandom_range(255), 4095, 255, $urandom_range(3, 1));
                av = 2000; ai = 1000; prev_cc = -1; prev_u = 0;
                for (int k = 0; k < 2000; k++) begin
                    if ($urandom_range(19) == 0) mode = 2'($urandom_range(3, 1));
                    av = clip12(av + $signed($urandom_range(40)) - 20);
                    ai = clip12(ai + $signed($urandom_range(40)) - 20);
                    if (av < 1700 || av > 2300) av = 2000;
                    if (ai < 700 || ai > 1300) ai = 1000;
                    update(av, ai, ok);
                    if (ok && prev_cc >= 0 && got_cc != prev_cc) begin
                        if (got_cc) n_up++; else n_down++;
                        if (got_u != prev_u) begin
                            bad++;
                            detail($sformatf("REQ-04 step at crossover: u %0d -> %0d (cc %0d->%0d)",
                                             prev_u, got_u, prev_cc, got_cc));
                        end
                    end
                    if (ok) begin prev_cc = got_cc; prev_u = got_u; end
                end
            end
            $display("tb: REQ-04 crossovers cv->cc %0d, cc->cv %0d", n_up, n_down);
            check("REQ-cv_cc-04.no_step", bad == 0, bad);
            check("REQ-cv_cc-04.cover_cv_to_cc", n_up > 0, n_up);
            check("REQ-cv_cc-04.cover_cc_to_cv", n_down > 0, n_down);
            check("REQ-cv_cc-04.model", mis == 0, mis);
        end

        // ======================================================== REQ-05 soft start
        // P-only observation: mode 3, gain_boost = 1 (KP' = 510), KP_V = 255, KI = 0, L = 0,
        // adc_v = 0, so u = (510 * vref) >> 8, which is injective while u <= U_MAX (vref <= 3513 at U_MAX 7000).
        // CC loses (KP_I' = 510, ei = 4095).
        begin
            int inv[int];
            automatic int cases_v[6] = '{3000, 3000, 3400, 100, 1, 2999};
            automatic int cases_r[6] = '{1, 7, 255, 3, 1, 250};
            mis = 0;
            for (int v = 0; ((510 * v) >> 8) <= U_MAX; v++) inv[(510 * v) >> 8] = v;
            gap_min = MAC_MAX + 1; gap_max = MAC_MAX + 1;
            foreach (cases_v[c]) begin
                automatic int V = cases_v[c], R = cases_r[c];
                automatic int N = (V + R - 1) / R;
                automatic int prev = 0, step_bad = 0, first = -1, after_bad = 0, vo;
                automatic int V2, N2, first2 = -1;
                start_run(V, 4095, 255, 0, 255, 0, 1, 0, R, 3);
                for (int n = 1; n <= N + 5; n++) begin
                    update(0, 0, ok);
                    vo = inv.exists(got_u) ? inv[got_u] : -1;
                    if (vo < 0 || vo - prev > R || vo < prev) step_bad++;
                    if (got_ssd && first < 0) first = n;
                    if (first > 0 && !got_ssd) after_bad++;
                    prev = vo;
                end
                // ramp down to V/3 at the same rate
                V2 = V / 3;
                N2 = (V - V2 + R - 1) / R;
                vset = 12'(V2);
                for (int n = 1; n <= N2 + 5; n++) begin
                    update(0, 0, ok);
                    vo = inv.exists(got_u) ? inv[got_u] : -1;
                    if (vo < 0 || prev - vo > R || vo > prev) step_bad++;
                    if (got_ssd && first2 < 0) first2 = n;
                    if (first2 > 0 && !got_ssd) after_bad++;
                    prev = vo;
                end
                if (step_bad || after_bad)
                    detail($sformatf("REQ-05 V=%0d R=%0d: step_bad=%0d after_bad=%0d", V, R, step_bad, after_bad));
                check($sformatf("REQ-cv_cc-05.up_V%0d_R%0d", V, R), first == N, first - N);
                check($sformatf("REQ-cv_cc-05.down_V%0d_R%0d", V, R), first2 == N2, first2 - N2);
                check($sformatf("REQ-cv_cc-05.step_V%0d_R%0d", V, R), step_bad == 0 && after_bad == 0,
                      step_bad + after_bad);
            end
            // SS_RATE = 0 freezes vref: from 0 ...
            begin
                automatic int bad = 0, held;
                start_run(2000, 4095, 255, 0, 255, 0, 1, 0, 0, 3);
                for (int n = 0; n < 50; n++) begin
                    update(0, 0, ok);
                    if (got_u != 0 || got_ssd) bad++;
                end
                // ... and mid-ramp
                ss_rate = 8'd5;
                for (int n = 0; n < 20; n++) update(0, 0, ok);
                ss_rate = 8'd0;
                held = got_u;
                for (int n = 0; n < 50; n++) begin
                    update(0, 0, ok);
                    if (got_u != held || got_ssd) bad++;
                end
                check("REQ-cv_cc-05.ss_rate0_freeze", bad == 0 && held == (510 * 100) >> 8, bad);
            end
            check("REQ-cv_cc-05.model", mis == 0, mis);
        end

        // ======================================================== REQ-06 gain scheduling
        // P-only: KI = 0 and INT_LIMIT = 0 (L = 0, so both integrators stay at 0 and the
        // loser's tracking adds nothing). Expected u computed directly from REQ-06's formula.
        begin
            automatic int bad = 0;
            int nwin[4][2];
            automatic int nshift = 0;
            mis = 0;
            foreach (nwin[a, b]) nwin[a][b] = 0;
            gap_min = MAC_MAX + 1; gap_max = 140;
            for (int md = 1; md <= 3; md++) begin
                start_run(2048, 2048, 0, 0, 0, 0, 0, 0, 255, md);
                for (int n = 0; n < 3000; n++) begin
                    longint kpv, kpi, ev, ei, pv, pi_, exp_u;
                    int av, ai;
                    bit exp_cc;
                    kp_v = 8'($urandom_range(255)); kp_i = 8'($urandom_range(255));
                    gain_boost = 8'($urandom_range(255));
                    if ($urandom_range(49) == 0) vset = 12'($urandom_range(4095));
                    iset = 12'($urandom_range(4095));
                    av = $urandom_range(4095); ai = $urandom_range(4095);
                    kpv = kp_v; kpi = kp_i;
                    if (md == 3) begin
                        kpv = kpv << gain_boost[1:0];
                        kpi = kpi << gain_boost[1:0];
                        if (gain_boost[1:0] != 0) nshift++;
                    end
                    ev = rm.next_vref(vset, ss_rate) - av;
                    ei = longint'(iset) - ai;
                    pv = (kpv * ev) >>> 8;
                    pi_ = (kpi * ei) >>> 8;
                    exp_cc = (pi_ < pv);
                    exp_u = exp_cc ? pi_ : pv;
                    exp_u = (exp_u < 0) ? 0 : (exp_u > U_MAX) ? U_MAX : exp_u;
                    update(av, ai, ok);
                    if (!ok || got_u != exp_u || got_cc != exp_cc) begin
                        bad++;
                        detail($sformatf("REQ-06 mode %0d kp_v=%0d kp_i=%0d gb=%0h ev=%0d ei=%0d: u=%0d cc=%b, expected %0d %b",
                                         md, kp_v, kp_i, gain_boost, ev, ei, got_u, got_cc, exp_u, exp_cc));
                    end
                    nwin[md][exp_cc]++;
                end
            end
            check("REQ-cv_cc-06.p_only", bad == 0, bad);
            check("REQ-cv_cc-06.cover_both_loops_all_modes",
                  nwin[1][0] > 0 && nwin[1][1] > 0 && nwin[2][0] > 0 && nwin[2][1] > 0
                  && nwin[3][0] > 0 && nwin[3][1] > 0 && nshift > 0, nshift);
            check("REQ-cv_cc-06.model", mis == 0, mis);
        end

        // ======================================================== REQ-07 run low resets
        begin
            automatic int bad_out = 0, bad_ss = 0, bad_int = 0, bad_mid = 0, bad_rst = 0, uv0;
            mis = 0;
            gap_min = MAC_MAX + 1; gap_max = MAC_MAX + 1;
            for (int it = 0; it < 10; it++) begin
                automatic int R = $urandom_range(40, 5);
                // (a) mid soft-start, with the integrators charged (KI_V > 0, L > 0)
                start_run(3000, 4095, 255, $urandom_range(255, 1), 255, 0, 1, 3500, R, 3);
                repeat ($urandom_range(30, 3)) update(0, 0, ok);
                // let it settle for a random time after the last u_valid, then drop run
                repeat ($urandom_range(20)) tick();
                run = 0; rm.reset();
                @(negedge clk);
                if (u !== '0 || cc_active !== 1'b0 || ss_done !== 1'b0) begin
                    bad_out++;
                    detail($sformatf("REQ-07 one clk after run fell: u=%0d cc=%b ssd=%b", u, cc_active, ss_done));
                end
                #1;
                // pairs while run = 0: no u_valid (monitor counts n_uv_off / n_extra)
                uv0 = n_uv;
                repeat (3) begin pair_valid = 1; tick(); pair_valid = 0; repeat (MAC_MAX + 5) tick(); end
                if (n_uv != uv0) bad_out++;
                // restart: P-only view of vref (KI_V = 0 now, so u = f(vref) unless the
                // integrator survived the run-low)
                ki_v = 8'd0;
                set_run(1); repeat (3) tick();
                update(0, 0, ok);
                if (!ok || got_u != (510 * R) >> 8 || got_ssd) begin
                    bad_ss++;
                    detail($sformatf("REQ-07 restart: first u=%0d, expected %0d (vref = %0d)", got_u, (510 * R) >> 8, R));
                end
                // (b) integrator cleared: KP = 0, KI > 0. First update after the restart must be 0.
                start_run(3000, 4095, 0, 200, 255, 0, 0, 3500, 255, 1);
                repeat (40) update(1000, 0, ok);
                if (got_u == 0) detail("REQ-07(b): integrator did not charge");
                set_run(0); repeat (5) tick();
                set_run(1); repeat (3) tick();
                update(rm.next_vref(vset, ss_rate), 0, ok);   // ev = 0 on the first update
                if (!ok || got_u != 0) begin
                    bad_int++;
                    detail($sformatf("REQ-07 integrator not cleared: first u after restart %0d", got_u));
                end
                // (c) run falls while the MAC is busy: no u_valid, fresh start afterwards
                start_run(3000, 4095, 255, 50, 255, 0, 1, 3500, R, 3);
                repeat (5) update(0, 0, ok);
                repeat (MAC_MAX + 1) tick();
                pair_valid = 1; pair_at = ncnt; last_pair = ncnt; pair_pending = 1; got = 0;
                tick(); pair_valid = 0;
                repeat ($urandom_range(2)) tick();
                // a u_valid before run falls is legal (short latency); count only later ones
                run = 0; rm.reset();
                uv0 = n_uv;
                repeat (MAC_MAX + 10) tick();
                if (n_uv != uv0) begin
                    bad_mid++;
                    detail("REQ-07 u_valid after run fell during the computation");
                end
                ki_v = 8'd0;
                set_run(1); repeat (3) tick();
                update(0, 0, ok);
                if (!ok || got_u != (510 * R) >> 8) bad_mid++;
                // (d) rst_n asserted asynchronously mid-run
                start_run(3000, 4095, 255, 50, 255, 0, 1, 3500, R, 3);
                repeat (5) update(0, 0, ok);
                #7 rst_n = 0;
                #3 if (u !== '0 || cc_active !== 1'b0 || ss_done !== 1'b0) begin
                    bad_rst++;
                    detail($sformatf("REQ-07 rst_n low: u=%0d cc=%b ssd=%b (async)", u, cc_active, ss_done));
                end
                run = 0; rm.reset();
                repeat (5) tick();
                rst_n = 1;
                ki_v = 8'd0;
                repeat (3) tick();
                set_run(1); repeat (3) tick();
                update(0, 0, ok);
                if (!ok || got_u != (510 * R) >> 8) bad_rst++;
            end
            check("REQ-cv_cc-07.run_low_outputs", bad_out == 0, bad_out);
            check("REQ-cv_cc-07.restart_soft_start", bad_ss == 0, bad_ss);
            check("REQ-cv_cc-07.integrators_cleared", bad_int == 0, bad_int);
            check("REQ-cv_cc-07.run_low_mid_compute", bad_mid == 0, bad_mid);
            check("REQ-cv_cc-07.rst_n", bad_rst == 0 && n_rst_out == 0, bad_rst + n_rst_out);
            check("REQ-cv_cc-07.model", mis == 0, mis);
        end

        // ======================================================== REQ-01 summary (whole run)
        repeat (MAC_MAX + 5) tick();
        $display("tb: u_valid strobes %0d, max latency %0d clk", n_uv, lat_max);
        check("REQ-cv_cc-01.latency", lat_viol == 0 && lat_max <= MAC_MAX && n_uv > 0, lat_max);
        check("REQ-cv_cc-01.missing", n_missing == 0 && n_upd_missing == 0, n_missing + n_upd_missing);
        check("REQ-cv_cc-01.extra", n_extra == 0 && n_uv_off == 0, n_extra + n_uv_off);
        check("REQ-cv_cc-01.outputs_only_on_u_valid", n_chg == 0, n_chg);
        check("REQ-cv_cc-01.no_x", n_x == 0, n_x);

        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
