// ZTAChip's uart_115200 (extracted from a patch_soc.py output by run.sh) on its own, clocked at clk_main.
// Checks that the SoC UART runs at 115200 baud for the given clk_main period:
//   TX: writes bytes over APB; a model receiver samples the line at the ideal 115200 baud mid-bit points and
//       the first byte (0x55, an edge at every bit boundary) gives the real bit period, which must be within 1%.
//   RX: drives frames into uart_rx_in at 115200 baud, +2% and -2%, reads them back over APB.
// Prints one line starting with PASS or FAIL.
//   -DCLK_NS=<real>  clk_main period in ns (clk_main = 1000 MHz / N -> N ns)
//
// The APB side as uart_115200 decodes it (uart.vhd upstream): only apb_paddr[7:0] and apb_penable are looked at
// (no psel, apb_pwrite is ignored), every cycle with penable high is one access, pready = 1 for a matching address.
//   0x3C read:  RX byte (head of the rx FIFO, popped by the access)   0x40 write: TX byte (pushed into the tx FIFO)
//   0x44 read:  1 = RX byte available                                0x48 read:  1 = TX FIFO not full
// So an access here is penable high for exactly one clock (a read of 0x40 would push a byte).
`timescale 1ns/1ps
module tb;
`ifndef CLK_NS
 `define CLK_NS 10.0
`endif
   localparam real CLK = `CLK_NS;
   localparam real BIT_NS = 1.0e9 / 115200.0;   // 8680.6 ns

   reg clk = 0, rstn = 1;
   always #(CLK / 2) clk = ~clk;

   reg  [19:0] paddr = 0;
   reg         penable = 0, pwrite = 0;
   reg  [31:0] pwdata = 0;
   wire [31:0] prdata;
   wire        pready, pslverror, pslverror_bustake, prdata_bustake;
   reg         rx_line = 1;
   wire        tx_line;

   uart_115200 dut (.clock_in(clk), .reset_in(rstn), .uart_rx_in(rx_line),
                    .apb_paddr(paddr), .apb_penable(penable), .apb_pwrite(pwrite), .apb_pwdata(pwdata),
                    .uart_tx_out(tx_line), .apb_pready(pready), .apb_prdata(prdata), .apb_pslverror(pslverror),
                    .apb_pslverror_bustake(pslverror_bustake), .apb_prdata_bustake(prdata_bustake));

   integer errors = 0;

   // ---- APB accesses: inputs change on the falling edge, read data is sampled just before the rising edge ----
   task apb_write(input [7:0] addr, input [7:0] data);
      begin
         @(negedge clk); paddr = addr; pwdata = data; pwrite = 1; penable = 1;
         #(CLK / 4) if (pready !== 1'b1) begin errors = errors + 1; $display("  pready low on write to %h", addr); end
         @(negedge clk); penable = 0; pwrite = 0;
      end
   endtask

   task apb_read(input [7:0] addr, output [31:0] data);
      begin
         @(negedge clk); paddr = addr; pwrite = 0; penable = 1;
         #(CLK / 4) data = prdata;
         if (pready !== 1'b1) begin errors = errors + 1; $display("  pready low on read of %h", addr); end
         @(negedge clk); penable = 0;
      end
   endtask

   // ---- TX side: model receiver at exactly 115200 baud, and a bit-period meter on the first (0x55) frame ----
   localparam NTX = 6;
   reg [7:0] tx_bytes [0:NTX-1];
   initial begin
      tx_bytes[0] = 8'h55; tx_bytes[1] = 8'h00; tx_bytes[2] = 8'hff;
      tx_bytes[3] = 8'ha5; tx_bytes[4] = 8'h3c; tx_bytes[5] = 8'h81;
   end
   reg [7:0] tx_got [0:NTX-1];
   integer tx_n = 0, tx_framing = 0;
   reg     tx_enable = 0;   // ignore the line until reset is over

   always @(negedge tx_line) if (tx_enable && tx_n < NTX) begin : tx_rx_model
      integer k; reg [7:0] b;
      #(BIT_NS / 2) if (tx_line !== 1'b0) tx_framing = tx_framing + 1;   // middle of the start bit
      for (k = 0; k < 8; k = k + 1) begin #(BIT_NS) b[k] = tx_line; end    // data, LSB first
      #(BIT_NS) if (tx_line !== 1'b1) tx_framing = tx_framing + 1;       // stop bit
      tx_got[tx_n] = b;
      tx_n = tx_n + 1;
   end

   real tx_bit_ns = 0, t0;
   initial begin
      wait (tx_enable);
      @(negedge tx_line) t0 = $realtime;   // start of the 0x55 frame: 0 1 0 1 0 1 0 1 0 | 1
      repeat (9) @(tx_line);               // 9 more edges, the last one starts the stop bit
      tx_bit_ns = ($realtime - t0) / 9.0;
   end

   // ---- RX side: drive frames (1 start, 8 data, 1 stop, back to back) at 115200 * (1 + ppc/100) baud ----
   localparam NRX = 8;
   reg [7:0] rx_bytes [0:NRX-1];
   initial begin
      rx_bytes[0] = 8'h55; rx_bytes[1] = 8'h00; rx_bytes[2] = 8'hff; rx_bytes[3] = 8'ha5;
      rx_bytes[4] = 8'h3c; rx_bytes[5] = 8'h81; rx_bytes[6] = 8'h7e; rx_bytes[7] = 8'h01;
   end

   task rx_case(input integer ppc, output reg ok);
      integer i, k, n; real bit_ns; reg [31:0] d;
      begin
         bit_ns = BIT_NS / (1.0 + ppc / 100.0);
         ok = 1;
         #(3 * BIT_NS);   // idle line between cases
         for (i = 0; i < NRX; i = i + 1) begin
            rx_line = 0; #(bit_ns);
            for (k = 0; k < 8; k = k + 1) begin rx_line = rx_bytes[i][k]; #(bit_ns); end
            rx_line = 1; #(bit_ns);
         end
         #(2 * BIT_NS);
         n = 0;
         apb_read(8'h44, d);
         while (d[0] && n < NRX + 4) begin
            apb_read(8'h3c, d);
            if (n >= NRX || d[7:0] !== rx_bytes[n]) begin
               ok = 0;
               if (n < NRX) $display("  RX %+0d%%: byte %0d read %h, sent %h", ppc, n, d[7:0], rx_bytes[n]);
               else $display("  RX %+0d%%: extra byte %h", ppc, d[7:0]);
            end
            n = n + 1;
            apb_read(8'h44, d);
         end
         if (n != NRX) begin ok = 0; $display("  RX %+0d%%: %0d bytes received, %0d sent", ppc, n, NRX); end
      end
   endtask

   // ---- main ----
   reg [31:0] d;
   integer i;
   reg tx_ok, rx_ok0, rx_okp, rx_okm;
   real baud, pct;
   initial begin
      // reset_in is active low and only resets the FIFO pointers (asynchronously): give it a real falling edge,
      // a reset that is low from time 0 may never trigger the flops' async reset in simulation
      #1 rstn = 0;
      repeat (5) @(posedge clk);
      rstn = 1;
      repeat (5) @(posedge clk);
      tx_enable = 1;

      // TX: push the bytes while the FIFO has room, wait for the frames
      for (i = 0; i < NTX; i = i + 1) begin
         apb_read(8'h48, d);
         while (!d[0]) apb_read(8'h48, d);
         apb_write(8'h40, tx_bytes[i]);
      end
      fork : tx_wait
         wait (tx_n == NTX && tx_bit_ns > 0) disable tx_wait;
         #(NTX * 13 * BIT_NS) disable tx_wait;
      join
      baud = tx_bit_ns > 0 ? 1.0e9 / tx_bit_ns : 0;
      pct = (baud / 115200.0 - 1.0) * 100.0;
      tx_ok = tx_n == NTX && tx_framing == 0 && pct < 1.0 && pct > -1.0;
      for (i = 0; i < tx_n; i = i + 1)
         if (tx_got[i] !== tx_bytes[i]) begin
            tx_ok = 0; $display("  TX: byte %0d decoded as %h, written %h", i, tx_got[i], tx_bytes[i]);
         end
      if (tx_n != NTX) $display("  TX: only %0d of %0d frames seen", tx_n, NTX);
      if (tx_framing) $display("  TX: %0d start/stop bit errors at 115200 baud sampling", tx_framing);

      // RX at nominal and +-2 % baud
      rx_case(0, rx_ok0);
      rx_case(2, rx_okp);
      rx_case(-2, rx_okm);

      $display("%0s clk_main %.3f MHz: TX %0.0f baud (%+.2f%%) %0s; RX 115200 %0s, +2%% %0s, -2%% %0s",
               (tx_ok && rx_ok0 && rx_okp && rx_okm && errors == 0) ? "PASS" : "FAIL", 1000.0 / CLK, baud, pct,
               tx_ok ? "ok" : "BAD", rx_ok0 ? "ok" : "BAD", rx_okp ? "ok" : "BAD", rx_okm ? "ok" : "BAD");
      $finish;
   end
endmodule
