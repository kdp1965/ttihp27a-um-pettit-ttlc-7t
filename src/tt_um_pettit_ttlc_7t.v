/*
==============================================================================
tt_um_pettit_ttlc_7t.v:  The sizing top of a TTLC for the 1x2 micro tile
(2026-12-29): the MC14500B (the LISA repo's mc14500b.v), the streaming fetch
from the QSPI Pmod's flash on uio[5:0], one 74HC595 / 74HC165 chain (16
outputs, 16 inputs) on uo[2:0] / ui[0], 32 storage bits, the ui pins as
direct inputs, four direct flops on uo[6:3] (read back), and 4096 bits in
the Pmod's first PSRAM (2026-12-30): an instruction whose address[7] is set
names one, {PG, word[15:12], address[6:0]}, and the fetch reads or writes
it on the QSPI pins with the PSRAM's select (uio[6]) low, then restarts
the stream from the flash.  Two page bits in the I/O map (2026-12-30
evening): PG (0x50) is the PSRAM address's bit 11, XIO (0x51) sends those
accesses to uo[7] instead of uio[6], the same SPI transactions for an
external device (an FPGA, a PIO) to decode as 2048 inputs and outputs.
   ui[0]    chain data in           uo[0]  chain data out
   ui[7]    run (the TTLC halts low) uo[1]  shift clock
   ui[7:0]  the direct inputs        uo[2]  latch
   uio[0] CS0  uio[1] SD0  uio[2] SD1  uio[3] SCK  uio[4] SD2  uio[5] SD3
   uio[6]   the Pmod's first PSRAM's select (high but for its accesses)
   uo[7]    the external I/O device's select (high but for the XIO accesses)
==============================================================================
*/
module tt_um_pettit_ttlc_7t
#( parameter STORAGE = 32,                  // storage bits (a sizing knob: SYNTH_PARAMETERS)
   parameter DIRECT_FLOPS = 4 )             // uo[6:3]: their own flops from 0x60 (4; 8 with four storage-only) or storage bits 0-3 (0, the l3 variant)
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

   // A scan when a nopo executes; the core holds until it is done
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
