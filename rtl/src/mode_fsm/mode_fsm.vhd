-- Mode FSM and u -> leg duty mapping (contract: docs/ai/contract-drafts/mode_fsm.md).
-- All values in 1/16 clk counts:
--   F = 16*period, T1 = 16*max(period - buck_bb, 0), T2 = T1 + 16*bb_boost,
--   D1MAX = F - 16, D2MAX = F - F/4 = 12*period.
-- Auto transitions (one step per u_valid, from the same u as the duties):
--   buck -> bb when u > T1 + HYST; bb -> buck when u < T1 - HYST,
--   else bb -> boost when u > T2 + HYST; boost -> bb when u < T2 - HYST.
-- Duties: buck d1 = min(u, T1 + HYST, D1MAX), d2 = 0
--         bb   d1 = min(T1, D1MAX),          d2 = clamp(u - T1, 0, D2MAX)
--         boost d1 = D1MAX,                  d2 = clamp(u - F, 0, D2MAX)
-- d1, d2 and mode_cur are registered together, 1 clk after u_valid. mode_cur holds the
-- state: 0 in open loop (where d1/d2 follow duty_buck/duty_boost every clk), else 1 buck,
-- 2 bb, 3 boost. Closed loop with run = 0 gives d1 = d2 = 0 and mode = mode_force, or buck
-- in auto. duty_act is a mux, not a register: u only changes with u_valid (cv_cc REQ-01).
-- period = 0 gives D1MAX = 0 (no wrap).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.regmap_pkg.all;

entity mode_fsm is
  generic (
    HYST : natural := 40
  );
  port (
    clk        : in  std_logic;
    rst_n      : in  std_logic;
    loop_en    : in  std_logic;
    run        : in  std_logic;
    mode_force : in  std_logic_vector(CTRL_MODE_FORCE_W - 1 downto 0);
    u          : in  std_logic_vector(12 downto 0);
    u_valid    : in  std_logic;
    period     : in  std_logic_vector(PWM_PERIOD_PERIOD_W - 1 downto 0);
    buck_bb    : in  std_logic_vector(MODE_HYST_BUCK_BB_W - 1 downto 0);
    bb_boost   : in  std_logic_vector(MODE_HYST_BB_BOOST_W - 1 downto 0);
    duty_buck  : in  std_logic_vector(13 downto 0);
    duty_boost : in  std_logic_vector(13 downto 0);
    d1         : out std_logic_vector(13 downto 0);
    d2         : out std_logic_vector(13 downto 0);
    mode_cur   : out std_logic_vector(1 downto 0);
    duty_act   : out std_logic_vector(13 downto 0)
  );
end entity mode_fsm;

architecture rtl of mode_fsm is
  constant M_BUCK  : unsigned(1 downto 0) := "01";
  constant M_BB    : unsigned(1 downto 0) := "10";
  constant M_BOOST : unsigned(1 downto 0) := "11";

  signal mode_q : unsigned(1 downto 0);
  signal d1_q   : unsigned(13 downto 0);
  signal d2_q   : unsigned(13 downto 0);

  -- Thresholds in whole clk counts (the 1/16 bits are zero); u-side compares in 1/16.
  signal t1d    : unsigned(10 downto 0);  -- period - buck_bb, bit 10 = borrow
  signal t1c    : unsigned(9 downto 0);   -- max(period - buck_bb, 0)
  signal um     : signed(15 downto 0);    -- u - HYST
  signal t1h    : unsigned(14 downto 0);  -- T1 + HYST
  signal t2c    : unsigned(10 downto 0);  -- t1c + bb_boost
  signal d1maxc : unsigned(9 downto 0);   -- max(period - 1, 0)
  signal d2max  : unsigned(13 downto 0);  -- 12 * period
  signal uu     : unsigned(14 downto 0);  -- u, 15 bits
  signal up     : unsigned(14 downto 0);  -- u + HYST
  signal t1     : unsigned(14 downto 0);
  signal t2     : unsigned(14 downto 0);
  signal f      : unsigned(14 downto 0);
  signal over1  : boolean;                -- u > T1 + HYST
  signal under1 : boolean;                -- u < T1 - HYST
  signal over2  : boolean;                -- u > T2 + HYST
  signal under2 : boolean;                -- u < T2 - HYST
  signal nmode  : unsigned(1 downto 0);
  signal nd1    : unsigned(13 downto 0);
  signal nd2    : unsigned(13 downto 0);
begin
  t1d <= resize(unsigned(period), 11) - resize(unsigned(buck_bb), 11);
  t1c <= t1d(9 downto 0) when t1d(10) = '0' else (others => '0');
  t2c <= resize(t1c, 11) + resize(unsigned(bb_boost), 11);
  d1maxc <= unsigned(period) - 1 when unsigned(period) /= 0 else (others => '0');
  d2max  <= shift_left(resize(unsigned(period), 14), 3) + shift_left(resize(unsigned(period), 14), 2);

  uu <= resize(unsigned(u), 15);
  up <= uu + HYST;
  um <= signed('0' & std_logic_vector(uu)) - HYST;
  t1 <= resize(t1c & "0000", 15);
  t2 <= t2c & "0000";
  f  <= resize(unsigned(period) & "0000", 15);

  t1h    <= t1 + HYST;
  over1  <= um > signed('0' & std_logic_vector(t1));
  under1 <= up < t1;
  over2  <= um > signed('0' & std_logic_vector(t2));
  under2 <= up < t2;

  -- Next mode: forced, or one auto step from the current one (0 counts as buck).
  process (all)
  begin
    if unsigned(mode_force) /= 0 then
      nmode <= unsigned(mode_force);
    else
      case mode_q is
        when M_BB =>
          if under1 then
            nmode <= M_BUCK;
          elsif over2 then
            nmode <= M_BOOST;
          else
            nmode <= M_BB;
          end if;
        when M_BOOST =>
          if under2 then
            nmode <= M_BB;
          else
            nmode <= M_BOOST;
          end if;
        when others =>
          if over1 then
            nmode <= M_BB;
          else
            nmode <= M_BUCK;
          end if;
      end case;
    end if;
  end process;

  -- Duties for the next mode.
  process (all)
    variable c1 : unsigned(14 downto 0);
    variable x  : signed(15 downto 0);
  begin
    case nmode is
      when M_BUCK =>
        if over1 then
          c1 := t1h;
        else
          c1 := uu;
        end if;
      when M_BB   => c1 := t1;
      when others => c1 := (others => '1');
    end case;
    if c1 > resize(d1maxc & "0000", 15) then
      nd1 <= d1maxc & "0000";
    else
      nd1 <= c1(13 downto 0);
    end if;

    if nmode = M_BB then
      x := signed('0' & uu) - signed('0' & t1);
    else
      x := signed('0' & uu) - signed('0' & f);
    end if;
    if nmode = M_BUCK or x <= 0 then
      nd2 <= (others => '0');
    elsif x > signed(resize(d2max, 16)) then
      nd2 <= d2max;
    else
      nd2 <= unsigned(x(13 downto 0));
    end if;
  end process;

  process (clk, rst_n)
  begin
    if rst_n = '0' then
      mode_q <= (others => '0');
      d1_q   <= (others => '0');
      d2_q   <= (others => '0');
    elsif rising_edge(clk) then
      if loop_en = '0' then
        mode_q <= (others => '0');
        d1_q   <= unsigned(duty_buck);
        d2_q   <= unsigned(duty_boost);
      elsif run = '0' then
        if unsigned(mode_force) /= 0 then
          mode_q <= unsigned(mode_force);
        else
          mode_q <= M_BUCK;
        end if;
        d1_q <= (others => '0');
        d2_q <= (others => '0');
      elsif u_valid = '1' then
        mode_q <= nmode;
        d1_q   <= nd1;
        d2_q   <= nd2;
      end if;
    end if;
  end process;

  d1       <= std_logic_vector(d1_q);
  d2       <= std_logic_vector(d2_q);
  mode_cur <= std_logic_vector(mode_q);
  duty_act <= (others => '0') when rst_n = '0' else
              std_logic_vector(resize(unsigned(u), 14)) when loop_en = '1' else
              duty_buck;
end architecture rtl;
