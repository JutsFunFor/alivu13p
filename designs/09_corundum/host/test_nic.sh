#!/bin/bash
# Test the network card on both ports, without a cable: the transceivers send to themselves.
#
#   ./test_nic.sh [seconds for each run, default 5]      after the bitstream is loaded and the bus rescanned
#
# Loads the driver, moves the card's own two interfaces into a separate network namespace, so that nothing else on the
# PC sees them, switches both ports to loopback, sends frames that carry a pattern, and counts wrong ones.
# It touches no other interface, and puts everything back at the end. Needs sudo.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/../../../third_party/corundum
NS=corundum_test
TIME=${1:-5}

slot=$(lspci -D -d 1234:1001 | cut -d' ' -f1 | head -1)
[ -n "$slot" ] || { echo "FAIL: no Corundum card on the PCIe bus"; exit 1; }
dev=/sys/bus/pci/devices/$slot
echo "LINK $(cat "$dev/current_link_speed") x$(cat "$dev/current_link_width")"

make -s -C "$SRC/modules/mqnic" >/dev/null
make -s -C "$SRC/utils" >/dev/null
cc -O3 -march=native -pthread -o "$HERE/frames" "$HERE/frames.c"
sudo modprobe i2c-algo-bit                       # the driver needs it
[ -d /sys/module/mqnic ] || sudo insmod "$SRC/modules/mqnic/mqnic.ko"

# the names of this card's interfaces, from the card's own directory
ports=()
for _ in $(seq 20); do
    mapfile -t ports < <(ls "$dev/net" 2>/dev/null || true)
    [ ${#ports[@]} -eq 2 ] && break
    sleep 0.5
done
[ ${#ports[@]} -eq 2 ] || { echo "FAIL: the driver made ${#ports[@]} interfaces instead of 2"; exit 1; }

xcvr() { sudo "$SRC/utils/mqnic-xcvr" -d /dev/mqnic0 -m 255 -l "$1" -t >/dev/null; }
in_ns() { sudo ip netns exec "$NS" "$@"; }
back() {                                        # loopback off; interfaces return when the namespace goes
    xcvr 0 || true
    sudo ip netns del "$NS" 2>/dev/null || true
}
sudo ip netns add "$NS"
trap back EXIT
for p in "${ports[@]}"; do
    sudo ip link set "$p" netns "$NS"
    in_ns ip link set "$p" mtu 9000 up
    echo "PORT $p: $(in_ns ethtool -m "$p" 2>/dev/null | grep -E 'Identifier|Vendor name|Vendor PN' | sed 's/.*: *//' | paste -sd' ' || true)"
done
xcvr 2                                          # 2: near-end, behind the transmitter's serialiser
sleep 2

bad=0
for p in "${ports[@]}"; do
    if ! in_ns ip link show "$p" | grep LOWER_UP >/dev/null; then
        echo "FAIL: $p has no link in loopback"
        bad=1
        continue
    fi
    for size in 9014 1514 64; do
        in_ns "$HERE/frames" "$p" "$p" "$TIME" "$size" 4 | sed "s/^/RESULT $p: /" || bad=1
    done
done
if [ $bad = 0 ]; then echo "PASS: both ports, every frame that arrived was right"; else echo "FAIL"; exit 1; fi
