-- SCU35 bring-up: proves the clock, configuration over JTAG and the LEDs.
-- LED0 green toggles at ~0.75 Hz; LED1 steps red -> green -> blue every ~0.67 s.
-- Every other LED is driven low, so if the LEDs are active low those light up instead.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library unisim;
use unisim.vcomponents.all;

entity blink_top is
    port (
        sysclk_p : in  std_logic;   -- 100 MHz LVDS
        sysclk_n : in  std_logic;
        led0_r   : out std_logic;
        led0_g   : out std_logic;
        led0_b   : out std_logic;
        led1_r   : out std_logic;
        led1_g   : out std_logic;
        led1_b   : out std_logic
    );
end entity;

architecture rtl of blink_top is
    signal clk_ibuf, clk : std_logic;
    signal count         : unsigned(27 downto 0) := (others => '0');
    signal phase         : unsigned(1 downto 0) := (others => '0');
begin
    clk_in : IBUFDS port map (I => sysclk_p, IB => sysclk_n, O => clk_ibuf);
    clk_buf : BUFG port map (I => clk_ibuf, O => clk);

    process (clk)
    begin
        if rising_edge(clk) then
            count <= count + 1;
            if count = 0 then
                phase <= "00" when phase = "10" else phase + 1;
            end if;
        end if;
    end process;

    led0_r <= '0';
    led0_g <= count(26);
    led0_b <= '0';
    led1_r <= '1' when phase = "00" else '0';
    led1_g <= '1' when phase = "01" else '0';
    led1_b <= '1' when phase = "10" else '0';
end architecture;
