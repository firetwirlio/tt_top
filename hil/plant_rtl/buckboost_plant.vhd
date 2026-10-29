-- Real-time fixed-point model of the 4-switch buck-boost power stage (FPGA HIL only, never
-- taped out). One forward-Euler step per clock (dt = 1 clk = 20 ns at 50 MHz), so the gate
-- inputs are sampled at full DPWM resolution and no second clock domain is needed.
--
-- State: inductor current iL and output capacitor voltage vC, 48-bit accumulators with
-- LSB 2^-40 (A or V), range +-64. Gates: Q1 buck HS, Q2 buck LS, Q3 boost LS, Q4 boost HS.
-- Leg node voltages follow hil/model/psumodel/plant.py, with body diodes during dead time
-- (direction from the sign of iL). When a leg is off and iL reaches zero it stays at zero
-- until a diode is forward biased (discontinuous conduction), so iL never chatters.
--
-- Pipeline: q register -> node voltages + R products -> sums -> k products -> accumulate.
-- q sampled on edge k changes the state at edge k+4 (contract latency), and the derivative
-- uses the state from 3 clocks earlier. That delay adds a
-- negative damping of about w0^2 * 60 ns / 2 (~30 s^-1 at the 4.9 kHz LC resonance), small
-- next to the inductor and load damping. check_plant.py measures the total error against
-- the exact model.
--
-- Scaling of every port is in hil/plant_rtl/plant_codes.py.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity buckboost_plant is
    port (
        clk    : in  std_logic;
        rst    : in  std_logic;                     -- sync, clears state and sticky flags
        run    : in  std_logic;                     -- 0 freezes the state (time stops)
        q      : in  std_logic_vector(4 downto 1);  -- gate inputs
        vin    : in  signed(26 downto 0);           -- input voltage, V, 2^-20
        v_d    : in  signed(26 downto 0);           -- body diode drop, V, 2^-20
        k_l    : in  signed(17 downto 0);           -- dt/L, A per V per clk, 2^-24
        k_c    : in  signed(17 downto 0);           -- dt/C, V per A per clk, 2^-24
        r_l    : in  signed(17 downto 0);           -- series R (DCR + Rds_on), ohm, 2^-16
        esr    : in  signed(17 downto 0);           -- output cap ESR, ohm, 2^-16
        g_load : in  signed(26 downto 0);           -- load conductance 1/R, S, 2^-20
        i_load : in  signed(26 downto 0);           -- load current sink, A, 2^-20 (off at vC <= 0)
        il     : out signed(26 downto 0);           -- inductor current, A, 2^-20
        vc     : out signed(26 downto 0);           -- cap voltage, V, 2^-20
        vout   : out signed(26 downto 0);           -- output voltage incl. ESR drop, V, 2^-20
        iout   : out signed(26 downto 0);           -- load current, A, 2^-20
        shoot  : out std_logic_vector(1 downto 0);  -- sticky: (0) Q1+Q2 on, (1) Q3+Q4 on
        sat    : out std_logic                      -- sticky: a state hit its range limit
    );
end entity;

architecture rtl of buckboost_plant is
    subtype word is signed(26 downto 0);
    subtype acc is signed(47 downto 0);

    function sat_to(x : signed; w : natural) return signed is
        variable hi : signed(w - 1 downto 0) := (others => '1');
        variable lo : signed(w - 1 downto 0) := (others => '0');
    begin
        hi(w - 1) := '0';
        lo(w - 1) := '1';
        if x > resize(hi, x'length) then
            return hi;
        elsif x < resize(lo, x'length) then
            return lo;
        end if;
        return resize(x, w);
    end function;

    -- State range: +-(2^46 - 1), so bits 46..20 are the 27-bit outputs without overflow.
    constant ST_MAX : signed(48 downto 0) := shift_left(to_signed(1, 49), 46) - 1;
    constant ST_MIN : signed(48 downto 0) := -ST_MAX;

    signal il_st, vc_st : acc := (others => '0');
    signal il_w, vc_w   : word;

    -- stage 1
    signal q0                : std_logic_vector(4 downto 1) := (others => '0');
    -- stage 2
    signal vab_p, vab_n      : word := (others => '0');  -- vA - vB, iL > 0 / iL < 0 diodes
    signal conn_p, conn_n    : std_logic := '0';         -- inductor feeds the cap
    signal dead1             : std_logic := '0';         -- a leg is in a diode state
    signal pr_vr, pr_g       : signed(44 downto 0) := (others => '0');
    signal il1               : word := (others => '0');
    signal vc_pos1           : std_logic := '0';
    -- stage 3
    signal vl_p, vl_n        : word := (others => '0');
    signal ic_p, ic_n, io2   : word := (others => '0');
    signal dead2             : std_logic := '0';
    signal neg2              : std_logic := '0';
    -- stage 4
    signal pr_il_p, pr_il_n  : signed(44 downto 0) := (others => '0');
    signal pr_vc_p, pr_vc_n  : signed(44 downto 0) := (others => '0');
    signal pr_esr            : signed(44 downto 0) := (others => '0');
    signal dead3             : std_logic := '0';
    signal io3               : word := (others => '0');

    signal shoot_r : std_logic_vector(1 downto 0) := (others => '0');
    signal sat_r   : std_logic := '0';
begin
    il_w <= il_st(46 downto 20);
    vc_w <= vc_st(46 downto 20);

    process (clk)
        variable va_p, va_n, vb_p, vb_n : signed(27 downto 0);
        variable vc18                   : signed(17 downto 0);
        variable vr, irl                : word;
        variable d_il, d_vc             : acc;
        variable nx_il, nx_vc           : signed(48 downto 0);
        variable use_n, hold            : boolean;
    begin
        if rising_edge(clk) then
            -- stage 1: register gates
            q0 <= q;

            -- stage 2: leg node voltages (both diode directions) and the two R products
            va_p := (others => '0');
            va_n := (others => '0');
            case std_logic_vector'(q0(1) & q0(2)) is
                when "10"   => va_p := resize(vin, 28);  va_n := va_p;
                when "00"   => va_p := -resize(v_d, 28); va_n := resize(vin, 28) + v_d;
                when others => null;   -- Q2 on, or shoot-through (flagged): node at ground
            end case;
            vb_p := (others => '0');
            vb_n := (others => '0');
            conn_p <= '0';
            conn_n <= '0';
            case std_logic_vector'(q0(3) & q0(4)) is
                when "01" =>
                    vb_p := resize(vc_w, 28); vb_n := vb_p;
                    conn_p <= '1'; conn_n <= '1';
                when "00" =>
                    vb_p := resize(vc_w, 28) + v_d; conn_p <= '1';  -- Q4 body diode
                    vb_n := -resize(v_d, 28);                       -- Q3 body diode
                when others => null;   -- Q3 on, or shoot-through (flagged)
            end case;
            vab_p <= sat_to(resize(va_p, 29) - vb_p, 27);
            vab_n <= sat_to(resize(va_n, 29) - vb_n, 27);
            dead1 <= (not q0(1) and not q0(2)) or (not q0(3) and not q0(4));
            if q0(1) = '1' and q0(2) = '1' then shoot_r(0) <= '1'; end if;
            if q0(3) = '1' and q0(4) = '1' then shoot_r(1) <= '1'; end if;

            vc18 := sat_to(vc_st(46 downto 28), 18);          -- V, 2^-12
            pr_vr <= r_l * il_w;                              -- V, 2^-36
            pr_g <= g_load * vc18;                            -- A, 2^-32
            il1 <= il_w;
            vc_pos1 <= '1' when vc_st > 0 else '0';

            -- stage 3: inductor voltage, load current and cap currents
            vr := sat_to(shift_right(pr_vr, 16), 27);
            irl := sat_to(shift_right(pr_g, 12), 27);
            vl_p <= sat_to(resize(vab_p, 28) - vr, 27);
            vl_n <= sat_to(resize(vab_n, 28) - vr, 27);
            if vc_pos1 = '1' then
                irl := sat_to(resize(irl, 28) + i_load, 27);
            end if;
            io2 <= irl;
            if conn_p = '1' then
                ic_p <= sat_to(resize(il1, 28) - irl, 27);
            else
                ic_p <= sat_to(-resize(irl, 28), 27);
            end if;
            if conn_n = '1' then
                ic_n <= sat_to(resize(il1, 28) - irl, 27);
            else
                ic_n <= sat_to(-resize(irl, 28), 27);
            end if;
            dead2 <= dead1;
            neg2 <= il1(26);

            -- stage 4: increments (2^-44) and the ESR product for the output
            pr_il_p <= k_l * vl_p;
            pr_il_n <= k_l * vl_n;
            pr_vc_p <= k_c * ic_p;
            pr_vc_n <= k_c * ic_n;
            if neg2 = '1' then
                pr_esr <= esr * ic_n;
            else
                pr_esr <= esr * ic_p;
            end if;
            dead3 <= dead2;
            io3 <= io2;

            -- stage 5: accumulate. The diode direction is taken from the present iL.
            if il_st > 0 then
                use_n := false;
            elsif il_st < 0 then
                use_n := true;
            elsif dead3 = '1' then
                use_n := pr_il_p <= 0;   -- at zero: go positive only if forward biased
            else
                use_n := false;          -- no diode in the path: both directions agree
            end if;
            if use_n then
                d_il := resize(shift_right(pr_il_n, 4), 48);
                d_vc := resize(shift_right(pr_vc_n, 4), 48);
            else
                d_il := resize(shift_right(pr_il_p, 4), 48);
                d_vc := resize(shift_right(pr_vc_p, 4), 48);
            end if;
            -- at zero with a diode blocking both ways: stay at zero
            hold := dead3 = '1' and il_st = 0 and pr_il_p <= 0 and pr_il_n >= 0;
            nx_il := resize(il_st, 49) + d_il;
            nx_vc := resize(vc_st, 49) + d_vc;
            if dead3 = '1' and ((il_st > 0 and nx_il < 0) or (il_st < 0 and nx_il > 0)) then
                nx_il := (others => '0');  -- diode stops the current at zero
            end if;
            if hold then
                nx_il := (others => '0');
            end if;

            if run = '1' then
                if nx_il > ST_MAX or nx_il < ST_MIN or nx_vc > ST_MAX or nx_vc < ST_MIN then
                    sat_r <= '1';
                end if;
                il_st <= resize(sat_to(nx_il, 47), 48);
                vc_st <= resize(sat_to(nx_vc, 47), 48);
            end if;

            vout <= sat_to(resize(vc_w, 28) + shift_right(pr_esr, 16), 27);
            iout <= io3;

            if rst = '1' then
                -- clear the pipeline too, so no increment from before the reset lands after it
                q0 <= (others => '0');
                vab_p <= (others => '0');
                vab_n <= (others => '0');
                conn_p <= '0';
                conn_n <= '0';
                dead1 <= '0';
                pr_vr <= (others => '0');
                pr_g <= (others => '0');
                il1 <= (others => '0');
                vc_pos1 <= '0';
                vl_p <= (others => '0');
                vl_n <= (others => '0');
                ic_p <= (others => '0');
                ic_n <= (others => '0');
                io2 <= (others => '0');
                dead2 <= '0';
                neg2 <= '0';
                pr_il_p <= (others => '0');
                pr_il_n <= (others => '0');
                pr_vc_p <= (others => '0');
                pr_vc_n <= (others => '0');
                pr_esr <= (others => '0');
                dead3 <= '0';
                io3 <= (others => '0');
                il_st <= (others => '0');
                vc_st <= (others => '0');
                shoot_r <= (others => '0');
                sat_r <= '0';
            end if;
        end if;
    end process;

    il <= il_w;
    vc <= vc_w;
    shoot <= shoot_r;
    sat <= sat_r;
end architecture;
