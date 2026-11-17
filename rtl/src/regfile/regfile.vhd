-- Register storage and access rules for the 16-bit map
-- (contract: docs/ai/contract-drafts/regfile.md; fields: rtl/regmap/regmap.yaml).
-- Every address, reset value, mask and field position comes from work.regmap_pkg.
--
-- Ports (pinned 2026-11-17): one port per field, <reg>_<field> in lower case, field width.
-- RO fields are inputs (every RO register except ID and STATUS), RW fields are outputs
-- (the applied copy for shadow registers). CTRL.enable is the `enabled` port. 1-bit fields
-- are std_logic, wider ones std_logic_vector(W-1 downto 0).
--
-- Storage: one register per RW register, only as wide as its fields (all RW fields in this
-- map are packed from bit 0; an elaboration assert checks that against the RW masks).
-- Bits outside a field read 0. RO registers read their input ports, ID reads ID_RESET,
-- LOCK and unmapped addresses read 0.
-- Reads: rd_data is registered on rd_en (valid 1 clk after rd_en) and held otherwise.
-- Shadow registers (PWM_PERIOD, DUTY_BUCK, DUTY_BOOST, DEADTIME): the written copy reads
-- back at once; the applied copy (output ports) loads the written copy on period_end.
-- Unlock: key_ok = the previous write was LOCK <- UNLOCK_KEY. Every write reloads it, so
-- any other write cancels it; reads don't. CTRL.enable 0 -> 1 needs key_ok; 1 -> 0 never
-- does; rewriting CTRL with enable = 1 while already enabled keeps it enabled.
-- Locked registers (DEADTIME, WDOG_MAX) ignore writes while enabled unless key_ok.
-- STATUS: W1C flags set by status_set (set wins over a clear in the same clk), cleared by
-- writing 1. clear_strobes is combinational from the write (one clk, same clk as wr_en),
-- so a block that owns the matching sticky flag clears on the same edge. RO STATUS fields
-- read status_live.
-- VSET: reads back as written; vset_code is min(VSET, OVP_LIM) (D-20261117-vset-clamp).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.regmap_pkg.all;

entity regfile is
  port (
    clk                   : in  std_logic;
    rst_n                 : in  std_logic;
    -- spi_slave side
    wr_en                 : in  std_logic;
    rd_en                 : in  std_logic;
    addr                  : in  std_logic_vector(REG_ADDR_W - 1 downto 0);
    wr_data               : in  std_logic_vector(REG_DATA_W - 1 downto 0);
    rd_data               : out std_logic_vector(REG_DATA_W - 1 downto 0);
    -- core side
    period_end            : in  std_logic;
    status_set            : in  std_logic_vector(REG_DATA_W - 1 downto 0);
    status_live           : in  std_logic_vector(REG_DATA_W - 1 downto 0);
    clear_strobes         : out std_logic_vector(REG_DATA_W - 1 downto 0);
    enabled               : out std_logic;
    -- RO fields
    adc_v_code            : in  std_logic_vector(ADC_V_CODE_W - 1 downto 0);
    adc_i_code            : in  std_logic_vector(ADC_I_CODE_W - 1 downto 0);
    sar_v_code            : in  std_logic_vector(SAR_V_CODE_W - 1 downto 0);
    sar_i_code            : in  std_logic_vector(SAR_I_CODE_W - 1 downto 0);
    ext_v_code            : in  std_logic_vector(EXT_V_CODE_W - 1 downto 0);
    ext_i_code            : in  std_logic_vector(EXT_I_CODE_W - 1 downto 0);
    duty_act_dither       : in  std_logic_vector(DUTY_ACT_DITHER_W - 1 downto 0);
    duty_act_integer      : in  std_logic_vector(DUTY_ACT_INTEGER_W - 1 downto 0);
    raw_in_ext_cmp        : in  std_logic;
    raw_in_ocp_n          : in  std_logic;
    raw_in_hw_kill_n      : in  std_logic;
    raw_in_test_mode      : in  std_logic;
    puf_cnt_a_count       : in  std_logic_vector(PUF_CNT_A_COUNT_W - 1 downto 0);
    puf_cnt_b_count       : in  std_logic_vector(PUF_CNT_B_COUNT_W - 1 downto 0);
    puf_resp_resp         : in  std_logic_vector(PUF_RESP_RESP_W - 1 downto 0);
    -- RW fields (applied values)
    scratch_value         : out std_logic_vector(SCRATCH_VALUE_W - 1 downto 0);
    ctrl_mode_force       : out std_logic_vector(CTRL_MODE_FORCE_W - 1 downto 0);
    ctrl_loop_en          : out std_logic;
    ctrl_adc_sel          : out std_logic;
    ctrl_dither_en        : out std_logic;
    ctrl_puf_en           : out std_logic;
    pwm_period_period     : out std_logic_vector(PWM_PERIOD_PERIOD_W - 1 downto 0);
    duty_buck_dither      : out std_logic_vector(DUTY_BUCK_DITHER_W - 1 downto 0);
    duty_buck_integer     : out std_logic_vector(DUTY_BUCK_INTEGER_W - 1 downto 0);
    duty_boost_dither     : out std_logic_vector(DUTY_BOOST_DITHER_W - 1 downto 0);
    duty_boost_integer    : out std_logic_vector(DUTY_BOOST_INTEGER_W - 1 downto 0);
    deadtime_rise         : out std_logic_vector(DEADTIME_RISE_W - 1 downto 0);
    deadtime_fall         : out std_logic_vector(DEADTIME_FALL_W - 1 downto 0);
    mode_hyst_buck_bb     : out std_logic_vector(MODE_HYST_BUCK_BB_W - 1 downto 0);
    mode_hyst_bb_boost    : out std_logic_vector(MODE_HYST_BB_BOOST_W - 1 downto 0);
    wdog_max_max_on       : out std_logic_vector(WDOG_MAX_MAX_ON_W - 1 downto 0);
    vset_code             : out std_logic_vector(VSET_CODE_W - 1 downto 0);
    iset_code             : out std_logic_vector(ISET_CODE_W - 1 downto 0);
    kp_v_gain             : out std_logic_vector(KP_V_GAIN_W - 1 downto 0);
    ki_v_gain             : out std_logic_vector(KI_V_GAIN_W - 1 downto 0);
    kp_i_gain             : out std_logic_vector(KP_I_GAIN_W - 1 downto 0);
    ki_i_gain             : out std_logic_vector(KI_I_GAIN_W - 1 downto 0);
    gain_boost_scale      : out std_logic_vector(GAIN_BOOST_SCALE_W - 1 downto 0);
    int_limit_limit       : out std_logic_vector(INT_LIMIT_LIMIT_W - 1 downto 0);
    ss_rate_step          : out std_logic_vector(SS_RATE_STEP_W - 1 downto 0);
    ovp_lim_code          : out std_logic_vector(OVP_LIM_CODE_W - 1 downto 0);
    uvp_lim_code          : out std_logic_vector(UVP_LIM_CODE_W - 1 downto 0);
    ocp_lim_code          : out std_logic_vector(OCP_LIM_CODE_W - 1 downto 0);
    adc_cfg_sample_point  : out std_logic_vector(ADC_CFG_SAMPLE_POINT_W - 1 downto 0);
    adc_cfg_sar_div       : out std_logic_vector(ADC_CFG_SAR_DIV_W - 1 downto 0);
    adc_cfg_ch_en         : out std_logic_vector(ADC_CFG_CH_EN_W - 1 downto 0);
    puf_ctrl_start        : out std_logic;
    puf_ctrl_pair_sel     : out std_logic_vector(PUF_CTRL_PAIR_SEL_W - 1 downto 0);
    puf_ctrl_gate_time    : out std_logic_vector(PUF_CTRL_GATE_TIME_W - 1 downto 0);
    dbg_mux_sel           : out std_logic_vector(DBG_MUX_SEL_W - 1 downto 0)
  );
end entity regfile;

architecture rtl of regfile is
  subtype word is std_logic_vector(REG_DATA_W - 1 downto 0);

  -- Mask with the low w bits set.
  function low_mask(w : natural) return word is
    variable m : word := (others => '0');
  begin
    for i in 0 to w - 1 loop
      m(i) := '1';
    end loop;
    return m;
  end function;

  -- Mask of one field.
  function field_mask(lsb, w : natural) return word is
    variable m : word := (others => '0');
  begin
    for i in lsb to lsb + w - 1 loop
      m(i) := '1';
    end loop;
    return m;
  end function;

  -- Zero-extend v (bit 0 at bit 0) to a word.
  function zx(v : std_logic_vector) return word is
    variable r : word := (others => '0');
  begin
    r(v'length - 1 downto 0) := v;
    return r;
  end function;

  -- Low w bits of the register reset value.
  function rst(r : word; w : natural) return std_logic_vector is
  begin
    return r(w - 1 downto 0);
  end function;

  -- Register widths: bit 0 up to the top field.
  constant SCRATCH_LEN    : natural := SCRATCH_VALUE_LSB + SCRATCH_VALUE_W;
  constant CTRL_LEN       : natural := CTRL_PUF_EN_LSB + CTRL_PUF_EN_W;
  constant STATUS_FLAGS : natural := STATUS_FAULT_KILL_LSB + STATUS_FAULT_KILL_W;
  constant PERIOD_LEN     : natural := PWM_PERIOD_PERIOD_LSB + PWM_PERIOD_PERIOD_W;
  constant DUTY_BUCK_LEN  : natural := DUTY_BUCK_INTEGER_LSB + DUTY_BUCK_INTEGER_W;
  constant DUTY_BOOST_LEN : natural := DUTY_BOOST_INTEGER_LSB + DUTY_BOOST_INTEGER_W;
  constant DEADTIME_LEN   : natural := DEADTIME_FALL_LSB + DEADTIME_FALL_W;
  constant MODE_HYST_LEN  : natural := MODE_HYST_BB_BOOST_LSB + MODE_HYST_BB_BOOST_W;
  constant WDOG_LEN       : natural := WDOG_MAX_MAX_ON_LSB + WDOG_MAX_MAX_ON_W;
  constant ADC_CFG_LEN    : natural := ADC_CFG_CH_EN_LSB + ADC_CFG_CH_EN_W;
  constant PUF_CTRL_LEN   : natural := PUF_CTRL_GATE_TIME_LSB + PUF_CTRL_GATE_TIME_W;

  constant STATUS_RO_MASK : word :=
    field_mask(STATUS_MODE_CUR_LSB, STATUS_MODE_CUR_W) or
    field_mask(STATUS_CC_ACTIVE_LSB, STATUS_CC_ACTIVE_W) or
    field_mask(STATUS_SS_DONE_LSB, STATUS_SS_DONE_W) or
    field_mask(STATUS_ADC_VALID_LSB, STATUS_ADC_VALID_W);

  -- Written copies (read back), RW registers.
  signal key_ok       : std_logic;
  signal en_q         : std_logic;
  signal scratch_q    : std_logic_vector(SCRATCH_LEN - 1 downto 0);
  signal ctrl_q       : std_logic_vector(CTRL_LEN - 1 downto 0);   -- enable bit unused, en_q holds it
  signal flags_q      : std_logic_vector(STATUS_FLAGS - 1 downto 0);
  signal period_w     : std_logic_vector(PERIOD_LEN - 1 downto 0);
  signal duty_buck_w  : std_logic_vector(DUTY_BUCK_LEN - 1 downto 0);
  signal duty_boost_w : std_logic_vector(DUTY_BOOST_LEN - 1 downto 0);
  signal deadtime_w   : std_logic_vector(DEADTIME_LEN - 1 downto 0);
  signal mode_hyst_q  : std_logic_vector(MODE_HYST_LEN - 1 downto 0);
  signal wdog_max_q   : std_logic_vector(WDOG_LEN - 1 downto 0);
  signal vset_q       : std_logic_vector(VSET_CODE_W - 1 downto 0);
  signal iset_q       : std_logic_vector(ISET_CODE_W - 1 downto 0);
  signal kp_v_q       : std_logic_vector(KP_V_GAIN_W - 1 downto 0);
  signal ki_v_q       : std_logic_vector(KI_V_GAIN_W - 1 downto 0);
  signal kp_i_q       : std_logic_vector(KP_I_GAIN_W - 1 downto 0);
  signal ki_i_q       : std_logic_vector(KI_I_GAIN_W - 1 downto 0);
  signal gain_boost_q : std_logic_vector(GAIN_BOOST_SCALE_W - 1 downto 0);
  signal int_limit_q  : std_logic_vector(INT_LIMIT_LIMIT_W - 1 downto 0);
  signal ss_rate_q    : std_logic_vector(SS_RATE_STEP_W - 1 downto 0);
  signal ovp_lim_q    : std_logic_vector(OVP_LIM_CODE_W - 1 downto 0);
  signal uvp_lim_q    : std_logic_vector(UVP_LIM_CODE_W - 1 downto 0);
  signal ocp_lim_q    : std_logic_vector(OCP_LIM_CODE_W - 1 downto 0);
  signal adc_cfg_q    : std_logic_vector(ADC_CFG_LEN - 1 downto 0);
  signal puf_ctrl_q   : std_logic_vector(PUF_CTRL_LEN - 1 downto 0);
  signal dbg_mux_q    : std_logic_vector(DBG_MUX_SEL_W - 1 downto 0);

  -- Applied copies of the shadow registers.
  signal period_a     : std_logic_vector(PERIOD_LEN - 1 downto 0);
  signal duty_buck_a  : std_logic_vector(DUTY_BUCK_LEN - 1 downto 0);
  signal duty_boost_a : std_logic_vector(DUTY_BOOST_LEN - 1 downto 0);
  signal deadtime_a   : std_logic_vector(DEADTIME_LEN - 1 downto 0);

  -- RO registers assembled from their field ports.
  signal duty_act_rd  : word;
  signal raw_in_rd    : word;

  signal ctrl_rd      : std_logic_vector(CTRL_LEN - 1 downto 0);
  signal status_wr    : std_logic;
  signal clr          : std_logic_vector(STATUS_FLAGS - 1 downto 0);
begin
  -- The packed-from-bit-0 storage above relies on these.
  assert SCRATCH_RW_MASK    = low_mask(SCRATCH_LEN)           severity failure;
  assert CTRL_RW_MASK       = low_mask(CTRL_LEN)              severity failure;
  assert STATUS_W1C_MASK    = low_mask(STATUS_FLAGS)        severity failure;
  assert PWM_PERIOD_RW_MASK = low_mask(PERIOD_LEN)            severity failure;
  assert DUTY_BUCK_RW_MASK  = low_mask(DUTY_BUCK_LEN)         severity failure;
  assert DUTY_BOOST_RW_MASK = low_mask(DUTY_BOOST_LEN)        severity failure;
  assert DEADTIME_RW_MASK   = low_mask(DEADTIME_LEN)          severity failure;
  assert MODE_HYST_RW_MASK  = low_mask(MODE_HYST_LEN)         severity failure;
  assert WDOG_MAX_RW_MASK   = low_mask(WDOG_LEN)              severity failure;
  assert VSET_RW_MASK       = low_mask(vset_q'length)       severity failure;
  assert ISET_RW_MASK       = low_mask(iset_q'length)       severity failure;
  assert KP_V_RW_MASK       = low_mask(kp_v_q'length)       severity failure;
  assert KI_V_RW_MASK       = low_mask(ki_v_q'length)       severity failure;
  assert KP_I_RW_MASK       = low_mask(kp_i_q'length)       severity failure;
  assert KI_I_RW_MASK       = low_mask(ki_i_q'length)       severity failure;
  assert GAIN_BOOST_RW_MASK = low_mask(gain_boost_q'length) severity failure;
  assert INT_LIMIT_RW_MASK  = low_mask(int_limit_q'length)  severity failure;
  assert SS_RATE_RW_MASK    = low_mask(ss_rate_q'length)    severity failure;
  assert OVP_LIM_RW_MASK    = low_mask(ovp_lim_q'length)    severity failure;
  assert UVP_LIM_RW_MASK    = low_mask(uvp_lim_q'length)    severity failure;
  assert OCP_LIM_RW_MASK    = low_mask(ocp_lim_q'length)    severity failure;
  assert ADC_CFG_RW_MASK    = low_mask(ADC_CFG_LEN)           severity failure;
  assert PUF_CTRL_RW_MASK   = low_mask(PUF_CTRL_LEN)          severity failure;
  assert DBG_MUX_RW_MASK    = low_mask(dbg_mux_q'length)    severity failure;
  assert PWM_PERIOD_SHADOW and DUTY_BUCK_SHADOW and DUTY_BOOST_SHADOW and DEADTIME_SHADOW
    severity failure;

  status_wr <= '1' when wr_en = '1' and addr = ADDR_STATUS else '0';
  clr       <= wr_data(clr'range) when status_wr = '1' else (others => '0');
  clear_strobes <= zx(clr);

  -- RO registers with more than one field.
  process (all)
  begin
    duty_act_rd <= (others => '0');
    duty_act_rd(DUTY_ACT_DITHER_LSB + DUTY_ACT_DITHER_W - 1 downto DUTY_ACT_DITHER_LSB)
      <= duty_act_dither;
    duty_act_rd(DUTY_ACT_INTEGER_LSB + DUTY_ACT_INTEGER_W - 1 downto DUTY_ACT_INTEGER_LSB)
      <= duty_act_integer;
    raw_in_rd <= (others => '0');
    raw_in_rd(RAW_IN_EXT_CMP_LSB)   <= raw_in_ext_cmp;
    raw_in_rd(RAW_IN_OCP_N_LSB)     <= raw_in_ocp_n;
    raw_in_rd(RAW_IN_HW_KILL_N_LSB) <= raw_in_hw_kill_n;
    raw_in_rd(RAW_IN_TEST_MODE_LSB) <= raw_in_test_mode;
  end process;

  process (clk, rst_n)
    variable lock_open : boolean;   -- a locked register may be written now
  begin
    if rst_n = '0' then
      key_ok       <= '0';
      en_q         <= CTRL_RESET(CTRL_ENABLE_LSB);
      scratch_q    <= rst(SCRATCH_RESET, SCRATCH_LEN);
      ctrl_q       <= rst(CTRL_RESET, CTRL_LEN);
      flags_q      <= rst(STATUS_RESET, STATUS_FLAGS);
      period_w     <= rst(PWM_PERIOD_RESET, PERIOD_LEN);
      duty_buck_w  <= rst(DUTY_BUCK_RESET, DUTY_BUCK_LEN);
      duty_boost_w <= rst(DUTY_BOOST_RESET, DUTY_BOOST_LEN);
      deadtime_w   <= rst(DEADTIME_RESET, DEADTIME_LEN);
      mode_hyst_q  <= rst(MODE_HYST_RESET, MODE_HYST_LEN);
      wdog_max_q   <= rst(WDOG_MAX_RESET, WDOG_LEN);
      vset_q       <= rst(VSET_RESET, vset_q'length);
      iset_q       <= rst(ISET_RESET, iset_q'length);
      kp_v_q       <= rst(KP_V_RESET, kp_v_q'length);
      ki_v_q       <= rst(KI_V_RESET, ki_v_q'length);
      kp_i_q       <= rst(KP_I_RESET, kp_i_q'length);
      ki_i_q       <= rst(KI_I_RESET, ki_i_q'length);
      gain_boost_q <= rst(GAIN_BOOST_RESET, gain_boost_q'length);
      int_limit_q  <= rst(INT_LIMIT_RESET, int_limit_q'length);
      ss_rate_q    <= rst(SS_RATE_RESET, ss_rate_q'length);
      ovp_lim_q    <= rst(OVP_LIM_RESET, ovp_lim_q'length);
      uvp_lim_q    <= rst(UVP_LIM_RESET, uvp_lim_q'length);
      ocp_lim_q    <= rst(OCP_LIM_RESET, ocp_lim_q'length);
      adc_cfg_q    <= rst(ADC_CFG_RESET, ADC_CFG_LEN);
      puf_ctrl_q   <= rst(PUF_CTRL_RESET, PUF_CTRL_LEN);
      dbg_mux_q    <= rst(DBG_MUX_RESET, dbg_mux_q'length);
      period_a     <= rst(PWM_PERIOD_RESET, PERIOD_LEN);
      duty_buck_a  <= rst(DUTY_BUCK_RESET, DUTY_BUCK_LEN);
      duty_boost_a <= rst(DUTY_BOOST_RESET, DUTY_BOOST_LEN);
      deadtime_a   <= rst(DEADTIME_RESET, DEADTIME_LEN);
      rd_data      <= (others => '0');
    elsif rising_edge(clk) then
      -- STATUS flags: set wins over a W1C clear in the same clk.
      flags_q <= status_set(flags_q'range) or (flags_q and not clr);

      if wr_en = '1' then
        -- Every write reloads the unlock state, so only the write right after the key
        -- sees key_ok = 1.
        if addr = ADDR_LOCK and wr_data = UNLOCK_KEY then
          key_ok <= '1';
        else
          key_ok <= '0';
        end if;
        lock_open := en_q = '0' or key_ok = '1';

        case addr is
          when ADDR_SCRATCH    => scratch_q    <= wr_data(scratch_q'range);
          when ADDR_CTRL       =>
            ctrl_q <= wr_data(ctrl_q'range);
            en_q   <= wr_data(CTRL_ENABLE_LSB) and (key_ok or en_q);
          when ADDR_PWM_PERIOD => period_w     <= wr_data(period_w'range);
          when ADDR_DUTY_BUCK  => duty_buck_w  <= wr_data(duty_buck_w'range);
          when ADDR_DUTY_BOOST => duty_boost_w <= wr_data(duty_boost_w'range);
          when ADDR_DEADTIME   =>
            if lock_open or not DEADTIME_LOCKED then
              deadtime_w <= wr_data(deadtime_w'range);
            end if;
          when ADDR_MODE_HYST  => mode_hyst_q  <= wr_data(mode_hyst_q'range);
          when ADDR_WDOG_MAX   =>
            if lock_open or not WDOG_MAX_LOCKED then
              wdog_max_q <= wr_data(wdog_max_q'range);
            end if;
          when ADDR_VSET       => vset_q       <= wr_data(vset_q'range);
          when ADDR_ISET       => iset_q       <= wr_data(iset_q'range);
          when ADDR_KP_V       => kp_v_q       <= wr_data(kp_v_q'range);
          when ADDR_KI_V       => ki_v_q       <= wr_data(ki_v_q'range);
          when ADDR_KP_I       => kp_i_q       <= wr_data(kp_i_q'range);
          when ADDR_KI_I       => ki_i_q       <= wr_data(ki_i_q'range);
          when ADDR_GAIN_BOOST => gain_boost_q <= wr_data(gain_boost_q'range);
          when ADDR_INT_LIMIT  => int_limit_q  <= wr_data(int_limit_q'range);
          when ADDR_SS_RATE    => ss_rate_q    <= wr_data(ss_rate_q'range);
          when ADDR_OVP_LIM    => ovp_lim_q    <= wr_data(ovp_lim_q'range);
          when ADDR_UVP_LIM    => uvp_lim_q    <= wr_data(uvp_lim_q'range);
          when ADDR_OCP_LIM    => ocp_lim_q    <= wr_data(ocp_lim_q'range);
          when ADDR_ADC_CFG    => adc_cfg_q    <= wr_data(adc_cfg_q'range);
          when ADDR_PUF_CTRL   => puf_ctrl_q   <= wr_data(puf_ctrl_q'range);
          when ADDR_DBG_MUX    => dbg_mux_q    <= wr_data(dbg_mux_q'range);
          when others          => null;   -- RO, W1C (above), LOCK (key_ok), unmapped
        end case;
      end if;

      -- Shadow registers apply at the PWM period boundary.
      if period_end = '1' then
        period_a     <= period_w;
        duty_buck_a  <= duty_buck_w;
        duty_boost_a <= duty_boost_w;
        deadtime_a   <= deadtime_w;
      end if;

      if rd_en = '1' then
        case addr is
          when ADDR_ID         => rd_data <= ID_RESET;
          when ADDR_SCRATCH    => rd_data <= zx(scratch_q);
          when ADDR_CTRL       => rd_data <= zx(ctrl_rd);
          when ADDR_STATUS     => rd_data <= zx(flags_q) or (status_live and STATUS_RO_MASK);
          when ADDR_PWM_PERIOD => rd_data <= zx(period_w);
          when ADDR_DUTY_BUCK  => rd_data <= zx(duty_buck_w);
          when ADDR_DUTY_BOOST => rd_data <= zx(duty_boost_w);
          when ADDR_DEADTIME   => rd_data <= zx(deadtime_w);
          when ADDR_MODE_HYST  => rd_data <= zx(mode_hyst_q);
          when ADDR_WDOG_MAX   => rd_data <= zx(wdog_max_q);
          when ADDR_VSET       => rd_data <= zx(vset_q);
          when ADDR_ISET       => rd_data <= zx(iset_q);
          when ADDR_KP_V       => rd_data <= zx(kp_v_q);
          when ADDR_KI_V       => rd_data <= zx(ki_v_q);
          when ADDR_KP_I       => rd_data <= zx(kp_i_q);
          when ADDR_KI_I       => rd_data <= zx(ki_i_q);
          when ADDR_GAIN_BOOST => rd_data <= zx(gain_boost_q);
          when ADDR_INT_LIMIT  => rd_data <= zx(int_limit_q);
          when ADDR_SS_RATE    => rd_data <= zx(ss_rate_q);
          when ADDR_OVP_LIM    => rd_data <= zx(ovp_lim_q);
          when ADDR_UVP_LIM    => rd_data <= zx(uvp_lim_q);
          when ADDR_OCP_LIM    => rd_data <= zx(ocp_lim_q);
          when ADDR_ADC_CFG    => rd_data <= zx(adc_cfg_q);
          when ADDR_ADC_V      => rd_data <= zx(adc_v_code);
          when ADDR_ADC_I      => rd_data <= zx(adc_i_code);
          when ADDR_SAR_V      => rd_data <= zx(sar_v_code);
          when ADDR_SAR_I      => rd_data <= zx(sar_i_code);
          when ADDR_EXT_V      => rd_data <= zx(ext_v_code);
          when ADDR_EXT_I      => rd_data <= zx(ext_i_code);
          when ADDR_DUTY_ACT   => rd_data <= duty_act_rd;
          when ADDR_RAW_IN     => rd_data <= raw_in_rd;
          when ADDR_PUF_CTRL   => rd_data <= zx(puf_ctrl_q);
          when ADDR_PUF_CNT_A  => rd_data <= zx(puf_cnt_a_count);
          when ADDR_PUF_CNT_B  => rd_data <= zx(puf_cnt_b_count);
          when ADDR_PUF_RESP   => rd_data <= zx(puf_resp_resp);
          when ADDR_DBG_MUX    => rd_data <= zx(dbg_mux_q);
          when others          => rd_data <= (others => '0');   -- LOCK (WO), unmapped
        end case;
      end if;
    end if;
  end process;

  -- CTRL with the accepted enable bit in place.
  process (all)
  begin
    ctrl_rd <= ctrl_q;
    ctrl_rd(CTRL_ENABLE_LSB) <= en_q;
  end process;

  enabled              <= en_q;
  scratch_value        <= scratch_q(SCRATCH_VALUE_LSB + SCRATCH_VALUE_W - 1 downto SCRATCH_VALUE_LSB);
  ctrl_mode_force      <= ctrl_q(CTRL_MODE_FORCE_LSB + CTRL_MODE_FORCE_W - 1 downto CTRL_MODE_FORCE_LSB);
  ctrl_loop_en         <= ctrl_q(CTRL_LOOP_EN_LSB);
  ctrl_adc_sel         <= ctrl_q(CTRL_ADC_SEL_LSB);
  ctrl_dither_en       <= ctrl_q(CTRL_DITHER_EN_LSB);
  ctrl_puf_en          <= ctrl_q(CTRL_PUF_EN_LSB);
  pwm_period_period    <= period_a(PWM_PERIOD_PERIOD_LSB + PWM_PERIOD_PERIOD_W - 1 downto PWM_PERIOD_PERIOD_LSB);
  duty_buck_dither     <= duty_buck_a(DUTY_BUCK_DITHER_LSB + DUTY_BUCK_DITHER_W - 1 downto DUTY_BUCK_DITHER_LSB);
  duty_buck_integer    <= duty_buck_a(DUTY_BUCK_INTEGER_LSB + DUTY_BUCK_INTEGER_W - 1 downto DUTY_BUCK_INTEGER_LSB);
  duty_boost_dither    <= duty_boost_a(DUTY_BOOST_DITHER_LSB + DUTY_BOOST_DITHER_W - 1 downto DUTY_BOOST_DITHER_LSB);
  duty_boost_integer   <= duty_boost_a(DUTY_BOOST_INTEGER_LSB + DUTY_BOOST_INTEGER_W - 1 downto DUTY_BOOST_INTEGER_LSB);
  deadtime_rise        <= deadtime_a(DEADTIME_RISE_LSB + DEADTIME_RISE_W - 1 downto DEADTIME_RISE_LSB);
  deadtime_fall        <= deadtime_a(DEADTIME_FALL_LSB + DEADTIME_FALL_W - 1 downto DEADTIME_FALL_LSB);
  mode_hyst_buck_bb    <= mode_hyst_q(MODE_HYST_BUCK_BB_LSB + MODE_HYST_BUCK_BB_W - 1 downto MODE_HYST_BUCK_BB_LSB);
  mode_hyst_bb_boost   <= mode_hyst_q(MODE_HYST_BB_BOOST_LSB + MODE_HYST_BB_BOOST_W - 1 downto MODE_HYST_BB_BOOST_LSB);
  wdog_max_max_on      <= wdog_max_q(WDOG_MAX_MAX_ON_LSB + WDOG_MAX_MAX_ON_W - 1 downto WDOG_MAX_MAX_ON_LSB);
  vset_code            <= vset_q when unsigned(vset_q) <= unsigned(ovp_lim_q) else ovp_lim_q;
  iset_code            <= iset_q;
  kp_v_gain            <= kp_v_q;
  ki_v_gain            <= ki_v_q;
  kp_i_gain            <= kp_i_q;
  ki_i_gain            <= ki_i_q;
  gain_boost_scale     <= gain_boost_q;
  int_limit_limit      <= int_limit_q;
  ss_rate_step         <= ss_rate_q;
  ovp_lim_code         <= ovp_lim_q;
  uvp_lim_code         <= uvp_lim_q;
  ocp_lim_code         <= ocp_lim_q;
  adc_cfg_sample_point <= adc_cfg_q(ADC_CFG_SAMPLE_POINT_LSB + ADC_CFG_SAMPLE_POINT_W - 1 downto ADC_CFG_SAMPLE_POINT_LSB);
  adc_cfg_sar_div      <= adc_cfg_q(ADC_CFG_SAR_DIV_LSB + ADC_CFG_SAR_DIV_W - 1 downto ADC_CFG_SAR_DIV_LSB);
  adc_cfg_ch_en        <= adc_cfg_q(ADC_CFG_CH_EN_LSB + ADC_CFG_CH_EN_W - 1 downto ADC_CFG_CH_EN_LSB);
  puf_ctrl_start       <= puf_ctrl_q(PUF_CTRL_START_LSB);
  puf_ctrl_pair_sel    <= puf_ctrl_q(PUF_CTRL_PAIR_SEL_LSB + PUF_CTRL_PAIR_SEL_W - 1 downto PUF_CTRL_PAIR_SEL_LSB);
  puf_ctrl_gate_time   <= puf_ctrl_q(PUF_CTRL_GATE_TIME_LSB + PUF_CTRL_GATE_TIME_W - 1 downto PUF_CTRL_GATE_TIME_LSB);
  dbg_mux_sel          <= dbg_mux_q;
end architecture rtl;
