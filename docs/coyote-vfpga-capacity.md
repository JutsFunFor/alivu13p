# Coyote on the ALIVU13P: user-logic capacity and the numbers for an order-book engine

Measured 2026-11-30 on the routed checkpoint of the image in flash (static layer + example-01 shell,
`designs/07_coyote`), with Vivado 2025.2, and on one busy hour of recorded Binance USD-M depth
(2026-11-30 14:00-15:00 UTC). All user logic for this board is written in SystemVerilog.

## 1. Where user logic can go

The build has partial reconfiguration off (`EN_PR=0`), so there is no separate vFPGA box: user logic
(`inst_user_wrapper_0`) shares `pblock_inst_shell` with Coyote's shell logic. The static layer (XDMA,
`PCIE40E4_X0Y1`) owns clock regions X5-X7 / Y4-Y7, all in SLR1.

| SLR | Slices in shell pblock (8 LUT, 16 FF each) | used | BRAM36 | URAM288 | DSP48E2 | what lives there |
|---|---|---|---|---|---|---|
| SLR0 | 49,140 (393 k LUT) | 6,056 (12 %) | 624 (77 used) | 288 (0) | 2,784 (6) | DDR4 c0 controller |
| SLR1 | 33,840 (271 k LUT) | **29,912 (88 %)** | 480 (156) | 192 (0) | 1,920 (0) | static (XDMA) in its own pblock beside it, Coyote's dynamic region, DDR4 c1 |
| SLR2 | 49,080 (393 k LUT) | 5,237 (11 %) | 624 (39) | 288 (0) | 2,784 (3) | DDR4 c2 |
| SLR3 | 54,000 (432 k LUT) | 3,712 (7 %) | 672 (25) | 320 (0) | 3,072 (3) | DDR4 c3 |
| **total** | 186,060 | 44,917 | 2,400 (311.5 used) | **1,088 (all free)** | 10,560 (12) | |

Free for user logic, the whole pblock: about **1.30 M LUTs, 2.66 M FFs, 2,088 BRAM36 (9.4 MB),
1,088 URAM (39 MB), 10,548 DSPs**. In practice: **SLR1 is full** (88 % of its slices touched, the
dynamic region's 211 k primitives sit there). New logic belongs in SLR0 / SLR2 / SLR3, which are
~90 % empty, with register stages on every SLR crossing (Laguna sites: 2,400 / 4,800 / 6,240 / 3,840
in the pblock per SLR).

Device totals for reference: 1.728 M LUT, 2,688 BRAM36, 1,280 URAM, 12,288 DSP; four SLRs.

## 2. The interface user logic gets

From the build's `lynx_pkg.sv` and timing report:

| | |
|---|---|
| Clock | `aclk` **250 MHz** (4.000 ns), the only user clock (`EN_UCLK=0`; a separate user clock needs `EN_UCLK=1` and a shell rebuild) |
| Host stream | 1 × AXI4-Stream in + out (`N_STRM_AXI=1`), **512 bit** (16 GB/s at 250 MHz inside; PCIe Gen3 x8 delivers 3.7-4.2 GB/s through the vFPGA, 5.0 GB/s raw each way full duplex) |
| Card memory stream | 1 × in + out (`N_CARD_AXI=1`), 512 bit, striped over the 4 DDR4 channels (1 KiB fragments); measured 3.0 GB/s through the example loopback, offload 1.5-1.7 GB/s / sync 2.0-2.1 GB/s for 16 GB |
| Control | AXI4-Lite, 64-bit registers (`setCSR` / `getCSR` from the host); AVX and write-back enabled |
| Requests | `sq_rd` / `sq_wr` for the vFPGA to start its own DMA; length field 28 bits |
| Card memory | 16 GB; the first 256 MiB is Coyote's; buffers ≤ 128 MiB per offload/sync |
| Timing headroom at the boundary | worst user-wrapper path +0.128 ns at 250 MHz: Coyote's own AXI-S register slice on the host link, 95 % routing (it sits in congested SLR1). Design rule: register user inputs/outputs immediately and move the work out of SLR1 |

Each change to user logic today means a shell build (link against the locked static checkpoint,
several hours: the RDMA shell took 3.5 h from link to the end of placement) plus JTAG + warm reboot or a flash write. Turning on
`EN_PR=1` with a vFPGA pblock in SLR2+SLR3 (103 k slices, 1,296 BRAM36, 608 URAM, 5,856 DSP) would
make app-only builds and loading without a reboot possible; that is a one-time shell rebuild and is
not done yet.

## 3. The workload: Binance USD-M diff depth (one hour, 2026-11-30 14-15 UTC)

| | |
|---|---|
| Symbols | 142 |
| Rows (price-level updates) | 121.1 M in the hour (≈ 2.5-3 B per day) |
| Messages | 9.24 M; levels per message mean 13.1, p99 161, max 3,340 |
| Rate (receive time) | per second mean 33.7 k, p99 84 k, max 130 k rows; per ms max 3,344 rows |
| Busiest symbols | EVAAUSDT 18.5 M rows / 82.7 k distinct levels, BTCUSDT 14.3 M / 80.7 k, ETHUSDT 11.1 M / 36 k |
| Distinct price levels touched | 588 k summed over symbols (median 1,143 per symbol, p90 9,033, max 82,671) |
| Price as integer ticks | largest 1.0 × 10^7 ticks (24 bits); use 32-bit tick prices per symbol |
| Quantity | 1e-4 .. 6.5e8 → 43 bits in units of 1e-4; use 48-bit integer lots per symbol |
| Distance of updates from the mid | ≤ 64 ticks 53.5 %, ≤ 256 76.2 %, ≤ 1,024 89.5 %, ≤ 4,096 94.6 %, ≤ 16,384 97.8 %, ≤ 65,536 99.0 % |

Other books, for later: Bybit `by_l2` is 50 levels per side for 128 symbols (bounded, trivially on
chip); Binance spot depth covers 10 symbols.

## 4. What the numbers imply for the design

- **Throughput target: one level update per clock.** At 250 MHz that is 250 M updates/s, twice what
  PCIe can feed (≈ 125 M/s with 32-byte records, ≈ 250 M/s with 16-byte records): a day of USD-M
  depth (~2.7 B rows) streams in ~10-20 s, so the host link, not the logic, sets the pace. The
  pipeline must accept a new update every cycle, including back-to-back updates to the same price
  level (read-modify-write forwarding).
- **Record format** (host packs from Parquet, little-endian, 2-4 records per 512-bit beat): symbol id
  (8 bit), side (1), flags (start/end of message, snapshot, clear), price in ticks (32), quantity in
  lots (48), update id / sequence (64), exchange time (64). Exactly what the CPU replay uses, so the
  outputs can be compared row for row.
- **Book storage, two tiers.** URAM is 72 bits × 4 K per block, a natural fit for a 72-bit level entry
  (48-bit quantity + flags; the price is the index):
  - on chip, a direct-indexed window around the mid per symbol-side: ±1,024 ticks covers 89.5 % of
    updates and needs 142 × 2 × 2,048 entries = 142 URAMs (13 % of the free ones); ±4,096 ticks covers
    94.6 % with 568 URAMs (52 %). The window recentres when the mid drifts.
  - the rest in card DDR4 (16 GB): a direct-indexed ladder per symbol, or a hash keyed by price, for
    the 5-10 % of updates far from the mid (≤ 6 M/s at today's peak rates).
- **Best bid / ask and top-N** without scanning: a hierarchical occupancy bitmap per symbol-side
  (e.g. 64 × 64 bits for a 4,096-tick window) and leading-one detectors give the next level after a
  delete in 2-3 cycles; top-N features read N entries from the window.
- **Features out**: per message (not per row: 9.2 M/h), e.g. best bid/ask, sizes, N-level depth and
  imbalance, microprice, as 64-byte records on the C2H stream.
- **Placement**: input FIFO and parser next to the host link in SLR1 (small), book engines in SLR2 /
  SLR3 (or SLR0), symbols partitioned across them if one engine is not enough; every SLR crossing
  registered.
- **Verification before any build**: SystemVerilog testbench (Verilator or xsim) fed from the same
  Parquet hour, compared row for row against the CPU book replay; only then a shell build.
