// Simulation copies of files/memory_sdpram.v and files/memory_sdpram_be.v (what DPRAM / DPRAM_BE instantiate).
// Same behaviour (synchronous read, 1 cycle latency, read-first on a same-edge read/write collision), plus a
// clock-to-out delay `RAM_TCO on the read data, like a real block RAM. The original double-pumped wrappers rely on
// it: their SYNC_LATCH must close (clock as data, delayed) before the RAM's next read data arrives.
`ifndef RAM_TCO
`define RAM_TCO 0.3
`endif

module memory_sdpram (doutb, addra, addrb, clk, dina, wea, ena);
parameter ADDR_WIDTH_A = 1;
parameter ADDR_WIDTH_B = 1;
parameter MEMORY_SIZE = 32;
parameter WRITE_DATA_WIDTH_A = 32;
parameter READ_DATA_WIDTH_B = 32;
localparam MEMORY_DEPTH = MEMORY_SIZE / WRITE_DATA_WIDTH_A;
input wire clk, wea, ena;
input wire [ADDR_WIDTH_A-1:0] addra;
input wire [ADDR_WIDTH_B-1:0] addrb;
input wire [WRITE_DATA_WIDTH_A-1:0] dina;
output wire [READ_DATA_WIDTH_B-1:0] doutb;
reg [READ_DATA_WIDTH_B-1:0] doutb_temp;
reg [WRITE_DATA_WIDTH_A-1:0] mem [MEMORY_DEPTH-1:0];
always @(posedge clk) doutb_temp <= #(`RAM_TCO) mem[addrb];
always @(posedge clk) if (ena && wea) mem[addra] <= dina;
assign doutb = doutb_temp;
endmodule

module memory_sdpram_be (doutb, addra, addrb, clk, dina, wea, ena);
parameter ADDR_WIDTH_A = 1;
parameter ADDR_WIDTH_B = 1;
parameter MEMORY_SIZE = 32;
parameter WRITE_DATA_WIDTH_A = 32;
parameter READ_DATA_WIDTH_B = 32;
localparam MEMORY_DEPTH = MEMORY_SIZE / WRITE_DATA_WIDTH_A;
input wire clk, ena;
input wire [WRITE_DATA_WIDTH_A/8-1:0] wea;
input wire [ADDR_WIDTH_A-1:0] addra;
input wire [ADDR_WIDTH_B-1:0] addrb;
input wire [WRITE_DATA_WIDTH_A-1:0] dina;
output wire [READ_DATA_WIDTH_B-1:0] doutb;
reg [READ_DATA_WIDTH_B-1:0] doutb_temp;
reg [WRITE_DATA_WIDTH_A-1:0] mem [MEMORY_DEPTH-1:0];
integer i;
always @(posedge clk) doutb_temp <= #(`RAM_TCO) mem[addrb];
always @(posedge clk)
  if (ena)
    for (i = 0; i < WRITE_DATA_WIDTH_A/8; i = i + 1)
      if (wea[i]) mem[addra][8*i+:8] <= dina[8*i+:8];
assign doutb = doutb_temp;
endmodule

// Behavioural version of files/SYNC_LATCH.v (a LUT3 feedback latch there): transparent while enable_in is high.
module SYNC_LATCH #(parameter DATA_WIDTH = 32)
  (input enable_in, input [DATA_WIDTH-1:0] data_in, output reg [DATA_WIDTH-1:0] data_out);
always @* if (enable_in) data_out = data_in;
endmodule
