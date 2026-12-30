/*
==============================================================================
tt_um_pettit_ttlc_lite.v:  The sizing top of a TTLC for the 1x2 micro tile
(2026-12-29): the MC14500B (the LISA repo's mc14500b.v), the streaming fetch
from the QSPI Pmod's flash on uio[5:0], one 74HC595 / 74HC165 chain (16
outputs, 16 inputs) on uo[2:0] / ui[0], 32 storage bits, the ui pins as
direct inputs and five direct output flops (read back) on uo[7:3].  Not tested; synthesized for
its area.
   ui[0]    chain data in           uo[0]  chain data out
   ui[7]    run (the TTLC halts low) uo[1]  shift clock
   ui[7:0]  the direct inputs        uo[2]  latch
   uio[0] CS0  uio[1] SD0  uio[2] SD1  uio[3] SCK  uio[4] SD2  uio[5] SD3
==============================================================================
*/
module tt_um_pettit_ttlc_lite
#( parameter STORAGE = 32,                  // storage bits (a sizing knob: SYNTH_PARAMETERS)
   parameter DIRECT_FLOPS = 1 )             // uo[7:3]: their own flops at 0x60 (1) or storage bits 0-4 (0, the l3 variant)
(
   input  wire [7:0] ui_in,
   output wire [7:0] uo_out,
   input  wire [5:0] uio_in,          // the tall tile's uio pins: 0-5
   output wire [5:0] uio_out,
   output wire [5:0] uio_oe,
   input  wire       clk,
   input  wire       rst_n
);
   wire        DATA, WRITE, DATA_OUT, RR, JMP, RTN, FLAG_O, FLAG_F;
   wire [11:0] inst;
   wire        ready, exec;
   wire [13:0] pc;
   wire        cs_n, sck, sd0_out, sd0_oe;
   wire [15:0] output_pins, input_pins;
   wire [4:0]  port_out;
   wire        io_busy, scan_out, scan_latch, scan_clk;
   reg         scan_pend;

   // A scan when a nopo executes; the core holds until it is done
   wire core_run = ready && ui_in[7] && !io_busy && !FLAG_O && !scan_pend;
   always @(posedge clk)
      if (!rst_n) scan_pend <= 1'b0;
      else        scan_pend <= (FLAG_O | scan_pend) & io_busy;

   mc14500b i_core
   (
      .clk(clk), .RST(!rst_n), .DATA(DATA),
      .I0(inst[0]), .I1(inst[1]), .I2(inst[2]), .I3(inst[3]),
      .run(core_run), .WRITE(WRITE), .DATA_OUT(DATA_OUT), .RR(RR),
      .JMP(JMP), .RTN(RTN), .FLAG_O(FLAG_O), .FLAG_F(FLAG_F)
   );

   ttlc_sfetch #(.PCW(14), .BASE(9'h000), .DEPTH(1)) i_fetch
   (
      .clk(clk), .rst_n(rst_n), .run(core_run), .jmp(JMP), .rtn(RTN), .flag_f(FLAG_F),
      .inst(inst), .ready(ready), .exec(exec), .pc(pc),
      .cs_n(cs_n), .sck(sck), .sd0_out(sd0_out), .sd0_oe(sd0_oe),
      .sd_in({uio_in[5], uio_in[4], uio_in[2], uio_in[1]})
   );

   ttlc_io_lite #(.STORAGE(STORAGE), .DIRECT_FLOPS(DIRECT_FLOPS)) i_io
   (
      .clk(clk), .rst(!rst_n), .address(inst[10:4]), .mem_write(WRITE && exec), .data_in(DATA_OUT),
      .rr_value(RR), .input_pins(input_pins), .output_pins(output_pins), .data_out(DATA),
      .port_in(ui_in), .port_out(port_out)
   );

   ttlc_scan1 i_scan
   (
      .clk(clk), .rst_n(rst_n), .data_in(ui_in[0]), .output_buffer(output_pins),
      .clk_div(2'b01), .start(FLAG_O), .io_busy(io_busy), .data_out(scan_out),
      .latch(scan_latch), .shift_clk(scan_clk), .input_buffer(input_pins)
   );

   assign uo_out  = {port_out, scan_latch, scan_clk, scan_out};
   assign uio_out = {2'b00, sck, 1'b0, sd0_out, cs_n};
   assign uio_oe  = {2'b00, rst_n, 1'b0, sd0_oe & rst_n, rst_n};   // all inputs in reset
endmodule
