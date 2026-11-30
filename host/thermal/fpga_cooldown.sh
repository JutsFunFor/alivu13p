#!/bin/bash
# Called by tools/thermal_watch.tcl when the die passes 90 C: take the load off the FPGA.
# Unloads the drivers and removes the PCIe endpoint first -- deconfiguring a device the
# kernel still has mapped ends in a machine check, not a clean error -- then loads the
# smallest design in the repository (05_pcie_stream: a PCIe endpoint and one FIFO).
set -u
REPO=$(cd "$(dirname "$0")/../.." && pwd)
TARGET=${ALIVU13P_JTAG:?set ALIVU13P_JTAG to the JTAG target}
LOWPOWER=${ALIVU13P_LOWPOWER_BIT:-$REPO/designs/05_pcie_stream/output_pcie_stream/pcie_stream.bit}
for m in coyote_driver xdma; do
    grep -q "^$m " /proc/modules && sudo -n rmmod "$m" && echo "unloaded $m"
done
for d in $(lspci -D -d 10ee: | cut -d' ' -f1); do
    echo 1 | sudo -n tee "/sys/bus/pci/devices/$d/remove" >/dev/null && echo "removed $d"
done
vivado -nojournal -nolog -mode batch -source "$REPO/tools/program.tcl" -tclargs "$TARGET" "$LOWPOWER" 2>&1 \
    | grep -E "PROGRAMMED OK|DONE =|ERROR" || true
echo "low-power design loaded; rescan PCIe and reload the driver once the card has cooled"
