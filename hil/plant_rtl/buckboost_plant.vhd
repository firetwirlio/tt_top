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
-- Timing: the gate-derived terms go through a 3-register pipeline, so q sampled on edge k
-- changes the state at edge k+4 (contract latency). The L-C coupling (vC in the inductor
-- voltage, iL in the cap current) uses the present state every clock: one multiply per
-- state in the feedback path. A delayed coupling pumps energy into the LC resonance; plain
-- forward Euler only adds w0^2 * dt / 2 (~10 s^-1), far below the circuit's own damping.
-- The damping terms (r_l * iL and the load current) are pipelined; their few-clock delay
-- doesn't add energy. il, vc, iout and vout all describe the same clock.
--
-- Scaling of every port is in docs/ai/contract-drafts/hil_plant.md.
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

    -- Gate-derived terms of one clock, for both diode directions (p: iL > 0, n: iL < 0).
    -- The inductor voltage is va - vb - (conn ? vC : 0) - r_l * iL; the cap gets iL when
    -- conn = 1.
    type leg_terms is record
        va_p, va_n : signed(27 downto 0);   -- node A
        vb_p, vb_n : signed(27 downto 0);   -- node B, excluding the vC term
        conn_p     : std_logic;             -- node B on the cap (Q4 or its diode)
        conn_n     : std_logic;
        dead       : std_logic;             -- a leg is in a diode state
    end record;
    constant TERMS_ZERO : leg_terms := ((others => '0'), (others => '0'), (others => '0'),
                                        (others => '0'), '0', '0', '0');
    type terms_pipe is array (1 to 3) of leg_terms;

    -- State range: +-(2^46 - 1), so bits 46..20 are the 27-bit outputs without overflow.
    constant ST_MAX : signed(48 downto 0) := shift_left(to_signed(1, 49), 46) - 1;
    constant ST_MIN : signed(48 downto 0) := -ST_MAX;

    signal il_st, vc_st : acc := (others => '0');
    signal il_w, vc_w   : word;

    signal q0     : std_logic_vector(4 downto 1) := (others => '0');
    signal terms  : terms_pipe := (others => TERMS_ZERO);

    -- pipelined damping terms (from the state one and two clocks back)
    signal pr_vr  : signed(44 downto 0) := (others => '0');
    signal vr_d   : word := (others => '0');                -- r_l * iL, V, 2^-20
    signal io_d   : word := (others => '0');                -- load current, A, 2^-20

    -- present-clock load current and cap current (combinational, for the outputs)
    signal io_now  : word;
    signal ic_out  : word;

    signal shoot_r : std_logic_vector(1 downto 0) := (others => '0');
    signal sat_r   : std_logic := '0';

    function load_current(vc_s : acc; g : signed; i_sink : signed) return word is
        variable vc18 : signed(17 downto 0);
        variable i    : word;
    begin
        vc18 := sat_to(vc_s(46 downto 28), 18);                   -- V, 2^-12
        i := sat_to(shift_right(g * vc18, 12), 27);               -- A, 2^-20
        if vc_s > 0 then
            i := sat_to(resize(i, 28) + i_sink, 27);
        end if;
        return i;
    end function;
begin
    il_w <= il_st(46 downto 20);
    vc_w <= vc_st(46 downto 20);

    io_now <= load_current(vc_st, g_load, i_load);

    -- cap current of the present clock, with the diode direction from the present iL
    process (all)
        variable conn : std_logic;
    begin
        if il_st < 0 then
            conn := terms(3).conn_n;
        else
            conn := terms(3).conn_p;
        end if;
        if conn = '1' then
            ic_out <= sat_to(resize(il_w, 28) - io_now, 27);
        else
            ic_out <= sat_to(-resize(io_now, 28), 27);
        end if;
    end process;

    vout <= sat_to(resize(vc_w, 28) + shift_right(esr * ic_out, 16), 27);
    iout <= io_now;

    process (clk)
        variable t                    : leg_terms;
        variable vl_p, vl_n           : word;
        variable ic_p, ic_n           : word;
        variable pr_il_p, pr_il_n     : signed(44 downto 0);
        variable pr_vc_p, pr_vc_n     : signed(44 downto 0);
        variable vcc                  : signed(27 downto 0);
        variable d_il, d_vc           : acc;
        variable nx_il, nx_vc         : signed(48 downto 0);
        variable use_n, hold          : boolean;
    begin
        if rising_edge(clk) then
            -- gate pipeline: register q, then the node terms, then two delay stages
            q0 <= q;

            t := TERMS_ZERO;
            case std_logic_vector'(q0(1) & q0(2)) is
                when "10"   => t.va_p := resize(vin, 28);  t.va_n := t.va_p;
                when "00"   => t.va_p := -resize(v_d, 28); t.va_n := resize(vin, 28) + v_d;
                when others => null;   -- Q2 on, or shoot-through (flagged): node at ground
            end case;
            case std_logic_vector'(q0(3) & q0(4)) is
                when "01" =>
                    t.conn_p := '1'; t.conn_n := '1';
                when "00" =>
                    t.vb_p := resize(v_d, 28);  t.conn_p := '1';   -- Q4 body diode
                    t.vb_n := -resize(v_d, 28);                    -- Q3 body diode
                when others => null;   -- Q3 on, or shoot-through (flagged)
            end case;
            t.dead := (not q0(1) and not q0(2)) or (not q0(3) and not q0(4));
            terms(1) <= t;
            terms(2) <= terms(1);
            terms(3) <= terms(2);
            if q0(1) = '1' and q0(2) = '1' then shoot_r(0) <= '1'; end if;
            if q0(3) = '1' and q0(4) = '1' then shoot_r(1) <= '1'; end if;

            -- damping terms, pipelined
            pr_vr <= r_l * il_w;                                    -- V, 2^-36
            vr_d <= sat_to(shift_right(pr_vr, 16), 27);
            io_d <= io_now;

            -- increments from the present state and the gate terms of this clock
            t := terms(3);
            vcc := resize(vc_w, 28);
            if t.conn_p = '1' then
                vl_p := sat_to(resize(t.va_p, 30) - t.vb_p - vcc - vr_d, 27);
                ic_p := sat_to(resize(il_w, 28) - io_d, 27);
            else
                vl_p := sat_to(resize(t.va_p, 30) - t.vb_p - vr_d, 27);
                ic_p := sat_to(-resize(io_d, 28), 27);
            end if;
            if t.conn_n = '1' then
                vl_n := sat_to(resize(t.va_n, 30) - t.vb_n - vcc - vr_d, 27);
                ic_n := sat_to(resize(il_w, 28) - io_d, 27);
            else
                vl_n := sat_to(resize(t.va_n, 30) - t.vb_n - vr_d, 27);
                ic_n := sat_to(-resize(io_d, 28), 27);
            end if;
            pr_il_p := k_l * vl_p;                                  -- 2^-44
            pr_il_n := k_l * vl_n;
            pr_vc_p := k_c * ic_p;
            pr_vc_n := k_c * ic_n;

            -- accumulate; the diode direction is taken from the present iL
            if il_st > 0 then
                use_n := false;
            elsif il_st < 0 then
                use_n := true;
            elsif t.dead = '1' then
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
            hold := t.dead = '1' and il_st = 0 and pr_il_p <= 0 and pr_il_n >= 0;
            nx_il := resize(il_st, 49) + d_il;
            nx_vc := resize(vc_st, 49) + d_vc;
            if t.dead = '1' and ((il_st > 0 and nx_il < 0) or (il_st < 0 and nx_il > 0)) then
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

            if rst = '1' then
                -- clear the pipeline too, so no increment from before the reset lands after it
                q0 <= (others => '0');
                terms <= (others => TERMS_ZERO);
                pr_vr <= (others => '0');
                vr_d <= (others => '0');
                io_d <= (others => '0');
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
