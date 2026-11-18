# 2026-11-18 Contract revision: cv_cc CV-only, sar_if handshake, core_top wiring

Given by: the orchestrating agent on Blake's behalf, in Claude Code, session https://claude.ai/code/session_017aufNXGYbNVn44daf9JBvs

## Prompt
> Contract revision (no RTL, no TB). Repo tt_top (ttsky26d-psu). Read CLAUDE.md. Don't read rtl/src or
> rtl/tb, and don't edit docs/contracts/. Give every scratchpad file a unique prefix, such as contracts2-.
>
> git fetch; branch contracts/rev-1118 from origin/contracts/drafts-1117 (at c917b6b or later). Read the
> two new accepted decisions first, docs/decisions/D-20261118-area-cuts.md and D-20261118-sar-handshake.md,
> plus the trimmed rtl/regmap/regmap.yaml and the generated rtl/regmap/gen/regmap_pkg.vhd.
>
> Revise these drafts in docs/ai/contract-drafts/ (md + yaml, keep REQ ids stable where the meaning is
> unchanged; renumbering is OK where a REQ disappears, but say so in the PR body):
> 1. cv_cc: CV-only. Remove the CC loop, min-select, bumpless crossover, cc_active, ISET/KP_I/KI_I and
>    adc_i inputs. Keep the shared bit-serial MAC idea (now one loop: KP*e then KI*e), soft start,
>    anti-windup 2*INT_LIMIT, GAIN_BOOST shifts, U_MAX 7000, MAC_MAX 100, run including no-fault. Keep the
>    reference setup consistent with hil/model (the model's CC loop must be disabled for equivalence; say
>    exactly how, e.g. ISET at max).
> 2. sar_if: per D-20261118-sar-handshake: sar_start level (1 when ch_en0 = 1 and out of reset), sar_clk
>    registered idle-high output with one low pulse of T_LOW = 16 + 2*sar_div clk per sample_strobe,
>    capture on the 2-FF-synced rising edge of sar_done, timeout skip, sar_ch = 0, sar_code = raw XOR 0x7F
>    (state it as pending Calvin's confirmation; make the XOR mask a generic CODE_XOR, default 0x7F, so a
>    correction needs no RTL change). Add an input sar_div (4 bits).
> 3. core_top: update the wiring for every change: status_flags (from gate_safety and protect flag levels;
>    STATUS.fault_ocp = gate_safety.fault_ocp OR protect.fault_ocp_dig; clear_strobes bit 0 drives both
>    clears), the removed registers, no cc_active (dbg_mux group slots that showed cc_active show 0),
>    sar_clk/sar_start pins to the SAR macro, ADC_I still from the external ADC to protect, and the regfile
>    per-field port names (<reg>_<field>). Drop the closed-loop CC REQ (REQ-core_top-10) and replace it with
>    a REQ that digital OCP still trips on ADC_I. Keep the HIL CV REQ.
> Update docs/ai/contract-drafts/README.md. Log the prompt in docs/ai/prompts/2026-11-18-contracts-rev.md.
> make quick must pass. Commit, push, open PR base contracts/drafts-1117 titled "Contracts rev 11-18: cv_cc
> CV-only, sar_if handshake, core_top wiring". The body lists changed REQs per block. Do not merge.

## Result
- cv_cc, sar_if, core_top drafts (md + yaml) revised; README updated; regfile.md port-name example no
  longer names a removed PUF register.
- The model CC-disable setup in cv_cc.md (iset = 4095, i_gains kp = 1<<16, ki = 0, i_code = 0) was
  checked against a CV-only reimplementation: 0 mismatches over 300 random runs of 500 updates.
