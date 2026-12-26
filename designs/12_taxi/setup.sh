#!/bin/bash
# Get the taxi library, add this board, and give it the board's pins.
# Result: third_party/taxi on branch alivu13p, ready for `make`.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
SRC=$REPO/third_party/taxi
COMMIT=cc70b270b910d369ab1ad7b3855e76399fd461f1
if [ ! -d "$SRC/.git" ]; then
    git clone https://github.com/fpganinja/taxi.git "$SRC"
fi
cd "$SRC"
if git rev-parse -q --verify alivu13p >/dev/null; then
    echo "branch alivu13p exists in $SRC; only the pin files are refreshed"
    git switch -q alivu13p
else
    git switch -q -c alivu13p "$COMMIT"
    git apply --index "$REPO/designs/12_taxi/patches/taxi-cc70b27-alivu13p.patch"
fi
BOARD=$SRC/src/cndm/board/Alveo/fpga
cp "$REPO"/xdc/{pcie,qsfp_gty,qsfp_sideband,led,bitstream}.xdc "$BOARD/syn/ALIVU13P/"
echo "FPGA:   make -C $BOARD/fpga_ALIVU13P          (8 ports at 25G; fpga_ALIVU13P_10g has 10G)"
echo "driver: make -C $SRC/src/cndm/modules/cndm"
