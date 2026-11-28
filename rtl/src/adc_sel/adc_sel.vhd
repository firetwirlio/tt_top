-- Loop ADC source select and V/I pairing (draft contract: docs/ai/contract-drafts/adc_sel.md,
-- D-20261117-sar-vout-only). Vout comes from the SAR (left-aligned to 12 bits, low bits 0)
-- when adc_sel = 0, or from the external ADC when adc_sel = 1. Iout always comes from the
-- external ADC.
--
-- A V event (sar_valid or ext_valid, per adc_sel) and an I event (ext_valid) each set a
-- fresh flag. The clk edge that sees the second of the two (flag already set, or event now)
-- loads adc_v/adc_i from the upstream held codes and raises pair_valid for one clk, so
-- pair_valid is exactly 1 clk after the second event; both flags clear. A change of adc_sel
-- clears both flags and adc_valid and drops any event in that clk, so a pair never mixes
-- events from before and after the change.
library ieee;
use ieee.std_logic_1164.all;
use work.regmap_pkg.all;

entity adc_sel is
  port (
    clk        : in  std_logic;
    rst_n      : in  std_logic;
    adc_sel    : in  std_logic;
    sar_code   : in  std_logic_vector(SAR_V_CODE_W - 1 downto 0);
    sar_valid  : in  std_logic;
    ext_v      : in  std_logic_vector(EXT_V_CODE_W - 1 downto 0);
    ext_i      : in  std_logic_vector(EXT_I_CODE_W - 1 downto 0);
    ext_valid  : in  std_logic;
    adc_v      : out std_logic_vector(ADC_V_CODE_W - 1 downto 0);
    adc_i      : out std_logic_vector(ADC_I_CODE_W - 1 downto 0);
    pair_valid : out std_logic;
    adc_valid  : out std_logic
  );
end entity adc_sel;

architecture rtl of adc_sel is
  constant PAD : std_logic_vector(ADC_V_CODE_W - SAR_V_CODE_W - 1 downto 0) := (others => '0');

  signal sel_d    : std_logic;
  signal v_f, i_f : std_logic;
  signal v_ev     : std_logic;
  signal v_sel    : std_logic_vector(ADC_V_CODE_W - 1 downto 0);
begin
  v_ev  <= sar_valid when adc_sel = '0' else ext_valid;
  v_sel <= sar_code & PAD when adc_sel = '0' else ext_v;

  process (clk, rst_n)
  begin
    if rst_n = '0' then
      sel_d      <= '0';
      v_f        <= '0';
      i_f        <= '0';
      adc_v      <= (others => '0');
      adc_i      <= (others => '0');
      pair_valid <= '0';
      adc_valid  <= '0';
    elsif rising_edge(clk) then
      sel_d      <= adc_sel;
      pair_valid <= '0';
      if adc_sel /= sel_d then
        v_f       <= '0';
        i_f       <= '0';
        adc_valid <= '0';
      elsif (v_f = '1' or v_ev = '1') and (i_f = '1' or ext_valid = '1') then
        v_f        <= '0';
        i_f        <= '0';
        adc_v      <= v_sel;
        adc_i      <= ext_i;
        pair_valid <= '1';
        adc_valid  <= '1';
      else
        v_f <= v_f or v_ev;
        i_f <= i_f or ext_valid;
      end if;
    end if;
  end process;
end architecture rtl;
