// Camera path of the ZTAChip SoC on its own: camera_emu (+ camera_rom) -> camera (extracted from soc.v).
// clk_in = clk_camera (25 MHz, clk_cam_vga), pclk = CAMERA_PCLK (12.5 MHz, clk_camemu); tready (camera DMA) comes
// up at TREADY_MS like after CameraInit(). The emulator gets a reset pulse at time 0 (= FPGA power-up / k480t POR).
//   sed -n 114166,115103p ../../../files/soc.v > camera_from_soc.v; ln -s ../../../files/image_data.text .
//   iverilog -g2012 -DRSTN=1 -DSIMMS=200 -DTREADY_MS=50 -o tb.vvp tb_camera.v camera_from_soc.v \
//     ../../../files/camera_emu.v ../../../files/ram.v && vvp tb.vvp     -> a frame every ~49 ms
//   add -DVIVADO_GO_EMU: go_emu forced to 1 as Vivado synthesizes it with rst_n tied to 1 -> no frames at all
`timescale 1ns/1ps
module tb;
   reg clk25 = 0, pclk = 0, rstn = 0;   // FPGA power-up: flops start at 0 = reset values, then rst_n = `RSTN
   initial #1000 rstn = `RSTN;
`ifdef VIVADO_GO_EMU
   initial begin #1100 force emu.go_emu = 1; end   // what Vivado synthesizes with rst_n tied to 1 (go_emu_reg folded to constant 1)
`endif
   always #20 clk25 = ~clk25;
   always #40 pclk = ~pclk;
   wire [7:0] d; wire vs, rs; wire cam_reset, pwdn, xclk, sioc, siod;
   wire [31:0] tdata; wire tlast, tuser, tvalid;
   reg tready = 0;   // camera DMA off until the CPU enables the camera
   initial #(`TREADY_MS * 1000000) tready = 1;
   camera_emu emu (.pclk(pclk), .rst_n(rstn), .pwdn(pwdn), .xclk(xclk), .sioc(sioc), .siod(siod),
                   .tready_in(tready), .data(d), .hsync_cam(vs), .tvalid_cam(rs));
   camera cam (.clk_in(clk25), .camera_pclk(pclk), .camera_d(d), .camera_vs(vs), .camera_rs(rs), .tready_in(tready),
               .sioc(sioc), .siod(siod), .reset(cam_reset), .pwdn(pwdn), .xclk(xclk),
               .tdata_out(tdata), .tlast_out(tlast), .tuser_out(tuser), .tvalid_out(tvalid));
   integer beats = 0, frames = 0, vs_rise = 0, rs_hi = 0; reg vs_q = 0;
   always @(posedge clk25) begin
      if (tvalid && tready) beats = beats + 1;
      if (tvalid && tready && tlast) begin frames = frames + 1; $display("%t frame %0d done, %0d beats", $time, frames, beats); beats = 0; end
   end
   always @(posedge pclk) begin vs_q <= vs; if (vs && !vs_q) vs_rise = vs_rise + 1; if (rs) rs_hi = rs_hi + 1; end
   initial begin
      #(`SIMMS * 1000000);
      $display("after %0d ms: frames=%0d beats(partial)=%0d vs_rises=%0d rs_high_cycles=%0d finished=%b go=%b cam_reset=%b",
               `SIMMS, frames, beats, vs_rise, rs_hi, cam.finished, cam.go, cam_reset);
      $finish;
   end
endmodule
