-- Last logic between the DPWM and the gate pins Q1..Q4
-- (contract: docs/ai/contract-drafts/gate_safety.md, architecture.md "Gate safety rules").
-- Bit order of pwm_q and q: 0 = Q1 buck HS, 1 = Q2 buck LS, 2 = Q3 boost LS, 3 = Q4 boost HS.
--
--   il        = pwm_q with the interlock: a leg whose HS and LS are both requested gets
--               both low (Blake 11-17, Q1).
--   gate_allow = ena and rst_n and hw_kill_n_raw and ocp_n_raw and enable
--               and not fault_latched
--   q         = il and gate_allow
-- The final AND is the last logic before the outputs. Its rst_n, ena, hw_kill_n_raw and
-- ocp_n_raw terms are raw ports, so they force q low with no clock.
--
-- The raw kill and OCP pins also go through 2-FF synchronizers (reset to the inactive '1')
-- into sticky flags: low for 3 clk latches the flag (sync 2 clk + flag register 1 clk).
-- Max-on watchdog on Q1 and Q3 only (Blake 11-17, Q3), one counter each: it counts clk
-- edges with q high and trips on the edge that ends wdog_max + 1 consecutive high clk, so
-- q is low from that edge on. wdog_max = 0 is not an off value: a watched gate trips after
-- 1 clk high (REQ-gate_safety-09). fault_n = rst_n and not fault_latched, so it is low in
-- reset without a clock, like q. Every flag clears only on its strobe while its cause is gone
-- (set wins over clear).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.regmap_pkg.all;

entity gate_safety is
  port (
    clk           : in  std_logic;
    rst_n         : in  std_logic;
    ena           : in  std_logic;
    hw_kill_n_raw : in  std_logic;
    ocp_n_raw     : in  std_logic;
    pwm_q         : in  std_logic_vector(3 downto 0);
    enable        : in  std_logic;
    fault_in      : in  std_logic;
    wdog_max      : in  std_logic_vector(11 downto 0);     -- contract width (core_top pads WDOG_MAX[11:4])
    clear_kill    : in  std_logic;
    clear_ocp     : in  std_logic;
    clear_wdog    : in  std_logic;
    q             : out std_logic_vector(3 downto 0);
    fault_kill    : out std_logic;
    fault_ocp     : out std_logic;
    fault_wdog    : out std_logic;
    fault_n       : out std_logic
  );
end entity gate_safety;

architecture rtl of gate_safety is
  signal kill_n_s, ocp_n_s       : std_logic;          -- synchronized pins
  signal f_kill, f_ocp, f_wdog   : std_logic;
  signal fault_latched           : std_logic;
  signal gate_allow              : std_logic;
  signal il                      : std_logic_vector(3 downto 0);
  signal q_i                     : std_logic_vector(3 downto 0);
  signal cnt1, cnt3              : unsigned(11 downto 0);
  signal trip                    : std_logic;
begin
  u_sync_kill : entity work.sync2
    generic map (RST_VAL => '1')
    port map (clk => clk, rst_n => rst_n, d => hw_kill_n_raw, q => kill_n_s);

  u_sync_ocp : entity work.sync2
    generic map (RST_VAL => '1')
    port map (clk => clk, rst_n => rst_n, d => ocp_n_raw, q => ocp_n_s);

  -- Interlock: per leg, a pin may be high only if the other one of the leg is not requested.
  il(0) <= pwm_q(0) and not pwm_q(1);
  il(1) <= pwm_q(1) and not pwm_q(0);
  il(2) <= pwm_q(2) and not pwm_q(3);
  il(3) <= pwm_q(3) and not pwm_q(2);

  fault_latched <= f_kill or f_ocp or f_wdog or fault_in;
  gate_allow    <= ena and rst_n and hw_kill_n_raw and ocp_n_raw and enable
                   and not fault_latched;

  -- Final AND: nothing after this but the output ports.
  q_i <= il and (3 downto 0 => gate_allow);
  q   <= q_i;

  -- Watchdog: trip when Q1 or Q3 is high on this edge and has already been high on
  -- wdog_max earlier edges (>= so a lowered wdog_max can't be skipped).
  trip <= '1' when (q_i(0) = '1' and cnt1 >= unsigned(wdog_max))
                or (q_i(2) = '1' and cnt3 >= unsigned(wdog_max)) else '0';

  process (clk, rst_n)
  begin
    if rst_n = '0' then
      f_kill <= '0';
      f_ocp  <= '0';
      f_wdog <= '0';
      cnt1   <= (others => '0');
      cnt3   <= (others => '0');
    elsif rising_edge(clk) then
      -- Sticky flags: set wins; a clear only acts while the cause is gone.
      if kill_n_s = '0' then
        f_kill <= '1';
      elsif clear_kill = '1' then
        f_kill <= '0';
      end if;

      if ocp_n_s = '0' then
        f_ocp <= '1';
      elsif clear_ocp = '1' then
        f_ocp <= '0';
      end if;

      if trip = '1' then
        f_wdog <= '1';
      elsif clear_wdog = '1' then
        f_wdog <= '0';
      end if;

      -- Consecutive-high counters; they stop at wdog_max (the trip drops q next clk).
      if q_i(0) = '1' then
        if cnt1 < unsigned(wdog_max) then
          cnt1 <= cnt1 + 1;
        end if;
      else
        cnt1 <= (others => '0');
      end if;

      if q_i(2) = '1' then
        if cnt3 < unsigned(wdog_max) then
          cnt3 <= cnt3 + 1;
        end if;
      else
        cnt3 <= (others => '0');
      end if;
    end if;
  end process;

  fault_kill <= f_kill;
  fault_ocp  <= f_ocp;
  fault_wdog <= f_wdog;
  -- Low while any fault is latched, and low in reset with no clock (REQ-gate_safety-01).
  fault_n    <= rst_n and not fault_latched;
end architecture rtl;
