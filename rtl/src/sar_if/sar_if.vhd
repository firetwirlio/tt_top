-- On-chip SAR handshake, channel 0 (Vout) only (contract: docs/contracts/sar_if.md,
-- D-20261118-sar-handshake).
--
-- sar_start (the SAR ENABLE) is a registered copy of ch_en0. sar_clk (the SAR CKS) is a
-- registered data output that idles high (sampling). An accepted sample_strobe (ch_en0 = 1,
-- block idle) drives it low from the next clk for T_LOW = 16 + 2 * sar_div clk (sar_div
-- sampled at the strobe), while the SAR converts. No flip-flop is clocked by sar_clk.
--
-- One counter, cnt = clk since sar_clk fell, times both the low phase and the DONE timeout.
-- DONE and D<7:0> come in through 2-FF synchronizers. On the first rising edge of the
-- synchronized DONE while waiting, the code is captured one clk later: by then the data
-- synchronizer holds a sample taken one clk after DONE was first seen, so a D bit that
-- changes at the same instant as DONE can't be caught half-old. sar_code = data XOR
-- CODE_XOR. Worst case DONE rise to sar_valid is 4 clk. No DONE edge within SAR_TIMEOUT clk
-- of the sar_clk fall -> stop waiting, no sar_valid, sar_code keeps its value.
-- The block is busy while the low phase runs, while it waits for DONE, and on the capture
-- clk; a sample_strobe while busy is ignored.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.regmap_pkg.all;

entity sar_if is
  generic (
    CODE_XOR    : natural range 0 to 255 := 16#7F#;
    SAR_TIMEOUT : positive := 64
  );
  port (
    clk           : in  std_logic;
    rst_n         : in  std_logic;
    sample_strobe : in  std_logic;
    ch_en0        : in  std_logic;
    sar_div       : in  std_logic_vector(ADC_CFG_SAR_DIV_W - 1 downto 0);
    sar_start     : out std_logic;
    sar_clk       : out std_logic;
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
  constant XORV  : std_logic_vector(SAR_V_CODE_W - 1 downto 0) :=
    std_logic_vector(to_unsigned(CODE_XOR, SAR_V_CODE_W));

  signal done_s, done_d : std_logic;
  signal data_s         : std_logic_vector(SAR_V_CODE_W - 1 downto 0);
  signal done_rise      : std_logic;
  signal clk_q          : std_logic;                     -- sar_clk; 0 = low phase
  signal wait_q         : std_logic;                     -- waiting for DONE
  signal cap            : std_logic;                     -- DONE edge seen: capture now
  signal cnt            : unsigned(CNT_W - 1 downto 0);  -- clk since sar_clk fell
  signal div_q          : unsigned(3 downto 0);          -- sar_div of this conversion
  signal start_q        : std_logic;
  signal code_q         : std_logic_vector(SAR_V_CODE_W - 1 downto 0);
  signal low_end        : boolean;                       -- last clk of the low phase
begin
  assert SAR_TIMEOUT >= 16 + 2 * 15 + 8
    report "sar_if: SAR_TIMEOUT must be >= T_LOW max (46) + 8" severity failure;

  u_sync_done : entity work.sync2
    port map (clk => clk, rst_n => rst_n, d => sar_done_raw, q => done_s);

  g_sync_data : for i in sar_data_raw'range generate
    u_sync : entity work.sync2
      port map (clk => clk, rst_n => rst_n, d => sar_data_raw(i), q => data_s(i));
  end generate;

  done_rise <= done_s and not done_d;

  -- The low phase covers cnt = 0 .. T_LOW - 1, and T_LOW - 1 = 15 + 2 * div is odd:
  -- cnt(0) = 1 and cnt >> 1 = 7 + div.
  low_end <= cnt(0) = '1' and cnt(CNT_W - 1 downto 1) = resize(div_q, CNT_W - 1) + 7;

  process (clk, rst_n)
  begin
    if rst_n = '0' then
      done_d    <= '0';
      clk_q     <= '1';
      wait_q    <= '0';
      cap       <= '0';
      cnt       <= (others => '0');
      div_q     <= (others => '0');
      start_q   <= '0';
      code_q    <= (others => '0');
      sar_valid <= '0';
    elsif rising_edge(clk) then
      done_d    <= done_s;
      start_q   <= ch_en0;
      cap       <= '0';
      sar_valid <= '0';

      if clk_q = '0' or wait_q = '1' then
        cnt <= cnt + 1;
        if clk_q = '0' and low_end then
          clk_q <= '1';
        end if;
        if wait_q = '1' then
          -- A DONE seen at cnt 0 or 1 was sampled by the first synchronizer
          -- stage on or before this launch edge. Only later edges can belong
          -- to the new conversion. The first post-launch sample reaches this
          -- process with cnt = 2; capture latency for a fresh DONE is unchanged.
          if done_rise = '1' and cnt >= 2 then
            wait_q <= '0';
            cap    <= '1';
          elsif cnt = SAR_TIMEOUT - 1 then
            wait_q <= '0';
          end if;
        end if;
      elsif cap = '0' and sample_strobe = '1' and ch_en0 = '1' then
        clk_q  <= '0';
        wait_q <= '1';
        cnt    <= (others => '0');
        div_q  <= unsigned(sar_div);
      end if;

      if cap = '1' then
        code_q    <= data_s xor XORV;
        sar_valid <= '1';
      end if;
    end if;
  end process;

  sar_start <= start_q;
  sar_clk   <= clk_q;
  sar_ch    <= '0';
  sar_code  <= code_q;
end architecture rtl;
