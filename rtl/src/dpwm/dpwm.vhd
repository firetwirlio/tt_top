-- Two trailing-edge PWM legs on one period counter (contract: docs/contracts/dpwm.md).
-- Buck leg: active Q1, complementary Q2. Boost leg: active Q3, complementary Q4.
-- Per leg, with c = counter and d = this period's integer duty after dither:
--   d = 0:        complementary on all period
--   d >= period:  active on all period
--   otherwise:    active for dt_rise <= c < d, complementary for d + dt_fall <= c < period
-- period, d1, d2, dt_*, dither_en and sample_point are captured at the start of each period.
-- pwm_q, period_end, sample_strobe and period_index are all registered from the same
-- counter value, so they line up with each other one clk after the counter.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity dpwm is
  port (
    clk           : in  std_logic;
    rst_n         : in  std_logic;
    period        : in  std_logic_vector(9 downto 0);
    d1            : in  std_logic_vector(13 downto 0);
    d2            : in  std_logic_vector(13 downto 0);
    dt_rise       : in  std_logic_vector(4 downto 0);
    dt_fall       : in  std_logic_vector(4 downto 0);
    dither_en     : in  std_logic;
    sample_point  : in  std_logic_vector(9 downto 0);
    pwm_q         : out std_logic_vector(3 downto 0);
    period_end    : out std_logic;
    sample_strobe : out std_logic;
    period_index  : out std_logic_vector(3 downto 0)
  );
end entity dpwm;

architecture rtl of dpwm is
  signal started : std_logic;
  signal cnt     : unsigned(9 downto 0);
  signal n       : unsigned(9 downto 0);
  signal sample_at : unsigned(9 downto 0);
  signal da, db  : unsigned(10 downto 0);
  signal rise    : unsigned(4 downto 0);
  signal fall    : unsigned(4 downto 0);
  signal idx     : unsigned(3 downto 0);
  signal last    : std_logic;

  -- Integer counts for this period from a 10.4 duty: +1 when bitrev4(idx) < frac.
  function dithered(duty : std_logic_vector(13 downto 0); k : unsigned(3 downto 0);
                    en : std_logic) return unsigned is
    variable rev : unsigned(3 downto 0);
    variable d   : unsigned(10 downto 0);
  begin
    rev := k(0) & k(1) & k(2) & k(3);
    d   := resize(unsigned(duty(13 downto 4)), 11);
    if en = '1' and rev < unsigned(duty(3 downto 0)) then
      d := d + 1;
    end if;
    return d;
  end function;

  -- (active, complementary) for one leg at counter c.
  function leg(c : unsigned(9 downto 0); d : unsigned(10 downto 0); p : unsigned(9 downto 0);
               r, f : unsigned(4 downto 0)) return std_logic_vector is
    variable act, comp : std_logic;
  begin
    act  := '0';
    comp := '0';
    if d = 0 then
      comp := '1';
    elsif d >= p then
      act := '1';
    else
      if c >= r and c < d then
        act := '1';
      end if;
      if ('0' & c) >= d + f then
        comp := '1';
      end if;
    end if;
    return act & comp;
  end function;
begin
  -- Last count of the period; a period of 0 or 1 behaves as 1.
  last <= '1' when cnt + 1 >= n else '0';

  process (clk, rst_n)
    variable k    : unsigned(3 downto 0);
    variable a, b : std_logic_vector(1 downto 0);
  begin
    if rst_n = '0' then
      started       <= '0';
      cnt           <= (others => '0');
      n             <= (others => '0');
      sample_at     <= (others => '0');
      da            <= (others => '0');
      db            <= (others => '0');
      rise          <= (others => '0');
      fall          <= (others => '0');
      idx           <= (others => '0');
      pwm_q         <= (others => '0');
      period_end    <= '0';
      sample_strobe <= '0';
      period_index  <= (others => '0');
    elsif rising_edge(clk) then
      if started = '0' or last = '1' then
        -- Period start: capture settings for the whole period.
        if started = '0' then
          k := (others => '0');
        else
          k := idx + 1;
        end if;
        started <= '1';
        cnt     <= (others => '0');
        idx     <= k;
        n       <= unsigned(period);
        sample_at <= unsigned(sample_point);
        da      <= dithered(d1, k, dither_en);
        db      <= dithered(d2, k, dither_en);
        rise    <= unsigned(dt_rise);
        fall    <= unsigned(dt_fall);
      else
        cnt <= cnt + 1;
      end if;

      if started = '1' then
        a := leg(cnt, da, n, rise, fall);
        b := leg(cnt, db, n, rise, fall);
        pwm_q         <= b(0) & b(1) & a(0) & a(1);
        period_end    <= last;
        period_index  <= std_logic_vector(idx);
        -- cnt only reaches 0 .. n-1 for a nonzero period. The period=0
        -- fallback runs for one clock but has no valid sample position.
        if cnt = sample_at and n /= 0 then
          sample_strobe <= '1';
        else
          sample_strobe <= '0';
        end if;
      end if;
    end if;
  end process;

end architecture rtl;
