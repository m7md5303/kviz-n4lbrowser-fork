# SPDX-License-Identifier: MIT
# common.mk: design sources, options and the build-time soc.v patch shared by Makefile.vivado and Makefile.openxc7.
# Included after the flow Makefile has set its defaults. Run make in this directory: every path below is relative
# to it (the parent directory is "4-ZTAChip Porting", with a space, which make cannot handle in absolute paths).
# The tools run inside ${BUILDDIR}, so they get the same paths with ../ prepended (see from_build).

.DEFAULT_GOAL := all
.DELETE_ON_ERROR:

# The delivered design (files/, uberfiles/, main.v), never modified
ZTA ?= ..

# DPUMP=orig: ZTAChip's double-pumped RAM wrappers as delivered (clock_x2 = 2 x clk_main, clock used as data,
#   SYNC_LATCH). Only with CLK_MAIN_DIV=10 (clock_x2 is fixed at 200 MHz, the IDELAYCTRL reference).
# DPUMP=single: scripts/patch_soc.py --singleclk, the five wrappers become single-clock RAMs on clk_main.
DPUMP ?= orig
# clk_main = 1000 MHz / CLK_MAIN_DIV: 10 = 100 MHz, 12 = 83.33 MHz (the SoC UART is rescaled to stay at 115200)
CLK_MAIN_DIV ?= 10
# camera_emu image: rom = the delivered 640x480 image ROM (files/ram.v + files/image_data.text, ~135 RAMB36),
# pattern = rtl/camera_rom_pattern.v, generated moving colour bars (no block RAM, much faster openXC7 routing)
CAMERA ?= rom
# DDR3 PHY: orig = the delivered uberfiles/ddr3_phy.v, k480t = rtl/ddr3_phy_k480t.v (+ upstream UberDDR3 3efda30
# clocking fix; required for openXC7, where the delivered PHY never calibrates)
PHY ?= orig

# one_of <value>,<allowed values>: empty unless value is exactly one of the allowed words
one_of = $(if $(filter 1,$(words $1)),$(filter $2,$1))
ifeq ($(call one_of,${DPUMP},orig single),)
  $(error DPUMP must be orig or single, not '${DPUMP}')
endif
ifeq ($(call one_of,${CAMERA},rom pattern),)
  $(error CAMERA must be rom or pattern, not '${CAMERA}')
endif
ifeq ($(call one_of,${PHY},orig k480t),)
  $(error PHY must be orig or k480t, not '${PHY}')
endif
ifeq ($(shell [ "${CLK_MAIN_DIV}" -ge 9 ] 2>/dev/null && [ "${CLK_MAIN_DIV}" -le 20 ] 2>/dev/null && echo ok),)
  $(error CLK_MAIN_DIV must be an integer 9..20 (clk_main 111..50 MHz), not '${CLK_MAIN_DIV}')
endif
# DPUMP=orig: the double-pumped RAMs need clock_x2 = 2 x clk_main, i.e. MMCM CLKOUT0 divides by CLK_MAIN_DIV / 2
# (then the DDR3 IDELAYCTRL reference comes straight from the 200 MHz oscillator). single: clock_x2 stays 200 MHz.
ifeq (${DPUMP},orig)
  ifneq ($(shell expr ${CLK_MAIN_DIV} % 2),0)
    $(error DPUMP=orig needs an even CLK_MAIN_DIV (clock_x2 = 2 x clk_main = 1000 MHz / (CLK_MAIN_DIV / 2)))
  endif
  CLK_X2_DIV := $(shell expr ${CLK_MAIN_DIV} / 2)
else
  CLK_X2_DIV := 5
endif
# build_<name>, a plain subdirectory (the tools run inside it with ../ paths; clean removes it; .gitignore build_*/)
ifneq ($(words ${BUILDDIR})$(filter build_%,${BUILDDIR})$(findstring /,${BUILDDIR}),1${BUILDDIR})
  $(error BUILDDIR must be a plain subdirectory name build_<name>, not '${BUILDDIR}')
endif
ifeq ($(wildcard rtl/main_k480t.v),)
  $(error run make in the k480t directory (make -f Makefile.vivado / Makefile.openxc7))
endif

# path as seen from inside ${BUILDDIR}
from_build = $(foreach f,$1,$(if $(filter /%,$f),$f,../$f))

# $(call write_if_changed,<file>,<text>): write the generated tool script only if its text changed, so that a
# Makefile edit that does not change it does not rebuild everything (also under make -n)
define newline


endef
streq = $(if $(subst $1,,$2)$(subst $2,,$1),,y)
write_if_changed = $(if $(call streq,$(file <$1),$2),,$(file >$1,$2)$(info wrote $1))

CAMERA_ROM := $(if $(filter rom,${CAMERA}),${ZTA}/files/ram.v,rtl/camera_rom_pattern.v)
PHY_SRC := $(if $(filter k480t,${PHY}),rtl/ddr3_phy_k480t.v,${ZTA}/uberfiles/ddr3_phy.v)

SOURCES := $(addprefix rtl/, k480t_top.v pcie_7x_top_uart_zta.v main_k480t.v clk_mmcm_diff_k480t.v axi_rmw_nodm.v) \
	$(addprefix pcie_7x/src/, xilinx_pcie_mmcm.v axil_to_al.v axis_pcie_to_al_us.v pcie_7x.v pcie_axi_rx.v pcie_axi_tx.v \
	  pcie_block.v pcie_brams.v pcie_tx_thrtl_ctl.v pipe_wrapper_gtx.v uart16550/axil2mm.v uart16550/uart16550.v) \
	$(addprefix ${ZTA}/files/, vga_sample.v CCD_SYNC.v cdc_array_single.v SPRAM.v memory_spram.v SPRAM_BE.v \
	  memory_spram_be.v SHIFT.v DPRAM.v DPRAM_BE.v DPRAM_DUAL_CLOCK.v memory_dpdistram.v memory_sdpram.v \
	  memory_sdpram_be.v SYNC_LATCH.v camera_emu.v riscv.v) ${CAMERA_ROM} ${BUILDDIR}/soc_k480t.v \
	$(addprefix ${ZTA}/uberfiles/, ddr3_controller.v ddr3_top.v \
	  axi/axi_addr.v axi/axim2wbsp.v axi/aximrd2wbsp.v axi/aximwr2wbsp.v axi/ddr3_top_axi.v axi/sfifo.v \
	  axi/skidbuffer.v axi/wbarbiter.v) ${PHY_SRC}
SV_SOURCES := $(addprefix ${ZTA}/uberfiles/, ecc/ecc_enc.sv ecc/ecc_dec.sv)
XDC := pcie_7x/pcie_7x_ypcb_k480t.xdc k480t_zta.xdc
TOP := k480t_top
PART := xc7k480tffg1156-2
DEFINES := K480T_CLK_MAIN_DIV=${CLK_MAIN_DIV} K480T_CLK_X2_DIV=${CLK_X2_DIV}

# ${BUILDDIR}/config holds the options (+ CONFIG_EXTRA from the flow Makefile); it is rewritten, and everything
# that depends on it rebuilt, only when they change
CONFIG := DPUMP=${DPUMP} CLK_MAIN_DIV=${CLK_MAIN_DIV} CAMERA=${CAMERA} PHY=${PHY} ${CONFIG_EXTRA}
${BUILDDIR}/config: FORCE
	@mkdir -p ${BUILDDIR}
	@[ "$$(cat $@ 2>/dev/null)" = "${CONFIG}" ] || { echo "${CONFIG}" > $@; echo "options: ${CONFIG}"; }
.PHONY: FORCE
FORCE:

# the delivered soc.v, patched at build time (scripts/patch_soc.py; files/soc.v itself is not modified)
${BUILDDIR}/soc_k480t.v: ${ZTA}/files/soc.v scripts/patch_soc.py ${BUILDDIR}/config
	python3 scripts/patch_soc.py $(if $(filter single,${DPUMP}),--singleclk) --clk-main-div ${CLK_MAIN_DIV} $< $@

# files/ram.v reads "image_data.text" relative to the tool's working directory (${BUILDDIR})
${BUILDDIR}/image_data.text: ${ZTA}/files/image_data.text
	ln -sf $(call from_build,$<) $@

IMAGE_DATA := $(if $(filter rom,${CAMERA}),${BUILDDIR}/image_data.text)

.PHONY: clean
clean:
	rm -rf ${BUILDDIR}
