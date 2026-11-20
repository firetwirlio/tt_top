// core_top contract testbench (docs/ai/contract-drafts/core_top.md rev 2026-11-20,
// D-20261120-area-cuts-round2, firmware loop). Covers REQ-core_top-01..06, 08, 11, 12, 13, 14.
// REQ-core_top-15 (firmware-in-the-loop CV on the HIL plant) is not simulated here.
// Written from the contracts (core_top and every block contract/draft it cites) and
// rtl/regmap/regmap.yaml only; the DUT is a black box. Prints one
// "@@CHECK REQ-core_top-NN.<name> PASS|FAIL value=<n>" line per check (value = error count unless
// stated) and "tb: ..." detail lines.
//
// Set-up
//   - Two core_top instances, A and B, with identical stimulus, except that A also gets the
//     removed-register writes of REQ-12 (and CTRL writes with removed bits set). B gets an idle SPI
//     bus (CS_N high) for the same clks, or the same CTRL write without the removed bits. Every
//     output pin of A and B is compared for the whole run (REQ-12). uo[0] (spi_miso) is not
//     compared while one of those differing frames is on the bus (MISO during a write frame is
//     not specified by spi_slave).
//   - Each DUT has its own external ADC model (TI ADC124S101 framing per spi_master.md, the same
//     alignment as the spi_master bench: CS_N falling drives bit 15 of word 1, each SCLK falling
//     edge drives the next bit with the first falling edge re-driving bit 15; ADD in DIN bits
//     13..11 selects the next word's channel) and its own SAR model (sar_clk falling with
//     sar_start = 1 starts a conversion: data 150 ns and DONE 200 ns later, DONE falls when
//     sar_clk returns high). ch0 = Vout = code_v, ch1 = Iout = code_i.
//   - Host SPI (spi_slave.md): mode 0, SCLK = clk/8, 24-bit frames, bit 23 = 1 for a read,
//     CS_N high for 8 clk between frames. MISO is sampled just before each rising SCLK edge 9..24.
//
// Interpretation used here (see the report, "Contract questions"):
//   - Clock-sample convention: every DUT output is sampled at the falling clk edge; sample n is the
//     one after rising edge n.
//   - REQ-03: "the first clk after reset" = the sample after the first rising edge with rst_n = 1.
//   - REQ-01 RAW_IN "within 3 clk": RAW_IN values are checked by SPI reads; the latency is checked
//     on the debug groups 3 and 4 (the synchronized pins), allowing 3 clk + 1 clk for the
//     registered dbg_mux (dbg_mux.md).
//   - REQ-08 leg rule (dpwm.md): period start = the sample in which counter c = 0. The bench locks
//     onto the period from the first falling edge of Q2 or Q4 (a complementary switch can only fall
//     at c = 0) and then predicts every later period start from PWM_PERIOD. Per period, per leg,
//     the whole waveform must match the rule for d = int, or (dither_en = 1, frac > 0) d = int + 1;
//     every 16 consecutive periods with unchanged settings must sum to 16*int + frac.
//   - REQ-08 write timing: the SPI write "completes" somewhere between the 24th rising SCLK edge
//     (t24) and t24 + 6 clk (spi_slave REQ-02) plus 1 clk for the regfile output (regfile
//     REQ-05). The bench takes W = 8: a write applies at the first period start b with
//     b > t24 + W and is never visible before. Writes are placed so that no period start falls in
//     [t24, t24 + W]; placements just outside that window (1 to 3 clk) are made on purpose.
//   - REQ-11 / REQ-14 "the 2nd consecutive over-limit pair": the end (ext cs_n rising) of the 2nd
//     ext ADC frame carrying the over-limit code. "Within 3 periods" is checked on fault_n and
//     Q1..Q4; STATUS and CTRL.enable are read over SPI right after.
//   - REQ-13: the sample strobe is observed on debug group 1 (bit 5, 1 clk late through dbg_mux),
//     so "sar_clk low 1 clk after the strobe" = sar_clk's first low sample equals the dbg sample
//     showing the strobe. The strobe position in the period is checked against period_end on the
//     same debug group (both are dpwm strobes: strobe at c = sample_point, period_end at c = P-1).
`timescale 1ns / 1ps

// ===================================================================== external ADC model
module ext_adc_model (
    input  logic        sclk, cs_n, din,
    output logic        dout,
    input  logic [11:0] code_v, code_i);
    logic [11:0] cf [8];
    int          m_fall = 0, m_rise = 0, ch_w2 = 0, ch_next = 0;
    logic [2:0]  add = '0;
    logic [15:0] w1 = '0, w2 = '0;
    int          frames = 0;
    initial dout = 1'b0;
    function automatic logic [11:0] chan(int c);
        if (c == 0) return code_v;
        if (c == 1) return code_i;
        return 12'(12'hA50 + c);          // other channels: distinct codes, so a wrong ADD shows
    endfunction
    always @(negedge cs_n) if (cs_n === 1'b0) begin
        for (int c = 0; c < 8; c++) cf[c] = chan(c);
        m_fall = 0; m_rise = 0;
        w1 = {4'h0, cf[ch_next]};
        dout <= #(5ns) w1[15];
    end
    always @(negedge sclk) if (cs_n === 1'b0 && sclk === 1'b0) begin
        m_fall++;
        if (m_fall <= 16) dout <= #(5ns) w1[16 - m_fall];
        else if (m_fall <= 32) begin
            if (m_fall == 17) w2 = {4'h0, cf[ch_w2]};
            dout <= #(5ns) w2[32 - m_fall];
        end else dout <= #(5ns) 1'b0;
    end
    always @(posedge sclk) if (cs_n === 1'b0 && sclk === 1'b1) begin
        int k;
        m_rise++;
        k = (m_rise - 1) % 16 + 1;
        if (k >= 3 && k <= 5) add[5 - k] = din;
        if (k == 5 && m_rise <= 16) ch_w2 = add;
        if (k == 5 && m_rise > 16 && m_rise <= 32) ch_next = add;
    end
    always @(posedge cs_n) if (cs_n === 1'b1) begin
        dout <= #(5ns) 1'b0;
        frames++;
    end
endmodule

// ===================================================================== SAR model
module sar_model (
    input  logic       sar_clk, sar_start,
    input  logic [7:0] raw,
    output logic       sar_done,
    output logic [7:0] sar_data);
    int convs = 0;
    initial begin sar_done = 1'b0; sar_data = 8'h00; end
    always @(negedge sar_clk) if (sar_clk === 1'b0 && sar_start === 1'b1) begin
        convs++;
        sar_data <= #(150ns) raw;
        sar_done <= #(200ns) 1'b1;
    end
    always @(posedge sar_clk) if (sar_clk === 1'b1) sar_done <= #(3ns) 1'b0;
endmodule

// ===================================================================== bench
module tb_core_top;
    // Register addresses and constants (rtl/regmap/regmap.yaml)
    localparam logic [6:0] A_ID = 7'h00, A_CTRL = 7'h02, A_STATUS = 7'h03, A_LOCK = 7'h04,
                           A_PER = 7'h08, A_DBUCK = 7'h09, A_DBOOST = 7'h0A, A_DT = 7'h0B,
                           A_WDOG = 7'h0D, A_OVP = 7'h19, A_UVP = 7'h1A, A_OCP = 7'h1B,
                           A_ADC = 7'h1C, A_SARV = 7'h1F, A_EXTV = 7'h21, A_EXTI = 7'h22,
                           A_RAW = 7'h24, A_DBG = 7'h30;
    localparam logic [15:0] KEY = 16'hA5C3;
    // Removed registers (REQ-core_top-12) and removed CTRL bits 1..4, 6..15
    localparam int NRM = 19;
    localparam logic [6:0] RM [NRM] = '{
        7'h01, 7'h0C, 7'h10, 7'h11, 7'h12, 7'h13, 7'h14, 7'h15, 7'h16, 7'h17,
        7'h18, 7'h1D, 7'h1E, 7'h20, 7'h23, 7'h28, 7'h29, 7'h2A, 7'h2B};
    localparam logic [15:0] CTRL_RM = 16'hFFDE;
    localparam int H = 4;                 // SCLK half-period in clk (SCLK = clk/8)
    localparam int W = 8;                 // write-completion window after t24 (see header)

    // ---------------------------------------------------------------- clock (stoppable)
    logic clk = 0;
    bit   clk_run = 1;
    initial forever begin
        #10;
        if (clk_run || clk) clk = ~clk;   // stops low
    end
    longint cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    // ---------------------------------------------------------------- pins
    logic       rst_n = 0, ena = 1;
    logic       sclk_h = 0, cs_h = 1, mosi_a = 0, mosi_b = 0;
    bit         skip_b = 0, miso_ex = 0;
    logic       ocp_n = 1, hw_kill_n = 1, ext_cmp = 0, test_mode = 0;
    logic [7:0] uio_in = 8'h00;
    logic [11:0] code_v = 12'h700, code_i = 12'h300;
    logic [7:0]  sar_raw = 8'h00;

    wire        miso_ext_a, miso_ext_b;
    wire [7:0]  ui_a = {test_mode, hw_kill_n, ext_cmp, ocp_n, miso_ext_a, mosi_a, cs_h, sclk_h};
    wire [7:0]  ui_b = {test_mode, hw_kill_n, ext_cmp, ocp_n, miso_ext_b,
                        skip_b ? 1'b0 : mosi_b, skip_b ? 1'b1 : cs_h, skip_b ? 1'b0 : sclk_h};
    wire [7:0]  uo_a, uio_out_a, uio_oe_a, uo_b, uio_out_b, uio_oe_b;
    wire        sar_clk_a, sar_start_a, sar_ch_a, sar_done_a;
    wire        sar_clk_b, sar_start_b, sar_ch_b, sar_done_b;
    wire [7:0]  sar_data_a, sar_data_b;

    core_top dut_a (
        .clk(clk), .rst_n(rst_n), .ena(ena), .ui_in(ui_a), .uo_out(uo_a), .uio_in(uio_in),
        .uio_out(uio_out_a), .uio_oe(uio_oe_a), .sar_clk(sar_clk_a), .sar_start(sar_start_a),
        .sar_ch(sar_ch_a), .sar_done(sar_done_a), .sar_data(sar_data_a));
    core_top dut_b (
        .clk(clk), .rst_n(rst_n), .ena(ena), .ui_in(ui_b), .uo_out(uo_b), .uio_in(uio_in),
        .uio_out(uio_out_b), .uio_oe(uio_oe_b), .sar_clk(sar_clk_b), .sar_start(sar_start_b),
        .sar_ch(sar_ch_b), .sar_done(sar_done_b), .sar_data(sar_data_b));
    ext_adc_model adc_a (.sclk(uo_a[5]), .cs_n(uo_a[6]), .din(uio_out_a[0]), .dout(miso_ext_a),
                         .code_v(code_v), .code_i(code_i));
    ext_adc_model adc_b (.sclk(uo_b[5]), .cs_n(uo_b[6]), .din(uio_out_b[0]), .dout(miso_ext_b),
                         .code_v(code_v), .code_i(code_i));
    sar_model sar_a (.sar_clk(sar_clk_a), .sar_start(sar_start_a), .raw(sar_raw),
                     .sar_done(sar_done_a), .sar_data(sar_data_a));
    sar_model sar_b (.sar_clk(sar_clk_b), .sar_start(sar_start_b), .raw(sar_raw),
                     .sar_done(sar_done_b), .sar_data(sar_data_b));

    wire [6:0] dbg = uio_out_a[7:1];
    wire       fault_n = uo_a[7];
    wire [3:0] gates = uo_a[4:1];         // {Q4, Q3, Q2, Q1}

    // ---------------------------------------------------------------- reporting
    int fails = 0, ndetail = 0;
    task automatic check(string name, bit ok, longint value);
        $display("@@CHECK %s %s value=%0d", name, ok ? "PASS" : "FAIL", value);
        if (!ok) fails++;
    endtask
    function automatic void detail(string s);
        if (ndetail++ < 150) $display("tb: %s at %0t (clk %0d)", s, $time, cyc);
    endfunction

    // ---------------------------------------------------------------- REQ-02: uio_oe = 0xFF
    bit  mon_on = 0;
    int  oe_viol = 0, oe_n = 0;
    wire oe_bad = (uio_oe_a !== 8'hFF) || (uio_oe_b !== 8'hFF);
    always @(oe_bad) if (mon_on) begin
        #1ps;
        if (oe_bad) begin oe_viol++; detail($sformatf("REQ-02 uio_oe A=%h B=%h", uio_oe_a, uio_oe_b)); end
    end
    always @(negedge clk) if (mon_on) begin
        oe_n++;
        if (oe_bad) oe_viol++;
    end

    // ---------------------------------------------------------------- REQ-04: combinational off, interlock
    wire off_cond = (ena !== 1'b1) || (rst_n !== 1'b1) || (hw_kill_n !== 1'b1) || (ocp_n !== 1'b1);
    wire comb_bad = off_cond && ((uo_a[4:1] !== 4'h0) || (uo_b[4:1] !== 4'h0));
    wire ovl_bad  = (uo_a[1] === 1'b1 && uo_a[2] === 1'b1) || (uo_a[4] === 1'b1 && uo_a[3] === 1'b1)
                 || (uo_b[1] === 1'b1 && uo_b[2] === 1'b1) || (uo_b[4] === 1'b1 && uo_b[3] === 1'b1);
    int  comb_viol = 0, ovl_viol = 0, ovl_n = 0, off_n = 0;
    always @(comb_bad) if (mon_on) begin
        #1ps;
        if (comb_bad) begin comb_viol++; detail($sformatf("REQ-04 gates A=%b B=%b while off", uo_a[4:1], uo_b[4:1])); end
    end
    always @(ovl_bad) if (mon_on) begin
        #1ps;
        if (ovl_bad) begin ovl_viol++; detail($sformatf("REQ-04 leg overlap A=%b B=%b", uo_a[4:1], uo_b[4:1])); end
    end
    always @(negedge clk) if (mon_on) begin
        ovl_n++;
        if (off_cond) off_n++;
        if (comb_bad) comb_viol++;
        if (ovl_bad) ovl_viol++;
    end

    // ---------------------------------------------------------------- REQ-12: A vs B, every pin
    bit  cmp_on = 0;
    int  ndiff = 0, cmp_n = 0;
    wire [7:0] uo_mask = miso_ex ? 8'hFE : 8'hFF;
    wire diff_now = (((uo_a ^ uo_b) & uo_mask) !== 8'h00) || (uio_out_a !== uio_out_b)
                 || (uio_oe_a !== uio_oe_b) || (sar_clk_a !== sar_clk_b)
                 || (sar_start_a !== sar_start_b) || (sar_ch_a !== sar_ch_b);
    always @(diff_now) if (cmp_on) begin
        #1ps;
        if (diff_now) begin
            ndiff++;
            detail($sformatf("REQ-12 A/B differ: uo %h/%h uio %h/%h sar %b%b%b/%b%b%b", uo_a, uo_b,
                             uio_out_a, uio_out_b, sar_clk_a, sar_start_a, sar_ch_a, sar_clk_b, sar_start_b, sar_ch_b));
        end
    end
    always @(negedge clk) if (cmp_on) begin
        cmp_n++;
        if (diff_now) ndiff++;
    end

    // ---------------------------------------------------------------- sar_ch = 0 always (REQ-13)
    int sarch_viol = 0, sarch_n = 0;
    always @(sar_ch_a or sar_ch_b) if (mon_on) begin
        #1ps;
        if (sar_ch_a !== 1'b0 || sar_ch_b !== 1'b0) sarch_viol++;
    end
    always @(negedge clk) if (mon_on) begin
        sarch_n++;
        if (sar_ch_a !== 1'b0 || sar_ch_b !== 1'b0) sarch_viol++;
    end

    // ---------------------------------------------------------------- ext ADC frame ends (A)
    longint cs_rise_cyc = 0;
    always @(posedge uo_a[6]) if (uo_a[6] === 1'b1 && rst_n === 1'b1) cs_rise_cyc = cyc;

    // ---------------------------------------------------------------- gates-zero monitor
    bit gz_on = 0;
    int gz_err = 0, gz_n = 0;
    always @(negedge clk) if (gz_on) begin
        gz_n++;
        if (gates !== 4'h0) begin gz_err++; detail($sformatf("gates %b, expected 0000", gates)); end
    end

    // ---------------------------------------------------------------- REQ-08 gate checker
    typedef struct { int P, d1i, d1f, d2i, d2f, dtr, dtf; } set_t;
    typedef struct { int which; logic [15:0] v; longint t24; } pend_t;
    set_t   cur;
    pend_t  pend [$];
    bit     dith = 1;                     // CTRL.dither_en (only changed while the checker is off)
    bit     gc_on = 0, gc_locked = 0;
    longint gc_b = 0;
    logic [3:0] gq [1024];
    logic [3:0] gc_pq = 4'h0;
    int     gc_err = 0, gc_periods = 0, gc_amb = 0, gc_setid = 0, dsum_err = 0, dsum_n = 0;
    int     dl1 [$], dl2 [$];
    int     tight_after = 0, tight_before = 0;

    function automatic void reset_cur();
        cur = '{P: 250, d1i: 0, d1f: 0, d2i: 0, d2f: 0, dtr: 5, dtf: 5};
        pend.delete();
        dith = 1;
    endfunction

    function automatic void apply(pend_t p);
        case (p.which)
            0: cur.P = p.v[9:0];
            1: begin cur.d1i = p.v[13:4]; cur.d1f = p.v[3:0]; end
            2: begin cur.d2i = p.v[13:4]; cur.d2f = p.v[3:0]; end
            3: begin cur.dtr = p.v[4:0]; cur.dtf = p.v[9:5]; end
            default: ;
        endcase
        gc_setid++;
        if ($test$plusargs("trace")) $display("tb: trace apply which=%0d v=%h t24=%0d at clk %0d", p.which, p.v, p.t24, cyc);
    endfunction

    function automatic void start_period(longint b);
        while (pend.size() > 0 && pend[0].t24 + W < b) apply(pend.pop_front());
        foreach (pend[k]) if (pend[k].t24 <= b && b <= pend[k].t24 + W) gc_amb++;
    endfunction

    // dpwm leg rule: returns {comp, act} for counter c
    function automatic logic [1:0] leg(int c, int d, int P, int dtr, int dtf);
        if (d == 0) return 2'b10;
        if (d >= P) return 2'b01;
        return {(c >= d + dtf && c < P) ? 1'b1 : 1'b0, (c >= dtr && c < d) ? 1'b1 : 1'b0};
    endfunction

    // Match one leg of the stored period against d candidates; returns the d or -1.
    function automatic int match_leg(int lg, int di, int df, output int first_bad, output logic [1:0] got_bad, output logic [1:0] exp_bad);
        int nc = (dith && df != 0) ? 2 : 1;
        first_bad = -1;
        for (int k = 0; k < nc; k++) begin
            automatic int d = di + k, bad = -1;
            for (int c = 0; c < cur.P && bad < 0; c++) begin
                logic [1:0] e = leg(c, d, cur.P, cur.dtr, cur.dtf);
                logic [1:0] g = (lg == 1) ? {gq[c][1], gq[c][0]} : {gq[c][3], gq[c][2]};
                if (g !== e) begin
                    bad = c;
                    if (k == 0) begin first_bad = c; got_bad = g; exp_bad = e; end
                end
            end
            if (bad < 0) return d;
        end
        return -1;
    endfunction

    function automatic void dither_sum(ref int dl [$], input int d, int di, int df);
        if (df == 0 || di + 1 >= cur.P) begin dl.delete(); return; end
        dl.push_back(d);
        if (dl.size() == 16) begin
            automatic int s = 0;
            foreach (dl[k]) s += dl[k];
            dsum_n++;
            if (s != 16 * di + (dith ? df : 0)) begin
                dsum_err++;
                detail($sformatf("REQ-08 dither: 16-period duty sum %0d, expected %0d (int %0d frac %0d)", s, 16 * di + (dith ? df : 0), di, df));
            end
            dl.delete();
        end
    endfunction

    int last_setid = -1;
    function automatic void eval_period();
        int fb1, fb2, r1, r2;
        logic [1:0] g1, e1, g2, e2;
        r1 = match_leg(1, cur.d1i, cur.d1f, fb1, g1, e1);
        r2 = match_leg(2, cur.d2i, cur.d2f, fb2, g2, e2);
        gc_periods++;
        if ($test$plusargs("trace")) begin
            automatic string s = "";
            for (int bq = 0; bq < 4; bq++) begin
                automatic int f = -1, l = -1;
                for (int c = 0; c < cur.P; c++) if (gq[c][bq] === 1'b1) begin if (f < 0) f = c; l = c; end
                s = {s, $sformatf(" Q%0d[%0d..%0d]", bq + 1, f, l)};
            end
            $display("tb: trace period b=%0d P=%0d d1=%0d d2=%0d dt=%0d/%0d%s", gc_b, cur.P, cur.d1i, cur.d2i, cur.dtr, cur.dtf, s);
        end
        if (r1 < 0) begin
            gc_err++;
            detail($sformatf("REQ-08 buck leg: period at clk %0d, c=%0d Q2Q1=%b expected %b (P=%0d d=%0d.%0d dt=%0d/%0d)",
                             gc_b, fb1, g1, e1, cur.P, cur.d1i, cur.d1f, cur.dtr, cur.dtf));
        end
        if (r2 < 0) begin
            gc_err++;
            detail($sformatf("REQ-08 boost leg: period at clk %0d, c=%0d Q4Q3=%b expected %b (P=%0d d=%0d.%0d dt=%0d/%0d)",
                             gc_b, fb2, g2, e2, cur.P, cur.d2i, cur.d2f, cur.dtr, cur.dtf));
        end
        if (gc_setid != last_setid) begin dl1.delete(); dl2.delete(); last_setid = gc_setid; end
        if (r1 >= 0) dither_sum(dl1, r1, cur.d1i, cur.d1f); else dl1.delete();
        if (r2 >= 0) dither_sum(dl2, r2, cur.d2i, cur.d2f); else dl2.delete();
    endfunction

    always @(negedge clk) if (gc_on) begin
        logic [3:0] q;
        q = gates;
        if (!gc_locked && ((gc_pq[1] === 1'b1 && q[1] === 1'b0) || (gc_pq[3] === 1'b1 && q[3] === 1'b0))) begin
            gc_locked = 1;
            gc_b = cyc;
            last_setid = -1;
        end
        if (gc_locked) begin
            automatic int c = cyc - gc_b;
            if (c == 0) start_period(gc_b);
            gq[c] = q;
            if (c >= cur.P - 1) begin
                eval_period();
                gc_b = cyc + 1;
            end
        end
        gc_pq = q;
    end else begin
        gc_locked = 0;
        gc_pq = 4'h0;
    end

    // ---------------------------------------------------------------- SAR pin monitor (REQ-13)
    bit     sm_on = 0;
    int     sm_div = 0, sm_sp = 125, sm_P = 250;
    bit     sm_en = 1;
    int     sm_len_err = 0, sm_pos_err = 0, sm_cnt_err = 0, sm_start_err = 0, sm_idle_err = 0;
    int     sm_pulses = 0, sm_pe = 0, sm_strobes = 0, sm_sp_err = 0;
    logic   sm_pclk = 1'b1;
    longint sm_fall = -1, sm_last_pe = -1, sm_last_st = -1;
    int     sm_in_period = 0;
    always @(negedge clk) if (sm_on) begin
        if (sm_en) begin
            if (sar_start_a !== 1'b1) sm_start_err++;
            if (sm_pclk === 1'b1 && sar_clk_a === 1'b0) begin           // fall
                sm_fall = cyc; sm_pulses++; sm_in_period++;
                if (dbg[5] !== 1'b1) begin
                    sm_pos_err++;
                    detail("REQ-13 sar_clk fell without the sample strobe 1 clk before");
                end
            end
            if (sm_pclk === 1'b0 && sar_clk_a === 1'b1 && sm_fall >= 0) begin   // rise
                if (cyc - sm_fall != 16 + 2 * sm_div) begin
                    sm_len_err++;
                    detail($sformatf("REQ-13 sar_clk low %0d clk, expected %0d", cyc - sm_fall, 16 + 2 * sm_div));
                end
            end
            if (dbg[5] === 1'b1) begin
                sm_strobes++;
                sm_last_st = cyc;
                if (!(sm_pclk === 1'b1 && sar_clk_a === 1'b0)) begin
                    sm_pos_err++;
                    detail("REQ-13 sample strobe without a sar_clk fall 1 clk later");
                end
            end
        end else begin
            if (sar_start_a !== 1'b0) sm_start_err++;
            if (sar_clk_a !== 1'b1) sm_idle_err++;
        end
        if (dbg[4] === 1'b1) begin                                   // period_end
            sm_pe++;
            if (sm_en && sm_last_pe >= 0) begin
                if (sm_in_period != 1) begin
                    sm_cnt_err++;
                    detail($sformatf("REQ-13 %0d sar_clk pulses in a period", sm_in_period));
                end
                if (sm_last_st < sm_last_pe || cyc - sm_last_st != sm_P - 1 - sm_sp) begin
                    sm_sp_err++;
                    detail($sformatf("REQ-13 strobe %0d clk before period_end, expected %0d", cyc - sm_last_st, sm_P - 1 - sm_sp));
                end
            end
            sm_last_pe = cyc;
            sm_in_period = 0;
        end
        sm_pclk = sar_clk_a;
    end else begin
        sm_pclk = sar_clk_a; sm_fall = -1; sm_last_pe = -1; sm_last_st = -1; sm_in_period = 0;
    end

    // ---------------------------------------------------------------- bus / timing tasks
    // All tasks start and end 3 ns after a rising clk edge (cyc = that edge's number).
    task automatic wait_clk(input int n);
        repeat (n) @(posedge clk);
        #3;
    endtask
    task automatic wait_until(input longint c);
        while (cyc < c) begin @(posedge clk); #3; end
    endtask

    // Register model for the dpwm inputs: queue every accepted write of PWM_PERIOD, DUTY_*,
    // DEADTIME for the gate checker.
    bit m_en = 0, m_unl = 0;
    function automatic void track(logic [6:0] a, logic [15:0] d, longint t24);
        bit u = m_unl;
        m_unl = (a == A_LOCK) && (d == KEY);
        case (a)
            A_PER:    pend.push_back('{0, d, t24});
            A_DBUCK:  pend.push_back('{1, d, t24});
            A_DBOOST: pend.push_back('{2, d, t24});
            A_DT:     if (!m_en || u) pend.push_back('{3, d, t24});
            A_CTRL:   begin
                          if (!d[0]) m_en = 0; else if (u) m_en = 1;
                      end
            default: ;
        endcase
    endfunction

    // One 24-bit frame. da/db: data bits for A and B; skip: B sees an idle bus.
    task automatic spi_frame(input bit rd, input logic [6:0] a, input logic [15:0] da,
                             input logic [15:0] db, input bit skip, output logic [15:0] rdata,
                             output longint t24);
        logic [23:0] fa, fb;
        fa = {rd, a, da};
        fb = {rd, a, db};
        skip_b = skip;
        miso_ex = skip || (da !== db);
        rdata = '0;
        cs_h = 0;
        for (int k = 0; k < 24; k++) begin
            mosi_a = fa[23 - k];
            mosi_b = fb[23 - k];
            wait_clk(H);
            if (k >= 8) rdata[23 - k] = uo_a[0];
            sclk_h = 1;
            if (k == 23) begin
                t24 = cyc;
                if (!rd) track(a, db, t24);   // the write is complete from here on (model)
            end
            wait_clk(H);
            sclk_h = 0;
        end
        wait_clk(H);
        cs_h = 1;
        mosi_a = 0; mosi_b = 0;
        wait_clk(8);
        skip_b = 0;
        miso_ex = 0;
    endtask


    task automatic wr(input logic [6:0] a, input logic [15:0] d);
        logic [15:0] r; longint t;
        spi_frame(0, a, d, d, 0, r, t);
        if ($test$plusargs("trace")) $display("tb: trace wr a=%h d=%h t24=%0d gc_b=%0d P=%0d", a, d, t, gc_b, cur.P);
    endtask
    // CTRL write with removed bits set on A only
    task automatic wr_ctrl_junk(input logic [15:0] d);
        logic [15:0] r; longint t;
        logic [15:0] j = 16'($urandom()) & CTRL_RM;
        if (j == 0) j = 16'h0002;
        spi_frame(0, A_CTRL, d | j, d, 0, r, t);
    endtask
    // Removed-register write on A only (B: idle bus for the same clks)
    task automatic wr_removed(input logic [6:0] a, input logic [15:0] d);
        logic [15:0] r; longint t;
        spi_frame(0, a, d, d, 1, r, t);
    endtask
    task automatic rd(input logic [6:0] a, output logic [15:0] d);
        longint t;
        spi_frame(1, a, 16'h0000, 16'h0000, 0, d, t);
    endtask

    int st_hi = 0, st_n = 0;              // REQ-06: STATUS bits 15..5 over every STATUS read
    task automatic rd_status(output logic [15:0] d);
        rd(A_STATUS, d);
        st_n++;
        if (d[15:5] !== 11'h0) begin st_hi++; detail($sformatf("REQ-06 STATUS = 0x%04h", d)); end
    endtask

    // A write placed against the gate checker's period starts (no start in [t24, t24+W]).
    // mode 1: t24 just after a period start; mode 2: t24 + W just before one; else random.
    task automatic wr_placed(input logic [6:0] a, input logic [15:0] d);
        longint s, t24, nb, tmin, b;
        int mode = $urandom_range(3, 0);
        if (!gc_locked) begin wr(a, d); return; end
        tmin = cyc + 2 + 47 * H;
        nb = gc_b;
        while (nb < tmin + W + 4) nb += cur.P;
        if (mode == 1)      t24 = nb + $urandom_range(3, 1);
        else if (mode == 2) t24 = nb - W - $urandom_range(3, 1);
        else                t24 = tmin + $urandom_range(cur.P, 0);
        // move on until no period start lies in [t24, t24 + W]
        forever begin
            b = gc_b;
            while (b < t24) b += cur.P;
            if (b > t24 + W) break;
            t24++;
        end
        // b is the first period start after the window: the write must apply there
        if (b - (t24 + W) <= 3) tight_before++;
        if (t24 - (b - cur.P) <= 3) tight_after++;
        s = t24 - 47 * H;
        wait_until(s);
        wr(a, d);
    endtask

    task automatic wait_periods(input int n);
        int p0 = gc_periods;
        int guard = 0;
        while (gc_periods < p0 + n && guard < n * 1100 + 4000) begin wait_clk(1); guard++; end
    endtask
    task automatic wait_applied();
        int guard = 0;
        while (pend.size() > 0 && guard < 6000) begin wait_clk(1); guard++; end
        wait_periods(1);
    endtask

    // Unlock, enable, lock the gate checker onto the period. Returns 0 on success.
    int lock_fail = 0;
    task automatic enable_run(input logic [15:0] ctrl);
        int guard = 0;
        wr(A_LOCK, KEY);
        wr(A_CTRL, ctrl | 16'h0001);
        gz_on = 0;
        gc_on = 1;
        while (!gc_locked && guard < 2200) begin wait_clk(1); guard++; end
        if (!gc_locked) begin lock_fail++; detail("REQ-08 gate checker found no period start after enable"); end
    endtask
    task automatic stop_run();
        gc_on = 0;
        wait_clk(1);
    endtask

    // Wait for the end of the next ext ADC frame (A's cs_n rising); returns its clk.
    task automatic next_frame_end(output longint c);
        @(posedge uo_a[6]);
        #3;
        c = cs_rise_cyc;
    endtask

    // Base configuration after a reset (limits, duties, dead time, ADC_CFG reset values).
    task automatic configure();
        wr(A_OVP, 16'h0800);
        wr(A_OCP, 16'h0800);
        wr(A_PER, 16'd250);
        wr(A_DBUCK, {2'b00, 10'd125, 4'h0});
        wr(A_DBOOST, {2'b00, 10'd60, 4'h0});
        wr(A_DT, {6'h0, 5'd5, 5'd5});
    endtask

    task automatic do_reset();
        wait_clk(1);
        rst_n = 0;
        gc_on = 0; gz_on = 0;
        wait_clk(4);
        rst_n = 1;
        reset_cur();
        m_en = 0; m_unl = 0;
        wait_clk(4);
    endtask

    // Recover from a latched fault: causes gone, W1C all, STATUS must read 0.
    int rec_err = 0;
    task automatic recover();
        logic [15:0] d;
        ocp_n = 1; hw_kill_n = 1; ena = 1;
        code_v = 12'h700; code_i = 12'h300;
        m_en = 0;                         // a latched fault cleared CTRL.enable
        wr(A_WDOG, 16'h0FFF);
        repeat (3) begin longint c; next_frame_end(c); end
        wr(A_STATUS, 16'h001F);
        rd_status(d);
        if (d !== 16'h0000) begin rec_err++; detail($sformatf("recover: STATUS 0x%04h after W1C", d)); end
    endtask

    // ---------------------------------------------------------------- watchdog
    initial begin
        #(60ms);
        $display("@@CHECK core_top.tb_watchdog FAIL value=0 simulation did not finish");
        $finish;
    end

    // ================================================================= tests
    initial begin
        logic [15:0] d;
        int e, e2, e3;
        longint c0, c1, c2;
        process::self().srandom(20261120);
        reset_cur();
        #1ps;
        mon_on = 1;

        // ============ REQ-03: outputs in reset and in the first clk after it (idle ui = 0x52)
        e = 0; e2 = 0;
        wait_clk(2);
        cmp_on = 1;
        for (int k = 0; k < 6; k++) begin
            @(negedge clk);
            if (uo_a !== 8'h60 || uio_out_a !== 8'h00) begin
                e++; detail($sformatf("REQ-03 in reset: uo %h uio %h", uo_a, uio_out_a));
            end
            if (sar_clk_a !== 1'b1 || sar_start_a !== 1'b0 || sar_ch_a !== 1'b0) e2++;
        end
        if (ui_a !== 8'h52) begin e++; detail($sformatf("bench: idle ui = %h", ui_a)); end
        @(posedge clk); #3;
        rst_n = 1;
        @(posedge clk); @(negedge clk);
        if (uo_a !== 8'hE0 || uio_out_a !== 8'h00) begin
            e++; detail($sformatf("REQ-03 first clk after reset: uo %h uio %h", uo_a, uio_out_a));
        end
        check("REQ-core_top-03.reset_and_first_clk", e == 0, e);
        check("REQ-core_top-03.sar_pins_in_reset", e2 == 0, e2);
        @(posedge clk); #3;

        // ============ REQ-01: SPI register read / write through the pins
        e = 0;
        rd(A_ID, d);
        if (d !== 16'h2601) begin e++; detail($sformatf("REQ-01 ID read 0x%04h", d)); end
        for (int k = 0; k < 6; k++) begin
            automatic logic [15:0] v = 16'($urandom()) & 16'h0FFF;
            wr(A_UVP, v); rd(A_UVP, d);
            if (d !== v) begin e++; detail($sformatf("REQ-01 UVP_LIM read 0x%04h, wrote 0x%04h", d, v)); end
        end
        wr(A_UVP, 16'h0000);
        rd(A_DBG, d);
        if (d !== 16'h0000) e++;
        check("REQ-core_top-01.spi_read_write", e == 0, e);
        configure();

        // ============ REQ-01 / REQ-06: ext ADC frame through the pins; EXT_V / EXT_I views
        e = 0;
        for (int k = 0; k < 12; k++) begin
            logic [15:0] dv, di;
            if (k == 0) begin code_v = 12'h000; code_i = 12'hFFF; end
            else if (k == 1) begin code_v = 12'hFFF; code_i = 12'h000; end
            else if (k == 2) begin code_v = 12'h555; code_i = 12'hAAA; end
            else begin code_v = 12'($urandom()); code_i = 12'($urandom()); end
            repeat (2) next_frame_end(c0);
            wait_clk(8);
            rd(A_EXTV, dv); rd(A_EXTI, di);
            if (dv !== {4'h0, code_v} || di !== {4'h0, code_i}) begin
                e++; detail($sformatf("REQ-06 EXT_V %h EXT_I %h, model %h %h", dv, di, code_v, code_i));
            end
        end
        code_v = 12'h700; code_i = 12'h300;
        check("REQ-core_top-01.ext_adc_frame", e == 0, e);
        check("REQ-core_top-06.ext_v_ext_i", e == 0, e);

        // ============ REQ-06: SAR_V = raw XOR 0x7F
        e = 0;
        for (int k = 0; k < 16; k++) begin
            sar_raw = (k == 0) ? 8'h00 : (k == 1) ? 8'h7F : (k == 2) ? 8'h80 : (k == 3) ? 8'hFF : 8'($urandom());
            wait_clk(3 * 250);
            rd(A_SARV, d);
            if (d !== {8'h00, sar_raw ^ 8'h7F}) begin e++; detail($sformatf("REQ-06 SAR_V 0x%04h, raw %h", d, sar_raw)); end
        end
        check("REQ-core_top-06.sar_v_is_raw_xor_7f", e == 0, e);

        // ============ REQ-01: RAW_IN through the pins (values)
        e = 0;
        for (int k = 0; k < 16; k++) begin
            ext_cmp = k[0]; ocp_n = k[1]; hw_kill_n = k[2]; test_mode = k[3];
            wait_clk(6);
            rd(A_RAW, d);
            if (d !== {12'h0, test_mode, hw_kill_n, ocp_n, ext_cmp}) begin
                e++; detail($sformatf("REQ-01 RAW_IN 0x%04h for ui[7,6,4,5] = %b%b%b%b", d, test_mode, hw_kill_n, ocp_n, ext_cmp));
            end
        end
        ext_cmp = 0; test_mode = 0;
        recover();
        check("REQ-core_top-01.raw_in_values", e == 0, e);

        // ============ REQ-08: without the unlock the gates stay 0
        e = 0;
        gz_on = 1;
        e2 = gz_err;
        wr(A_CTRL, 16'h0021);                              // enable without the key
        wait_clk(5 * 250);
        wr(A_LOCK, KEY ^ 16'h0001); wr(A_CTRL, 16'h0021);  // wrong key
        wait_clk(5 * 250);
        wr(A_LOCK, KEY); wr(A_OVP, 16'h0800); wr(A_CTRL, 16'h0021);   // key cancelled
        wait_clk(5 * 250);
        check("REQ-core_top-08.no_gates_without_unlock", gz_err == e2, gz_err - e2);
        gz_on = 0;
        rd(A_CTRL, d);
        check("REQ-core_top-08.ctrl_enable_refused", d[0] === 1'b0, d);

        // ============ REQ-08: duty path end to end, period-start apply
        enable_run(16'h0020);
        begin
            // {P, dtr, dtf, d1 int, d1 frac, d2 int, d2 frac, hold periods}
            typedef struct { int P, dtr, dtf, d1i, d1f, d2i, d2f, hold; } case_t;
            automatic case_t cs [$] = '{
                '{250, 5, 5, 125, 0, 60, 0, 3},  '{250, 5, 5, 0, 0, 125, 0, 3},
                '{250, 5, 5, 1, 0, 125, 0, 3},   '{250, 5, 5, 5, 0, 125, 0, 3},
                '{250, 5, 5, 6, 0, 125, 0, 3},   '{250, 5, 5, 239, 0, 125, 0, 3},
                '{250, 5, 5, 249, 0, 125, 0, 3}, '{250, 5, 5, 250, 0, 125, 0, 2},
                '{250, 5, 5, 125, 0, 0, 0, 3},   '{250, 5, 5, 125, 0, 1, 0, 3},
                '{250, 5, 5, 125, 0, 5, 0, 3},   '{250, 5, 5, 125, 0, 6, 0, 3},
                '{250, 5, 5, 125, 0, 239, 0, 3}, '{250, 5, 5, 125, 0, 249, 0, 3},
                '{250, 5, 5, 125, 0, 250, 0, 2},
                '{100, 3, 7, 50, 0, 30, 0, 4},   '{100, 3, 7, 3, 0, 30, 0, 4},
                '{100, 3, 7, 4, 0, 89, 0, 4},    '{100, 3, 7, 89, 0, 4, 0, 4},
                '{100, 3, 7, 99, 0, 50, 0, 4},   '{100, 3, 7, 50, 0, 99, 0, 4},
                '{1023, 31, 31, 512, 0, 31, 0, 2}, '{1023, 31, 31, 32, 0, 991, 0, 2},
                '{1023, 31, 31, 991, 0, 512, 0, 2},
                '{250, 0, 0, 125, 0, 0, 0, 3},   '{250, 0, 0, 1, 0, 249, 0, 3},
                '{250, 31, 0, 125, 0, 60, 0, 3}, '{250, 0, 31, 125, 0, 60, 0, 3},
                // dither (CTRL.dither_en = 1): 16-period sums
                '{250, 5, 5, 100, 1, 60, 15, 17}, '{250, 5, 5, 100, 8, 60, 7, 17},
                '{250, 5, 5, 100, 15, 60, 3, 17}};
            for (int r = 0; r < 10; r++) begin
                automatic int P = $urandom_range(400, 60);
                cs.push_back('{P, $urandom_range(15, 0), $urandom_range(15, 0),
                               $urandom_range(P - 1, 0), $urandom_range(15, 0),
                               $urandom_range(P - 1, 0), $urandom_range(15, 0), 3});
            end
            foreach (cs[k]) begin
                automatic logic [15:0] vdt = {6'h0, 5'(cs[k].dtf), 5'(cs[k].dtr)};
                automatic bit pchg = cs[k].P != cur.P, pup = cs[k].P > cur.P;
                // A longer period goes in before the duties, a shorter one after them, so no
                // duty is ever >= the period by accident (the watchdog would trip).
                if (pchg && pup) begin
                    wr_placed(A_PER, 16'(cs[k].P));
                    wait_applied();
                end
                if (cs[k].dtr != cur.dtr || cs[k].dtf != cur.dtf) begin
                    wr(A_LOCK, KEY);
                    wr_placed(A_DT, vdt);
                end
                wr_placed(A_DBUCK, {2'b00, 10'(cs[k].d1i), 4'(cs[k].d1f)});
                if (k % 4 == 1) wr_removed(RM[$urandom_range(NRM - 1, 0)], 16'($urandom()));
                wr_placed(A_DBOOST, {2'b00, 10'(cs[k].d2i), 4'(cs[k].d2f)});
                if (k % 4 == 3) wr_ctrl_junk(16'h0021);
                if (pchg && !pup) begin
                    wait_applied();
                    wr_placed(A_PER, 16'(cs[k].P));
                end
                wait_applied();
                wait_periods(cs[k].hold);
            end
        end
        // dither_en = 0: the fraction is ignored
        stop_run();
        wr(A_CTRL, 16'h0000);
        dith = 0;
        wr(A_DBUCK, {2'b00, 10'd100, 4'd9});
        wr(A_DBOOST, {2'b00, 10'd60, 4'd5});
        wr(A_PER, 16'd250);
        wr(A_LOCK, KEY); wr(A_DT, {6'h0, 5'd5, 5'd5});
        enable_run(16'h0000);
        wait_periods(18);
        stop_run();
        wr(A_CTRL, 16'h0000);
        dith = 1;
        enable_run(16'h0020);
        wr_placed(A_DBUCK, {2'b00, 10'd125, 4'h0});
        wr_placed(A_DBOOST, {2'b00, 10'd60, 4'h0});
        wait_applied();
        wait_periods(2);
        check("REQ-core_top-08.leg_rule_every_period", gc_err == 0, gc_err);
        check("REQ-core_top-08.periods_checked", gc_periods >= 250, gc_periods);
        check("REQ-core_top-08.dither_16_period_mean", dsum_err == 0, dsum_err);
        check("REQ-core_top-08.dither_windows_checked", dsum_n >= 6, dsum_n);
        check("REQ-core_top-08.checker_locked_after_enable", lock_fail == 0, lock_fail);
        check("REQ-core_top-08.tight_writes_before_period_start", tight_before >= 5, tight_before);
        check("REQ-core_top-08.tight_writes_after_period_start", tight_after >= 5, tight_after);
        check("core_top.tb_no_write_in_flight_at_period_start", gc_amb == 0, gc_amb);
        e2 = gc_err;   // later gate-checker errors are reported with the test that runs them

        // ============ REQ-13: SAR pins (gates running, DBG_MUX = 1 shows the strobes)
        wr(A_DBG, 16'h0001);
        begin
            automatic int sps [3] = '{125, 30, 200};
            automatic int divs [2] = '{0, 15};
            foreach (sps[i]) foreach (divs[j]) begin
                sm_on = 0;
                wr(A_ADC, {2'b11, 4'(divs[j]), 10'(sps[i])});
                sm_div = divs[j]; sm_sp = sps[i]; sm_P = cur.P; sm_en = 1;
                wait_clk(260);
                sm_on = 1;
                wait_clk(6 * 250);
                sm_on = 0;
            end
            // ch_en[0] = 0 (ch_en[1] = 1): sar_start = 0 and sar_clk stays 1
            wr(A_ADC, {2'b10, 4'd0, 10'd125});
            sm_en = 0;
            wait_clk(60);
            sm_on = 1;
            wait_clk(5 * 250);
            sm_on = 0;
            wr(A_ADC, {2'b11, 4'd0, 10'd125});   // reset value back
            sm_en = 1;
            wait_clk(60);
        end
        check("REQ-core_top-13.sar_start_level", sm_start_err == 0, sm_start_err);
        check("REQ-core_top-13.sar_clk_low_length", sm_len_err == 0, sm_len_err);
        check("REQ-core_top-13.sar_clk_1clk_after_strobe", sm_pos_err == 0, sm_pos_err);
        check("REQ-core_top-13.one_pulse_per_period", sm_cnt_err == 0, sm_cnt_err);
        check("REQ-core_top-13.strobe_at_sample_point", sm_sp_err == 0, sm_sp_err);
        check("REQ-core_top-13.sar_clk_idle_when_ch_en0_0", sm_idle_err == 0, sm_idle_err);
        check("REQ-core_top-13.pulses_seen", sm_pulses >= 30 && sm_pe >= 40, sm_pulses);
        check("REQ-core_top-13.gates_during_test", gc_err == e2, gc_err - e2);

        // ============ REQ-01: debug groups (gates running)
        begin
            automatic int g_err [16];
            automatic logic [6:0] pdbg;
            automatic logic [7:0] puo;
            automatic logic psc, pst;
            automatic int pe_n, st_n2, sv_n, ev_n;
            foreach (g_err[i]) g_err[i] = 0;
            for (int g = 0; g < 16; g++) begin
                wr(A_DBG, 16'(g));
                wait_clk(4);
                pe_n = 0; st_n2 = 0; sv_n = 0; ev_n = 0;
                @(negedge clk);
                puo = uo_a; psc = sar_clk_a; pst = sar_start_a;
                for (int n = 0; n < 3 * 250; n++) begin
                    @(negedge clk);
                    case (g)
                        0: if (dbg !== 7'h00) g_err[g]++;
                        1: begin
                            if (dbg[3:0] !== puo[4:1] || dbg[6] !== puo[7]) g_err[g]++;
                            pe_n += dbg[4]; st_n2 += dbg[5];
                        end
                        2: begin
                            if (dbg[0] !== psc || dbg[2] !== puo[6] || dbg[4] !== puo[5]
                                || dbg[5] !== 1'b1 || dbg[6] !== pst) g_err[g]++;
                            sv_n += dbg[1]; ev_n += dbg[3];
                        end
                        3: if (dbg[0] !== 1'b1 || dbg[1] !== 1'b1 || dbg[2] !== 1'b1 || dbg[3] !== 1'b1
                               || dbg[4] !== 1'b0 || dbg[6:5] !== 2'b00) g_err[g]++;
                        4: if (dbg !== 7'h00) g_err[g]++;
                        5: if (dbg !== 7'((sar_raw ^ 8'h7F) >> 1)) g_err[g]++;
                        6: if (dbg !== code_v[11:5]) g_err[g]++;
                        7: if (dbg !== code_i[11:5]) g_err[g]++;
                        default: if (dbg !== 7'h00) g_err[g]++;
                    endcase
                    puo = uo_a; psc = sar_clk_a; pst = sar_start_a;
                end
                if (g == 1 && (pe_n != 3 || st_n2 != 3)) begin
                    g_err[g]++; detail($sformatf("REQ-01 group 1: %0d period_end, %0d strobes in 3 periods", pe_n, st_n2));
                end
                if (g == 2 && (sv_n != 3 || ev_n != 3)) begin
                    g_err[g]++; detail($sformatf("REQ-01 group 2: %0d sar_valid, %0d ext_valid in 3 periods", sv_n, ev_n));
                end
                if (g_err[g] != 0) detail($sformatf("REQ-01 debug group %0d: %0d errors", g, g_err[g]));
            end
            for (int g = 0; g < 8; g++) check($sformatf("REQ-core_top-01.debug_group_%0d", g), g_err[g] == 0, g_err[g]);
            e = 0;
            for (int g = 8; g < 16; g++) e += g_err[g];
            check("REQ-core_top-01.debug_sel_8_to_15_zero", e == 0, e);
        end
        // group 5/6/7 with other values; group 3 dither_en
        begin
            automatic int e5 = 0;
            for (int k = 0; k < 6; k++) begin
                sar_raw = 8'($urandom()); code_v = 12'($urandom()) & 12'h7FF; code_i = 12'($urandom()) & 12'h7FF;
                wait_clk(3 * 250);
                wr(A_DBG, 16'h0005); wait_clk(3); if (dbg !== 7'((sar_raw ^ 8'h7F) >> 1)) e5++;
                wr(A_DBG, 16'h0006); wait_clk(3); if (dbg !== code_v[11:5]) e5++;
                wr(A_DBG, 16'h0007); wait_clk(3); if (dbg !== code_i[11:5]) e5++;
            end
            code_v = 12'h700; code_i = 12'h300;
            check("REQ-core_top-01.debug_groups_5_6_7_values", e5 == 0, e5);
        end
        // synchronized pins on groups 3 and 4: latency <= 3 clk + 1 clk (dbg_mux register)
        begin
            automatic int lat_err = 0, maxlat = 0;
            for (int k = 0; k < 16; k++) begin
                automatic int g = (k % 4 < 2) ? 3 : 4;
                automatic int b;
                automatic logic v;
                stop_run();
                wr(A_DBG, 16'(g));
                wait_clk(4);
                case (k % 4)
                    0: begin b = 0; v = 0; end   // ocp_n -> group 3 bit 0
                    1: begin b = 1; v = 0; end   // hw_kill_n -> group 3 bit 1
                    2: begin b = 5; v = 1; end   // test_mode -> group 4 bit 5
                    default: begin b = 6; v = 1; end   // ext_cmp -> group 4 bit 6
                endcase
                @(negedge clk); #($urandom_range(9, 1) * 1ns);
                case (k % 4)
                    0: ocp_n = v; 1: hw_kill_n = v; 2: test_mode = v; default: ext_cmp = v;
                endcase
                begin
                    automatic int n = 0;
                    while (dbg[b] !== v && n < 10) begin @(posedge clk); #1; n++; end
                    if (n > 4) begin lat_err++; detail($sformatf("REQ-01 pin to debug group %0d bit %0d: %0d clk", g, b, n)); end
                    if (n > maxlat) maxlat = n;
                end
                #2;
                ocp_n = 1; hw_kill_n = 1; test_mode = 0; ext_cmp = 0;
                wait_clk(6);
                recover();
                enable_run(16'h0020);
            end
            check("REQ-core_top-01.raw_pins_sync_latency", lat_err == 0, maxlat);
        end

        // ============ REQ-05: fault matrix (DBG_MUX = 4 shows the fault flags)
        begin
            automatic int st_err = 0, fn_err = 0, en_err = 0, dbg_err = 0, clr_err = 0, gz0;
            automatic string src [6] = '{"kill", "pin_ocp", "wdog", "dig_ocp", "ovp", "uvp"};
            automatic int bitn [6] = '{4, 0, 3, 0, 1, 2};
            wr(A_DBG, 16'h0004);
            foreach (src[s]) begin
                automatic int guard = 0;
                if (s == 5) begin wr(A_UVP, 16'h0400); end
                enable_run(16'h0020);
                wait_periods(2);
                gc_on = 0;                              // the trip ends the leg rule
                // inject
                case (s)
                    0: begin #($urandom_range(15, 1) * 1ns); hw_kill_n = 0; wait_clk(10); end
                    1: begin #($urandom_range(15, 1) * 1ns); ocp_n = 0; wait_clk(10); end
                    2: begin wr(A_LOCK, KEY); wr(A_WDOG, 16'd50); end
                    3: begin next_frame_end(c0); code_i = 12'hA00; end
                    4: begin next_frame_end(c0); code_v = 12'hA00; end
                    default: begin next_frame_end(c0); code_v = 12'h100; end
                endcase
                while (fault_n !== 1'b0 && guard < 3000) begin wait_clk(1); guard++; end
                gc_on = 0;
                if (fault_n !== 1'b0) begin fn_err++; detail($sformatf("REQ-05 %s: fault_n not low", src[s])); end
                gz_on = 1; gz0 = gz_err;
                wait_clk(3 * 250);
                if (gz_err != gz0) detail($sformatf("REQ-05 %s: gates not held low", src[s]));
                rd_status(d);
                if (d[bitn[s]] !== 1'b1) begin st_err++; detail($sformatf("REQ-05 %s: STATUS 0x%04h", src[s], d)); end
                if (dbg[4:0] !== d[4:0]) begin dbg_err++; detail($sformatf("REQ-01 group 4 %b vs STATUS %b", dbg[4:0], d[4:0])); end
                rd(A_CTRL, d);
                if (d[0] !== 1'b0) begin en_err++; detail($sformatf("REQ-05 %s: CTRL.enable still 1", src[s])); end
                if (fault_n !== 1'b0) fn_err++;
                // causes gone, W1C: STATUS clears and fault_n returns high; gates stay low (disabled)
                if (s == 5) wr(A_UVP, 16'h0000);
                recover();
                wait_clk(4);
                if (fault_n !== 1'b1) begin clr_err++; detail($sformatf("REQ-05 %s: fault_n low after clear", src[s])); end
                wait_clk(2 * 250);
                if (gz_err != gz0) begin st_err++; detail($sformatf("REQ-05 %s: gates not held low", src[s])); end
                gz_on = 0;
            end
            check("REQ-core_top-05.status_bit_set_gates_off", st_err == 0, st_err);
            check("REQ-core_top-05.fault_n_low", fn_err == 0, fn_err);
            check("REQ-core_top-05.enable_cleared", en_err == 0, en_err);
            check("REQ-core_top-05.clear_after_cause_gone", clr_err == 0 && rec_err == 0, clr_err + rec_err);
            check("REQ-core_top-01.debug_group_4_faults", dbg_err == 0, dbg_err);
        end
        // pin OCP + digital OCP share STATUS.fault_ocp; one W1C clears both once both causes are gone
        begin
            automatic int pe = 0;
            // (a) both set, both persist: W1C leaves 1; pin gone, digital persists: still 1
            next_frame_end(c0); code_i = 12'hA00; ocp_n = 0;
            repeat (3) next_frame_end(c0);
            rd_status(d); if (d[0] !== 1'b1) pe++;
            wr(A_STATUS, 16'h0001); rd_status(d); if (d[0] !== 1'b1) begin pe++; detail("REQ-05 OCP cleared while both causes persist"); end
            ocp_n = 1; wait_clk(6);
            wr(A_STATUS, 16'h0001); rd_status(d); if (d[0] !== 1'b1) begin pe++; detail("REQ-05 OCP cleared while digital OCP persists"); end
            if (fault_n !== 1'b0) pe++;
            next_frame_end(c0); code_i = 12'h300; repeat (3) next_frame_end(c0);
            wr(A_STATUS, 16'h0001); rd_status(d); if (d[0] !== 1'b0) begin pe++; detail("REQ-05 OCP not cleared after both causes gone"); end
            // (b) both set, digital gone, pin persists: still 1; pin gone: cleared
            next_frame_end(c0); code_i = 12'hA00; ocp_n = 0;
            repeat (3) next_frame_end(c0);
            code_i = 12'h300; repeat (3) next_frame_end(c0);
            wr(A_STATUS, 16'h0001); rd_status(d); if (d[0] !== 1'b1) begin pe++; detail("REQ-05 OCP cleared while the pin OCP persists"); end
            ocp_n = 1; wait_clk(6);
            wr(A_STATUS, 16'h0001); rd_status(d); if (d[0] !== 1'b0) begin pe++; detail("REQ-05 OCP not cleared after the pin returned"); end
            // (c) both set, both causes gone, then exactly one W1C clears both
            next_frame_end(c0); code_i = 12'hA00; ocp_n = 0;
            repeat (3) next_frame_end(c0);
            ocp_n = 1; code_i = 12'h300; repeat (3) next_frame_end(c0);
            rd_status(d); if (d[0] !== 1'b1) begin pe++; detail("REQ-05 OCP flag gone before the W1C"); end
            wr(A_STATUS, 16'h0001); rd_status(d);
            if (d[0] !== 1'b0) begin pe++; detail("REQ-05 one W1C did not clear both OCP sources"); end
            wait_clk(4);
            if (fault_n !== 1'b1) begin pe++; detail("REQ-05 fault_n low after the OCP clear"); end
            check("REQ-core_top-05.ocp_pin_and_digital_share_bit0", pe == 0, pe);
        end

        // ============ REQ-11: digital OCP on EXT_I and OVP on EXT_V with the duty path running
        begin
            automatic int lim_err = 0, early = 0, st_e = 0, en_e = 0, one = 0, dbg3 = 0;
            automatic longint maxd = 0;
            for (int s = 0; s < 6; s++) begin
                automatic bit ovp = s % 2;
                automatic longint r2, tf;
                automatic int guard = 0;
                wr(A_DBG, 16'h0003);
                enable_run(16'h0020);
                wait_periods(2);
                // one over-limit pair alone: no trip
                next_frame_end(c0);
                if (ovp) code_v = 12'h900; else code_i = 12'h900;
                next_frame_end(c0);
                code_v = 12'h700; code_i = 12'h300;
                repeat (3) next_frame_end(c0);
                if (fault_n !== 1'b1) begin one++; detail("REQ-11 single over-limit pair tripped"); end
                // two consecutive pairs
                gc_on = 0;                              // the trip ends the leg rule
                if (ovp) code_v = 12'h801 + 12'($urandom_range(2046, 0)); else code_i = 12'h801 + 12'($urandom_range(2046, 0));
                next_frame_end(c0);                     // pair 1 ends
                if (fault_n !== 1'b1) begin early++; detail("REQ-11 trip before the 2nd pair"); end
                next_frame_end(r2);                     // pair 2 ends
                if (fault_n !== 1'b1) begin early++; detail("REQ-11 trip before the 2nd pair was in"); end
                tf = -1;
                while (guard < 4 * cur.P) begin
                    @(negedge clk);
                    if (fault_n === 1'b0 && gates === 4'h0 && tf < 0) tf = cyc;
                    guard++;
                end
                @(posedge clk); #3;
                if (tf < 0 || tf - r2 > 3 * cur.P) begin
                    lim_err++; detail($sformatf("REQ-11 %s: trip %0d clk after the 2nd pair (limit %0d)", ovp ? "OVP" : "OCP", tf - r2, 3 * cur.P));
                end
                if (tf >= 0 && tf - r2 > maxd) maxd = tf - r2;
                gc_on = 0;
                gz_on = 1;
                if (dbg[4] !== 1'b1) begin dbg3++; detail("REQ-01 group 3 fault_out not 1 after the trip"); end
                rd_status(d);
                if (d[ovp ? 1 : 0] !== 1'b1) begin st_e++; detail($sformatf("REQ-11 STATUS 0x%04h", d)); end
                rd(A_CTRL, d);
                if (d[0] !== 1'b0) en_e++;
                recover();
                if (dbg[4] !== 1'b0) begin dbg3++; detail("REQ-01 group 3 fault_out still 1 after the clear"); end
                gz_on = 0;
            end
            check("REQ-core_top-11.trip_within_3_periods", lim_err == 0, maxd);
            check("REQ-core_top-11.no_trip_before_2nd_pair", early == 0, early);
            check("REQ-core_top-11.status_set", st_e == 0, st_e);
            check("REQ-core_top-11.enable_cleared", en_e == 0, en_e);
            check("REQ-core_top-11.single_pair_no_trip", one == 0, one);
            check("REQ-core_top-01.debug_group_3_fault_out", dbg3 == 0, dbg3);
        end

        // ============ REQ-14: UVP arming
        begin
            automatic int u_dis = 0, u_en = 0, u_zero = 0, u_one = 0;
            // disabled: EXT_V below UVP_LIM sets nothing
            stop_run();
            wr(A_CTRL, 16'h0020);
            wr(A_UVP, 16'h0400);
            next_frame_end(c0); code_v = 12'h100;
            repeat (8) next_frame_end(c0);
            rd_status(d); if (d[2] !== 1'b0) begin u_dis++; detail("REQ-14 fault_uvp set while disabled"); end
            code_v = 12'h700; repeat (2) next_frame_end(c0);
            // enabled, one pair below: nothing; two pairs: fault_uvp
            enable_run(16'h0020);
            next_frame_end(c0); code_v = 12'h100;
            next_frame_end(c0); code_v = 12'h700;
            repeat (3) next_frame_end(c0);
            rd_status(d); if (d[2] !== 1'b0 || fault_n !== 1'b1) begin u_one++; detail("REQ-14 one pair tripped UVP"); end
            gc_on = 0;                                  // the trip ends the leg rule
            next_frame_end(c0);
            code_v = 12'h100;
            next_frame_end(c0); next_frame_end(c1);
            begin
                automatic int guard = 0;
                while (fault_n !== 1'b0 && guard < 3 * cur.P + 10) begin wait_clk(1); guard++; end
                if (fault_n !== 1'b0) begin u_en++; detail("REQ-14 UVP did not trip while enabled"); end
            end
            gc_on = 0;
            rd_status(d); if (d[2] !== 1'b1) begin u_en++; detail($sformatf("REQ-14 STATUS 0x%04h", d)); end
            code_v = 12'h700;
            recover();
            // UVP_LIM = 0 (reset value): never trips, even at EXT_V = 0
            wr(A_UVP, 16'h0000);
            enable_run(16'h0020);
            next_frame_end(c0); code_v = 12'h000;
            repeat (10) next_frame_end(c0);
            rd_status(d); if (d[2] !== 1'b0 || fault_n !== 1'b1) begin u_zero++; detail("REQ-14 UVP_LIM 0 tripped"); end
            code_v = 12'h700;
            repeat (2) next_frame_end(c0);
            check("REQ-core_top-14.no_uvp_while_disabled", u_dis == 0, u_dis);
            check("REQ-core_top-14.one_pair_no_trip", u_one == 0, u_one);
            check("REQ-core_top-14.uvp_trips_when_enabled", u_en == 0, u_en);
            check("REQ-core_top-14.uvp_lim_0_never_trips", u_zero == 0, u_zero);
        end

        // ============ REQ-04: gates low combinationally on ena / rst_n / hw_kill_n / ocp_n
        begin
            automatic int imm = 0, held = 0, nst = 0;
            for (int t = 0; t < 16; t++) begin
                automatic int sig = t % 4;          // 0 ena, 1 rst_n, 2 hw_kill_n, 3 ocp_n
                automatic bit stopped = (t / 4) % 2;
                automatic int guard = 0;
                enable_run(16'h0020);
                wait_periods(1);
                // wait until a gate is high (Q1 for even t, Q3/Q4 otherwise)
                while (!((t % 2) ? (gates[2] === 1'b1 || gates[3] === 1'b1) : (gates[0] === 1'b1)) && guard < 600) begin
                    @(negedge clk); guard++;
                end
                gc_on = 0;
                if (stopped) begin
                    clk_run = 0;
                    wait (clk === 1'b0);
                    #5;
                    nst++;
                end else #($urandom_range(15, 2) * 1ns);
                if (gates === 4'h0) detail("REQ-04 bench: no gate high at the drop");
                case (sig)
                    0: ena = 0; 1: rst_n = 0; 2: hw_kill_n = 0; default: ocp_n = 0;
                endcase
                #1ps;
                if (uo_a[4:1] !== 4'h0 || uo_b[4:1] !== 4'h0) begin
                    imm++; detail($sformatf("REQ-04 signal %0d (clock %s): gates %b right after the drop", sig, stopped ? "stopped" : "running", uo_a[4:1]));
                end
                #200;
                if (uo_a[4:1] !== 4'h0) held++;
                if (stopped) begin
                    // restore the signal while the clock is still stopped, then restart it
                    ena = 1; hw_kill_n = 1; ocp_n = 1;
                    if (sig == 1) begin #3; rst_n = 1; end
                    #7;
                    clk_run = 1;
                    @(posedge clk); #3;
                end else begin
                    wait_clk(5);
                    ena = 1; hw_kill_n = 1; ocp_n = 1;
                    if (sig == 1) rst_n = 1;
                    wait_clk(2);
                end
                if (sig == 1) begin
                    reset_cur(); m_en = 0; m_unl = 0;
                    wait_clk(3);
                    configure();
                end
                recover();
            end
            check("REQ-core_top-04.gates_low_at_once", imm == 0, imm);
            check("REQ-core_top-04.gates_held_low", held == 0, held);
            check("REQ-core_top-04.stopped_clock_trials", nst == 8, nst);
        end

        // ============ REQ-12: removed registers read 0; CTRL removed bits read 0
        begin
            automatic int rd_err = 0;
            for (int r = 0; r < 3; r++) begin
                foreach (RM[j]) begin
                    wr_removed(RM[j], (r == 0) ? 16'hFFFF : 16'($urandom()));
                    rd(RM[j], d);
                    if (d !== 16'h0000) begin rd_err++; detail($sformatf("REQ-12 0x%02h read 0x%04h", RM[j], d)); end
                end
                wr_ctrl_junk(16'h0020);
                rd(A_CTRL, d);
                if ((d & CTRL_RM) !== 16'h0000) begin rd_err++; detail($sformatf("REQ-12 CTRL read 0x%04h", d)); end
            end
            // and while running
            enable_run(16'h0020);
            for (int r = 0; r < 10; r++) begin
                wr_removed(RM[$urandom_range(NRM - 1, 0)], 16'($urandom()));
                wr_ctrl_junk(16'h0021);
            end
            wait_periods(3);
            stop_run();
            check("REQ-core_top-12.removed_read_0", rd_err == 0, rd_err);
        end

        // ============ whole-run results
        wait_clk(20);
        check("REQ-core_top-02.uio_oe_always_ff", oe_viol == 0, oe_viol);
        check("REQ-core_top-02.samples", oe_n > 100000, oe_n);
        check("REQ-core_top-04.no_gate_while_off_any_time", comb_viol == 0, comb_viol);
        check("REQ-core_top-04.off_samples", off_n > 100, off_n);
        check("REQ-core_top-04.no_leg_overlap", ovl_viol == 0, ovl_viol);
        check("REQ-core_top-06.status_bits_15_5_zero", st_hi == 0 && st_n > 20, st_hi);
        check("REQ-core_top-12.pins_equal_without_removed_writes", ndiff == 0, ndiff);
        check("REQ-core_top-12.compare_samples", cmp_n > 100000, cmp_n);
        check("REQ-core_top-13.sar_ch_always_0", sarch_viol == 0, sarch_viol);
        check("REQ-core_top-08.leg_rule_whole_run", gc_err == 0, gc_err);
        check("REQ-core_top-05.gates_held_low_after_faults", gz_err == 0, gz_err);
        check("core_top.recover_status_clear", rec_err == 0, rec_err);
        $display("tb: ext ADC frames A=%0d B=%0d, SAR conversions A=%0d B=%0d, gate periods %0d",
                 adc_a.frames, adc_b.frames, sar_a.convs, sar_b.convs, gc_periods);
        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
