/*
==============================================================================
psram_model.v:  Simulation model of the QSPI Pmod's PSRAM and the external I/O device.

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
/* An APS6404L-like PSRAM for the bench, SPI mode only (also the model of the external I/O
 * device on uo[7]: it sees the same transactions): Write (0x02: the command and a
 * 24-bit address on SI, then a byte every eight SCK while CS stays low) and Fast Read
 * (0x0B: the command and address, eight wait clocks, then the bytes on SO from the falling
 * edge of SCK, the high bit first, from the falling edge of the last wait clock).  The
 * bench reads mem and the transaction log (nread, nwrite, the last command and address);
 * CS held low past tCEM (8 us), SCK rising in the instant CS fell and commands it does not
 * know are counted (ncem, nsetup, nbad).  The contents start as (7 i + 3) & 0xFF, bytes
 * that are neither 0 nor 1 as a rule: a bit read before it was written shows. */
module psram_model #(
    parameter SIZE = 4096,                // bytes: the two pages of 2048 bits
    parameter TCEM = 8000                 // ns
) (
    input  wire cs_n,
    input  wire sck,
    input  wire si,
    output reg  drive,                    // the PSRAM drives SO
    output reg  so
);
  reg [7:0] mem [0:SIZE-1];
  reg [7:0] cmd, sh;
  reg [23:0] addr;
  integer bits, st;                       // st: 0 command, 1 address, 2 wait, 3 read data, 4 write data, 9 ignored
  integer nread, nwrite, ncem, nsetup, nbad;
  reg [7:0] last_cmd;
  reg [23:0] last_addr;
  time cs_fell;
  integer i;
  initial begin
    for (i = 0; i < SIZE; i = i + 1) mem[i] = (i * 7 + 3) & 8'hFF;
    drive = 0; so = 0; st = 9; bits = 0; cmd = 0; sh = 0; addr = 0;
    nread = 0; nwrite = 0; ncem = 0; nsetup = 0; nbad = 0; last_cmd = 0; last_addr = 0; cs_fell = -1;
  end
  always @(negedge cs_n) begin
    st = 0; bits = 0; drive = 0; cmd = 0; addr = 0; cs_fell = $time;
  end
  always @(posedge sck) if ($time == cs_fell && $time != 0) begin   // not the gate-level bench's power-up values at 0
    nsetup = nsetup + 1;
    $display("psram: SCK rose as CS fell at %0t (setup violated)", $time);
  end
  always @(posedge cs_n) begin
    if (cs_fell >= 0 && $time - cs_fell > TCEM) begin
      ncem = ncem + 1;
      $display("psram: CS low for %0t ns at %0t (tCEM %0d ns)", $time - cs_fell, $time, TCEM);
    end
    st = 9; drive = 0;
  end
  always @(posedge sck) if (!cs_n) begin
    case (st)
      0: begin
        cmd = {cmd[6:0], si};
        bits = bits + 1;
        if (bits == 8) begin
          bits = 0;
          last_cmd = cmd;
          if (cmd == 8'h02 || cmd == 8'h0B) st = 1;
          else begin
            st = 9;
            nbad = nbad + 1;
            $display("psram: unsupported command %02x at %0t", cmd, $time);
          end
        end
      end
      1: begin
        addr = {addr[22:0], si};
        bits = bits + 1;
        if (bits == 24) begin
          bits = 0;
          last_addr = addr;
          if (cmd == 8'h02) begin st = 4; nwrite = nwrite + 1; end
          else begin st = 2; nread = nread + 1; end
        end
      end
      2: begin
        bits = bits + 1;
        if (bits == 8) begin
          bits = 0;
          st = 3;
        end
      end
      4: begin
        sh = {sh[6:0], si};
        bits = bits + 1;
        if (bits == 8) begin
          bits = 0;
          mem[addr % SIZE] = sh;
          addr = addr + 1;
        end
      end
      default: ;
    endcase
  end
  always @(negedge sck) if (!cs_n && st == 3) begin
    if (bits == 0) sh = mem[addr % SIZE];
    so = sh[7];
    sh = {sh[6:0], 1'b0};
    drive = 1;
    bits = bits + 1;
    if (bits == 8) begin
      bits = 0;
      addr = addr + 1;
    end
  end
endmodule
