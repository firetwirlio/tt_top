-- Register storage and access rules for the 16-bit map
-- (contract: docs/ai/contract-drafts/regfile.md; fields: rtl/regmap/regmap.yaml).
-- Every address, reset value, mask and field position comes from work.regmap_pkg.
--
-- Ports (pinned 2026-11-17): one port per field, <reg>_<field> in lower case, field width.
-- RO fields are inputs (every RO register except ID and STATUS), RW fields are outputs
-- (the applied copy for shadow registers). CTRL.enable is the `enabled` port. 1-bit fields
-- are std_logic, wider ones std_logic_vector(W-1 downto 0).
--
-- Storage: one register per RW register, only as wide as its fields. CTRL holds two bits
-- (enable, dither_en at bit 5). WDOG_MAX and the three limits hold one 8-bit field at
-- bits 11:4 (D-20261125-area-cuts-round3); every other RW register is packed from bit 0
-- (elaboration asserts check both against the RW masks). Bits outside a field read 0. RO
-- registers read their input ports, ID reads ID_RESET, LOCK and unmapped addresses read 0.
-- Reads: rd_data is registered on rd_en (valid 1 clk after rd_en) and held otherwise.
-- Shadow registers (PWM_PERIOD, DUTY_BUCK, DUTY_BOOST, DEADTIME): the regfile drives the
-- written copy; dpwm captures it at the start of each period (REQ-dpwm-07), which is the
-- period-boundary apply. No second copy here (D-20261120-area-cuts-round2).
-- Unlock: key_ok = the previous write was LOCK <- UNLOCK_KEY. Every write reloads it, so
-- any other write cancels it; reads don't. CTRL.enable 0 -> 1 needs key_ok; 1 -> 0 never
-- does; rewriting CTRL with enable = 1 while already enabled keeps it enabled.
-- Locked registers (DEADTIME, WDOG_MAX) ignore writes while enabled unless key_ok.
-- STATUS (D-20261118-area-cuts): the W1C bits read status_flags, the owners' latched flags;
-- the regfile stores no copy. Writing 1 to a W1C bit gives one clk of clear_strobes on it,
-- combinational from the write (same clk as wr_en), so the owner clears on that edge. Any
-- W1C status_flags bit = 1 clears enabled on the next clk, over a CTRL write in the same
-- clk; enabling again needs the key. STATUS has no RO fields (D-20261120-area-cuts-round2).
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
    status_flags          : in  std_logic_vector(REG_DATA_W - 1 downto 0);
    clear_strobes         : out std_logic_vector(REG_DATA_W - 1 downto 0);
    enabled               : out std_logic;
    -- RO fields
    sar_v_code            : in  std_logic_vector(SAR_V_CODE_W - 1 downto 0);
    ext_v_code            : in  std_logic_vector(EXT_V_CODE_W - 1 downto 0);
    ext_i_code            : in  std_logic_vector(EXT_I_CODE_W - 1 downto 0);
    raw_in_ext_cmp        : in  std_logic;
    raw_in_ocp_n          : in  std_logic;
    raw_in_hw_kill_n      : in  std_logic;
    raw_in_test_mode      : in  std_logic;
    -- RW fields
    ctrl_dither_en        : out std_logic;
    pwm_period_period     : out std_logic_vector(PWM_PERIOD_PERIOD_W - 1 downto 0);
    duty_buck_dither      : out std_logic_vector(DUTY_BUCK_DITHER_W - 1 downto 0);
    duty_buck_integer     : out std_logic_vector(DUTY_BUCK_INTEGER_W - 1 downto 0);
    duty_boost_dither     : out std_logic_vector(DUTY_BOOST_DITHER_W - 1 downto 0);
    duty_boost_integer    : out std_logic_vector(DUTY_BOOST_INTEGER_W - 1 downto 0);
    deadtime_rise         : out std_logic_vector(DEADTIME_RISE_W - 1 downto 0);
    deadtime_fall         : out std_logic_vector(DEADTIME_FALL_W - 1 downto 0);
    wdog_max_max_on       : out std_logic_vector(WDOG_MAX_MAX_ON_W - 1 downto 0);
    ovp_lim_code          : out std_logic_vector(OVP_LIM_CODE_W - 1 downto 0);
    uvp_lim_code          : out std_logic_vector(UVP_LIM_CODE_W - 1 downto 0);
    ocp_lim_code          : out std_logic_vector(OCP_LIM_CODE_W - 1 downto 0);
    adc_cfg_sample_point  : out std_logic_vector(ADC_CFG_SAMPLE_POINT_W - 1 downto 0);
    adc_cfg_sar_div       : out std_logic_vector(ADC_CFG_SAR_DIV_W - 1 downto 0);
    adc_cfg_ch_en         : out std_logic_vector(ADC_CFG_CH_EN_W - 1 downto 0)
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

  -- Zero-extend v (bit 0 at bit 0) to a word.
  function zx(v : std_logic_vector) return word is
    variable r : word := (others => '0');
  begin
    r(v'length - 1 downto 0) := v;
    return r;
  end function;

  -- v placed at bit lsb of a word.
  function place(v : std_logic_vector; lsb : natural) return word is
    variable r : word := (others => '0');
  begin
    r(lsb + v'length - 1 downto lsb) := v;
    return r;
  end function;

  -- Mask of one field.
  function field_mask(lsb, w : natural) return word is
  begin
    return place((w - 1 downto 0 => '1'), lsb);
  end function;

  -- Low w bits of the register reset value.
  function rst(r : word; w : natural) return std_logic_vector is
  begin
    return r(w - 1 downto 0);
  end function;

  -- Register widths: bit 0 up to the top field.
  constant STATUS_W1C_LEN : natural := STATUS_FAULT_KILL_LSB + STATUS_FAULT_KILL_W;
  constant PERIOD_LEN     : natural := PWM_PERIOD_PERIOD_LSB + PWM_PERIOD_PERIOD_W;
  constant DUTY_BUCK_LEN  : natural := DUTY_BUCK_INTEGER_LSB + DUTY_BUCK_INTEGER_W;
  constant DUTY_BOOST_LEN : natural := DUTY_BOOST_INTEGER_LSB + DUTY_BOOST_INTEGER_W;
  constant DEADTIME_LEN   : natural := DEADTIME_FALL_LSB + DEADTIME_FALL_W;
  constant ADC_CFG_LEN    : natural := ADC_CFG_CH_EN_LSB + ADC_CFG_CH_EN_W;

  constant CTRL_MASK : word := (CTRL_ENABLE_LSB => '1', CTRL_DITHER_EN_LSB => '1', others => '0');

  -- Written copies (read back), RW registers.
  signal key_ok       : std_logic;
  signal en_q         : std_logic;
  signal dither_q     : std_logic;
  signal period_w     : std_logic_vector(PERIOD_LEN - 1 downto 0);
  signal duty_buck_w  : std_logic_vector(DUTY_BUCK_LEN - 1 downto 0);
  signal duty_boost_w : std_logic_vector(DUTY_BOOST_LEN - 1 downto 0);
  signal deadtime_w   : std_logic_vector(DEADTIME_LEN - 1 downto 0);
  signal wdog_max_q   : std_logic_vector(WDOG_MAX_MAX_ON_W - 1 downto 0);
  signal ovp_lim_q    : std_logic_vector(OVP_LIM_CODE_W - 1 downto 0);
  signal uvp_lim_q    : std_logic_vector(UVP_LIM_CODE_W - 1 downto 0);
  signal ocp_lim_q    : std_logic_vector(OCP_LIM_CODE_W - 1 downto 0);
  signal adc_cfg_q    : std_logic_vector(ADC_CFG_LEN - 1 downto 0);

  signal ctrl_rd      : word;
  signal raw_in_rd    : word;
  signal status_wr    : std_logic;
  signal clr          : std_logic_vector(STATUS_W1C_LEN - 1 downto 0);
  signal any_flag     : std_logic;
begin
  -- The packed-from-bit-0 storage above relies on these.
  assert CTRL_RW_MASK       = CTRL_MASK                       severity failure;
  assert STATUS_W1C_MASK    = low_mask(STATUS_W1C_LEN)        severity failure;
  assert PWM_PERIOD_RW_MASK = low_mask(PERIOD_LEN)            severity failure;
  assert DUTY_BUCK_RW_MASK  = low_mask(DUTY_BUCK_LEN)         severity failure;
  assert DUTY_BOOST_RW_MASK = low_mask(DUTY_BOOST_LEN)        severity failure;
  assert DEADTIME_RW_MASK   = low_mask(DEADTIME_LEN)          severity failure;
  assert WDOG_MAX_RW_MASK   = field_mask(WDOG_MAX_MAX_ON_LSB, WDOG_MAX_MAX_ON_W) severity failure;
  assert OVP_LIM_RW_MASK    = field_mask(OVP_LIM_CODE_LSB, OVP_LIM_CODE_W)     severity failure;
  assert UVP_LIM_RW_MASK    = field_mask(UVP_LIM_CODE_LSB, UVP_LIM_CODE_W)     severity failure;
  assert OCP_LIM_RW_MASK    = field_mask(OCP_LIM_CODE_LSB, OCP_LIM_CODE_W)     severity failure;
  assert ADC_CFG_RW_MASK    = low_mask(ADC_CFG_LEN)           severity failure;
  assert PWM_PERIOD_SHADOW and DUTY_BUCK_SHADOW and DUTY_BOOST_SHADOW and DEADTIME_SHADOW
    severity failure;

  status_wr <= '1' when wr_en = '1' and addr = ADDR_STATUS else '0';
  clr       <= wr_data(clr'range) when status_wr = '1' else (others => '0');
  clear_strobes <= zx(clr);
  -- Any latched fault flag (STATUS W1C positions) drops enable on the next clk.
  any_flag  <= or (status_flags and STATUS_W1C_MASK);

  process (all)
  begin
    ctrl_rd <= (others => '0');
    ctrl_rd(CTRL_ENABLE_LSB)    <= en_q;
    ctrl_rd(CTRL_DITHER_EN_LSB) <= dither_q;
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
      dither_q     <= CTRL_RESET(CTRL_DITHER_EN_LSB);
      period_w     <= rst(PWM_PERIOD_RESET, PERIOD_LEN);
      duty_buck_w  <= rst(DUTY_BUCK_RESET, DUTY_BUCK_LEN);
      duty_boost_w <= rst(DUTY_BOOST_RESET, DUTY_BOOST_LEN);
      deadtime_w   <= rst(DEADTIME_RESET, DEADTIME_LEN);
      wdog_max_q   <= WDOG_MAX_RESET(WDOG_MAX_MAX_ON_LSB + WDOG_MAX_MAX_ON_W - 1 downto WDOG_MAX_MAX_ON_LSB);
      ovp_lim_q    <= OVP_LIM_RESET(OVP_LIM_CODE_LSB + OVP_LIM_CODE_W - 1 downto OVP_LIM_CODE_LSB);
      uvp_lim_q    <= UVP_LIM_RESET(UVP_LIM_CODE_LSB + UVP_LIM_CODE_W - 1 downto UVP_LIM_CODE_LSB);
      ocp_lim_q    <= OCP_LIM_RESET(OCP_LIM_CODE_LSB + OCP_LIM_CODE_W - 1 downto OCP_LIM_CODE_LSB);
      adc_cfg_q    <= rst(ADC_CFG_RESET, ADC_CFG_LEN);
      rd_data      <= (others => '0');
    elsif rising_edge(clk) then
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
          when ADDR_CTRL       =>
            dither_q <= wr_data(CTRL_DITHER_EN_LSB);
            en_q     <= wr_data(CTRL_ENABLE_LSB) and (key_ok or en_q);
          when ADDR_PWM_PERIOD => period_w     <= wr_data(period_w'range);
          when ADDR_DUTY_BUCK  => duty_buck_w  <= wr_data(duty_buck_w'range);
          when ADDR_DUTY_BOOST => duty_boost_w <= wr_data(duty_boost_w'range);
          when ADDR_DEADTIME   =>
            if lock_open or not DEADTIME_LOCKED then
              deadtime_w <= wr_data(deadtime_w'range);
            end if;
          when ADDR_WDOG_MAX   =>
            if lock_open or not WDOG_MAX_LOCKED then
              wdog_max_q <= wr_data(WDOG_MAX_MAX_ON_LSB + WDOG_MAX_MAX_ON_W - 1 downto WDOG_MAX_MAX_ON_LSB);
            end if;
          when ADDR_OVP_LIM    => ovp_lim_q    <= wr_data(OVP_LIM_CODE_LSB + OVP_LIM_CODE_W - 1 downto OVP_LIM_CODE_LSB);
          when ADDR_UVP_LIM    => uvp_lim_q    <= wr_data(UVP_LIM_CODE_LSB + UVP_LIM_CODE_W - 1 downto UVP_LIM_CODE_LSB);
          when ADDR_OCP_LIM    => ocp_lim_q    <= wr_data(OCP_LIM_CODE_LSB + OCP_LIM_CODE_W - 1 downto OCP_LIM_CODE_LSB);
          when ADDR_ADC_CFG    => adc_cfg_q    <= wr_data(adc_cfg_q'range);
          when others          => null;   -- RO, W1C (above), LOCK (key_ok), unmapped
        end case;
      end if;

      -- A latched fault clears enable and wins over a CTRL write in the same clk
      -- (REQ-regfile-12); re-enabling then needs the key again.
      if any_flag = '1' then
        en_q <= '0';
      end if;

      if rd_en = '1' then
        case addr is
          when ADDR_ID         => rd_data <= ID_RESET;
          when ADDR_CTRL       => rd_data <= ctrl_rd;
          when ADDR_STATUS     => rd_data <= status_flags and STATUS_W1C_MASK;
          when ADDR_PWM_PERIOD => rd_data <= zx(period_w);
          when ADDR_DUTY_BUCK  => rd_data <= zx(duty_buck_w);
          when ADDR_DUTY_BOOST => rd_data <= zx(duty_boost_w);
          when ADDR_DEADTIME   => rd_data <= zx(deadtime_w);
          when ADDR_WDOG_MAX   => rd_data <= place(wdog_max_q, WDOG_MAX_MAX_ON_LSB);
          when ADDR_OVP_LIM    => rd_data <= place(ovp_lim_q, OVP_LIM_CODE_LSB);
          when ADDR_UVP_LIM    => rd_data <= place(uvp_lim_q, UVP_LIM_CODE_LSB);
          when ADDR_OCP_LIM    => rd_data <= place(ocp_lim_q, OCP_LIM_CODE_LSB);
          when ADDR_ADC_CFG    => rd_data <= zx(adc_cfg_q);
          when ADDR_SAR_V      => rd_data <= zx(sar_v_code);
          when ADDR_EXT_V      => rd_data <= zx(ext_v_code);
          when ADDR_EXT_I      => rd_data <= zx(ext_i_code);
          when ADDR_RAW_IN     => rd_data <= raw_in_rd;
          when others          => rd_data <= (others => '0');   -- LOCK (WO), removed, unmapped
        end case;
      end if;
    end if;
  end process;

  enabled              <= en_q;
  ctrl_dither_en       <= dither_q;
  pwm_period_period    <= period_w(PWM_PERIOD_PERIOD_LSB + PWM_PERIOD_PERIOD_W - 1 downto PWM_PERIOD_PERIOD_LSB);
  duty_buck_dither     <= duty_buck_w(DUTY_BUCK_DITHER_LSB + DUTY_BUCK_DITHER_W - 1 downto DUTY_BUCK_DITHER_LSB);
  duty_buck_integer    <= duty_buck_w(DUTY_BUCK_INTEGER_LSB + DUTY_BUCK_INTEGER_W - 1 downto DUTY_BUCK_INTEGER_LSB);
  duty_boost_dither    <= duty_boost_w(DUTY_BOOST_DITHER_LSB + DUTY_BOOST_DITHER_W - 1 downto DUTY_BOOST_DITHER_LSB);
  duty_boost_integer   <= duty_boost_w(DUTY_BOOST_INTEGER_LSB + DUTY_BOOST_INTEGER_W - 1 downto DUTY_BOOST_INTEGER_LSB);
  deadtime_rise        <= deadtime_w(DEADTIME_RISE_LSB + DEADTIME_RISE_W - 1 downto DEADTIME_RISE_LSB);
  deadtime_fall        <= deadtime_w(DEADTIME_FALL_LSB + DEADTIME_FALL_W - 1 downto DEADTIME_FALL_LSB);
  wdog_max_max_on      <= wdog_max_q;
  ovp_lim_code         <= ovp_lim_q;
  uvp_lim_code         <= uvp_lim_q;
  ocp_lim_code         <= ocp_lim_q;
  adc_cfg_sample_point <= adc_cfg_q(ADC_CFG_SAMPLE_POINT_LSB + ADC_CFG_SAMPLE_POINT_W - 1 downto ADC_CFG_SAMPLE_POINT_LSB);
  adc_cfg_sar_div      <= adc_cfg_q(ADC_CFG_SAR_DIV_LSB + ADC_CFG_SAR_DIV_W - 1 downto ADC_CFG_SAR_DIV_LSB);
  adc_cfg_ch_en        <= adc_cfg_q(ADC_CFG_CH_EN_LSB + ADC_CFG_CH_EN_W - 1 downto ADC_CFG_CH_EN_LSB);
end architecture rtl;
