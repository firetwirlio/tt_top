-- SCU35 HIL harness top: 50 MHz from the 100 MHz board clock, the host link on UARTB
-- (1 Mbaud, hil/host/link.py) and hil_core. UARTC/D are unused (txd idle high).
-- LED0 green: heartbeat. LED0 blue: RUN. LED1 red/green: gates Q1/Q3.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library unisim;
use unisim.vcomponents.all;

entity hil_top is
    port (
        sysclk_p : in  std_logic;   -- 100 MHz LVDS
        sysclk_n : in  std_logic;
        uart_rxd : in  std_logic_vector(2 downto 0);
        uart_txd : out std_logic_vector(2 downto 0);
        led0_r   : out std_logic;
        led0_g   : out std_logic;
        led0_b   : out std_logic;
        led1_r   : out std_logic;
        led1_g   : out std_logic;
        led1_b   : out std_logic
    );
end entity;

architecture rtl of hil_top is
    signal clk_ibuf, clk : std_logic;
    signal count         : unsigned(25 downto 0) := (others => '0');

    signal addr          : std_logic_vector(7 downto 0);
    signal wdata, rdata  : std_logic_vector(31 downto 0);
    signal wr, rd        : std_logic;
    signal q             : std_logic_vector(4 downto 1);
    signal running       : std_logic;
begin
    clk_in : IBUFDS port map (I => sysclk_p, IB => sysclk_n, O => clk_ibuf);
    clk_div : BUFGCE_DIV
        generic map (BUFGCE_DIVIDE => 2)
        port map (I => clk_ibuf, CE => '1', CLR => '0', O => clk);

    bridge : entity work.uart_bridge
        generic map (CLKS_PER_BIT => 50, TIMEOUT_CLKS => 50_000)
        port map (clk => clk, rxd => uart_rxd(0), txd => uart_txd(0), addr => addr,
                  wdata => wdata, wr => wr, rd => rd, rdata => rdata);
    uart_txd(2 downto 1) <= "11";

    core : entity work.hil_core
        port map (clk => clk, addr => addr, wdata => wdata, wr => wr, rd => rd,
                  rdata => rdata, q_mon => q, running => running);

    process (clk)
    begin
        if rising_edge(clk) then
            count <= count + 1;
        end if;
    end process;

    led0_r <= '0';
    led0_g <= count(25);
    led0_b <= running;
    led1_r <= q(1);
    led1_g <= q(3);
    led1_b <= '0';
end architecture;
