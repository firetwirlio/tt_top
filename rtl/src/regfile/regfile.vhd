-- Register storage and access rules for the 16-bit map
-- (contract: docs/ai/contract-drafts/regfile.md; fields: rtl/regmap/regmap.yaml).
-- Every address, reset value, mask and field position comes from work.regmap_pkg.
--
-- Storage: one register per RW register, only as wide as its fields (all RW fields in this
-- map are packed from bit 0; an elaboration assert checks that against the RW masks).
-- Bits outside a field read 0. RO registers read their input ports, ID reads ID_RESET,
-- LOCK and unmapped addresses read 0.
-- Reads: rd_data is registered on rd_en (valid 1 clk after rd_en) and held otherwise.
-- Shadow registers (PWM_PERIOD, DUTY_BUCK, DUTY_BOOST, DEADTIME): the written copy reads
-- back at once; the applied copy (output port) loads the written copy on period_end.
-- Unlock: key_ok = the previous write was LOCK <- UNLOCK_KEY. Every write reloads it, so
-- any other write cancels it; reads don't. CTRL.enable 0 -> 1 needs key_ok; 1 -> 0 never
-- does; rewriting CTRL with enable = 1 while already enabled keeps it enabled.
-- Locked registers (DEADTIME, WDOG_MAX) ignore writes while enabled unless key_ok.
-- STATUS: W1C flags set by status_set (set wins over a clear in the same clk), cleared by
-- writing 1. clear_strobes is combinational from the write (one clk, same clk as wr_en),
-- so a block that owns the matching sticky flag clears on the same edge. RO STATUS fields
-- read status_live.
-- VSET: reads back as written; the vset output is min(VSET, OVP_LIM) (D-20261117-vset-clamp).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.regmap_pkg.all;

entity regfile is
  port (
    clk           : in  std_logic;
    rst_n         : in  std_logic;
    -- spi_slave side
    wr_en         : in  std_logic;
    rd_en         : in  std_logic;
    addr          : in  std_logic_vector(REG_ADDR_W - 1 downto 0);
    wr_data       : in  std_logic_vector(REG_DATA_W - 1 downto 0);
    rd_data       : out std_logic_vector(REG_DATA_W - 1 downto 0);
    -- core side
    period_end    : in  std_logic;
    status_set    : in  std_logic_vector(REG_DATA_W - 1 downto 0);
    status_live   : in  std_logic_vector(REG_DATA_W - 1 downto 0);
    clear_strobes : out std_logic_vector(REG_DATA_W - 1 downto 0);
    enabled       : out std_logic;
    -- RO register values (field 0 of each, at bit 0)
    adc_v         : in  std_logic_vector(ADC_V_CODE_W - 1 downto 0);
    adc_i         : in  std_logic_vector(ADC_I_CODE_W - 1 downto 0);
    sar_v         : in  std_logic_vector(SAR_V_CODE_W - 1 downto 0);
    sar_i         : in  std_logic_vector(SAR_I_CODE_W - 1 downto 0);
    ext_v         : in  std_logic_vector(EXT_V_CODE_W - 1 downto 0);
    ext_i         : in  std_logic_vector(EXT_I_CODE_W - 1 downto 0);
    duty_act      : in  std_logic_vector(DUTY_ACT_INTEGER_LSB + DUTY_ACT_INTEGER_W - 1 downto 0);
    raw_in        : in  std_logic_vector(RAW_IN_TEST_MODE_LSB + RAW_IN_TEST_MODE_W - 1 downto 0);
    puf_cnt_a     : in  std_logic_vector(PUF_CNT_A_COUNT_W - 1 downto 0);
    puf_cnt_b     : in  std_logic_vector(PUF_CNT_B_COUNT_W - 1 downto 0);
    puf_resp      : in  std_logic_vector(PUF_RESP_RESP_W - 1 downto 0);
    -- Applied RW register values (register bits from 0 up to its top field)
    ctrl          : out std_logic_vector(CTRL_PUF_EN_LSB + CTRL_PUF_EN_W - 1 downto 0);
    pwm_period    : out std_logic_vector(PWM_PERIOD_PERIOD_W - 1 downto 0);
    duty_buck     : out std_logic_vector(DUTY_BUCK_INTEGER_LSB + DUTY_BUCK_INTEGER_W - 1 downto 0);
    duty_boost    : out std_logic_vector(DUTY_BOOST_INTEGER_LSB + DUTY_BOOST_INTEGER_W - 1 downto 0);
    deadtime      : out std_logic_vector(DEADTIME_FALL_LSB + DEADTIME_FALL_W - 1 downto 0);
    mode_hyst     : out std_logic_vector(MODE_HYST_BB_BOOST_LSB + MODE_HYST_BB_BOOST_W - 1 downto 0);
    wdog_max      : out std_logic_vector(WDOG_MAX_MAX_ON_W - 1 downto 0);
    vset          : out std_logic_vector(VSET_CODE_W - 1 downto 0);
    iset          : out std_logic_vector(ISET_CODE_W - 1 downto 0);
    kp_v          : out std_logic_vector(KP_V_GAIN_W - 1 downto 0);
    ki_v          : out std_logic_vector(KI_V_GAIN_W - 1 downto 0);
    kp_i          : out std_logic_vector(KP_I_GAIN_W - 1 downto 0);
    ki_i          : out std_logic_vector(KI_I_GAIN_W - 1 downto 0);
    gain_boost    : out std_logic_vector(GAIN_BOOST_SCALE_W - 1 downto 0);
    int_limit     : out std_logic_vector(INT_LIMIT_LIMIT_W - 1 downto 0);
    ss_rate       : out std_logic_vector(SS_RATE_STEP_W - 1 downto 0);
    ovp_lim       : out std_logic_vector(OVP_LIM_CODE_W - 1 downto 0);
    uvp_lim       : out std_logic_vector(UVP_LIM_CODE_W - 1 downto 0);
    ocp_lim       : out std_logic_vector(OCP_LIM_CODE_W - 1 downto 0);
    adc_cfg       : out std_logic_vector(ADC_CFG_CH_EN_LSB + ADC_CFG_CH_EN_W - 1 downto 0);
    puf_ctrl      : out std_logic_vector(PUF_CTRL_GATE_TIME_LSB + PUF_CTRL_GATE_TIME_W - 1 downto 0);
    dbg_mux       : out std_logic_vector(DBG_MUX_SEL_W - 1 downto 0)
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

  constant CTRL_W       : natural := ctrl'length;
  constant STATUS_FLAGS : natural := STATUS_FAULT_KILL_LSB + STATUS_FAULT_KILL_W;
  constant STATUS_RO_MASK : word :=
    field_mask(STATUS_MODE_CUR_LSB, STATUS_MODE_CUR_W) or
    field_mask(STATUS_CC_ACTIVE_LSB, STATUS_CC_ACTIVE_W) or
    field_mask(STATUS_SS_DONE_LSB, STATUS_SS_DONE_W) or
    field_mask(STATUS_ADC_VALID_LSB, STATUS_ADC_VALID_W);

  -- Written copies (read back), RW registers.
  signal key_ok       : std_logic;
  signal en_q         : std_logic;
  signal scratch_q    : std_logic_vector(SCRATCH_VALUE_W - 1 downto 0);
  signal ctrl_q       : std_logic_vector(CTRL_W - 1 downto 0);   -- bit CTRL_ENABLE_LSB unused, en_q holds it
  signal flags_q      : std_logic_vector(STATUS_FLAGS - 1 downto 0);
  signal period_w     : std_logic_vector(pwm_period'range);
  signal duty_buck_w  : std_logic_vector(duty_buck'range);
  signal duty_boost_w : std_logic_vector(duty_boost'range);
  signal deadtime_w   : std_logic_vector(deadtime'range);
  signal mode_hyst_q  : std_logic_vector(mode_hyst'range);
  signal wdog_max_q   : std_logic_vector(wdog_max'range);
  signal vset_q       : std_logic_vector(vset'range);
  signal iset_q       : std_logic_vector(iset'range);
  signal kp_v_q       : std_logic_vector(kp_v'range);
  signal ki_v_q       : std_logic_vector(ki_v'range);
  signal kp_i_q       : std_logic_vector(kp_i'range);
  signal ki_i_q       : std_logic_vector(ki_i'range);
  signal gain_boost_q : std_logic_vector(gain_boost'range);
  signal int_limit_q  : std_logic_vector(int_limit'range);
  signal ss_rate_q    : std_logic_vector(ss_rate'range);
  signal ovp_lim_q    : std_logic_vector(ovp_lim'range);
  signal uvp_lim_q    : std_logic_vector(uvp_lim'range);
  signal ocp_lim_q    : std_logic_vector(ocp_lim'range);
  signal adc_cfg_q    : std_logic_vector(adc_cfg'range);
  signal puf_ctrl_q   : std_logic_vector(puf_ctrl'range);
  signal dbg_mux_q    : std_logic_vector(dbg_mux'range);

  -- Applied copies of the shadow registers.
  signal period_a     : std_logic_vector(pwm_period'range);
  signal duty_buck_a  : std_logic_vector(duty_buck'range);
  signal duty_boost_a : std_logic_vector(duty_boost'range);
  signal deadtime_a   : std_logic_vector(deadtime'range);

  signal ctrl_rd      : std_logic_vector(CTRL_W - 1 downto 0);
  signal status_wr    : std_logic;
  signal clr          : std_logic_vector(STATUS_FLAGS - 1 downto 0);
begin
  -- The packed-from-bit-0 storage above relies on these.
  assert SCRATCH_RW_MASK    = low_mask(scratch_q'length)    severity failure;
  assert CTRL_RW_MASK       = low_mask(CTRL_W)              severity failure;
  assert STATUS_W1C_MASK    = low_mask(STATUS_FLAGS)        severity failure;
  assert PWM_PERIOD_RW_MASK = low_mask(period_w'length)     severity failure;
  assert DUTY_BUCK_RW_MASK  = low_mask(duty_buck_w'length)  severity failure;
  assert DUTY_BOOST_RW_MASK = low_mask(duty_boost_w'length) severity failure;
  assert DEADTIME_RW_MASK   = low_mask(deadtime_w'length)   severity failure;
  assert MODE_HYST_RW_MASK  = low_mask(mode_hyst_q'length)  severity failure;
  assert WDOG_MAX_RW_MASK   = low_mask(wdog_max_q'length)   severity failure;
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
  assert ADC_CFG_RW_MASK    = low_mask(adc_cfg_q'length)    severity failure;
  assert PUF_CTRL_RW_MASK   = low_mask(puf_ctrl_q'length)   severity failure;
  assert DBG_MUX_RW_MASK    = low_mask(dbg_mux_q'length)    severity failure;
  assert PWM_PERIOD_SHADOW and DUTY_BUCK_SHADOW and DUTY_BOOST_SHADOW and DEADTIME_SHADOW
    severity failure;

  status_wr <= '1' when wr_en = '1' and addr = ADDR_STATUS else '0';
  clr       <= wr_data(clr'range) when status_wr = '1' else (others => '0');
  clear_strobes <= zx(clr);

  process (clk, rst_n)
    variable lock_open : boolean;   -- a locked register may be written now
  begin
    if rst_n = '0' then
      key_ok       <= '0';
      en_q         <= CTRL_RESET(CTRL_ENABLE_LSB);
      scratch_q    <= rst(SCRATCH_RESET, scratch_q'length);
      ctrl_q       <= rst(CTRL_RESET, CTRL_W);
      flags_q      <= rst(STATUS_RESET, STATUS_FLAGS);
      period_w     <= rst(PWM_PERIOD_RESET, period_w'length);
      duty_buck_w  <= rst(DUTY_BUCK_RESET, duty_buck_w'length);
      duty_boost_w <= rst(DUTY_BOOST_RESET, duty_boost_w'length);
      deadtime_w   <= rst(DEADTIME_RESET, deadtime_w'length);
      mode_hyst_q  <= rst(MODE_HYST_RESET, mode_hyst_q'length);
      wdog_max_q   <= rst(WDOG_MAX_RESET, wdog_max_q'length);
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
      adc_cfg_q    <= rst(ADC_CFG_RESET, adc_cfg_q'length);
      puf_ctrl_q   <= rst(PUF_CTRL_RESET, puf_ctrl_q'length);
      dbg_mux_q    <= rst(DBG_MUX_RESET, dbg_mux_q'length);
      period_a     <= rst(PWM_PERIOD_RESET, period_a'length);
      duty_buck_a  <= rst(DUTY_BUCK_RESET, duty_buck_a'length);
      duty_boost_a <= rst(DUTY_BOOST_RESET, duty_boost_a'length);
      deadtime_a   <= rst(DEADTIME_RESET, deadtime_a'length);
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
          when ADDR_ADC_V      => rd_data <= zx(adc_v);
          when ADDR_ADC_I      => rd_data <= zx(adc_i);
          when ADDR_SAR_V      => rd_data <= zx(sar_v);
          when ADDR_SAR_I      => rd_data <= zx(sar_i);
          when ADDR_EXT_V      => rd_data <= zx(ext_v);
          when ADDR_EXT_I      => rd_data <= zx(ext_i);
          when ADDR_DUTY_ACT   => rd_data <= zx(duty_act);
          when ADDR_RAW_IN     => rd_data <= zx(raw_in);
          when ADDR_PUF_CTRL   => rd_data <= zx(puf_ctrl_q);
          when ADDR_PUF_CNT_A  => rd_data <= zx(puf_cnt_a);
          when ADDR_PUF_CNT_B  => rd_data <= zx(puf_cnt_b);
          when ADDR_PUF_RESP   => rd_data <= zx(puf_resp);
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

  enabled    <= en_q;
  ctrl       <= ctrl_rd;
  pwm_period <= period_a;
  duty_buck  <= duty_buck_a;
  duty_boost <= duty_boost_a;
  deadtime   <= deadtime_a;
  mode_hyst  <= mode_hyst_q;
  wdog_max   <= wdog_max_q;
  vset       <= vset_q when unsigned(vset_q) <= unsigned(ovp_lim_q) else ovp_lim_q;
  iset       <= iset_q;
  kp_v       <= kp_v_q;
  ki_v       <= ki_v_q;
  kp_i       <= kp_i_q;
  ki_i       <= ki_i_q;
  gain_boost <= gain_boost_q;
  int_limit  <= int_limit_q;
  ss_rate    <= ss_rate_q;
  ovp_lim    <= ovp_lim_q;
  uvp_lim    <= uvp_lim_q;
  ocp_lim    <= ocp_lim_q;
  adc_cfg    <= adc_cfg_q;
  puf_ctrl   <= puf_ctrl_q;
  dbg_mux    <= dbg_mux_q;
end architecture rtl;
