-- Small synchronous byte FIFO, first-word fall-through (dout is valid while empty is low).
-- Writes when full are dropped and set overflow (sticky until reconfiguration).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity byte_fifo is
    generic (
        ADDR_BITS : positive := 4   -- depth 2**ADDR_BITS
    );
    port (
        clk      : in  std_logic;
        din      : in  std_logic_vector(7 downto 0);
        wr       : in  std_logic;
        dout     : out std_logic_vector(7 downto 0);
        rd       : in  std_logic;
        empty    : out std_logic;
        full     : out std_logic;
        overflow : out std_logic
    );
end entity;

architecture rtl of byte_fifo is
    type mem_t is array (0 to 2 ** ADDR_BITS - 1) of std_logic_vector(7 downto 0);
    signal mem    : mem_t;
    signal wp, rp : unsigned(ADDR_BITS downto 0) := (others => '0');   -- extra bit: full vs empty
    signal emp, ful : std_logic;
    signal ovf    : std_logic := '0';
begin
    emp <= '1' when wp = rp else '0';
    ful <= '1' when wp(ADDR_BITS) /= rp(ADDR_BITS)
                    and wp(ADDR_BITS - 1 downto 0) = rp(ADDR_BITS - 1 downto 0) else '0';
    empty    <= emp;
    full     <= ful;
    overflow <= ovf;
    dout     <= mem(to_integer(rp(ADDR_BITS - 1 downto 0)));

    process (clk)
    begin
        if rising_edge(clk) then
            if wr = '1' then
                if ful = '0' then
                    mem(to_integer(wp(ADDR_BITS - 1 downto 0))) <= din;
                    wp <= wp + 1;
                else
                    ovf <= '1';
                end if;
            end if;
            if rd = '1' and emp = '0' then
                rp <= rp + 1;
            end if;
        end if;
    end process;
end architecture;
