// Write, then read back, all of the ALIVU13P's card memory through Coyote, and check every word.
//
// Coyote's driver gives card memory out in two regions (driver/src/vfpga/vfpga_hw.c):
//   4 KiB pages  from MEM_START = 256 MiB, N_SMALL_CHUNKS x 4 KiB = 4 GiB
//   2 MiB pages  from MEM_START + 4 GiB,   N_LARGE_CHUNKS x 4 KiB
// Upstream N_LARGE_CHUNKS stops the huge-page region at 4 GiB (card address 8.25 GiB); the
// driver for this board is built with N_LARGE_CHUNKS=3080192, so the region holds exactly
// (16 - 4.25) GiB = 6016 pages and allocating all of them reaches the last card address. The shell stripes every page over
// the four DDR4 channels in 1 KiB fragments, so each channel is covered to its top too.
//
// Each buffer is filled with a pattern derived from its card offset, offloaded to the card
// (LOCAL_OFFLOAD), the host copy is cleared, then synced back (LOCAL_SYNC) and compared.
// A swapped or stuck address line on any channel makes two offsets alias and fails here.
//
//   ddr_full [huge_pages=6016] [reg_mib=256]      needs >= huge_pages free 2 MiB hugepages
#include <coyote/cThread.hpp>

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <unistd.h>
#include <vector>

static inline uint64_t pattern(uint64_t word_index, uint64_t seed) {
    uint64_t x = word_index * 0x9E3779B97F4A7C15ull ^ seed;   // splitmix64 finaliser
    x ^= x >> 30; x *= 0xBF58476D1CE4E5B9ull;
    x ^= x >> 27; x *= 0x94D049BB133111EBull;
    return x ^ (x >> 31);
}

struct Buf { uint64_t *p; uint64_t len; uint64_t first_word; };

// Coyote refuses a single sync/offload over 128 MiB (MAX_TRANSFER_SIZE), and the driver migrates
// whole buffers, finding them by their first page: so every buffer is at most 128 MiB and is
// moved by one call starting at its first byte. (Splitting a larger buffer into pieces made the
// upstream driver spin forever in the kernel on the second piece, 2026-11-30.)
static const uint64_t kBufMax = 128ull << 20;
// Each call returns once the driver has seen the DMA complete (IOCTL_OFFLOAD_REQ / IOCTL_SYNC_REQ wait for the
// interrupt), so no completion polling: checkCompleted() does not count these operations (polling it spun forever).
static void invoke_all(coyote::cThread &t, coyote::CoyoteOper op, const std::vector<Buf> &bufs) {
    for (auto &b : bufs) t.invoke(op, coyote::syncSg{b.p, b.len});
}

int main(int argc, char **argv) {
    setvbuf(stdout, nullptr, _IOLBF, 0);   // progress lines reach a log file as they happen
    const uint64_t huge_pages = argc > 1 ? strtoull(argv[1], nullptr, 0) : 6016;
    const uint64_t reg_mib    = argc > 2 ? strtoull(argv[2], nullptr, 0) : 256;
    const uint64_t seed       = 0xA11F13Bull ^ (uint64_t) time(nullptr);

    coyote::cThread t(0, getpid());
    std::vector<Buf> bufs;
    uint64_t words = 0;

    // Regular pages first: they land in the low region, 256 MiB upwards.
    for (uint64_t left = reg_mib << 20; left; ) {
        uint64_t len = left < kBufMax ? left : kBufMax;
        void *p = t.getMem({coyote::CoyoteAllocType::REG, len});
        if (!p) { fprintf(stderr, "FAIL: regular allocation of %llu bytes\n", (unsigned long long) len); return 2; }
        bufs.push_back({(uint64_t *) p, len, words});
        words += len / 8;
        left -= len;
    }
    // Huge pages: the whole 2 MiB region, in 128 MiB buffers (64 huge pages each).
    for (uint64_t left = huge_pages * (2ull << 20); left; ) {
        uint64_t len = left < kBufMax ? left : kBufMax;
        void *p = t.getMem({coyote::CoyoteAllocType::HPF, len});
        if (!p) { fprintf(stderr, "FAIL: hugepage allocation of %llu bytes\n", (unsigned long long) len); return 2; }
        bufs.push_back({(uint64_t *) p, len, words});
        words += len / 8;
        left -= len;
    }
    const double gib = words * 8.0 / (1ull << 30);
    printf("buffers: %zu, %.3f GiB (%llu huge pages + %llu MiB regular)\n", bufs.size(), gib,
           (unsigned long long) huge_pages, (unsigned long long) reg_mib);

    for (auto &b : bufs)
        for (uint64_t i = 0; i < b.len / 8; i++) b.p[i] = pattern(b.first_word + i, seed);

    auto t0 = std::chrono::steady_clock::now();
    invoke_all(t, coyote::CoyoteOper::LOCAL_OFFLOAD, bufs);
    auto t1 = std::chrono::steady_clock::now();

    for (auto &b : bufs) memset(b.p, 0, b.len);

    auto t2 = std::chrono::steady_clock::now();
    invoke_all(t, coyote::CoyoteOper::LOCAL_SYNC, bufs);
    auto t3 = std::chrono::steady_clock::now();

    uint64_t bad = 0, first_bad = ~0ull;
    for (auto &b : bufs)
        for (uint64_t i = 0; i < b.len / 8; i++)
            if (b.p[i] != pattern(b.first_word + i, seed)) {
                if (first_bad == ~0ull) first_bad = b.first_word + i;
                bad++;
            }

    // Where did a wrong word come from? For a sample of bad words, look for the value at word offsets +-2^k
    // (k = 10..31: 8 KiB .. 16 GiB): a hit means card address bits alias (a missing / stuck address line).
    if (bad) {
        uint64_t shown = 0, step = bad / 16 + 1, seen = 0;
        for (auto &b : bufs)
            for (uint64_t i = 0; i < b.len / 8 && shown < 16; i++) {
                uint64_t w = b.first_word + i, v = b.p[i];
                if (v == pattern(w, seed) || seen++ % step) continue;
                long long hit = 0;
                for (int k = 10; k <= 31 && !hit; k++)
                    for (int sgn = -1; sgn <= 1 && !hit; sgn += 2) {
                        long long d = sgn * (1ll << k);
                        if ((long long) w + d >= 0 && v == pattern(w + d, seed)) hit = d;
                    }
                printf("  bad word at test byte %llu (card ~%.3f GiB): %s\n", (unsigned long long) w * 8,
                       (w * 8 + (256ull << 20)) / 1073741824.0 + (w * 8 >= (reg_mib << 20) ? 4.0 - reg_mib / 1024.0 : 0.0),
                       v == 0 ? "zero (never written back)" : hit ? ("data of word offset " + std::to_string(hit) + " words (" +
                       std::to_string(hit * 8.0 / 1073741824.0) + " GiB)").c_str() : "no match within +-16 GiB");
                shown++;
            }
    }

    auto s = [](auto a, auto b) { return std::chrono::duration<double>(b - a).count(); };
    printf("offload %.3f GiB in %.2f s (%.2f GB/s), sync in %.2f s (%.2f GB/s)\n", gib,
           s(t0, t1), words * 8 / s(t0, t1) / 1e9, s(t2, t3), words * 8 / s(t2, t3) / 1e9);
    for (auto &b : bufs) t.freeMem(b.p);
    if (bad) {
        printf("FAIL: %llu of %llu words differ; first at byte %llu of the test range\n",
               (unsigned long long) bad, (unsigned long long) words, (unsigned long long) first_bad * 8);
        return 1;
    }
    printf("PASS: %llu words (%.3f GiB) written to card memory and read back identical\n",
           (unsigned long long) words, gib);
    return 0;
}
