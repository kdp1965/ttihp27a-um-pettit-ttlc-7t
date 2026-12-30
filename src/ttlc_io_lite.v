// the 16/16/32 map aligned to powers of two: outputs 0x00-0x0F, inputs 0x10-0x1F, storage
// 0x20-0x3F, port_in 0x40-0x47, RR 0x48, 0 0x49, 1 0x4A; storage bits 0-4 are also the
// five direct outputs (l3: the five output flops with readback at 0x60-0x64 of l2 froze the
// router as l1 had, Ken's fallback for the night)
module ttlc_io_lite
#( parameter STORAGE = 32 )                 // 32 or 16: the storage bits at 0x20 (16 alias at 0x30)
( input clk, input rst, input [6:0] address, input mem_write, input data_in, input rr_value,
  input [15:0] input_pins, output reg [15:0] output_pins, output reg data_out,
  input [7:0] port_in, output wire [4:0] port_out );
  localparam SW = STORAGE == 16 ? 4 : 5;
  reg [STORAGE-1:0] sto;
  assign port_out = sto[4:0];
  always @* begin
    case (address[6:5])
      2'b00: data_out = address[4] ? input_pins[address[3:0]] : output_pins[address[3:0]];
      2'b01: data_out = sto[address[SW-1:0]];
      2'b10: data_out = address[3] ? (address[1] ? 1'b1 : (address[0] ? 1'b0 : rr_value)) : port_in[address[2:0]];
      default: data_out = 1'b0;
    endcase
  end
  always @(posedge clk) begin
    if (rst) begin output_pins <= 0; sto <= 0; end
    else if (mem_write) begin
      if (address[6:4] == 3'b000) output_pins[address[3:0]] <= data_in;
      else if (address[6:5] == 2'b01) sto[address[SW-1:0]] <= data_in;
    end
  end
endmodule
