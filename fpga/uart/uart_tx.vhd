-- UART transmitter, 8N1. A byte is taken when start is high and busy is low.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_tx is
    generic (
        CLKS_PER_BIT : positive := 100   -- 100 MHz / 1 Mbaud
    );
    port (
        clk   : in  std_logic;
        data  : in  std_logic_vector(7 downto 0);
        start : in  std_logic;
        busy  : out std_logic;
        tx    : out std_logic
    );
end entity;

architecture rtl of uart_tx is
    -- stop & data & start, shifted out LSB first
    signal shreg : std_logic_vector(9 downto 0) := (others => '1');
    signal timer : natural range 0 to CLKS_PER_BIT - 1 := 0;
    signal left  : natural range 0 to 10 := 0;
begin
    busy <= '1' when left /= 0 else '0';
    tx   <= shreg(0);

    process (clk)
    begin
        if rising_edge(clk) then
            if left = 0 then
                if start = '1' then
                    shreg <= '1' & data & '0';
                    timer <= CLKS_PER_BIT - 1;
                    left  <= 10;
                end if;
            elsif timer /= 0 then
                timer <= timer - 1;
            else
                timer <= CLKS_PER_BIT - 1;
                shreg <= '1' & shreg(9 downto 1);
                left  <= left - 1;
            end if;
        end if;
    end process;
end architecture;
