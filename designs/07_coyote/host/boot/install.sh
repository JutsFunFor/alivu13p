#!/bin/bash
# Install the boot service: driver sources and module, manual realloc helper, self-test binary.
#   sudo install.sh <coyote-root> <hello_world test binary>
set -euo pipefail
[ $# -eq 2 ] || { echo "usage: sudo $0 <coyote-root> <examples/01_hello_world test binary>"; exit 2; }
CYT=$(realpath "$1"); TEST=$(realpath "$2")
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../../.." && pwd)
DIR=/opt/alivu13p-coyote
install -d "$DIR/bin" "$DIR/lib" "$DIR/modules/$(uname -r)"
rm -rf -- "$DIR/driver" && cp -r "$CYT/driver" "$DIR/driver"
make -C "$DIR/driver" TARGET_PLATFORM=ultrascale_plus N_LARGE_CHUNKS=3080192 >/dev/null   # all 16 GB of card DDR4
install -m 644 "$DIR/driver/build/coyote_driver.ko" "$DIR/modules/$(uname -r)/coyote_driver.ko"
install -m 755 "$TEST" "$DIR/bin/hello_world"
install -m 755 "$(dirname "$TEST")/coyote/libcoyote.so" "$DIR/lib/libcoyote.so"
install -m 755 "$REPO/host/pcie_rootport_realloc.sh" "$DIR/pcie_rootport_realloc.sh"
install -m 755 "$HERE/boot.sh" "$DIR/boot.sh"
install -m 644 "$HERE/alivu13p-coyote.service" /etc/systemd/system/alivu13p-coyote.service
systemctl daemon-reload
systemctl enable alivu13p-coyote.service
echo "installed to $DIR; enabled alivu13p-coyote.service (log: /var/log/alivu13p-coyote.log)"
