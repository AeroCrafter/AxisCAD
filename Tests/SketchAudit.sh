#!/bin/bash
# Run after "bash build.sh test" on the logged-in macOS desktop.
set -euo pipefail
cd "$(dirname "$0")/.."
build="$(cd "${AXIS_BUILD:-.build}" && pwd -P)"
exe="$build/AxisCAD.app/Contents/MacOS/AxisCAD"
if ! LC_ALL=C grep -a -q AXIS_AUDIT_TEST "$exe"; then
    echo "Run bash build.sh test first to build the test driver." >&2
    exit 1
fi
out="$(mktemp -d "$build/sketch-audit.XXXXXXXX")"
echo "$out"
for test in TOOLS SKETCH AUDIT; do
    folder="$out/$test"
    mkdir -p "$folder"
    env AXIS_SMOKE="$folder" "AXIS_${test}_TEST=$folder" "$exe" 2>&1 | tee "$folder/test.log"
done
python3 scripts/command_report.py "$out/AUDIT/commands.tsv" "$out/commands.html" "$@"
