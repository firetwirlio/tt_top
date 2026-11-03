// spi_slave contract testbench (docs/ai/contract-drafts/spi_slave.md, REQ-spi_slave-01..09).
// Written from the contract only; the DUT is a black box. Prints one
// "@@CHECK REQ-spi_slave-NN.<name> PASS|FAIL value=<n>" line per check (value = error count
// unless stated) and "tb: ..." detail lines for the first failures.
//
// Answers to the draft's open questions used here (proposed answers in the contract):
//   Q1 bit 23 = 1 is a read.  Q2 SCLK at clk/4 and clk/5, random phase to clk.
//   Q3 a read strobe at edge 8 of a frame that is later cut short is allowed.
//
// The host side is SPI mode 0, MSB first: CS_N falls with bit 23 on MOSI, half an SCLK period
// later the first rising edge; MOSI changes on falling edges; the host samples MISO at the
// instant of each rising edge (zero setup), as a mode-0 master does. All host-side edges are
// placed at a random sub-clk phase (never on a clk edge) so sync latency varies frame to frame.
//
// Regfile model: rd_data is driven with mem[addr] for exactly the one clk after an rd_en clk
// and is X otherwise ("rd_data is sampled on the next clk"); wr_en writes mem[addr].
//
// REQ-spi_slave-01 (2-FF synchronizers) is a structural property; a black-box bench can only
// check it behaviourally: (a) wr_en never appears earlier than 2 clk edges after the 24th
// rising SCLK edge (one sync FF or none could respond after 1), measured over many random
// phases; (b) write and read frames decode at every host phase to clk (1..19 ns, 1 ns steps)
// at clk/4 and clk/5. A structural check (lint / netlist) is still needed for the full
// requirement; this bench cannot see the flip-flops.
`timescale 1ns / 1ps

module tb_spi_slave;
    localparam real TCLK = 20.0;          // 50 MHz; posedges at 10 + 20k ns
    localparam int  MISO_GRACE = 4;       // clk after CS_N rises before MISO must be low (REQ-07)

    logic clk = 0;
    always #(TCLK / 2) clk = ~clk;

    logic        rst_n = 0;
    logic        sclk_raw = 0, cs_n_raw = 1, mosi_raw = 0;
    logic        miso, wr_en, rd_en;
    logic [6:0]  addr;
    logic [15:0] wr_data, rd_data;

    spi_slave dut (
        .clk(clk), .rst_n(rst_n), .sclk_raw(sclk_raw), .cs_n_raw(cs_n_raw), .mosi_raw(mosi_raw),
        .miso(miso), .wr_en(wr_en), .rd_en(rd_en), .addr(addr), .wr_data(wr_data),
        .rd_data(rd_data));

    // ---------------------------------------------------------------- reporting
    int fails = 0, ndetail = 0;
    task automatic check(string name, bit ok, longint value);
        $display("@@CHECK %s %s value=%0d", name, ok ? "PASS" : "FAIL", value);
        if (!ok) fails++;
    endtask

    // ---------------------------------------------------------------- clk counter
    longint clk_cnt = 0;                  // posedges so far
    always @(posedge clk) clk_cnt <= clk_cnt + 1;

    // ---------------------------------------------------------------- regfile model
    logic [15:0] mem [128];               // driven by the DUT's strobes
    logic [15:0] shadow [128];            // what mem should hold (updated by the TB per frame)
    // rd_data changes 1 ns after the clk edge (clock-to-q), so the DUT's sampling edge at the
    // end of the valid clk never races the update in mixed-language delta order.
    always @(posedge clk) begin
        rd_data <= #1 (rd_en === 1'b1) ? mem[addr] : 16'hxxxx;
        if (wr_en === 1'b1) mem[addr] <= wr_data;
    end

    // ---------------------------------------------------------------- strobe monitor
    typedef struct {
        bit         wr;
        logic [6:0] a;
        logic [15:0] d;
        longint     cnt;                  // clk_cnt of the posedge that produced it
    } ev_t;
    ev_t evq [$];
    int rst_strobes = 0, x_strobes = 0;
    always @(negedge clk) begin
        ev_t e;
        if (rst_n !== 1'b1) begin
            if (wr_en !== 1'b0 || rd_en !== 1'b0) rst_strobes++;
        end else begin
            e.a = addr; e.d = wr_data; e.cnt = clk_cnt;
            if (wr_en === 1'b1) begin e.wr = 1; evq.push_back(e); end
            else if (wr_en !== 1'b0) x_strobes++;
            if (rd_en === 1'b1) begin e.wr = 0; evq.push_back(e); end
            else if (rd_en !== 1'b0) x_strobes++;
        end
    end

    // ---------------------------------------------------------------- MISO idle monitor (REQ-07)
    int cs_hi_clks = 0, miso_viol = 0;
    always @(posedge clk) cs_hi_clks <= (cs_n_raw === 1'b1) ? cs_hi_clks + 1 : 0;
    always @(negedge clk)
        if (cs_n_raw === 1'b1 && cs_hi_clks >= MISO_GRACE && miso !== 1'b0) begin
            miso_viol++;
            if (ndetail++ < 40) $display("tb: REQ-07 MISO=%b with CS_N high for %0d clk at %0t", miso, cs_hi_clks, $time);
        end

    // ---------------------------------------------------------------- host frame driver
    typedef struct {
        longint cnt8, cnt24, cnt_csr;     // clk_cnt at rising edge 8, 24 and at CS_N rise
        logic [15:0] miso_bits;           // MISO sampled at rising edges 9..24 (edge 9 -> bit 15)
        int nmiso;
    } finfo_t;

    int force_phase = -1;                 // > 0: fixed host phase (ns after a posedge)

    // One CS_N-low frame with `nedges` rising SCLK edges at clk/div, then CS_N rises
    // hold_clk clk after the half period that follows the last falling edge.
    task automatic frame(input logic [23:0] w, input int nedges, input int div, input int hold_clk,
                         output finfo_t fi);
        realtime h = div * TCLK / 2.0;
        fi.cnt8 = -1; fi.cnt24 = -1; fi.nmiso = 0; fi.miso_bits = 'x;
        @(posedge clk);
        // phase to the clk: never on a clk edge (posedges at 10 mod 20 ns, h is a multiple of 10)
        if (force_phase > 0) #(force_phase);
        else #(10.0 * $urandom_range(1, 0) + $urandom_range(9, 1));
        cs_n_raw = 0;
        mosi_raw = w[23];
        #(h);
        for (int k = 1; k <= nedges; k++) begin
            if (k >= 9 && k <= 24) begin
                fi.miso_bits[24 - k] = miso;
                fi.nmiso++;
            end
            sclk_raw = 1;
            if (k == 8) fi.cnt8 = clk_cnt;
            if (k == 24) fi.cnt24 = clk_cnt;
            #(h);
            sclk_raw = 0;
            mosi_raw = (k < 24) ? w[23 - k] : 1'($urandom_range(1, 0));
            #(h);
        end
        #(hold_clk * TCLK);
        cs_n_raw = 1;
        fi.cnt_csr = clk_cnt;
        mosi_raw = 1'($urandom_range(1, 0));
    endtask

    ev_t fev [$];                         // events harvested for the last frame(s)
    task automatic harvest();
        fev = evq;
        evq.delete();
    endtask

    function automatic logic [23:0] wframe(logic [6:0] a, logic [15:0] d);
        return {1'b0, a, d};
    endfunction
    function automatic logic [23:0] rframe(logic [6:0] a);
        return {1'b1, a, 16'($urandom())};
    endfunction

    // Full write frame result: errors in strobe count / addr / data / timing. lat = clk edges
    // from the 24th rising SCLK edge to the strobe.
    longint lat_min = 1000, lat_max = -1;
    // Counts of write / read strobes in fev, and the first of each kind (wr_i / rd_i = -1: none).
    int nw, nr, wr_i, rd_i;
    function automatic void count_events();
        nw = 0; nr = 0; wr_i = -1; rd_i = -1;
        for (int i = 0; i < fev.size(); i++) begin
            if (fev[i].wr) begin
                nw++;
                if (wr_i < 0) wr_i = i;
            end else begin
                nr++;
                if (rd_i < 0) rd_i = i;
            end
        end
    endfunction

    function automatic int eval_write(finfo_t fi, logic [6:0] a, logic [15:0] d, string tag);
        int err = 0;
        longint lat = -1;
        ev_t ev;
        count_events();
        if (nw != 1 || nr != 0) err++;
        if (wr_i >= 0) begin
            ev = fev[wr_i];
            lat = ev.cnt - fi.cnt24;
            if (ev.a !== a || ev.d !== d) err++;
            if (lat < 1 || lat > 6) err++;
            if (ev.cnt > fi.cnt_csr) err++;              // must be before CS_N rises
            if (lat < lat_min) lat_min = lat;
            if (lat > lat_max) lat_max = lat;
        end
        if (err != 0 && ndetail++ < 40)
            $display("tb: %s write a=%h d=%h: %0d wr_en, %0d rd_en, first wr a=%h d=%h lat=%0d clk (CS_N rise at +%0d)",
                     tag, a, d, nw, nr, ev.a, ev.d, lat, fi.cnt_csr - fi.cnt24);
        return err;
    endfunction

    // Full read frame: strobe errors (count, addr, timing) and MISO bit errors.
    int r_err, r_bits;
    function automatic void eval_read(finfo_t fi, logic [6:0] a, logic [15:0] exp, string tag);
        ev_t ev;
        longint after8 = -1;
        r_err = 0; r_bits = 0;
        count_events();
        if (nr != 1 || nw != 0) r_err++;
        if (rd_i >= 0) begin
            ev = fev[rd_i];
            after8 = ev.cnt - fi.cnt8;
            if (ev.a !== a) r_err++;
            if (after8 < 1) r_err++;                    // after the 8th rising edge
        end
        if (fi.nmiso != 16) r_bits += 16;
        for (int b = 0; b < 16; b++) if (fi.miso_bits[b] !== exp[b]) r_bits++;
        if ((r_err + r_bits) != 0 && ndetail++ < 40)
            $display("tb: %s read a=%h: %0d rd_en (first %0d clk after edge 8, a=%h), %0d wr_en, MISO=%h exp %h",
                     tag, a, nr, after8, ev.a, nw, fi.miso_bits, exp);
    endfunction

    // Write then check, at clk/div. Updates shadow.
    task automatic do_write(input logic [6:0] a, input logic [15:0] d, input int div, input int hold,
                            input int gap, input string tag, inout int err);
        finfo_t fi;
        frame(wframe(a, d), 24, div, hold, fi);
        shadow[a] = d;
        #(gap * TCLK);
        harvest();
        err += eval_write(fi, a, d, tag);
    endtask

    task automatic do_read(input logic [6:0] a, input int div, input int hold, input int gap,
                           input string tag, inout int err, inout int bits);
        finfo_t fi;
        frame(rframe(a), 24, div, hold, fi);
        #(gap * TCLK);
        harvest();
        eval_read(fi, a, shadow[a], tag);
        err += r_err;
        bits += r_bits;
    endtask

    // ---------------------------------------------------------------- watchdog
    initial begin
        #(50ms);
        $display("@@CHECK spi_slave.tb_watchdog FAIL value=0 simulation did not finish");
        $finish;
    end

    // ---------------------------------------------------------------- tests
    initial begin
        int e, e2, b, v0;
        finfo_t fi;
        logic [6:0] a;
        logic [15:0] d;

        process::self().srandom(20261103);
        for (int i = 0; i < 128; i++) begin
            mem[i] = 16'($urandom());
            shadow[i] = mem[i];
        end
        mem[7'h55] = 16'hFFFF; shadow[7'h55] = 16'hFFFF;    // MISO high to the last bit
        mem[7'h2A] = 16'h0000; shadow[7'h2A] = 16'h0000;

        // ============ REQ-spi_slave-09: frames while in reset issue no strobe
        rst_n = 0;
        repeat (5) @(posedge clk);
        frame(wframe(7'h12, 16'h3456), 24, 4, 4, fi);
        #(6 * TCLK);
        frame(rframe(7'h12), 24, 5, 4, fi);
        #(6 * TCLK);
        @(negedge clk) rst_n = 1;
        repeat (4) @(posedge clk);
        harvest();
        e = fev.size();                    // nothing may appear after release from a reset frame
        e2 = 0; b = 0;
        do_write(7'h12, 16'hBEEF, 4, 6, 6, "REQ-09 first after POR", e2);
        do_read(7'h12, 4, 2, 6, "REQ-09 first after POR", e2, b);

        // ============ REQ-spi_slave-02 / -01: write frames at clk/4 and clk/5
        begin
            int div [2] = '{4, 5};
            foreach (div[k]) begin
                int err = 0;
                for (int i = 0; i < 100; i++) begin
                    a = 7'($urandom()); d = 16'($urandom());
                    do_write(a, d, div[k], 6, 6, $sformatf("REQ-02 clk/%0d", div[k]), err);
                end
                check($sformatf("REQ-spi_slave-02.writes_div%0d", div[k]), err == 0, err);
            end
        end

        // ============ REQ-spi_slave-03: read frames, rd_en after edge 8, MISO MSB first
        begin
            int div [3] = '{4, 5, 16};      // clk/16 is extra margin, to separate timing from logic
            foreach (div[k]) begin
                int err = 0, bits = 0;
                for (int i = 0; i < 64; i++) begin
                    a = (i == 0) ? 7'h55 : (i == 1) ? 7'h2A : 7'($urandom());
                    do_read(a, div[k], 2, 6, $sformatf("REQ-03 clk/%0d", div[k]), err, bits);
                end
                check($sformatf("REQ-spi_slave-03.rd_en_div%0d", div[k]), err == 0, err);
                check($sformatf("REQ-spi_slave-03.miso_div%0d", div[k]), bits == 0, bits);
            end
        end

        // ============ REQ-spi_slave-01: every host phase to clk decodes (write + read, clk/4, clk/5)
        begin
            int div [2] = '{4, 5};
            int err = 0, bits = 0;
            foreach (div[k])
                for (int ph = 1; ph < 20; ph++) begin
                    if (ph == 10) continue;
                    force_phase = ph;
                    do_write(7'($urandom()), 16'($urandom()), div[k], 6, 6, $sformatf("REQ-01 phase %0d clk/%0d", ph, div[k]), err);
                    do_read(7'($urandom()), div[k], 2, 6, $sformatf("REQ-01 phase %0d clk/%0d", ph, div[k]), err, bits);
                end
            force_phase = -1;
            check("REQ-spi_slave-01.phase_sweep_writes", err == 0, err);
            check("REQ-spi_slave-01.phase_sweep_reads", bits == 0, bits);
        end

        // ============ REQ-spi_slave-04 / -06: frames cut short, then a full frame
        begin
            int div [2] = '{4, 5};
            int short_wr = 0, next_err = 0, bits = 0;
            foreach (div[k])
                for (int n = 0; n < 24; n++) begin
                    logic [23:0] w = 24'($urandom());
                    frame(w, n, div[k], 2, fi);           // read or write, cut after n edges
                    #(4 * TCLK);                          // minimum CS_N-high gap
                    harvest();
                    count_events();
                    short_wr += nw;
                    if (n % 2 == 0)
                        do_write(7'($urandom()), 16'($urandom()), div[k], 6, 6, "REQ-06 after abort", next_err);
                    else
                        do_read(7'($urandom()), div[k], 2, 6, "REQ-06 after abort", next_err, bits);
                end
            check("REQ-spi_slave-04.short_frames_no_write", short_wr == 0, short_wr);
            check("REQ-spi_slave-06.next_frame_decodes", next_err + bits == 0, next_err + bits);
        end

        // ============ REQ-spi_slave-05: more than 24 edges writes once, on the 24th
        begin
            int div [2] = '{4, 5};
            int err = 0;
            foreach (div[k])
                for (int i = 0; i < 16; i++) begin
                    a = 7'($urandom()); d = 16'($urandom());
                    frame(wframe(a, d), $urandom_range(40, 25), div[k], 2, fi);
                    shadow[a] = d;
                    #(6 * TCLK);
                    harvest();
                    err += eval_write(fi, a, d, $sformatf("REQ-05 long clk/%0d", div[k]));
                end
            check("REQ-spi_slave-05.long_frames_write_once", err == 0, err);
        end

        // ============ REQ-spi_slave-07: MISO low while CS_N high, reads cut while MISO = 1
        v0 = miso_viol;
        for (int n = 9; n <= 24; n++) begin
            frame(rframe(7'h55), n, 4, 0, fi);
            #(8 * TCLK);
        end
        harvest();
        check("REQ-spi_slave-07.cut_reads", miso_viol == v0, miso_viol - v0);

        // ============ REQ-spi_slave-08: 1000 random back-to-back frames, CS_N high 4..8 clk
        begin
            ev_t expq [$], ev;
            int err = 0, bits = 0, nfr = 0;
            harvest();
            for (int i = 0; i < 1000; i++) begin
                int div = $urandom_range(1, 0) ? 5 : 4;
                int hold = $urandom_range(2, 0);
                a = 7'($urandom());
                if ($urandom_range(1, 0)) begin
                    d = 16'($urandom());
                    frame(wframe(a, d), 24, div, hold, fi);
                    shadow[a] = d;
                    ev.wr = 1; ev.a = a; ev.d = d;
                    expq.push_back(ev);
                end else begin
                    frame(rframe(a), 24, div, hold, fi);
                    for (int bb = 0; bb < 16; bb++) if (fi.miso_bits[bb] !== shadow[a][bb]) bits++;
                    if (fi.nmiso != 16) bits += 16;
                    ev.wr = 0; ev.a = a; ev.d = 'x;
                    expq.push_back(ev);
                end
                nfr++;
                #($urandom_range(8, 4) * TCLK);
            end
            #(20 * TCLK);
            harvest();
            // strobes must come in frame order: one per frame, matching kind/addr/data
            if (fev.size() != expq.size()) err += (fev.size() > expq.size()) ? fev.size() - expq.size() : expq.size() - fev.size();
            for (int i = 0; i < fev.size() && i < expq.size(); i++)
                if (fev[i].wr != expq[i].wr || fev[i].a !== expq[i].a || (expq[i].wr && fev[i].d !== expq[i].d)) begin
                    err++;
                    if (ndetail++ < 40)
                        $display("tb: REQ-08 strobe %0d: got %s a=%h d=%h, exp %s a=%h d=%h", i,
                                 fev[i].wr ? "wr" : "rd", fev[i].a, fev[i].d,
                                 expq[i].wr ? "wr" : "rd", expq[i].a, expq[i].d);
                end
            if (bits != 0 && ndetail++ < 40) $display("tb: REQ-08 %0d MISO bit errors over the read frames", bits);
            check("REQ-spi_slave-08.strobes", err == 0, err);
            check("REQ-spi_slave-08.miso", bits == 0, bits);
            check("REQ-spi_slave-08.frames", nfr == 1000, nfr);
        end

        // ============ REQ-spi_slave-09: asynchronous reset in the middle of a frame
        begin
            int e3 = 0, b3 = 0;
            fork
                frame(wframe(7'h33, 16'h1234), 24, 4, 4, fi);
                begin
                    @(posedge clk);
                    #(12 * 4 * TCLK + 7) rst_n = 0;   // around edge 12, off the clk edge
                end
            join
            #(6 * TCLK);
            @(negedge clk) rst_n = 1;
            repeat (4) @(posedge clk);
            harvest();
            e += fev.size();
            do_write(7'h33, 16'hC0DE, 5, 6, 6, "REQ-09 first after mid-frame reset", e3);
            do_read(7'h33, 5, 2, 6, "REQ-09 first after mid-frame reset", e3, b3);
            check("REQ-spi_slave-09.no_strobe_in_reset", rst_strobes == 0 && e == 0, rst_strobes + e);
            check("REQ-spi_slave-09.first_frame_after_reset", e2 + b + e3 + b3 == 0, e2 + b + e3 + b3);
        end

        // ============ whole-run results
        check("REQ-spi_slave-01.sclk_sync_latency_min", lat_max >= 0 && lat_min >= 2, lat_min);
        check("REQ-spi_slave-02.latency_max", lat_max >= 1 && lat_max <= 6, lat_max);
        check("REQ-spi_slave-02.no_x_strobes", x_strobes == 0, x_strobes);
        check("REQ-spi_slave-07.whole_run", miso_viol == 0, miso_viol);

        $display("tb: done, %0d failing checks", fails);
        $finish;
    end
endmodule
