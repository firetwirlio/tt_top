// hil_core testbench: replays a stim file of bus operations (written by
// hil/host/run_harness.py sim-gen) and dumps status + trace for Python to score.
// Stim lines:  W <addr hex> <data hex>   bus write
//              WAITFULL                  run until STATUS shows the trace full
//              DUMP <name>               write "SCN <name>", "STATUS <hex>", then every
//                                        trace word (hex), read through RDPTR/TRDATA
`timescale 1ns / 1ps

module tb_hil_core;
    logic clk = 0;
    always #10 clk = ~clk;   // 50 MHz

    logic [7:0]  addr = 0;
    logic [31:0] wdata = 0, rdata;
    logic wr = 0, rd = 0;

    hil_core dut (.clk(clk), .addr(addr), .wdata(wdata), .wr(wr), .rd(rd), .rdata(rdata),
                  .q_mon(), .running());

    task automatic bus_write(logic [7:0] a, logic [31:0] d);
        @(posedge clk);
        addr <= a; wdata <= d; wr <= 1;
        @(posedge clk);
        wr <= 0;
    endtask

    // rd for one clock; rdata is registered on that clock, sampled one clock later
    task automatic bus_read(logic [7:0] a, output logic [31:0] d);
        @(posedge clk);
        addr <= a; rd <= 1;
        @(posedge clk);
        rd <= 0;
        @(posedge clk);
        d = rdata;
        repeat (2) @(posedge clk);   // the bridge never reads faster than this
    endtask

    initial begin
        string stim_path, dump_path, op, name;
        int fd, fo, n, depth;
        logic [31:0] a, d, status;

        if (!$value$plusargs("stim=%s", stim_path)) $fatal(1, "need +stim=<file>");
        if (!$value$plusargs("dump=%s", dump_path)) $fatal(1, "need +dump=<file>");
        fd = $fopen(stim_path, "r");
        fo = $fopen(dump_path, "w");
        if (fd == 0 || fo == 0) $fatal(1, "cannot open stim or dump file");

        repeat (5) @(posedge clk);
        while (!$feof(fd)) begin
            n = $fscanf(fd, "%s", op);
            if (n != 1) break;
            if (op == "W") begin
                void'($fscanf(fd, "%h %h", a, d));
                bus_write(a[7:0], d);
            end else if (op == "WAITFULL") begin
                do begin
                    repeat (1000) @(posedge clk);
                    bus_read(8'h03, status);
                end while (!status[3]);
            end else if (op == "DUMP") begin
                void'($fscanf(fd, "%s", name));
                bus_read(8'h03, status);
                bus_read(8'h29, d);
                depth = d;
                $fdisplay(fo, "SCN %s", name);
                $fdisplay(fo, "STATUS %h", status);
                bus_write(8'h2A, 0);
                for (int i = 0; i < depth; i++) begin
                    bus_read(8'h2B, d);
                    $fdisplay(fo, "%h", d);
                end
                $display("tb: dumped %s, status %h", name, status);
            end else begin
                $fatal(1, "unknown stim op %s", op);
            end
        end
        $fclose(fo);
        $display("tb: done");
        $finish;
    end
endmodule
