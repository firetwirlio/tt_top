-- CV/CC controller: two integer PI loops on one bit-serial MAC, min-select, anti-windup,
-- bumpless tracking and soft start (contract: docs/ai/contract-drafts/cv_cc.md).
--
-- One update per pair_valid, all on the same shift-add multiplier P (right-shift form:
-- multiplier in the low 11 bits, partial sum in the high 14 bits, 11 clk per product):
--   IDLE  pair_valid: step vref toward vset, latch boost and this update's ss_done,
--         load P with KP_V'
--   MV    P = KP_V' * ev                      (11 clk)
--   AV    A = out_v = (P >> 8) + (acc_v >> 12), load P with KP_I'
--   MI    P = KP_I' * ei                      (11 clk)
--   AI    out_i = (P >> 8) + (acc_i >> 12); cc = out_i < out_v (tie to CV);
--         A = u_raw (the winner's out); load P with the winner's KI'
--   MK    P = KI_w' * e_w                     (11 clk)
--   INT   winner acc = clamp(acc + P, +-lim), skipped when saturated in the direction of e_w
--   TRK   loser acc = min(u, L) << 12; u, cc_active, ss_done update with u_valid
-- u_valid comes 38 clk after pair_valid. A pair_valid during an update is ignored (pairs
-- come once per PWM period, >= 200 clk apart).
--
-- Area: both integrators load from one shared value bus (nv) with separate enables, and
-- all four gains go through one mux and one right shifter: KP' = (KP & "000") >> (3 - s)
-- = KP << s, KI' = KI >> s, both as an 11-bit multiplier, so (KP << s) * e >> 8 is exact.
--
-- The errors are formed from the inputs on every clk, so adc_v, adc_i, iset, the gains,
-- gain_boost and int_limit must hold from pair_valid to u_valid (adc_sel registers adc_v
-- and adc_i at pair_valid; the regfile values are static during an update). vset, ss_rate
-- and mode are only used on the pair_valid clk.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.regmap_pkg.all;

entity cv_cc is
  generic (
    U_MAX   : natural := 7000;
    MAC_MAX : natural := 100            -- contract bound; this design takes 38 clk
  );
  port (
    clk        : in  std_logic;
    rst_n      : in  std_logic;
    run        : in  std_logic;
    pair_valid : in  std_logic;
    adc_v      : in  std_logic_vector(11 downto 0);
    adc_i      : in  std_logic_vector(11 downto 0);
    vset       : in  std_logic_vector(VSET_CODE_W - 1 downto 0);
    iset       : in  std_logic_vector(ISET_CODE_W - 1 downto 0);
    kp_v       : in  std_logic_vector(KP_V_GAIN_W - 1 downto 0);
    ki_v       : in  std_logic_vector(KI_V_GAIN_W - 1 downto 0);
    kp_i       : in  std_logic_vector(KP_I_GAIN_W - 1 downto 0);
    ki_i       : in  std_logic_vector(KI_I_GAIN_W - 1 downto 0);
    gain_boost : in  std_logic_vector(GAIN_BOOST_SCALE_W - 1 downto 0);
    int_limit  : in  std_logic_vector(INT_LIMIT_LIMIT_W - 1 downto 0);
    ss_rate    : in  std_logic_vector(SS_RATE_STEP_W - 1 downto 0);
    mode       : in  std_logic_vector(1 downto 0);
    u          : out std_logic_vector(12 downto 0);
    u_valid    : out std_logic;
    cc_active  : out std_logic;
    ss_done    : out std_logic
  );
end entity cv_cc;

architecture rtl of cv_cc is
  constant NB : natural := 11;          -- multiplier bits: KP << 3 is at most 2040

  type state_t is (S_IDLE, S_MV, S_AV, S_MI, S_AI, S_MK, S_INT, S_TRK);
  signal state : state_t;
  signal cnt   : unsigned(3 downto 0);  -- MAC step, 0 .. NB-1

  signal vref  : unsigned(11 downto 0);
  signal acc_v : signed(25 downto 0);
  signal acc_i : signed(25 downto 0);
  signal p     : signed(24 downto 0);   -- [24:11] partial sum, [10:0] multiplier
  signal a     : signed(16 downto 0);   -- out_v, then u_raw
  signal boost : std_logic;             -- mode = 3, sampled at pair_valid
  signal cc_n  : std_logic;             -- cc of this update
  signal ssd_n : std_logic;             -- ss_done of this update
  signal u_q   : unsigned(12 downto 0);

  signal sel_i  : std_logic;            -- MAC works on the CC loop
  signal e      : signed(12 downto 0);  -- error of the selected loop
  signal acc_s  : signed(25 downto 0);  -- integrator of the selected loop
  signal out_s  : signed(16 downto 0);  -- (P >> 8) + (acc_s >> 12)
  signal cc_new : std_logic;            -- out_i < out_v, valid in AI
  signal gload  : signed(24 downto 0);  -- next gain, as a fresh P
  signal u_c    : unsigned(12 downto 0);-- clamp(a, 0, U_MAX)
  signal lhi    : signed(14 downto 0);  -- L = 2 * int_limit
  signal sat_lo : boolean;              -- u_raw <= 0
  signal sat_hi : boolean;              -- u_raw >= U_MAX
  signal sum    : signed(26 downto 0);  -- acc_s + P
  signal nv     : signed(25 downto 0);  -- value bus into both integrators
  signal we_v   : boolean;
  signal we_i   : boolean;
begin
  sel_i <= '1' when state = S_MI or state = S_AI
                    or ((state = S_MK or state = S_INT) and cc_n = '1') else '0';

  -- One subtractor for both errors.
  process (all)
    variable x, y : std_logic_vector(11 downto 0);
  begin
    if sel_i = '1' then
      x := iset;
      y := adc_i;
    else
      x := std_logic_vector(vref);
      y := adc_v;
    end if;
    e <= signed('0' & x) - signed('0' & y);
  end process;

  acc_s  <= acc_i when sel_i = '1' else acc_v;
  out_s  <= p(24 downto 8) + resize(acc_s(25 downto 12), 17);
  cc_new <= '1' when out_s < a else '0';

  -- Gain for the next product: KP_V (from IDLE), KP_I (from AV), the winner's KI (from AI).
  process (all)
    variable bst  : std_logic;
    variable k    : std_logic_vector(7 downto 0);
    variable word : unsigned(NB - 1 downto 0);
    variable sh   : unsigned(1 downto 0);
  begin
    if state = S_IDLE then
      bst := mode(1) and mode(0);
    else
      bst := boost;
    end if;
    if state = S_IDLE then
      k := kp_v;
    elsif state = S_AV then
      k := kp_i;
    elsif cc_new = '1' then
      k := ki_i;
    else
      k := ki_v;
    end if;
    if state = S_AI then
      word := "000" & unsigned(k);
      if bst = '1' then
        sh := unsigned(gain_boost(5 downto 4));
      else
        sh := "00";
      end if;
    else
      word := unsigned(k) & "000";
      if bst = '1' then
        sh := not unsigned(gain_boost(1 downto 0));
      else
        sh := "11";
      end if;
    end if;
    gload <= signed(resize(shift_right(word, to_integer(sh)), 25));
  end process;

  sat_lo <= a <= 0;
  sat_hi <= a >= U_MAX;
  u_c <= (others => '0') when sat_lo else
         to_unsigned(U_MAX, 13) when sat_hi else
         unsigned(a(12 downto 0));

  lhi <= signed(resize(unsigned(int_limit & '0'), 15));
  sum <= resize(acc_s, 27) + resize(p, 27);

  -- Integrator value bus and enables. lim = L << 12 has 12 zero fraction bits, so the
  -- clamp compares only sum >> 12: sum > lim <=> hi > L or (hi = L and frac /= 0),
  -- sum < -lim <=> hi + L < 0.
  process (all)
    variable hi : signed(14 downto 0);
  begin
    hi := sum(26 downto 12);
    if run = '0' then
      nv <= (others => '0');
    elsif state = S_TRK then
      if u_c < unsigned(int_limit & '0') then
        nv <= signed(resize(u_c & x"000", 26));
      else
        nv <= lhi(13 downto 0) & x"000";
      end if;
    elsif hi > lhi or (hi = lhi and sum(11 downto 0) /= 0) then
      nv <= lhi(13 downto 0) & x"000";
    elsif hi + lhi < 0 then
      nv <= (-lhi(13 downto 0)) & x"000";
    else
      nv <= sum(25 downto 0);
    end if;
  end process;

  -- Winner in INT unless anti-windup holds it; loser in TRK; both when run = 0.
  process (all)
    variable w_int, w_trk : boolean;
  begin
    w_int := state = S_INT and not ((sat_hi and e > 0) or (sat_lo and e < 0));
    w_trk := state = S_TRK;
    we_v <= run = '0' or (w_int and cc_n = '0') or (w_trk and cc_n = '1');
    we_i <= run = '0' or (w_int and cc_n = '1') or (w_trk and cc_n = '0');
  end process;

  u <= std_logic_vector(u_q);

  process (clk, rst_n)
    variable d    : signed(12 downto 0);
    variable st   : signed(13 downto 0);
    variable m    : signed(13 downto 0);
    variable hs   : signed(13 downto 0);
    variable land : boolean;
  begin
    if rst_n = '0' then
      state     <= S_IDLE;
      cnt       <= (others => '0');
      vref      <= (others => '0');
      acc_v     <= (others => '0');
      acc_i     <= (others => '0');
      p         <= (others => '0');
      a         <= (others => '0');
      boost     <= '0';
      cc_n      <= '0';
      ssd_n     <= '0';
      u_q       <= (others => '0');
      u_valid   <= '0';
      cc_active <= '0';
      ss_done   <= '0';
    elsif rising_edge(clk) then
      u_valid <= '0';
      if we_v then
        acc_v <= nv;
      end if;
      if we_i then
        acc_i <= nv;
      end if;
      if run = '0' then
        state     <= S_IDLE;
        cnt       <= (others => '0');
        vref      <= (others => '0');
        u_q       <= (others => '0');
        cc_active <= '0';
        ss_done   <= '0';
      else
        case state is
          when S_IDLE =>
            if pair_valid = '1' then
              -- Soft start: step by st = +-ss_rate toward vset. m = (vset - vref) - st;
              -- the step lands on or passes vset when m is 0 or has flipped sign.
              d  := signed('0' & vset) - signed('0' & vref);
              st := signed(resize(unsigned(ss_rate), 14));
              if d < 0 then
                st := -st;
              end if;
              m    := resize(d, 14) - st;
              land := m = 0 or m(13) /= d(12);
              if land then
                vref <= unsigned(vset);
              else
                m    := signed(resize(vref, 14)) + st;
                vref <= unsigned(m(11 downto 0));
              end if;
              ssd_n <= '1' when land else '0';
              boost <= mode(1) and mode(0);
              p     <= gload;
              cnt   <= (others => '0');
              state <= S_MV;
            end if;

          when S_MV | S_MI | S_MK =>
            -- One shift-add step: add e at the top when the multiplier LSB is 1, shift right.
            hs := p(24 downto NB);
            if p(0) = '1' then
              hs := hs + resize(e, 14);
            end if;
            p <= shift_right(hs & p(NB - 1 downto 0), 1);
            if cnt = NB - 1 then
              cnt <= (others => '0');
              case state is
                when S_MV   => state <= S_AV;
                when S_MI   => state <= S_AI;
                when others => state <= S_INT;
              end case;
            else
              cnt <= cnt + 1;
            end if;

          when S_AV =>
            a     <= out_s;
            p     <= gload;
            state <= S_MI;

          when S_AI =>
            if cc_new = '1' then
              a <= out_s;
            end if;
            cc_n  <= cc_new;
            p     <= gload;
            state <= S_MK;

          when S_INT =>
            state <= S_TRK;

          when S_TRK =>
            u_q       <= u_c;
            cc_active <= cc_n;
            ss_done   <= ssd_n;
            u_valid   <= '1';
            state     <= S_IDLE;
        end case;
      end if;
    end if;
  end process;

end architecture rtl;
