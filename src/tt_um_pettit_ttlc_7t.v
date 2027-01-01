/*
==============================================================================
tt_um_pettit_ttlc_7t.v: Top level for the TTLC tile.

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

A Tiny Tapeout Logic Controller (PLC) with the following features:

 - MC14500B from the LISA repo
 - Streaming fetch from the QSPI Pmod's flash
 - One 74HC595 / 74HC165 shift-register chain (16 outputs, 16 inputs)
 - 32 internal storage bits,
 - Direct inputs on ui pins
 - Four registered direct outputs with read back.
 - 4096 bits external storage in PSRAM on the QSPI PMOD
 - 4096 external Inputs and 4096 external Outputs using SPI bus
 - Two page bits controlling the 4K external storage and I/O

Chip Pins
   ui_in[0]     chain data in
   ui_in[6:1]   the direct inputs        
   ui_in[7]     run (the TTLC halts low)
   uo_out[0]    chain data out
   uo_out[1]    chain shift clock
   uo_out[2]    chain latch
   uo_out[6:3]  the direct outputs
   uo_out[7]    External I/O device's CS
   uio[0]       flash CS0  
   uio[5:1]     SD3,SD2,SCK,SD1,SD0
   uio[6]       PSRAM CS 
==============================================================================
*/
module tt_um_pettit_ttlc_7t
#( parameter STORAGE = 32,                  // storage bits
   parameter DIRECT_FLOPS = 4 )             // uo[6:3]
(
   input  wire [7:0] ui_in,
   output wire [7:0] uo_out,
   input  wire [6:0] uio_in,          // the tall tile's uio pins: 0-6
   output wire [6:0] uio_out,
   output wire [6:0] uio_oe,
   input  wire       clk,
   input  wire       rst_n
);

   // The MC14500B's I/O
   wire        DATA, WRITE, DATA_OUT, RR, JMP, RTN, FLAG_O, FLAG_F;

   // Instruction fetch control signals
   wire [11:0] inst;
   wire        ready, exec;
   wire [13:0] pc;
   wire        cs_n, sck, sd0_out, sd0_oe;
   wire        psram_cs_n, psram_bit;      // psram_cs_n: an access's select is low (steered below)
   wire        pg, xio;                    // the page bits

   // PLC style I/O control signals.  port_out gives the 4 direct outputs, output_pins
   // and input_pins provide 16 in/16 out via a 74HC595 / 74HC165 shift-register chain
   wire [15:0] output_pins, input_pins;
   wire [3:0]  port_out;
   wire        io_busy, scan_out, scan_latch, scan_clk;
   reg         scan_pend;

   // =====================================================================
   // FLAG_O:  This flag is used to perform an I/O chian refresh.
   //
   // The chain scans when a nopo executes and the core holds until it is done
   // =====================================================================
   wire core_run = ready && ui_in[7] && !io_busy && !FLAG_O && !scan_pend;
   always @(posedge clk)
   begin
      if (!rst_n)
          scan_pend <= 1'b0;
      else
          scan_pend <= (FLAG_O | scan_pend) & io_busy;
   end

   /*
   =============================================================
   Instantiate the ICU ( MC14500B 1-bit processor )
   =============================================================
   */
   mc14500b i_core
   (
      .clk      ( clk      ),
      .RST      ( !rst_n   ),
      .DATA     ( DATA     ),
      .I0       ( inst[0]  ),
      .I1       ( inst[1]  ),
      .I2       ( inst[2]  ),
      .I3       ( inst[3]  ),
      .run      ( core_run ),
      .WRITE    ( WRITE    ),
      .DATA_OUT ( DATA_OUT ),
      .RR       ( RR       ),
      .JMP      ( JMP      ),
      .RTN      ( RTN      ),
      .FLAG_O   ( FLAG_O   ),
      .FLAG_F   ( FLAG_F   )
   );

   /*
   =============================================================
   The instruction fetch module.  Fetches opcodes from external
   QSPI PMOD on the flash.
   =============================================================
   */
   ttlc_sfetch
   #(
       .PCW   ( 14     ),
       .BASE  ( 9'h000 ),
       .DEPTH ( 1      )
    )
   i_fetch
   (
      .clk     ( clk      ),
      .rst_n   ( rst_n    ),
      .run     ( core_run ),
      .jmp     ( JMP      ),
      .rtn     ( RTN      ),
      .flag_f  ( FLAG_F   ),
      .inst    ( inst     ),
      .ready   ( ready    ),
      .exec    ( exec     ),
      .pc      ( pc       ),
      .write   ( WRITE    ),
      .data_out( DATA_OUT ),
      .pg      ( pg       ),
      .cs_n    ( cs_n     ),
      .psram_cs_n ( psram_cs_n ),
      .sck     ( sck      ),
      .sd0_out ( sd0_out  ),
      .sd0_oe  ( sd0_oe   ),
      .sd_in   ( {uio_in[5], uio_in[4], uio_in[2], uio_in[1]} ),
      .psram_bit ( psram_bit )
   );

   /*
   =============================================================
   The PLC's I/O module.  Holds 32 bits (flops) of internal
   state storage plus storage for the inputs/outputs.
   =============================================================
   */
   ttlc_io_lite
   #(
       .STORAGE      ( STORAGE      ),
       .DIRECT_FLOPS ( DIRECT_FLOPS )
    )
   i_io
   (
      .clk         ( clk           ),
      .rst         ( !rst_n        ),
      .address     ( inst[10:4]    ),
      .mem_write   ( WRITE && exec ),
      .data_in     ( DATA_OUT      ),
      .rr_value    ( RR            ),
      .input_pins  ( input_pins    ),
      .output_pins ( output_pins   ),
      .data_out    ( DATA          ),
      .port_in     ( ui_in         ),
      .port_out    ( port_out      ),
      .psram_sel   ( inst[11]      ),
      .psram_bit   ( psram_bit     ),
      .pg          ( pg            ),
      .xio         ( xio           )
   );

   /*
   =============================================================
   The 74HC595 / 74HC165 shift-register chain scan module.

   Performs an I/O scan when FLAG_O is raised by the running
   code and sends a busy signal back to the ICU telling it to
   wait for the scan completion.

   Uses a fixed clock divider
   =============================================================
   */
   ttlc_scan1 i_scan
   (
      .clk           ( clk         ),
      .rst_n         ( rst_n       ),
      .data_in       ( ui_in[0]    ),
      .output_buffer ( output_pins ),
      .clk_div       ( 2'b01       ),
      .start         ( FLAG_O      ),
      .io_busy       ( io_busy     ),
      .data_out      ( scan_out    ),
      .latch         ( scan_latch  ),
      .shift_clk     ( scan_clk    ),
      .input_buffer  ( input_pins  )
   );

   // The access select goes to the PSRAM (uio[6]) or, with XIO set, to the external I/O
   // device (uo[7]); the other stays high.  Both are flop outputs and XIO only changes when
   // a store to it executes, while the flash streams and psram_cs_n is high, so the pins
   // see no glitch.  uio[6] is driven at all times (high in reset, so the PSRAM never
   // answers the host's traffic to the flash), as is uo[7].
   assign uo_out  = {xio ? psram_cs_n : 1'b1, port_out, scan_latch, scan_clk, scan_out};
   assign uio_out = {xio ? 1'b1 : psram_cs_n, 2'b00, sck, 1'b0, sd0_out, cs_n};
   assign uio_oe  = {1'b1, 2'b00, rst_n, 1'b0, sd0_oe & rst_n, rst_n};   // the flash's pins inputs in reset
endmodule
