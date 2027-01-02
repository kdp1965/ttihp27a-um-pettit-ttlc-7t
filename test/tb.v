/*
==============================================================================
tb.v:  Test bench for the TTLC-lite.

Copyright 2026 by Ken Pettit <pettitkd@gmail.com>
SPDX-License-Identifier: Apache-2.0

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
==============================================================================
*/
`default_nettype none
`timescale 1ns / 1ps
/* The TTLC-lite on its own with the QSPI Pmod's flash and first PSRAM on its uio pins, the
 * external I/O device on uo[7] (a second instance of the PSRAM model: it sees the same SPI
 * transactions, selected by uo[7]) and one 74HC595 / 74HC165 pair (16 outputs, 16 inputs) on
 * its chain pins; test.py drives the rest. */
module tb ();
  initial begin
    $dumpfile("tb.fst");
    $dumpvars(0, tb);
    #1;
  end
  reg clk;
  reg rst_n;
  reg [7:0] ui_drive;         // ui[7:1]; ui[0] is the chain's
  reg [6:0] uio_drive;        // what the bench puts on the uio pins the flash does not drive
  wire [7:0] uo_out;
  wire [6:0] uio_out;
  wire [6:0] uio_oe;
  wire [6:0] uio_in;
  wire fdrive;
  wire [3:0] fq;
  flash_model flash (
      .cs_n  (uio_out[0]),
      .sck   (uio_out[3] & rst_n),    // SCK once the tile is out of reset: the gate-level bench's power-up deposit moves the pins inside it
      .sd0_in(uio_oe[1] ? uio_out[1] : 1'b1),
      .drive (fdrive),
      .q     (fq)
  );
  wire pdrive, pso;
  psram_model psram (
      .cs_n (uio_out[6] | !rst_n),    // deselected in reset: the gate-level deposit moves the pins
      .sck  (uio_out[3] & rst_n),
      .si   (uio_oe[1] ? uio_out[1] : 1'b1),
      .drive(pdrive),
      .so   (pso)
  );
  // The external I/O device: the XIO accesses' select is uo[7], the same SCK, SI and SO
  wire xdrive, xso;
  psram_model xdev (
      .cs_n (uo_out[7] | !rst_n),
      .sck  (uio_out[3] & rst_n),
      .si   (uio_oe[1] ? uio_out[1] : 1'b1),
      .drive(xdrive),
      .so   (xso)
  );
  // SD3..SD0 are uio[5], uio[4], uio[2], uio[1]; the PSRAM's SO is SD1 (the external device's too)
  assign uio_in = {uio_drive[6], fdrive ? {fq[3], fq[2], uio_drive[3], fq[1], fq[0], uio_drive[0]}
                                        : {uio_drive[5:3], pdrive ? pso : xdrive ? xso : uio_drive[2], uio_drive[1:0]}};

  // The chain: two 74HC595 (shift on the clock's rising edge, outputs on the latch's
  // rising edge) and two 74HC165 (loaded while the latch is low, shifted on the clock's
  // rising edge, the last stage's Q7 the design's input)
  wire scan_out = uo_out[0], scan_clk = uo_out[1], scan_latch = uo_out[2];
  reg [15:0] sr595 = 0, q595 = 0, sr165 = 0;
  reg [15:0] chain_in = 0;
  integer    nscan = 0;       // scans completed: the latch pulse that follows the 16 shifts
  reg        shifted = 0;
  always @(posedge scan_clk) begin sr595 <= {sr595[14:0], scan_out}; shifted <= 1; end
  always @(posedge scan_latch) begin
    q595 <= sr595;
    if (shifted) nscan <= nscan + 1;
    shifted <= 0;
  end
  always @(posedge scan_clk or negedge scan_latch)
    if (!scan_latch) sr165 <= chain_in;
    else sr165 <= {sr165[14:0], 1'b0};
  wire [7:0] ui_in = {ui_drive[7:1], sr165[15]};

  tt_um_pettit_ttlc_7t
`ifndef GL_TEST
  #(.DIRECT_FLOPS(`DIRECT_FLOPS))   // make DIRECT=0: the l3 variant (uo[6:3] = storage bits 0-3); 8: four storage-only flops more
`endif
  user_project (
      .ui_in  (ui_in),
      .uo_out (uo_out),
      .uio_in (uio_in),
      .uio_out(uio_out),
      .uio_oe (uio_oe),
      .clk    (clk),
      .rst_n  (rst_n)
  );
endmodule
