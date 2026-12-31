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
   0x50          PG, the storage page: address bit 11 of the PSRAM accesses
                 (2026-12-30 evening: 4096 bits in two pages)
   0x51          XIO: the PSRAM-range accesses go to the second select, uo[7],
                 instead of the PSRAM's (uio[6]): an external device decodes
                 the same SPI transactions as 2048 more inputs and outputs
   0x60 - 0x67   the direct flops: D0-3 are the direct outputs uo[6:3], read
                 back (uo[7] was D4 until the second select took the pin);
                 with DIRECT_FLOPS 8 D4-7 are four more storage bits with
                 no pin, with 4 (the design) 0x64 - 0x67 read 0
   address[7]    a PSRAM bit (psram_sel): what it reads is the bit the fetch
                 brought in for this instruction (psram_bit); a write to it
                 is the fetch's, nothing is written here

DIRECT_FLOPS 4 or 8 (the design): the direct flops are their own flops from
0x60 and read back there.  DIRECT_FLOPS 0 (the l3 sizing variant): storage
bits 0-3 are doubled onto the pins and 0x60 - 0x67 read 0.
Everything else reads 0.  The outputs, the storage bits, the direct flops and
the page bits clear on reset.
==============================================================================
*/
module ttlc_io_lite
#(
   parameter STORAGE      = 32,              // Storage bits: 32 or 16
   parameter DIRECT_FLOPS = 4                // uo[6:3]: their own flops from 0x60 (4, or 8 with four storage-only) or storage bits 0-3 (0)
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
   output wire [3:0]    port_out,            // The direct outputs, uo[6:3]
   input  wire          psram_sel,           // The instruction's address[7]: a PSRAM bit
   input  wire          psram_bit,           // ... the bit the fetch read for it
   output reg           pg,                  // PG (0x50): the storage page, address bit 11 of the PSRAM accesses
   output reg           xio                  // XIO (0x51): the PSRAM-range accesses go to the second select (uo[7])
);

   // The storage address width: 5 bits for 32 storage bits, 4 for 16
   localparam SW = STORAGE == 16 ? 4 : 5;

   // The direct flops declared: at least the four pins (unused and removed with DIRECT_FLOPS 0)
   localparam ND = DIRECT_FLOPS > 4 ? DIRECT_FLOPS : 4;

   reg  [STORAGE-1:0]   sto;                 // The storage bits
   reg  [ND-1:0]        direct;              // The direct flops: [4:0] the pins, [7:5] storage only
   wire                 direct_sel;          // A direct flop addressed (0x60 - 0x67, one that exists)
   wire                 page_sel;            // PG or XIO addressed (0x50, 0x51)

   // 0x60 - 0x67: address[6:3] = 1100
   assign direct_sel = DIRECT_FLOPS != 0 && address[6:3] == 4'b1100 && address[2:0] < DIRECT_FLOPS;

   // 0x50, 0x51: address[6:1] = 101000
   assign page_sel   = address[6:1] == 6'b101000;

   // The direct output pins: the flops, or storage bits 0-3 in the sizing variant
   assign port_out   = DIRECT_FLOPS != 0 ? direct[3:0] : sto[3:0];

   /*
   =============================================================
   The read mux: the addressed bit to DATA
   =============================================================
   */
   always @*
   begin
      if (psram_sel)
         data_out = psram_bit;
      else
      case (address[6:5])
         // 0x00 - 0x0F the outputs read back, 0x10 - 0x1F the inputs
         2'b00:   data_out = address[4] ? input_pins[address[3:0]] : output_pins[address[3:0]];

         // 0x20 - 0x3F the storage bits
         2'b01:   data_out = sto[address[SW-1:0]];

         // 0x40 - 0x47 the ui pins, 0x48 RR, 0x49 zero, 0x4A one; 0x50 PG, 0x51 XIO
         2'b10:   data_out = address[4] ? (page_sel ? (address[0] ? xio : pg) : 1'b0) :
                             address[3] ? (address[1] ? 1'b1 : (address[0] ? 1'b0 : rr_value)) :
                                          port_in[address[2:0]];

         // 0x60 - 0x67 the direct flops; everything else reads 0
         default: data_out = direct_sel ? direct[address[2:0]] : 1'b0;
      endcase
   end

   /*
   =============================================================
   The writes: the outputs, the storage bits, the direct flops and the
   page bits (a PSRAM bit's write is the fetch's)
   =============================================================
   */
   always @(posedge clk)
   begin
      if (rst)
      begin
         output_pins <= 16'h0;
         sto         <= {STORAGE{1'b0}};
         direct      <= {ND{1'b0}};
         pg          <= 1'b0;
         xio         <= 1'b0;
      end
      else if (mem_write && !psram_sel)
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

         // 0x50 PG, 0x51 XIO
         else if (page_sel)
         begin
             if (address[0])
                 xio <= data_in;
             else
                 pg  <= data_in;
         end
      end
   end

endmodule
