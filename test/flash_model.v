/*
==============================================================================
flash_model.v:  Simulation model of the QSPI Pmod's flash.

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

/* A W25Q-like flash for the bench: Fast Read Quad Output (0x6B) only - command and
 * address on SD0, eight dummy clocks, then a nibble on SD3..SD0 every falling edge of
 * SCK, the high nibble of a byte first, for as long as CS stays low.  test.py fills mem
 * and reads the transaction log (ncmd, the last command and address). */
module flash_model #(
    parameter SIZE = 4096
) (
    input  wire       cs_n,
    input  wire       sck,
    input  wire       sd0_in,
    output reg        drive,    // the flash drives SD3..SD0
    output reg  [3:0] q
);
  reg [7:0] mem [0:SIZE-1];
  reg [7:0] cmd;
  reg [23:0] addr;
  integer bits, st;             // st: 0 command, 1 address, 2 dummies, 3 data, 9 ignored
  reg hi;
  integer ncmd;                 // transactions seen
  reg [7:0] last_cmd;
  reg [23:0] last_addr;
  integer i;

  initial begin
    for (i = 0; i < SIZE; i = i + 1) mem[i] = 8'hFF;
    drive = 0; q = 0; st = 9; bits = 0; ncmd = 0; last_cmd = 0; last_addr = 0; hi = 1;
  end

  time cs_fell;                 // the host must give CS a setup before the first SCK (tSLCH)
  integer nsetup;               // SCK rising edges at the instant CS fell
  initial begin cs_fell = -1; nsetup = 0; end
  always @(negedge cs_n) begin
    st = 0; bits = 0; drive = 0; cmd = 0; addr = 0; cs_fell = $time;
  end
  always @(posedge sck) if ($time == cs_fell && $time != 0) begin   // not the gate-level bench's power-up values at 0
    nsetup = nsetup + 1;
    $display("flash: SCK rose as CS fell at %0t (tSLCH violated)", $time);
  end
  always @(posedge cs_n) begin
    st = 9; drive = 0;
  end

  always @(posedge sck) if (!cs_n) begin
    case (st)
      0: begin
        cmd = {cmd[6:0], sd0_in};
        bits = bits + 1;
        if (bits == 8) begin
          bits = 0;
          ncmd = ncmd + 1;
          last_cmd = cmd;
          if (cmd == 8'h6B) st = 1;
          else begin
            st = 9;
            $display("flash: unsupported command %02x", cmd);
          end
        end
      end
      1: begin
        addr = {addr[22:0], sd0_in};
        bits = bits + 1;
        if (bits == 24) begin
          bits = 0;
          st = 2;
          last_addr = addr;
        end
      end
      2: begin
        bits = bits + 1;
        if (bits == 8) begin
          bits = 0;
          st = 3;
          hi = 1;
        end
      end
      default: ;
    endcase
  end

  always @(negedge sck) if (!cs_n && st == 3) begin
    q = hi ? mem[addr % SIZE][7:4] : mem[addr % SIZE][3:0];
    drive = 1;
    if (!hi) addr = addr + 1;
    hi = ~hi;
  end
endmodule
