// the 16/16/32 map aligned to powers of two: outputs 0x00-0x0F, inputs 0x10-0x1F, storage
// 0x20-0x3F, port_in 0x40-0x47, RR 0x48, 0 0x49, 1 0x4A, and the five direct outputs uo[7:3]:
// DIRECT_FLOPS 1 (the design, Ken 2026-12-29): their own flops at 0x60-0x64, read back there;
// DIRECT_FLOPS 0 (the l3 sizing variant): storage bits 0-4 doubled onto the pins.
// STORAGE 32 or 16 (a sizing knob): the storage bits at 0x20, 16 alias at 0x30.
module ttlc_io_lite
#( parameter STORAGE = 32, parameter DIRECT_FLOPS = 1 )
( input clk, input rst, input [6:0] address, input mem_write, input data_in, input rr_value,
  input [15:0] input_pins, output reg [15:0] output_pins, output reg data_out,
  input [7:0] port_in, output wire [4:0] port_out );
  localparam SW = STORAGE == 16 ? 4 : 5;
  reg [STORAGE-1:0] sto;
  reg [4:0] direct;
  wire direct_sel = DIRECT_FLOPS != 0 && address[6:3] == 4'b1100 && !(address[2] && (address[1] || address[0]));
  assign port_out = DIRECT_FLOPS != 0 ? direct : sto[4:0];
  always @* begin
    case (address[6:5])
      2'b00: data_out = address[4] ? input_pins[address[3:0]] : output_pins[address[3:0]];
      2'b01: data_out = sto[address[SW-1:0]];
      2'b10: data_out = address[3] ? (address[1] ? 1'b1 : (address[0] ? 1'b0 : rr_value)) : port_in[address[2:0]];
      default: data_out = direct_sel ? direct[address[2:0]] : 1'b0;
    endcase
  end
  always @(posedge clk) begin
    if (rst) begin output_pins <= 0; sto <= 0; direct <= 0; end
    else if (mem_write) begin
      if (address[6:4] == 3'b000) output_pins[address[3:0]] <= data_in;
      else if (address[6:5] == 2'b01) sto[address[SW-1:0]] <= data_in;
      else if (direct_sel) direct[address[2:0]] <= data_in;
    end
  end
endmodule
