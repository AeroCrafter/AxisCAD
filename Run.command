#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export AXIS_BUILD="${AXIS_BUILD:-$PWD/.build}"
bash build.sh
open "$AXIS_BUILD/AxisCAD.app"
