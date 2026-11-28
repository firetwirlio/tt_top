-- Standalone GHDL timing-interface probe. All times below are at the sar_if inputs.
library ieee;
use ieee.std_logic_1164.all;
use std.env.all;

entity tb_sar_settling is
  generic (settle_ps : natural := 1000);
end entity;

architecture test of tb_sar_settling is
  constant period : time := 20 ns;
  constant settle : time := settle_ps * 1 ps;
  constant phase_step : time := 1 ps;

  signal clk, rst_n, strobe, done, valid : std_logic := '0';
  signal cks : std_logic;
  signal raw_data : std_logic_vector(7 downto 0) := x"A5";
  signal code : std_logic_vector(7 downto 0);
  signal captures : natural := 0;
begin
  clk <= not clk after period / 2;

  dut : entity work.sar_if
    port map (clk => clk, rst_n => rst_n, sample_strobe => strobe, ch_en0 => '1',
      sar_div => x"0", sar_start => open, sar_clk => cks, sar_ch => open,
      sar_done_raw => done, sar_data_raw => raw_data, sar_code => code, sar_valid => valid);

  process (clk)
  begin
    if rising_edge(clk) and valid = '1' then
      captures <= captures + 1;
    end if;
  end process;

  process
    variable word : std_logic_vector(7 downto 0);
    variable rank : natural;
    variable done_time : time;
    variable cases : natural := 0;
  begin
    wait until falling_edge(clk);
    rst_n <= '1';
    for phase in 0 to period / phase_step - 1 loop
      for direction in 0 to 1 loop
        wait until falling_edge(clk);
        strobe <= '1';
        wait until falling_edge(cks) for 2 * period;
        assert cks = '0' report "Missing conversion start" severity failure;
        strobe <= '0';

        -- The two words invert every data bit. Reversing the skew order also
        -- puts each end of the bus on both sides of nearby sampling edges.
        if direction = 0 then word := x"5A"; else word := x"A5"; end if;
        wait for 3 * period + phase * phase_step;
        done_time := now;
        done <= '1';
        for bit_index in word'range loop
          rank := bit_index;
          if direction = 1 then rank := 7 - bit_index; end if;
          raw_data(bit_index) <= word(bit_index) after (settle * rank) / 7;
        end loop;

        wait until rising_edge(valid) for 4 * period + phase_step;
        assert valid = '1' and now - done_time <= 4 * period
          report "Missing or late valid at phase " & integer'image(phase) severity failure;
        wait for 0 ns; -- Allow the output port's concurrent assignment to settle.
        assert code = (word xor x"7F")
          report "Torn or stale code at phase " & integer'image(phase) &
                 " ps, direction " & integer'image(direction) severity failure;

        wait until rising_edge(cks) for 16 * period;
        assert cks = '1' report "Conversion clock failed to return high" severity failure;
        done <= '0';
        cases := cases + 1;
        assert captures = cases report "Expected one valid cycle per conversion" severity failure;
      end loop;
    end loop;
    report "@@CHECK sar_if.data_settling_" & integer'image(settle_ps) & "ps PASS value=" &
           integer'image(cases);
    finish;
  end process;
end architecture;
