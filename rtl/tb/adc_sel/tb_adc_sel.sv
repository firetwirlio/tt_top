// adc_sel contract testbench (docs/ai/contract-drafts/adc_sel.md, REQ-adc_sel-01..04).
// Written from the contract only; the DUT is a black box. Prints one
// "@@CHECK REQ-adc_sel-NN.<name> PASS|FAIL value=<n>" line per check (value = error count unless
// stated) and "tb: ..." detail lines for the first failures.
//
// Answers to the draft's open questions used here (the proposed defaults):
//   Q1 SAR codes scale by 16 with zero low bits (top code 4080).  Q2 no interlock on adc_sel.
//
// Timing convention. All inputs are driven at the falling edge; cycle n is the clk period after
// posedge n. Outputs are sampled at the falling edge. A strobe (sar_valid / ext_valid) high in
// cycle n is an event of cycle n. The sources behave like sar_if / spi_master: sar_code, ext_v and
// ext_i take a new value in the same cycle as their strobe and hold it otherwise.
//
// Reference model (cycle accurate, from the contract text), evaluated on the inputs of cycle n
// and compared with the DUT's outputs in cycle n+1:
//   - adc_sel differs from cycle n-1: both fresh flags and adc_valid clear, no pair.
//   - otherwise v_fresh |= (adc_sel ? ext_valid : sar_valid), i_fresh |= ext_valid; when both are
//     set, pair_valid = 1 in cycle n+1 with adc_v = (adc_sel ? ext_v : sar_code*16), adc_i = ext_i
//     (the inputs of cycle n, i.e. the latest captured values), adc_valid = 1, flags clear.
//   "pair_valid 1 clk after the second of the two fresh events" fixes the pair to cycle n+1.
// The stimulus never puts a strobe within 2 cycles of an adc_sel change, and none in the first
// 3 cycles after reset, so the model does not depend on how the DUT orders an event against a
// change in the same cycle. adc_valid must be 1 in the same cycle as the first pair_valid.
`timescale 1ns / 1ps

module tb_adc_sel;
    localparam real TCLK = 20.0;
    localparam int  N_PAIRS = 1000;       // per adc_sel setting

    logic clk = 0;
    always #(TCLK / 2) clk = ~clk;

    logic        rst_n = 0, adc_sel = 0, sar_valid = 0, ext_valid = 0;
    logic [7:0]  sar_code = 0;
    logic [11:0] ext_v = 0, ext_i = 0;
    logic [11:0] adc_v, adc_i;
    logic        pair_valid, adc_valid;

    adc_sel dut (
        .clk(clk), .rst_n(rst_n), .adc_sel(adc_sel), .sar_code(sar_code), .sar_valid(sar_valid),
        .ext_v(ext_v), .ext_i(ext_i), .ext_valid(ext_valid), .adc_v(adc_v), .adc_i(adc_i),
        .pair_valid(pair_valid), .adc_valid(adc_valid));

    // ---------------------------------------------------------------- reporting
    int fails = 0, ndetail = 0;
    task automatic check(string name, bit ok, longint value);
        $display("@@CHECK %s %s value=%0d", name, ok ? "PASS" : "FAIL", value);
        if (!ok) fails++;
    endtask
    function automatic bit detail();
        return ndetail++ < 40;
    endfunction

    // ---------------------------------------------------------------- reference model
    logic        m_pair = 0, m_valid = 0, vf = 0, ifr = 0, sel_q = 0;
    logic [11:0] m_v = 0, m_i = 0;
    int          m_pairs [2] = '{0, 0};
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            m_pair <= 0; m_valid <= 0; vf <= 0; ifr <= 0; m_v <= 0; m_i <= 0; sel_q <= adc_sel;
        end else begin
            logic nvf, nif;
            sel_q <= adc_sel;
            if (adc_sel !== sel_q) begin
                vf <= 0; ifr <= 0; m_valid <= 0; m_pair <= 0;
            end else begin
                nvf = vf | (adc_sel ? ext_valid : sar_valid);
                nif = ifr | ext_valid;
                if (nvf && nif) begin
                    m_pair <= 1; m_valid <= 1; vf <= 0; ifr <= 0;
                    m_v <= adc_sel ? ext_v : {sar_code, 4'b0000};
                    m_i <= ext_i;
                    m_pairs[adc_sel]++;
                end else begin
                    m_pair <= 0; vf <= nvf; ifr <= nif;
                end
            end
        end

    // ---------------------------------------------------------------- compare
    int e01 = 0, e02 = 0, e03 = 0, e04 = 0, rst_viol = 0, x_viol = 0, npairs = 0;
    logic [11:0] p_v = 0, p_i = 0;
    always @(negedge clk) begin
        if (rst_n !== 1'b1) begin
            if (adc_v !== 0 || adc_i !== 0 || pair_valid !== 1'b0 || adc_valid !== 1'b0) begin
                rst_viol++;
                if (detail()) $display("tb: reset: adc_v=%h adc_i=%h pair_valid=%b adc_valid=%b", adc_v, adc_i, pair_valid, adc_valid);
            end
            p_v = 0; p_i = 0;
        end else begin
            if ($isunknown({adc_v, adc_i, pair_valid, adc_valid})) x_viol++;
            if (pair_valid !== m_pair) begin
                e02++;
                if (detail()) $display("tb: REQ-02 pair_valid=%b, expected %b at %0t (adc_sel=%b)", pair_valid, m_pair, $time, adc_sel);
            end
            if (pair_valid === 1'b1) npairs++;
            if (m_pair && pair_valid === 1'b1 && (adc_v !== m_v || adc_i !== m_i)) begin
                e01++;
                if (detail()) $display("tb: REQ-01 adc_v=%h adc_i=%h, expected %h %h at %0t (adc_sel=%b)", adc_v, adc_i, m_v, m_i, $time, adc_sel);
            end
            if (pair_valid !== 1'b1 && (adc_v !== p_v || adc_i !== p_i)) begin
                e03++;
                if (detail()) $display("tb: REQ-03 adc_v %h->%h adc_i %h->%h without pair_valid at %0t", p_v, adc_v, p_i, adc_i, $time);
            end
            if (adc_valid !== m_valid) begin
                e04++;
                if (detail()) $display("tb: REQ-04 adc_valid=%b, expected %b at %0t", adc_valid, m_valid, $time);
            end
            p_v = adc_v; p_i = adc_i;
        end
    end

    // ---------------------------------------------------------------- stimulus helpers
    // Drive one cycle of inputs (call before the falling edge it applies at).
    task automatic cyc(bit sv, bit ev);
        @(negedge clk);
        sar_valid = sv;
        ext_valid = ev;
        if (sv) sar_code = 8'($urandom());
        if (ev) begin ext_v = 12'($urandom()); ext_i = 12'($urandom()); end
    endtask
    task automatic idle(int n);
        repeat (n) cyc(0, 0);
    endtask
    task automatic set_sel(bit s);        // quiet 2 cycles either side of the change
        idle(2);
        @(negedge clk);
        sar_valid = 0; ext_valid = 0;
        adc_sel = s;
        idle(2);
    endtask

    // One PWM-like period: a SAR capture and an ext pair at random times, sometimes missing.
    task automatic period(int len, int p_miss_sar, int p_miss_ext);
        int ts = $urandom_range(len - 1, 0), te = $urandom_range(len - 1, 0);
        bit ms = $urandom_range(99, 0) < p_miss_sar, me = $urandom_range(99, 0) < p_miss_ext;
        for (int k = 0; k < len; k++) cyc(k == ts && !ms, k == te && !me);
    endtask

    // ---------------------------------------------------------------- watchdog
    initial begin
        #(50ms);
        $display("@@CHECK adc_sel.tb_watchdog FAIL value=0 simulation did not finish");
        $finish;
    end

    // ---------------------------------------------------------------- tests
    initial begin
        int s01, s02, s03, s04, e;
        process::self().srandom(20261117);

        // ============ reset: strobes during reset do nothing
        repeat (2) @(negedge clk);
        for (int i = 0; i < 6; i++) cyc(1, 1);
        idle(2);
        @(negedge clk) rst_n = 1;
        idle(3);
        check("adc_sel.reset_values", rst_viol == 0 && npairs == 0, rst_viol + npairs);

        // ============ REQ-04: adc_valid 0 after reset until the first pair
        s04 = e04;
        idle(10);
        cyc(1, 0);                         // V only: no pair, adc_valid stays 0
        idle(5);
        cyc(0, 1);                         // I: pair in the next cycle, adc_valid -> 1
        idle(3);
        check("REQ-adc_sel-04.first_pair_sets_valid", e04 == s04 && adc_valid === 1'b1 && npairs == 1, e04 - s04);

        // ============ REQ-01..03 with adc_sel = 0 (SAR Vout) and 1 (ext Vout)
        for (int s = 0; s < 2; s++) begin
            set_sel(s);
            // PWM-like periods, with SAR timeouts (missing V) and missing ext frames
            while (m_pairs[s] < N_PAIRS / 2) period($urandom_range(60, 8), 10, 5);
            // dense random strobes, including both in the same cycle and repeated V or I events
            while (m_pairs[s] < N_PAIRS) cyc($urandom_range(9, 0) < 2, $urandom_range(9, 0) < 2);
            idle(4);
        end
        // the extremes of the SAR code: 0x00 and 0xFF -> 0 and 4080
        set_sel(0);
        @(negedge clk) begin sar_valid = 1; sar_code = 8'hFF; ext_valid = 0; end
        @(negedge clk) begin sar_valid = 0; ext_valid = 1; ext_v = 12'hFFF; ext_i = 12'hABC; end
        @(negedge clk) ext_valid = 0;
        @(negedge clk);
        check("REQ-adc_sel-01.sar_top_code_4080", adc_v === 12'd4080 && adc_i === 12'hABC, adc_v);
        @(negedge clk) begin sar_valid = 1; sar_code = 8'h00; ext_valid = 1; ext_v = 12'hFFF; ext_i = 12'h001; end
        @(negedge clk) begin sar_valid = 0; ext_valid = 0; end
        @(negedge clk);
        check("REQ-adc_sel-01.sar_zero_code", adc_v === 12'd0 && adc_i === 12'h001, adc_v);
        idle(4);

        check("REQ-adc_sel-01.codes_sel0", m_pairs[0] >= N_PAIRS, m_pairs[0]);
        check("REQ-adc_sel-01.codes_sel1", m_pairs[1] >= N_PAIRS, m_pairs[1]);
        check("REQ-adc_sel-01.values", e01 == 0, e01);
        check("REQ-adc_sel-02.pair_timing", e02 == 0, e02);
        check("REQ-adc_sel-03.change_only_with_pair", e03 == 0, e03);

        // ============ REQ-02: no fresh V -> no pair (SAR timeout periods)
        s02 = e02; e = npairs;
        set_sel(0);
        for (int i = 0; i < 20; i++) period(40, 100, 0);     // ext every period, SAR never
        check("REQ-adc_sel-02.no_pair_without_v", e02 == s02 && npairs == e, npairs - e);
        period(40, 0, 0);                                    // first full period pairs again
        idle(2);

        // ============ REQ-04: an adc_sel change drops stale fresh flags and clears adc_valid
        s04 = e04; s02 = e02;
        begin
            int viol = 0, n0;
            // sel 0: V fresh, toggle sel 1 -> 0, then I only: no pair
            for (int i = 0; i < 10; i++) begin
                set_sel(0); period(20, 0, 0); idle(2);       // adc_valid = 1 again
                cyc(1, 0); idle(3);
                set_sel(1);
                if (adc_valid !== 1'b0) viol++;
                set_sel(0);
                n0 = npairs;
                cyc(0, 1); idle(4);
                if (npairs != n0) viol++;
                cyc(1, 0); idle(2);                          // now both fresh after the change
                if (npairs != n0 + 1 || adc_valid !== 1'b1) viol++;
            end
            // sel 0: I fresh, toggle sel 1 -> 0, then V only: no pair
            for (int i = 0; i < 10; i++) begin
                set_sel(0);
                cyc(0, 1); idle(3);
                set_sel(1); set_sel(0);
                n0 = npairs;
                cyc(1, 0); idle(4);
                if (npairs != n0) viol++;
                cyc(0, 1); idle(2);
                if (npairs != n0 + 1) viol++;
            end
            // sel 0 with I fresh, change to 1: SAR strobes give nothing, first ext_valid pairs
            for (int i = 0; i < 10; i++) begin
                set_sel(0);
                cyc(0, 1); idle(3);
                set_sel(1);
                n0 = npairs;
                cyc(1, 0); idle(3);
                if (npairs != n0 || adc_valid !== 1'b0) viol++;
                cyc(0, 1); idle(2);
                if (npairs != n0 + 1 || adc_valid !== 1'b1) viol++;
            end
            check("REQ-adc_sel-04.stale_flags_dropped", viol == 0, viol);
            check("REQ-adc_sel-04.adc_valid_model", e04 == s04, e04 - s04);
            check("REQ-adc_sel-04.pair_model", e02 == s02, e02 - s02);
        end

        // ============ async reset mid-run, then the first pair sets adc_valid again
        period(20, 0, 0);
        #(3) rst_n = 0;
        idle(3);
        @(negedge clk) rst_n = 1;
        idle(3);
        s04 = e04;
        period(20, 0, 0); idle(2);
        check("REQ-adc_sel-04.after_reset", e04 == s04 && adc_valid === 1'b1 && rst_viol == 0, e04 - s04 + rst_viol);

        // ============ whole-run results
        check("REQ-adc_sel-01.whole_run", e01 == 0, e01);
        check("REQ-adc_sel-02.whole_run", e02 == 0, e02);
        check("REQ-adc_sel-03.whole_run", e03 == 0, e03);
        check("REQ-adc_sel-04.whole_run", e04 == 0, e04);
        check("adc_sel.no_x_outputs", x_viol == 0, x_viol);

        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
