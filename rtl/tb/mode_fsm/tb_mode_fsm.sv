// mode_fsm contract testbench (docs/ai/contract-drafts/mode_fsm.md, REQ-mode_fsm-01..07; Blake
// accepted every proposal on 2026-11-17). Written from the contract only; the DUT is a black
// box. Prints one "@@CHECK REQ-mode_fsm-NN.<name> PASS|FAIL value=<n>" line per check (value =
// error count unless stated) and "tb: ..." detail lines for the first failures.
//
// Golden numbers come from the reference model below (class ModeRef), a copy of the contract's
// "Mapping" and "Behaviour" sections, not from hil/model.
//
// Timing interpretation:
//   - Outputs are sampled at the falling edge; inputs change 1 ns after a falling edge.
//   - u_valid is a one-clk pulse; u, period, buck_bb, bb_boost and mode_force are presented with
//     it. The update is the tuple (d1, d2, mode_cur). On the 1st and 2nd falling edge after the
//     u_valid edge the tuple must be either the old or the new one (never mixed); from the 2nd
//     edge on it must be the new one and stay there until the next u_valid (REQ-06).
//   - REQ-07 (rev 11-18, issue #40): in closed loop duty_act follows the u port live, not
//     latched at u_valid. A monitor checks duty_act === zero-extended u at every falling edge
//     while loop_en = 1 (from the 2nd edge after loop_en rises), including run = 0 and the
//     clk between updates where the TB moves u. Since u changes 1 ns after a falling edge, both
//     a combinational path and one register stage show the current u at the next falling edge.
//   - The inputs stay as presented for the 2 clk the update may take. After that the TB
//     scrambles u and, in the REQ-06 test, period / MODE_HYST / mode_force too; none of these
//     may move the outputs before the next u_valid.
//   - Open loop and run = 0: the outputs must reach their values within 2 clk (the contract's
//     latency_cycles) and hold them while the inputs are steady.
//   - Closed loop is always entered with run = 0 for a few clk first, as core_top does (run
//     includes loop_en).
`timescale 1ns / 1ps

module tb_mode_fsm;
    localparam real TCLK = 20.0;          // 50 MHz
    localparam int  HYST = 40;

    logic clk = 0;
    always #(TCLK / 2) clk = ~clk;

    logic        rst_n = 0, loop_en = 0, run = 0, u_valid = 0;
    logic [1:0]  mode_force = '0;
    logic [12:0] u = '0;
    logic [9:0]  period = 10'd250;
    logic [7:0]  buck_bb = 8'd25, bb_boost = 8'd50;
    logic [13:0] duty_buck = '0, duty_boost = '0;
    logic [13:0] d1, d2, duty_act;
    logic [1:0]  mode_cur;

    mode_fsm #(.HYST(HYST)) dut (
        .clk(clk), .rst_n(rst_n), .loop_en(loop_en), .run(run), .mode_force(mode_force),
        .u(u), .u_valid(u_valid), .period(period), .buck_bb(buck_bb), .bb_boost(bb_boost),
        .duty_buck(duty_buck), .duty_boost(duty_boost),
        .d1(d1), .d2(d2), .mode_cur(mode_cur), .duty_act(duty_act));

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
    class ModeRef;
        int m;                            // 1 buck, 2 bb, 3 boost
        int d1, d2;
        function void reset(); m = 1; d1 = 0; d2 = 0; endfunction
        // run = 0 in closed loop
        function void idle(int force_);
            m = (force_ != 0) ? force_ : 1; d1 = 0; d2 = 0;
        endfunction
        // one u_valid in closed loop with run = 1
        function void step(int uu, int per, int bbb, int bbo, int force_);
            int F, T1, T2, D1MAX, D2MAX;
            F = 16 * per;
            T1 = 16 * ((per - bbb > 0) ? per - bbb : 0);
            T2 = T1 + 16 * bbo;
            D1MAX = F - 16;
            D2MAX = F - (F >> 2);
            if (force_ != 0) m = force_;
            else case (m)
                1: if (uu > T1 + HYST) m = 2;
                2: if (uu < T1 - HYST) m = 1; else if (uu > T2 + HYST) m = 3;
                3: if (uu < T2 - HYST) m = 2;
                default: m = 1;
            endcase
            case (m)
                1: begin d1 = min3(uu, T1 + HYST, D1MAX); d2 = 0; end
                2: begin d1 = (T1 < D1MAX) ? T1 : D1MAX; d2 = clamp(uu - T1, 0, D2MAX); end
                default: begin d1 = D1MAX; d2 = clamp(uu - F, 0, D2MAX); end
            endcase
        endfunction
        static function int min3(int a, int b, int c);
            int r = a;
            if (b < r) r = b;
            if (c < r) r = c;
            return r;
        endfunction
        static function int clamp(int x, int lo, int hi);
            return (x < lo) ? lo : (x > hi) ? hi : x;
        endfunction
    endclass

    ModeRef rm = new();

    // ---------------------------------------------------------------- driver helpers
    longint ncnt = 0;
    always @(negedge clk) ncnt++;

    task automatic tick();
        @(negedge clk);
        #1;
    endtask

    // REQ-07 closed loop: duty_act follows u live (issue #40). loop_en must have been 1 at
    // the last 2 falling edges (the contract's 2-clk latency) and rst_n high.
    int n_dact = 0, n_dact_chk = 0, n_dact_moved = 0;
    int le_cnt = 0;
    logic [12:0] u_at_uv = '0;
    always @(posedge clk) if (u_valid === 1'b1) u_at_uv = u;
    always @(negedge clk) begin
        if (rst_n !== 1'b1 || loop_en !== 1'b1) le_cnt = 0;
        else if (le_cnt < 3) le_cnt++;
        if (le_cnt >= 2) begin
            n_dact_chk++;
            if (u !== u_at_uv) n_dact_moved++;
            if (duty_act !== 14'(u)) begin
                n_dact++;
                detail($sformatf("REQ-07 closed loop: duty_act=%0d, u=%0d (u at last u_valid %0d, run=%b) at %0t",
                                 duty_act, u, u_at_uv, run, $time));
            end
        end
    end

    int lat_max = 0;                      // worst update latency seen (clk)
    int n_torn = 0, n_late = 0, n_moved = 0, n_map = 0, n_lim = 0, n_x = 0;
    int mis = 0;                          // per-test mismatch counter (mapping or mode)
    int mode_cnt[4];
    bit scramble_regs = 0;                // REQ-06: also move period / MODE_HYST / force between updates
    int per_now, bbb_now, bbo_now, force_now; // values the next update is evaluated with

    // One closed-loop update with run = 1. gap = clk until the next update may start (>= 3).
    task automatic update(input int uu, input int per, input int bbb, input int bbo,
                          input int force_, input int gap = 4);
        logic [13:0] o1, o2, n1, n2;
        logic [1:0]  om, nm;
        int F, lat;
        o1 = d1; o2 = d2; om = mode_cur;
        u = 13'(uu); period = 10'(per); buck_bb = 8'(bbb); bb_boost = 8'(bbo);
        mode_force = 2'(force_);
        u_valid = 1;
        rm.step(uu, per, bbb, bbo, force_);
        n1 = 14'(rm.d1); n2 = 14'(rm.d2); nm = 2'(rm.m);
        mode_cnt[rm.m]++;
        F = 16 * per;
        lat = -1;
        for (int k = 1; k <= gap; k++) begin
            @(negedge clk);
            if ($isunknown({d1, d2, mode_cur, duty_act})) n_x++;
            if (k <= 2) begin
                if ({d1, d2, mode_cur} === {n1, n2, nm}) begin
                    if (lat < 0) lat = k;
                end else if ({d1, d2, mode_cur} === {o1, o2, om} && lat < 0) begin
                    if (k == 2) begin
                        n_late++;
                        detail($sformatf("update not applied 2 clk after u_valid (u=%0d): d1=%0d d2=%0d mode=%0d, expected %0d %0d %0d",
                                         uu, d1, d2, mode_cur, n1, n2, nm));
                    end
                end else begin
                    n_torn++;
                    detail($sformatf("torn/wrong outputs %0d clk after u_valid (u=%0d per=%0d bb=%0d/%0d force=%0d): d1=%0d d2=%0d mode=%0d; old %0d %0d %0d, new %0d %0d %0d",
                                     k, uu, per, bbb, bbo, force_, d1, d2, mode_cur, o1, o2, om, n1, n2, nm));
                end
            end else if ({d1, d2, mode_cur} !== {n1, n2, nm} && lat > 0) begin
                n_moved++;
                detail($sformatf("outputs moved between updates, %0d clk after u_valid: d1=%0d d2=%0d mode=%0d, expected %0d %0d %0d",
                                 k, d1, d2, mode_cur, n1, n2, nm));
            end
            if (k >= 2 && (d1 > F - 16 || d2 > F - (F >> 2))) n_lim++;
            #1;
            // inputs stay as presented until the update must have landed (2 clk), then move
            if (k == 1) begin
                u_valid = 0;
            end else if (k == 2) begin
                u = 13'($urandom);         // u is only meaningful with u_valid
                if (scramble_regs) begin
                    period = 10'($urandom_range(1023, 32)); buck_bb = 8'($urandom);
                    bb_boost = 8'($urandom); mode_force = 2'($urandom);
                end
            end else if ($urandom_range(3) == 0) begin
                u = 13'($urandom);
            end
        end
        if (lat > lat_max) lat_max = lat;
        if (lat < 0) mis++;
        else if ({d1, d2, mode_cur} !== {n1, n2, nm}) mis++;
    endtask

    // Closed loop, run = 0 for a few clk (mode set to buck or force), then run = 1.
    task automatic enter_closed(int force_ = 0);
        loop_en = 1; run = 0; mode_force = 2'(force_);
        rm.idle(force_);
        repeat (4) tick();
        run = 1;
        tick();
    endtask

    // ---------------------------------------------------------------- watchdog
    initial begin
        #(500ms);
        $display("@@CHECK mode_fsm.tb_watchdog FAIL value=0 simulation did not finish");
        $finish;
    end

    // ---------------------------------------------------------------- tests
    initial begin
        foreach (mode_cnt[i]) mode_cnt[i] = 0;
        rm.reset();

        // ---------------- reset: d1 = d2 = 0, mode_cur = 0, duty_act = 0
        begin
            automatic int bad = 0;
            duty_buck = 14'd1234; duty_boost = 14'd567; u = 13'd3000; loop_en = 0;
            repeat (3) tick();
            for (int k = 0; k < 10; k++) begin
                u_valid = (k % 2); tick();
                if (d1 !== '0 || d2 !== '0 || mode_cur !== '0 || duty_act !== '0) bad++;
            end
            u_valid = 0;
            check("mode_fsm.reset_outputs", bad == 0, bad);
            check("REQ-mode_fsm-07.reset_duty_act", duty_act === '0, duty_act);
            duty_buck = '0; duty_boost = '0;
            tick();
            rst_n = 1;
            repeat (3) tick();
        end

        // ======================================================== REQ-01 auto transitions
        begin
            automatic int pers[6] = '{250, 250, 100, 64, 40, 1023};
            automatic int bbbs[6] = '{25, 0, 30, 10, 255, 25};
            automatic int bbos[6] = '{50, 0, 20, 30, 255, 50};
            automatic int extra = 0, onestep = 0, defbad = 0;
            mis = 0;
            enter_closed(0);
            foreach (pers[c]) begin
                int prev;
                // sweep up then down over the full 13-bit range, step 1
                for (int dir = 0; dir < 2; dir++) begin
                    prev = mode_cur;
                    for (int k = 0; k <= 8191; k++) begin
                        automatic int uu = dir ? 8191 - k : k;
                        automatic int exp_m;
                        update(uu, pers[c], bbbs[c], bbos[c], 0, 3);
                        exp_m = rm.m;
                        if (mode_cur != exp_m) extra++;
                        if ((prev == 1 && mode_cur == 3) || (prev == 3 && mode_cur == 1)) onestep++;
                        // period 250 defaults: hand-computed thresholds T1 = 3600, T2 = 4400
                        if (c == 0 && prev != mode_cur) begin
                            if (!((dir == 0 && prev == 1 && uu == 3641) || (dir == 0 && prev == 2 && uu == 4441)
                                  || (dir == 1 && prev == 3 && uu == 4359) || (dir == 1 && prev == 2 && uu == 3559))) begin
                                defbad++;
                                detail($sformatf("REQ-01 default thresholds: %0d -> %0d at u=%0d", prev, mode_cur, uu));
                            end
                        end
                        prev = mode_cur;
                    end
                end
                // stay inside each hysteresis band: no transitions
                for (int r = 0; r < 2; r++) begin
                    automatic int F = 16 * pers[c];
                    automatic int T1 = 16 * ((pers[c] - bbbs[c] > 0) ? pers[c] - bbbs[c] : 0);
                    automatic int T2 = T1 + 16 * bbos[c];
                    automatic int ctr = r ? T2 : T1;
                    for (int k = 0; k < 100; k++) begin
                        automatic int uu = ctr + $urandom_range(2 * HYST) - HYST;
                        if (uu < 0) uu = 0;
                        if (uu > 8191) uu = 8191;
                        prev = mode_cur;
                        update(uu, pers[c], bbbs[c], bbos[c], 0, 3);
                        if (mode_cur != rm.m) extra++;
                    end
                end
            end
            // jumps: at most one step per update
            for (int k = 0; k < 20; k++) begin
                int m_before;
                m_before = mode_cur;
                update((k % 2) ? 0 : 8191, 250, 25, 50, 0, 3);
                if ((m_before == 1 && mode_cur == 3) || (m_before == 3 && mode_cur == 1)) onestep++;
                if (mode_cur != rm.m) extra++;
                update((k % 2) ? 0 : 8191, 250, 25, 50, 0, 3);
                if (mode_cur != rm.m) extra++;
            end
            check("REQ-mode_fsm-01.transitions", extra == 0 && mis == 0, extra + mis);
            check("REQ-mode_fsm-01.default_thresholds", defbad == 0, defbad);
            check("REQ-mode_fsm-01.one_step", onestep == 0, onestep);
        end

        // ======================================================== REQ-02 mapping, 10000 random
        begin
            automatic int bad = 0, lim0 = n_lim;
            automatic int mc0[4];
            mis = 0;
            foreach (mc0[i]) mc0[i] = mode_cnt[i];
            for (int n = 0; n < 10000; n++) begin
                automatic int per = (n % 4 == 0) ? 250 : $urandom_range(1023, 32);
                automatic int bbb = $urandom_range(255), bbo = $urandom_range(255);
                automatic int F = 16 * per;
                automatic int force_ = (n % 3 == 0) ? 0 : $urandom_range(3, 1);
                automatic int top = (2 * F > 8191) ? 8191 : 2 * F;
                automatic int uu = $urandom_range(top);
                update(uu, per, bbb, bbo, force_, 3);
                if (d1 !== 14'(rm.d1) || d2 !== 14'(rm.d2) || mode_cur !== 2'(rm.m)) begin
                    bad++;
                    detail($sformatf("REQ-02 u=%0d per=%0d bb=%0d/%0d force=%0d: d1=%0d d2=%0d mode=%0d, expected %0d %0d %0d",
                                     uu, per, bbb, bbo, force_, d1, d2, mode_cur, rm.d1, rm.d2, rm.m));
                end
            end
            $display("tb: REQ-02 updates per mode: buck %0d, bb %0d, boost %0d",
                     mode_cnt[1] - mc0[1], mode_cnt[2] - mc0[2], mode_cnt[3] - mc0[3]);
            check("REQ-mode_fsm-02.mapping", bad == 0 && mis == 0, bad + mis);
            check("REQ-mode_fsm-02.limits", n_lim == lim0, n_lim - lim0);
            check("REQ-mode_fsm-02.cover_modes", mode_cnt[1] - mc0[1] > 100 && mode_cnt[2] - mc0[2] > 100
                  && mode_cnt[3] - mc0[3] > 100, mode_cnt[3] - mc0[3]);
        end

        // ======================================================== REQ-03 mode_force
        begin
            automatic int bad = 0, resume_bad = 0;
            mis = 0;
            for (int f = 1; f <= 3; f++) begin
                for (int n = 0; n < 1000; n++) begin
                    automatic int per = (n % 2) ? 250 : $urandom_range(1023, 32);
                    automatic int uu = $urandom_range(8191);
                    update(uu, per, $urandom_range(255), $urandom_range(255), f, 3);
                    if (mode_cur !== 2'(f) || d1 !== 14'(rm.d1) || d2 !== 14'(rm.d2)) bad++;
                end
            end
            // resume auto from the current mode: forced boost, then auto with u in the bb region
            // (T1 + HYST < u < T2 - HYST): boost -> bb, not buck; forced buck, then auto with
            // u in the bb band (T1 - HYST <= u <= T1 + HYST): stays buck.
            for (int it = 0; it < 20; it++) begin
                update(0, 250, 25, 50, 3, 4);              // forced boost
                update(4000, 250, 25, 50, 0, 4);           // auto: boost -> bb (u < T2 - HYST)
                if (mode_cur !== 2'd2) resume_bad++;
                update(4000, 250, 25, 50, 0, 4);           // stays bb
                if (mode_cur !== 2'd2) resume_bad++;
                update(8000, 250, 25, 50, 1, 4);           // forced buck
                if (mode_cur !== 2'd1) resume_bad++;
                update(3600 + $urandom_range(80) - 40, 250, 25, 50, 0, 4); // auto in band: buck
                if (mode_cur !== 2'd1) resume_bad++;
                update(3000, 250, 25, 50, 2, 4);           // forced bb
                update(3600 + $urandom_range(80) - 40, 250, 25, 50, 0, 4); // auto in band: bb
                if (mode_cur !== 2'd2) resume_bad++;
            end
            check("REQ-mode_fsm-03.forced", bad == 0 && mis == 0, bad + mis);
            check("REQ-mode_fsm-03.resume_auto", resume_bad == 0, resume_bad);
        end

        // ======================================================== REQ-06 no change between updates
        // (torn / late / moved counters run in every update; this test also moves period,
        // MODE_HYST and mode_force between updates)
        begin
            mis = 0;
            scramble_regs = 1;
            for (int n = 0; n < 3000; n++) begin
                automatic int per = $urandom_range(1023, 32);
                update($urandom_range(8191), per, $urandom_range(255), $urandom_range(255),
                       (n % 2) ? 0 : $urandom_range(3), $urandom_range(12, 3));
            end
            scramble_regs = 0;
            check("REQ-mode_fsm-06.scrambled_between_updates", mis == 0, mis);
        end

        // ======================================================== REQ-05 run = 0
        begin
            automatic int bad_zero = 0, bad_mode = 0, bad_buck = 0, lat0 = 0;
            for (int it = 0; it < 60; it++) begin
                automatic int f = (it % 4 == 3) ? $urandom_range(3, 1) : 0;
                automatic int lat = -1;
                // get to a random mode with nonzero duties
                enter_closed(0);
                repeat ($urandom_range(4, 1)) update($urandom_range(7000, 3000), 250, 25, 50, 0, 3);
                repeat ($urandom_range(5)) tick();
                run = 0; mode_force = 2'(f);
                rm.idle(f);
                for (int k = 1; k <= 30; k++) begin
                    @(negedge clk);
                    if (d1 === '0 && d2 === '0 && lat < 0) lat = k;
                    if (k >= 2 && (d1 !== '0 || d2 !== '0)) bad_zero++;
                    if (k >= 2 && mode_cur !== 2'((f != 0) ? f : 1)) bad_mode++;
                    #1;
                    u_valid = (k % 5 == 0);             // u_valid with run = 0 must not move them
                    u = 13'($urandom_range(7000, 4500));
                end
                u_valid = 0;
                if (lat > lat0) lat0 = lat;
                if (lat < 0) bad_zero++;
                // run back on (auto): the first update with u in the buck/bb band must be buck
                mode_force = '0;
                tick(); tick();
                run = 1;
                tick();
                rm.idle(0);
                update(3600 + $urandom_range(80) - 40, 250, 25, 50, 0, 4);
                if (mode_cur !== 2'd1) begin
                    bad_buck++;
                    detail($sformatf("REQ-05 first update after run rose: mode_cur=%0d, expected buck", mode_cur));
                end
            end
            check("REQ-mode_fsm-05.duties_zero", bad_zero == 0 && lat0 <= 2, lat0);
            check("REQ-mode_fsm-05.mode_while_stopped", bad_mode == 0, bad_mode);
            check("REQ-mode_fsm-05.auto_back_to_buck", bad_buck == 0, bad_buck);
        end

        // ======================================================== REQ-04 open loop
        begin
            automatic int bad = 0, latm = 0, bad_act = 0;
            loop_en = 0; run = 0;
            for (int n = 0; n < 2000; n++) begin
                automatic int hold = $urandom_range(8, 3);
                automatic int lat = -1;
                duty_buck = 14'($urandom); duty_boost = 14'($urandom);
                if (n % 50 == 0) duty_buck = (n % 100) ? 14'h3fff : 14'h0000;
                for (int k = 1; k <= hold; k++) begin
                    @(negedge clk);
                    if ({d1, d2, mode_cur, duty_act} === {duty_buck, duty_boost, 2'd0, duty_buck}) begin
                        if (lat < 0) lat = k;
                    end else if (k >= 2) begin
                        if ({d1, d2, mode_cur} !== {duty_buck, duty_boost, 2'd0}) bad++;
                        if (duty_act !== duty_buck) bad_act++;
                        detail($sformatf("REQ-04 open loop k=%0d: d1=%0d d2=%0d mode=%0d duty_act=%0d, expected %0d %0d 0 %0d",
                                         k, d1, d2, mode_cur, duty_act, duty_buck, duty_boost, duty_buck));
                    end
                    #1;
                    // u, u_valid, run and mode_force must not matter in open loop
                    u = 13'($urandom); u_valid = $urandom_range(1); run = $urandom_range(1);
                    mode_force = 2'($urandom);
                end
                if (lat > latm) latm = lat;
            end
            u_valid = 0; run = 0;
            tick();
            $display("tb: REQ-04 open-loop latency %0d clk", latm);
            check("REQ-mode_fsm-04.passthrough", bad == 0, bad);
            check("REQ-mode_fsm-04.latency", latm >= 1 && latm <= 2, latm);
            check("REQ-mode_fsm-07.duty_act_open", bad_act == 0, bad_act);
        end

        // ======================================================== reset mid-run: state back to buck
        begin
            automatic int bad = 0;
            for (int it = 0; it < 10; it++) begin
                enter_closed(0);
                update(8191, 250, 25, 50, 0, 3);
                update(8191, 250, 25, 50, 0, 3);   // boost
                #5 rst_n = 0;
                #2 if (d1 !== '0 || d2 !== '0 || duty_act !== '0) bad++;  // async
                loop_en = 0; run = 0;                // loop_en resets to 0 with the regfile
                tick(); tick();
                if (d1 !== '0 || d2 !== '0 || mode_cur !== '0 || duty_act !== '0) bad++;
                rst_n = 1;
                tick();
                enter_closed(0);
                update(3600, 250, 25, 50, 0, 4);     // in band: buck after reset
                if (mode_cur !== 2'd1) bad++;
            end
            check("mode_fsm.reset_mid_run", bad == 0, bad);
        end

        // ======================================================== REQ-06 / REQ-07 summary
        $display("tb: worst update latency %0d clk", lat_max);
        check("REQ-mode_fsm-06.latency", lat_max >= 0 && lat_max <= 2, lat_max);
        check("REQ-mode_fsm-06.torn", n_torn == 0, n_torn);
        check("REQ-mode_fsm-06.late", n_late == 0, n_late);
        check("REQ-mode_fsm-06.stable_between_updates", n_moved == 0, n_moved);
        check("REQ-mode_fsm-02.closed_loop_limits", n_lim == 0, n_lim);
        $display("tb: REQ-07 duty_act checked at %0d edges, %0d with u away from its u_valid value",
                 n_dact_chk, n_dact_moved);
        check("REQ-mode_fsm-07.duty_act_closed_live", n_dact == 0 && n_dact_chk > 0, n_dact);
        check("REQ-mode_fsm-07.cover_u_moves_between_updates", n_dact_moved > 0, n_dact_moved);
        check("mode_fsm.no_x", n_x == 0, n_x);

        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
