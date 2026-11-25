-- Digital OVP / UVP / OCP on the loop ADC codes (contract: docs/ai/contract-drafts/protect.md).
-- Each limit has a 1-bit history: "the previous valid sample was out of limit". A flag sets
-- when the current valid sample and the previous one are both out of limit (N = 2
-- consecutive samples, Blake 11-17), so a single out-of-limit sample never trips.
-- Flags are sticky. A clear strobe takes effect only while the condition is gone, where the
-- condition is the latest sample's comparison: this clk's sample when adc_valid = 1, else
-- the history bit. UVP compares only while uvp_arm = 1; uvp_arm = 0 also clears its history.
-- fault_out is a plain OR of the registered flags (no added latency).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity protect is
  port (
    clk           : in  std_logic;
    rst_n         : in  std_logic;
    adc_v         : in  std_logic_vector(11 downto 0);
    adc_i         : in  std_logic_vector(11 downto 0);
    adc_valid     : in  std_logic;
    ovp_lim       : in  std_logic_vector(11 downto 0);
    uvp_lim       : in  std_logic_vector(11 downto 0);
    ocp_lim       : in  std_logic_vector(11 downto 0);
    uvp_arm       : in  std_logic;
    clear_ovp     : in  std_logic;
    clear_uvp     : in  std_logic;
    clear_ocp_dig : in  std_logic;
    fault_ovp     : out std_logic;
    fault_uvp     : out std_logic;
    fault_ocp_dig : out std_logic;
    fault_out     : out std_logic
  );
end entity protect;

architecture rtl of protect is
  signal over_v, under_v, over_i      : std_logic;   -- this clk's comparisons
  signal hist_ovp, hist_uvp, hist_ocp : std_logic;   -- previous valid sample out of limit
  signal f_ovp, f_uvp, f_ocp          : std_logic;

  -- Next sticky flag: set on the 2nd consecutive out-of-limit sample; clear only when the
  -- latest sample (this one if valid, else the history) is in limit.
  function next_flag(flag, hist, cmp, valid, clr : std_logic) return std_logic is
    variable cond : std_logic;
  begin
    if valid = '1' then
      cond := cmp;
    else
      cond := hist;
    end if;
    if valid = '1' and cmp = '1' and hist = '1' then
      return '1';
    elsif clr = '1' and cond = '0' then
      return '0';
    else
      return flag;
    end if;
  end function;
begin
  over_v  <= '1' when unsigned(adc_v) > unsigned(ovp_lim) else '0';
  over_i  <= '1' when unsigned(adc_i) > unsigned(ocp_lim) else '0';
  under_v <= '1' when uvp_arm = '1' and unsigned(adc_v) < unsigned(uvp_lim) else '0';

  process (clk, rst_n)
  begin
    if rst_n = '0' then
      hist_ovp <= '0';
      hist_uvp <= '0';
      hist_ocp <= '0';
      f_ovp    <= '0';
      f_uvp    <= '0';
      f_ocp    <= '0';
    elsif rising_edge(clk) then
      f_ovp <= next_flag(f_ovp, hist_ovp, over_v, adc_valid, clear_ovp);
      f_ocp <= next_flag(f_ocp, hist_ocp, over_i, adc_valid, clear_ocp_dig);
      f_uvp <= next_flag(f_uvp, hist_uvp, under_v, adc_valid, clear_uvp);
      if adc_valid = '1' then
        hist_ovp <= over_v;
        hist_ocp <= over_i;
        hist_uvp <= under_v;
      end if;
      if uvp_arm = '0' then
        hist_uvp <= '0';
      end if;
    end if;
  end process;

  fault_ovp     <= f_ovp;
  fault_uvp     <= f_uvp;
  fault_ocp_dig <= f_ocp;
  fault_out     <= f_ovp or f_uvp or f_ocp;
end architecture rtl;
