-- A powered ADC keeps its next channel when only the controller resets.
-- End the first CS window after exactly 16 rising SCLK edges, a complete TI ADC124S101 word.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_adc_warm_reset is end entity;

architecture test of tb_adc_warm_reset is
  signal clk, rst_n, sample, miso : std_logic := '0';
  signal sclk, cs_n, mosi, valid : std_logic;
  signal voltage, current : std_logic_vector(11 downto 0);
  constant voltage_word : std_logic_vector(15 downto 0) := x"0456";
  constant current_word : std_logic_vector(15 downto 0) := x"0ABC";
begin
  clk <= not clk after 10 ns;
  dut : entity work.spi_master
    port map (clk, rst_n, sample, miso, sclk, cs_n, mosi, voltage, current, valid);

  converter : process (sclk, cs_n)
    variable index : natural range 0 to 15 := 0;
    variable selected, next_channel : std_logic := '0';
    variable word : std_logic_vector(15 downto 0);
  begin
    if cs_n = '1' then
      index := 0;
      next_channel := '0';
      miso <= '0';
    elsif falling_edge(sclk) then
      if selected = '1' then word := current_word; else word := voltage_word; end if;
      miso <= word(15-index) after 30 ns;
    elsif rising_edge(sclk) then
      if index = 4 then next_channel := mosi; end if;
      if index = 15 then
        selected := next_channel;
        index := 0;
      else
        index := index + 1;
      end if;
    end if;
  end process;

  process
    procedure strobe is
    begin
      wait until falling_edge(clk);
      sample <= '1';
      wait until falling_edge(clk);
      sample <= '0';
    end procedure;
  begin
    wait until falling_edge(clk);
    rst_n <= '1';
    strobe;
    for edge in 1 to 16 loop wait until rising_edge(sclk); end loop;
    wait for 40 ns;
    rst_n <= '0';
    wait for 260 ns;
    rst_n <= '1';

    strobe;
    wait until rising_edge(cs_n);
    wait for 1 ns;
    report "First completion after warm reset: valid=" & std_logic'image(valid) &
           " EXT_V=" & to_hstring(voltage) & " EXT_I=" & to_hstring(current);
    -- The board ignores this entire pair, even if the current revision marks it valid.
    -- The second complete frame must restore both correctly labelled measurements.
    strobe;
    wait until rising_edge(valid);
    wait for 1 ns;
    assert voltage = voltage_word(11 downto 0) and current = current_word(11 downto 0)
      report "ADC channels did not recover after one discarded frame" severity failure;
    report "@@CHECK release.bringup.adc_reprime PASS";
    std.env.stop;
    wait;
  end process;

  process
  begin
    wait for 100 us;
    assert false report "warm-reset ADC replay timed out" severity failure;
    wait;
  end process;
end architecture;
