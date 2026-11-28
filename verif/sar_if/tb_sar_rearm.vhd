-- Check raw DONE ownership at the launch edge. Digital timing excludes metastability.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_sar_rearm is
  generic (timeout_clks : positive := 64);
end entity;

architecture test of tb_sar_rearm is
  constant period : time := 20 ns;
  signal clk, rst_n, strobe, done, valid, cks : std_logic := '0';
  signal div : std_logic_vector(3 downto 0);
  signal raw_data, code : std_logic_vector(7 downto 0);
  signal captures : natural := 0;
begin
  clk <= not clk after period / 2;
  dut : entity work.sar_if generic map (SAR_TIMEOUT => timeout_clks)
    port map (clk => clk, rst_n => rst_n, sample_strobe => strobe, ch_en0 => '1',
              sar_div => div, sar_start => open, sar_clk => cks, sar_ch => open,
              sar_done_raw => done, sar_data_raw => raw_data, sar_code => code, sar_valid => valid);

  process (valid)
  begin
    if rising_edge(valid) then captures <= captures + 1; end if;
  end process;

  process
    procedure launch is
    begin
      wait until falling_edge(clk);
      strobe <= '1';
      wait until falling_edge(cks) for period;
      assert cks = '0' report "Missing conversion start" severity failure;
      strobe <= '0';
    end procedure;
    variable before, checks : natural := 0;
    variable fresh_at : time;
  begin
    wait until falling_edge(clk);
    rst_n <= '1';
    for d in 0 to 15 loop
      div <= std_logic_vector(to_unsigned(d, div'length));
      for offset_ns in 0 to 39 loop
        -- Let a previous request time out. Its DONE rises in the last 40 ns of
        -- idle, straddles the next launch, and falls before that request's DONE.
        before := captures;
        launch;
        wait for (timeout_clks + 2) * period;
        wait until falling_edge(clk);
        raw_data <= x"10";
        strobe <= '1' after 40 ns, '0' after 60 ns;
        done <= '1' after 50 ns - offset_ns * 1 ns - 1 ps;
        wait until falling_edge(cks) for 3 * period;
        assert cks = '0' report "Timeout failed to rearm" severity failure;
        wait for 2 * period; done <= '0';
        wait for 4 * period;
        assert captures = before report "Pre-launch DONE published after timeout" severity failure;

        raw_data <= x"11"; done <= '1';
        wait until rising_edge(valid) for 4 * period + 1 ps;
        wait for 1 ps;
        assert captures = before + 1 and code = x"6E"
          report "Lost current conversion after late DONE" severity failure;
        done <= '0';
        wait for (timeout_clks + 2) * period;

        -- A real completion immediately after launch must still meet the
        -- existing four-clock raw DONE to VALID bound.
        launch;
        wait for offset_ns * 1 ns + 1 ps;
        raw_data <= x"60"; done <= '1'; fresh_at := now;
        wait until rising_edge(valid) for 4 * period + 1 ps;
        assert valid = '1' and now - fresh_at <= 4 * period
          report "Lost or delayed post-launch DONE" severity failure;
        wait for 1 ps;
        assert code = x"1F" and captures = before + 2 severity failure;
        done <= '0';
        wait for (timeout_clks + 2) * period;
        checks := checks + 1;
      end loop;
    end loop;
    report "@@CHECK sar_if.rearm_timeout_" & integer'image(timeout_clks) &
           " PASS value=" & integer'image(checks);
    finish;
  end process;
end architecture;
