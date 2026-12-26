// Randomized test of axi_rmw_nodm: master issues ZTAChip-like traffic (single partial 32-bit writes,
// full 8-beat bursts, read bursts) plus what the hardware showed: write bursts with partial / zero strobes,
// narrow INCR bursts (awsize 0..2) and WRAP bursts; slave is a no-DM memory (ignores wstrb, like the YPCB DDR3).
// Checks every read against a byte-accurate reference model and the final memory contents.
//   iverilog -g2012 -o tb.vvp tb/tb_axi_rmw_nodm.v rtl/axi_rmw_nodm.v && vvp tb.vvp
`timescale 1ns/1ps
module tb;
   localparam WORDS = 64;   // 64-bit words of memory
   reg clk = 0, rstn = 0;
   always #5 clk = ~clk;

   // master side
   reg  [31:0] s_awaddr; reg [7:0] s_awlen; reg [2:0] s_awsize; reg [1:0] s_awburst; reg s_awvalid = 0; wire s_awready;
   reg  [63:0] s_wdata; reg [7:0] s_wstrb; reg s_wlast; reg s_wvalid = 0; wire s_wready;
   wire [1:0] s_bresp; wire s_bvalid; reg s_bready = 0;
   reg  [31:0] s_araddr; reg [7:0] s_arlen; reg [2:0] s_arsize; reg [1:0] s_arburst; reg s_arvalid = 0; wire s_arready;
   wire [63:0] s_rdata; wire [1:0] s_rresp; wire s_rlast, s_rvalid; reg s_rready = 0;
   // slave side
   wire [31:0] m_awaddr, m_araddr; wire [7:0] m_awlen, m_arlen; wire [2:0] m_awsize, m_arsize; wire [1:0] m_awburst, m_arburst;
   wire m_awvalid, m_wvalid, m_wlast, m_bready, m_arvalid, m_rready; wire [63:0] m_wdata; wire [7:0] m_wstrb;
   reg  m_awready = 0, m_wready = 0, m_bvalid = 0, m_arready = 0, m_rvalid = 0, m_rlast = 0;
   reg  [63:0] m_rdata = 0; wire burst_partial; wire [15:0] rmw_count;

   axi_rmw_nodm dut (.clk(clk), .rstn(rstn),
      .s_awaddr(s_awaddr), .s_awlen(s_awlen), .s_awsize(s_awsize), .s_awburst(s_awburst), .s_awvalid(s_awvalid), .s_awready(s_awready),
      .s_wdata(s_wdata), .s_wstrb(s_wstrb), .s_wlast(s_wlast), .s_wvalid(s_wvalid), .s_wready(s_wready),
      .s_bresp(s_bresp), .s_bvalid(s_bvalid), .s_bready(s_bready),
      .s_araddr(s_araddr), .s_arlen(s_arlen), .s_arsize(s_arsize), .s_arburst(s_arburst), .s_arvalid(s_arvalid), .s_arready(s_arready),
      .s_rdata(s_rdata), .s_rresp(s_rresp), .s_rlast(s_rlast), .s_rvalid(s_rvalid), .s_rready(s_rready),
      .m_awaddr(m_awaddr), .m_awlen(m_awlen), .m_awsize(m_awsize), .m_awburst(m_awburst), .m_awvalid(m_awvalid), .m_awready(m_awready),
      .m_wdata(m_wdata), .m_wstrb(m_wstrb), .m_wlast(m_wlast), .m_wvalid(m_wvalid), .m_wready(m_wready),
      .m_bresp(2'b00), .m_bvalid(m_bvalid), .m_bready(m_bready),
      .m_araddr(m_araddr), .m_arlen(m_arlen), .m_arsize(m_arsize), .m_arburst(m_arburst), .m_arvalid(m_arvalid), .m_arready(m_arready),
      .m_rdata(m_rdata), .m_rresp(2'b00), .m_rlast(m_rlast), .m_rvalid(m_rvalid), .m_rready(m_rready),
      .o_burst_partial(burst_partial), .o_rmw_count(rmw_count));

   // ---------------- no-DM slave memory (random latencies, up to 4 queued reads) ----------------
   reg [63:0] mem [0:WORDS-1];
   reg [31:0] wq_addr, wq_base; reg [7:0] wq_left, wq_len; reg [1:0] wq_burst; reg wq_busy = 0;
   reg [31:0] rq_addr [0:3]; reg [7:0] rq_len [0:3]; reg [1:0] rq_wp = 0, rq_rp = 0; reg [2:0] rq_n = 0;
   reg [7:0]  r_left;
   integer errors = 0;
   always @(posedge clk) begin
      m_awready <= !wq_busy && ($random & 1);
      if (m_awvalid && m_awready) begin
         wq_addr <= m_awaddr; wq_left <= m_awlen; wq_len <= m_awlen; wq_burst <= m_awburst; wq_busy <= 1; m_awready <= 0;
         if (m_awsize !== 3) begin $display("ERROR %t: slave saw awsize %0d", $time, m_awsize); errors = errors + 1; end
      end
      m_wready <= wq_busy && ($random & 1);
      if (m_wvalid && m_wready) begin
         mem[(wq_addr >> 3) % WORDS] <= m_wdata;  // no DM: all 8 bytes written regardless of wstrb
         if (m_wstrb !== 8'hff) begin $display("ERROR %t: slave saw wstrb %h (would corrupt on no-DM board)", $time, m_wstrb); errors = errors + 1; end
         wq_addr <= (wq_burst == 2) ? ((wq_addr & ~((wq_len + 1) * 8 - 1)) | ((wq_addr + 8) & ((wq_len + 1) * 8 - 1))) : wq_addr + 8;
         if (wq_left == 0) begin m_bvalid <= 1; m_wready <= 0; if (!m_wlast) begin $display("ERROR wlast"); errors = errors + 1; end end
         wq_left <= wq_left - 1;
      end
      if (m_bvalid && m_bready) begin m_bvalid <= 0; wq_busy <= 0; end
      // reads
      m_arready <= (rq_n < 4) && ($random & 1);
      if (m_arvalid && m_arready) begin rq_addr[rq_wp] <= m_araddr & ~32'h7; rq_len[rq_wp] <= m_arlen; rq_wp <= rq_wp + 1; end
      if (!m_rvalid || m_rready) begin
         if (m_rvalid && m_rlast) begin rq_rp = rq_rp + 1; end
         m_rvalid <= 0;
         if (rq_n - ((m_rvalid && m_rready && m_rlast) ? 1 : 0) != 0 && ($random & 1)) begin
            m_rvalid <= 1;
            m_rdata  <= mem[(rq_addr[rq_rp] >> 3) % WORDS];
            m_rlast  <= (rq_len[rq_rp] == 0);
            rq_addr[rq_rp] <= rq_addr[rq_rp] + 8;
            rq_len[rq_rp]  <= rq_len[rq_rp] - 1;
         end
      end
      rq_n <= rq_n + ((m_arvalid && m_arready) ? 1 : 0) - ((m_rvalid && m_rready && m_rlast) ? 1 : 0);
   end

   // ---------------- reference model + master ----------------
   reg [63:0] refm [0:WORDS-1];
   integer i, k, n, op, beats;
   reg [31:0] a; reg [63:0] d; reg [7:0] st; reg [63:0] exp;

   task do_write(input [31:0] addr, input [7:0] len, input [2:0] size, input [63:0] data0, input [7:0] strb0);
      integer b; reg [63:0] dd;
      begin
         @(posedge clk); s_awaddr <= addr; s_awlen <= len; s_awsize <= size; s_awburst <= 2'b01; s_awvalid <= 1;
         @(posedge clk); while (!s_awready) @(posedge clk); s_awvalid <= 0;
         for (b = 0; b <= len; b = b + 1) begin
            dd = (len == 0) ? data0 : {$random, $random};
            s_wdata <= dd; s_wstrb <= (len == 0) ? strb0 : 8'hff; s_wlast <= (b == len); s_wvalid <= 1;
            for (k = 0; k < 8; k = k + 1)
               if ((len == 0) ? strb0[k] : 1'b1) refm[((addr >> 3) + b) % WORDS][k*8 +: 8] = dd[k*8 +: 8];
            @(posedge clk); while (!s_wready) @(posedge clk);
         end
         s_wvalid <= 0; s_bready <= 1;
         @(posedge clk); while (!s_bvalid) @(posedge clk); s_bready <= 0;
      end
   endtask

   // generic write: per-beat strobes random (mode 0: random incl. 0, 1: all-ones), AXI beat addressing
   integer npb = 0, nnar = 0, nwrap = 0, sz;   // sz: main-process scratch (n belongs to the read process)
   task do_write_gen(input [31:0] addr, input [7:0] len, input [2:0] size, input [1:0] burst, input integer smode);
      integer b, k2; reg [63:0] dd; reg [7:0] stb, lane; reg [31:0] ba, nb, wm, aa;
      begin
         @(posedge clk); s_awaddr <= addr; s_awlen <= len; s_awsize <= size; s_awburst <= burst; s_awvalid <= 1;
         @(posedge clk); while (!s_awready) @(posedge clk); s_awvalid <= 0;
         nb = 1 << size; wm = (len + 1) * nb - 1; ba = addr;
         for (b = 0; b <= len; b = b + 1) begin
            dd = {$random, $random};
            // lanes of this beat: bytes [ba .. aligned(ba)+nb) inside the 64-bit word
            lane = 0; aa = ba & ~(nb - 1);
            for (k2 = 0; k2 < 8; k2 = k2 + 1) if ((k2 >= (ba & 7)) && (k2 < (aa & 7) + nb)) lane[k2] = 1;
            stb = (smode == 1) ? lane : (lane & $random);
            s_wdata <= dd; s_wstrb <= stb; s_wlast <= (b == len); s_wvalid <= 1;
            for (k = 0; k < 8; k = k + 1) if (stb[k]) refm[(ba >> 3) % WORDS][k*8 +: 8] = dd[k*8 +: 8];
            @(posedge clk); while (!s_wready) @(posedge clk);
            if (burst == 1) ba = aa + nb; else if (burst == 2) ba = (ba & ~wm) | ((aa + nb) & wm);
         end
         s_wvalid <= 0; s_bready <= 1;
         @(posedge clk); while (!s_bvalid) @(posedge clk); s_bready <= 0;
      end
   endtask

   // reads run in a separate process so they overlap with writes
   reg rd_go = 0, rd_busy = 0; reg [31:0] rd_addr; reg [7:0] rd_len;
   always @(posedge clk) if (rd_go && !rd_busy) begin
      rd_busy = 1;
      s_araddr <= rd_addr; s_arlen <= rd_len; s_arsize <= 3; s_arburst <= 2'b01; s_arvalid <= 1;
      @(posedge clk); while (!s_arready) @(posedge clk); s_arvalid <= 0; s_rready <= 1;
      for (n = 0; n <= rd_len; n = n + 1) begin
         @(posedge clk); while (!s_rvalid) @(posedge clk);
         // writes are serialized behind this read only by AXI ordering; compare against refm at read time:
         // the test never reads and writes the same word concurrently (separate address halves)
         exp = refm[((rd_addr >> 3) + n) % WORDS];
         if (s_rdata !== exp) begin $display("ERROR %t: read word %0d = %h, expected %h", $time, ((rd_addr>>3)+n)%WORDS, s_rdata, exp); errors = errors + 1; end
         if (s_rlast !== (n == rd_len)) begin $display("ERROR rlast"); errors = errors + 1; end
      end
      s_rready <= 0; rd_busy = 0;
   end

   initial begin
      for (i = 0; i < WORDS; i = i + 1) begin mem[i] = {$random, $random}; refm[i] = mem[i]; end
      repeat (5) @(posedge clk); rstn <= 1;
      for (i = 0; i < 6000; i = i + 1) begin
         op = $random & 15;
         // writes to words 0..31 (and reads there only while no write is outstanding),
         // concurrent reads to words 32..63 which are only written in a phase-2 loop below
         if (op < 5) begin
            a = (($random & 31) << 3) | (($random & 1) << 2); st = 8'h0f << (a[2] * 4);
            case ($random & 3) 0: st = st & 8'h11 << ($random & 3); 1: st = st & 8'h33 << (($random & 1) * 2); default: ; endcase
            if (st == 0) st = 8'h01 << (a[2] * 4);
            do_write(a, 0, 2, {$random, $random}, st);
         end else if (op == 5) begin
            do_write(($random & 3) << 6, 7, 3, 0, 8'hff);   // 8-beat full burst inside words 0..31
         end else if (op >= 8 && op < 11) begin
            // size-3 INCR burst with random partial / zero strobes, len 1..7, inside words 0..23
            do_write_gen((($random & 15) << 3), 1 + ($random & 6), 3, 1, 0); npb = npb + 1;
         end else if (op >= 11 && op < 13) begin
            // narrow INCR burst (size 0..2), random start inside words 0..15, all lane strobes set or random
            sz = $random & 3; if (sz == 3) sz = 2;
            do_write_gen(((($random & 15) << 3) | ($random & 7)) & ~((1 << sz) - 1), 1 + ($random & 7), sz, 1, $random & 1); nnar = nnar + 1;
         end else if (op == 13) begin
            // WRAP burst, size 3, len 3 or 7, full or random strobes (full ones are replayed as WRAP)
            sz = ($random & 1) ? 7 : 3;   // here: burst length
            do_write_gen(($random & 31) << 3, sz, 3, 2, $random & 1); nwrap = nwrap + 1;
         end else if (!rd_busy) begin
            rd_addr = (op != 7) ? (32 + ($random & 15)) << 3 : ($random & 15) << 3;
            rd_len  = (op != 7) ? 7 : 4;
            if (op == 7) begin while (rd_busy) @(posedge clk); end
            rd_go = 1; @(posedge clk); rd_go = 0;
            if (op == 7) begin @(posedge clk); while (rd_busy) @(posedge clk); end
         end
      end
      while (rd_busy) @(posedge clk);
      // phase 2: partial writes to 32..63
      for (i = 0; i < 300; i = i + 1) do_write(((32 + ($random & 31)) << 3) | 4, 0, 2, {$random, $random}, 8'h30);
      repeat (20) @(posedge clk);
      for (i = 0; i < WORDS; i = i + 1) if (mem[i] !== refm[i]) begin
         $display("ERROR final mem[%0d] = %h, expected %h", i, mem[i], refm[i]); errors = errors + 1; end
      $display("partial bursts=%0d narrow=%0d wrap=%0d pburst_count=%0d", npb, nnar, nwrap, dut.o_pburst_count);
      $display("rmw_count=%0d burst_partial=%0d errors=%0d -> %s", rmw_count, burst_partial, errors, errors ? "FAIL" : "PASS");
      $finish;
   end
   initial begin #20000000; $display("TIMEOUT"); $finish; end
endmodule
