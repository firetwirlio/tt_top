-- TT top level for the 2x2 analog template. Port names and widths follow tt/src/project.v
-- (power pins come from the PDN, not from this netlist), except ua (see the port comment).
-- No logic of its own (contract: docs/ai/contract-drafts/core_top.md): TT ports go straight
-- to core_top. The sar_* ports go to the SAR macro once its LEF is integrated (Calvin,
-- D-20261109-floorplan-budget); until then sar_done/sar_data are tied 0 and sar_start/sar_ch
-- are left open (sar_clk too), so sar_if only ever times out. ua is not connected inside yet.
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
begin
  core : entity work.core_top
    port map (
      clk => clk, rst_n => rst_n, ena => ena,
      ui_in => ui_in, uo_out => uo_out,
      uio_in => uio_in, uio_out => uio_out, uio_oe => uio_oe,
      sar_clk => open, sar_start => open, sar_ch => open,
      sar_done => '0', sar_data => (others => '0')
    );
end architecture rtl;
