-- UART-to-register bridge for the HIL host link. Binary frames, big-endian data:
--   write: 'W' addr d3 d2 d1 d0  -> reply 'K'
--   read:  'R' addr              -> reply d3 d2 d1 d0
--   burst: 'B' addr n1 n0        -> n reads of addr, 4 bytes each (n = 0: no reply)
--   any other command byte       -> reply '?'
-- A gap longer than TIMEOUT_CLKS inside a frame drops the partial frame, so the host can
-- always resync by waiting. The host sends one frame and waits for its whole reply; bytes
-- that arrive before the reply is handed to the transmitter are dropped.
-- Bus: wr or rd pulses for one clock with addr (and wdata); rdata is taken on the clock
-- after rd. A burst reads one address n times (e.g. a FIFO port).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_bridge is
    generic (
        CLKS_PER_BIT : positive := 50;        -- 50 MHz / 1 Mbaud
        TIMEOUT_CLKS : positive := 50_000     -- 1 ms at 50 MHz
    );
    port (
        clk   : in  std_logic;
        rxd   : in  std_logic;
        txd   : out std_logic;
        addr  : out std_logic_vector(7 downto 0);
        wdata : out std_logic_vector(31 downto 0);
        wr    : out std_logic;
        rd    : out std_logic;
        rdata : in  std_logic_vector(31 downto 0)
    );
end entity;

architecture rtl of uart_bridge is
    constant CMD_W : std_logic_vector(7 downto 0) := x"57";
    constant CMD_R : std_logic_vector(7 downto 0) := x"52";
    constant CMD_B : std_logic_vector(7 downto 0) := x"42";
    constant ACK   : std_logic_vector(7 downto 0) := x"4B";
    constant NAK   : std_logic_vector(7 downto 0) := x"3F";

    type state_t is (CMD, ADDRESS, DATA, READ_WAIT, READ, REPLY);
    signal state   : state_t := CMD;
    signal command : std_logic_vector(7 downto 0) := (others => '0');
    signal nbytes  : natural range 0 to 4 := 0;           -- data bytes still to receive/send
    signal words   : unsigned(15 downto 0) := (others => '0');   -- reads still to do
    signal timer   : natural range 0 to TIMEOUT_CLKS := 0;

    signal rx_data  : std_logic_vector(7 downto 0);
    signal rx_valid : std_logic;
    signal addr_r   : std_logic_vector(7 downto 0) := (others => '0');
    signal data_r   : std_logic_vector(31 downto 0) := (others => '0');

    signal tx_data : std_logic_vector(7 downto 0) := (others => '0');
    signal tx_start, tx_busy : std_logic := '0';
begin
    rx : entity work.uart_rx
        generic map (CLKS_PER_BIT => CLKS_PER_BIT)
        port map (clk => clk, rx => rxd, data => rx_data, valid => rx_valid, frame_err => open);

    tx : entity work.uart_tx
        generic map (CLKS_PER_BIT => CLKS_PER_BIT)
        port map (clk => clk, data => tx_data, start => tx_start, busy => tx_busy, tx => txd);

    addr  <= addr_r;
    wdata <= data_r;

    process (clk)
    begin
        if rising_edge(clk) then
            wr       <= '0';
            rd       <= '0';
            tx_start <= '0';

            -- inter-byte timeout while a frame is being received
            if state = ADDRESS or state = DATA then
                if rx_valid = '1' then
                    timer <= 0;
                elsif timer = TIMEOUT_CLKS then
                    state <= CMD;
                else
                    timer <= timer + 1;
                end if;
            else
                timer <= 0;
            end if;

            case state is
                when CMD =>
                    if rx_valid = '1' then
                        command <= rx_data;
                        if rx_data = CMD_W or rx_data = CMD_R or rx_data = CMD_B then
                            state <= ADDRESS;
                        else
                            tx_data <= NAK;
                            nbytes  <= 0;
                            state   <= REPLY;
                        end if;
                    end if;

                when ADDRESS =>
                    if rx_valid = '1' then
                        addr_r <= rx_data;
                        if command = CMD_W then
                            nbytes <= 4;
                            state  <= DATA;
                        elsif command = CMD_B then
                            nbytes <= 2;
                            state  <= DATA;
                        else
                            words <= to_unsigned(1, 16);
                            rd    <= '1';
                            state <= READ_WAIT;
                        end if;
                    end if;

                when DATA =>
                    if rx_valid = '1' then
                        data_r <= data_r(23 downto 0) & rx_data;
                        if nbytes /= 1 then
                            nbytes <= nbytes - 1;
                        elsif command = CMD_W then
                            wr      <= '1';
                            tx_data <= ACK;
                            nbytes  <= 0;
                            state   <= REPLY;
                        elsif data_r(7 downto 0) & rx_data = x"0000" then
                            state <= CMD;
                        else
                            words <= unsigned(data_r(7 downto 0) & rx_data);
                            rd    <= '1';
                            state <= READ_WAIT;
                        end if;
                    end if;

                when READ_WAIT =>
                    state <= READ;   -- the bus registers rdata on this clock (rd high)

                when READ =>
                    tx_data <= rdata(31 downto 24);
                    data_r  <= rdata(23 downto 0) & x"00";
                    nbytes  <= 3;
                    words   <= words - 1;
                    state   <= REPLY;

                when REPLY =>
                    -- Send tx_data, then nbytes more from the top of data_r. The tx takes
                    -- the byte on the start clock; busy rises on the clock after.
                    if tx_start = '1' then
                        if nbytes /= 0 then
                            tx_data <= data_r(31 downto 24);
                            data_r  <= data_r(23 downto 0) & x"00";
                            nbytes  <= nbytes - 1;
                        elsif words /= 0 then
                            rd    <= '1';
                            state <= READ_WAIT;
                        else
                            state <= CMD;
                        end if;
                    elsif tx_busy = '0' then
                        tx_start <= '1';
                    end if;
            end case;
        end if;
    end process;
end architecture;
