# ALIVU13P: a second-hand datacenter FPGA, brought back to life

One undocumented **Virtex UltraScale+ XCVU13P** card, and everything needed to use it: checked pins, tested
interfaces, prebuilt bitstreams, and projects that show what 12,288 multipliers and 16 GB of DDR4 can do.
Every "works" on this page was measured on the real card, and the record says how.

![ALIVU13P accelerator card with its PCIe edge connector and two QSFP28 cages](board.png)

## Projects

| | What it does | Measured on the card |
|---|---|---|
| 🌐 [**Corundum 100G network card**](designs/09_corundum) | The open-source NIC on both QSFP28 cages, with a Linux driver for kernel 6.8 | 8.6 million frames through both ports in internal loopback, none wrong |
| 🔌 [**Eight 25G network ports**](designs/12_taxi) | The next Corundum: one card, eight network cards in Linux, and Ethernet logic that needs no licence. Also with 8 × 10G | 13 million frames through all eight ports in internal loopback, none wrong |
| 🐺 [**Coyote v2**](designs/07_coyote) | ETH Zürich's FPGA operating system: swap the logic over PCIe while the PC runs | new shell in 1.3 s, new app in 0.5 s; 15.75 GiB of DDR4 written and read back |

And the building blocks, one interface each, small enough to read in an evening:

| Design | What it proves | On the card |
|---|---|---|
| [`00_clk_probe`](designs/00_clk_probe) | Which reference clock pins have an oscillator: twelve measured at once, four with a known answer | ✅ 100.001 and 161.13 MHz |
| [`01_golden_pcie`](designs/01_golden_pcie) | PCIe Gen3 with DMA to block RAM and UltraRAM, registers, interrupts | ✅ 18 host tests |
| [`02_ddr4_cal`](designs/02_ddr4_cal) | All four DDR4 channels calibrate and store data, with no PC involved | ✅ no errors |
| [`03_qsfp_ibert`](designs/03_qsfp_ibert) | Bit errors and eye scans on all eight QSFP28 lanes | ✅ 2.6 × 10¹¹ bits a lane, no errors (internal loopback) |
| [`04_pcie_ddr4`](designs/04_pcie_ddr4) | DMA straight into 4 GiB of ECC DDR4 | ✅ all 4 GiB, no ECC events |
| [`05_pcie_stream`](designs/05_pcie_stream) | Packets over PCIe: boundaries, byte masks, backpressure | ✅ 64 packets, 11.8 MB, exact |
| [`06_board_mgmt`](designs/06_board_mgmt) | Which flash is fitted, and what is plugged into each cage | ✅ both cages and the flash answer |

[STATUS.md](STATUS.md) has the evidence for each line, and what does *not* work.

## Quick start with a prebuilt bitstream

You need the card, a JTAG cable, Linux, and Vivado Lab Edition (free) to load bitstreams.

```sh
git clone --recurse-submodules https://github.com/JutsFunFor/alivu13p && cd alivu13p
# take 01_golden_pcie.bit from https://github.com/JutsFunFor/alivu13p/releases
vivado -mode batch -source tools/jtag_scan.tcl                  # prints the target of your cable
host/pcie_bringup.sh detach                                     # the PC lets go of the card first
vivado -mode batch -source tools/program.tcl -tclargs <target> 01_golden_pcie.bit
host/pcie_bringup.sh attach && python3 -m pytest host/tests -s  # finds the card, builds the driver, tests it
```

To test every design on your own card and get a record of it:

```sh
python3 tools/hw_regress.py --target <target> --bits <directory with the bitstreams>
```

## What the board has

| | |
|---|---|
| FPGA | XCVU13P, 4 dies, `fhgb2104` package, speed grade `-2L-e`: 1.7 M LUTs, 12,288 DSPs, 45 MB of UltraRAM |
| Host interface | PCIe Gen3 x16 edge connector (tested at x8, the limit of this PC's slot) |
| Memory | 4 independent DDR4 channels, 16 GB total |
| Network | 2 × QSFP28 cages (GTY bank 233 and bank 229) |
| Config | 256 MB QSPI flash, JTAG header |
| Indicators | 8 user LEDs, 2 bicolour cage LEDs, a PCIe link LED |

## Layout

```
designs/     FPGA designs: 00-06 test one interface each, 07 and 09 are the projects
common/      shared Vivado makefile, for designs that build on upstream Verilog libraries
xdc/         board constraints, established by measurement
host/        host-side software: bring-up script, Python package, pytest suite
docs/        toolchain notes, PCIe bring-up, measured board facts
third_party/ external dependencies (submodules)
```

## Requirements

- **Vivado 2025.2.** The build system takes `vivado` from `PATH` — override with
  `make VIVADO=/path/to/vivado`.
- **Linux host** for the PCIe work. The Xilinx XDMA driver in `third_party/` builds
  unpatched on kernel 6.8 — current upstream already carries the guards that older
  advice says you have to add.
- **Python 3** and `pytest` for the host tests. Nothing else; the package under
  `host/alivu13p/` has no dependencies.

## Bitstreams and releases

Bitstreams are on the [releases page](https://github.com/JutsFunFor/alivu13p/releases), not in git. Each release's
notes are made from the files themselves: top module, part, build time and tool version from the bitstream header,
timing from that build's report, and `SHA256SUMS` covers every file. `tools/release.py` refuses to publish a
bitstream that is older than a source file it was built from.

## Constraints are checked, not trusted

A pin constraint is a claim about how the board is wired, and a wrong claim does not fail
the build — it produces a bitstream that implements cleanly, meets timing, and then does
not work. Since this board ships with no documentation, every assignment in `xdc/` is
checked mechanically against the device's own package database:

```bash
python3 xdc/tools/validate_pins.py xdc/
```

It catches pins that do not exist, a pin claimed by two different ports, a bank asked to
be two voltages at once, a mis-paired differential half, and a transceiver lane whose RX
and TX land on different channels. It runs in CI on every change to `xdc/`, and needs no
Vivado installation. See [xdc/README.md](xdc/README.md).

## The PCIe gotcha that catches everyone

The host walks the PCIe bus once, at boot. A card configured over JTAG *afterwards* does
not exist as far as Linux is concerned — nothing is wrong with the design. Either
rescan, or warm-reboot (**not** a power cycle, which wipes the FPGA), or flash the image
to QSPI so the card configures at power-on. See
[docs/pcie-bringup.md](docs/pcie-bringup.md).

## Have one of these cards?

[Send a board report](https://github.com/JutsFunFor/alivu13p/issues/new?template=board-report.yml). Reports from other
boards are the most useful thing you can add: a different flash, a PC slot with all 16 lanes, optical modules, a dead
memory channel. The output of `tools/hw_regress.py` says most of it.

For a question, or to show what your card does, use the [discussions](https://github.com/JutsFunFor/alivu13p/discussions).

## Licence

Apache-2.0 — see [LICENSE](LICENSE). External components keep their own licences and
their headers are left intact; see [THIRD-PARTY.md](THIRD-PARTY.md).
