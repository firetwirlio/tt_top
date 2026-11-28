// sar_model testbench: the D-20261118-sar-handshake behaviour of the HIL SAR model.
// Drives sar_clk / sar_start as the core does (registered, sar_clk idle high, one low pulse
// of T_LOW = 16 + 2*sar_div clk) and prints @@CHECK lines (verif/runner protocol).
`timescale 1ns / 1ps

module tb_sar_model;
    localparam int V_LO = 700, V_HI = 1750, NC = 88, U_LO = 84;
    localparam int SPAN = V_HI - V_LO;
    localparam int SCALE = (NC * 65536 + SPAN / 2) / SPAN;   // as documented in sar_model.vhd

    logic clk = 0;
    always #10 clk = ~clk;   // 50 MHz

    logic rst_n = 0, sar_clk = 1, sar_start = 0, noise_en = 0, cold_en = 0;
    logic [11:0] ain_mv = 0;
    logic [7:0] done_dly = 8'd10;
    logic signed [3:0] offset = 0;
    logic sar_done;
    logic [7:0] sar_data;

    sar_model dut (.clk(clk), .rst_n(rst_n), .sar_clk(sar_clk), .sar_start(sar_start),
                   .sar_ch(1'b0), .sar_done(sar_done), .sar_data(sar_data), .ain_mv(ain_mv),
                   .done_dly(done_dly), .offset(offset), .noise_en(noise_en), .cold_en(cold_en));

    int errors[string];
    int checks_n[string];

    function automatic void fail(string name, string msg);
        if (!errors.exists(name)) errors[name] = 0;
        if (errors[name] < 5) $display("tb: %s: %s", name, msg);
        errors[name]++;
    endfunction

    function automatic void seen(string name);
        if (!checks_n.exists(name)) checks_n[name] = 0;
        checks_n[name]++;
        if (!errors.exists(name)) errors[name] = 0;
    endfunction

    function automatic int u_of(int mv, int off);
        int k;
        k = (mv <= V_LO) ? 0 : ((mv - V_LO) * SCALE) >>> 16;
        k = U_LO + k + off;
        if (k < U_LO) k = U_LO;
        if (k > U_LO + NC - 1) k = U_LO + NC - 1;
        return k;
    endfunction

    // Data-stability monitor: sar_data may only change on a clk where sar_done rises.
    logic done_q = 0;
    logic [7:0] data_q = 0;
    bit mon_on = 0;
    always @(posedge clk) begin
        #1;
        if (mon_on) begin
            seen("data_stable");
            if (sar_data !== data_q && !(sar_done && !done_q))
                fail("data_stable", $sformatf("data changed %h -> %h without a DONE rise", data_q, sar_data));
        end
        done_q = sar_done;
        data_q = sar_data;
    end

    // One conversion: sar_clk low for t_low clk, then high for t_high clk. Returns the clk
    // (1-based, counted from the clk sar_clk shows 0) at which DONE was first seen high, or 0.
    task automatic pulse(int t_low, int t_high, output int done_at, output logic [7:0] data);
        done_at = 0;
        @(posedge clk) sar_clk <= 0;
        for (int i = 1; i <= t_low; i++) begin
            @(posedge clk);
            #1;
            if (done_at == 0 && sar_done) begin
                done_at = i;
                data = sar_data;
            end
            if (i == t_low) sar_clk <= 1;
        end
        for (int i = 0; i < t_high; i++) @(posedge clk);
    endtask

    initial begin
        int d_at, cnt, prev_raw, prev_u, distinct, dev, nz, cold_hits, cold_bad;
        logic [7:0] d, last;
        int t_low, u;

        repeat (5) @(posedge clk);
        seen("reset_done_low");
        if (sar_done !== 0) fail("reset_done_low", "DONE high in reset");
        rst_n <= 1;
        repeat (3) @(posedge clk);

        // ENABLE low: no conversions, DONE stays 0
        seen("enable_low_idle");
        for (int k = 0; k < 4; k++) begin
            pulse(32, 50, d_at, d);
            if (d_at != 0 || sar_done) fail("enable_low_idle", "DONE with sar_start = 0");
        end
        sar_start <= 1;
        repeat (3) @(posedge clk);
        mon_on = 1;

        // Coding sweep 0 .. 2500 mV: raw = u XOR 0x7F, u per the documented formula
        prev_raw = 1000;
        prev_u = -1;
        distinct = 0;
        for (int mv = 0; mv <= 2500; mv++) begin
            ain_mv <= 12'(mv);
            @(posedge clk);
            pulse(16, 40, d_at, d);
            seen("code_map");
            u = u_of(mv, 0);
            if (d_at == 0) fail("code_map", $sformatf("no DONE at %0d mV", mv));
            else if (d !== 8'(u ^ 8'h7F))
                fail("code_map", $sformatf("%0d mV: raw %h, expected %h", mv, d, 8'(u ^ 8'h7F)));
            seen("code_monotonic");
            if ($signed(d) > prev_raw)
                fail("code_monotonic", $sformatf("%0d mV: raw %0d above %0d (must fall)", mv, $signed(d), prev_raw));
            prev_raw = $signed(d);
            if (mv >= V_LO && mv <= V_HI && (d ^ 8'h7F) != prev_u) begin
                distinct++;
                prev_u = d ^ 8'h7F;
            end
        end
        seen("code_count");
        if (distinct != NC) fail("code_count", $sformatf("%0d codes over 0.7-1.75 V, expected %0d", distinct, NC));
        else $display("tb: %0d codes over %0d..%0d mV, raw %h .. %h", distinct, V_LO, V_HI,
                      8'(U_LO ^ 8'h7F), 8'((U_LO + NC - 1) ^ 8'h7F));

        // DONE timing: done_dly clk into the low phase, for every T_LOW = 16 + 2*sar_div;
        // a low phase shorter than done_dly gives no DONE and leaves the data alone.
        ain_mv <= 12'd1200;
        for (int dly = 1; dly <= 50; dly++) begin
            for (int div = 0; div < 16; div++) begin
                done_dly <= 8'(dly);
                t_low = 16 + 2 * div;
                last = sar_data;
                ain_mv <= 12'(800 + 13 * dly + 37 * div);
                @(posedge clk);
                pulse(t_low, 30, d_at, d);
                seen("done_timing");
                if (dly <= t_low) begin
                    if (d_at != (dly < 2 ? 2 : dly)) fail("done_timing", $sformatf("dly %0d T_LOW %0d: DONE at %0d", dly, t_low, d_at));
                    else if (d !== 8'(u_of(800 + 13 * dly + 37 * div, 0) ^ 8'h7F))
                        fail("done_timing", $sformatf("dly %0d: wrong data %h", dly, d));
                    seen("done_held");
                    if (!sar_done) fail("done_held", "DONE fell before the next conversion");
                end else begin
                    if (d_at != 0) fail("done_timing", $sformatf("dly %0d > T_LOW %0d: DONE at %0d", dly, t_low, d_at));
                    seen("short_low_no_data");
                    if (sar_data !== last) fail("short_low_no_data", "data changed on a lost conversion");
                end
            end
        end
        done_dly <= 8'd0;   // below 2 counts as 2
        @(posedge clk);
        pulse(16, 20, d_at, d);
        seen("done_timing");
        if (d_at != 2) fail("done_timing", $sformatf("done_dly 0: DONE at %0d, expected 2", d_at));
        done_dly <= 8'd13;

        // Sample while high, hold while low: input changes in the low phase are ignored
        for (int k = 0; k < 50; k++) begin
            ain_mv <= 12'(900 + 10 * k);
            @(posedge clk);
            fork
                pulse(30, 30, d_at, d);
                begin
                    @(posedge clk);
                    ain_mv <= 12'd1700 - 12'(k);
                end
            join
            seen("sample_hold");
            if (d !== 8'(u_of(900 + 10 * k, 0) ^ 8'h7F))
                fail("sample_hold", $sformatf("k %0d: raw %h, expected the held %0d mV", k, d, 900 + 10 * k));
        end

        // Offset in codes, before the clamp
        for (int off = -8; off <= 7; off++) begin
            offset <= 4'(off);
            ain_mv <= 12'd1200;
            @(posedge clk);
            pulse(20, 20, d_at, d);
            seen("offset");
            if (d !== 8'(u_of(1200, off) ^ 8'h7F)) fail("offset", $sformatf("offset %0d: raw %h", off, d));
        end
        offset <= 0;

        // Noise: +-1 code, and it does move
        noise_en <= 1;
        nz = 0;
        for (int k = 0; k < 300; k++) begin
            ain_mv <= 12'd1100;
            @(posedge clk);
            pulse(20, 7 + k % 5, d_at, d);
            dev = int'(d ^ 8'h7F) - u_of(1100, 0);
            seen("noise");
            if (dev < -1 || dev > 1) fail("noise", $sformatf("noise %0d codes", dev));
            if (dev != 0) nz++;
        end
        seen("noise_active");
        if (nz == 0) fail("noise_active", "noise_en = 1 but no code ever moved");
        noise_en <= 0;

        // Cold-corner fault: only in 1.5 .. 1.65 V, 3 to 9 codes, sometimes
        cold_en <= 1;
        cold_hits = 0;
        cold_bad = 0;
        for (int k = 0; k < 800; k++) begin
            int mv;
            mv = (k % 2) ? 1500 + (k % 150) : 1000 + (k % 400);
            ain_mv <= 12'(mv);
            @(posedge clk);
            pulse(20, 5 + k % 7, d_at, d);
            dev = int'(d ^ 8'h7F) - u_of(mv, 0);
            seen("cold_fault");
            if (dev != 0) begin
                // the clamp can shorten an error near the top of the range; none is near
                if (mv < 1500 || mv > 1650) fail("cold_fault", $sformatf("error %0d at %0d mV (outside window)", dev, mv));
                else if ((dev < 3 && dev > -3) || dev > 9 || dev < -9) fail("cold_fault", $sformatf("error %0d codes", dev));
                else cold_hits++;
            end
        end
        seen("cold_fault_active");
        if (cold_hits == 0) fail("cold_fault_active", "cold_en = 1 but no wrong code in the window");
        else $display("tb: cold fault on %0d of 400 conversions in the window", cold_hits);
        cold_en <= 0;

        // ENABLE falling: DONE drops, no conversions after
        sar_start <= 0;
        @(posedge clk);
        @(posedge clk);
        #1;
        seen("enable_low_idle");
        if (sar_done) fail("enable_low_idle", "DONE high after sar_start fell");
        pulse(30, 30, d_at, d);
        if (d_at != 0) fail("enable_low_idle", "conversion with sar_start = 0");
        mon_on = 0;

        foreach (errors[name])
            $display("@@CHECK hil.sar_model.%s %s value=%0d", name, errors[name] == 0 ? "PASS" : "FAIL", checks_n[name]);
        $display("tb: done");
        $finish;
    end
endmodule
