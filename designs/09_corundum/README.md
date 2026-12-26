# 09: Corundum, an open-source 100G network card

[Corundum](https://github.com/corundum/corundum) turns an FPGA into a real network card: many hardware queues, its own
DMA engine, precise time stamps, and a Linux driver. This directory ports it to the ALIVU13P with both QSFP28 cages at
100 Gb/s.

**On the card (2026-12-26):** Linux 6.8 drives both ports. With the transceivers looped back inside the chip, 8.6 million
frames of 64 to 9014 bytes arrived, and none had wrong contents. One port sent 40 Gb/s and received 17 Gb/s, on a PC that
was busy with other work and in a slot with 8 of the 16 lanes; that is a lower bound. All test frames land in one receive
queue, so one CPU core had to take them all. Traffic through a cable has not been tested.

## What had to change

The port starts from upstream's design for the Alveo U200/U250. Upstream is not copied here: `setup.sh` fetches the exact
commit and applies one patch.

| Part | Change |
|---|---|
| `fpga_ALIVU13P/`, `rtl/fpga_alivu13p.v` | this board's part, pins, clocks and LEDs, taken from the checked files in `xdc/` |
| `placement_alivu13p.xdc` | each 100G MAC and its time-stamp logic stay in the die of their cage; without this, timing fails by 0.17 ns |
| `modules/mqnic` | the driver knows the board, and builds on kernel 6.8 (upstream stops at an older kernel interface) |
| `utils/mqnic-xcvr` | new option `-l`: the transceivers send to themselves, for tests without a cable |

## Build

```sh
./setup.sh                                                                       # fetch, patch, add the pins
make -C ../../third_party/corundum/fpga/mqnic/Alveo/fpga_100g/fpga_ALIVU13P      # Vivado 2025.2 with the free CMAC licence
make -C ../../third_party/corundum/modules/mqnic                                 # driver, for the running kernel
make -C ../../third_party/corundum/utils                                         # tools
```

The 100G MAC is a hard block of the chip. Its licence is free, but you have to request it from AMD once.

## Load

```sh
../../host/pcie_bringup.sh detach
vivado -mode batch -source ../../tools/program.tcl -tclargs <target> <fpga.bit>
../../host/pcie_bringup.sh rescan                                                # finds 1234:1001
sudo modprobe i2c-algo-bit                                                       # the driver needs it
sudo insmod ../../third_party/corundum/modules/mqnic/mqnic.ko                    # two new network interfaces
sudo ../../third_party/corundum/utils/mqnic-dump -d /dev/mqnic0                  # the card's own registers
```

`host/test_nic.sh` tests both ports without a cable. It moves the card's two interfaces into a network namespace of their
own for that, and brings them back. `host/frames.c`, which it uses, sends frames that carry a pattern and checks every byte.

**Never run `mqnic-fw` on this card without a copy of the flash.** It can overwrite the image that the card starts from.
