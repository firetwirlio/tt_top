`timescale 1ns/1ps
// REQ-dpwm-06: a write within a carrier period cannot add or remove its sample.
module tb_sample_retime;
    logic clk = 0;
    logic rst_n = 0;
    logic [9:0] period = 10'd250;
    logic [9:0] sample_point = 10'd125;
    logic period_end, sample_strobe;
    always #10 clk = ~clk;

    dpwm dut (.clk(clk), .rst_n(rst_n), .period(period), .d1(14'd800),
              .d2(14'd800), .dt_rise(5'd5), .dt_fall(5'd5), .dither_en(1'b0),
              .sample_point(sample_point), .pwm_q(), .period_end(period_end),
              .sample_strobe(sample_strobe), .period_index());

    // Enter just after the preceding period_end. Examine every clock before driving
    // a new setting at the falling edge, safely away from the DUT's capture edge.
    task automatic check_period(input int length, point, write_at, next_point, next_length);
        for (int count = 0; count < length; count++) begin
            @(negedge clk);
            if (period_end !== (count == length - 1))
                $fatal(1, "carrier boundary at count %0d (length %0d)", count, length);
            if (sample_strobe !== (count == point))
                $fatal(1, "sample at count %0d, expected point %0d, strobe %b",
                       count, point, sample_strobe);
            if (count == write_at) begin
                sample_point = 10'(next_point);
                period = 10'(next_length);
            end
        end
    endtask

    initial begin
        repeat (3) @(negedge clk);
        rst_n = 1;
        @(negedge clk);
        while (period_end !== 1'b1) @(negedge clk);

        check_period(250, 125, 132, 142, 250);  // old trigger has already fired
        check_period(250, 142, 132, 125, 250);  // new count has already passed
        check_period(250, 125,  30, 249, 250);
        check_period(250, 249, 200,   0, 250);
        check_period(250,   0,  17, 250, 250);  // equality suppresses the next frame's trigger
        check_period(250, 250, 200, 300, 512);  // length and point advance together
        check_period(512, 300,  40,   0, 250);
        check_period(250,   0,  -1,   0, 250);
        $display("@@CHECK dpwm.sample_point_boundary PASS value=8");
        $finish;
    end

    initial begin
        #100000;
        $fatal(1, "timeout waiting for sample timing or carrier boundary");
    end
endmodule
