-- UART receiver, 8N1. rx goes through a 2-FF synchronizer; each bit is sampled once at its
-- middle. valid pulses for one clock with the byte; a missing stop bit drops the byte and
-- pulses frame_err instead.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_rx is
    generic (
        CLKS_PER_BIT : positive := 100   -- 100 MHz / 1 Mbaud
    );
    port (
        clk       : in  std_logic;
        rx        : in  std_logic;
        data      : out std_logic_vector(7 downto 0);
        valid     : out std_logic;
        frame_err : out std_logic
    );
end entity;

architecture rtl of uart_rx is
    type state_t is (IDLE, START, BITS, STOP);
    signal state  : state_t := IDLE;
    signal sync   : std_logic_vector(1 downto 0) := "11";
    signal timer  : natural range 0 to CLKS_PER_BIT - 1 := 0;
    signal bitn   : natural range 0 to 7 := 0;
    signal shreg  : std_logic_vector(7 downto 0) := (others => '0');
begin
    data <= shreg;

    process (clk)
    begin
        if rising_edge(clk) then
            sync      <= sync(0) & rx;
            valid     <= '0';
            frame_err <= '0';

            case state is
                when IDLE =>
                    if sync(1) = '0' then
                        timer <= CLKS_PER_BIT / 2 - 1;
                        state <= START;
                    end if;

                when START =>
                    if timer /= 0 then
                        timer <= timer - 1;
                    elsif sync(1) = '0' then
                        timer <= CLKS_PER_BIT - 1;
                        bitn  <= 0;
                        state <= BITS;
                    else
                        state <= IDLE;   -- glitch, not a start bit
                    end if;

                when BITS =>
                    if timer /= 0 then
                        timer <= timer - 1;
                    else
                        timer <= CLKS_PER_BIT - 1;
                        shreg <= sync(1) & shreg(7 downto 1);
                        if bitn = 7 then
                            state <= STOP;
                        else
                            bitn <= bitn + 1;
                        end if;
                    end if;

                when STOP =>
                    if timer /= 0 then
                        timer <= timer - 1;
                    else
                        valid     <= sync(1);
                        frame_err <= not sync(1);
                        state     <= IDLE;
                    end if;
            end case;
        end if;
    end process;
end architecture;
