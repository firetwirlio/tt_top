# 2026-11-18 cv_cc CV-only and sar_if handshake RTL (implementer role)

Given by: coordinator agent (session https://claude.ai/code/session_017aufNXGYbNVn44daf9JBvs), for Blake.
Role: implementer (rtl/src only, contracts only, rtl/tb and hil/vectors not read).

## Prompt (summary)
"ROLE=implementer. The contracts were revised (PR #41, origin/contracts/rev-1118): cv_cc and
sar_if drafts, D-20261118-area-cuts, D-20261118-sar-handshake.
A. rtl/cvcc-modefsm (PR #38): merge rev-1118. Make cv_cc CV-only: remove the CC loop,
min-select, adc_i/iset/kp_i/ki_i/cc_active and the second integrator. Then shrink the datapath
as far as MAC_MAX = 100 clk allows; a more serial datapath is fine. mode_fsm unchanged. Push,
update the PR #38 body, report area before/after (ghdl --synth + yosys + abc, sky130_fd_sc_hd).
B. rtl/sar-spim-adcsel-dbg (PR #34): merge rev-1118. Rework sar_if to the new handshake
(sar_start = registered ch_en0; sar_clk registered idle-high, one low pulse of 16 + 2*sar_div
clk per sample_strobe; capture raw XOR CODE_XOR on the synced DONE rise; timeout from the
sar_clk fall; new input sar_div; START_W removed). Leave spi_master, adc_sel, dbg_mux alone
unless the merge breaks them. Push, update the PR #34 body.
make quick on both. Then run the verifier's updated benches as a black box (scratch merge,
verif/runner/run.py --set full --only ...). Never read rtl/tb."

## Result
See the PR #38 and PR #34 bodies.
