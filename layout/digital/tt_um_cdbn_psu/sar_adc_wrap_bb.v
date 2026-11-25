// Black-box view of Calvin's SAR block for the LibreLane top-cell harden.
// Pins and directions follow layout/lef/sar_adc_wrap.lef (190 x 211 um, calvin/sar-front-end 3b3e9d4).
// The layout comes from layout/gds/sar_adc_wrap.gds as-is (MACROS in config.yaml).
(* blackbox *)
module sar_adc_wrap (
`ifdef USE_POWER_PINS
    inout        VPWR,
    inout        VGND,
`endif
    inout        in_vout,
    inout        in_iout,
    input        sar_clk,
    input        sar_start,
    input        sar_ch,
    output       sar_done,
    output [7:0] sar_data
);
endmodule
