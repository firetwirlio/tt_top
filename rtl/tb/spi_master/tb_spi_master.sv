// spi_master contract testbench (docs/ai/contract-drafts/spi_master.md, REQ-spi_master-01..06).
// Written from the contract only; the DUT is a black box. Prints one
// "@@CHECK REQ-spi_master-NN.div<DIV>.<name> PASS|FAIL value=<n>" line per check (value = error
// count unless stated) and "tb: ..." detail lines for the first failures. run_spi_master_tb.sh
// elaborates the bench once per DIV (-generic_top).
//
// Answers to the draft's open questions used here (the proposed defaults):
//   Q1 TI ADC124S101 / ADC122S101 framing as drafted.  Q2 ADD 0 = Vout, ADD 1 = Iout.
//   Q3 one CS_N-low window of 32 SCLK.  Q4 a frame on every sample_strobe (no enable).
//
// Timing convention. The DUT's outputs (sclk, cs_n, mosi, ext_*) are sampled once per clk at the
// falling edge; cycle n is the clk period after posedge n (clk_cnt = n there). All pulse widths
// and setup/hold times are counted in these cycles: an SCLK low phase of DIV clk is DIV cycles
// with sclk = 0. sample_strobe is driven at falling edges; a strobe in cycle c is seen at posedge
// c+1, so REQ-02 "cs_n falls within 2 clk" means cs_n = 0 first in cycle c+1 or c+2. The MOSI
// bit an SCLK rising edge samples is the value in the cycle before the rise (MOSI may not change
// in the rise cycle, REQ-04).
//
// ADC model (ADC124S101 class, 8 channels of codes so a wrong ADD2 is visible too). Event driven on
// the DUT's sclk / cs_n pins:
//   - DOUT timing (the alignment the DUT is checked against). Number the 32 frame bits as a stream
//     s[0..31] = word 1 bits 15..0 then word 2 bits 15..0. SCLK rising edge j (1-based, 1..32)
//     samples s[j-1]: rising edge 1 sees the first leading zero of word 1, rising edge 5 sees D11,
//     rising edge 16 sees D0 of word 1, rising edge 32 sees D0 of word 2.
//     To get there: CS_N falling drives s[0]. SCLK falling edge f (1..32) drives s[f-1], so the
//     first falling edge re-drives s[0] (DOUT does not change) and every later falling edge moves
//     to the next bit. After CS_N rises DOUT carries garbage. This is the contract's
//     "first bit on the CS_N falling edge, then on SCLK falling edges" with no bit dropped. A
//     reading where the first falling edge already moves to s[1] would leave rising edge 16 with
//     s[16] and is not used (see the PR body).
//   - Every DOUT change lands 0..40 ns after its edge (random per bit, or a fixed value in the
//     REQ-01 sweep). With delay 0 DOUT changes in the same time step as the registered sclk.
//   - SCLK rising edge r: samples DIN; bits 13..11 of a word (r = 3,4,5 within it) are ADD2..0 of
//     the next word. Word 1 of a frame converts the channel the previous frame's word 2 addressed
//     (power-up 0).
//   - Each word is 4 leading bits + D11..D0. The leading bits are 0 (as the part) in half the
//     frames and random in the other half (the contract says they are ignored).
// The codes of all channels are new random values every frame; ext_v must equal channel 0 and
// ext_i channel 1 of that frame.
//
// REQ-01 (2-FF synchronizer) is structural; this bench checks it behaviourally only: every fixed
// DOUT delay 0..40 ns in 1 ns steps decodes. A lint / netlist check is still needed.
`timescale 1ns / 1ps

module tb_spi_master;
    parameter int DIV = 3;
    localparam real TCLK = 20.0;          // 50 MHz; posedges at 10 + 20k ns
    localparam int  N_FRAMES = 1000;
    localparam logic [31:0] MOSI_EXP = 32'h0800_0000;
    localparam int  FRAME_TO = 80 * DIV + 40;   // clk to wait for a frame and its ext_valid

    logic clk = 0;
    always #(TCLK / 2) clk = ~clk;

    logic        rst_n = 0, sample_strobe = 0, miso_raw = 0;
    logic        sclk, cs_n, mosi, ext_valid;
    logic [11:0] ext_v, ext_i;

    spi_master #(.DIV(DIV)) dut (
        .clk(clk), .rst_n(rst_n), .sample_strobe(sample_strobe), .miso_raw(miso_raw),
        .sclk(sclk), .cs_n(cs_n), .mosi(mosi), .ext_v(ext_v), .ext_i(ext_i),
        .ext_valid(ext_valid));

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

    // ---------------------------------------------------------------- pin / output monitor
    typedef struct { longint fs, cr; } fr_t;          // cs_n fall cycle, cs_n rise cycle
    typedef struct { longint cyc; logic [11:0] v, i; } vl_t;
    fr_t frames [$];
    vl_t valids [$];
    int  idle_viol = 0, setup_err = 0, hold_err = 0, low_err = 0, high_err = 0, cnt_err = 0;
    int  mosi_bit_err = 0, mosi_chg_err = 0, mosi_stab_err = 0, torn = 0, rst_viol = 0, x_viol = 0;
    logic pcs = 1, psc = 1, pmo = 0;
    logic [11:0] pv = 0, pi = 0;
    bit     in_fr = 0;
    longint fs = -1, last_r = -1, last_f = -1, last_mchg = -1;
    int     nr = 0, nf = 0;
    logic [31:0] mbits;

    always @(negedge clk) begin
        if (rst_n !== 1'b1) begin
            if (cs_n !== 1'b1 || sclk !== 1'b1 || mosi !== 1'b0 || ext_v !== 12'd0 || ext_i !== 12'd0
                    || ext_valid !== 1'b0) begin
                rst_viol++;
                if (detail()) $display("tb: reset: cs_n=%b sclk=%b mosi=%b ext_v=%h ext_i=%h ext_valid=%b at %0t",
                                       cs_n, sclk, mosi, ext_v, ext_i, ext_valid, $time);
            end
            in_fr = 0; pcs = 1; psc = 1; pmo = 0; pv = 0; pi = 0;
        end else begin
            if ($isunknown({sclk, cs_n, mosi, ext_v, ext_i, ext_valid})) x_viol++;
            // REQ-03: SCLK idles high
            if (cs_n === 1'b1 && sclk !== 1'b1) begin
                idle_viol++;
                if (detail()) $display("tb: REQ-03 sclk=%b with cs_n high at %0t", sclk, $time);
            end
            // MOSI changes (REQ-04), only judged inside a CS_N-low window
            if (mosi !== pmo) begin
                if (cs_n === 1'b0 && pcs === 1'b0) begin
                    if (!(psc === 1'b1 && sclk === 1'b0)) begin
                        mosi_chg_err++;
                        if (detail()) $display("tb: REQ-04 mosi changed without a falling sclk at %0t", $time);
                    end
                    if (last_r >= 0 && clk_cnt - last_r < DIV - 1) mosi_stab_err++;
                end
                last_mchg = clk_cnt;
            end
            if (pcs === 1'b1 && cs_n === 1'b0) begin                 // frame starts
                in_fr = 1; fs = clk_cnt; nr = 0; nf = 0; last_r = -1; last_f = -1; mbits = '0;
            end
            if (in_fr && cs_n === 1'b0) begin
                if (psc === 1'b1 && sclk === 1'b0) begin             // falling edge
                    nf++;
                    if (nf == 1) begin
                        if (clk_cnt - fs < DIV) begin
                            setup_err++;
                            if (detail()) $display("tb: REQ-03 cs_n fall to first sclk fall %0d clk", clk_cnt - fs);
                        end
                    end else if (clk_cnt - last_r != DIV) begin
                        high_err++;
                        if (detail()) $display("tb: REQ-03 sclk high %0d clk (DIV=%0d) at %0t", clk_cnt - last_r, DIV, $time);
                    end
                    last_f = clk_cnt;
                end
                if (psc === 1'b0 && sclk === 1'b1) begin             // rising edge
                    nr++;
                    if (last_f < 0 || clk_cnt - last_f != DIV) begin
                        low_err++;
                        if (detail()) $display("tb: REQ-03 sclk low %0d clk (DIV=%0d) at %0t", clk_cnt - last_f, DIV, $time);
                    end
                    if (nr <= 32) mbits[32 - nr] = pmo;
                    if (last_mchg >= 0 && clk_cnt - last_mchg < DIV - 1 && last_mchg > fs) mosi_stab_err++;
                    last_r = clk_cnt;
                end
            end
            if (in_fr && pcs === 1'b0 && cs_n === 1'b1) begin        // frame ends
                in_fr = 0;
                if (nr != 32 || nf != 32) begin
                    cnt_err++;
                    if (detail()) $display("tb: REQ-03 frame with %0d rising / %0d falling sclk edges", nr, nf);
                end
                if (last_r < 0 || clk_cnt - last_r < DIV) begin
                    hold_err++;
                    if (detail()) $display("tb: REQ-03 last sclk rise to cs_n rise %0d clk", clk_cnt - last_r);
                end
                if (mbits !== MOSI_EXP) begin
                    mosi_bit_err += $countones(mbits ^ MOSI_EXP);
                    if (detail()) $display("tb: REQ-04 MOSI frame %h, expected %h", mbits, MOSI_EXP);
                end
                frames.push_back('{fs, clk_cnt});
            end
            // REQ-06: ext_v / ext_i change only with ext_valid
            if (ext_valid === 1'b1) valids.push_back('{clk_cnt, ext_v, ext_i});
            else if (ext_v !== pv || ext_i !== pi) begin
                torn++;
                if (detail()) $display("tb: REQ-06 ext_v %h->%h ext_i %h->%h without ext_valid at %0t", pv, ext_v, pi, ext_i, $time);
            end
            pcs = cs_n; psc = sclk; pmo = mosi; pv = ext_v; pi = ext_i;
        end
    end

    // ---------------------------------------------------------------- ADC model
    logic [11:0] chan [8];                // this frame's codes (set by the test before the strobe)
    logic [11:0] cf [8];                  // snapshot taken at CS_N fall
    bit          lead_rand = 0;
    int          fix_dly = -1;            // >= 0: fixed DOUT delay in ns (REQ-01 sweep)
    int          m_fall = 0, m_rise = 0;
    int          ch_w2 = 0, ch_next = 0;  // channel of word 2 / of the next frame's word 1
    logic [2:0]  add = 0;
    logic [15:0] w1, w2;

    function automatic int dly();
        return (fix_dly >= 0) ? fix_dly : $urandom_range(40, 0);
    endfunction
    function automatic logic [3:0] lead();
        return lead_rand ? 4'($urandom()) : 4'h0;
    endfunction

    always @(negedge cs_n) if (rst_n === 1'b1) begin
        cf = chan;
        m_fall = 0; m_rise = 0;
        w1 = {lead(), cf[ch_next]};
        miso_raw <= #(dly() * 1ns) w1[15];
    end
    always @(negedge sclk) if (rst_n === 1'b1 && cs_n === 1'b0) begin
        m_fall++;
        if (m_fall <= 16)
            miso_raw <= #(dly() * 1ns) w1[16 - m_fall];
        else if (m_fall <= 32) begin
            if (m_fall == 17) w2 = {lead(), cf[ch_w2]};
            miso_raw <= #(dly() * 1ns) w2[32 - m_fall];
        end else
            miso_raw <= #(dly() * 1ns) 1'($urandom());
    end
    always @(posedge sclk) if (rst_n === 1'b1 && cs_n === 1'b0) begin
        int k;
        m_rise++;
        k = (m_rise - 1) % 16 + 1;        // edge number within the word
        if (k >= 3 && k <= 5) add[5 - k] = mosi;
        if (k == 5 && m_rise <= 16) ch_w2 = add;
        if (k == 5 && m_rise > 16 && m_rise <= 32) ch_next = add;
    end
    always @(posedge cs_n) miso_raw <= #(dly() * 1ns) 1'($urandom());

    // ---------------------------------------------------------------- frame driver + evaluation
    int start_err = 0, extra_frames = 0, code_err = 0, valid_err = 0;
    longint vlat_max = -1;

    task automatic one_frame(bit extra, string tag);
        longint c, t0;
        fr_t f;
        vl_t v;
        int nfr0 = frames.size();
        for (int ch = 0; ch < 8; ch++) chan[ch] = 12'($urandom());
        lead_rand = $urandom_range(1, 0);
        @(negedge clk);
        sample_strobe = 1;
        c = clk_cnt;
        @(negedge clk);
        sample_strobe = 0;
        if (extra) begin                  // a strobe inside the CS_N-low window is ignored
            int k = $urandom_range(64 * DIV, 0);
            while (cs_n !== 1'b0 && clk_cnt < c + 4) @(negedge clk);
            repeat (k) @(negedge clk);
            if (cs_n === 1'b0) begin
                sample_strobe = 1;
                @(negedge clk);
                sample_strobe = 0;
            end
        end
        t0 = clk_cnt;
        while (frames.size() == nfr0 && clk_cnt < c + FRAME_TO) @(negedge clk);
        repeat (8) @(negedge clk);
        if (frames.size() == nfr0) begin
            start_err++;
            if (detail()) $display("tb: %s no frame after the strobe in cycle %0d", tag, c);
            valids.delete();
            return;
        end
        f = frames[nfr0];
        if (f.fs < c + 1 || f.fs > c + 2) begin
            start_err++;
            if (detail()) $display("tb: REQ-02 %s cs_n fell %0d clk after the strobe", tag, f.fs - c);
        end
        if (frames.size() > nfr0 + 1) begin
            extra_frames += frames.size() - nfr0 - 1;
            if (detail()) $display("tb: REQ-02 %s %0d extra frame(s)", tag, frames.size() - nfr0 - 1);
        end
        if (valids.size() != 1) begin
            valid_err++;
            if (detail()) $display("tb: REQ-06 %s %0d ext_valid strobes for one frame", tag, valids.size());
        end
        if (valids.size() >= 1) begin
            v = valids[0];
            if (v.cyc - f.cr > vlat_max) vlat_max = v.cyc - f.cr;
            if (v.cyc < f.cr || v.cyc > f.cr + 4) begin
                valid_err++;
                if (detail()) $display("tb: REQ-06 %s ext_valid %0d clk after cs_n rose", tag, v.cyc - f.cr);
            end
            if (v.v !== cf[0] || v.i !== cf[1]) begin
                code_err++;
                if (detail()) $display("tb: REQ-05 %s ext_v=%h ext_i=%h, expected %h %h (lead %0d, dly %0d)",
                                       tag, v.v, v.i, cf[0], cf[1], lead_rand, fix_dly);
            end
        end else
            code_err++;
        frames.delete();
        valids.delete();
        repeat ($urandom_range(12, 0)) @(negedge clk);
    endtask

    // ---------------------------------------------------------------- watchdog
    initial begin
        #(200ms);
        $display("@@CHECK spi_master.%s.tb_watchdog FAIL value=0 simulation did not finish", cfg);
        $finish;
    end

    // ---------------------------------------------------------------- tests
    initial begin
        int s0, x0, c0, v0, nfr;
        cfg = $sformatf("div%0d", DIV);
        process::self().srandom(20261117 + DIV);
        for (int ch = 0; ch < 8; ch++) chan[ch] = '0;

        // ============ reset: strobes in reset start nothing
        repeat (3) @(negedge clk);
        for (int i = 0; i < 3; i++) begin
            @(negedge clk) sample_strobe = 1;
            @(negedge clk) sample_strobe = 0;
            repeat (5) @(negedge clk);
        end
        rst_n = 1;                         // released at a falling edge (synchronous release)
        repeat (6) @(negedge clk);
        nfr = frames.size() + valids.size();
        frames.delete(); valids.delete();
        check("spi_master", "reset_no_frame", nfr == 0 && cs_n === 1'b1, nfr);

        // ============ REQ-02..06: 1000 random frames, random DOUT delay per bit
        for (int i = 0; i < N_FRAMES; i++)
            one_frame($urandom_range(9, 0) < 3, "random");
        check("REQ-spi_master-02", "cs_fall_within_2clk", start_err == 0, start_err);
        check("REQ-spi_master-02", "no_extra_frames", extra_frames == 0, extra_frames);
        check("REQ-spi_master-03", "sclk_count", cnt_err == 0, cnt_err);
        check("REQ-spi_master-03", "sclk_low_div", low_err == 0, low_err);
        check("REQ-spi_master-03", "sclk_high_div", high_err == 0, high_err);
        check("REQ-spi_master-03", "cs_setup", setup_err == 0, setup_err);
        check("REQ-spi_master-03", "cs_hold", hold_err == 0, hold_err);
        check("REQ-spi_master-03", "sclk_idle_high", idle_viol == 0, idle_viol);
        check("REQ-spi_master-04", "mosi_bits", mosi_bit_err == 0, mosi_bit_err);
        check("REQ-spi_master-04", "mosi_on_falling_only", mosi_chg_err == 0, mosi_chg_err);
        check("REQ-spi_master-04", "mosi_stable_at_rise", mosi_stab_err == 0, mosi_stab_err);
        check("REQ-spi_master-05", "codes_random_delay", code_err == 0, code_err);
        check("REQ-spi_master-06", "one_valid_per_frame", valid_err == 0, valid_err);
        check("REQ-spi_master-06", "valid_latency_max", vlat_max >= 0 && vlat_max <= 4, vlat_max);
        check("REQ-spi_master-06", "no_torn_updates", torn == 0, torn);

        // ============ REQ-01: fixed DOUT delays 0..40 ns, 5 frames each
        c0 = code_err; s0 = start_err; v0 = valid_err;
        for (int d = 0; d <= 40; d++) begin
            fix_dly = d;
            for (int i = 0; i < 5; i++) one_frame(0, $sformatf("delay %0d ns", d));
        end
        fix_dly = -1;
        check("REQ-spi_master-01", "dout_delay_sweep", code_err == c0 && start_err == s0 && valid_err == v0,
              (code_err - c0) + (start_err - s0) + (valid_err - v0));

        // ============ reset in the middle of a frame, then frames decode again
        begin
            int e = 0;
            x0 = code_err + start_err + valid_err;
            for (int i = 0; i < 4; i++) begin
                for (int ch = 0; ch < 8; ch++) chan[ch] = 12'($urandom());
                @(negedge clk) sample_strobe = 1;
                @(negedge clk) sample_strobe = 0;
                repeat ($urandom_range(60 * DIV, 2)) @(negedge clk);
                #(3) rst_n = 0;            // asynchronous, off the clk edges
                repeat (4) @(negedge clk);
                rst_n = 1;
                repeat (4) @(negedge clk);
                frames.delete(); valids.delete();
                for (int j = 0; j < 3; j++) one_frame(0, "after mid-frame reset");
            end
            e = code_err + start_err + valid_err - x0;
            check("spi_master", "reset_values", rst_viol == 0, rst_viol);
            check("spi_master", "frames_after_reset", e == 0, e);
        end

        // ============ whole-run results
        check("REQ-spi_master-03", "whole_run", cnt_err + low_err + high_err + setup_err + hold_err + idle_viol == 0,
              cnt_err + low_err + high_err + setup_err + hold_err + idle_viol);
        check("REQ-spi_master-04", "whole_run", mosi_bit_err + mosi_chg_err + mosi_stab_err == 0,
              mosi_bit_err + mosi_chg_err + mosi_stab_err);
        check("REQ-spi_master-06", "no_torn_updates_whole_run", torn == 0, torn);
        check("spi_master", "no_x_outputs", x_viol == 0, x_viol);

        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
