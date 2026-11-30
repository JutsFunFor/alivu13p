# 07 — Coyote v2 on the ALIVU13P

[Coyote](https://github.com/fpgasystems/Coyote) (ETH Zürich's FPGA OS layer: XDMA static
layer, reconfigurable shell, Linux driver, C++ host library), ported to this board. The
ALIVU13P carries the same die as the Alveo U250 (`xcvu13p` vs `xcu250`), so the port is a new
device target (`FDEV_NAME=alivu13p`) with this board's PCIe, clock, DDR4 and QSFP pins.

What runs on the card today, from QSPI flash at every power-on:

| | |
|---|---|
| Static layer | XDMA Gen3 x8 (slot-limited; the endpoint is x16), `PCIE40E4_X0Y1`, BAR0 1 MB / BAR2 64 KB / BAR4 256 MB |
| Shell | example 01 (`perf_local` loopback), host streams + card memory, 1 vFPGA |
| Card memory | all four 72-bit DDR4 channels (4 × 4 GB), striped in 1 KiB fragments |
| Timing | WNS +0.006 ns, WHS +0.005 ns (static + shell, Vivado 2025.2) |

## Files

| Path | What |
|---|---|
| `setup.sh` | clones upstream Coyote at `fa58c75`, applies the patch, generates the board constraints |
| `patches/coyote-fa58c75-alivu13p.patch` | device target, constraints hooks, driver changes (below) |
| `gen_constraints.py` | writes `hw/constraints/alivu13p/` from this repo's `xdc/` |
| `host/boot/` | `alivu13p-coyote.service` + `boot.sh`: driver load and a DMA self-test at every boot |
| `host/ddr_full/` | full card-memory test: writes, reads back and checks every address |

## Build

```sh
designs/07_coyote/setup.sh                       # -> third_party/Coyote, branch alivu13p
mkdir build && cd build
cmake ../third_party/Coyote/examples/01_hello_world/hw -DFDEV_NAME=alivu13p \
      -DBUILD_STATIC=1 -DBUILD_SHELL=0 -DEN_XTERM=0 -DCOMP_CORES=12
make project && make bitgen
```

Flash it (the card then configures itself at power-on, so firmware sizes the 256 MB BAR):

```sh
vivado -nojournal -nolog -mode batch -source tools/flash_program.tcl \
       -tclargs <jtag-target> bitstreams/cyt_top.bit boot
```

Driver and boot service (built for all 16 GB of card memory):

```sh
sudo designs/07_coyote/host/boot/install.sh third_party/Coyote <examples/01_hello_world/sw build>/test
```

## Verified on hardware (2026-11-30)

| Test | Result |
|---|---|
| Cold boot from flash | enumerates `10ee:903f`, Gen3 x8, all three BARs assigned; boot service self-test PASS |
| Warm reboot | same |
| Host stream through the vFPGA (1 MiB) | 3.7–4.2 GB/s |
| Card DDR4 through the vFPGA (1 MiB) | 3.0 GB/s |
| `ddr_full 6016 4096` | **PASS: 15.75 GiB written and read back identical** — every card address the driver hands out (4 GiB of 4 KiB pages + 11.75 GiB of 2 MiB pages; the first 256 MiB is Coyote's own). Offload 1.48 GB/s, sync 2.00 GB/s |
| `ddr_full` (default, 12 GiB) | PASS twice back to back (card memory is freed correctly between runs) |

Run the memory test with hugepages reserved:

```sh
echo 7000 | sudo tee /proc/sys/vm/nr_hugepages
build/ddr_full 6016 4096        # huge pages, MiB of regular pages
```

## Driver changes against upstream (in the patch)

- **16 GB of card memory.** Upstream hands out card memory only up to 8.25 GB
  (`N_LARGE_CHUNKS` = 2^20 chunks of 4 KiB). It is now a build option (`make N_LARGE_CHUNKS=3080192`
  for 16 GB), and the chunk address is computed in 64 bits: `uint32_t id << 12` wrapped at
  4 GiB past 2^20 chunks, so huge pages 4 GiB apart shared card memory (found by `ddr_full`:
  data at offset *h* came back as the data of *h* + 4 / + 8 GiB) and frees hit the wrong chunks.
- **Offload / sync from inside a buffer.** The driver looked a range up in the hash bucket of
  its first page only, so an offload starting inside a mapped buffer matched nothing and looped
  in the kernel forever (soft lockup; it also starved the network daemons for minutes). It now
  scans the table and returns `-EINVAL` for a page in no mapped buffer.

## Things to know

- Coyote refuses one sync/offload over 128 MiB, and migrates whole buffers: keep buffers at
  most 128 MiB and move each with one call from its first byte. The calls block until the DMA
  completes; `checkCompleted()` does not count them.
- The boot self-test runs as root and leaves Coyote's named semaphore
  (`/dev/shm/sem.mutex_dev_0_vfpa_0`) root-only; `boot.sh` opens it up, otherwise every
  unprivileged app fails with boost::interprocess "Permission denied".
- BARs: the 256 MB BAR4 does not fit the 72 MB window firmware gives this slot's root port
  unless the card is configured when firmware enumerates (flash, or a warm reboot after JTAG).
  `host/pcie_rootport_realloc.sh` re-sizes it without a reboot, but drops every device behind
  the root port (here the PC's NICs) for ~15 s.
- One network port per shell (`EN_NET_0` xor `EN_NET_1`). A shell with RDMA on cage 0 builds
  but has not met timing yet (best: WNS −0.73 ns mid-route), and Vivado 2025.2 segfaults in
  `opt_design`'s BUFG optimisation on it every time (`HDLHNet::getSigType`); running
  `opt_design` with explicit phases and no `-bufg_opt` avoids that. Not part of this release.
