-- TT top level for the 2x2 analog template. Port names and widths follow tt/src/project.v
-- (power pins come from the PDN, not from this netlist), except ua (see the port comment). For the 11-01 gate it only wraps
-- dummy_counter; core_top replaces it once the RTL exists.
-- Name tt_um_cdbn_psu is a placeholder until top_module is set in tt/info.yaml.
library ieee;
use ieee.std_logic_1164.all;

entity tt_um_cdbn_psu is
  port (
    ui_in   : in    std_logic_vector(7 downto 0);
    uo_out  : out   std_logic_vector(7 downto 0);
    uio_in  : in    std_logic_vector(7 downto 0);
    uio_out : out   std_logic_vector(7 downto 0);
    uio_oe  : out   std_logic_vector(7 downto 0);
    -- `in`, not inout: GHDL turns an undriven inout into 'X', which synthesizes to tie
    -- cells driving the analog pads. tt/src/project.v keeps ua inout for TT.
    ua      : in    std_logic_vector(7 downto 0);
    ena     : in    std_logic;
    clk     : in    std_logic;
    rst_n   : in    std_logic
  );
end entity tt_um_cdbn_psu;

architecture rtl of tt_um_cdbn_psu is
  signal ui_mix : std_logic_vector(7 downto 0);
begin
  -- Dummy only: ua(0) and ua(1) (the two paid analog pins) feed digital inputs so that
  -- precheck sees metal on them. Nothing drives ua; ua(2..7) stay unconnected. The SAR
  -- macro takes over ua(0..1) when it is integrated.
  ui_mix <= ui_in(7 downto 4) & (ui_in(3) xor ua(1)) & (ui_in(2) xor ua(0)) & ui_in(1 downto 0);

  core : entity work.dummy_counter
    port map (
      clk => clk, rst_n => rst_n, ena => ena, ui_in => ui_mix, uo_out => uo_out,
      uio_in => uio_in, uio_out => uio_out, uio_oe => uio_oe
    );
end architecture rtl;
