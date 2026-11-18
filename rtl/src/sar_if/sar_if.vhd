-- On-chip SAR handshake, channel 0 (Vout) only (draft contract: docs/ai/contract-drafts/sar_if.md,
-- D-20261117-sar-vout-only). The tt06 clock block times the SAR; the core only pulses its
-- ENABLE (sar_start) and waits for DONE. No SAR clock is generated here.
--
-- sample_strobe (idle, ch_en0 = 1) -> sar_start high for START_W clk from the next clk, and a
-- timeout counter starts. DONE and D<7:0> come in through 2-FF synchronizers. On a rising
-- edge of the synchronized DONE the code is captured one clk later: by then the data
-- synchronizer holds a sample taken one clk after DONE was first seen, so a D bit that
-- changes at the same instant as DONE can't be caught half-old (DONE is high >= 3 clk with
-- stable data). Worst case DONE rise to sar_valid is 4 clk. No DONE edge within SAR_TIMEOUT
-- clk -> back to idle with no sar_valid; sar_code keeps its value.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.regmap_pkg.all;

entity sar_if is
  generic (
    START_W     : positive := 1;
    SAR_TIMEOUT : positive := 64
  );
  port (
    clk           : in  std_logic;
    rst_n         : in  std_logic;
    sample_strobe : in  std_logic;
    ch_en0        : in  std_logic;
    sar_start     : out std_logic;
    sar_ch        : out std_logic;
    sar_done_raw  : in  std_logic;
    sar_data_raw  : in  std_logic_vector(SAR_V_CODE_W - 1 downto 0);
    sar_code      : out std_logic_vector(SAR_V_CODE_W - 1 downto 0);
    sar_valid     : out std_logic
  );
end entity sar_if;

architecture rtl of sar_if is
  -- Bits to count 0 .. n-1.
  function bits_for(n : positive) return positive is
    variable b : positive := 1;
  begin
    while 2 ** b < n loop
      b := b + 1;
    end loop;
    return b;
  end function;

  constant CNT_W : positive := bits_for(SAR_TIMEOUT);

  signal done_s, done_d : std_logic;
  signal data_s         : std_logic_vector(SAR_V_CODE_W - 1 downto 0);
  signal done_rise      : std_logic;
  signal busy           : std_logic;                     -- started, waiting for DONE
  signal cap            : std_logic;                     -- DONE edge seen: capture now
  signal cnt            : unsigned(CNT_W - 1 downto 0);  -- clk since sar_start rose
  signal start_q        : std_logic;
  signal code_q         : std_logic_vector(SAR_V_CODE_W - 1 downto 0);
begin
  assert START_W < SAR_TIMEOUT report "sar_if: START_W must be < SAR_TIMEOUT" severity failure;

  u_sync_done : entity work.sync2
    port map (clk => clk, rst_n => rst_n, d => sar_done_raw, q => done_s);

  g_sync_data : for i in sar_data_raw'range generate
    u_sync : entity work.sync2
      port map (clk => clk, rst_n => rst_n, d => sar_data_raw(i), q => data_s(i));
  end generate;

  done_rise <= done_s and not done_d;

  process (clk, rst_n)
  begin
    if rst_n = '0' then
      done_d    <= '0';
      busy      <= '0';
      cap       <= '0';
      cnt       <= (others => '0');
      start_q   <= '0';
      code_q    <= (others => '0');
      sar_valid <= '0';
    elsif rising_edge(clk) then
      done_d    <= done_s;
      cap       <= '0';
      sar_valid <= '0';

      if busy = '1' then
        cnt <= cnt + 1;
        if cnt + 1 >= START_W then
          start_q <= '0';
        end if;
        if done_rise = '1' then
          busy <= '0';
          cap  <= '1';
        elsif cnt = SAR_TIMEOUT - 1 then
          busy    <= '0';
          start_q <= '0';
        end if;
      elsif cap = '0' and sample_strobe = '1' and ch_en0 = '1' then
        busy    <= '1';
        cnt     <= (others => '0');
        start_q <= '1';
      end if;

      if cap = '1' then
        code_q    <= data_s;
        sar_valid <= '1';
      end if;
    end if;
  end process;

  sar_start <= start_q;
  sar_ch    <= '0';
  sar_code  <= code_q;
end architecture rtl;
