-- Timing-only surrogate. The two codes test pad selection and digital readback.
library ieee;
use ieee.std_logic_1164.all;
entity sar_adc_wrap is
  port (in_vout, in_iout, sar_clk, sar_start, sar_ch : in std_logic;
        sar_done : out std_logic; sar_data : out std_logic_vector(7 downto 0));
end entity;
architecture bringup_model of sar_adc_wrap is
begin
  process
  begin
    sar_done <= '0';
    loop
      wait until falling_edge(sar_clk);
      assert sar_ch = '0' and sar_start = '1' report "SAR channel or enable" severity failure;
      wait for 203 ns;
      if in_vout = '0' then sar_data <= x"23"; else sar_data <= x"1A"; end if;
      sar_done <= '1';
      wait until rising_edge(sar_clk);
      sar_done <= '0';
    end loop;
  end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
entity tb_bringup is end entity;
architecture test of tb_bringup is
  signal clk, rst_n : std_logic := '0';
  signal ui : std_logic_vector(7 downto 0) := x"52";
  signal ua : std_logic_vector(7 downto 0) := (others => '0');
  signal pins_in, uo, uio, oe : std_logic_vector(7 downto 0);
  signal adc_miso : std_logic := '0';
  signal force_adc_low : std_logic := '0';
  constant frame : std_logic_vector(31 downto 0) := x"04560ABC";
begin
  clk <= not clk after 10 ns;
  pins_in <= ui(7 downto 4) & (adc_miso and not force_adc_low) & ui(2 downto 0);
  dut: entity work.tt_um_cdbn_psu port map(pins_in, uo, x"00", uio, oe, ua, '1', clk, rst_n);

  -- The external ADC returns channel 0's stationary word followed by channel 1's.
  process (uo(6), uo(5))
    variable bit_count : natural range 0 to 32 := 0;
  begin
    if rising_edge(uo(6)) and rst_n = '1' then
      assert bit_count = 32 report "external ADC frame length" severity failure;
    end if;
    if uo(6) = '1' then
      bit_count := 0;
      adc_miso <= '0';
    elsif falling_edge(uo(5)) then
      adc_miso <= frame(31 - bit_count);
      bit_count := bit_count + 1;
    end if;
  end process;

  process (uo, uio, oe, rst_n)
  begin
    if rst_n = '1' then
      assert uo(4 downto 1) = "0000" and uio(7) = '0' and oe = x"FF"
        report "gate-disabled bring-up pin states" severity failure;
    end if;
  end process;

  process
    procedure spi(command : natural; payload : natural; variable data : out natural) is
      variable tx : unsigned(23 downto 0);
      variable rx : unsigned(23 downto 0);
    begin
      tx := to_unsigned(command * 65536 + payload, 24);
      ui(1) <= '0';
      wait for 200 ns;
      for bit_index in 23 downto 0 loop
        ui(2) <= tx(bit_index);
        wait for 100 ns;
        rx(bit_index) := uo(0);
        ui(0) <= '1';
        wait for 100 ns;
        ui(0) <= '0';
      end loop;
      wait for 120 ns;
      ui(1) <= '1';
      wait for 200 ns;
      data := to_integer(rx(15 downto 0));
    end procedure;
    procedure read_expect(address, expected : natural) is
      variable actual : natural;
    begin
      spi(16#80# + address, 0, actual);
      assert actual = expected
        report "register " & integer'image(address) & ": expected " & integer'image(expected)
               & ", read " & integer'image(actual) severity failure;
    end procedure;
    variable unused : natural;
  begin
    wait until falling_edge(clk);
    rst_n <= '1';
    read_expect(16#00#, 16#2601#);
    read_expect(16#02#, 16#0020#);
    read_expect(16#24#, 16#0006#);
    ui(6) <= '0';
    wait for 200 ns;
    read_expect(16#03#, 16#0010#);
    assert uo(7) = '0' report "kill indication" severity failure;
    ui(6) <= '1';
    wait for 200 ns;
    spi(16#03#, 16#0010#, unused);
    read_expect(16#03#, 0);
    assert uo(7) = '1' report "fault clear" severity failure;

    wait until rising_edge(uio(3));
    read_expect(16#1F#, 92);
    ua(0) <= '1';
    wait until rising_edge(uio(3));
    read_expect(16#1F#, 101);
    ua(1) <= '1';
    wait until rising_edge(uio(3));
    read_expect(16#1F#, 101);
    wait until rising_edge(uio(6));
    read_expect(16#21#, 16#456#);
    read_expect(16#22#, 16#ABC#);
    -- The master still completes a frame if the converter data wire is stuck low.
    force_adc_low <= '1';
    wait until rising_edge(uio(6));
    wait until rising_edge(uio(6));
    read_expect(16#21#, 0);
    read_expect(16#22#, 0);
    report "@@CHECK release.bringup.pins PASS";
    std.env.stop;
    wait;
  end process;

  process
  begin
    wait for 200 us;
    assert false report "bring-up timed out waiting for a conversion" severity failure;
    wait;
  end process;
end architecture;
