-- Open-loop gate generator for the HIL harness (stands in for the controller until the core
-- exists). Two legs, one period counter, dead time on both edges. Matches
-- hil/model/psumodel/dpwm.py leg_segments() with dt_rise = dt_fall = dead: for count c in
-- 0..period-1 and duty d,
--   d = 0         -> COMP all period        d >= period -> ACTIVE all period
--   dead <= c < d -> ACTIVE                 c >= d + dead -> COMP          else DEAD
-- Buck leg: ACTIVE = Q1, COMP = Q2. Boost leg: ACTIVE = Q3, COMP = Q4.
-- Duties are latched at the start of each period. q is registered: the count used on
-- clock t shows on q after edge t.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity gate_gen is
    port (
        clk        : in  std_logic;
        restart    : in  std_logic;              -- count back to 0, q off
        enable     : in  std_logic;              -- 0: count holds, q off
        period     : in  unsigned(15 downto 0);  -- clocks, >= 2
        duty_buck  : in  unsigned(15 downto 0);  -- Q1 on-count
        duty_boost : in  unsigned(15 downto 0);  -- Q3 on-count
        dead       : in  unsigned(7 downto 0);   -- clocks, each edge
        q          : out std_logic_vector(4 downto 1)
    );
end entity;

architecture rtl of gate_gen is
    signal count  : unsigned(15 downto 0) := (others => '0');
    signal d_buck, d_boost : unsigned(15 downto 0) := (others => '0');

    -- (active, comp) for one leg
    function leg(c, d, n : unsigned(15 downto 0); dt : unsigned(7 downto 0))
        return std_logic_vector is
    begin
        if d = 0 then
            return "01";
        elsif d >= n then
            return "10";
        elsif c >= dt and c < d then
            return "10";
        elsif resize(c, 17) >= resize(d, 17) + dt then
            return "01";
        end if;
        return "00";
    end function;
begin
    process (clk)
        variable buck, boost : std_logic_vector(1 downto 0);
        variable d1, d2      : unsigned(15 downto 0);
    begin
        if rising_edge(clk) then
            if restart = '1' or enable = '0' then
                if restart = '1' then
                    count <= (others => '0');
                end if;
                q <= (others => '0');
            else
                -- duties for this period: latched at count 0
                if count = 0 then
                    d1 := duty_buck;
                    d2 := duty_boost;
                    d_buck  <= d1;
                    d_boost <= d2;
                else
                    d1 := d_buck;
                    d2 := d_boost;
                end if;
                buck  := leg(count, d1, period, dead);
                boost := leg(count, d2, period, dead);
                q(1) <= buck(1);
                q(2) <= buck(0);
                q(3) <= boost(1);
                q(4) <= boost(0);
                count <= (others => '0') when count >= period - 1 else count + 1;
            end if;
        end if;
    end process;
end architecture;
