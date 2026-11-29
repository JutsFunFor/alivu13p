#!/bin/sh
# Fetch upstream Coyote at the commit this port was made against, apply the ALIVU13P patch
# and generate the board constraints from this repo's xdc/.
#
#   designs/07_coyote/setup.sh [coyote-dir]        (default: third_party/Coyote)
#
# Then build as upstream describes, with FDEV_NAME=alivu13p, e.g. the static layer plus
# example 01's shell (the golden image):
#   cmake <coyote-dir>/examples/01_hello_world/hw -DFDEV_NAME=alivu13p -DBUILD_STATIC=1 \
#         -DBUILD_SHELL=0 -DEN_XTERM=0 -DCOMP_CORES=12
#   make project && make bitgen
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
DST=${1:-$REPO/third_party/Coyote}
UPSTREAM=https://github.com/fpgasystems/Coyote.git
BASE=fa58c75

if [ ! -e "$DST/.git" ]; then
    git clone "$UPSTREAM" "$DST"
fi
cd "$DST"
git checkout -q "$BASE"
git checkout -q -B alivu13p
git apply --index "$HERE/patches/coyote-fa58c75-alivu13p.patch"
python3 "$HERE/gen_constraints.py" "$DST"
echo "Coyote for ALIVU13P ready in $DST (branch alivu13p, patch staged, constraints in hw/constraints/alivu13p)"
