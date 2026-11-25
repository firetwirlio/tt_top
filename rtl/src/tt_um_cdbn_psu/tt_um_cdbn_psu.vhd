-- TT top level for the 2x2 analog template. Port names and widths follow tt/src/project.v
-- (power pins come from the PDN, not from this netlist), except ua (see the port comment).
-- No logic of its own (contract: docs/ai/contract-drafts/core_top.md): TT ports go straight
-- to core_top, and core_top's sar_* ports go to the SAR macro sar_adc_wrap (Calvin's hard
-- block, GDS + LEF in layout/gds and layout/lef; D-20261109-floorplan-budget). The macro is a
-- black box here (component with no entity), so GHDL emits it as an instance for LibreLane.
-- Analog inputs: ua[0] -> in_vout (Vout sense), ua[1] -> in_iout (wired, unused in rev A,
-- D-20261117-sar-vout-only). Power (VPWR/VGND) comes from the PDN, not from this netlist.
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
  -- Hard macro (black box). Pin list: layout/lef/sar_adc_wrap.lef.
  component sar_adc_wrap is
    port (
      sar_clk   : in  std_logic;
      sar_start : in  std_logic;
      sar_ch    : in  std_logic;
      sar_done  : out std_logic;
      sar_data  : out std_logic_vector(7 downto 0);
      in_vout   : in  std_logic;   -- analog (LEF: INOUT, USE ANALOG)
      in_iout   : in  std_logic    -- analog (LEF: INOUT, USE ANALOG)
    );
  end component sar_adc_wrap;

  signal sar_clk, sar_start, sar_ch, sar_done : std_logic;
  signal sar_data : std_logic_vector(7 downto 0);
begin
  core : entity work.core_top
    port map (
      clk => clk, rst_n => rst_n, ena => ena,
      ui_in => ui_in, uo_out => uo_out,
      uio_in => uio_in, uio_out => uio_out, uio_oe => uio_oe,
      sar_clk => sar_clk, sar_start => sar_start, sar_ch => sar_ch,
      sar_done => sar_done, sar_data => sar_data
    );

  sar : sar_adc_wrap
    port map (
      sar_clk => sar_clk, sar_start => sar_start, sar_ch => sar_ch,
      sar_done => sar_done, sar_data => sar_data,
      in_vout => ua(0), in_iout => ua(1)
    );
end architecture rtl;
