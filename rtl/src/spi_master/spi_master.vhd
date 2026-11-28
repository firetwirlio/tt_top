-- External ADC reader, ADC124S101-class framing (draft contract:
-- docs/ai/contract-drafts/spi_master.md). One CS_N-low window of 32 SCLK per sample_strobe:
-- word 1 MOSI = 0x0800 (ADD = 1) returns channel 0 (Vout), word 2 MOSI = 0x0000 (ADD = 0)
-- returns channel 1 (Iout). SCLK idles high; everything runs on clk enables.
--
-- The frame is 66 half-periods of DIV clk each:
--   half 0       CS_N low, SCLK high (CS setup to the first falling edge = DIV clk)
--   half 1..64   odd = SCLK low, even = SCLK high (32 SCLK cycles)
--   half 65      SCLK high (hold after the last rising edge), then CS_N rises
-- MOSI changes only where SCLK falls. MISO (2-FF synchronized) is shifted in at offset 2 of
-- each high half, i.e. the synchronizer's first FF sampled the pin 1 clk after the rising
-- edge: DIV+1 clk after the falling edge that launched the bit (>= 3 clk, so past a 0 to 2
-- clk DOUT delay) and DIV-1 clk before the next one. The 4 leading zeros of each word are
-- skipped, so the shift register is 24 bits. ext_v, ext_i and ext_valid update on the clk
-- CS_N rises.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.regmap_pkg.all;

entity spi_master is
  generic (
    DIV : positive := 3
  );
  port (
    clk           : in  std_logic;
    rst_n         : in  std_logic;
    sample_strobe : in  std_logic;
    miso_raw      : in  std_logic;
    sclk          : out std_logic;
    cs_n          : out std_logic;
    mosi          : out std_logic;
    ext_v         : out std_logic_vector(EXT_V_CODE_W - 1 downto 0);
    ext_i         : out std_logic_vector(EXT_I_CODE_W - 1 downto 0);
    ext_valid     : out std_logic
  );
end entity spi_master;

architecture rtl of spi_master is
  -- Bits to count 0 .. n-1.
  function bits_for(n : positive) return positive is
    variable b : positive := 1;
  begin
    while 2 ** b < n loop
      b := b + 1;
    end loop;
    return b;
  end function;

  constant LAST_HALF : natural := 65;
  constant MOSI_HALF : natural := 8;   -- falling edge leaving half 8 starts SCLK cycle 5 (ADD0)
  constant SAMPLE_PH : natural := 2;

  signal miso_s  : std_logic;
  signal cs_q    : std_logic;
  signal sclk_q  : std_logic;
  signal mosi_q  : std_logic;
  signal ph      : unsigned(bits_for(DIV) - 1 downto 0);
  signal half    : unsigned(6 downto 0);
  signal sr      : std_logic_vector(EXT_V_CODE_W + EXT_I_CODE_W - 1 downto 0);
  signal bit_idx : unsigned(4 downto 0);   -- stream bit sampled in this high half
  signal take    : std_logic;
begin
  assert DIV >= 3 report "spi_master: DIV must be >= 3" severity failure;

  u_sync_miso : entity work.sync2
    port map (clk => clk, rst_n => rst_n, d => miso_raw, q => miso_s);

  -- High half h = 2, 4 .. 64 belongs to SCLK cycle h/2; its stream bit is h/2 - 1.
  bit_idx <= half(5 downto 1) - 1;
  take    <= '1' when cs_q = '0' and half(0) = '0' and half /= 0 and ph = SAMPLE_PH
                      and bit_idx(3 downto 2) /= "00"
             else '0';

  process (clk, rst_n)
  begin
    if rst_n = '0' then
      cs_q      <= '1';
      sclk_q    <= '1';
      mosi_q    <= '0';
      ph        <= (others => '0');
      half      <= (others => '0');
      sr        <= (others => '0');
      ext_v     <= (others => '0');
      ext_i     <= (others => '0');
      ext_valid <= '0';
    elsif rising_edge(clk) then
      ext_valid <= '0';

      if take = '1' then
        sr <= sr(sr'high - 1 downto 0) & miso_s;
      end if;

      if cs_q = '1' then
        if sample_strobe = '1' then
          cs_q <= '0';
          ph   <= (others => '0');
          half <= (others => '0');
        end if;
      elsif ph /= DIV - 1 then
        ph <= ph + 1;
      else
        ph <= (others => '0');
        if half = LAST_HALF then
          cs_q      <= '1';
          ext_v     <= sr(sr'high downto EXT_I_CODE_W);
          ext_i     <= sr(EXT_I_CODE_W - 1 downto 0);
          ext_valid <= '1';
        else
          half <= half + 1;
          if half(6) = '0' then              -- halves 0..63: SCLK toggles
            sclk_q <= not sclk_q;
            if sclk_q = '1' then             -- falling edge: next MOSI bit
              if half = MOSI_HALF then
                mosi_q <= '1';
              else
                mosi_q <= '0';
              end if;
            end if;
          end if;
        end if;
      end if;
    end if;
  end process;

  cs_n <= cs_q;
  sclk <= sclk_q;
  mosi <= mosi_q;
end architecture rtl;
