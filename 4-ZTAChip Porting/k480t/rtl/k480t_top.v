// YPCB-00338-1P1 (xc7k480tffg1156-2): ZTAChip SoC + UberDDR3 (DDR3 channel 0, byte lane 0) + pcie_7x Gen1 x1.
//
// Clocks (two independent sources):
//  - PCIe: 100 MHz slot refclk (J8/J7) -> pcie_7x GTX + pipe MMCM -> user_clk 62.5 MHz (16550 + GPIO registers)
//  - SoC/DDR3: 200 MHz differential oscillator next to DDR3 channel 0 (AH27/AH28, bank 12)
//    -> clk_mmcm_diff_k480t (clocks of 4-ZTAChip Porting + 333 MHz @ 90 deg for the no-ODELAY PHY;
//       clk_main = 1000 MHz / K480T_CLK_MAIN_DIV: 100 MHz, or 83.33 MHz for openXC7)
//
// Host interface (BAR0, 4 KB, device 10ee:0481, pcie_7x_uart driver):
//  0x00-0x1C  16550 UART (regshift 2), wired to ZTAChip's UART (115200 8N1)
//  0x20       GPIO_IN  (RO) [3:0] soc led, [7:4] vga_s, [8] DDR3 calib done, [9] MMCM locked,
//                           [10] a multi-beat write needed per-beat RMW handling (sticky, see axi_rmw_nodm),
//                           [31:16] read-modify-write count (debug, not gray coded)
//  0x24       GPIO_OUT (RW) [3:0] soc pushbutton, [8] reset (= SW2): resets UberDDR3, the RMW shim and the
//                           clock MMCM, and with it (soc_por) the whole SoC including the CPU
//  0x28       GPIO_IN2 (RO) [15:0] multi-beat writes handled per beat (count), [31:16] last one's
//                           {awlen[7:0], awburst[1:0], 3'b0, awsize[2:0]} (debug)
//
// LEDs (active high): led[0] (N30 yellow) PCIe link up, led[1] (M30 green) DDR3 calibrated,
//                     led[2] (P30 red) UART activity
module k480t_top (
   // PCIe (names as in pcie_7x/pcie_7x_ypcb_k480t.xdc)
   output        pci_exp_txp,
   output        pci_exp_txn,
   input         pci_exp_rxp,
   input         pci_exp_rxn,
   input         sys_clk_p,
   input         sys_clk_n,
   input         sys_rst_n,
   input         clk_50,          // unused, kept so pcie_7x_ypcb_k480t.xdc applies unchanged
   output [2:0]  led,

   // SoC / DDR3
   input         clk200_p,
   input         clk200_n,
   input         rst_btn_n,

   output [14:0] ddr3_addr,
   output [2:0]  ddr3_ba,
   output        ddr3_cas_n,
   output        ddr3_ck_n,
   output        ddr3_ck_p,
   output        ddr3_cke,
   output        ddr3_cs_n,
   inout  [7:0]  ddr3_dq,
   inout         ddr3_dqs_n,
   inout         ddr3_dqs_p,
   output        ddr3_odt,
   output        ddr3_ras_n,
   output        ddr3_reset_n,
   output        ddr3_we_n
);
   wire        uart_to_soc, uart_from_soc;
   wire [31:0] gpio_in, gpio_out;
   wire        user_clk, user_lnk_up, user_reset;

   wire [3:0]  soc_led, vga_s;
   wire        calib_complete, clk_locked, burst_partial;
   wire [15:0] rmw_count, pburst_count, pburst_info;

   // instance name matches the clock constraints in pcie_7x_ypcb_k480t.xdc (pcie_7x_top_aximm_i/...)
   pcie_7x_top_uart_zta #(
      .NO_RESET(0),
      .ENABLE_GEN2(0),
      .GT_DEVICE("GTX"),
      .CFG_DEV_ID(16'h0481)
   ) pcie_7x_top_aximm_i (
      .pci_exp_txp(pci_exp_txp),
      .pci_exp_txn(pci_exp_txn),
      .pci_exp_rxp(pci_exp_rxp),
      .pci_exp_rxn(pci_exp_rxn),
      .sys_clk_p(sys_clk_p),
      .sys_clk_n(sys_clk_n),
      .sys_rst_n(sys_rst_n),
      .user_lnk_up_o(user_lnk_up),
      .user_reset_o(user_reset),
      .user_clk_o(user_clk),
      .gpio_in(gpio_in),
      .gpio_in2({pburst_info, pburst_count}),
      .gpio_out(gpio_out),
      .rx(uart_from_soc),
      .tx(uart_to_soc)
   );

   assign gpio_in = {rmw_count, 5'b0, burst_partial, clk_locked, calib_complete, vga_s, soc_led};

   main_k480t main_inst (
      .sys_resetn      (rst_btn_n & ~gpio_out[8]),
      .clk_in1_p       (clk200_p),
      .clk_in1_n       (clk200_n),
      .ddr3_addr       (ddr3_addr),
      .ddr3_ba_addr    (ddr3_ba),
      .ddr3_cas_n      (ddr3_cas_n),
      .ddr3_ck_n       (ddr3_ck_n),
      .ddr3_ck_p       (ddr3_ck_p),
      .ddr3_cke        (ddr3_cke),
      .ddr3_cs_n       (ddr3_cs_n),
      .ddr3_dq         (ddr3_dq),
      .ddr3_dqs_n      (ddr3_dqs_n),
      .ddr3_dqs_p      (ddr3_dqs_p),
      .ddr3_odt        (ddr3_odt),
      .ddr3_ras_n      (ddr3_ras_n),
      .ddr3_reset_n    (ddr3_reset_n),
      .ddr3_we_n       (ddr3_we_n),
      .UART_TXD        (uart_from_soc),
      .UART_RXD        (uart_to_soc),
      .pushbutton      (gpio_out[3:0]),
      .vga_s           (vga_s),
      .led_out         (soc_led),
      .o_calib_complete(calib_complete),
      .o_clk_locked    (clk_locked),
      .o_burst_partial (burst_partial),
      .o_rmw_count     (rmw_count),
      .o_pburst_count  (pburst_count),
      .o_pburst_info   (pburst_info)
   );

   // LEDs
   reg [1:0]  lnk_s = 0, cal_s = 0;
   reg [19:0] uart_led_cnt = 0;   // ~17 ms at 62.5 MHz
   always @(posedge user_clk) begin
      lnk_s <= {lnk_s[0], user_lnk_up};
      cal_s <= {cal_s[0], calib_complete};
      if (!uart_to_soc || !uart_from_soc)
         uart_led_cnt <= {20{1'b1}};
      else if (uart_led_cnt != 0)
         uart_led_cnt <= uart_led_cnt - 1;
   end
   assign led = {uart_led_cnt != 0, cal_s[1], lnk_s[1]};
endmodule
