-- CV controller: one integer PI loop on a bit-serial MAC, anti-windup and soft start
-- (contract: docs/ai/contract-drafts/cv_cc.md, CV-only since D-20261118-area-cuts).
--
-- One update per pair_valid. The arithmetic runs on one 13-bit subtractor (e) and one
-- 15-bit adder (hs). The adder sits in a right-shift shift-add multiplier P = {H, M}
-- (H: 15-bit partial sum at P[26:12], M: 12-bit multiplier at P[11:0]), one multiplier
-- bit per shift clk. Other terms go into H on clks without a shift: a value added to H
-- after j of the 12 shifts adds value * 2^j to the final P, and a value preloaded into H
-- adds itself.
--   IDLE  pair_valid: d = vref - vset on the subtractor; land = |d| <= ss_rate (this
--         update's ss_done); latch boost. P = {land ? vset : vref, ss_rate}
--   SA    H += M (ss_rate) when stepping up, H += NOT M when stepping down
--   SB    H += 1 when stepping down (so H = vref - ss_rate); vref = H; P = {0, KP_V}
--   MP    12 - s shifts adding e = vref - adc_v, acc >> 12 injected after shift 8 - s:
--         P = KP' * e + (acc >> 12) * 256, so P >> 8 = u_raw    (13 - s clk)
--   AP    A = clamp(P >> 8, 0, U_MAX); P = {acc mod 4096, KI_V}
--   MK    s M-only shifts (M = KI'), 12 shifts adding e, acc >> 12 injected after
--         shift 12: P = KI' * e + acc                           (13 + s clk)
--   INT   acc = clamp(P, +-L << 12) unless held by anti-windup;
--         u, ss_done update with u_valid
-- KP' = KP_V << gain_boost[1:0] and KI' = KI_V >> gain_boost[5:4] in boost, else the
-- register gains (see "Boost gain shifts" below). u_valid comes 28 to 34 clk after
-- pair_valid (MAC_MAX = 100). A pair_valid during an update is ignored (pairs come once
-- per PWM period, >= 200 clk apart).
--
-- Widths: |H| < 2^14 at every clk (worst case one shift after the pass-1 inject:
-- (511 * 4095 + 256 * 8190) / 256 = 16367), and the pass-2 result |acc + KI' * e| < 2^26.
-- A holds the clamped output, not u_raw: u_raw >= U_MAX <=> A = U_MAX and u_raw <= 0 <=>
-- A = 0, so the anti-windup test reads A.
--
-- The error is formed from the inputs on every clk, so adc_v, the gains, gain_boost and
-- int_limit must hold from pair_valid to u_valid (adc_sel registers adc_v at pair_valid;
-- the regfile values are static during an update). vset, ss_rate and mode are only used
-- on the pair_valid clk.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.regmap_pkg.all;

entity cv_cc is
  generic (
    U_MAX   : natural := 7000;
    MAC_MAX : natural := 100            -- contract bound; this design takes <= 34 clk
  );
  port (
    clk        : in  std_logic;
    rst_n      : in  std_logic;
    run        : in  std_logic;
    pair_valid : in  std_logic;
    adc_v      : in  std_logic_vector(11 downto 0);
    vset       : in  std_logic_vector(VSET_CODE_W - 1 downto 0);
    kp_v       : in  std_logic_vector(KP_V_GAIN_W - 1 downto 0);
    ki_v       : in  std_logic_vector(KI_V_GAIN_W - 1 downto 0);
    gain_boost : in  std_logic_vector(GAIN_BOOST_SCALE_W - 1 downto 0);
    int_limit  : in  std_logic_vector(INT_LIMIT_LIMIT_W - 1 downto 0);
    ss_rate    : in  std_logic_vector(SS_RATE_STEP_W - 1 downto 0);
    mode       : in  std_logic_vector(1 downto 0);
    u          : out std_logic_vector(12 downto 0);
    u_valid    : out std_logic;
    ss_done    : out std_logic
  );
end entity cv_cc;

architecture rtl of cv_cc is
  constant NB : natural := 12;          -- multiplier field and shifts per pass

  type state_t is (S_IDLE, S_SA, S_SB, S_MP, S_AP, S_MK, S_INT);
  signal state : state_t;
  signal cnt   : unsigned(3 downto 0);  -- MAC clk, 0 .. 12

  signal vref  : unsigned(11 downto 0);
  signal acc   : signed(25 downto 0);
  signal p     : signed(26 downto 0);   -- [26:12] partial sum H, [11:0] multiplier M
  signal a     : unsigned(12 downto 0); -- clamped output of this update
  signal boost : std_logic;             -- mode = 3, sampled at pair_valid
  signal ssd_n : std_logic;             -- ss_done of this update (land)
  signal dn    : std_logic;             -- soft start steps down this update
  signal u_q   : unsigned(12 downto 0);

  signal e       : signed(12 downto 0); -- vref - adc_v (in IDLE: vref - vset)
  signal land    : boolean;             -- |vref - vset| <= ss_rate, valid in IDLE
  signal down    : std_logic;           -- vref > vset, valid in IDLE
  signal inj     : boolean;             -- add acc >> 12 to H, no shift
  signal hs      : signed(14 downto 0); -- the adder
  signal bst_now : std_logic;           -- boost for this update
  signal s1      : unsigned(1 downto 0);-- KP left shift
  signal s2      : unsigned(1 downto 0);-- KI right shift
  signal gain    : unsigned(7 downto 0);-- next multiplier, KP_V or KI_V
  signal msh     : boolean;             -- M-only shift (pass 2, drops KI LSBs)
  signal nv      : signed(25 downto 0); -- clamped P
  signal hold    : boolean;             -- anti-windup
begin
  -- One subtractor: vref - vset for the soft start (IDLE), vref - adc_v otherwise.
  process (all)
    variable b : std_logic_vector(11 downto 0);
  begin
    if state = S_IDLE then
      b := vset;
    else
      b := adc_v;
    end if;
    e <= signed('0' & vref) - signed('0' & b);
  end process;

  -- Soft start decision from d = e (IDLE). With x = d XOR its sign, |d| = x for d >= 0
  -- and x + 1 for d < 0.
  process (all)
    variable x : unsigned(11 downto 0);
    variable r : unsigned(11 downto 0);
  begin
    if e(12) = '1' then
      x := unsigned(not e(11 downto 0));
    else
      x := unsigned(e(11 downto 0));
    end if;
    r := resize(unsigned(ss_rate), 12);
    land <= (e(12) = '0' and x <= r) or (e(12) = '1' and x < r);
    down <= '1' when e(12) = '0' and e /= 0 else '0';
  end process;

  -- Boost gain shifts by timing, with no shifter on the gains. M is loaded with the plain
  -- register gain. Pass 1 starts at cnt = s (s = gain_boost[1:0] in boost, else 0), so it
  -- makes 12 - s shifts with the inject after 8 - s of them: P = 2^s * KP * e + 256 *
  -- (acc >> 12) = KP' * e + 256 * (acc >> 12). Pass 2 starts at cnt = -s (s =
  -- gain_boost[5:4] in boost, else 0) and first makes s M-only shifts (cnt 13 .. 15, H
  -- held), which drop the low s bits of KI: M = KI >> s = KI', then 12 shifts as usual.
  bst_now <= mode(1) and mode(0) when state = S_IDLE else boost;
  s1 <= unsigned(gain_boost(1 downto 0)) when bst_now = '1' else "00";
  s2 <= unsigned(gain_boost(5 downto 4)) when bst_now = '1' else "00";
  gain <= unsigned(kp_v) when state = S_SB else unsigned(ki_v);

  inj <= (state = S_MP and cnt = 8) or (state = S_MK and cnt = NB);
  msh <= state = S_MK and cnt(3 downto 2) = "11" and cnt(1 downto 0) /= "00";

  process (all)
    variable opnd : signed(14 downto 0);
  begin
    opnd := (others => '0');
    if inj then
      opnd := resize(acc(25 downto 12), 15);
    elsif state = S_SA then
      if ssd_n = '0' then
        opnd := signed(resize(unsigned(p(7 downto 0)), 15));
        if dn = '1' then
          opnd := not opnd;
        end if;
      end if;
    elsif state = S_SB then
      opnd(0) := dn and not ssd_n;
    elsif p(0) = '1' then
      opnd := resize(e, 15);
    end if;
    hs <= p(26 downto NB) + opnd;
  end process;

  -- Integrator clamp. lim = L << 12 with L = 2 * int_limit. With hi = P >> 12 and
  -- x = hi XOR its sign: P >= 0 clamps when x >= L (x = L with a nonzero fraction is over
  -- the limit; x = L with a zero fraction is the limit itself, so clamping is exact);
  -- P < 0 has x = -hi - 1, so x >= L <=> hi < -L <=> P < -lim.
  process (all)
    variable hi : signed(14 downto 0);
    variable x  : unsigned(13 downto 0);
    variable l  : unsigned(13 downto 0);
  begin
    hi := p(26 downto 12);
    if hi(14) = '1' then
      x := unsigned(not hi(13 downto 0));
    else
      x := unsigned(hi(13 downto 0));
    end if;
    l := unsigned('0' & int_limit & '0');
    if x >= l then
      if hi(14) = '1' then
        nv <= signed(0 - l) & x"000";
      else
        nv <= signed(l) & x"000";
      end if;
    else
      nv <= p(25 downto 0);
    end if;
  end process;

  hold <= (a = U_MAX and e > 0) or (a = 0 and e < 0);

  u <= std_logic_vector(u_q);

  -- Datapath registers without reset: p and a are always loaded before they are read.
  process (clk)
    variable r : signed(18 downto 0);
  begin
    if rising_edge(clk) then
      case state is
        when S_IDLE =>
          if land then
            p <= signed("000" & vset & x"0" & ss_rate);
          else
            p <= signed("000" & std_logic_vector(vref) & x"0" & ss_rate);
          end if;
        when S_SA =>
          p(26 downto NB) <= hs;
        when S_SB =>
          p <= signed(resize(gain, 27));
        when S_AP =>
          p <= signed("000" & unsigned(acc(11 downto 0)) & x"0" & gain);
          r := p(26 downto 8);
          if r <= 0 then
            a <= (others => '0');
          elsif r >= U_MAX then
            a <= to_unsigned(U_MAX, 13);
          else
            a <= unsigned(r(12 downto 0));
          end if;
        when S_MP | S_MK =>
          if msh then
            p(NB - 1 downto 0) <= '0' & p(NB - 1 downto 1);
          elsif inj then
            p(26 downto NB) <= hs;
          else
            p <= shift_right(hs & p(NB - 1 downto 0), 1);
          end if;
        when others =>
          null;
      end case;
    end if;
  end process;

  process (clk, rst_n)
  begin
    if rst_n = '0' then
      state   <= S_IDLE;
      cnt     <= (others => '0');
      vref    <= (others => '0');
      acc     <= (others => '0');
      boost   <= '0';
      ssd_n   <= '0';
      dn      <= '0';
      u_q     <= (others => '0');
      u_valid <= '0';
      ss_done <= '0';
    elsif rising_edge(clk) then
      u_valid <= '0';
      if run = '0' then
        state   <= S_IDLE;
        cnt     <= (others => '0');
        vref    <= (others => '0');
        acc     <= (others => '0');
        u_q     <= (others => '0');
        ss_done <= '0';
      else
        case state is
          when S_IDLE =>
            if pair_valid = '1' then
              ssd_n <= '1' when land else '0';
              dn    <= down;
              boost <= bst_now;
              state <= S_SA;
            end if;

          when S_SA =>
            state <= S_SB;

          when S_SB =>
            vref  <= unsigned(hs(11 downto 0));
            cnt   <= "00" & s1;
            state <= S_MP;

          when S_MP | S_MK =>
            if cnt = NB then
              cnt <= (others => '0');
              if state = S_MP then
                state <= S_AP;
              else
                state <= S_INT;
              end if;
            else
              cnt <= cnt + 1;
            end if;

          when S_AP =>
            cnt   <= 0 - ("00" & s2);
            state <= S_MK;

          when S_INT =>
            if not hold then
              acc <= nv;
            end if;
            u_q     <= a;
            ss_done <= ssd_n;
            u_valid <= '1';
            state   <= S_IDLE;
        end case;
      end if;
    end if;
  end process;

end architecture rtl;
