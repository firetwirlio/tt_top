-- SPI register slave, mode 0, 24-bit frame (contract: docs/ai/contract-drafts/spi_slave.md).
-- [23] R/W (1 = read), [22:16] address, [15:0] data, MSB first. SCLK, CS_N and MOSI are
-- oversampled in the clk domain through 2-FF synchronizers; SCLK <= clk/4.
--
-- Read timing: at clk/4 there are 4 clk between the 8th and 9th rising SCLK edges, and the
-- synchronizer uses 2-3 of them. So rd_en (with addr) comes straight from the edge detect
-- on registered signals, the regfile registers rd_data on the next clk, and MISO shows
-- rd_data(15) directly during that load cycle. Each later bit shifts out right after the
-- synchronized rising edge that sampled the previous one (9th edge on): shifting on the
-- synchronized falling edge would land after the next rising edge at clk/4. MISO is
-- cleared from the synchronized CS_N (no raw input is used).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity spi_slave is
  port (
    clk      : in  std_logic;
    rst_n    : in  std_logic;
    sclk_raw : in  std_logic;
    cs_n_raw : in  std_logic;
    mosi_raw : in  std_logic;
    miso     : out std_logic;
    wr_en    : out std_logic;
    rd_en    : out std_logic;
    addr     : out std_logic_vector(6 downto 0);
    wr_data  : out std_logic_vector(15 downto 0);
    rd_data  : in  std_logic_vector(15 downto 0)
  );
end entity spi_slave;

architecture rtl of spi_slave is
  signal sclk_m, sclk_s, sclk_d : std_logic;
  signal cs_m, cs_s             : std_logic;
  signal mosi_m, mosi_s         : std_logic;

  signal rise       : std_logic;
  signal bits       : unsigned(4 downto 0);              -- rising edges this frame, stops at 24
  signal sr         : std_logic_vector(22 downto 0);
  signal sr_next    : std_logic_vector(23 downto 0);
  signal addr_q     : std_logic_vector(6 downto 0);
  signal rd_now     : std_logic;
  signal loading    : std_logic;
  signal out_sr     : std_logic_vector(15 downto 0);
begin
  process (clk, rst_n)
  begin
    if rst_n = '0' then
      sclk_m <= '0';
      sclk_s <= '0';
      sclk_d <= '0';
      cs_m   <= '1';
      cs_s   <= '1';
      mosi_m <= '0';
      mosi_s <= '0';
    elsif rising_edge(clk) then
      sclk_m <= sclk_raw;
      sclk_s <= sclk_m;
      sclk_d <= sclk_s;
      cs_m   <= cs_n_raw;
      cs_s   <= cs_m;
      mosi_m <= mosi_raw;
      mosi_s <= mosi_m;
    end if;
  end process;

  rise    <= sclk_s and not sclk_d and not cs_s;
  sr_next <= sr & mosi_s;

  -- 8th rising edge of a frame whose first bit is 1.
  rd_now <= '1' when rise = '1' and bits = 7 and sr(6) = '1' else '0';
  rd_en  <= rd_now;
  addr   <= sr_next(6 downto 0) when rd_now = '1' else addr_q;

  process (clk, rst_n)
  begin
    if rst_n = '0' then
      bits    <= (others => '0');
      sr      <= (others => '0');
      addr_q  <= (others => '0');
      wr_en   <= '0';
      wr_data <= (others => '0');
      loading <= '0';
      out_sr  <= (others => '0');
    elsif rising_edge(clk) then
      wr_en   <= '0';
      loading <= rd_now;
      if cs_s = '1' then
        bits   <= (others => '0');
        out_sr <= (others => '0');
      else
        if rise = '1' and bits < 24 then
          bits <= bits + 1;
          sr   <= sr_next(22 downto 0);
          if bits = 7 then
            addr_q <= sr_next(6 downto 0);
          end if;
          if bits = 23 and sr(22) = '0' then
            wr_en   <= '1';
            wr_data <= sr_next(15 downto 0);
          end if;
        end if;
        if loading = '1' then
          out_sr <= rd_data;
        elsif rise = '1' and bits >= 8 then
          out_sr <= out_sr(14 downto 0) & '0';
        end if;
      end if;
    end if;
  end process;

  miso <= rd_data(15) when loading = '1' else out_sr(15);
end architecture rtl;
