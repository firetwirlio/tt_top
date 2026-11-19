# tt06_sar: cells copied from wulffern/tt06-sar

These 49 Magic cells are the parts of tt06-sar that our SAR block (`sar_adc_wrap`) uses:
the ADC core `SUNSAR_SAR8B_CV`, the sample-clock block `SUNSAR_CAPT8B_CV`, and their children.

- Source: https://github.com/wulffern/tt06-sar
- Commit: b4ed33a6b0ac1925fa9e1671819e4d4cb6ef5eb0 (2025-01-29)
- Taken from: `ip/tt06_sar_sky130nm/design/{TT06_SAR_SKY130NM,SUN_SAR9B_SKY130NM,SUN_TR_SKY130NM}/`
- Author: Carsten Wulff. License: Apache-2.0 (see LICENSE in this folder).
- Unmodified. Do not edit these files; fixes go in the wrapper (`layout/scripts/assemble_sar_adc_wrap.tcl`).

`layout/.magicrc` adds `ip/*/mag` to Magic's search path, so the wrapper finds these cells
with no extra setup. Decision: docs/decisions/D-20261118-sar-macro-source.md.
