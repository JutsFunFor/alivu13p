#!/bin/bash
# Bring the Coyote card up at every boot: find the endpoint, make sure it has its BARs,
# load the Coyote driver, and run a short host+card DMA self-test. Run by
# alivu13p-coyote.service; everything goes to /var/log/alivu13p-coyote.log.
#
# The card configures itself from QSPI flash at power-on (tools/flash_program.tcl), and keeps
# its configuration across a warm reboot, so firmware enumerates it and sizes the bridge
# windows for its 256 MB BAR. Nothing here re-sizes windows on its own: doing that removes
# every device behind the shared PCIe switch, the PC's network links included (2026-11-29),
# so a missing BAR is reported with the manual fix instead.
set -u
DIR=/opt/alivu13p-coyote
LOG=/var/log/alivu13p-coyote.log
exec >>"$LOG" 2>&1
echo "=== $(date -Is) boot, kernel $(uname -r)"

dev=$(lspci -D -d 10ee:903f | awk 'NR==1{print $1}')
if [ -z "$dev" ]; then
    echo "FAIL: no Xilinx 10ee:903f endpoint -- card not configured at power-on?"
    exit 1
fi
echo "endpoint $dev: $(lspci -s "$dev" -vv | grep -o 'LnkSta:[^,]*, Width x[0-9]*')"

bars_ok() { awk '($3 != "0x0000000000000000") && ($1 == "0x0000000000000000") {bad=1} END {exit bad}' "/sys/bus/pci/devices/$dev/resource"; }
if ! bars_ok; then
    echo "FAIL: BARs unassigned (the card was not configured when firmware enumerated the bus)."
    echo "      Warm-reboot with the card configured, or run, detached and as root:"
    echo "      setsid $DIR/pcie_rootport_realloc.sh > /var/log/alivu13p-realloc.log 2>&1 < /dev/null &"
    exit 1
fi
awk '$3 != "0x0000000000000000" {printf "  BAR %s-%s\n", $1, $2}' "/sys/bus/pci/devices/$dev/resource"

ko="$DIR/modules/$(uname -r)/coyote_driver.ko"
if [ ! -f "$ko" ]; then
    echo "no driver built for $(uname -r); building"
    make -C "$DIR/driver" TARGET_PLATFORM=ultrascale_plus N_LARGE_CHUNKS=3080192 >/dev/null || { echo "FAIL: driver build"; exit 1; }
    mkdir -p "$(dirname "$ko")" && cp "$DIR/driver/build/coyote_driver.ko" "$ko"
fi
grep -q '^coyote_driver ' /proc/modules || insmod "$ko" || { echo "FAIL: insmod"; exit 1; }
sleep 2
if ! ls /dev/coyote_fpga_0_v0 >/dev/null 2>&1; then
    echo "FAIL: driver loaded but created no vFPGA device"; dmesg | grep -iE 'coyote|probe' | tail -20; exit 1
fi
chmod 666 /dev/coyote_fpga_* # single-user workstation: user-space Coyote apps run unprivileged
ls /dev/coyote_fpga_* | tr '\n' ' '; echo

# Short self-test: example 01's loopback through the vFPGA, from host memory and from card DDR4,
# on regular pages so no hugepage reservation is needed at boot.
export LD_LIBRARY_PATH="$DIR/lib"
for stream in 1 0; do
    if "$DIR/bin/hello_world" -h 0 -s $stream -r 5 -x 4096 -X 1048576 > /tmp/alivu13p-coyote-selftest.txt 2>&1; then
        echo "PASS: self-test stream=$([ $stream = 1 ] && echo HOST || echo CARD) $(tail -1 /tmp/alivu13p-coyote-selftest.txt)"
    else
        echo "FAIL: self-test stream=$stream"; cat /tmp/alivu13p-coyote-selftest.txt; exit 1
    fi
done
echo "OK: Coyote card ready"
