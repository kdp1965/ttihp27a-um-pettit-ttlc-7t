/*
==============================================================================
ttlc_io_lite.v:  Tiny Tapeout Logic Controller (MC14500 based) I/O module
                 for the TTLC-lite on the 1x2 micro tile: the bit-addressed
                 I/O space (16 outputs, 16 inputs, the storage bits, the
                 direct pins, RR and the constants).

Copyright 2026 by Ken Pettit <pettitkd@gmail.com>

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:
1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
SUCH DAMAGE.

==============================================================================
*/

/*
==============================================================================
The I/O map.  The address is the instruction's address[6:0]; the map is
aligned to powers of two so the decode is a few bits wide:

   0x00 - 0x0F   the 16 outputs (to the 74HC595 chain), read back
   0x10 - 0x1F   the 16 inputs (from the 74HC165 chain)
   0x20 - 0x3F   the storage bits (STORAGE 32; 16 is a sizing knob, aliased at 0x30)
   0x40 - 0x47   the ui pins as read (port_in)
   0x48          RR
   0x49          constant 0
   0x4A          constant 1
   0x60 - 0x67   the eight direct flops: D0-4 are the direct outputs uo[7:3],
                 D5-7 three more storage bits with no pin (the decode rounded
                 out to eight, Ken 2026-12-30: the tile has the room)

DIRECT_FLOPS 1 (the design): the direct flops are their own flops at
0x60 - 0x67 and read back there.  DIRECT_FLOPS 0 (the l3 sizing variant):
storage bits 0-4 are doubled onto the pins and 0x60 - 0x67 read 0.
Everything else reads 0.  The outputs, the storage bits and the direct flops
clear on reset.
==============================================================================
*/
module ttlc_io_lite
#(
   parameter STORAGE      = 32,              // Storage bits: 32 or 16
   parameter DIRECT_FLOPS = 1                // uo[7:3]: their own flops, eight at 0x60 (1) or storage bits 0-4 (0)
)
(
   input  wire          clk,                 // System clock
   input  wire          rst,                 // Synchronous reset, active high
   input  wire [6:0]    address,             // The instruction's address bits
   input  wire          mem_write,           // Write strobe (a STO / STOC executing)
   input  wire          data_in,             // The bit written
   input  wire          rr_value,            // RR from the MC14500B
   input  wire [15:0]   input_pins,          // The 16 inputs from the chain scan
   output reg  [15:0]   output_pins,         // The 16 outputs to the chain scan
   output reg           data_out,            // The bit read, to the MC14500B's DATA
   input  wire [7:0]    port_in,             // The ui pins
   output wire [4:0]    port_out             // The direct outputs, uo[7:3]
);

   // The storage address width: 5 bits for 32 storage bits, 4 for 16
   localparam SW = STORAGE == 16 ? 4 : 5;

   reg  [STORAGE-1:0]   sto;                 // The storage bits
   reg  [7:0]           direct;              // The direct flops: [4:0] the pins, [7:5] storage only
   wire                 direct_sel;          // A direct flop addressed (0x60 - 0x67)

   // 0x60 - 0x67: address[6:3] = 1100
   assign direct_sel = DIRECT_FLOPS != 0 && address[6:3] == 4'b1100;

   // The direct output pins: the flops, or storage bits 0-4 in the sizing variant
   assign port_out   = DIRECT_FLOPS != 0 ? direct[4:0] : sto[4:0];

   /*
   =============================================================
   The read mux: the addressed bit to DATA
   =============================================================
   */
   always @*
   begin
      case (address[6:5])
         // 0x00 - 0x0F the outputs read back, 0x10 - 0x1F the inputs
         2'b00:   data_out = address[4] ? input_pins[address[3:0]] : output_pins[address[3:0]];

         // 0x20 - 0x3F the storage bits
         2'b01:   data_out = sto[address[SW-1:0]];

         // 0x40 - 0x47 the ui pins, 0x48 RR, 0x49 zero, 0x4A one
         2'b10:   data_out = address[3] ? (address[1] ? 1'b1 : (address[0] ? 1'b0 : rr_value)) :
                                          port_in[address[2:0]];

         // 0x60 - 0x67 the direct flops; everything else reads 0
         default: data_out = direct_sel ? direct[address[2:0]] : 1'b0;
      endcase
   end

   /*
   =============================================================
   The writes: the outputs, the storage bits and the direct flops
   =============================================================
   */
   always @(posedge clk)
   begin
      if (rst)
      begin
         output_pins <= 16'h0;
         sto         <= {STORAGE{1'b0}};
         direct      <= 8'h0;
      end
      else if (mem_write)
      begin
         // 0x00 - 0x0F the outputs
         if (address[6:4] == 3'b000)
             output_pins[address[3:0]] <= data_in;

         // 0x20 - 0x3F the storage bits
         else if (address[6:5] == 2'b01)
             sto[address[SW-1:0]] <= data_in;

         // 0x60 - 0x67 the direct flops
         else if (direct_sel)
             direct[address[2:0]] <= data_in;
      end
   end

endmodule
