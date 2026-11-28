// sar_if contract testbench (docs/contracts/sar_if.md rev 11-18, D-20261118-sar-handshake;
// REQ-sar_if-01..09). Written from the contract only; the DUT is a black box. Prints one
// "@@CHECK REQ-sar_if-NN.<cfg>.<name> PASS|FAIL value=<n>" line per check (value = error count
// unless stated) and "tb: ..." detail lines for the first failures. <cfg> = x<CODE_XOR hex>_t<SAR_TIMEOUT>;
// run_sar_if_tb.sh elaborates the bench once per generic set (-generic_top).
//
// Handshake (contract): sar_start (SAR ENABLE) is a registered level = ch_en0. sar_clk (SAR CKS)
// is registered, idles high, and goes low for T_LOW = 16 + 2*sar_div clk once per accepted
// sample_strobe. The SAR model below converts on the sar_clk falling edge and raises DONE with
// the raw code; the DUT captures raw XOR CODE_XOR on the synchronized DONE rise.
//
// Timing convention. Every output is sampled once per clk at the falling edge; cycle n is the
// clk period after posedge n (clk_cnt = n at that falling edge). sample_strobe, sar_div and
// ch_en0 are driven at falling edges, so a strobe driven in cycle c is seen at posedge c+1, and
// REQ-02 ("sar_clk falls on the clk after the accepted strobe") means sar_clk = 0 in cycles
// c+1 .. c+T_LOW and 1 in cycle c+T_LOW+1. sar_div is changed to a random value in the cycle after
// each strobe (the contract samples it at the strobe). sar_done_raw / sar_data_raw are
// asynchronous: the SAR model changes them at a random phase that is never on a clk edge.
//
// SAR model, per sar_clk falling edge: puts garbage on D<7:0> (the contract only needs D stable
// until the next sar_clk fall); if converting, waits d clk + 10..19 ns after the fall
// (d = 1 .. SAR_TIMEOUT-5, REQ-03), with the code on D either at the same instant as DONE rises or
// earlier, then raises DONE. DONE falls either (A) when sar_clk returns high (at least 2 clk after
// it rose), or (B) just before the next low phase (the driver drops it 3..6 clk before the next
// strobe). Busy windows for ignored strobes avoid the exact end of the low phase and of capture.
//
// Latency of a capture = posedges from the DONE rise to the posedge that raised sar_valid.
// REQ-03 needs <= 4. REQ-01 (2-FF synchronizers) is structural; this bench checks it
// behaviourally: (a) latency >= 3 posedges (DONE may be used only after its 2nd FF, and sar_code,
// which changes in the same clk as sar_valid, is loaded on that use), (b) codes that appear on
// D<7:0> at the same instant as DONE rises are captured correctly at every DONE phase. A lint or
// netlist check is still needed for the full requirement.
// REQ-08 "straight from flip-flops" is checked behaviourally: sar_clk and sar_start may change
// only at a rising clk edge (or asynchronously when rst_n is asserted), never when an input moves.
`timescale 1ns / 1ps

module tb_sar_if;
    parameter logic [7:0] CODE_XOR = 8'h7F;
    parameter int SAR_TIMEOUT = 64;
    localparam real TCLK = 20.0;          // 50 MHz; posedges at 10 + 20k ns
    localparam int  N_CODES = 1000;

    logic clk = 0;
    always #(TCLK / 2) clk = ~clk;

    logic       rst_n = 0, sample_strobe = 0, ch_en0 = 0;
    logic [3:0] sar_div = '0;
    logic       sar_done_raw = 0;
    logic [7:0] sar_data_raw = '0;
    logic       sar_start, sar_clk, sar_ch, sar_valid;
    logic [7:0] sar_code;

    sar_if #(.CODE_XOR(CODE_XOR), .SAR_TIMEOUT(SAR_TIMEOUT)) dut (
        .clk(clk), .rst_n(rst_n), .sample_strobe(sample_strobe), .ch_en0(ch_en0),
        .sar_div(sar_div), .sar_start(sar_start), .sar_clk(sar_clk), .sar_ch(sar_ch),
        .sar_done_raw(sar_done_raw), .sar_data_raw(sar_data_raw),
        .sar_code(sar_code), .sar_valid(sar_valid));

    function automatic int t_low(int div);
        return 16 + 2 * div;
    endfunction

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
    typedef struct { longint cyc; int w; } fall_t;
    fall_t  falls [$];                    // observed low phases: first low cycle, width (-1 open)
    vev_t   valids [$];                   // sar_valid cycles and the code shown with them
    int     ch_viol = 0, code_viol = 0, rst_viol = 0, x_viol = 0, start_viol = 0;
    logic   p_clk = 1;
    logic [7:0] p_code = 0;
    logic   ch_en_pos = 0, rst_pos = 0;   // ch_en0 / rst_n as seen at the last posedge
    always @(posedge clk) begin ch_en_pos = ch_en0; rst_pos = rst_n; end

    always @(negedge clk) begin
        if (sar_ch !== 1'b0) begin
            ch_viol++;
            if (detail()) $display("tb: REQ-05 sar_ch=%b at %0t", sar_ch, $time);
        end
        // REQ-07: sar_start = ch_en0 registered 1 clk, 0 in reset
        if (sar_start !== ((rst_n === 1'b1 && rst_pos === 1'b1) ? ch_en_pos : 1'b0)) begin
            start_viol++;
            if (detail()) $display("tb: REQ-07 sar_start=%b, ch_en0 at the last posedge=%b, rst_n=%b at %0t",
                                   sar_start, ch_en_pos, rst_n, $time);
        end
        if (rst_n !== 1'b1) begin
            if (sar_clk !== 1'b1 || sar_valid !== 1'b0 || sar_code !== 8'h00) begin
                rst_viol++;
                if (detail()) $display("tb: reset: sar_clk=%b sar_valid=%b sar_code=%h at %0t", sar_clk, sar_valid, sar_code, $time);
            end
            if (falls.size() > 0 && falls[$].w < 0) falls[$].w = -2;   // cut by reset
            p_clk = 1; p_code = 0;
        end else begin
            if ($isunknown({sar_start, sar_clk, sar_valid, sar_code})) x_viol++;
            if (sar_clk === 1'b0 && p_clk === 1'b1) falls.push_back('{clk_cnt, -1});
            if (sar_clk === 1'b1 && p_clk === 1'b0 && falls.size() > 0 && falls[$].w == -1)
                falls[$].w = int'(clk_cnt - falls[$].cyc);
            if (sar_valid === 1'b1) valids.push_back('{clk_cnt, sar_code});
            else if (sar_code !== p_code) begin
                code_viol++;
                if (detail()) $display("tb: REQ-06 sar_code %h -> %h without sar_valid at %0t", p_code, sar_code, $time);
            end
            p_clk = sar_clk;
            p_code = sar_code;
        end
    end

    // REQ-08: sar_clk / sar_start move only at a rising clk edge, or with rst_n asserted.
    int edge_viol = 0;
    always @(sar_clk or sar_start) begin
        longint ps;
        ps = longint'($realtime * 1000.0);
        if ($time > 0 && rst_n === 1'b1 && (ps % 20000) != 10000) begin
            edge_viol++;
            if (detail()) $display("tb: REQ-08 sar_clk=%b sar_start=%b changed off a clk edge at %0t", sar_clk, sar_start, $time);
        end
    end

    // ---------------------------------------------------------------- SAR model
    typedef enum {M_NORMAL, M_IGNORE} mode_t;
    mode_t      sar_mode = M_IGNORE;
    int         nx_d = 10;                // parameters of the next conversion
    logic [7:0] nx_raw = 0;
    bit         nx_early = 0, nx_hold_b = 0, nx_stick = 0, nx_second = 0;
    bit         model_busy = 0;
    vev_t       expv [$];                 // expected captures: code + clk_cnt at the DONE rise
    bit         exp_simul [$];            // that capture had D<7:0> change with DONE
    int         n_cov_mode[2] = '{0, 0};  // DONE fall mode A / B
    int         n_cov_after_low = 0;      // DONE rose after sar_clk returned high

    always begin
        @(negedge sar_clk);
        if (rst_n === 1'b1) begin
            automatic int ph_g = $urandom_range(9, 1);
            automatic bit conv = (sar_mode == M_NORMAL && sar_start === 1'b1);
            automatic int d = nx_d, ph = $urandom_range(19, 10);
            automatic logic [7:0] raw = nx_raw;
            automatic bit early = nx_early, hold_b = nx_hold_b, stick = nx_stick, second = nx_second;
            automatic realtime tconv = d * TCLK + ph;
            #(ph_g) sar_data_raw = 8'($urandom()) ^ 8'h5A;
            if (conv) begin
                if (early) begin
                    automatic realtime e = $urandom_range(int'(tconv - ph_g) - 1, 1);
                    #(tconv - ph_g - e) sar_data_raw = raw;
                    #(e);
                end else
                    #(tconv - ph_g);
                sar_data_raw = raw;
                sar_done_raw = 1;
                expv.push_back('{clk_cnt, raw ^ CODE_XOR});
                exp_simul.push_back(!early);
                if (sar_clk === 1'b1) n_cov_after_low++;
                model_busy = 0;
                if (second) begin
                    // a second DONE pulse inside the same busy window (low phase still running)
                    #(2 * TCLK + 3) sar_done_raw = 0;
                    #(3 * TCLK) sar_done_raw = 1;
                    #(2 * TCLK) sar_done_raw = 0;
                end else if (!stick && !hold_b) begin
                    // (A) DONE falls when sar_clk returns high, at least 2 clk after it rose
                    #(2 * TCLK);
                    if (sar_clk !== 1'b1) @(posedge sar_clk);
                    #($urandom_range(19, 1)) sar_done_raw = 0;
                    n_cov_mode[0]++;
                end else if (hold_b)
                    n_cov_mode[1]++;     // (B) the driver drops DONE before the next strobe
            end
        end
    end

    // ---------------------------------------------------------------- strobe driver
    fall_t  exp_falls [$];                // expected low phases (first low cycle, T_LOW)
    longint ign_cyc [$];                  // cycles in which an ignored strobe is seen
    string  ign_why [$];

    // Drop DONE (mode B) at a random phase and keep it low 3..6 clk before the next strobe.
    task automatic pre_strobe();
        if (sar_done_raw === 1'b1) begin
            #($urandom_range(15, 2)) sar_done_raw = 0;
            repeat ($urandom_range(6, 3)) @(negedge clk);
        end
    endtask
    // Drive a one-clk strobe with sar_div = div in the current cycle (call at a falling edge),
    // then move sar_div. Returns the strobe cycle.
    task automatic strobe_now(int div, output longint c);
        sample_strobe = 1;
        sar_div = 4'(div);
        c = clk_cnt;
        @(negedge clk);
        sample_strobe = 0;
        sar_div = 4'($urandom());
    endtask
    task automatic strobe_expect(int div);  // strobe that must start a low phase
        longint c;
        @(negedge clk);
        strobe_now(div, c);
        exp_falls.push_back('{c + 1, t_low(div)});
    endtask
    task automatic strobe_ignored(string why); // strobe in the current cycle that must be ignored
        longint c;
        strobe_now($urandom_range(15, 0), c);
        ign_cyc.push_back(c + 1);
        ign_why.push_back(why);
    endtask

    // One normal conversion. ign_k >= 0: an extra strobe ign_k clk after the first low cycle,
    // inside the busy window, which must be ignored. spur: a DONE pulse while idle afterwards.
    task automatic conv_normal(int div, int d, logic [7:0] raw, bit early, bit hold_b,
                               bit second, int ign_k, bit spur);
        pre_strobe();
        nx_d = d; nx_raw = raw; nx_early = early; nx_hold_b = hold_b; nx_stick = 0;
        nx_second = second;
        sar_mode = M_NORMAL;
        model_busy = 1;
        strobe_expect(div);               // returns at the falling edge of the first low cycle
        if (ign_k >= 0) begin
            repeat (ign_k) @(negedge clk);
            strobe_ignored("busy");
        end
        fork : wait_model
            wait (model_busy == 0);
            #((SAR_TIMEOUT + 20) * TCLK);
        join_any
        disable wait_model;
        sar_mode = M_IGNORE;
        while (sar_clk !== 1'b1) @(negedge clk);
        repeat (second ? 10 : 6) @(negedge clk);
        if (!hold_b) begin
            fork : wait_done_low
                wait (sar_done_raw == 0);
                #(20 * TCLK);
            join_any
            disable wait_done_low;
            repeat (4) @(negedge clk);
        end
        if (spur && !hold_b) begin
            // DONE rising while idle: ignored (REQ-03)
            #($urandom_range(15, 2)) sar_data_raw = 8'($urandom());
            #(3) sar_done_raw = 1;
            #(4 * TCLK) sar_done_raw = 0;
            repeat (6) @(negedge clk);
        end
    endtask

    // ---------------------------------------------------------------- evaluation helpers
    // Compare observed low phases with the expected ones. Returns missing/misplaced; extra =
    // unexpected low phases (attributed to the ignored strobe of the same cycle if any);
    // width_err = wrong T_LOW.
    int ign_busy_err = 0, ign_chen_err = 0;
    function automatic int eval_falls(output int extra, output int width_err);
        int err = 0;
        extra = 0; width_err = 0;
        foreach (falls[i]) begin
            int hit = -1;
            foreach (exp_falls[j]) if (exp_falls[j].cyc == falls[i].cyc) hit = j;
            if (hit >= 0) begin
                if (falls[i].w != exp_falls[hit].w) begin
                    width_err++;
                    if (detail()) $display("tb: REQ-02 sar_clk low %0d clk from cycle %0d, expected T_LOW=%0d",
                                           falls[i].w, falls[i].cyc, exp_falls[hit].w);
                end
                exp_falls.delete(hit);
            end else begin
                int g = -1;
                foreach (ign_cyc[j]) if (ign_cyc[j] == falls[i].cyc) g = j;
                extra++;
                if (g >= 0 && ign_why[g] == "busy") ign_busy_err++;
                if (g >= 0 && ign_why[g] == "ch_en0") ign_chen_err++;
                if (detail()) $display("tb: REQ-02 unexpected sar_clk low phase from cycle %0d (%s)",
                                       falls[i].cyc, g >= 0 ? ign_why[g] : "no strobe");
            end
        end
        foreach (exp_falls[j]) begin
            err++;
            if (detail()) $display("tb: REQ-02 no sar_clk fall in cycle %0d", exp_falls[j].cyc);
        end
        falls.delete(); exp_falls.delete(); ign_cyc.delete(); ign_why.delete();
        return err;
    endfunction

    // Compare captures. Returns wrong code / missing / extra; lat_err = latency outside 1..4.
    longint lat_min = 1000, lat_max = -1;
    int simul_err = 0;
    function automatic int eval_valids(output int lat_err);
        int err = 0;
        lat_err = 0;
        if (valids.size() != expv.size()) begin
            err += (valids.size() > expv.size()) ? valids.size() - expv.size() : expv.size() - valids.size();
            if (detail()) $display("tb: REQ-03 %0d sar_valid strobes for %0d DONE rises while busy", valids.size(), expv.size());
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

    function automatic void discard();
        falls.delete(); exp_falls.delete(); ign_cyc.delete(); ign_why.delete();
        valids.delete(); expv.delete(); exp_simul.delete();
    endfunction

    // A random busy-window offset for an ignored strobe (see conv_normal), or -1.
    function automatic int rand_ign(int div, int d);
        int hi = (t_low(div) - 3 > d - 1) ? t_low(div) - 3 : d - 1;
        return ($urandom_range(9, 0) < 4) ? $urandom_range(hi, 0) : -1;
    endfunction

    // ---------------------------------------------------------------- watchdog
    initial begin
        #(200ms);
        $display("@@CHECK sar_if.%s.tb_watchdog FAIL value=0 simulation did not finish", cfg);
        $finish;
    end

    // ---------------------------------------------------------------- tests
    initial begin
        int e, x, w, lat_e, nv;
        longint c, t0;
        bit div_seen[16];
        cfg = $sformatf("x%02h_t%0d", CODE_XOR, SAR_TIMEOUT);
        process::self().srandom(20261118 + int'(CODE_XOR) * 7 + SAR_TIMEOUT);
        foreach (div_seen[i]) div_seen[i] = 0;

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
        e = eval_falls(x, w) + x + w;
        nv = valids.size();
        valids.delete();
        check("sar_if", "reset_values", rst_viol == 0 && e == 0 && nv == 0, rst_viol + e + nv);

        // ============ REQ-02: ch_en0 = 0 gives no low phase
        ch_en0 = 0;
        repeat (2) @(negedge clk);
        for (int i = 0; i < 40; i++) begin
            @(negedge clk);
            strobe_ignored("ch_en0");
            repeat ($urandom_range(SAR_TIMEOUT + 10, 2)) @(negedge clk);
        end
        ch_en0 = 1;
        repeat (2) @(negedge clk);
        e = eval_falls(x, w);
        nv = valids.size();
        valids.delete();
        check("REQ-sar_if-02", "ch_en0_off_no_pulse", e == 0 && x == 0 && nv == 0, x + nv);

        // ============ REQ-02: every sar_div value, both DONE fall modes
        begin
            int ferr, fextra, fw, verr, vlat;
            for (int div = 0; div < 16; div++) begin
                for (int b = 0; b < 2; b++) begin
                    conv_normal(div, $urandom_range(t_low(div) - 2, 1), 8'($urandom()), 0, b, 0, -1, 0);
                    div_seen[div] = 1;
                end
            end
            ferr = eval_falls(fextra, fw);
            verr = eval_valids(vlat);
            check("REQ-sar_if-02", "all_sar_div_t_low", ferr == 0 && fextra == 0 && fw == 0, ferr + fextra + fw);
            check("REQ-sar_if-02", "all_sar_div_capture", verr + vlat == 0, verr + vlat);
        end

        // ============ REQ-03 / REQ-02: 1000 random conversions (plus the delay extremes)
        begin
            automatic int d_max = SAR_TIMEOUT - 5;
            int ferr, fextra, fw, verr, vlat;
            for (int i = 0; i < N_CODES; i++) begin
                automatic int div = $urandom_range(15, 0);
                automatic int d = (i == 0) ? 1 : (i == 1 || i == 2) ? d_max : $urandom_range(d_max, 1);
                automatic bit hold_b = $urandom_range(1, 0);
                automatic bit second = !hold_b && (d + 9 < t_low(div)) && ($urandom_range(9, 0) == 0);
                conv_normal(div, d, 8'($urandom()), $urandom_range(1, 0), hold_b, second,
                            rand_ign(div, d), $urandom_range(9, 0) < 2);
                div_seen[div] = 1;
                repeat ($urandom_range(8, 0)) @(negedge clk);
            end
            ferr = eval_falls(fextra, fw);
            verr = eval_valids(vlat);
            $display("tb: REQ-03 DONE fall mode A %0d, B %0d; DONE after sar_clk high %0d; latency %0d..%0d",
                     n_cov_mode[0], n_cov_mode[1], n_cov_after_low, lat_min, lat_max);
            check("REQ-sar_if-02", "fall_on_next_clk", ferr == 0, ferr);
            check("REQ-sar_if-02", "t_low_width", fw == 0, fw);
            check("REQ-sar_if-02", "ignored_while_busy", fextra == 0, fextra);
            check("REQ-sar_if-03", "codes_raw_xor", verr == 0, verr);
            check("REQ-sar_if-03", "latency", vlat == 0, vlat);
            check("REQ-sar_if-03", "latency_max", lat_max >= 1 && lat_max <= 4, lat_max);
            check("REQ-sar_if-03", "cover_done_modes", n_cov_mode[0] > 0 && n_cov_mode[1] > 0 && n_cov_after_low > 0,
                  n_cov_after_low);
            check("REQ-sar_if-01", "data_with_done_edge", simul_err == 0, simul_err);
            check("REQ-sar_if-01", "sync_latency_min", lat_max >= 0 && lat_min >= 3, lat_min);
        end

        // ============ REQ-09: all 256 raw codes
        begin
            logic [7:0] map[256];
            automatic int verr, vlat, merr = 0, oerr = 0, ferr, fextra, fw;
            for (int r = 0; r < 256; r++) begin
                conv_normal($urandom_range(15, 0), $urandom_range(20, 1), 8'(r), $urandom_range(1, 0),
                            $urandom_range(1, 0), 0, -1, 0);
                map[r] = sar_code;
            end
            ferr = eval_falls(fextra, fw);
            verr = eval_valids(vlat);
            for (int r = 0; r < 256; r++) if (map[r] !== (8'(r) ^ CODE_XOR)) begin
                merr++;
                if (detail()) $display("tb: REQ-09 raw %h gave sar_code %h, expected %h", r, map[r], 8'(r) ^ CODE_XOR);
            end
            check("REQ-sar_if-09", "raw_xor_all_256", merr == 0 && verr + vlat + ferr + fextra + fw == 0,
                  merr + verr + vlat + ferr + fextra + fw);
            if (CODE_XOR == 8'h7F) begin
                // named points and the order inversion: higher signed raw -> lower sar_code
                for (int a = -128; a < 127; a++)
                    if (map[8'(a + 1)] >= map[8'(a)]) oerr++;
                check("REQ-sar_if-09", "points_7f", map[8'h7F] === 8'h00 && map[8'h80] === 8'hFF
                      && map[8'h00] === 8'h7F && map[8'hFF] === 8'h80, 0);
                check("REQ-sar_if-09", "order_inverted", oerr == 0, oerr);
            end
        end

        // ============ REQ-04: DONE stuck low
        begin
            automatic int ferr, fextra, fw, verr, vlat, hang = 0;
            automatic logic [7:0] held = sar_code;
            sar_mode = M_IGNORE;
            for (int i = 0; i < 10; i++) begin
                automatic int div = $urandom_range(15, 0);
                strobe_expect(div);
                t0 = clk_cnt;               // the first low cycle
                repeat ((i % 2) ? SAR_TIMEOUT / 2 : SAR_TIMEOUT - 8) @(negedge clk);
                strobe_ignored("busy");     // no DONE yet and no timeout yet: still busy
                while (clk_cnt < t0 + SAR_TIMEOUT + 6) @(negedge clk);
            end
            ferr = eval_falls(fextra, fw);
            verr = eval_valids(vlat);       // expects none
            hang += ferr + fw;
            // recovery: a normal conversion after the last timeout
            conv_normal($urandom_range(15, 0), $urandom_range(SAR_TIMEOUT - 5, 1), 8'hA5, 0, 0, 0, -1, 0);
            e = eval_falls(x, w);
            hang += e + x + w;
            check("REQ-sar_if-04", "stuck_low_restart", hang == 0, hang);
            check("REQ-sar_if-04", "stuck_low_no_valid", verr == 0 && fextra == 0, verr + fextra);
            verr = eval_valids(vlat);
            check("REQ-sar_if-04", "stuck_low_recover", verr + vlat == 0 && sar_code === (8'hA5 ^ CODE_XOR), verr + vlat);
        end

        // ============ REQ-04: DONE stuck high (after a normal capture DONE never falls)
        begin
            automatic int ferr, fextra, fw, verr, vlat, hang = 0, nval;
            logic [7:0] held;
            bit held_ok;
            pre_strobe();
            nx_d = $urandom_range(SAR_TIMEOUT - 5, 1); nx_raw = 8'h3C; nx_early = 0; nx_hold_b = 0;
            nx_stick = 1; nx_second = 0;
            sar_mode = M_NORMAL; model_busy = 1;
            strobe_expect(5);
            fork : wait_stuck
                wait (model_busy == 0);
                #((SAR_TIMEOUT + 20) * TCLK);
            join_any
            disable wait_stuck;
            sar_mode = M_IGNORE; nx_stick = 0;
            while (sar_clk !== 1'b1) @(negedge clk);
            repeat (6) @(negedge clk);
            verr = eval_valids(vlat);
            hang += verr + vlat;
            held = sar_code;
            for (int i = 0; i < 6; i++) begin
                strobe_expect($urandom_range(15, 0));
                t0 = clk_cnt;
                repeat ($urandom_range(SAR_TIMEOUT - 8, 1)) @(negedge clk);
                strobe_ignored("busy");
                while (clk_cnt < t0 + SAR_TIMEOUT + 6) @(negedge clk);
            end
            nval = valids.size();
            held_ok = (sar_code === held);
            verr = eval_valids(vlat);       // expects none
            ferr = eval_falls(fextra, fw);
            hang += ferr + fw;
            #(3) sar_done_raw = 0;
            repeat (6) @(negedge clk);
            conv_normal($urandom_range(15, 0), $urandom_range(SAR_TIMEOUT - 5, 1), 8'hC3, 1, 0, 0, -1, 0);
            e = eval_falls(x, w);
            hang += e + x + w;
            check("REQ-sar_if-04", "stuck_high_restart", hang == 0, hang);
            check("REQ-sar_if-04", "stuck_high_no_valid", nval == 0 && fextra == 0 && held_ok, nval + fextra);
            verr = eval_valids(vlat);
            check("REQ-sar_if-04", "stuck_high_recover", verr + vlat == 0 && sar_code === (8'hC3 ^ CODE_XOR), verr + vlat);
        end

        // ============ REQ-02 / REQ-07: ch_en0 toggling between conversions
        begin
            int ferr, fextra, fw, verr, vlat;
            for (int i = 0; i < 20; i++) begin
                ch_en0 = 0;
                @(negedge clk);
                strobe_ignored("ch_en0");
                repeat (4) @(negedge clk);
                ch_en0 = 1;
                repeat (2) @(negedge clk);
                conv_normal($urandom_range(15, 0), $urandom_range(SAR_TIMEOUT - 5, 1), 8'($urandom()), 0,
                            $urandom_range(1, 0), 0, -1, 0);
            end
            ferr = eval_falls(fextra, fw);
            verr = eval_valids(vlat);
            check("REQ-sar_if-02", "ch_en0_toggle", ferr + fextra + fw + verr + vlat == 0, ferr + fextra + fw + verr + vlat);
            check("REQ-sar_if-02", "ch_en0_ignored_strobes", ign_chen_err == 0, ign_chen_err);
        end

        // ============ REQ-07: random ch_en0 toggles, no strobes; sar_start follows, sar_clk stays high
        begin
            automatic int ferr, fextra, fw, v0 = start_viol;
            pre_strobe();
            for (int i = 0; i < 300; i++) begin
                @(negedge clk);
                ch_en0 = $urandom_range(1, 0);
                repeat ($urandom_range(3, 0)) @(negedge clk);
            end
            ch_en0 = 1;
            repeat (3) @(negedge clk);
            ferr = eval_falls(fextra, fw);
            check("REQ-sar_if-07", "follows_ch_en0", start_viol == v0, start_viol - v0);
            check("REQ-sar_if-08", "idle_high_while_toggling", fextra == 0, fextra);
        end

        // ============ REQ-08: ch_en0 falls during a low phase; it completes its T_LOW
        begin
            automatic int ferr, fextra, fw, verr, vlat, nbad = 0;
            sar_mode = M_IGNORE;            // the SAR is disabled: no DONE
            for (int i = 0; i < 16; i++) begin
                automatic int div = i;
                pre_strobe();
                strobe_expect(div);
                t0 = clk_cnt;
                repeat ($urandom_range(t_low(div) - 2, 0)) @(negedge clk);
                ch_en0 = 0;
                repeat (3) @(negedge clk);
                strobe_ignored("ch_en0");
                while (clk_cnt < t0 + SAR_TIMEOUT + 8) @(negedge clk);
                ch_en0 = 1;
                repeat (3) @(negedge clk);
            end
            ferr = eval_falls(fextra, fw);
            verr = eval_valids(vlat);
            check("REQ-sar_if-08", "low_phase_completes_after_ch_en0_falls", ferr == 0 && fw == 0, ferr + fw);
            check("REQ-sar_if-08", "high_after_ch_en0_falls", fextra == 0, fextra);
            check("REQ-sar_if-04", "disabled_no_valid", verr == 0, verr);
            // recovery
            conv_normal(3, 10, 8'h66, 0, 0, 0, -1, 0);
            e = eval_falls(x, w);
            verr = eval_valids(vlat);
            check("REQ-sar_if-08", "recover_after_ch_en0", e + x + w + verr + vlat == 0, e + x + w + verr + vlat);
        end

        // ============ REQ-08: rst_n asserted during a low phase: sar_clk high at once
        begin
            automatic int bad = 0;
            sar_mode = M_IGNORE;
            for (int i = 0; i < 8; i++) begin
                pre_strobe();
                strobe_expect($urandom_range(15, 0));
                repeat ($urandom_range(12, 1)) @(negedge clk);
                #($urandom_range(15, 2)) rst_n = 0;
                #(1) if (sar_clk !== 1'b1 || sar_start !== 1'b0 || sar_valid !== 1'b0 || sar_code !== 8'h00) begin
                    bad++;
                    if (detail()) $display("tb: REQ-08 rst_n low: sar_clk=%b sar_start=%b (async)", sar_clk, sar_start);
                end
                repeat (3) @(negedge clk);
                rst_n = 1;
                repeat (3) @(negedge clk);
                discard();
                conv_normal($urandom_range(15, 0), $urandom_range(SAR_TIMEOUT - 5, 1), 8'($urandom()), 0, 0, 0, -1, 0);
                e = eval_falls(x, w);
                bad += e + x + w;
                e = eval_valids(lat_e);
                bad += e + lat_e;
            end
            check("REQ-sar_if-08", "reset_mid_low_phase", bad == 0 && rst_viol == 0, bad + rst_viol);
        end

        // ============ whole-run results
        begin
            automatic int nd = 0;
            foreach (div_seen[i]) nd += div_seen[i];
            check("REQ-sar_if-02", "cover_all_sar_div", nd == 16, nd);
        end
        check("REQ-sar_if-02", "busy_ignored_whole_run", ign_busy_err == 0, ign_busy_err);
        check("REQ-sar_if-05", "sar_ch_zero", ch_viol == 0, ch_viol);
        check("REQ-sar_if-06", "code_only_with_valid", code_viol == 0, code_viol);
        check("REQ-sar_if-07", "sar_start_registered_ch_en0", start_viol == 0, start_viol);
        check("REQ-sar_if-08", "outputs_change_on_clk_edge_only", edge_viol == 0, edge_viol);
        check("REQ-sar_if-08", "reset_sar_clk_high", rst_viol == 0, rst_viol);
        check("sar_if", "no_x_outputs", x_viol == 0, x_viol);

        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
