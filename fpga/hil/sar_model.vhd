-- HIL model of Calvin's v2 SAR block (D-20261118-sar-handshake), on the core's sar_* pins
-- (core_top contract: sar_clk, sar_start, sar_ch out of the core; sar_done, sar_data in).
-- FPGA only: it stands in for the macro on the SCU35. One clock (the core's clk); sar_clk and
-- sar_start are sampled as data, never used as clocks.
--
-- Handshake, as the real block:
--   sar_start (ENABLE) is a level. While it is 0 the block is idle: sar_done = 0, no
--     conversions, sar_data holds.
--   sar_clk (CKS) high = sample: the input tracks ain_mv. The falling edge of sar_clk holds the
--     input (the value seen on the last high clk) and starts a conversion; sar_done falls.
--   done_dly clk into the low phase (programmable; below 2 counts as 2, so DONE is low for at
--     least 1 clk), sar_data takes the new code and sar_done rises in the same clk. Data stays stable until the next DONE rise.
--   If sar_clk returns high before done_dly is reached, the conversion is lost: no DONE, the
--     data is unchanged (the real SAR needs about 13 clk of low phase at 50 MHz).
--   DONE_FALL_ON_HIGH (generic, Calvin Q6 still open): true = DONE falls when sar_clk returns
--     high; false (default) = DONE stays high until the next conversion starts.
--
-- Coding: about N_CODES (88) codes over V_LO_MV..V_HI_MV (0.7 .. 1.75 V) on in_vout.
--   u   = U_LO + floor((ain_mv - V_LO_MV) * N_CODES / (V_HI_MV - V_LO_MV)) + offset + noise,
--         clamped to U_LO .. U_LO + N_CODES - 1 (the characterized range; the loop sees the
--         end code outside it). u rises with the voltage.
--   raw = u XOR 0x7F: two's complement, falling as the voltage rises, so that sar_if's
--         sar_code = raw XOR 0x7F (CODE_XOR) gives back u. U_LO = 84 puts raw 0 near the middle
--         of the range (u 127 / 128 at about 1.22 V).
-- Errors: offset (signed codes), noise (+-1 code from an LFSR when noise_en = 1) and, with
-- cold_en = 1, the ff/-40C fault: inputs in COLD_LO_MV..COLD_HI_MV read 3 to 9 codes wrong on
-- about 1 conversion in 16 (+-3, 5, 7 or 9 codes).
-- sar_ch is ignored (Vout only, D-20261117-sar-vout-only); the core ties it to 0.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sar_model is
    generic (
        V_LO_MV    : natural := 700;
        V_HI_MV    : natural := 1750;
        N_CODES    : positive := 88;
        U_LO       : natural := 84;
        COLD_LO_MV : natural := 1500;
        COLD_HI_MV : natural := 1650;
        DONE_FALL_ON_HIGH : boolean := false
    );
    port (
        clk       : in  std_logic;
        rst_n     : in  std_logic;
        -- core side
        sar_clk   : in  std_logic;
        sar_start : in  std_logic;
        sar_ch    : in  std_logic;
        sar_done  : out std_logic;
        sar_data  : out std_logic_vector(7 downto 0);
        -- model controls (HIL registers)
        ain_mv    : in  unsigned(11 downto 0);   -- voltage at in_vout, mV
        done_dly  : in  unsigned(7 downto 0);    -- clk from sar_clk falling to DONE (< 2 counts as 2)
        offset    : in  signed(3 downto 0);      -- code offset
        noise_en  : in  std_logic;
        cold_en   : in  std_logic
    );
end entity;

architecture rtl of sar_model is
    constant SPAN  : positive := V_HI_MV - V_LO_MV;
    -- codes per mV in 0.16 fixed point, rounded
    constant SCALE : natural := (N_CODES * 65536 + SPAN / 2) / SPAN;
    constant U_HI  : natural := U_LO + N_CODES - 1;

    signal clk_q    : std_logic := '1';
    signal held     : unsigned(11 downto 0) := (others => '0');
    signal busy     : std_logic := '0';
    signal cnt      : unsigned(7 downto 0) := (others => '0');
    signal done_r   : std_logic := '0';
    signal data_r   : std_logic_vector(7 downto 0) := x"7F" xor std_logic_vector(to_unsigned(U_LO, 8));
    signal lfsr     : std_logic_vector(15 downto 0) := x"ACE1";

    function code_of(mv : unsigned(11 downto 0); off : signed(3 downto 0); n : integer)
        return std_logic_vector is
        variable k : integer;
    begin
        if to_integer(mv) <= V_LO_MV then
            k := 0;
        else
            k := ((to_integer(mv) - V_LO_MV) * SCALE) / 65536;
        end if;
        k := U_LO + k + to_integer(off) + n;
        if k < U_LO then
            k := U_LO;
        elsif k > U_HI then
            k := U_HI;
        end if;
        return std_logic_vector(to_unsigned(k, 8)) xor x"7F";
    end function;
begin
    sar_done <= done_r;
    sar_data <= data_r;

    process (clk)
        variable n       : integer;
        variable dly     : unsigned(7 downto 0);
        variable convert : boolean;
    begin
        if rising_edge(clk) then
            lfsr  <= lfsr(14 downto 0) & (lfsr(15) xor lfsr(13) xor lfsr(12) xor lfsr(10));
            clk_q <= sar_clk;
            if sar_clk = '1' then
                held <= ain_mv;                      -- track while sampling; holds once low
            end if;
            dly := done_dly when done_dly >= 2 else to_unsigned(2, 8);
            convert := false;

            if rst_n = '0' or sar_start = '0' then
                busy   <= '0';
                done_r <= '0';
                cnt    <= (others => '0');
            elsif clk_q = '1' and sar_clk = '0' then
                -- first low clk: `held` is the last high clk's input
                done_r <= '0';
                cnt    <= to_unsigned(1, 8);
                busy   <= '1';
            elsif sar_clk = '0' and busy = '1' then
                cnt <= cnt + 1;
                convert := cnt + 1 = dly;
            elsif sar_clk = '1' then
                busy <= '0';                         -- low phase over: lost if not done
                if DONE_FALL_ON_HIGH then
                    done_r <= '0';
                end if;
            end if;

            if convert then
                busy <= '0';
                n := 0;
                if noise_en = '1' then
                    case lfsr(1 downto 0) is
                        when "00"   => n := -1;
                        when "01"   => n := 1;
                        when others => n := 0;
                    end case;
                end if;
                if cold_en = '1' and to_integer(held) >= COLD_LO_MV and to_integer(held) <= COLD_HI_MV
                   and lfsr(7 downto 4) = "0000" then
                    if lfsr(8) = '1' then
                        n := n + 3 + to_integer(unsigned(lfsr(10 downto 9))) * 2;
                    else
                        n := n - 3 - to_integer(unsigned(lfsr(10 downto 9))) * 2;
                    end if;
                end if;
                data_r <= code_of(held, offset, n);
                done_r <= '1';
            end if;
        end if;
    end process;
end architecture;
