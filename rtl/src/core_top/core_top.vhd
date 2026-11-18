-- Whole digital core: every block wired together, plus the RAW_IN input synchronizers
-- (contract: docs/ai/contract-drafts/core_top.md; pins: docs/architecture.md "Pin map").
-- No logic of its own beyond the wiring table: `run`, the STATUS set/live/clear mapping,
-- the debug groups and constant RO views (SAR_I = 0, PUF regs = 0 per DEV-20261117-drop-puf).
-- Q1..Q4 (uo[4:1]) come only from gate_safety.q, which forces them low combinationally on
-- ena, rst_n, hw_kill_n, ocp_n or a latched fault.
library ieee;
use ieee.std_logic_1164.all;
use work.regmap_pkg.all;

entity core_top is
  port (
    clk       : in  std_logic;
    rst_n     : in  std_logic;
    ena       : in  std_logic;
    ui_in     : in  std_logic_vector(7 downto 0);
    uo_out    : out std_logic_vector(7 downto 0);
    uio_in    : in  std_logic_vector(7 downto 0);  -- unused (all uio are outputs)
    uio_out   : out std_logic_vector(7 downto 0);
    uio_oe    : out std_logic_vector(7 downto 0);
    -- SAR macro side (async inputs, synchronized in sar_if)
    sar_start : out std_logic;
    sar_ch    : out std_logic;
    sar_done  : in  std_logic;
    sar_data  : in  std_logic_vector(7 downto 0)
  );
end entity core_top;

architecture rtl of core_top is
  -- spi_slave <-> regfile
  signal wr_en, rd_en : std_logic;
  signal addr         : std_logic_vector(REG_ADDR_W - 1 downto 0);
  signal wr_data      : std_logic_vector(REG_DATA_W - 1 downto 0);
  signal rd_data      : std_logic_vector(REG_DATA_W - 1 downto 0);

  -- regfile outputs
  signal status_set, status_live, clear_strobes : std_logic_vector(REG_DATA_W - 1 downto 0);
  signal enabled            : std_logic;
  signal mode_force         : std_logic_vector(CTRL_MODE_FORCE_W - 1 downto 0);
  signal loop_en, adc_sel_r : std_logic;
  signal dither_en          : std_logic;
  signal period             : std_logic_vector(PWM_PERIOD_PERIOD_W - 1 downto 0);
  signal dbuck_dith         : std_logic_vector(DUTY_BUCK_DITHER_W - 1 downto 0);
  signal dbuck_int          : std_logic_vector(DUTY_BUCK_INTEGER_W - 1 downto 0);
  signal dboost_dith        : std_logic_vector(DUTY_BOOST_DITHER_W - 1 downto 0);
  signal dboost_int         : std_logic_vector(DUTY_BOOST_INTEGER_W - 1 downto 0);
  signal dt_rise            : std_logic_vector(DEADTIME_RISE_W - 1 downto 0);
  signal dt_fall            : std_logic_vector(DEADTIME_FALL_W - 1 downto 0);
  signal hyst_buck_bb       : std_logic_vector(MODE_HYST_BUCK_BB_W - 1 downto 0);
  signal hyst_bb_boost      : std_logic_vector(MODE_HYST_BB_BOOST_W - 1 downto 0);
  signal wdog_max           : std_logic_vector(WDOG_MAX_MAX_ON_W - 1 downto 0);
  signal vset, iset         : std_logic_vector(VSET_CODE_W - 1 downto 0);
  signal kp_v, ki_v         : std_logic_vector(KP_V_GAIN_W - 1 downto 0);
  signal kp_i, ki_i         : std_logic_vector(KP_I_GAIN_W - 1 downto 0);
  signal gain_boost         : std_logic_vector(GAIN_BOOST_SCALE_W - 1 downto 0);
  signal int_limit          : std_logic_vector(INT_LIMIT_LIMIT_W - 1 downto 0);
  signal ss_rate            : std_logic_vector(SS_RATE_STEP_W - 1 downto 0);
  signal ovp_lim, uvp_lim, ocp_lim : std_logic_vector(OVP_LIM_CODE_W - 1 downto 0);
  signal sample_point       : std_logic_vector(ADC_CFG_SAMPLE_POINT_W - 1 downto 0);
  signal ch_en              : std_logic_vector(ADC_CFG_CH_EN_W - 1 downto 0);
  signal dbg_sel            : std_logic_vector(DBG_MUX_SEL_W - 1 downto 0);

  -- dpwm
  signal pwm_q             : std_logic_vector(3 downto 0);
  signal period_end        : std_logic;
  signal sample_strobe     : std_logic;
  signal d1, d2            : std_logic_vector(13 downto 0);

  -- ADC path
  signal sar_start_i       : std_logic;
  signal sar_code          : std_logic_vector(SAR_V_CODE_W - 1 downto 0);
  signal sar_valid         : std_logic;
  signal ext_v             : std_logic_vector(EXT_V_CODE_W - 1 downto 0);
  signal ext_i             : std_logic_vector(EXT_I_CODE_W - 1 downto 0);
  signal ext_valid         : std_logic;
  signal ext_sclk, ext_cs_n, ext_mosi : std_logic;
  signal adc_v             : std_logic_vector(ADC_V_CODE_W - 1 downto 0);
  signal adc_i             : std_logic_vector(ADC_I_CODE_W - 1 downto 0);
  signal pair_valid        : std_logic;
  signal adc_valid         : std_logic;

  -- control
  signal run               : std_logic;
  signal u                 : std_logic_vector(12 downto 0);
  signal u_valid           : std_logic;
  signal cc_active         : std_logic;
  signal ss_done           : std_logic;
  signal mode_cur          : std_logic_vector(1 downto 0);
  signal duty_act          : std_logic_vector(13 downto 0);

  -- safety
  signal q                 : std_logic_vector(3 downto 0);
  signal fault_n           : std_logic;
  signal fault_kill, fault_ocp, fault_wdog : std_logic;
  signal fault_ovp, fault_uvp, fault_ocp_dig, fault_out : std_logic;

  -- RAW_IN synchronizers
  signal s_ext_cmp, s_ocp_n, s_hw_kill_n, s_test_mode : std_logic;

  signal spi_miso : std_logic;
  signal dbg      : std_logic_vector(6 downto 0);
  signal grp1, grp2, grp3, grp4, grp5, grp6, grp7 : std_logic_vector(6 downto 0);
begin
  ---------------------------------------------------------------------------- inputs
  sync_ext_cmp : entity work.sync2
    port map (clk => clk, rst_n => rst_n, d => ui_in(5), q => s_ext_cmp);
  sync_ocp_n : entity work.sync2
    port map (clk => clk, rst_n => rst_n, d => ui_in(4), q => s_ocp_n);
  sync_hw_kill_n : entity work.sync2
    port map (clk => clk, rst_n => rst_n, d => ui_in(6), q => s_hw_kill_n);
  sync_test_mode : entity work.sync2
    port map (clk => clk, rst_n => rst_n, d => ui_in(7), q => s_test_mode);

  ---------------------------------------------------------------------------- host bus
  u_spi_slave : entity work.spi_slave
    port map (
      clk => clk, rst_n => rst_n,
      sclk_raw => ui_in(0), cs_n_raw => ui_in(1), mosi_raw => ui_in(2),
      miso => spi_miso,
      wr_en => wr_en, rd_en => rd_en, addr => addr, wr_data => wr_data, rd_data => rd_data
    );

  -- STATUS: W1C set levels, RO live bits.
  status_set <= (STATUS_FAULT_OCP_LSB  => fault_ocp or fault_ocp_dig,
                 STATUS_FAULT_OVP_LSB  => fault_ovp,
                 STATUS_FAULT_UVP_LSB  => fault_uvp,
                 STATUS_FAULT_WDOG_LSB => fault_wdog,
                 STATUS_FAULT_KILL_LSB => fault_kill,
                 others => '0');
  status_live <= (STATUS_MODE_CUR_LSB     => mode_cur(0),
                  STATUS_MODE_CUR_LSB + 1 => mode_cur(1),
                  STATUS_CC_ACTIVE_LSB    => cc_active,
                  STATUS_SS_DONE_LSB      => ss_done,
                  STATUS_ADC_VALID_LSB    => adc_valid,
                  others => '0');

  u_regfile : entity work.regfile
    port map (
      clk => clk, rst_n => rst_n,
      wr_en => wr_en, rd_en => rd_en, addr => addr, wr_data => wr_data, rd_data => rd_data,
      period_end => period_end,
      status_set => status_set, status_live => status_live, clear_strobes => clear_strobes,
      enabled => enabled,
      adc_v_code => adc_v, adc_i_code => adc_i,
      sar_v_code => sar_code, sar_i_code => (others => '0'),
      ext_v_code => ext_v, ext_i_code => ext_i,
      duty_act_dither => duty_act(3 downto 0), duty_act_integer => duty_act(13 downto 4),
      raw_in_ext_cmp => s_ext_cmp, raw_in_ocp_n => s_ocp_n,
      raw_in_hw_kill_n => s_hw_kill_n, raw_in_test_mode => s_test_mode,
      puf_cnt_a_count => (others => '0'), puf_cnt_b_count => (others => '0'),
      puf_resp_resp => (others => '0'),
      scratch_value => open,
      ctrl_mode_force => mode_force, ctrl_loop_en => loop_en, ctrl_adc_sel => adc_sel_r,
      ctrl_dither_en => dither_en, ctrl_puf_en => open,
      pwm_period_period => period,
      duty_buck_dither => dbuck_dith, duty_buck_integer => dbuck_int,
      duty_boost_dither => dboost_dith, duty_boost_integer => dboost_int,
      deadtime_rise => dt_rise, deadtime_fall => dt_fall,
      mode_hyst_buck_bb => hyst_buck_bb, mode_hyst_bb_boost => hyst_bb_boost,
      wdog_max_max_on => wdog_max,
      vset_code => vset, iset_code => iset,
      kp_v_gain => kp_v, ki_v_gain => ki_v, kp_i_gain => kp_i, ki_i_gain => ki_i,
      gain_boost_scale => gain_boost, int_limit_limit => int_limit, ss_rate_step => ss_rate,
      ovp_lim_code => ovp_lim, uvp_lim_code => uvp_lim, ocp_lim_code => ocp_lim,
      adc_cfg_sample_point => sample_point, adc_cfg_sar_div => open, adc_cfg_ch_en => ch_en,
      puf_ctrl_start => open, puf_ctrl_pair_sel => open, puf_ctrl_gate_time => open,
      dbg_mux_sel => dbg_sel
    );

  ---------------------------------------------------------------------------- PWM
  u_dpwm : entity work.dpwm
    port map (
      clk => clk, rst_n => rst_n,
      period => period, d1 => d1, d2 => d2,
      dt_rise => dt_rise, dt_fall => dt_fall, dither_en => dither_en,
      sample_point => sample_point,
      pwm_q => pwm_q, period_end => period_end, sample_strobe => sample_strobe,
      period_index => open
    );

  ---------------------------------------------------------------------------- ADCs
  u_sar_if : entity work.sar_if
    port map (
      clk => clk, rst_n => rst_n,
      sample_strobe => sample_strobe, ch_en0 => ch_en(0),
      sar_start => sar_start_i, sar_ch => sar_ch,
      sar_done_raw => sar_done, sar_data_raw => sar_data,
      sar_code => sar_code, sar_valid => sar_valid
    );
  sar_start <= sar_start_i;

  u_spi_master : entity work.spi_master
    port map (
      clk => clk, rst_n => rst_n,
      sample_strobe => sample_strobe, miso_raw => ui_in(3),
      sclk => ext_sclk, cs_n => ext_cs_n, mosi => ext_mosi,
      ext_v => ext_v, ext_i => ext_i, ext_valid => ext_valid
    );

  u_adc_sel : entity work.adc_sel
    port map (
      clk => clk, rst_n => rst_n, adc_sel => adc_sel_r,
      sar_code => sar_code, sar_valid => sar_valid,
      ext_v => ext_v, ext_i => ext_i, ext_valid => ext_valid,
      adc_v => adc_v, adc_i => adc_i, pair_valid => pair_valid, adc_valid => adc_valid
    );

  ---------------------------------------------------------------------------- control
  run <= enabled and loop_en and fault_n;

  u_cv_cc : entity work.cv_cc
    port map (
      clk => clk, rst_n => rst_n, run => run, pair_valid => pair_valid,
      adc_v => adc_v, adc_i => adc_i, vset => vset, iset => iset,
      kp_v => kp_v, ki_v => ki_v, kp_i => kp_i, ki_i => ki_i,
      gain_boost => gain_boost, int_limit => int_limit, ss_rate => ss_rate,
      mode => mode_cur,
      u => u, u_valid => u_valid, cc_active => cc_active, ss_done => ss_done
    );

  u_mode_fsm : entity work.mode_fsm
    port map (
      clk => clk, rst_n => rst_n, loop_en => loop_en, run => run,
      mode_force => mode_force, u => u, u_valid => u_valid,
      period => period, buck_bb => hyst_buck_bb, bb_boost => hyst_bb_boost,
      duty_buck => dbuck_int & dbuck_dith, duty_boost => dboost_int & dboost_dith,
      d1 => d1, d2 => d2, mode_cur => mode_cur, duty_act => duty_act
    );

  ---------------------------------------------------------------------------- protection
  u_protect : entity work.protect
    port map (
      clk => clk, rst_n => rst_n,
      adc_v => adc_v, adc_i => adc_i, adc_valid => pair_valid,
      ovp_lim => ovp_lim, uvp_lim => uvp_lim, ocp_lim => ocp_lim,
      uvp_arm => ss_done,
      clear_ovp => clear_strobes(STATUS_FAULT_OVP_LSB),
      clear_uvp => clear_strobes(STATUS_FAULT_UVP_LSB),
      clear_ocp_dig => clear_strobes(STATUS_FAULT_OCP_LSB),
      fault_ovp => fault_ovp, fault_uvp => fault_uvp, fault_ocp_dig => fault_ocp_dig,
      fault_out => fault_out
    );

  u_gate_safety : entity work.gate_safety
    port map (
      clk => clk, rst_n => rst_n, ena => ena,
      hw_kill_n_raw => ui_in(6), ocp_n_raw => ui_in(4),
      pwm_q => pwm_q, enable => enabled, fault_in => fault_out,
      wdog_max => wdog_max,
      clear_kill => clear_strobes(STATUS_FAULT_KILL_LSB),
      clear_ocp  => clear_strobes(STATUS_FAULT_OCP_LSB),
      clear_wdog => clear_strobes(STATUS_FAULT_WDOG_LSB),
      q => q, fault_kill => fault_kill, fault_ocp => fault_ocp, fault_wdog => fault_wdog,
      fault_n => fault_n
    );

  ---------------------------------------------------------------------------- debug
  grp1 <= fault_n & sample_strobe & period_end & q(3) & q(2) & q(1) & q(0);
  grp2 <= '0' & u_valid & pair_valid & ext_valid & ext_cs_n & sar_valid & sar_start_i;
  grp3 <= enabled & run & adc_valid & ss_done & cc_active & mode_cur(1) & mode_cur(0);
  grp4 <= s_ext_cmp & s_test_mode & fault_kill & fault_wdog & fault_uvp & fault_ovp
          & (fault_ocp or fault_ocp_dig);
  grp5 <= u(12 downto 6);
  grp6 <= adc_v(11 downto 5);
  grp7 <= adc_i(11 downto 5);

  u_dbg_mux : entity work.dbg_mux
    port map (
      clk => clk, rst_n => rst_n, sel => dbg_sel,
      grp0 => (others => '0'), grp1 => grp1, grp2 => grp2, grp3 => grp3,
      grp4 => grp4, grp5 => grp5, grp6 => grp6, grp7 => grp7,
      dbg => dbg
    );

  ---------------------------------------------------------------------------- pins
  uo_out  <= fault_n & ext_cs_n & ext_sclk & q(3) & q(2) & q(1) & q(0) & spi_miso;
  uio_out <= dbg & ext_mosi;
  uio_oe  <= (others => '1');
end architecture rtl;
