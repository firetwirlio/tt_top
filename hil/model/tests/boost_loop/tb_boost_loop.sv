`timescale 1ns/1ns
module tb_boost_loop;
  logic clk = 0, rst_n = 0;
  always #10 clk = ~clk;
  logic [7:0] ui = 8'h52, uo, dbg;
  logic miso = 0;
  wire [7:0] pins = {ui[7:4], miso, ui[2:0]};

  core_top dut(
    .clk(clk), .rst_n(rst_n), .ena(1'b1), .ui_in(pins), .uo_out(uo), .uio_in(8'd0),
    .uio_out(dbg), .uio_oe(), .sar_done(1'b0), .sar_data(8'd0), .sar_clk(), .sar_ch(), .sar_start()
  );

  // 22 µH, 47 µF, 30 mΩ DCR, 10 mΩ ESR, 0.7 V diode at the project's 50 MHz clock.
  logic signed [26:0] v, i, vin, gload;
  logic [1:0] shoot;
  logic sat;
  buckboost_plant plant(
    .clk(clk), .rst(!rst_n), .run(1'b1), .q(uo[4:1]), .vin(vin), .v_d(27'sd734003),
    .k_l(18'sd15252), .k_c(18'sd7139), .r_l(18'sd1966), .esr(18'sd655),
    .g_load(gload), .i_load(27'sd0), .il(), .vc(), .vout(v), .iout(i), .shoot(shoot), .sat(sat)
  );

  function automatic real clamp(input real x, lo, hi);
    return (x < lo) ? lo : ((x > hi) ? hi : x);
  endfunction

  function automatic int quant(input integer physical_q20, input real full_scale);
    return $rtoi(clamp(real'(physical_q20) * 4096.0 / (1048576.0 * full_scale), 0.0, 4095.0));
  endfunction

  int bit_index = 0, samples = 0;
  logic [31:0] reply;
  always @(negedge uo[5] or posedge uo[6]) begin
    if (uo[6]) begin
      bit_index = 0;
      miso = 0;
    end else begin
      if (bit_index == 0) begin
        reply = {4'h0, 12'(quant($signed(v), 16.5)), 4'h0, 12'(quant($signed(i), 4.0))};
        samples++;
      end
      miso = reply[31-bit_index];
      bit_index = (bit_index + 1) % 32;
    end
  end

  task automatic spi(input logic read_op, input int address, write_data, output int result);
    logic [23:0] frame;
    logic [15:0] read_data;
    frame = {read_op, 7'(address), 16'(write_data)};
    ui[1] = 0;
    #120;
    for (int b=23; b>=0; b--) begin
      ui[2] = frame[b];
      #60;
      if (b < 16) read_data[b] = uo[0];
      ui[0] = 1;
      #60;
      ui[0] = 0;
    end
    #100;
    ui[1] = 1;
    #140;
    result = read_data;
  endtask

  task automatic wr(input int address, value);
    int unused;
    spi(0, address, value, unused);
  endtask

  task automatic rd(input int address, output int value);
    spi(1, address, 0, value);
  endtask

  int k_pwm = 10, update_num = 0, high_clocks = 0, longest_q1 = 0;
  int steady_clocks = 0;
  real voltage_total = 0.0, post_step_min = 100.0, return_total = 0.0;
  int return_clocks = 0;
  real volts;
  always @(negedge clk) begin
    high_clocks = uo[1] ? high_clocks + 1 : 0;
    if (high_clocks > longest_q1) longest_q1 = high_clocks;
    volts = real'($signed(v)) / 1048576.0;
    if (update_num >= 9500/k_pwm && update_num < 10000/k_pwm) begin
      voltage_total += volts;
      steady_clocks++;
    end
    if (update_num >= 6000/k_pwm && update_num < 8000/k_pwm && volts < post_step_min)
      post_step_min = volts;
    if (update_num >= 15500/k_pwm) begin
      return_total += volts;
      return_clocks++;
    end
    if (shoot || sat) $fatal(1, "plant flagged invalid gate combination or saturation");
  end

  // Optional characterization of the physical FPGA plant output. Measure all extrema
  // at 50 MHz; measure settling on one cycle-mean per PWM period to reject carrier ripple.
  bit qualify;
  int phase_clock = 0;
  real period_sum = 0.0, terminal_sum = 0.0;
  real load_min = 100.0, load_max = 0.0, startup_max = 0.0;
  int last_outside_period = 0;
  localparam int PWM_CLOCKS = 250, BOOST_LOAD_PERIODS = 4000;
  localparam int TERMINAL_CLOCKS = 16 * PWM_CLOCKS;
  always @(negedge clk) begin
    real observed;
    observed = real'($signed(v)) / 1048576.0;
    if (qualify) begin
      if (update_num < 6000/k_pwm) begin
        if (observed > startup_max) startup_max = observed;
      end else if (update_num < 10000/k_pwm) begin
        if (observed < load_min) load_min = observed;
        if (observed > load_max) load_max = observed;
        period_sum += observed;
        phase_clock++;
        if (phase_clock > BOOST_LOAD_PERIODS * PWM_CLOCKS - TERMINAL_CLOCKS)
          terminal_sum += observed;
        if (phase_clock % PWM_CLOCKS == 0) begin
          if (period_sum/PWM_CLOCKS < 14.7 || period_sum/PWM_CLOCKS > 15.3)
            last_outside_period = phase_clock/PWM_CLOCKS;
          period_sum = 0;
        end
      end
    end
  end

  int vr, ir, d1, d2, status, identity, ovp_write;
  time next_update;
  initial begin
    qualify = $test$plusargs("qualify");
    void'($value$plusargs("k=%d", k_pwm));
    if (k_pwm != 10 && k_pwm != 20) $fatal(1, "unsupported host cadence");
    vin = 5 * 1048576;
    gload = $rtoi(1048576.0 * 0.09 / 15.0);
    #165; rst_n = 1; #200;
    rd(0, identity);
    if (identity != 16'h2601) $fatal(1, "incorrect device ID");
    if ($value$plusargs("ovp_write=%d", ovp_write)) begin
      if (ovp_write < 0 || ovp_write > 4095) $fatal(1, "invalid OVP write");
      wr('h19, ovp_write);
      #1760; // 3240 ns frame + padding = one 5 us PWM period; preserve host/PWM phase.
    end
    wr(4, 16'ha5c3);
    wr(2, 33);
    next_update = $time;
    for (int k=0; k<16000/k_pwm; k++) begin
      update_num = k;
      if (k == 6000/k_pwm) gload = $rtoi(1048576.0 * 0.81 / 15.0);
      if (k * k_pwm >= 10000) begin
        // Slew 5 -> 20 V in 10 ms, then finish at the specified 20 -> 12 V buck point.
        vin = $rtoi((5.0 + 15.0 * clamp(real'(k*k_pwm - 10000)/2000.0, 0.0, 1.0)) * 1048576.0);
        gload = $rtoi(1048576.0 * 2.7 / 12.0);
      end
      rd('h21, vr);
      rd('h22, ir);
      $display("ADC %0d %0d %0d", k, vr, ir);
      $fflush();
      if ($fscanf(32'h80000000, "%d %d", d1, d2) != 2) $fatal(1, "host stopped");
      wr(9, d1);
      wr(10, d2);
      if (!dbg[7] || !uo[7]) begin
        rd(3, status);
        $fatal(1, "fault or disable at host update %0d (K=%0d STATUS=%04h)", k, k_pwm, status);
      end
      next_update += 5000 * k_pwm;
      #(next_update - $time);
    end
    rd(3, status);
    if (qualify) begin
      if (phase_clock != PWM_CLOCKS * BOOST_LOAD_PERIODS)
        $fatal(1, "incomplete boost qualification window: %0d clocks", phase_clock);
      $display("QUALIFY %.5f %.5f %.5f %.5f %.5f", terminal_sum/TERMINAL_CLOCKS,
               load_min, last_outside_period * 0.005, startup_max, load_max);
    end
    $display("SUMMARY %0d %.5f %.5f %.5f %0d %0d %0d",
        k_pwm, voltage_total / steady_clocks, post_step_min, return_total / return_clocks,
        longest_q1, samples, status);
    $finish;
  end
endmodule
