// sar_if contract testbench (docs/ai/contract-drafts/sar_if.md, REQ-sar_if-01..06).
// Written from the contract only; the DUT is a black box. Prints one
// "@@CHECK REQ-sar_if-NN.<cfg>.<name> PASS|FAIL value=<n>" line per check (value = error count
// unless stated) and "tb: ..." detail lines for the first failures. <cfg> = w<START_W>_t<SAR_TIMEOUT>;
// run_sar_if_tb.sh elaborates the bench once per generic set (-generic_top).
//
// Answers to the draft's open questions used here (the proposed defaults):
//   Q1 sar_start is a START_W-clk pulse (generic).  Q2 DONE is high >= 3 clk with D<7:0> stable
//   while it is high, and falls by itself.  Q3 a timeout only skips that sample (no flag).
//
// Timing convention. Every output is sampled once per clk, at the falling edge; cycle n is the
// clk period that follows posedge n (clk_cnt = n at that falling edge). sample_strobe and ch_en0
// are driven at falling edges, so a strobe driven in cycle c is seen by the DUT at posedge c+1;
// REQ-02 ("raises sar_start on the next clk") then means sar_start = 1 in cycles c+1 ..
// c+START_W and 0 in cycle c+START_W+1. sar_done_raw / sar_data_raw are asynchronous: the SAR
// model changes them at a random phase that is never on a clk edge.
//
// SAR model: on each rising sar_start (while in NORMAL mode) it puts garbage on D<7:0>, waits
// d clk + a random 1..19 ns phase, puts the code on D<7:0> (either at the same instant as DONE
// rises, or up to the whole conversion earlier), raises DONE for 3..8 clk, then drops DONE and
// puts garbage on D<7:0> at the same instant. Delays d are 1 .. SAR_TIMEOUT-5 clk (REQ-03).
//
// Latency of a capture = posedges from the DONE rise to the posedge that raised sar_valid.
// REQ-03 needs <= 4. REQ-01 (2-FF synchronizers) is structural; this bench checks it
// behaviourally only: (a) latency >= 3 posedges. DONE may be used (edge detect) only after its
// second FF, i.e. from posedge 2 on, and sar_code, which must change in the same clk as sar_valid
// (REQ-06), is a register loaded on that use, so posedge 3 is the earliest compliant capture; a
// 1-FF path captures at posedge 2. (b) codes that appear on D<7:0> at the same instant as DONE rises are captured
// correctly at every DONE phase. A lint / netlist check is still needed for the full requirement.
`timescale 1ns / 1ps

module tb_sar_if;
    parameter int START_W = 1;
    parameter int SAR_TIMEOUT = 64;
    localparam real TCLK = 20.0;          // 50 MHz; posedges at 10 + 20k ns
    localparam int  N_CODES = 1000;

    logic clk = 0;
    always #(TCLK / 2) clk = ~clk;

    logic       rst_n = 0, sample_strobe = 0, ch_en0 = 0;
    logic       sar_done_raw = 0;
    logic [7:0] sar_data_raw = '0;
    logic       sar_start, sar_ch, sar_valid;
    logic [7:0] sar_code;

    sar_if #(.START_W(START_W), .SAR_TIMEOUT(SAR_TIMEOUT)) dut (
        .clk(clk), .rst_n(rst_n), .sample_strobe(sample_strobe), .ch_en0(ch_en0),
        .sar_start(sar_start), .sar_ch(sar_ch), .sar_done_raw(sar_done_raw),
        .sar_data_raw(sar_data_raw), .sar_code(sar_code), .sar_valid(sar_valid));

    // ---------------------------------------------------------------- reporting
    string cfg;
    int fails = 0, ndetail = 0;
    task automatic check(string req, string name, bit ok, longint value);
        $display("@@CHECK %s.%s.%s %s value=%0d", req, cfg, name, ok ? "PASS" : "FAIL", value);
        if (!ok) fails++;
    endtask
    function automatic bit detail();
        return ndetail++ < 40;
    endfunction

    // ---------------------------------------------------------------- clk counter
    longint clk_cnt = 0;
    always @(posedge clk) clk_cnt <= clk_cnt + 1;

    // ---------------------------------------------------------------- output monitor
    typedef struct { longint cyc; logic [7:0] code; } vev_t;
    longint rises [$];                    // cycles in which sar_start rose
    vev_t   valids [$];                   // sar_valid cycles and the code shown with them
    int     width_err = 0, ch_viol = 0, code_viol = 0, rst_viol = 0, x_viol = 0;
    logic   p_start = 0;
    logic [7:0] p_code = 0;
    longint rise_cyc = -1;
    always @(negedge clk) begin
        if (sar_ch !== 1'b0) begin
            ch_viol++;
            if (detail()) $display("tb: REQ-05 sar_ch=%b at %0t", sar_ch, $time);
        end
        if (rst_n !== 1'b1) begin
            if (sar_start !== 1'b0 || sar_valid !== 1'b0 || sar_code !== 8'h00) begin
                rst_viol++;
                if (detail()) $display("tb: reset: sar_start=%b sar_valid=%b sar_code=%h at %0t", sar_start, sar_valid, sar_code, $time);
            end
            p_start = 0; p_code = 0; rise_cyc = -1;
        end else begin
            if ($isunknown({sar_start, sar_valid, sar_code})) x_viol++;
            if (sar_start === 1'b1 && p_start !== 1'b1) begin
                rises.push_back(clk_cnt);
                rise_cyc = clk_cnt;
            end
            if (sar_start !== 1'b1 && p_start === 1'b1 && rise_cyc >= 0) begin
                if (clk_cnt - rise_cyc != START_W) begin
                    width_err++;
                    if (detail()) $display("tb: REQ-02 sar_start high %0d clk (START_W=%0d) at %0t", clk_cnt - rise_cyc, START_W, $time);
                end
            end
            if (sar_valid === 1'b1) valids.push_back('{clk_cnt, sar_code});
            else if (sar_code !== p_code) begin
                code_viol++;
                if (detail()) $display("tb: REQ-06 sar_code %h -> %h without sar_valid at %0t", p_code, sar_code, $time);
            end
            p_start = sar_start;
            p_code = sar_code;
        end
    end

    // ---------------------------------------------------------------- SAR model
    typedef enum {M_NORMAL, M_IGNORE} mode_t;
    mode_t      sar_mode = M_IGNORE;
    int         nx_d = 10, nx_hold = 4;   // parameters of the next conversion
    logic [7:0] nx_code = 0;
    bit         nx_early = 0, nx_stick = 0;
    bit         model_busy = 0;
    vev_t       expv [$];                 // expected captures: code + clk_cnt at the DONE rise
    bit         exp_simul [$];            // that capture had D<7:0> change with DONE

    always begin
        @(posedge sar_start);
        if (rst_n === 1'b1 && sar_mode == M_NORMAL) begin
            int d = nx_d, hold = nx_hold, ph = $urandom_range(19, 1);
            logic [7:0] code = nx_code;
            bit early = nx_early, stick = nx_stick;
            realtime conv = d * TCLK + ph;
            sar_data_raw = 8'($urandom()) ^ 8'h5A;
            if (early) begin
                realtime e = $urandom_range(int'(conv) - 1, 1);
                #(conv - e) sar_data_raw = code;
                #(e);
            end else
                #(conv);
            sar_data_raw = code;
            sar_done_raw = 1;
            expv.push_back('{clk_cnt, code});
            exp_simul.push_back(!early);
            model_busy = 0;
            if (!stick) begin
                #(hold * TCLK);
                sar_done_raw = 0;
                sar_data_raw = ~code;
            end
        end
    end

    // ---------------------------------------------------------------- strobe driver
    // Expected sar_start rises (cycle) and the strobes that must be ignored (cycle + reason).
    longint exp_rises [$];
    longint ign_cyc [$];
    string  ign_why [$];

    // Drive a one-clk strobe in the current cycle (call at a falling edge). Returns its cycle.
    task automatic strobe_now(output longint c);
        sample_strobe = 1;
        c = clk_cnt;
        @(negedge clk);
        sample_strobe = 0;
    endtask
    task automatic strobe_expect();         // strobe that must start a conversion
        longint c;
        @(negedge clk);
        strobe_now(c);
        exp_rises.push_back(c + 1);
    endtask
    task automatic strobe_ignored(string why); // strobe in the current cycle that must be ignored
        longint c;
        strobe_now(c);
        ign_cyc.push_back(c + 1);
        ign_why.push_back(why);
    endtask

    // One normal conversion: strobe, model answers after d clk. Optionally a strobe in the
    // pending window (k clk after the sar_start rise, k <= d) that must be ignored.
    task automatic conv_normal(int d, int hold, logic [7:0] code, bit early, bit stick, int extra_k);
        nx_d = d; nx_hold = hold; nx_code = code; nx_early = early; nx_stick = stick;
        sar_mode = M_NORMAL;
        model_busy = 1;
        strobe_expect();                  // returns at the falling edge of the rise cycle
        if (extra_k >= 0) begin
            repeat (extra_k) @(negedge clk);
            strobe_ignored("pending");
        end
        fork : wait_model
            wait (model_busy == 0);
            #((SAR_TIMEOUT + 20) * TCLK);
        join_any
        disable wait_model;
        sar_mode = M_IGNORE;
        repeat (stick ? 6 : hold + 6) @(negedge clk);
    endtask

    // ---------------------------------------------------------------- evaluation helpers
    // Compare monitor rises with expected rises. Returns (missing + misplaced, extra). Extra
    // rises are attributed to the ignored strobe of the same cycle when there is one.
    int ign_pending_err = 0, ign_chen_err = 0;
    function automatic int eval_rises(output int extra);
        int err = 0;
        extra = 0;
        foreach (rises[i]) begin
            int hit = -1;
            foreach (exp_rises[j]) if (exp_rises[j] == rises[i]) hit = j;
            if (hit >= 0) exp_rises.delete(hit);
            else begin
                int g = -1;
                foreach (ign_cyc[j]) if (ign_cyc[j] == rises[i]) g = j;
                extra++;
                if (g >= 0 && ign_why[g] == "pending") ign_pending_err++;
                if (g >= 0 && ign_why[g] == "ch_en0") ign_chen_err++;
                if (detail()) $display("tb: REQ-02 unexpected sar_start rise in cycle %0d (%s)", rises[i], g >= 0 ? ign_why[g] : "no strobe");
            end
        end
        foreach (exp_rises[j]) begin
            err++;
            if (detail()) $display("tb: REQ-02 no sar_start rise in cycle %0d", exp_rises[j]);
        end
        rises.delete(); exp_rises.delete(); ign_cyc.delete(); ign_why.delete();
        return err;
    endfunction

    // Compare captures. code_err: wrong code / missing / extra. lat stats.
    longint lat_min = 1000, lat_max = -1;
    int simul_err = 0;
    function automatic int eval_valids(output int lat_err);
        int err = 0;
        lat_err = 0;
        if (valids.size() != expv.size()) begin
            err += (valids.size() > expv.size()) ? valids.size() - expv.size() : expv.size() - valids.size();
            if (detail()) $display("tb: REQ-03 %0d sar_valid strobes for %0d DONE pulses", valids.size(), expv.size());
        end
        for (int i = 0; i < valids.size() && i < expv.size(); i++) begin
            longint lat = valids[i].cyc - expv[i].cyc;
            if (valids[i].code !== expv[i].code) begin
                err++;
                if (exp_simul[i]) simul_err++;
                if (detail()) $display("tb: REQ-03 captured %h, expected %h", valids[i].code, expv[i].code);
            end
            if (lat < lat_min) lat_min = lat;
            if (lat > lat_max) lat_max = lat;
            if (lat < 1 || lat > 4) begin
                lat_err++;
                if (detail()) $display("tb: REQ-03 sar_valid %0d clk after DONE rose", lat);
            end
        end
        valids.delete(); expv.delete(); exp_simul.delete();
        return err;
    endfunction

    // ---------------------------------------------------------------- watchdog
    initial begin
        #(100ms);
        $display("@@CHECK sar_if.%s.tb_watchdog FAIL value=0 simulation did not finish", cfg);
        $finish;
    end

    // ---------------------------------------------------------------- tests
    initial begin
        int e, x, lat_e, nv;
        longint c, t0;
        cfg = $sformatf("w%0d_t%0d", START_W, SAR_TIMEOUT);
        process::self().srandom(20261117 + START_W * 101 + SAR_TIMEOUT);

        // ============ reset: strobes and DONE pulses while in reset do nothing
        ch_en0 = 1;
        repeat (3) @(negedge clk);
        for (int i = 0; i < 4; i++) begin
            @(negedge clk) sample_strobe = 1;
            @(negedge clk) sample_strobe = 0;
            #(3) sar_data_raw = 8'($urandom()); sar_done_raw = 1;
            #(5 * TCLK) sar_done_raw = 0;
        end
        repeat (3) @(negedge clk);
        rst_n = 1;                         // released at a falling edge (synchronous release)
        repeat (4) @(negedge clk);
        e = eval_rises(x) + x;
        nv = valids.size();
        valids.delete();
        check("sar_if", "reset_values", rst_viol == 0 && e == 0 && nv == 0, rst_viol + e + nv);

        // ============ REQ-02: ch_en0 = 0 gives no conversion
        ch_en0 = 0;
        repeat (2) @(negedge clk);
        for (int i = 0; i < 40; i++) begin
            @(negedge clk);
            strobe_ignored("ch_en0");
            repeat ($urandom_range(SAR_TIMEOUT + 10, 2)) @(negedge clk);
        end
        ch_en0 = 1;
        repeat (2) @(negedge clk);
        e = eval_rises(x);
        nv = valids.size();
        valids.delete();
        check("REQ-sar_if-02", "ch_en0_off_no_start", e == 0 && x == 0 && nv == 0, x + nv);

        // ============ REQ-03 / REQ-02: 1000 random conversions (plus the delay extremes)
        begin
            int d_max = SAR_TIMEOUT - 5;
            int rerr, rextra, verr, vlat;
            for (int i = 0; i < N_CODES; i++) begin
                int d = (i == 0) ? 1 : (i == 1) ? d_max : $urandom_range(d_max, 1);
                int extra = ($urandom_range(9, 0) < 3) ? $urandom_range(d, 0) : -1;
                conv_normal(d, $urandom_range(8, 3), 8'($urandom()), $urandom_range(1, 0), 0, extra);
                repeat ($urandom_range(8, 0)) @(negedge clk);
            end
            rerr = eval_rises(rextra);
            verr = eval_valids(vlat);
            check("REQ-sar_if-02", "start_on_next_clk", rerr == 0, rerr);
            check("REQ-sar_if-02", "start_width", width_err == 0, width_err);
            check("REQ-sar_if-02", "ignored_while_pending", rextra == 0, rextra);
            check("REQ-sar_if-03", "codes", verr == 0, verr);
            check("REQ-sar_if-03", "latency", vlat == 0, vlat);
            check("REQ-sar_if-03", "latency_max", lat_max >= 1 && lat_max <= 4, lat_max);
            check("REQ-sar_if-01", "data_with_done_edge", simul_err == 0, simul_err);
            check("REQ-sar_if-01", "sync_latency_min", lat_max >= 0 && lat_min >= 3, lat_min);
        end

        // ============ REQ-04: DONE stuck low
        begin
            int rerr, rextra, verr, vlat, hang = 0;
            sar_mode = M_IGNORE;
            for (int i = 0; i < 10; i++) begin
                strobe_expect();
                t0 = clk_cnt;               // the rise cycle
                repeat (SAR_TIMEOUT / 2) @(negedge clk);
                strobe_ignored("pending");
                while (clk_cnt < t0 + SAR_TIMEOUT + 6) @(negedge clk);
            end
            rerr = eval_rises(rextra);
            verr = eval_valids(vlat);       // expects none
            hang += rerr;
            // recovery: a normal conversion after the last timeout
            conv_normal($urandom_range(SAR_TIMEOUT - 5, 1), 4, 8'hA5, 0, 0, -1);
            e = eval_rises(x);
            hang += e + x;
            check("REQ-sar_if-04", "stuck_low_restart", hang == 0, hang);
            check("REQ-sar_if-04", "stuck_low_no_valid", verr == 0 && rextra == 0, verr + rextra);
            verr = eval_valids(vlat);
            check("REQ-sar_if-04", "stuck_low_recover", verr + vlat == 0, verr + vlat);
        end

        // ============ REQ-04: DONE stuck high (after a normal capture DONE never falls)
        begin
            int rerr, rextra, verr, vlat, hang = 0, nval;
            logic [7:0] held;
            bit held_ok;
            conv_normal($urandom_range(SAR_TIMEOUT - 5, 1), 4, 8'h3C, 0, 1, -1);  // DONE stays high
            verr = eval_valids(vlat);
            hang += verr + vlat;
            held = sar_code;
            for (int i = 0; i < 6; i++) begin
                strobe_expect();
                t0 = clk_cnt;
                repeat ($urandom_range(SAR_TIMEOUT - 4, 1)) @(negedge clk);
                strobe_ignored("pending");
                while (clk_cnt < t0 + SAR_TIMEOUT + 6) @(negedge clk);
            end
            nval = valids.size();
            held_ok = (sar_code === held);
            verr = eval_valids(vlat);       // expects none
            rerr = eval_rises(rextra);
            hang += rerr;
            #(3) sar_done_raw = 0;
            repeat (6) @(negedge clk);
            conv_normal($urandom_range(SAR_TIMEOUT - 5, 1), 5, 8'hC3, 1, 0, -1);
            e = eval_rises(x);
            hang += e + x;
            check("REQ-sar_if-04", "stuck_high_restart", hang == 0, hang);
            check("REQ-sar_if-04", "stuck_high_no_valid", nval == 0 && rextra == 0 && held_ok, nval + rextra);
            verr = eval_valids(vlat);
            check("REQ-sar_if-04", "stuck_high_recover", verr + vlat == 0 && sar_code === 8'hC3, verr + vlat);
        end

        // ============ REQ-02: ch_en0 toggling between conversions
        begin
            int verr, vlat;
            for (int i = 0; i < 20; i++) begin
                ch_en0 = 0;
                @(negedge clk);
                strobe_ignored("ch_en0");
                repeat (4) @(negedge clk);
                ch_en0 = 1;
                repeat (2) @(negedge clk);
                conv_normal($urandom_range(SAR_TIMEOUT - 5, 1), $urandom_range(8, 3), 8'($urandom()), 0, 0, -1);
            end
            e = eval_rises(x);
            verr = eval_valids(vlat);
            check("REQ-sar_if-02", "ch_en0_toggle", e + x + verr + vlat == 0, e + x + verr + vlat);
            check("REQ-sar_if-02", "ch_en0_ignored_strobes", ign_chen_err == 0, ign_chen_err);
        end

        // ============ whole-run results
        check("REQ-sar_if-02", "start_width_whole_run", width_err == 0, width_err);
        check("REQ-sar_if-02", "pending_ignored_whole_run", ign_pending_err == 0, ign_pending_err);
        check("REQ-sar_if-05", "sar_ch_zero", ch_viol == 0, ch_viol);
        check("REQ-sar_if-06", "code_only_with_valid", code_viol == 0, code_viol);
        check("sar_if", "no_x_outputs", x_viol == 0, x_viol);

        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
