// uart_bridge testbench: drives the serial line like the host, with a 16-word register bank
// that registers rdata on rd (the documented bus timing). Prints @@CHECK lines.
`timescale 1ns / 1ps

module tb_uart_bridge;
    localparam int CPB     = 8;      // clocks per bit (short, to keep the sim fast)
    localparam int TIMEOUT = 2000;   // bridge inter-byte timeout, clocks
    localparam real TCLK   = 20.0;   // 50 MHz

    logic clk = 0;
    logic rxd = 1;                   // host -> bridge
    logic txd;                       // bridge -> host
    logic [7:0]  addr;
    logic [31:0] wdata, rdata;
    logic wr, rd;

    always #(TCLK / 2) clk = ~clk;

    uart_bridge #(.CLKS_PER_BIT(CPB), .TIMEOUT_CLKS(TIMEOUT)) dut (
        .clk(clk), .rxd(rxd), .txd(txd), .addr(addr), .wdata(wdata),
        .wr(wr), .rd(rd), .rdata(rdata));

    // register bank at 0x00-0x0F, FIFO-like port at 0x20 (returns 0, 1, 2, ... one per rd).
    // rdata is registered on rd and X otherwise, so a too-early sample shows up.
    logic [31:0] regs [16];
    int n_wr = 0, n_rd = 0, n_pop = 0;
    always @(posedge clk) begin
        rdata <= 'x;
        if (wr) begin
            regs[addr[3:0]] <= wdata;
            n_wr++;
        end
        if (rd && addr == 8'h20) begin
            rdata <= 32'hF1F0_0000 + n_pop;
            n_pop++;
        end else if (rd) begin
            rdata <= regs[addr[3:0]];
            n_rd++;
        end
    end

    int fails = 0;
    task automatic check(string name, bit ok, longint value);
        $display("@@CHECK fpga.uart_bridge.%s %s value=%0d", name, ok ? "PASS" : "FAIL", value);
        if (!ok) fails++;
    endtask

    task automatic send(byte b);
        rxd = 0;
        repeat (CPB) @(posedge clk);
        for (int i = 0; i < 8; i++) begin
            rxd = b[i];
            repeat (CPB) @(posedge clk);
        end
        rxd = 1;
        repeat (CPB) @(posedge clk);
    endtask

    // receive one byte from txd; returns -1 on timeout or a bad stop bit
    task automatic recv(output int b, input int timeout_clks = 50 * CPB);
        int t = 0;
        while (txd !== 0) begin
            @(posedge clk);
            if (++t > timeout_clks) begin
                b = -1;
                return;
            end
        end
        repeat (CPB / 2) @(posedge clk);   // middle of the start bit
        b = 0;
        for (int i = 0; i < 8; i++) begin
            repeat (CPB) @(posedge clk);
            b[i] = txd;
        end
        repeat (CPB) @(posedge clk);
        if (txd !== 1) b = -1;
    endtask

    task automatic write_reg(byte a, logic [31:0] d, output bit ok);
        int r;
        send("W"); send(a);
        for (int i = 3; i >= 0; i--) send(d[8 * i +: 8]);
        recv(r);
        ok = (r == "K");
    endtask

    task automatic read_reg(byte a, output logic [31:0] d, output bit ok);
        int r;
        send("R"); send(a);
        ok = 1;
        for (int i = 3; i >= 0; i--) begin
            recv(r);
            if (r < 0) ok = 0;
            d[8 * i +: 8] = r[7:0];
        end
    endtask

    initial begin
        logic [31:0] d, expect_regs [16];
        bit ok, all_ok;
        int r, bad;

        repeat (20) @(posedge clk);

        // single write then read back
        write_reg(8'h03, 32'h1234_5678, ok);
        check("write_ack", ok, 0);
        read_reg(8'h03, d, ok);
        check("read_back", ok && d === 32'h1234_5678, d);

        // every register, with patterns that toggle every data bit both ways
        bad = 0;
        for (int i = 0; i < 16; i++) begin
            expect_regs[i] = (i % 2) ? 32'hA5C3_0F00 ^ i : 32'h5A3C_F0FF ^ (i << 24);
            write_reg(byte'(i), expect_regs[i], ok);
            if (!ok) bad++;
        end
        for (int i = 0; i < 16; i++) begin
            read_reg(byte'(i), d, ok);
            if (!ok || d !== expect_regs[i]) bad++;
        end
        check("all_regs", bad == 0, bad);

        // unknown command -> '?', and the bridge still works after it
        send("X");
        recv(r);
        check("nak", r == "?", r);
        read_reg(8'h03, d, ok);
        check("after_nak", ok && d === expect_regs[3], d);

        // partial write frame, then a gap past the timeout: dropped, no bus write
        r = n_wr;
        send("W"); send(8'h05); send(8'hDE);
        repeat (TIMEOUT + 10 * CPB) @(posedge clk);
        check("partial_no_write", n_wr == r, n_wr - r);
        read_reg(8'h05, d, ok);
        check("resync", ok && d === expect_regs[5], d);

        // no reply to a partial frame
        send("R");
        recv(r, TIMEOUT / 2);
        check("partial_silent", r == -1, r);
        repeat (TIMEOUT) @(posedge clk);

        // burst: n reads of one address, back to back, n = 300 crosses a byte boundary
        send("B"); send(8'h20); send(8'h01); send(8'h2C);
        bad = 0;
        for (int i = 0; i < 300; i++) begin
            d = 0;
            for (int k = 3; k >= 0; k--) begin
                recv(r);
                if (r < 0) bad++;
                d[8 * k +: 8] = r[7:0];
            end
            if (d !== 32'hF1F0_0000 + i) bad++;
        end
        check("burst", bad == 0 && n_pop == 300, bad);
        recv(r, 4 * 10 * CPB);
        check("burst_end", r == -1, r);

        // burst of 0: no reply, no bus cycle, link still works
        send("B"); send(8'h20); send(8'h00); send(8'h00);
        recv(r, TIMEOUT / 2);
        check("burst_zero", r == -1 && n_pop == 300, n_pop);
        send("B"); send(8'h03); send(8'h00); send(8'h01);
        for (int k = 3; k >= 0; k--) begin
            recv(r);
            d[8 * k +: 8] = r[7:0];
        end
        check("burst_one", d === expect_regs[3], d);

        // one bus cycle per word: 1 + 16 writes; 1 + 16 + after_nak + resync + burst_one reads
        check("bus_counts", n_wr == 17 && n_rd == 20, n_wr * 100 + n_rd);

        check("done", fails == 0, fails);
        $finish;
    end

    initial begin
        #50ms;
        $display("@@CHECK fpga.uart_bridge.timeout FAIL");
        $finish;
    end
endmodule
