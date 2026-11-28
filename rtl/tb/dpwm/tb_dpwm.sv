// dpwm contract testbench (docs/contracts/dpwm.md, REQ-dpwm-01..09).
// Written from the contract only; the DUT is a black box. Prints one
// "@@CHECK REQ-dpwm-NN.<name> PASS|FAIL value=<n>" line per check (value = error count unless
// stated) and "tb: ..." detail lines for the first mismatches.
//
// Timing interpretation (see the PR body): every output is sampled once per clk, at the falling
// edge. All outputs describe the same counter value c in the same clk cycle: the cycle in which
// period_end = 1 is c = period-1, the next cycle is c = 0 of the next period, sample_strobe is
// high in the cycle with c = sample_point, and period_index is constant for the whole period
// and is the index the dither of that period uses. Inputs change at the falling edge, at least
// 2 clk away from a period boundary when a test depends on which period picks them up.
//
// pwm_q bit 0 = Q1 (buck active), 1 = Q2 (buck complementary),
//       bit 2 = Q3 (boost active), 3 = Q4 (boost complementary).
`timescale 1ns / 1ps

// Loop-local stimulus and scoreboard initializers must run on each iteration.
module automatic tb_dpwm;
    localparam real TCLK = 20.0;          // 50 MHz
    localparam int  MAXP = 1100;          // longest period we ever wait for (period <= 1023)

    logic clk = 0;
    always #(TCLK / 2) clk = ~clk;

    logic        rst_n = 0;
    logic [9:0]  period = 10'd20;
    logic [13:0] d1 = '0, d2 = '0;
    logic [4:0]  dt_rise = '0, dt_fall = '0;
    logic        dither_en = 0;
    logic [9:0]  sample_point = '0;
    logic [3:0]  pwm_q;
    logic        period_end, sample_strobe;
    logic [3:0]  period_index;

    dpwm dut (
        .clk(clk), .rst_n(rst_n), .period(period), .d1(d1), .d2(d2),
        .dt_rise(dt_rise), .dt_fall(dt_fall), .dither_en(dither_en),
        .sample_point(sample_point), .pwm_q(pwm_q), .period_end(period_end),
        .sample_strobe(sample_strobe), .period_index(period_index));

    // ---------------------------------------------------------------- settings
    typedef struct {
        int n, d1, d2, dtr, dtf, den, sp;   // d1/d2 in 10.4 format (counts * 16 + frac)
    } set_t;

    set_t cur;          // settings the DUT is running now (after a settle)
    set_t st1, st2;     // staged settings for next_period()

    task automatic apply(set_t s);
        period       = s.n[9:0];
        d1           = s.d1[13:0];
        d2           = s.d2[13:0];
        dt_rise      = s.dtr[4:0];
        dt_fall      = s.dtf[4:0];
        dither_en    = s.den[0];
        sample_point = s.sp[9:0];
    endtask

    function automatic set_t mk(int n, int d1i, int d2i, int dtr, int dtf, int den, int sp);
        set_t s;
        s.n = n; s.d1 = d1i; s.d2 = d2i; s.dtr = dtr; s.dtf = dtf; s.den = den; s.sp = sp;
        return s;
    endfunction

    // ---------------------------------------------------------------- reporting
    int fails = 0, ndetail = 0;
    task automatic check(string name, bit ok, longint value);
        $display("@@CHECK %s %s value=%0d", name, ok ? "PASS" : "FAIL", value);
        if (!ok) fails++;
    endtask

    // ---------------------------------------------------------------- continuous monitors
    // REQ-dpwm-03: active and complementary of a leg never on together, any time, any test.
    int overlap_viol = 0;
    always @(negedge clk)
        if ((pwm_q[0] === 1'b1 && pwm_q[1] === 1'b1) || (pwm_q[2] === 1'b1 && pwm_q[3] === 1'b1))
            overlap_viol++;

    // ---------------------------------------------------------------- one period capture
    logic [3:0] pq [0:MAXP];   // pwm_q per counter value of the last captured period
    int   plen;                // its length in clk (-1: no period_end within MAXP clk)
    int   ss_cnt, ss_pos;      // sample_strobe count / position in that period (X counts 100)
    logic [3:0] p_pi;          // period_index at c = 0
    bit   p_pi_const;          // period_index constant over the period
    logic [3:0] last_pi;
    bit   have_last_pi = 0;
    int   pi_seq_err = 0;      // period_index not +1 mod 16 per period, or not constant

    // Capture the next period. Must be called right after a period_end sample (or after
    // reset_check), so the first sample is c = 0. Applies st1 after sampling c = c1 and st2
    // after sampling c = c2 (-1: never).
    task automatic next_period(input int c1 = -1, input int c2 = -1);
        int c = 0;
        ss_cnt = 0; ss_pos = -1; p_pi_const = 1; plen = -1;
        forever begin
            @(negedge clk);
            if (c <= MAXP) pq[c] = pwm_q;
            if (c == 0) p_pi = period_index;
            else if (period_index !== p_pi) p_pi_const = 0;
            if (sample_strobe === 1'b1) begin ss_cnt++; ss_pos = c; end
            else if (sample_strobe !== 1'b0) ss_cnt += 100;
            if (c == c1) apply(st1);
            if (c == c2) apply(st2);
            c++;
            if (period_end === 1'b1) break;
            if (c > MAXP) begin
                if (ndetail++ < 40) $display("tb: no period_end within %0d clk at %0t", MAXP, $time);
                return;
            end
        end
        plen = c;
        if (have_last_pi && p_pi !== last_pi + 4'd1) pi_seq_err++;
        if (!p_pi_const || $isunknown(p_pi)) pi_seq_err++;
        last_pi = p_pi;
        have_last_pi = 1;
    endtask

    // Apply s mid-period and drop the transition periods; afterwards the DUT runs s.
    task automatic settle(set_t s);
        st1 = s;
        next_period(1);
        next_period();
        cur = s;
    endtask

    // ---------------------------------------------------------------- contract rule
    function automatic int bitrev4(int k);
        return ((k & 1) << 3) | ((k & 2) << 1) | ((k & 4) >> 1) | ((k & 8) >> 3);
    endfunction

    // Integer duty of this period: d = int + 1 when bitrev4(period_index) < frac, else int.
    function automatic int dith(int duty16, logic [3:0] pidx, int den);
        int k = $isunknown(pidx) ? 0 : int'(pidx);
        return (duty16 >> 4) + ((den != 0 && bitrev4(k) < (duty16 & 15)) ? 1 : 0);
    endfunction

    // Leg rule: {complementary, active} for counter c.
    function automatic logic [1:0] leg(int c, int n, int d, int dtr, int dtf);
        if (d <= 0) return 2'b10;
        if (d >= n) return 2'b01;
        return {(c >= d + dtf && c < n) ? 1'b1 : 1'b0, (c >= dtr && c < d) ? 1'b1 : 1'b0};
    endfunction

    // Compare the captured period with the rule for settings s. Sets e_leg1/e_leg2 (mismatching
    // cycles per leg) and e_len (1 if the length is wrong); returns their sum.
    int e_leg1, e_leg2, e_len;
    function automatic int cmp_period(set_t s, string tag);
        int dd1 = dith(s.d1, p_pi, s.den), dd2 = dith(s.d2, p_pi, s.den);
        int lim = (plen < s.n) ? plen : s.n;
        logic [3:0] exp;
        int first = -1;
        e_leg1 = 0; e_leg2 = 0;
        e_len = (plen != s.n) ? 1 : 0;
        for (int c = 0; c < lim; c++) begin
            exp = {leg(c, s.n, dd2, s.dtr, s.dtf), leg(c, s.n, dd1, s.dtr, s.dtf)};
            if (pq[c][1:0] !== exp[1:0]) e_leg1++;
            if (pq[c][3:2] !== exp[3:2]) e_leg2++;
            if (pq[c] !== exp && first < 0) first = c;
        end
        if ((e_leg1 + e_leg2 + e_len) != 0 && ndetail++ < 40)
            $display("tb: %s: n=%0d d1=%0d.%0d d2=%0d.%0d dt=%0d/%0d dither=%0d pi=%0d -> len %0d, %0d+%0d bad clk, first c=%0d exp=%b got=%b",
                     tag, s.n, s.d1 >> 4, s.d1 & 15, s.d2 >> 4, s.d2 & 15, s.dtr, s.dtf, s.den, p_pi,
                     plen, e_leg1, e_leg2, first, first >= 0 ? exp_at(s, first) : 4'b0,
                     first >= 0 ? pq[first] : 4'b0);
        return e_leg1 + e_leg2 + e_len;
    endfunction

    function automatic logic [3:0] exp_at(set_t s, int c);
        return {leg(c, s.n, dith(s.d2, p_pi, s.den), s.dtr, s.dtf),
                leg(c, s.n, dith(s.d1, p_pi, s.den), s.dtr, s.dtf)};
    endfunction

    // ---------------------------------------------------------------- REQ-dpwm-08 helper
    // Call with rst_n = 0. Checks pwm_q = 0 in reset, releases reset, checks pwm_q = 0 until the
    // first full period starts (= period_end - period + 1), then two clean periods.
    int r_low, r_pre, r_after;
    task automatic reset_check(string tag);
        logic [3:0] q [0:MAXP + 8];
        int idx = 0, te = -1;
        have_last_pi = 0;
        repeat (8) begin
            @(negedge clk);
            if (pwm_q !== 4'b0) r_low++;
        end
        rst_n = 1;
        while (idx < cur.n + 8) begin
            @(negedge clk);
            q[idx] = pwm_q;
            if (period_end === 1'b1) begin te = idx; break; end
            idx++;
        end
        if (te < 0) begin
            r_pre++;
            if (ndetail++ < 40) $display("tb: %s: no period_end within period+8 clk of reset release", tag);
        end else begin
            // Cycles before the first full period must be 0. If the first period_end comes
            // sooner than `period` clk after release, that whole first period is partial.
            for (int i = 0; i <= ((te + 1 < cur.n) ? te : te - cur.n); i++)
                if (q[i] !== 4'b0) begin
                    r_pre++;
                    if (ndetail++ < 40) $display("tb: %s: pwm_q=%b %0d clk after reset release, before the first full period (first period_end %0d clk after release, period %0d)",
                                                 tag, q[i], i, te, cur.n);
                end
        end
        repeat (2) begin
            next_period();
            if (cmp_period(cur, {tag, " after reset"}) != 0) r_after++;
        end
    endtask

    // ---------------------------------------------------------------- vectors (REQ-dpwm-09)
    int vec_n [$], vec_d1 [$], vec_d2 [$], vec_dtr [$], vec_dtf [$], vec_den [$];
    int vec_iv [$];   // 16 * 8 interval bounds per setting
    task automatic load_vectors(string path);
        int fd, r, v;
        fd = $fopen(path, "r");
        if (fd == 0) begin
            $display("tb: cannot open vector file %s", path);
            return;
        end
        while (!$feof(fd)) begin
            int row [6];
            r = 0;
            for (int i = 0; i < 6; i++) r += $fscanf(fd, "%d", row[i]);
            if (r != 6) break;
            vec_n.push_back(row[0]); vec_d1.push_back(row[1]); vec_d2.push_back(row[2]);
            vec_dtr.push_back(row[3]); vec_dtf.push_back(row[4]); vec_den.push_back(row[5]);
            for (int i = 0; i < 128; i++) begin
                r = $fscanf(fd, "%d", v);
                vec_iv.push_back(v);
            end
        end
        $fclose(fd);
    endtask

    function automatic int cmp_model(int j, string tag);
        int base = j * 128 + (($isunknown(p_pi) ? 0 : int'(p_pi)) * 8);
        int bad = 0, first = -1;
        logic [3:0] exp;
        if (plen != vec_n[j]) bad++;
        for (int c = 0; c < plen && c < vec_n[j]; c++) begin
            exp[0] = (c >= vec_iv[base + 0] && c < vec_iv[base + 1]);
            exp[1] = (c >= vec_iv[base + 2] && c < vec_iv[base + 3]);
            exp[2] = (c >= vec_iv[base + 4] && c < vec_iv[base + 5]);
            exp[3] = (c >= vec_iv[base + 6] && c < vec_iv[base + 7]);
            if (pq[c] !== exp) begin
                bad++;
                if (first < 0) first = c;
            end
        end
        if (bad != 0 && ndetail++ < 40)
            $display("tb: %s: setting %0d (n=%0d d1=%0d d2=%0d dt=%0d/%0d dither=%0d) pi=%0d len=%0d: %0d bad clk, first c=%0d",
                     tag, j, vec_n[j], vec_d1[j], vec_d2[j], vec_dtr[j], vec_dtf[j], vec_den[j], p_pi,
                     plen, bad, first);
        return bad;
    endfunction

    // ---------------------------------------------------------------- random settings (REQ-07)
    function automatic set_t rand_set();
        set_t s;
        s.n   = $urandom_range(64, 8);
        s.d1  = ($urandom_range(s.n + 2, 0) << 4) | $urandom_range(15, 0);
        s.d2  = ($urandom_range(s.n + 2, 0) << 4) | $urandom_range(15, 0);
        s.dtr = $urandom_range(7, 0);
        s.dtf = $urandom_range(7, 0);
        s.den = $urandom_range(1, 0);
        s.sp  = $urandom_range(s.n, 0);
        return s;
    endfunction

    // ---------------------------------------------------------------- watchdog
    initial begin
        #(400ms);
        $display("@@CHECK dpwm.tb_watchdog FAIL value=0 simulation did not finish");
        $display("tb: FAIL watchdog");
        $finish;
    end

    // ---------------------------------------------------------------- tests
    initial begin
        string vec_path;
        int e, e2, viol0;
        set_t s;

        process::self().srandom(20261103);
        if (!$value$plusargs("vec=%s", vec_path)) vec_path = "dpwm_vectors.txt";

        // ============ REQ-dpwm-08: power-on reset. Q2 and Q3 would be on all period, so any
        // output before the first full period shows up.
        r_low = 0; r_pre = 0; r_after = 0;
        cur = mk(20, 0, 20 << 4, 2, 3, 0, 5);
        apply(cur);
        rst_n = 0;
        reset_check("por");

        // ============ REQ-dpwm-01: period length and one period_end per period
        begin
            int ns [6] = '{4, 5, 7, 16, 100, 1023};
            foreach (ns[i]) begin
                e = 0;
                settle(mk(ns[i], (ns[i] / 2) << 4, (ns[i] / 3) << 4, 1, 1, 0, 0));
                repeat (3) begin
                    next_period();
                    if (plen != ns[i]) begin
                        e++;
                        if (ndetail++ < 40) $display("tb: period=%0d measured %0d clk between period_end", ns[i], plen);
                    end
                end
                check($sformatf("REQ-dpwm-01.period%0d", ns[i]), e == 0, e);
            end
        end

        // ============ REQ-dpwm-02: corner duties, both legs, several period / dead-time sets
        begin
            int ce [8] = '{default: 0};
            string cn [8] = '{"d0", "d1", "dtr", "dtr_p1", "half", "n_m_dtf_m1", "n_m1", "n"};
            int combos [4][3] = '{'{100, 3, 5}, '{37, 0, 0}, '{1023, 31, 31}, '{16, 1, 2}};
            foreach (combos[k]) begin
                int n = combos[k][0], dtr = combos[k][1], dtf = combos[k][2];
                int cv [8];
                cv = '{0, 1, dtr, dtr + 1, n / 2, n - dtf - 1, n - 1, n};
                for (int i = 0; i < 8; i++) begin
                    settle(mk(n, cv[i] << 4, cv[7 - i] << 4, dtr, dtf, 0, 0));
                    repeat (2) begin
                        next_period();
                        void'(cmp_period(cur, $sformatf("REQ-02 %s/%s", cn[i], cn[7 - i])));
                        ce[i]     += e_leg1 + e_len;
                        ce[7 - i] += e_leg2 + e_len;
                    end
                end
            end
            foreach (cn[i]) check($sformatf("REQ-dpwm-02.%s", cn[i]), ce[i] == 0, ce[i]);
        end

        // ============ REQ-dpwm-03 (and the rule at every d): sweep d, dt_rise, dt_fall incl. 0
        begin
            int dts [5] = '{0, 1, 2, 5, 31};
            viol0 = overlap_viol;
            e = 0;
            foreach (dts[a]) foreach (dts[b])
                for (int d = 0; d <= 13; d++) begin
                    settle(mk(12, d << 4, (13 - d) << 4, dts[a], dts[b], 0, 0));
                    next_period();
                    if (cmp_period(cur, "REQ-02 sweep") != 0) e++;
                end
            check("REQ-dpwm-03.sweep", overlap_viol == viol0, overlap_viol - viol0);
            check("REQ-dpwm-02.sweep", e == 0, e);
        end

        // ============ REQ-dpwm-04: dither mean over 16 periods = int + frac/16, all 16 fracs
        for (int f = 0; f < 16; f++) begin
            int on1 = 0, on3 = 0, x1, x3;
            e2 = 0;
            settle(mk(64, (20 << 4) | f, (40 << 4) | (15 - f), 0, 0, 1, 0));
            repeat (16) begin
                next_period();
                if (cmp_period(cur, "REQ-04") != 0) e2++;
                for (int c = 0; c < plen && c < 64; c++) begin
                    on1 += (pq[c][0] === 1'b1);
                    on3 += (pq[c][2] === 1'b1);
                end
            end
            x1 = 16 * 20 + f;
            x3 = 16 * 40 + (15 - f);
            e = ((on1 > x1) ? on1 - x1 : x1 - on1) + ((on3 > x3) ? on3 - x3 : x3 - on3);
            if (e != 0 && ndetail++ < 40)
                $display("tb: REQ-04 frac=%0d: Q1 on %0d clk in 16 periods (exp %0d), Q3 on %0d (exp %0d)", f, on1, x1, on3, x3);
            check($sformatf("REQ-dpwm-04.frac%0d", f), e == 0 && e2 == 0, e + e2);
        end

        // ============ REQ-dpwm-05: dither off ignores the fraction
        e = 0;
        for (int f = 0; f < 16; f++) begin
            settle(mk(64, (20 << 4) | f, (40 << 4) | f, 2, 3, 0, 0));
            repeat (16) begin
                next_period();
                // the rule with den = 0 already uses the integer part only
                if (cmp_period(cur, "REQ-05") != 0) e++;
            end
        end
        check("REQ-dpwm-05.frac_ignored", e == 0, e);

        // ============ REQ-dpwm-06: sample_strobe once per period at sample_point, none if >= period
        begin
            int sps [10][2] = '{'{50, 0}, '{50, 1}, '{50, 25}, '{50, 49}, '{50, 50}, '{50, 51},
                                '{50, 1023}, '{4, 3}, '{4, 4}, '{1023, 1022}};
            foreach (sps[k]) begin
                int n = sps[k][0], sp = sps[k][1];
                e = 0;
                settle(mk(n, (n / 2) << 4, 0, 1, 1, 0, sp));
                repeat (3) begin
                    next_period();
                    if (sp < n ? (ss_cnt != 1 || ss_pos != sp) : (ss_cnt != 0)) begin
                        e++;
                        if (ndetail++ < 40)
                            $display("tb: REQ-06 period=%0d sample_point=%0d: %0d strobes, last at c=%0d", n, sp, ss_cnt, ss_pos);
                    end
                end
                check($sformatf("REQ-dpwm-06.n%0d_sp%0d", n, sp), e == 0, e);
            end
        end

        // ============ REQ-dpwm-07: changes apply only at the start of a period
        begin
            set_t prev;
            int bad = 0, badlen = 0;
            // 200 periods; inside each, two changes at random points >= 2 clk from either
            // boundary. Each period must be entirely the settings of the last change made
            // in the period before it.
            prev = rand_set();
            settle(prev);
            for (int k = 0; k < 200; k++) begin
                int c1 = $urandom_range(prev.n - 3, 2);
                int c2 = $urandom_range(prev.n - 3, c1);
                st1 = rand_set();
                st2 = rand_set();
                next_period(c1, c2);
                if (cmp_period(prev, "REQ-07 random") != 0) bad++;
                if (e_len) badlen++;
                prev = st2;
            end
            next_period();
            if (cmp_period(prev, "REQ-07 random") != 0) bad++;
            cur = prev;
            check("REQ-dpwm-07.random_changes", bad == 0, bad);
            check("REQ-dpwm-07.random_period_len", badlen == 0, badlen);

            // period shrink / grow mid-period: the running period keeps its length
            e = 0;
            settle(mk(1023, 300 << 4, 100 << 4, 4, 4, 0, 0));
            st1 = mk(10, 5 << 4, 3 << 4, 1, 1, 0, 0);
            next_period(500);
            if (cmp_period(cur, "REQ-07 shrink, running") != 0) e++;
            cur = st1;
            next_period();
            if (cmp_period(cur, "REQ-07 shrink, next") != 0) e++;
            check("REQ-dpwm-07.period_shrink", e == 0, e);
            e = 0;
            st1 = mk(700, 350 << 4, 100 << 4, 2, 2, 0, 0);
            next_period(5);
            if (cmp_period(cur, "REQ-07 grow, running") != 0) e++;
            cur = st1;
            next_period();
            if (cmp_period(cur, "REQ-07 grow, next") != 0) e++;
            check("REQ-dpwm-07.period_grow", e == 0, e);
        end

        // ============ REQ-dpwm-09: 1000 random settings x 16 periods against psumodel
        begin
            int nset, bad = 0;
            load_vectors(vec_path);
            nset = vec_n.size();
            if (nset > 0) begin
                settle(mk(vec_n[0], vec_d1[0], vec_d2[0], vec_dtr[0], vec_dtf[0], vec_den[0], 0));
                for (int j = 0; j < nset; j++) begin
                    for (int p = 0; p < 16; p++) begin
                        // change to the next setting inside the last period of this one
                        if (p == 15 && j + 1 < nset) begin
                            st1 = mk(vec_n[j + 1], vec_d1[j + 1], vec_d2[j + 1], vec_dtr[j + 1],
                                     vec_dtf[j + 1], vec_den[j + 1], 0);
                            next_period($urandom_range(vec_n[j] - 3, 2));
                        end else
                            next_period();
                        if (cmp_model(j, "REQ-09") != 0) bad++;
                    end
                end
            end
            check("REQ-dpwm-09.settings", nset == 1000, nset);
            check("REQ-dpwm-09.model_match", nset > 0 && bad == 0, bad);
        end

        // ============ REQ-dpwm-08: asynchronous reset in the middle of a period
        begin
            int async_bad = 0;
            cur = mk(30, 0, 30 << 4, 2, 2, 0, 3);
            settle(cur);
            repeat (11) @(negedge clk);
            #3 rst_n = 0;               // not on a clock edge
            #2 if (pwm_q !== 4'b0) async_bad++;
            reset_check("async");
            check("REQ-dpwm-08.async_assert", async_bad == 0, async_bad);
        end
        check("REQ-dpwm-08.reset_low", r_low == 0, r_low);
        check("REQ-dpwm-08.before_first_period", r_pre == 0, r_pre);
        check("REQ-dpwm-08.after_reset_periods", r_after == 0, r_after);

        // ============ whole-run monitors
        check("REQ-dpwm-03.whole_run", overlap_viol == 0, overlap_viol);
        check("REQ-dpwm-04.period_index", pi_seq_err == 0, pi_seq_err);

        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
