// SPDX-License-Identifier: Apache-2.0
// The player on the Tiny Tapeout FPGA breakout (iCE40UP5K, FabricFox pinout): the
// shuttle's tt_fpga_top with the uio port narrowed to the TTLC-lite's seven pins: uio[6] is the
// QSPI Pmod's first PSRAM's select, which the design holds high; uio[7] (the container's
// select on the chip) is left an input here.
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

  SB_IO #(
      .PIN_TYPE(6'b1010_01)
  ) uio_pin[6:0] (
      .PACKAGE_PIN(uio[6:0]),
      .OUTPUT_ENABLE(uio_oe),
      .D_OUT_0(uio_out),
      .D_IN_0(uio_in)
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
