# Porting ZTAChip from Artix7 + MIG + Vivado to Kintex7 + UberDDR3 + PCIe + OpenXC7

### List of Contents

- Introduction
- Directory Structure
- ZTAChip Design with Kintex7 + UberDDR3 + OpenXC7
  - Requirements
  - Hardware design Architecture
  - Hardware Build Procedures
  - Porting Challenges, Solutions, and Limitations
  - Hardware Design Deployment
  - Simulation Run and VCD generation
- Software Loading
- Reproducing the Demos


## Introduction

This directory is for the porting procedures for the ZTAChip from Artix7 + MIG + Vivado to Kintex7 + UberDDR3 + PCIe + OpenXC7. The work is divided into two main stages. The first stage is porting the ZTAChip from Artix7 + MIG + Vivado to Kintex7 + UberDDR3 + OpenXC7. The used board in this stage is AX7325B. The second stage is concerned about wrapping the ported design with the PCIe Gen1 x1 endpoint (regymm/pcie_7x) on the YPCB-00338-1P1 Kintex-7 card. The used ZTAChip release for this work is the <a href = "https://github.com/ztachip/ztachip/releases/tag/micropython_support"> micropython support release </a> (Apr 2024 - Feb 2026). This article is mainly about the required steps for the software loading for reproducing the demos for the two stages besides the hardware-related efforts for stage 1. For the PCIe integration documentation, please refer to <a href = "https://github.com/regymm/PCIe-DMA-DDR3-Accelerator/blob/main/4-ZTAChip%20Porting/k480t/README.md" > PCIe Integration ReadMe </a> present in the subdirectory `./k480t/`. The ZTAChip is a Hardware/Software Co-design-based project hence, it requires going through the build procedures for both the hardware and software.

## Directory Structure

The directory structure is organized as follows:

```text
4-ZTAChip Porting/
├── README.md
├── main.v
├── main.xdc
├── Makefile
├── openXC7.mk
├── k480t/
│   ├── README.md
│   └── [Stage 2 RTL files and software scripts]
├── software files/
│   ├── [Software loading and execution scripts]
│   └── [Compressed .elf file]
├── files/
│   ├── README.md
│   └── [Stage 1 RTL design files]
├── sim_files/
│   ├── README.md
│   ├── [Same design files as in files/]
│   └── [Simulation files and testbench rewritten in SystemVerilog]
└── uberfiles/
    └── [UberDDR3 design files]
```

Under the parent folder `4-ZTAChip Porting/`, there is the subdirectory `./k480t/`, which has the necessary RTL files,  software scripts and reproducing instructions for stage 2. Under the subdirectory `./software files`, the scripts for running and loading the software program to the system along with the compressed version of the `.elf` file exist.  The subdirectory `./files/` has the RTL design files for stage 1. For a full detail guide about each file's role, please refer to <a href = "https://github.com/regymm/PCIe-DMA-DDR3-Accelerator/blob/main/4-ZTAChip%20Porting/files/README.md" > the corresponding ReadMe </a> present in the subdirectory `./files/`. Additionally, for validating the used SoC before deployment, the simulation files are present under the subdirectory `./sim_files` along with the role of each file described in <a href = "https://github.com/regymm/PCIe-DMA-DDR3-Accelerator/blob/main/4-ZTAChip%20Porting/sim_files/README.md" > the corresponding ReadMe </a> . The simulation files and testbench are derived from the original <a href="https://github.com/ztachip/ztachip/releases/tag/micropython_support"> ZTAChip Repository </a> but with re-writing all the VHDL files to be in SystemVerilog. It should be noted that the design files under the `./sim_files` are the same as those under `./files/`. Under the `./uberfiles` directory, there are the files for the UberDDR3 design. In the parent directory, the `main.v` has the top module design for the AX7325B stage whose architecture will be discussed later in this article. The `main.xdc` is the corresponding hardware constraints for the AX7325B-hosted design. The present `Makefile` is responsible for generating the bitstream using OpenXC7 and it includes the `openXC7.mk` file in it.

## ZTAChip Design with Kintex7 + UberDDR3 + OpenXC7

The following subsections are to discuss the required tools and hardware efforts regarding the deployment of the design in stage 1 (ZTAChip + UberDDR3 + OpenXC7).

### Requirements

| Purpose | Tool | Requirements / Notes |
|---|---|---|
| Bitstream generation | OpenXC7 (Nix version) | Compilation takes less than 2 hours for AX7325B. No license required. |
| Simulation | Vivado 2022.2 | No license required. |
| Software loading and debugging | [OpenOCD RISC-V](https://github.com/SpinalHDL/openocd_riscv) and [RISC-V GNU Toolchain](https://github.com/riscv/riscv-gnu-toolchain) | OpenOCD RISC-V should be configured for ZTAChip following [these instructions](https://github.com/ztachip/ztachip/tree/micropython_support#download-and-build-openocd-package-required-for-gdb-debuggers-jtag-connectivity). No license required. |

### Hardware design Architecture

The design architecture for stage 1 is shown in the next figure. This design's top module is found at `./main.v`. As shown, the ZTAChip accelerator is embedded in its own SoC, where it communicates with the VexRISC CPU internally through the present AXI interconnects. Herinafter, it will be mentioned just as SoC. This SoC receives the incoming image from the source, does the inference and then sends the resulted output over VGA Interface. The SoC is connected to DDR3 memory via the memory controller. In this case the DDR3 memory is represented by Four DDR3 SDRAMs of model MT41K256M16HA-125 (Compatible with MT41J256M16HA-125). And the memory controller is the [UberDDR3 memory controller](https://github.com/AngeloJacobo/UberDDR3).
![Top module](https://drive.google.com/uc?export=view&id=1jrUaFsOGw9KVsUj3sT74Sli15N5QNVnq)
The clock oscillator is generating 200 MHz differential clock that is fed to the MMCM for generating the system's clocks shown in the next table.

| Clock Signal | Output Frequency | Purpose |
|---|---:|---|
| `clk_x1_100` | 100 MHz | Main SoC clock |
| `clk_x2_200` | 200 MHz | Double-frequency clock, phase-aligned with the main SoC clock |
| `clk_uber_83` | 83.33 MHz | AXI clock between the SoC and UberDDR3 controller |
| `clk_ddr_333` | 333.33 MHz | DDR3 interface clock |
| `clk_cam_vga` | 25 MHz | Camera RX/VGA clock |
| `clk_cam_emu` | 12.5 MHz | Camera emulator clock |

### Hardware Build Procedures

For generating the bitstream using OpenXC7 for the design in stage 1, one shall run the following commands inside this parent directory:
```bash
nix develop github:openxc7/toolchain-nix
make main.bit
```
### Porting Challenges, Solutions, and Limitations

During the porting efforts of the ZTAChip + Vivado + MIG hosted on Artix7 to ZTAChip + OpenXC7 + UberDDR3 hosted on Kintex7, some challenges were faced due to different reasons including the difference in the hardware, tool and the memory controller. This subsection focuses discussing them and mentioning how they have been addresses.

- **Missing Camera Interface:** In the original design, the SoC relied on having OV7670 camera connected to the board through Pmod interface. In this design, there was neither camera nor the required interface for the board. Additionally, the main target design in stage 2 is hosted by Kintex7 card which lacks also the mentioned hardware. For that reason, a dedicated RTL module ([Camera Emulator](https://github.com/regymm/PCIe-DMA-DDR3-Accelerator/blob/main/4-ZTAChip%20Porting/files/camera_emu.v)) was designed for feeding the image stream to the SoC. This RTL obeys the protocol that the Camera Rx module in the SoC expects. The emulator is currently connected to BRAM-based ROM as the source for the stream. However, this source can be changed easily while preserving how the emulator is connected to the SoC.

- **Missing display means:** The SoC before porting used VGA display for showing the resulted image after inference. However, Both the AX7325B and the Tentalab card don't have VGA interface. Thus, for stage 1 case, [a color-channel sampler](https://github.com/regymm/PCIe-DMA-DDR3-Accelerator/blob/main/4-ZTAChip%20Porting/files/vga_sample.v) was designed and connected to the VGA output from a side and to the leds from another side. This approach helps in validating the accelerator is generating alive images without hanging or giving blank images. As discussed later, for stage 2 case, the leds were replaced by connecting the sampler output to PCIe that is readable by the host.

- **AXI interface width mismatch:** The UberDDR3 design is expecting the AXI master to be of width x8 each memory lane width. On the other hand, the used version of the SoC was of AXI width 64 bits. On AX7325B, there are 8 memory lanes of 8 bits each which means the AXI width for the UberDDR3 is 8 x 8 x 8 = 512 bits (AXI width mismatch). For overcoming this issue, [a custom AXI interconnect](https://github.com/m7md5303/AXI-64-to-512-interconnect) was designed and tested on hardware with Xilinx AXI traffic generator (ATG) connected to UberDDR3. However, when replacing the ATG with the SoC, the SoC's output stalled after initiating 2150008 write transactions and 69 read transactions. The left solution was to decrease the used memory lanes to 1 memory lane of 8-bits so that the UberDDR3 AXI interface width is lowered to 8 x 8 = 64 bits (matching the SoC expected width).

- **Vendor-dependent macros:** The original design of the ZTAChip uses Vivado-dependent macros in its architecture which are: Synchronizers,  Dual Port Distributed RAM, Simple Dual-Port RAM, Simple Dual-Port RAM with byte enable, Single-Port RAM and Single-Port RAM with byte enable. These macros couldn't be compiled by OpenXC7 whenever found. Hence, open-source alternatives were designed and tested against the original ones and included into the SoC design instead of the vendor-dependent macros. The designed macros are found under `./files/`

- **Tri-state buffer-based buses:** As the SoC is designed to bear multi-execution of arithmetic operations at the same time, it is expected to see shared buses across modules. Unfortunately, 4 buses were depending on tri-state buffers for establishing the shared buses. This architecture is not supported by OpenXC7. Because that, these buses' architecture were modified to be depending on a mux-based architecture where according to a bus-take signal is assigned to each sharing module. The asserting module for its signal takes the control over the bus. In case more than one sharing module asserted their corresponding signal in the same time (which is not expected to happen), the priority goes to the first appearing module in the checking sequence.

- **ODELAYE2 instantiation in the UberDDR3 PHY:** In the original UberDDR3 design, the CLKIN port in the ODELAYE2 instantiation was tied to 0 as it is not used. This approach produced an error in next-pnr specifically in the routing stage. The solution was to keep this port disconnected rather than tying it to zero.

- **Combinational loops:**

- **Timing Violations:**

- **VHDL SoC Design:**

### Hardware Design Deployment

### Simulation Run and VCD generation

## Software Loading

## Reproducing the Demos
