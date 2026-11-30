#!/bin/sh
# Re-size a root port's memory windows from scratch, then rescan, so an FPGA endpoint gets
# all of its BARs without a reboot.
#
#   sudo setsid host/pcie_rootport_realloc.sh [root-port-bdf] > realloc.log 2>&1 < /dev/null &
#
# Why: firmware sizes the root port's 64-bit prefetchable window at boot for whatever was
# enumerated then. On the X299 SAGE II the FPGA's root port (0000:16:00.0) feeds a PLX
# PEX 8747 shared with the Wi-Fi card and the ConnectX-3, and its window came up at 72 MB:
# enough for the NIC, not for Coyote's 256 MB BAR4. host/pcie_realloc.py only re-sizes
# the windows *below* the root port, so the 256 MB BAR stays unassigned -- and on a forced
# run the NIC can lose its BAR2 too ("mlx4_core: Missing UAR, aborting").
#
# This removes the subtree, disables the root port's own windows in config space, removes
# the port and rescans: Linux then sizes every window below the root bus anew from the
# host bridge aperture (64 GB of prefetchable space above 4 GB on this board). Proven
# 2026-11-29: root port window 72 MB -> 512 MB, Coyote BAR0/2/4 assigned, NIC back.
#
# Everything behind the root port drops out for ~15 s (here: Wi-Fi and the ConnectX-3, the
# PC's network links), hence setsid and a log file. Unload the FPGA's driver first.
set -u
RP=${1:-}
if [ -z "$RP" ]; then
    for d in /sys/bus/pci/devices/*; do
        [ "$(cat "$d/vendor")" = 0x10ee ] || continue
        case "$(cat "$d/class")" in 0x0604*) continue ;; esac
        # sysfs path: /sys/devices/pci0000:16/0000:16:00.0/.../<fpga>; the first BDF is the root port
        RP=$(readlink -f "$d" | tr / '\n' | grep -m1 -E '^[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-7]$')
    done
fi
[ -n "$RP" ] || { echo "no FPGA endpoint enumerated; pass the root port BDF (here 0000:16:00.0)"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 2; }
date; echo "root port $RP"
lsmod | grep -qE '^(coyote_driver|xdma) ' && { echo "unload coyote_driver / xdma first"; exit 2; }

# Order matters (2026-11-29: getting it wrong cost the network and a hung reboot). First
# remove everything *below* the root port, so every driver unbinds while its device is
# still reachable; only then close the root port's windows (memory base > limit disables
# a window; prefetchable upper 32 bits likewise), and only then remove the port itself.
for c in "/sys/bus/pci/devices/$RP"/0000:*; do
    [ -e "$c/remove" ] && echo 1 > "$c/remove"
done
sleep 3
if ls -d "/sys/bus/pci/devices/$RP"/0000:* >/dev/null 2>&1; then
    echo "devices below $RP did not go away; not touching the root port"; exit 1
fi
setpci -s "$RP" 20.w=fff0 22.w=0000 24.w=fff1 26.w=0001 28.l=ffffffff 2c.l=00000000
echo 1 > "/sys/bus/pci/devices/$RP/remove"
sleep 2
echo 1 > /sys/bus/pci/rescan
sleep 10

lspci -vv -s "$RP" | grep -E 'behind'
for d in $(lspci -D -d 10ee: | awk '{print $1}'); do lspci -vv -s "$d" | grep -E 'Region'; done
if command -v nmcli >/dev/null; then
    for n in $(nmcli -t -f DEVICE,STATE device | awk -F: '$2=="disconnected"{print $1}'); do
        nmcli device connect "$n" >/dev/null 2>&1 || true
    done
fi
sleep 5
ip -br addr | grep -vE '^(lo|docker|br-|veth)' || true
if lspci -vv -d 10ee: | grep -q 'Region.*<unassigned>'; then echo "FAIL: FPGA BAR still unassigned"; exit 1; fi
echo "OK"
