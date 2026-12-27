# Porting ZTAChip from Artix7 + MIG + Vivado to Kintex7 + UberDDR3 + PCIe + OpenXC7

### List of Contents

- Introduction
- Directory Structure
- Requirements
- ZTAChip Design with Kintex7 + UberDDR3 + OpenXC7
- AX7325B design architecture Overview
- Hardware porting efforts
- Hardware build Procedures
- Software build Procedures
- Hardware run Procedures
- Software run Procedures
- Simulation run procedures

## Introduction

This directory is for the porting procedures for the ZTAChip from Artix7 + MIG + Vivado to Kintex7 + UberDDR3 + PCIe + OpenXC7. The work is divided into two main stages. The first stage is porting the ZTAChip from Artix7 + MIG + Vivado to Kintex7 + UberDDR3 + OpenXC7. The used board in this stage is AX7325B. The second stage is concerned about wrapping the ported design with the PCIe Gen1 x1 endpoint (regymm/pcie_7x) on the YPCB-00338-1P1 Kintex-7 card. The used ZTAChip release for this work is the <a href = "https://github.com/ztachip/ztachip/releases/tag/micropython_support"> micropython support release </a> (Apr 2024 - Feb 2026). This article is mainly about the required steps for the software loading for reproducing the demos for the two stages besides the hardware-related efforts for stage 1. For the PCIe integration documentation, please refer to <a href = "https://github.com/regymm/PCIe-DMA-DDR3-Accelerator/blob/main/4-ZTAChip%20Porting/k480t/README.md" > PCIe Integration ReadMe </a> present in the subdirectory `./k480t/`.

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

The following sections are to discuss the required tools and hardware efforts regarding the deployment of the design in stage 1 (ZTAChip + UberDDR3 + OpenXC7).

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
