// tb_timer.v: ZTAChip's timer (the APB TIME register, module timer in soc.v) at clk_main = 1000/CLK_NS MHz.
// time_r must step once per millisecond: measures the time between steps 2 and 4 (2 ms) and checks it is within
// 0.01 %. Prints "PASS clk_main ..." or "FAIL clk_main ..." and detail lines indented by two spaces.
`timescale 1ns/1ps
module tb;
   reg clk = 0, rstn = 0;
   always #(`CLK_NS / 2.0) clk = ~clk;
   wire        pready, pslverr, pslverr_bt;
   wire [31:0] prdata;
   timer dut (.clock_in(clk), .reset_in(rstn), .apb_paddr(20'd0), .apb_penable(1'b0), .apb_pwrite(1'b0),
              .apb_pwdata(32'd0), .apb_pready(pready), .apb_prdata(prdata), .apb_pslverror(pslverr),
              .apb_pslverror_bustake(pslverr_bt));
   realtime t[0:4]; integer n = 0; reg [31:0] last;
   initial begin
      #(`CLK_NS * 5) rstn = 1;
      last = dut.time_r;
      while (n < 5) begin
         @(posedge clk);
         if (dut.time_r !== last) begin t[n] = $realtime; n = n + 1; last = dut.time_r; end
      end
      begin : check
         real ms, err;
         ms = (t[4] - t[2]) / 2.0e6;         // ns -> ms per tick
         err = (ms - 1.0) * 100.0;
         if (err < 0.01 && err > -0.01) $display("PASS clk_main %.3f MHz: 1 tick = %.5f ms (%+.3f%%)", 1000.0 / `CLK_NS, ms, err);
         else $display("FAIL clk_main %.3f MHz: 1 tick = %.5f ms (%+.3f%%)", 1000.0 / `CLK_NS, ms, err);
      end
      $finish;
   end
   initial begin #(`CLK_NS * 1.0e6) $display("FAIL clk_main: time_r does not count"); $finish; end
endmodule
