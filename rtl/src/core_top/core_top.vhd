-- Whole digital core: every block wired together, plus the RAW_IN input synchronizers
-- (contract: docs/ai/contract-drafts/core_top.md; pins: docs/architecture.md "Pin map").
-- Firmware loop (D-20261120-area-cuts-round2): no control loop in silicon. Firmware reads
-- SAR_V / EXT_V / EXT_I over SPI and writes DUTY_BUCK / DUTY_BOOST, which reach dpwm as
-- d1 / d2 through their shadow registers. cv_cc, mode_fsm and adc_sel are not instantiated.
-- protect watches the external ADC pair (EXT_V, EXT_I); UVP is armed while enabled.
-- No logic of its own beyond the wiring table: the STATUS flag mapping and the debug groups.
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
    sar_clk   : out std_logic;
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
  signal status_flags, clear_strobes : std_logic_vector(REG_DATA_W - 1 downto 0);
  signal enabled            : std_logic;
  signal dither_en          : std_logic;
  signal period             : std_logic_vector(PWM_PERIOD_PERIOD_W - 1 downto 0);
  signal dbuck_dith         : std_logic_vector(DUTY_BUCK_DITHER_W - 1 downto 0);
  signal dbuck_int          : std_logic_vector(DUTY_BUCK_INTEGER_W - 1 downto 0);
  signal dboost_dith        : std_logic_vector(DUTY_BOOST_DITHER_W - 1 downto 0);
  signal dboost_int         : std_logic_vector(DUTY_BOOST_INTEGER_W - 1 downto 0);
  signal dt_rise            : std_logic_vector(DEADTIME_RISE_W - 1 downto 0);
  signal dt_fall            : std_logic_vector(DEADTIME_FALL_W - 1 downto 0);
  signal wdog_max           : std_logic_vector(WDOG_MAX_MAX_ON_W - 1 downto 0);
  signal ovp_lim, uvp_lim, ocp_lim : std_logic_vector(OVP_LIM_CODE_W - 1 downto 0);
  signal sample_point       : std_logic_vector(ADC_CFG_SAMPLE_POINT_W - 1 downto 0);
  signal ch_en              : std_logic_vector(ADC_CFG_CH_EN_W - 1 downto 0);
  signal sar_div            : std_logic_vector(ADC_CFG_SAR_DIV_W - 1 downto 0);
  signal dbg_sel            : std_logic_vector(DBG_MUX_SEL_W - 1 downto 0);

  -- dpwm
  signal pwm_q             : std_logic_vector(3 downto 0);
  signal period_end        : std_logic;
  signal sample_strobe     : std_logic;

  -- ADC path
  signal sar_start_i, sar_clk_i : std_logic;
  signal sar_code          : std_logic_vector(SAR_V_CODE_W - 1 downto 0);
  signal sar_valid         : std_logic;
  signal ext_v             : std_logic_vector(EXT_V_CODE_W - 1 downto 0);
  signal ext_i             : std_logic_vector(EXT_I_CODE_W - 1 downto 0);
  signal ext_valid         : std_logic;
  signal ext_sclk, ext_cs_n, ext_mosi : std_logic;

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

  -- STATUS: latched flag levels from the owning blocks (W1C pulses clear_strobes).
  status_flags <= (STATUS_FAULT_OCP_LSB  => fault_ocp or fault_ocp_dig,
                   STATUS_FAULT_OVP_LSB  => fault_ovp,
                   STATUS_FAULT_UVP_LSB  => fault_uvp,
                   STATUS_FAULT_WDOG_LSB => fault_wdog,
                   STATUS_FAULT_KILL_LSB => fault_kill,
                   others => '0');

  u_regfile : entity work.regfile
    port map (
      clk => clk, rst_n => rst_n,
      wr_en => wr_en, rd_en => rd_en, addr => addr, wr_data => wr_data, rd_data => rd_data,
      status_flags => status_flags, clear_strobes => clear_strobes,
      enabled => enabled,
      sar_v_code => sar_code,
      ext_v_code => ext_v, ext_i_code => ext_i,
      raw_in_ext_cmp => s_ext_cmp, raw_in_ocp_n => s_ocp_n,
      raw_in_hw_kill_n => s_hw_kill_n, raw_in_test_mode => s_test_mode,
      ctrl_dither_en => dither_en,
      pwm_period_period => period,
      duty_buck_dither => dbuck_dith, duty_buck_integer => dbuck_int,
      duty_boost_dither => dboost_dith, duty_boost_integer => dboost_int,
      deadtime_rise => dt_rise, deadtime_fall => dt_fall,
      wdog_max_max_on => wdog_max,
      ovp_lim_code => ovp_lim, uvp_lim_code => uvp_lim, ocp_lim_code => ocp_lim,
      adc_cfg_sample_point => sample_point, adc_cfg_sar_div => sar_div, adc_cfg_ch_en => ch_en,
      dbg_mux_sel => dbg_sel
    );

  ---------------------------------------------------------------------------- PWM
  -- d1 / d2 = DUTY_BUCK / DUTY_BOOST (10.4); dpwm captures them, PWM_PERIOD and DEADTIME at
  -- each period start, so a write applies at the next period boundary.
  u_dpwm : entity work.dpwm
    port map (
      clk => clk, rst_n => rst_n,
      period => period, d1 => dbuck_int & dbuck_dith, d2 => dboost_int & dboost_dith,
      dt_rise => dt_rise, dt_fall => dt_fall, dither_en => dither_en,
      sample_point => sample_point,
      pwm_q => pwm_q, period_end => period_end, sample_strobe => sample_strobe,
      period_index => open
    );

  ---------------------------------------------------------------------------- ADCs
  u_sar_if : entity work.sar_if
    port map (
      clk => clk, rst_n => rst_n,
      sample_strobe => sample_strobe, ch_en0 => ch_en(0), sar_div => sar_div,
      sar_start => sar_start_i, sar_clk => sar_clk_i, sar_ch => sar_ch,
      sar_done_raw => sar_done, sar_data_raw => sar_data,
      sar_code => sar_code, sar_valid => sar_valid
    );
  sar_start <= sar_start_i;
  sar_clk   <= sar_clk_i;

  u_spi_master : entity work.spi_master
    port map (
      clk => clk, rst_n => rst_n,
      sample_strobe => sample_strobe, miso_raw => ui_in(3),
      sclk => ext_sclk, cs_n => ext_cs_n, mosi => ext_mosi,
      ext_v => ext_v, ext_i => ext_i, ext_valid => ext_valid
    );

  ---------------------------------------------------------------------------- protection
  u_protect : entity work.protect
    port map (
      clk => clk, rst_n => rst_n,
      adc_v => ext_v, adc_i => ext_i, adc_valid => ext_valid,
      ovp_lim => ovp_lim, uvp_lim => uvp_lim, ocp_lim => ocp_lim,
      uvp_arm => enabled,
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
  -- Bit 0 of each group is uio[1] (written rightmost).
  grp1 <= fault_n & sample_strobe & period_end & q(3) & q(2) & q(1) & q(0);
  grp2 <= sar_start_i & enabled & ext_sclk & ext_valid & ext_cs_n & sar_valid & sar_clk_i;
  grp3 <= '0' & '0' & fault_out & dither_en & enabled & s_hw_kill_n & s_ocp_n;
  grp4 <= s_ext_cmp & s_test_mode & fault_kill & fault_wdog & fault_uvp & fault_ovp
          & (fault_ocp or fault_ocp_dig);
  grp5 <= sar_code(7 downto 1);
  grp6 <= ext_v(11 downto 5);
  grp7 <= ext_i(11 downto 5);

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
