-- Dummy macro for the 11-01 gate (issue #3): proves VHDL -> ghdl --synth Verilog -> LibreLane
-- -> 2x2 analog template -> LVS -> precheck before any real RTL depends on that flow.
-- 8-bit counter on uo_out, gated by ena; uio drives the counter's upper bits as a pattern.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity dummy_counter is
  port (
    clk     : in  std_logic;
    rst_n   : in  std_logic;
    ena     : in  std_logic;
    ui_in   : in  std_logic_vector(7 downto 0);
    uo_out  : out std_logic_vector(7 downto 0);
    uio_in  : in  std_logic_vector(7 downto 0);
    uio_out : out std_logic_vector(7 downto 0);
    uio_oe  : out std_logic_vector(7 downto 0)
  );
end entity dummy_counter;

architecture rtl of dummy_counter is
  signal count : unsigned(15 downto 0);
begin
  process (clk, rst_n)
  begin
    if rst_n = '0' then
      count <= (others => '0');
    elsif rising_edge(clk) then
      if ena = '1' then
        -- ui_in(0) = 1 loads ui_in into the low byte, so the counter is observable.
        if ui_in(0) = '1' then
          count <= unsigned(uio_in) & unsigned(ui_in);
        else
          count <= count + 1;
        end if;
      end if;
    end if;
  end process;

  uo_out  <= std_logic_vector(count(7 downto 0));
  uio_out <= std_logic_vector(count(15 downto 8));
  uio_oe  <= (others => ui_in(1));
end architecture rtl;
