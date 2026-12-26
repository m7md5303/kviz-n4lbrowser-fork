// axi_rmw_nodm: AXI4 (no IDs) read-modify-write shim for DDR3 boards without DM pins (YPCB-00338: DM tied low).
//
// UberDDR3 implements byte strobes with DM only, so on a board without DM a write with wstrb != all-ones
// also overwrites the masked bytes. In the 4-ZTAChip Porting simulation all partial writes were single-beat
// VexRiscv stores (awlen=0, awsize=2) and all bursts full 8-beat writes, but on hardware (vision_ai) the SoC
// also issues write bursts with partial strobes. So every write transaction is captured (up to 256 beats):
//  - all beats wstrb == all-ones and awsize == full width: replayed to the controller as the same burst;
//  - otherwise each beat is written on its own (INCR / FIXED / WRAP beat addresses): a full beat as an aligned
//    single write, a partial beat as read (after all outstanding master reads completed, new master reads held
//    off) / merge / write with all strobes set; beats with wstrb == 0 are skipped. One B response at the end.
//  - reads are passed through (in-order, no IDs).
`timescale 1ns / 1ps
`default_nettype none
module axi_rmw_nodm #(
   parameter ADDR_WIDTH = 32,
   parameter DATA_WIDTH = 64
) (
   input  wire                     clk,
   input  wire                     rstn,
   // slave port (from the SoC)
   input  wire [ADDR_WIDTH-1:0]    s_awaddr,
   input  wire [7:0]               s_awlen,
   input  wire [2:0]               s_awsize,
   input  wire [1:0]               s_awburst,
   input  wire                     s_awvalid,
   output wire                     s_awready,
   input  wire [DATA_WIDTH-1:0]    s_wdata,
   input  wire [DATA_WIDTH/8-1:0]  s_wstrb,
   input  wire                     s_wlast,
   input  wire                     s_wvalid,
   output wire                     s_wready,
   output wire [1:0]               s_bresp,
   output wire                     s_bvalid,
   input  wire                     s_bready,
   input  wire [ADDR_WIDTH-1:0]    s_araddr,
   input  wire [7:0]               s_arlen,
   input  wire [2:0]               s_arsize,
   input  wire [1:0]               s_arburst,
   input  wire                     s_arvalid,
   output wire                     s_arready,
   output wire [DATA_WIDTH-1:0]    s_rdata,
   output wire [1:0]               s_rresp,
   output wire                     s_rlast,
   output wire                     s_rvalid,
   input  wire                     s_rready,
   // master port (to the DDR3 controller)
   output wire [ADDR_WIDTH-1:0]    m_awaddr,
   output wire [7:0]               m_awlen,
   output wire [2:0]               m_awsize,
   output wire [1:0]               m_awburst,
   output wire                     m_awvalid,
   input  wire                     m_awready,
   output wire [DATA_WIDTH-1:0]    m_wdata,
   output wire [DATA_WIDTH/8-1:0]  m_wstrb,
   output wire                     m_wlast,
   output wire                     m_wvalid,
   input  wire                     m_wready,
   input  wire [1:0]               m_bresp,
   input  wire                     m_bvalid,
   output wire                     m_bready,
   output wire [ADDR_WIDTH-1:0]    m_araddr,
   output wire [7:0]               m_arlen,
   output wire [2:0]               m_arsize,
   output wire [1:0]               m_arburst,
   output wire                     m_arvalid,
   input  wire                     m_arready,
   input  wire [DATA_WIDTH-1:0]    m_rdata,
   input  wire [1:0]               m_rresp,
   input  wire                     m_rlast,
   input  wire                     m_rvalid,
   output wire                     m_rready,
   // status
   output reg                      o_burst_partial = 1'b0, // sticky: a multi-beat write needed per-beat handling
   output reg  [15:0]              o_rmw_count = 16'd0,    // number of read-modify-write cycles (wraps)
   output reg  [15:0]              o_pburst_count = 16'd0, // number of multi-beat writes handled per beat (wraps)
   output reg  [15:0]              o_pburst_info = 16'd0   // last such write: {awlen[7:0], awburst[1:0], 3'b0, awsize[2:0]}
);
   localparam NB = DATA_WIDTH/8;
   localparam [2:0] FULL_SIZE = $clog2(NB);
   localparam [NB-1:0] ALL_ONES = {NB{1'b1}};

   localparam [3:0] WS_IDLE  = 4'd0,  // accept AW
                    WS_CAP   = 4'd1,  // capture all W beats
                    WS_BAW   = 4'd2,  // full burst: AW
                    WS_BW    = 4'd3,  // full burst: W from the buffer
                    WS_BB    = 4'd4,  // full burst: wait B
                    WS_PB    = 4'd5,  // per beat: load beat
                    WS_RWAIT = 4'd6,  // partial beat: wait for outstanding master reads
                    WS_RAR   = 4'd7,  // partial beat: read address
                    WS_RR    = 4'd8,  // partial beat: read data, merge
                    WS_WR    = 4'd9,  // per beat: write AW + W (full strobes)
                    WS_WB    = 4'd10, // per beat: wait B
                    WS_PN    = 4'd11, // per beat: next beat
                    WS_SB    = 4'd12; // respond B
   reg [3:0] ws = WS_IDLE;

   reg [ADDR_WIDTH-1:0] aw_addr, cur_addr;
   reg [7:0]            aw_len, bidx;
   reg [2:0]            aw_size;
   reg [1:0]            aw_burst;
   reg                  all_full;
   reg [DATA_WIDTH-1:0] w_data;
   reg [NB-1:0]         w_strb;
   reg [1:0]            resp;
   reg                  aw_pend, w_pend;

   // write beat buffer (async read -> LUTRAM). ram_style keeps yosys from folding bidx into a BRAM read port: it
   // made buf_data an SDP RAMB36E1 with WRITE_MODE WRITE_FIRST, which 7-series SDP does not support (same-address
   // read during write returns garbage), so every single-beat write was corrupted on hardware (openXC7 only).
   (* ram_style = "distributed" *) reg [DATA_WIDTH-1:0] buf_data [0:255];
   (* ram_style = "distributed" *) reg [NB-1:0]         buf_strb [0:255];
   wire [DATA_WIDTH-1:0] b_data = buf_data[bidx];
   wire [NB-1:0]         b_strb = buf_strb[bidx];

   wire [ADDR_WIDTH-1:0] aligned = {cur_addr[ADDR_WIDTH-1:FULL_SIZE], {FULL_SIZE{1'b0}}};

   // next beat address (AXI4 A3.4.1)
   wire [ADDR_WIDTH-1:0] sz_bytes  = {{(ADDR_WIDTH-1){1'b0}}, 1'b1} << aw_size;
   wire [ADDR_WIDTH-1:0] wrap_mask = ({{(ADDR_WIDTH-8){1'b0}}, aw_len} + 1) * sz_bytes - 1;
   wire [ADDR_WIDTH-1:0] incr_next = (cur_addr & ~(sz_bytes - 1)) + sz_bytes;
   wire [ADDR_WIDTH-1:0] next_addr = (aw_burst == 2'b00) ? cur_addr :
                                     (aw_burst == 2'b10) ? ((cur_addr & ~wrap_mask) | (incr_next & wrap_mask)) :
                                                           incr_next;

   // ---------------- read channel sharing ----------------
   // master reads in flight (AR accepted, rlast not yet returned)
   reg [8:0] rd_cnt = 9'd0;
   // a passed-through master AR shown to the slave but not accepted yet must stay valid (AXI rule)
   reg       ar_hold = 1'b0;
   wire      shim_ar    = (ws == WS_RAR);
   wire      shim_r     = (ws == WS_RR);
   wire      rd_block   = ((ws == WS_RWAIT) || shim_ar || shim_r) && !ar_hold;

   assign m_arvalid  = shim_ar ? 1'b1                   : (s_arvalid && !rd_block);
   assign m_araddr   = shim_ar ? aligned                : s_araddr;
   assign m_arlen    = shim_ar ? 8'd0                   : s_arlen;
   assign m_arsize   = shim_ar ? FULL_SIZE              : s_arsize;
   assign m_arburst  = shim_ar ? 2'b01                  : s_arburst;
   assign s_arready  = !shim_ar && !rd_block && m_arready;

   assign s_rdata    = m_rdata;
   assign s_rresp    = m_rresp;
   assign s_rlast    = m_rlast;
   assign s_rvalid   = shim_r ? 1'b0 : m_rvalid;
   assign m_rready   = shim_r ? 1'b1 : s_rready;

   wire s_ar_hs   = s_arvalid && s_arready;
   wire s_rl_hs   = s_rvalid && s_rready && s_rlast;
   always @(posedge clk) begin
      if (!rstn) begin
         rd_cnt  <= 9'd0;
         ar_hold <= 1'b0;
      end else begin
         rd_cnt  <= rd_cnt + (s_ar_hs ? 9'd1 : 9'd0) - (s_rl_hs ? 9'd1 : 9'd0);
         ar_hold <= !shim_ar && m_arvalid && !m_arready;
      end
   end

   // ---------------- write path ----------------
   assign s_awready = (ws == WS_IDLE);
   assign s_wready  = (ws == WS_CAP);

   assign m_awvalid = (ws == WS_BAW) || ((ws == WS_WR) && aw_pend);
   assign m_awaddr  = (ws == WS_BAW) ? aw_addr  : aligned;
   assign m_awlen   = (ws == WS_BAW) ? aw_len   : 8'd0;
   assign m_awsize  = FULL_SIZE;
   assign m_awburst = (ws == WS_BAW) ? aw_burst : 2'b01;

   assign m_wvalid  = (ws == WS_BW) || ((ws == WS_WR) && w_pend);
   assign m_wdata   = (ws == WS_BW) ? b_data : w_data;
   assign m_wstrb   = ALL_ONES;
   assign m_wlast   = (ws == WS_BW) ? (bidx == aw_len) : 1'b1;

   assign m_bready  = (ws == WS_BB) || (ws == WS_WB);
   assign s_bvalid  = (ws == WS_SB);
   assign s_bresp   = resp;

   always @(posedge clk)
      if (ws == WS_CAP && s_wvalid) begin
         buf_data[bidx] <= s_wdata;
         buf_strb[bidx] <= s_wstrb;
      end

   integer i;
   always @(posedge clk) begin
      if (!rstn) begin
         ws              <= WS_IDLE;
         aw_pend         <= 1'b0;
         w_pend          <= 1'b0;
         o_burst_partial <= 1'b0;
      end else begin
         case (ws)
            WS_IDLE: if (s_awvalid) begin
               aw_addr  <= s_awaddr;
               cur_addr <= s_awaddr;
               aw_len   <= s_awlen;
               aw_size  <= s_awsize;
               aw_burst <= s_awburst;
               bidx     <= 8'd0;
               all_full <= 1'b1;
               resp     <= 2'b00;
               ws       <= WS_CAP;
            end
            WS_CAP: if (s_wvalid) begin
               if (s_wlast || bidx == aw_len) begin
                  bidx <= 8'd0;
                  if (all_full && s_wstrb == ALL_ONES && aw_size == FULL_SIZE)
                     ws <= WS_BAW;
                  else begin
                     ws <= WS_PB;
                     if (aw_len != 8'd0) begin
                        o_burst_partial <= 1'b1;
                        o_pburst_count  <= o_pburst_count + 16'd1;
                        o_pburst_info   <= {aw_len, aw_burst, 3'b000, aw_size};
                     end
                  end
               end else begin
                  if (s_wstrb != ALL_ONES) all_full <= 1'b0;
                  bidx <= bidx + 8'd1;
               end
            end
            WS_BAW: if (m_awready) ws <= WS_BW;
            WS_BW: if (m_wready) begin
               if (bidx == aw_len) ws <= WS_BB;
               else bidx <= bidx + 8'd1;
            end
            WS_BB: if (m_bvalid) begin
               resp <= m_bresp;
               ws   <= WS_SB;
            end
            WS_PB: begin
               w_data  <= b_data;
               w_strb  <= b_strb;
               aw_pend <= 1'b1;
               w_pend  <= 1'b1;
               ws      <= (b_strb == {NB{1'b0}}) ? WS_PN : (b_strb == ALL_ONES) ? WS_WR : WS_RWAIT;
            end
            WS_RWAIT: if (rd_cnt == 9'd0 && !ar_hold) ws <= WS_RAR;
            WS_RAR: if (m_arready) ws <= WS_RR;
            WS_RR: if (m_rvalid) begin
               for (i = 0; i < NB; i = i + 1)
                  if (!w_strb[i]) w_data[i*8 +: 8] <= m_rdata[i*8 +: 8];
               if (m_rresp != 2'b00) resp <= m_rresp;
               o_rmw_count <= o_rmw_count + 16'd1;
               ws          <= WS_WR;
            end
            WS_WR: begin
               if (m_awready) aw_pend <= 1'b0;
               if (m_wready)  w_pend  <= 1'b0;
               if ((!aw_pend || m_awready) && (!w_pend || m_wready)) ws <= WS_WB;
            end
            WS_WB: if (m_bvalid) begin
               if (m_bresp != 2'b00) resp <= m_bresp;
               ws <= WS_PN;
            end
            WS_PN: if (bidx == aw_len) ws <= WS_SB;
                   else begin
                      bidx     <= bidx + 8'd1;
                      cur_addr <= next_addr;
                      ws       <= WS_PB;
                   end
            WS_SB: if (s_bready) ws <= WS_IDLE;
            default: ws <= WS_IDLE;
         endcase
      end
   end
endmodule
`default_nettype wire
