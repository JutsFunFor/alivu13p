#!/bin/bash
# Test all eight ports of the network card, without a cable: the transceivers send to themselves.
#
#   ./test_taxi.sh <jtag target> <fpga.ltx> [seconds for each run, default 3]
#
# Run it after the bitstream is loaded and the bus rescanned. Loads the driver, moves the card's own eight interfaces
# into a separate network namespace, so that nothing else on the PC sees them, switches the transceivers to loopback
# over JTAG, sends frames that carry a pattern, and counts wrong ones.
# It touches no other interface, and puts everything back at the end. Needs sudo, and vivado in PATH.
set -euo pipefail
[ $# -ge 2 ] || { echo "usage: $0 <jtag target> <fpga.ltx> [seconds]"; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
DRIVER=$HERE/../../../third_party/taxi/src/cndm/modules/cndm
TARGET=$1 PROBES=$(realpath "$2") TIME=${3:-3}
NS=taxi_test

slot=$(lspci -D -d 1234:c001 | cut -d' ' -f1 | head -1)
[ -n "$slot" ] || { echo "FAIL: no card with the taxi design on the PCIe bus"; exit 1; }
dev=/sys/bus/pci/devices/$slot
echo "LINK $(cat "$dev/current_link_speed") x$(cat "$dev/current_link_width")"

make -s -C "$DRIVER" >/dev/null
cc -O3 -march=native -pthread -o "$HERE/frames" "$HERE/../../09_corundum/host/frames.c"
[ -d /sys/module/cndm ] || sudo insmod "$DRIVER/cndm.ko"

# the names of this card's interfaces, from the card's own directory
ports=()
for _ in $(seq 20); do
    sudo udevadm settle                         # new interfaces get their final names
    mapfile -t ports < <(ls "$dev/net" 2>/dev/null || true)
    [ ${#ports[@]} -eq 8 ] && break
    sleep 0.5
done
[ ${#ports[@]} -eq 8 ] || { echo "FAIL: the driver made ${#ports[@]} interfaces instead of 8"; exit 1; }

loopback() { vivado -nojournal -nolog -notrace -mode batch -source "$HERE/loopback.tcl" -tclargs "$TARGET" "$PROBES" "$1" | grep -E "^LINK|^ERROR"; }
in_ns() { sudo ip netns exec "$NS" "$@"; }
back() {                                        # loopback off; interfaces return when the namespace goes
    loopback 0 >/dev/null || true
    sudo ip netns del "$NS" 2>/dev/null || true
}
sudo ip netns add "$NS"
trap back EXIT
for p in "${ports[@]}"; do
    sudo ip link set "$p" netns "$NS"
    in_ns ip link set "$p" up
done
loopback 2

bad=0
for p in "${ports[@]}"; do
    for size in 1514 64; do
        in_ns "$HERE/frames" "$p" "$p" "$TIME" "$size" 1 | sed "s/^/RESULT $p: /" || bad=1
    done
done
echo "all eight ports at once:"
jobs=()
for p in "${ports[@]}"; do
    (in_ns "$HERE/frames" "$p" "$p" "$TIME" 1514 1 | sed "s/^/RESULT $p: /") &
    jobs+=($!)
done
for j in "${jobs[@]}"; do wait "$j" || bad=1; done
if [ $bad = 0 ]; then echo "PASS: eight ports, every frame that arrived was right"; else echo "FAIL"; exit 1; fi
