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
  int kl_code = 15252, kc_code = 7139;
  logic [1:0] shoot;
  logic sat;
  buckboost_plant plant(
    .clk(clk), .rst(!rst_n), .run(1'b1), .q(uo[4:1]), .vin(vin), .v_d(27'sd734003),
    .k_l(18'(kl_code)), .k_c(18'(kc_code)), .r_l(18'sd1966), .esr(18'sd655),
    .g_load(gload), .i_load(27'sd0), .il(), .vc(), .vout(v), .iout(i), .shoot(shoot), .sat(sat)
  );

  function automatic real clamp(input real x, lo, hi);
    return (x < lo) ? lo : ((x > hi) ? hi : x);
  endfunction

  function automatic int quant(input integer physical_q20, input real full_scale);
    return $rtoi(clamp(real'(physical_q20) * 4096.0 / (1048576.0 * full_scale), 0.0, 4095.0));
  endfunction

  // ADC124S101 serial interface, Table 2 and Figure 1. A word selects the
  // next conversion on DIN. Its own aperture ends on falling edge four.
  int din_bit = 0, bit_index = 0, samples = 0;
  logic [2:0] address_bits = 0, channel = 0;
  logic [11:0] adc_code = 0, captured_v = 0, captured_i = 0;
  int completed_frames = 0;
  always @(posedge dbg[6]) completed_frames++;

  always @(posedge uo[5] or posedge uo[6]) begin
    if (uo[6]) begin
      din_bit = 0;
    end else begin
      if (din_bit >= 2 && din_bit <= 4)
        address_bits = {address_bits[1:0], dbg[0]};
      if (din_bit == 15) channel = address_bits;
      din_bit = (din_bit + 1) % 16;
    end
  end
  always @(negedge uo[5] or posedge uo[6]) begin
    if (uo[6]) begin
      bit_index = 0;
      miso = 0;
    end else begin
      if (bit_index % 16 == 3) begin
        if (int'(channel) != bit_index / 16)
          $fatal(1, "external ADC channel %0d at frame bit %0d", channel, bit_index);
        adc_code = channel == 0 ? 12'(quant($signed(v), 16.5)) : 12'(quant($signed(i), 4.0));
        if (channel == 0) begin
          captured_v = adc_code;
          samples++;
        end else captured_i = adc_code;
      end
      miso = bit_index % 16 < 4 ? 1'b0 : adc_code[15 - (bit_index % 16)];
      bit_index = (bit_index + 1) % 32;
    end
  end

  task automatic spi(input logic read_op, input int address, write_data, output int result);
    logic [23:0] frame;
    logic [15:0] read_data;
    // 12.5 MHz reads allow two complete register transactions in a 5 µs carrier.
    // Writes retain the original 8.33 MHz stimulus.
    time half_clock = read_op ? 40 : 60;
    frame = {read_op, 7'(address), 16'(write_data)};
    ui[1] = 0;
    #120;
    for (int b=23; b>=0; b--) begin
      ui[2] = frame[b];
      #(half_clock);
      if (b < 16) read_data[b] = uo[0];
      ui[0] = 1;
      #(half_clock);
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

  task automatic read_pair(output int vr, ir);
    int last_frame = completed_frames;
    logic [11:0] expected_v, expected_i;
    repeat (260) begin
      @(negedge clk);
      if (completed_frames != last_frame) break;
    end
    if (completed_frames == last_frame) $fatal(1, "no external ADC completion");
    last_frame = completed_frames;
    expected_v = captured_v;
    expected_i = captured_i;
    rd('h21, vr);
    rd('h22, ir);
    if (completed_frames != last_frame || vr != int'(expected_v) || ir != int'(expected_i))
      $fatal(1, "host pair mismatch in frame %0d: read %03h/%03h, expected %03h/%03h",
             last_frame, vr, ir, expected_v, expected_i);
  endtask

  int line_start = 10000, load_phase = 0;
  bit load_applied = 0;
  event start_load_step;
  initial begin
    @start_load_step;
    #(5000 * load_phase);
    gload = $rtoi(1048576.0 * 0.81 / 15.0);
    load_applied = 1;
  end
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
    if (update_num >= (line_start + 5500)/k_pwm) begin
      return_total += volts;
      return_clocks++;
    end
    if (shoot || sat) $fatal(1, "plant flagged invalid gate combination or saturation");
  end

  // Optional characterization of the physical FPGA plant output. Measure all extrema
  // at 50 MHz; measure settling on one cycle-mean per PWM period to reject carrier ripple.
  bit qualify, pause_line, release_load;
  bit has_enabled = 0, measured_fault = 0;
  time trip_time;
  real trip_volts, phase_peak = 0.0, shutdown_peak = 0.0, paused_min = 100.0;
  real release_peak = 0.0;
  function automatic int phase(input int pwm_periods);
    if (pwm_periods < 6000) return 0;
    if (pwm_periods < 10000) return 1;
    if (release_load && pwm_periods < line_start) return 2;
    return 3;
  endfunction
  int peak_phase = 0;
  always @(posedge dbg[7]) has_enabled = 1;
  always @(negedge uo[7]) begin
    if (has_enabled && !measured_fault) begin
      measured_fault = 1;
      trip_time = $time;
      trip_volts = real'($signed(v)) / 1048576.0;
      shutdown_peak = trip_volts;
    end
  end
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
      if (peak_phase != phase(update_num*k_pwm)) begin
        phase_peak = observed;
        peak_phase = phase(update_num*k_pwm);
      end
      if (observed > phase_peak) phase_peak = observed;
      if (measured_fault && observed > shutdown_peak) shutdown_peak = observed;
      if (peak_phase == 2 && observed > release_peak) release_peak = observed;
      if (pause_line && update_num*k_pwm >= line_start && update_num*k_pwm < line_start + 2000 && observed < paused_min)
        paused_min = observed;
      if (update_num < 6000/k_pwm) begin
        if (observed > startup_max) startup_max = observed;
      end else if (load_applied && update_num < 10000/k_pwm) begin
        if (observed < load_min) load_min = observed;
        if (observed > load_max) load_max = observed;
        period_sum += observed;
        phase_clock++;
        if (phase_clock > (BOOST_LOAD_PERIODS - load_phase) * PWM_CLOCKS - TERMINAL_CLOCKS)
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
  string expected_phase, actual_phase;
  time next_update;
  initial begin
    qualify = $test$plusargs("qualify");
    pause_line = $test$plusargs("pause_line");
    release_load = $test$plusargs("release_load");
    if (release_load) line_start = 12000;
    void'($value$plusargs("expect_ovp=%s", expected_phase));
    void'($value$plusargs("k=%d", k_pwm));
    void'($value$plusargs("load_phase=%d", load_phase));
    if (load_phase < 0 || load_phase >= k_pwm) $fatal(1, "load offset outside the host interval");
    if (k_pwm != 10 && k_pwm != 20) $fatal(1, "unsupported host cadence");
    void'($value$plusargs("ind_uh_code=%d", kl_code));
    void'($value$plusargs("cap_uf_code=%d", kc_code));
    if (kl_code < 1 || kl_code > 131071 || kc_code < 1 || kc_code > 131071)
      $fatal(1, "plant coefficient outside positive signed 18-bit range");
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
    for (int k=0; k<(line_start+6000)/k_pwm; k++) begin
      update_num = k;
      if (k == 6000/k_pwm) -> start_load_step;
      if (release_load && k*k_pwm == 10000) gload = $rtoi(1048576.0 * 0.09 / 15.0);
      if (pause_line && k*k_pwm == line_start) begin
        // Fixture knows its own scheduled source change. Use the real SPI disable path.
        wr(2, 32);
        wr(9, 0);
        wr(10, 0);
      end
      if (k * k_pwm >= line_start) begin
        // Slew 5 -> 20 V in 10 ms, then finish at the specified 20 -> 12 V buck point.
        vin = $rtoi((5.0 + 15.0 * clamp(real'(k*k_pwm - line_start)/2000.0, 0.0, 1.0)) * 1048576.0);
        gload = $rtoi(1048576.0 * 2.7 / 12.0);
      end
      if (pause_line && k*k_pwm == line_start + 2000) begin
        $display("HOST_RESET");
        $fflush();
        wr(4, 16'ha5c3);
        wr(2, 33);
      end
      read_pair(vr, ir);
      $display("ADC %0d %0d %0d", k, vr, ir);
      $fflush();
      if ($fscanf(32'h80000000, "%d %d", d1, d2) != 2) $fatal(1, "host stopped");
      if (pause_line && k*k_pwm >= line_start && k*k_pwm < line_start + 2000) begin
        if (dbg[7] || uo[4:1] != 0) $fatal(1, "power stage active during disabled interval");
      end else begin
        wr(9, d1);
        wr(10, d2);
      end
      if ((!dbg[7] && !(pause_line && k*k_pwm >= line_start && k*k_pwm < line_start + 2000)) || !uo[7]) begin
        rd(3, status);
        case (phase(k*k_pwm))
          0: actual_phase = "startup";
          1: actual_phase = "load";
          2: actual_phase = "release";
          3: actual_phase = "return";
        endcase
        // Continue observing the plant for 2 ms after the host notices gates have stopped.
        #2000000;
        $display("FAULT_DETAIL %s %0d %0d %.6f %.6f %.6f %04h", actual_phase, k,
                 trip_time, trip_volts, phase_peak, shutdown_peak, status);
        if (expected_phase != "" && expected_phase == actual_phase && measured_fault && status == 2) begin
          $display("EXPECTED_OVP %s %0d", actual_phase, k);
          $finish;
        end else begin
          $fatal(1, "fault or disable at host update %0d (K=%0d STATUS=%04h)", k, k_pwm, status);
        end
      end
      next_update += 5000 * k_pwm;
      if ($time > next_update) $fatal(1, "host missed its scheduled update");
      #(next_update - $time);
    end
    rd(3, status);
    if (expected_phase != "") $fatal(1, "expected OVP shutdown did not occur");
    if (release_load) $display("LOAD_RELEASE peak_V=%.5f", release_peak);
    if (pause_line) $display("PAUSE_LINE minimum_V=%.5f", paused_min);
    if (qualify) begin
      if (phase_clock != PWM_CLOCKS * (BOOST_LOAD_PERIODS - load_phase))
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
