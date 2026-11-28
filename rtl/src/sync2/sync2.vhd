-- 2-FF synchronizer for one async input into the clk domain (root CLAUDE.md: every async
-- input goes through one). RST_VAL is the value both stages take during reset, so an
-- active-low fault pin can reset to its inactive level '1'.
-- In-house on purpose: the CERN general-cores gc_sync_ffs is approved (D-20261029) but not
-- yet in ip/.
library ieee;
use ieee.std_logic_1164.all;

entity sync2 is
  generic (
    RST_VAL : std_logic := '0'
  );
  port (
    clk   : in  std_logic;
    rst_n : in  std_logic;
    d     : in  std_logic;
    q     : out std_logic
  );
end entity sync2;

architecture rtl of sync2 is
  signal meta, stable : std_logic;
begin
  process (clk, rst_n)
  begin
    if rst_n = '0' then
      meta   <= RST_VAL;
      stable <= RST_VAL;
    elsif rising_edge(clk) then
      meta   <= d;
      stable <= meta;
    end if;
  end process;

  q <= stable;
end architecture rtl;
