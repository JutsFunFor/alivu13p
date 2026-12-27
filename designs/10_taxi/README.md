# 10: Eight 25G network ports from one card, with the next Corundum

[taxi](https://github.com/fpganinja/taxi) is where the author of Corundum builds its next version. This directory ports
its network card to the ALIVU13P: each lane of both QSFP28 cages becomes a 25 Gb/s Ethernet port of its own, so Linux
sees **eight network cards**. A build with 10 Gb/s ports is there too.

**Tested on the card (2026-12-27):** both builds, on Linux 6.8 over PCIe Gen3 x8, with the transceivers looped back inside
the chip. Every port sent frames of 1,514 and 64 bytes on its own, then all eight at once. The test checks every byte.

| | 8 × 25G | 8 × 10G |
|---|---|---|
| Frames received | 12,951,305 | 12,204,169 |
| **With wrong contents** | **0** | **0** |
| Lost on the way | 0.06 % | 0.56 %, mostly 64-byte frames on one port |
| One port alone, 1,514-byte frames | 4.2 Gb/s | 3.6 Gb/s |
| All eight ports together | 4.4 Gb/s | 4.7 Gb/s |
| Timing, worst slack | +0.094 ns | +0.155 ns |

**The ports link at 25G, but this version does not fill them.** It is upstream's small variant: each port handles one
frame at a time, and all ports share one interrupt, so one processor core does the work. Use [`09_corundum`](../09_corundum)
for speed, and this one for many ports, for reading, and for building on.

**Not tested:** traffic through a cable or an optical module, and USXGMII partners on the 10G ports. The driver prints
`FPGA ID: 0x04b57093`, which is the Alveo U250's; this chip's own number is `04b51093`. Nothing depends on it.

| | [`09_corundum`](../09_corundum) | this design |
|---|---|---|
| Ports | 2 × 100G | 8 × 25G or 8 × 10G |
| Ethernet logic | the chip's 100G block, needs a free licence from AMD | open source, needs no licence |
| Queues for each port | many | one for each direction, for now |
| Largest frame | 9,014 bytes | 1,514 bytes, for now |
| Driver | needed changes for kernel 6.8 | builds as it is |

## What had to change

The port starts from upstream's design for the Alveo U250, which carries the same chip in another package. Upstream is
not copied here: `setup.sh` fetches the exact commit and applies one patch.

| Part | Change |
|---|---|
| `fpga_ALIVU13P/`, `rtl/fpga_alivu13p.sv` | this board's part, pins, LEDs and 161.13 MHz network clock |
| `syn/ALIVU13P/board.xdc`, `rtl/cndm_micro_port.sv` | the card's network cages sit one and two dies away from PCIe. The clock now changes in the die of each cage, and registers carry the frames between dies |
| `rtl/gt_loopback.sv` | upstream sets the transceivers over a serial port, which this card does not have; here JTAG can switch them to loopback, for tests without a cable |
| `src/eth/rtl/us/` | upstream has a register for loopback, but it does not reach the transceivers. Connected here for all 10G and 25G UltraScale variants |
| PCI class | Ethernet controller; upstream's default says memory controller |
| PCIe block | several packets in one clock cycle ("straddling") switched off in `config.tcl`. Vivado 2025.2 turns it on by itself when the block is moved to this card's position; then the first DMA read never ends, and no frame gets through |
| flash | not connected. This design cannot overwrite the image that the card starts from |

## Build

```sh
./setup.sh                                                              # fetch, patch, add the pins
make -C ../../third_party/taxi/src/cndm/board/Alveo/fpga/fpga_ALIVU13P  # Vivado 2025.2
make -C ../../third_party/taxi/src/cndm/modules/cndm                    # driver, for the running kernel
```

## Load and test

```sh
../../host/pcie_bringup.sh detach
vivado -mode batch -source ../../tools/program.tcl -tclargs <target> <fpga.bit>
../../host/pcie_bringup.sh rescan                                       # finds 1234:c001
host/test_taxi.sh <target> <fpga.ltx>                                   # all eight ports, no cable needed
```

The LEDs 0 to 7 show which ports receive a signal.

## Licence

Most of taxi is under [CERN-OHL-S 2.0](https://ohwr.org/cern_ohl_s_v2.txt), and the files for boards are under MIT. If
you pass on a bitstream of this design, you have to offer its complete source as well. For the bitstreams on the
releases page, that is the commit in `setup.sh` plus the patch in `patches/`. For a closed product, ask upstream for a
commercial licence.
