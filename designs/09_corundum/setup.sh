#!/bin/bash
# Get upstream Corundum, add this board, and give it the board's pins.
# Result: third_party/corundum on branch alivu13p, ready for `make`.
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
SRC=$REPO/third_party/corundum
COMMIT=1ca0151b97af85aa5dd306d74b6bcec65904d2ce
if [ ! -d "$SRC/.git" ]; then
    git clone https://github.com/corundum/corundum.git "$SRC"
fi
cd "$SRC"
if git rev-parse -q --verify alivu13p >/dev/null; then
    echo "branch alivu13p exists in $SRC; only the pin files are refreshed"
    git switch -q alivu13p
else
    git switch -q -c alivu13p "$COMMIT"
    git apply --index "$REPO/designs/09_corundum/patches/corundum-1ca0151b-alivu13p.patch"
fi
BOARD=$SRC/fpga/mqnic/Alveo/fpga_100g/fpga_ALIVU13P
mkdir -p "$BOARD/xdc"
cp "$REPO"/xdc/{clocks,pcie,qsfp_gty,qsfp_sideband,led,bitstream}.xdc "$BOARD/xdc/"
echo "FPGA:   make -C $BOARD"
echo "driver: make -C $SRC/modules/mqnic"
echo "tools:  make -C $SRC/utils"
