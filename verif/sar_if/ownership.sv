module ownership(input clk, strobe, ch_en, done, input [3:0] div, input [7:0] data);
  reg rst_n = 0; always @(posedge clk) rst_n <= 1;
  wire cks, valid;
  sar_if dut(.clk(clk), .rst_n(rst_n), .sample_strobe(strobe), .ch_en0(ch_en),
             .sar_div(div), .sar_done_raw(done), .sar_data_raw(data), .sar_clk(cks), .sar_valid(valid));
  reg prev_cks = 1, prev_done = 0, saw_fresh = 0;
  always @(posedge clk) begin
    prev_cks <= cks;
    prev_done <= done;
    if (!rst_n)
      saw_fresh <= 0;
    else begin
      // cks fell on the preceding edge. This edge is the first input
      // sample that can contain a raw completion belonging to the launch.
      if (prev_cks && !cks)
        saw_fresh <= done && !prev_done;
      else if (done && !prev_done)
        saw_fresh <= 1;
      if (valid) assert(saw_fresh);
    end
  end
endmodule
