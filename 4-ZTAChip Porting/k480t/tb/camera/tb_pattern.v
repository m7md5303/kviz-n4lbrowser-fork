// Renders camera_rom_pattern the way the camera block decodes it: {even byte, odd byte}, channels [14:10] [9:5]
// [4:0] -> R G B (8 bit), two frames (to show the bars move) side by side as a binary PPM.
//   iverilog -g2012 -o tbp.vvp tb_pattern.v ../../rtl/camera_rom_pattern.v && vvp tbp.vvp   -> pattern.ppm
`timescale 1ns/1ps
module tb_pattern;
   reg clk = 0, rstn = 0;
   reg [19:0] a = 0;
   wire [7:0] d;
   camera_rom rom (.pclk(clk), .rst_n(rstn), .address(a), .data_out(d));
   always #5 clk = ~clk;
   reg [7:0] img [0:2*640*480*3-1];
   reg [7:0] hi;
   integer f, n, x, y, fr, k;
   initial begin
      #20 rstn = 1;
      for (fr = 0; fr < 2; fr = fr + 1)
         for (n = 0; n < 640*480*2; n = n + 1) begin
            @(negedge clk) a = n;
            @(posedge clk) #1;                      // data_out = byte at a
            if (n[0] == 0) hi = d;
            else begin
               x = (n >> 1) % 640; y = (n >> 1) / 640; k = (y * 1280 + fr * 640 + x) * 3;
               img[k]     = {hi[6:2], hi[6:4]};                    // [14:10]
               img[k + 1] = {hi[1:0], d[7:5], hi[1:0], d[7]};      // [9:5]
               img[k + 2] = {d[4:0], d[4:2]};                      // [4:0]
            end
         end
      f = $fopen("pattern.ppm", "wb");
      $fwrite(f, "P6\n1280 480\n255\n");
      for (n = 0; n < 1280*480*3; n = n + 1) $fwrite(f, "%c", img[n]);
      $fclose(f);
      $finish;
   end
endmodule
