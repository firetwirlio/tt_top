-- SCU35 UART loopback: every byte received on UARTB/C/D (index 0/1/2) is echoed back on the
-- same port, with the port index added to it (b: +0, c: +1, d: +2) so the host can tell
-- which ttyUSB is which. 1 Mbaud 8N1.
-- LED0 green: heartbeat. LED0 red: latched frame error or FIFO overflow on any port.
-- LED1 red/green/blue: toggles on each byte received on UARTB/C/D.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library unisim;
use unisim.vcomponents.all;

entity uart_loop_top is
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

architecture rtl of uart_loop_top is
    constant CLKS_PER_BIT : positive := 100;

    signal clk_ibuf, clk : std_logic;
    signal count         : unsigned(26 downto 0) := (others => '0');
    signal activity      : std_logic_vector(2 downto 0) := (others => '0');
    signal error         : std_logic_vector(2 downto 0) := (others => '0');
begin
    clk_in : IBUFDS port map (I => sysclk_p, IB => sysclk_n, O => clk_ibuf);
    clk_buf : BUFG port map (I => clk_ibuf, O => clk);

    ports : for i in 0 to 2 generate
        signal rx_data, fifo_out   : std_logic_vector(7 downto 0);
        signal rx_valid, rx_ferr   : std_logic;
        signal empty, ovf, busy    : std_logic;
        signal send                : std_logic;
    begin
        rx : entity work.uart_rx
            generic map (CLKS_PER_BIT => CLKS_PER_BIT)
            port map (clk => clk, rx => uart_rxd(i), data => rx_data,
                      valid => rx_valid, frame_err => rx_ferr);

        fifo : entity work.byte_fifo
            port map (clk => clk, din => std_logic_vector(unsigned(rx_data) + i),
                      wr => rx_valid, dout => fifo_out, rd => send, empty => empty,
                      full => open, overflow => ovf);

        send <= not empty and not busy;

        tx : entity work.uart_tx
            generic map (CLKS_PER_BIT => CLKS_PER_BIT)
            port map (clk => clk, data => fifo_out, start => send, busy => busy,
                      tx => uart_txd(i));

        process (clk)
        begin
            if rising_edge(clk) then
                if rx_valid = '1' then
                    activity(i) <= not activity(i);
                end if;
                if rx_ferr = '1' or ovf = '1' then
                    error(i) <= '1';
                end if;
            end if;
        end process;
    end generate;

    process (clk)
    begin
        if rising_edge(clk) then
            count <= count + 1;
        end if;
    end process;

    led0_r <= or error;
    led0_g <= count(26);
    led0_b <= '0';
    led1_r <= activity(0);
    led1_g <= activity(1);
    led1_b <= activity(2);
end architecture;
