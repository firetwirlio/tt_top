module gate_properties(
    input clk, rst_n, ena,
    input [7:0] ui, ua,
    output [3:0] gates,
    output unsafe
);
    wire [7:0] uo;
    tt_um_cdbn_psu dut(.clk(clk), .rst_n(rst_n), .ena(ena), .ui_in(ui),
        .uio_in(8'b0), .ua(ua), .uo_out(uo));
    assign gates = uo[4:1];
    wire shutdown = !rst_n || !ena || !ui[4] || !ui[6];
    assign unsafe = (gates[0] && gates[1]) || (gates[2] && gates[3]) ||
                    (shutdown && (|gates));
endmodule
