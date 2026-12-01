// Runtime reconfiguration of the ALIVU13P Coyote card, over PCIe (no JTAG, no reboot, no driver reload).
//
//   rcnfg shell <shell_top.bin>        whole shell (dynamic layer + vFPGAs); needs a shell linked to the static
//                                      checkpoint that is on the card (the flashed image)
//   rcnfg app <vfpga_cX_Y.bin> [vfid]  one vFPGA region of a partial-reconfiguration shell (EN_PR=1)
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <string>

#include <coyote/cRcnfg.hpp>

int main(int argc, char **argv) {
    if (argc < 3) { fprintf(stderr, "usage: rcnfg shell <shell_top.bin> | rcnfg app <vfpga.bin> [vfid]\n"); return 2; }
    std::string what = argv[1], path = argv[2];
    try {
        coyote::cRcnfg r(0);
        auto t0 = std::chrono::steady_clock::now();
        if (what == "shell") r.reconfigureShell(path);
        else if (what == "app") r.reconfigureApp(path, argc > 3 ? atoi(argv[3]) : 0);
        else { fprintf(stderr, "unknown target %s\n", what.c_str()); return 2; }
        double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count();
        printf("rcnfg %s %s: done in %.0f ms\n", what.c_str(), path.c_str(), ms);
    } catch (const std::exception &e) {
        fprintf(stderr, "rcnfg %s %s: FAILED: %s\n", what.c_str(), path.c_str(), e.what());
        return 1;
    }
    return 0;
}
