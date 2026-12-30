#!/bin/bash
# Optional local feature reader. No CAD files or proprietary libraries are used.
set -euo pipefail
patch_file="$(cd "$(dirname "$0")" && pwd)/feature-reader.patch"
kit="${1:-"$HOME/Library/Application Support/studio.aerocrafter.AxisCAD/FeatureReader/82a1ac8"}"
work="${AXIS_READER_BUILD:-"$PWD/.build/feature-reader"}"
mkdir -p "$work" "$kit"
cd "$work"
work="$PWD"
checkout_reader_source() {
  if [[ ! -e "$1" ]]; then
    git init -q "$1"
    git -C "$1" fetch --quiet --depth 1 "$2" "$3"
    git -C "$1" checkout --quiet --detach FETCH_HEAD
  fi
  test "$(git -C "$1" rev-parse HEAD)" = "$3"
  git -C "$1" diff --quiet HEAD
}
reader_cmake() {
  if command -v cmake >/dev/null; then cmake "$@"; else uvx --from cmake cmake "$@"; fi
}
checkout_reader_source openswx https://github.com/schwitters/openswx.git 82a1ac8f9fc9eb43027ab7cc51afd931d4faa971
checkout_reader_source pugi https://github.com/zeux/pugixml.git ee86beb30e4973f5feffe3ce63bfa4fbadf72f38
checkout_reader_source njson https://github.com/nlohmann/json.git 55f93686c01528224f448c19128836e7df245f72
for src in pugi njson; do
  reader_cmake -S "$src" -B "build-$src" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_INSTALL_PREFIX="$work/vendor" -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DJSON_BuildTests=OFF -DJSON_Install=ON
  reader_cmake --build "build-$src" --target install -j 5
done
# Keep the pinned upstream checkout pristine on every invocation. Apply
# AxisCAD's sketch disambiguation only to this isolated source directory.
mkdir -p axis-source
git -C openswx archive HEAD | tar -x -C axis-source
(cd axis-source && git apply --unidiff-zero --no-index "$patch_file")
reader_cmake -S axis-source/libopenswfeat -B read-axis -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$work/vendor" -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DBUILD_TESTING=OFF -DOPENPARASOLID_BUILD_TOOLS=OFF
reader_cmake --build read-axis --target swx_features -j 5
codesign --force --sign - --timestamp=none read-axis/swx_features
codesign --verify --strict read-axis/swx_features
tmp="$(mktemp "$kit/.reader.XXXXXX")"
install -m 755 read-axis/swx_features "$tmp"
mv -f "$tmp" "$kit/AxisFeatureReader"
cat openswx/LICENSE pugi/LICENSE.md njson/LICENSE.MIT > "$kit/FeatureReader-Licenses.txt"
