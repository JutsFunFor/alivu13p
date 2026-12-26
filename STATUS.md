# ALIVU13P interface status

What works on this board, what has been observed, and how to reproduce it.

**Rules for this table.** A row is ✅ only when it was observed on real hardware and the
evidence says how. "It builds" is not verification — that is ⚙️. Anything not yet
established in this repository is ❌ or ❓, even if it is widely assumed to be true.
Anything untestable with the hardware on hand is 🚫, which is a limitation, not a
failure.

| | Meaning |
|---|---|
| ✅ | Verified on hardware, evidence recorded |
| ⚠️ | Works, with a limitation worth knowing about |
| ⚙️ | Builds clean, not yet hardware-verified |
| ❓ | Not yet established here — must be determined before it can be relied on |
| 🚫 | Not testable with available hardware |
| ❌ | Not started |

Toolchain: **Vivado 2025.2**, part `xcvu13p-fhgb2104-2L-e`, host kernel 6.8.0-138 and -163.

Test hardware on hand: a JTAG cable, two passive QSFP28 DAC cables.

Every design can be tested on the card with one command, `tools/hw_regress.py`, which loads it, runs its
test and keeps a record with the bitstream's SHA-256.

Latest: [DDR4 and PCIe validation after warm reboot](docs/validation-2026-09-17.md).

## Interfaces

| Interface | State | Design | Evidence |
|---|---|---|---|
| QSFP28 GTY refclk map (both cages) | ✅ | `designs/03_qsfp_ibert` | 161.13 MHz measured on `MGTREFCLK0` of banks 233 and 229 |
| `MGTREFCLK1`, both banks | ✅ | `designs/03_qsfp_ibert` | measured dead — no oscillator routed. Do not select |
| QSFP28 transceivers, 8 lanes @ 12.89 Gb/s | ✅ | `designs/03_qsfp_ibert` | PRBS-31, 2.6 × 10¹¹ bits a lane, no bit errors, near-end PMA loopback (2026-12-26, `tools/check_ibert.tcl`). This proves transceivers, PLLs and clocks. A cable between the cages is not tested with this design |
| QSFP module control (ResetL/LPMode) | ⚙️ | `designs/03_qsfp_ibert` | driven as real ports — ResetL high, LPMode low |
| Optical / AOC modules | 🚫 | — | only a passive DAC is available. DACs link regardless of ResetL, so the module-control path cannot be proven here |
| System clock 100 MHz (AY23/BA23) | ✅ | `designs/03_qsfp_ibert` | drives the IBERT debug hub; design builds and meets timing |
| PCIe link trains | ✅ | `designs/01_golden_pcie` | **enumerates on this host** as `10ee:903f`, `LnkSta: Speed 8GT/s (ok)` (2026-09-17). BAR sizes as configured: 512 KB register window, 64 KB XDMA config. WNS +0.165 ns, 0 critical warnings |
| PCIe link width | ⚠️ | `designs/01_golden_pcie` | trains at **x8, not x16** — but the limit is the slot, not the card. The upstream PEX 8747 port is itself `LnkCap: Width x8` and reports `x8 (ok)`; the kernel names it explicitly: "limited by 8.0 GT/s PCIe x8 link at 0000:18:10.0". The endpoint advertises x16 |
| PCIe BAR assignment | ✅ | `designs/01_golden_pcie` | Warm reboot fixed allocation: BAR0 `0xb5c00000` (512 KiB), BAR1 `0xb5c80000` (64 KiB); host tests pass. See [validation record](docs/validation-2026-09-17.md) |
| PCIe reference clock | ✅ | `designs/00_clk_probe` | `AK11`/`AK10` (bank 226 MGTREFCLK1) measured at 100.0016 MHz; `AV11`/`AV10` carries the same oscillator (2026-09-17) |
| PCIe PERST | ✅ | `xdc/pcie.xdc` | `AR26` is the device's own `PERSTN0` pin — named by the silicon, not chosen from general-purpose pins. I/O standard still asserted rather than measured; enumeration is its test |
| PCIe lane mapping | ✅ | `designs/01_golden_pcie` | confirmed twice over: the pin table is internally consistent (every lane's RX and TX on one channel, no gaps), and with the lane pins left **unconstrained** the tool independently placed the endpoint on exactly those channels — `X1Y16..X1Y31` at `PCIE40E4_X0Y1` |
| PCIe link LED (`BD20`) | ⚙️ | `designs/01_golden_pcie` | driven from `user_lnk_up`; not yet observed lit |
| Reference-clock probe | ✅ | `designs/00_clk_probe` | 12 candidates measured at once; 4 known-state controls all read as predicted, again on 2026-12-26 with `tools/check_clk_probe.tcl`: 100.0013 MHz on both PCIe references, 161.132 and 161.135 MHz on the cages |
| BRAM over DMA | ✅ | `designs/01_golden_pcie` | 64 KiB random roundtrip, unaligned transfers and address isolation pass (2026-09-17) |
| URAM over DMA | ✅ | `designs/01_golden_pcie` | 64 KiB random roundtrip, unaligned transfers and address isolation pass; synthesis confirms 8 URAM primitives (2026-09-17) |
| DDR4 channels 0-3 calibrate | ✅ | vendor reference bitstream | all 4 MIGs: `CALIBRATION_FAIL.STATUS=FALSE`, stage `NONE`, 15 stages PASS / 12 SKIP, "No errors detected during calibration" (2026-09-17) |
| DDR4 via our own MIG design | ✅ | `designs/02_ddr4_cal` | **all 4 channels calibrate and pass a memory test on this board** (2026-09-17). 15 stages PASS / 12 SKIP per channel, stage `NONE`, no errors. BIST: 8192 writes + 8192 reads per channel, 0 errors, no ECC events. WNS +0.049 ns, WHS +0.010 ns, 0 critical warnings |
| DDR4 read/write data path | ✅ | `designs/02_ddr4_cal` | dense walk (256 KB contiguous) plus sparse walk (1 MB stride across the full 4 GB), address-derived pattern. All four channels `pass=1`, `errors=0`. Verified from a freshly programmed device, so the result is not a stale latch |
| DDR4 pinout, 4 channels | ✅ | `xdc/ddr4_c[0-3].xdc` | 468 pins, now 117 per channel including the data mask. The identical assignment calibrates all 4 channels on this board (2026-09-17) |
| DDR4 channel-to-SLR mapping | ✅ | `designs/02_ddr4_cal` | each channel's I/O **and** all ~49,700 of its controller cells land in the matching SLR, no spillover. `cN` really does mean SLR*n* |
| DDR4 calibration readout | ✅ | Hardware Manager | `get_hw_migs` reports all 4 cores and per-stage status over JTAG, with no `.ltx` required |
| AXI-Lite GPIO / user LEDs | ⚠️ | `designs/01_golden_pcie` | GPIO data readback and walking bits pass from host (2026-09-17); physical LED illumination still needs visual confirmation |
| User interrupts | ✅ | `designs/01_golden_pcie` | Host asserts GPIO channel 2, receives MSI through `/dev/xdma0_events_0`, then deasserts request (2026-09-17) |
| PCIe DMA to DDR4 | ✅ | `designs/04_pcie_ddr4` | All 4 GiB of channel 1 written and read back identical over PCIe, no ECC events (2026-12-26, Gen3 x8 slot). The hang at address 0, open since 2026-11-06, is found and fixed: Vivado gives a crossbar with one target a second, unconnected output, and that one took exactly address 0. An analyser on both sides showed the address going in and never coming out |
| DDR4 ECC | ✅ | `designs/04_pcie_ddr4` | The ECC event that latched on earlier runs was right: a partial write into memory that was never written makes the controller read a word with random check bits. Unaligned buffers in the PC cause such writes too. The host code now sends whole words from an aligned buffer and the test fills the memory first; after that no event in 4 GiB (2026-12-26) |
| PCIe AXI-Stream packets | ✅ | `designs/05_pcie_stream` | H2C into a 64 KiB stream FIFO and back out on C2H, keeping TLAST and TKEEP. Builds clean (WNS +0.185 ns, WHS +0.010 ns). **Passes on hardware 2026-11-07** (Gen3 x8): identity `0x53540101`; `host/test_pcie_stream.py` 64 packets / 11,781,368 bytes, exact lengths and payloads |
| QSFP module I2C | ✅ | `designs/06_board_mgmt` | both cages answer at `0x50` with their cable's identity: QSFP28, 1 m passive copper (2026-12-26). First run found a bug in `host/alivu13p/axilite.py`: one register write reached the card as five |
| QSFP module presence / IntL | ✅ | `designs/06_board_mgmt` | `ModPrsL` low on both cages with cables seated, and the same cages answer on I2C (2026-12-26). Pulling a cable while watching has not been done |
| QSFP ResetL / LPMode defaults | ✅ | `designs/06_board_mgmt` | sideband reads back `0x05` right after configuration: both `ResetL` high, both `LPMode` low (2026-12-26) |
| XVC (JTAG over PCIe) | ⚠️ | `designs/01_golden_pcie` | debug bridge at `0x0004_0000`, the driver's default `xvc_bar_offset`. **Tried on 2026-12-26 and no debug core was found through it**; use a JTAG cable |
| QSPI flash | ✅ | `designs/06_board_mgmt` | JEDEC ID `20 BB 22` read over PCIe through `STARTUPE3`: Micron MT25QU, 2 Gbit (2026-12-26). The first three clocks after configuration are swallowed, so the host sends spare ones before the first command |
| BARs behind a shared PCIe switch | ✅ | `host/pcie_realloc.py` | Behind a PLX PEX 8747 whose firmware-sized window was used up by a Wi-Fi card, the endpoint enumerated with **no BARs**, and no amount of `rescan` fixes that. `pcie_realloc.py` removes the root port's subtree and rescans through the bridge-resize path, then parks any switch BAR the kernel left unassigned but still decoding (it shadowed BAR0: user-BAR reads returned the switch's ID `0x874710b5`). No reboot. `pcie_bringup.sh rescan` now fails when BARs are missing instead of printing OK (2026-11-06) |
| Repeated secondary bus reset | ⚠️ | — | After three `/sys/.../reset` (bus) cycles the link stayed down (x0) with the FPGA still configured. Reprogram over JTAG and rescan to recover; do not use bus reset as a routine DMA-engine reset |
| XDMA driver build on kernel 6.8 | ✅ | `third_party/dma_ip_drivers` | builds clean **unpatched** on 6.8.0-138 (2026-09-17). Current upstream already carries the 6.3/6.4 guards; no patch needed |
| Main board I2C | ❓ | — | genuinely unknown. The assignment in circulation points at cage 1's I2C pins with SCL/SDA swapped; see [docs/board-facts.md](docs/board-facts.md) |
| Board pin assignments | ✅ | `xdc/` | 534 assignments checked against the device package database — existence, role, collisions, bank voltage, differential pairing, transceiver lane consistency. Runs in CI |
| Coyote v2 (static + shell) | ✅ | `designs/07_coyote` | static layer + example-01 shell boot from QSPI flash at power-on; enumerates Gen3 x8 with all three BARs; driver + DMA self-test. Repeated 2026-12-26: about 25 swaps of shell and application over PCIe. In the first of them the loopback that followed did not end within 30 s; it did not happen again |
| Card DDR4 through Coyote, 16 GB | ✅ | `designs/07_coyote` | `ddr_full 6016 4096`: 15.75 GiB (every address the driver hands out) written and read back identical, offload 1.24-1.48 GB/s, sync 1.54-2.00 GB/s (2026-11-30 and 2026-12-26) |
| QSPI flash boot | ✅ | `tools/flash_program.tcl` | MT25QU02G, JEDEC `20 BB 22`; Coyote image written, verified, boots DONE=1 at power-on (2026-11-29) |
| Coyote RDMA / 100G (CMAC) shell | ⚙️ | `designs/07_coyote` | builds to routing; not timing-closed (WNS −0.73 ns mid-route). Vivado 2025.2 segfaults in `opt_design` BUFG optimisation on it |
| 100G Ethernet NIC | ✅ | `designs/09_corundum` | Corundum `1ca0151b` on both cages: timing met, driver loads on kernel 6.8.0-163, PCIe Gen3 x8. In near-end loopback 8.6 million frames of 64 to 9014 bytes arrived on the two ports, none with wrong contents (2026-12-26, `host/test_nic.sh`). Sent 40 Gb/s, received 17 Gb/s with 9014-byte frames on a PC that was busy with other work: a lower bound, not the card's limit. **Not tested:** traffic through a cable |
| Eight 25G or 10G Ethernet ports | ✅ | `designs/12_taxi` | the next Corundum, `cndm` of taxi `cc70b27`: timing met, driver builds unchanged on kernel 6.8.0-163, PCIe Gen3 x8. In near-end loopback 13.0 million frames arrived at 25G and 12.2 million at 10G, 64 and 1514 bytes, none with wrong contents; 0.06 % and 0.56 % were lost (2026-12-27, `host/test_taxi.sh`). One port reaches 4.2 Gb/s, all eight together 4.4: the limit of this small variant with one interrupt, not of the links. **Not tested:** traffic through a cable |

## What is established, and how

### PCIe hard blocks — from the device

Four `PCIE40E4` sites, one per SLR: `X0Y0`=SLR0, `X0Y1`=SLR1, `X0Y2`=SLR2, `X0Y3`=SLR3.
A x16 endpoint consumes four adjacent GTY quads in its own SLR, so the choice of hard
block fixes which quads and therefore which reference clocks are reachable — 8 candidate
pin pairs per block. For `X0Y1` those are banks 224-227:

| Bank | MGTREFCLK0 (P/N) | MGTREFCLK1 (P/N) |
|---|---|---|
| 224 | AW9 / AW8 | AV11 / AV10 |
| 225 | AT11 / AT10 | AP11 / AP10 |
| 226 | AM11 / AM10 | **AK11 / AK10** |
| 227 | AH11 / AH10 | AF11 / AF10 |

Which of the eight the board actually wires is a measurement, not a choice — see below.

### DDR4 — from the board vendor's reference project

| Channel | SLR | Refclk | `reset_n` | `act_n` |
|---|---|---|---|---|
| c0 | SLR0 | AE31 | Y32 | Y31 |
| c1 | SLR1 | AW14 | AL15 | AR13 |
| c2 | SLR2 | J26 | B29 | A28 |
| c3 | SLR3 | G25 | B24 | A22 |

All four are 72-bit: `MT40A512M16JY-083E` for [63:0] plus `MT40A1G8WE-083E` for the
[71:64] ECC lane. Channel numbering is pinned to the SLR, since physical placement is
what matters when floorplanning four controllers across a four-die part.

### QSFP / GTY — measured

The GTY side is settled because the IBERT design both queries the part and runs against
the real clocks:

| Cage | Bank | GT quad | Refclk | Pins |
|---|---|---|---|---|
| `up_qsfp` (far from PCIe fingers) | 233 | QUAD27 | `MGTREFCLK0_233` | D11 / D10 |
| `dn_qsfp` (near PCIe fingers) | 229 | QUAD23 | `MGTREFCLK0_229` | Y11 / Y10 |

System clock: 100 MHz differential, AY23 / BA23, bank 64, `DIFF_SSTL12`.

## What still has to be established

This board ships with no pinout documentation, so every signal below has to be pinned
down before the design that uses it can be trusted. Two methods:

1. **Constrained by the device.** Some assignments are not free choices — a PCIe x16
   endpoint at a given block location can only use the GTY quads wired to it, and the
   refclk must be one of that quad's `MGTREFCLK` pins. Querying the part narrows the
   candidates to a handful, and the link either trains or it does not.
2. **Probed on the board.** For single-ended control signals (PERST, LEDs, I2C, module
   status) the reliable method is to drive each candidate pin from the FPGA and observe
   it, or to read it back — the same technique that established the GTY clock map.

That work is now largely done, and the method is recorded rather than just the answers.
`xdc/tools/dump_package_pins.tcl` exports what the device says about every package pin,
and `xdc/tools/validate_pins.py` checks every assignment against it — which is what
turned the remaining question marks into either facts or explicit unknowns.

What is left is the last category: single-ended signals whose pins are assigned and
device-validated but have never been *watched*. The eight user LEDs and the PCIe link LED
are assigned, in the right bank, at the right voltage — and nobody has yet seen one light
up. `designs/01_golden_pcie` walks a bit across them from the host, which is the test;
it needs a person looking at the card.

The genuinely unknown one is the main board I2C bus. See
[docs/board-facts.md](docs/board-facts.md) for why the assignment in circulation cannot
be right.

## Build status under Vivado 2025.2

| Design | Builds | Notes |
|---|---|---|
| `designs/00_clk_probe` | ✅ | WNS +7.109 ns, WHS +0.002 ns, zero critical warnings |
| `designs/01_golden_pcie` | ✅ | WNS +0.165 ns, WHS +0.010 ns, 0 critical warnings. No block design — every IP is created from the live catalog in `tcl/prj.tcl` |
| `designs/02_ddr4_cal` | ✅ | WNS +0.049 ns, WHS +0.010 ns, 0 critical warnings. Setup margin is thin at 49 ps — worth watching if anything is added |
| `designs/03_qsfp_ibert` | ✅ | `import_ip` + explicit `upgrade_ip`, so it survives IP version changes; writes its own `.ltx` |
| `designs/04_pcie_ddr4` | ✅ | WNS +0.223 ns, WHS +0.010 ns. One MIG plus a x16 endpoint in the same SLR |
| `designs/05_pcie_stream` | ✅ | WNS +0.185 ns, WHS +0.010 ns. No memory in the design at all |
| `designs/06_board_mgmt` | ✅ | WNS +0.207 ns, WHS +0.010 ns. Its timing exceptions are excluded from synthesis: Vivado 2025.2 segfaults applying them there, reproducibly, with the stack inside its own timing engine |
| `designs/07_coyote` | ✅ | static + example-01 shell: WNS +0.006 ns, WHS +0.005 ns. Upstream Coyote `fa58c75` + `patches/`; see its README |

## Toolchain notes

`xilinx.com:ip:axi_interconnect` was **removed** from the Vivado 2025.x IP catalog; its
replacement `smartconnect:1.0` has a different clock/reset pin model. `xdma` moved from
4.1 to 4.2. Designs here resolve IP versions from the live catalog rather than pinning
them — see [docs/toolchain.md](docs/toolchain.md).
