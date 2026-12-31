// SPDX-License-Identifier: Apache-2.0
// The player on the Tiny Tapeout FPGA breakout (iCE40UP5K, FabricFox pinout): the
// shuttle's tt_fpga_top with the uio port narrowed to the TTLC-lite's seven pins: uio[6] is the
// QSPI Pmod's first PSRAM's select, the design's output (the 4096 PSRAM bits); uio[7] (the
// container's select on the chip, the Pmod's SECOND PSRAM's select) is driven from uo[7],
// the external I/O device's select, so that the second PSRAM stands in for that device on
// the breakout (the XIO accesses reach it; it holds the X bits, as the bench's model does).
// Before the page bits it was driven high, the way the demo board holds the select: left as
// an unconnected inout it came out of yosys as an output low: the second PSRAM was selected
// throughout, and the flash's stream to the design broke after 32 bytes (2026-12-30).
`default_nettype none

module tt_fpga_top (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    inout  wire [7:0] uio,
    input  wire       clk,
    input  wire       rst_n
);
  wire [6:0] uio_in;
  wire [6:0] uio_out;
  wire [6:0] uio_oe;

  // PSRAM_HOST (make PSRAM_HOST=1, the _host bitstream): uio[6], the PSRAM's select, is an
  // input while the design is in reset, so the board can drive the PSRAM itself
  // (tools/board_psram.py); the design proper drives it high in reset
`ifdef PSRAM_HOST
  wire [6:0] uio_oe_pin = {uio_oe[6] & rst_n, uio_oe[5:0]};
`else
  wire [6:0] uio_oe_pin = uio_oe;
`endif
  SB_IO #(
      .PIN_TYPE(6'b1010_01)
  ) uio_pin[6:0] (
      .PACKAGE_PIN(uio[6:0]),
      .OUTPUT_ENABLE(uio_oe_pin),
      .D_OUT_0(uio_out),
      .D_IN_0(uio_in)
  );

  // the second PSRAM's select follows uo[7] (high but for the XIO accesses, high in reset):
  // the external I/O device of the breakout test
  SB_IO #(
      .PIN_TYPE(6'b1010_01)
  ) uio7_pin (
      .PACKAGE_PIN(uio[7]),
      .OUTPUT_ENABLE(1'b1),
      .D_OUT_0(uo_out[7])
  );

  tt_um_pettit_ttlc_7t user_project (
      .ui_in  (ui_in),
      .uo_out (uo_out),
      .uio_in (uio_in),
      .uio_out(uio_out),
      .uio_oe (uio_oe),
      .clk    (clk),
      .rst_n  (rst_n)
  );

endmodule
