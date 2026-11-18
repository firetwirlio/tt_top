-- Registered 8-way debug mux onto uio[7:1] (draft contract: docs/ai/contract-drafts/dbg_mux.md).
-- sel 1..7 picks grp<sel>, one clk later. sel 0 (the reset value) and 8..15 give 0, so the
-- debug pins are quiet by default; grp0 is not routed.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.regmap_pkg.all;

entity dbg_mux is
  port (
    clk   : in  std_logic;
    rst_n : in  std_logic;
    sel   : in  std_logic_vector(DBG_MUX_SEL_W - 1 downto 0);
    grp0  : in  std_logic_vector(6 downto 0);
    grp1  : in  std_logic_vector(6 downto 0);
    grp2  : in  std_logic_vector(6 downto 0);
    grp3  : in  std_logic_vector(6 downto 0);
    grp4  : in  std_logic_vector(6 downto 0);
    grp5  : in  std_logic_vector(6 downto 0);
    grp6  : in  std_logic_vector(6 downto 0);
    grp7  : in  std_logic_vector(6 downto 0);
    dbg   : out std_logic_vector(6 downto 0)
  );
end entity dbg_mux;

architecture rtl of dbg_mux is
begin
  process (clk, rst_n)
  begin
    if rst_n = '0' then
      dbg <= (others => '0');
    elsif rising_edge(clk) then
      case to_integer(unsigned(sel)) is
        when 1      => dbg <= grp1;
        when 2      => dbg <= grp2;
        when 3      => dbg <= grp3;
        when 4      => dbg <= grp4;
        when 5      => dbg <= grp5;
        when 6      => dbg <= grp6;
        when 7      => dbg <= grp7;
        when others => dbg <= (others => '0');
      end case;
    end if;
  end process;
end architecture rtl;
