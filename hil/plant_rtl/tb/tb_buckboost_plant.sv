// Contract testbench for buckboost_plant (docs/ai/contract-drafts/hil_plant.md), verifier side.
//
// Stimulus-file driven: plant_tb.py writes one row per run of constant inputs
//     <n> <rst> <run> <q> <vin> <v_d> <k_l> <k_c> <r_l> <esr> <g_load> <i_load> <stride>
// (q bit 0 = Q1 ... bit 3 = Q4, all values as port codes). The TB applies each row for n
// clocks. Clock number c counts from 0 over the whole file: the row value for clock c is
// driven at the falling edge before rising edge c, and the outputs are read at the falling
// edge after it. Cycle c is written to the dump file when stride > 0 and c % stride == 0:
//     <c> <il> <vc> <vout> <iout> <shoot> <sat>
// All checking is done afterwards in Python (plant_tb.py check).
`timescale 1ns / 1ps

module tb_buckboost_plant;
    logic clk = 1'b0;
    logic rst = 1'b1;
    logic run = 1'b0;
    logic [4:1] q = '0;
    logic signed [26:0] vin = '0, v_d = '0, g_load = '0, i_load = '0;
    logic signed [17:0] k_l = '0, k_c = '0, r_l = '0, esr = '0;
    logic signed [26:0] il, vc, vout, iout;
    logic [1:0] shoot;
    logic sat;

    buckboost_plant dut (
        .clk(clk), .rst(rst), .run(run), .q(q),
        .vin(vin), .v_d(v_d), .k_l(k_l), .k_c(k_c), .r_l(r_l), .esr(esr),
        .g_load(g_load), .i_load(i_load),
        .il(il), .vc(vc), .vout(vout), .iout(iout), .shoot(shoot), .sat(sat)
    );

    always #10 clk = ~clk;      // 50 MHz

    initial begin
        string stim_path, dump_path;
        int fin, fout, r;
        int n, rst_i, run_i, q_i, stride;
        int vin_i, vd_i, kl_i, kc_i, rl_i, esr_i, g_i, iload_i;
        longint cyc;

        if (!$value$plusargs("stim=%s", stim_path)) stim_path = "stim.txt";
        if (!$value$plusargs("dump=%s", dump_path)) dump_path = "dump.txt";
        fin = $fopen(stim_path, "r");
        if (fin == 0) $fatal(1, "tb: cannot open %s", stim_path);
        fout = $fopen(dump_path, "w");
        if (fout == 0) $fatal(1, "tb: cannot open %s", dump_path);

        cyc = 0;
        @(negedge clk);
        while (1) begin
            r = $fscanf(fin, "%d %d %d %d %d %d %d %d %d %d %d %d %d\n", n, rst_i, run_i, q_i,
                        vin_i, vd_i, kl_i, kc_i, rl_i, esr_i, g_i, iload_i, stride);
            if (r != 13) break;
            repeat (n) begin
                rst = rst_i[0];
                run = run_i[0];
                q = q_i[3:0];
                vin = vin_i[26:0];
                v_d = vd_i[26:0];
                k_l = kl_i[17:0];
                k_c = kc_i[17:0];
                r_l = rl_i[17:0];
                esr = esr_i[17:0];
                g_load = g_i[26:0];
                i_load = iload_i[26:0];
                @(negedge clk);             // rising edge cyc happened in between
                if (stride > 0 && cyc % stride == 0)
                    $fdisplay(fout, "%0d %0d %0d %0d %0d %0d %0d", cyc, il, vc, vout, iout, shoot, sat);
                cyc++;
            end
        end
        $fclose(fin);
        $fclose(fout);
        $display("tb: applied %0d clocks", cyc);
        $finish;
    end
endmodule
