// dbg_mux contract testbench (docs/ai/contract-drafts/dbg_mux.md, REQ-dbg_mux-01..03).
// Written from the contract only; the DUT is a black box. Prints one
// "@@CHECK REQ-dbg_mux-NN.<name> PASS|FAIL value=<n>" line per check (value = error count unless
// stated) and "tb: ..." detail lines for the first failures.
//
// Answer to the draft's open question used here (the proposed default): Q1 sel = 0 gives all
// zeros and grp0 is never routed.
//
// Timing convention. sel and grp0..7 are driven at the falling edge with new random values
// every cycle (cycle n = the clk period after posedge n); dbg is sampled at the falling edge.
// REQ-01: dbg in cycle n+1 = grp<sel> of cycle n, for sel(n) in 1..7. Because the inputs change
// every cycle, a 0- or 2-clk path fails at once. "Registered" is also checked directly: outside
// reset, dbg may only change in the time step of a clk rising edge.
//
// REQ-03 reading: "dbg = 0 during reset and in the first clk after it" is checked as
//   - dbg = 0 at every falling edge while rst_n = 0 and 2 ns after rst_n falls (async assert),
//     with sel and the groups nonzero and toggling the whole time;
//   - rst_n is released at a falling edge (synchronous release); dbg must still be 0 in the half
//     clk that follows, up to the first rising edge with rst_n = 1. From that edge on REQ-01
//     applies (dbg in the first full cycle after release = grp<sel> of the release cycle).
// A stricter reading (dbg = 0 for one more cycle after the first rising edge) would contradict
// the 1-clk latency of REQ-01 and is not checked (see the PR body).
`timescale 1ns / 1ps

module tb_dbg_mux;
    localparam real TCLK = 20.0;          // posedges at 10 + 20k ns
    localparam int  N_CYC = 20000;

    logic clk = 0;
    always #(TCLK / 2) clk = ~clk;

    logic       rst_n = 0;
    logic [3:0] sel = 0;
    logic [6:0] grp [8];
    logic [6:0] dbg;

    initial foreach (grp[k]) grp[k] = '0;

    dbg_mux dut (
        .clk(clk), .rst_n(rst_n), .sel(sel),
        .grp0(grp[0]), .grp1(grp[1]), .grp2(grp[2]), .grp3(grp[3]),
        .grp4(grp[4]), .grp5(grp[5]), .grp6(grp[6]), .grp7(grp[7]),
        .dbg(dbg));

    // ---------------------------------------------------------------- reporting
    int fails = 0, ndetail = 0;
    task automatic check(string name, bit ok, longint value);
        $display("@@CHECK %s %s value=%0d", name, ok ? "PASS" : "FAIL", value);
        if (!ok) fails++;
    endtask
    function automatic bit detail();
        return ndetail++ < 40;
    endfunction

    // ---------------------------------------------------------------- expected value
    // exp = what dbg must show in the next cycle, computed from this cycle's inputs.
    logic [6:0] exp_next = 0, exp_now = 0;
    bit         sel_route_next = 0, sel_route_now = 0, valid_now = 0, valid_next = 0;
    int e01 = 0, e02 = 0, e03 = 0, n01 = 0, n02 = 0, glitch = 0, x_viol = 0;
    int sel_seen [16];

    always @(posedge clk) begin
        exp_now = exp_next;
        sel_route_now = sel_route_next;
        valid_now = valid_next && (rst_n === 1'b1);
    end

    // random inputs every cycle; also compare at the falling edge, before driving new inputs
    bit drive_en = 1;
    always @(negedge clk) begin
        if (rst_n !== 1'b1) begin
            if (dbg !== 7'd0) begin
                e03++;
                if (detail()) $display("tb: REQ-03 dbg=%h in reset at %0t", dbg, $time);
            end
        end else if (valid_now) begin
            if ($isunknown(dbg)) x_viol++;
            if (sel_route_now) begin
                n01++;
                if (dbg !== exp_now) begin
                    e01++;
                    if (detail()) $display("tb: REQ-01 dbg=%h, expected %h at %0t", dbg, exp_now, $time);
                end
            end else begin
                n02++;
                if (dbg !== 7'd0) begin
                    e02++;
                    if (detail()) $display("tb: REQ-02 dbg=%h for a non-routed sel at %0t", dbg, $time);
                end
            end
        end
        if (drive_en) begin
            sel = 4'($urandom());
            foreach (grp[k]) grp[k] = 7'($urandom()) | 7'h01;   // never all zero
        end
        sel_seen[sel]++;
        sel_route_next = (sel >= 1 && sel <= 7);
        exp_next = sel_route_next ? grp[sel] : 7'd0;
        valid_next = 1;
    end

    // registered output: dbg changes only at a rising clk edge (time 10 mod 20 ns) out of reset
    always @(dbg)
        if ($time > 0 && rst_n === 1'b1 && (longint'($realtime * 1000) % 20000) != 10000) begin
            glitch++;
            if (detail()) $display("tb: REQ-01 dbg changed to %h off a clk edge at %0t", dbg, $realtime);
        end

    // ---------------------------------------------------------------- watchdog
    initial begin
        #(10ms);
        $display("@@CHECK dbg_mux.tb_watchdog FAIL value=0 simulation did not finish");
        $finish;
    end

    // ---------------------------------------------------------------- tests
    initial begin
        int r0;
        process::self().srandom(20261117);

        // ============ REQ-03: in reset with toggling inputs, then the half clk after release
        repeat (20) @(negedge clk);
        rst_n = 1;                          // at a falling edge
        #(5);
        if (dbg !== 7'd0) begin
            e03++;
            if (detail()) $display("tb: REQ-03 dbg=%h right after release", dbg);
        end
        #(4.5);                             // 0.5 ns before the first rising edge with rst_n = 1
        if (dbg !== 7'd0) e03++;

        // ============ REQ-01 / -02: random sel and groups every cycle
        repeat (N_CYC) @(negedge clk);

        // ============ REQ-01: each sel held for a while (steady routing)
        for (int s = 0; s < 16; s++) begin
            @(negedge clk);
            drive_en = 0;
            sel = 4'(s);
            sel_route_next = (s >= 1 && s <= 7);
            exp_next = sel_route_next ? grp[s] : 7'd0;
            for (int i = 0; i < 20; i++) begin
                @(negedge clk);
                #(1);
                foreach (grp[k]) grp[k] = 7'($urandom()) | 7'h01;
                exp_next = sel_route_next ? grp[s] : 7'd0;
            end
            drive_en = 1;
        end

        // ============ REQ-03: asynchronous reset mid-run
        r0 = e03;
        for (int i = 0; i < 10; i++) begin
            repeat ($urandom_range(30, 3)) @(negedge clk);
            @(posedge clk);
            #(3) rst_n = 0;                 // off the clk edges
            #(2);
            if (dbg !== 7'd0) begin
                e03++;
                if (detail()) $display("tb: REQ-03 dbg=%h 2 ns after rst_n fell", dbg);
            end
            repeat ($urandom_range(5, 1)) @(negedge clk);
            rst_n = 1;
            #(5);
            if (dbg !== 7'd0) e03++;
            #(4.5);
            if (dbg !== 7'd0) e03++;
        end
        repeat (50) @(negedge clk);

        check("REQ-dbg_mux-01.routed", e01 == 0 && n01 > 5000, e01);
        check("REQ-dbg_mux-01.registered_no_glitch", glitch == 0, glitch);
        check("REQ-dbg_mux-02.unrouted_zero", e02 == 0 && n02 > 5000, e02);
        check("REQ-dbg_mux-03.reset_zero", e03 == 0, e03);
        check("REQ-dbg_mux-03.async_reset_mid_run", e03 == r0, e03 - r0);
        begin
            int miss = 0;
            foreach (sel_seen[s]) if (sel_seen[s] < 100) miss++;
            check("dbg_mux.all_sel_values_seen", miss == 0, miss);
        end
        check("dbg_mux.no_x_outputs", x_viol == 0, x_viol);

        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
