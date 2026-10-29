-- HIL harness core (FPGA only): register bank on the UART bridge bus, open-loop gate
-- generator, buck-boost plant and a trace buffer. No Xilinx primitives, so it simulates as
-- is; hil_top adds the clock and pins. One clock, 50 MHz (one plant step per clock).
--
-- Register map (32-bit, 8-bit address; signed values sign-extended on read):
--   0x00 ID          R   0x48494C01
--   0x01 CTRL        RW  bit0 RUN (plant integrates, generator and time count),
--                        bit1 GEN (gates from the generator; 0 = all gates off)
--   0x02 START       W   any write: plant reset, generator count 0, TIME 0, trace restarts
--   0x03 STATUS      R   bit0/1 plant shoot(0)/(1), bit2 plant sat, bit3 trace full
--   0x04 TIME        R   clocks with RUN = 1 since START
--   0x08..0x0F       RW  plant parameters as port codes: vin, v_d, k_l, k_c, r_l, esr,
--                        g_load, i_load (scaling in docs/ai/contract-drafts/hil_plant.md)
--   0x10 STEP_ILOAD  RW  i_load used while STEP_ON <= TIME < STEP_OFF
--   0x11 STEP_ON     RW  TIME of the load step
--   0x12 STEP_OFF    RW  TIME the step ends
--   0x18 PERIOD      RW  generator period, clocks
--   0x19 DUTY_BUCK   RW  Q1 on-count
--   0x1A DUTY_BOOST  RW  Q3 on-count
--   0x1B DEAD        RW  dead time, clocks, each edge
--   0x20 SNAP        W   any write latches il, vc, vout, iout from one clock
--   0x21..0x24       R   snapshot il, vc, vout, iout (27-bit codes)
--   0x28 DECIM       RW  trace takes one sample every DECIM clocks (0 counts as 1)
--   0x29 DEPTH       R   trace depth in samples
--   0x2A RDPTR       RW  trace read index
--   0x2B TRDATA      R   trace word at RDPTR, then RDPTR + 1
-- Trace word: il(26 downto 11) & vc(26 downto 11), i.e. 16-bit codes with LSB 2^-9 A / V.
-- Sample k is il/vc after TIME = k * DECIM. The trace fills once per START and then holds.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity hil_core is
    generic (
        TRACE_BITS : positive := 12   -- depth 2**TRACE_BITS samples
    );
    port (
        clk   : in  std_logic;
        addr  : in  std_logic_vector(7 downto 0);
        wdata : in  std_logic_vector(31 downto 0);
        wr    : in  std_logic;
        rd    : in  std_logic;
        rdata : out std_logic_vector(31 downto 0);
        q_mon : out std_logic_vector(4 downto 1);   -- gates, for LEDs / debug
        running : out std_logic
    );
end entity;

architecture rtl of hil_core is
    constant ID : std_logic_vector(31 downto 0) := x"48494C01";
    constant DEPTH : positive := 2 ** TRACE_BITS;

    subtype word is std_logic_vector(31 downto 0);
    type param_t is array (0 to 7) of word;
    signal params : param_t := (others => (others => '0'));
    signal ctrl   : std_logic_vector(1 downto 0) := "00";
    signal start  : std_logic := '0';
    signal snap   : std_logic := '0';
    signal time_r : unsigned(31 downto 0) := (others => '0');
    signal step_iload, step_on, step_off : word := (others => '0');
    signal period, duty_buck, duty_boost : unsigned(15 downto 0) := (others => '0');
    signal dead   : unsigned(7 downto 0) := (others => '0');

    signal q      : std_logic_vector(4 downto 1);
    signal i_load : signed(26 downto 0);
    signal il, vc, vout, iout : signed(26 downto 0);
    signal shoot  : std_logic_vector(1 downto 0);
    signal sat    : std_logic;
    type snap_t is array (0 to 3) of signed(26 downto 0);
    signal snaps  : snap_t := (others => (others => '0'));

    type trace_mem_t is array (0 to DEPTH - 1) of word;
    signal trace_mem : trace_mem_t;
    signal decim     : unsigned(15 downto 0) := (others => '0');
    signal dcount    : unsigned(15 downto 0) := (others => '0');
    signal wptr      : unsigned(TRACE_BITS downto 0) := (others => '0');   -- DEPTH = full
    signal rdptr     : unsigned(TRACE_BITS - 1 downto 0) := (others => '0');
    signal trace_q   : word;
    signal full      : std_logic;

    function p(x : word) return signed is
    begin
        return signed(x(26 downto 0));
    end function;
begin
    q_mon   <= q;
    running <= ctrl(0);

    gen : entity work.gate_gen
        port map (clk => clk, restart => start, enable => ctrl(0) and ctrl(1),
                  period => period, duty_buck => duty_buck, duty_boost => duty_boost,
                  dead => dead, q => q);

    i_load <= p(step_iload) when time_r >= unsigned(step_on) and time_r < unsigned(step_off)
              else p(params(7));

    plant : entity work.buckboost_plant
        port map (clk => clk, rst => start, run => ctrl(0), q => q,
                  vin => p(params(0)), v_d => p(params(1)),
                  k_l => signed(params(2)(17 downto 0)), k_c => signed(params(3)(17 downto 0)),
                  r_l => signed(params(4)(17 downto 0)), esr => signed(params(5)(17 downto 0)),
                  g_load => p(params(6)), i_load => i_load,
                  il => il, vc => vc, vout => vout, iout => iout, shoot => shoot, sat => sat);

    -- bus
    process (clk)
        variable a : natural range 0 to 255;
    begin
        if rising_edge(clk) then
            a := to_integer(unsigned(addr));
            start <= '0';
            snap  <= '0';
            if wr = '1' then
                case a is
                    when 16#01# => ctrl <= wdata(1 downto 0);
                    when 16#02# => start <= '1';
                    when 16#08# to 16#0F# => params(a - 16#08#) <= wdata;
                    when 16#10# => step_iload <= wdata;
                    when 16#11# => step_on <= wdata;
                    when 16#12# => step_off <= wdata;
                    when 16#18# => period <= unsigned(wdata(15 downto 0));
                    when 16#19# => duty_buck <= unsigned(wdata(15 downto 0));
                    when 16#1A# => duty_boost <= unsigned(wdata(15 downto 0));
                    when 16#1B# => dead <= unsigned(wdata(7 downto 0));
                    when 16#20# => snap <= '1';
                    when 16#28# => decim <= unsigned(wdata(15 downto 0));
                    when 16#2A# => rdptr <= unsigned(wdata(TRACE_BITS - 1 downto 0));
                    when others => null;
                end case;
            end if;

            if rd = '1' then
                rdata <= (others => '0');
                case a is
                    when 16#00# => rdata <= ID;
                    when 16#01# => rdata(1 downto 0) <= ctrl;
                    when 16#03# => rdata(3 downto 0) <= full & sat & shoot;
                    when 16#04# => rdata <= std_logic_vector(time_r);
                    when 16#08# to 16#0F# => rdata <= params(a - 16#08#);
                    when 16#10# => rdata <= step_iload;
                    when 16#11# => rdata <= step_on;
                    when 16#12# => rdata <= step_off;
                    when 16#18# => rdata(15 downto 0) <= std_logic_vector(period);
                    when 16#19# => rdata(15 downto 0) <= std_logic_vector(duty_buck);
                    when 16#1A# => rdata(15 downto 0) <= std_logic_vector(duty_boost);
                    when 16#1B# => rdata(7 downto 0) <= std_logic_vector(dead);
                    when 16#21# to 16#24# =>
                        rdata <= std_logic_vector(resize(snaps(a - 16#21#), 32));
                    when 16#28# => rdata(15 downto 0) <= std_logic_vector(decim);
                    when 16#29# => rdata <= std_logic_vector(to_unsigned(DEPTH, 32));
                    when 16#2A# => rdata(TRACE_BITS - 1 downto 0) <= std_logic_vector(rdptr);
                    when 16#2B# =>
                        rdata <= trace_q;
                        rdptr <= rdptr + 1;
                    when others => null;
                end case;
            end if;

            if snap = '1' then
                snaps <= (il, vc, vout, iout);
            end if;
        end if;
    end process;

    -- time and trace capture
    full <= wptr(TRACE_BITS);

    process (clk)
    begin
        if rising_edge(clk) then
            if start = '1' then
                time_r <= (others => '0');
                dcount <= (others => '0');
                wptr   <= (others => '0');
            elsif ctrl(0) = '1' then
                time_r <= time_r + 1;
                if full = '0' then
                    if dcount = 0 then
                        trace_mem(to_integer(wptr(TRACE_BITS - 1 downto 0)))
                            <= std_logic_vector(il(26 downto 11))
                               & std_logic_vector(vc(26 downto 11));
                        wptr <= wptr + 1;
                    end if;
                    dcount <= (others => '0') when dcount + 1 >= decim else dcount + 1;
                end if;
            end if;
            trace_q <= trace_mem(to_integer(rdptr));
        end if;
    end process;
end architecture;
