#!/bin/bash
# Build from this project or the standalone Source folder. All output goes into the build directory.
set -euo pipefail
cd "$(dirname "$0")"
R="${AXIS_BUILD:-.build}"
if [ "$(uname -m)" != arm64 ]; then
    echo "Use a native arm64 Terminal on Apple silicon." >&2
    exit 1
fi
export OCCT_LIB="${OCCT_LIB:-/Applications/FreeCAD.app/Contents/Resources/lib}"
LIBS=(-lTKDESTEP -lTKDEIGES -lTKDESTL -lTKXCAF -lTKDE -lTKXSBase -lTKLCAF -lTKCAF -lTKCDF -lTKV3d -lTKMesh -lTKFillet -lTKOffset -lTKHLR -lTKBool -lTKBO -lTKShHealing -lTKPrim -lTKTopAlgo -lTKGeomAlgo -lTKBRep -lTKGeomBase -lTKG3d -lTKG2d -lTKMath -lTKernel)
test -e "$OCCT_LIB/libTKDESTEP.7.8.dylib" || { echo "Requires local OCCT 7.8.1 arm64 dynamic libraries. See README."; exit 1; }
mkdir -p "$R"
R="$(cd "$R" && pwd -P)"
if [ ! -f "$R/headers/BRepPrimAPI_MakeBox.hxx" ] || [ ! -f "$R/OCCT_LGPL_EXCEPTION.txt" ] || [ ! -f "$R/LICENSE_LGPL_21.txt" ]; then python3 scripts/headers.py "$R"; fi
APP="$R/AxisCAD.app"
RES="$APP/Contents/Resources"
mkdir -p "$RES" "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
PLIST="$APP/Contents/Info.plist"
if [ "${1:-}" = test ]; then
    # A test runner must never claim a user's documents, Dock icon or app identity.
    plutil -replace CFBundleName -string 'AxisCAD 验证' "$PLIST"
    plutil -replace CFBundleDisplayName -string 'AxisCAD 验证' "$PLIST"
    if [ "$(plutil -extract CFBundleIdentifier raw "$PLIST")" = studio.aerocrafter.AxisCAD ]; then
        plutil -replace CFBundleIdentifier -string studio.aerocrafter.AxisCAD.Validation "$PLIST"
    fi
    plutil -insert LSUIElement -bool YES "$PLIST"
    plutil -remove CFBundleDocumentTypes "$PLIST"
    plutil -remove UTExportedTypeDeclarations "$PLIST"
elif [ -n "${AXIS_LOCAL_REVISION:-}" ]; then
    plutil -insert AxisCADRevision -string "$AXIS_LOCAL_REVISION" "$PLIST"
fi
cp LICENSE NOTICE Resources/{StepRelayNative.pyz,Native2025.py,SWArchive2025.py,SWComponents2025.py,SWBody2025.py,SWMates2025.py,SWFeatures2025.py,SWPrism2025.py,SWDesign2025.py,SWProgram2025.py,SWOperations2025.py,SWRolling2025.py,SWDrill2025.py,SWCoincidence2025.py,Guide.txt,Part.png,Assembly.png,Drawing.pdf} "$R"/{LICENSE_LGPL_21,OCCT_LGPL_EXCEPTION}.txt "$RES/"
if [ ! -f "$R/AxisCAD.icns" ] || [ scripts/Icon.swift -nt "$R/AxisCAD.icns" ];then
    swift -module-cache-path "$R/cache" scripts/Icon.swift "$R/AxisCAD.iconset"
    iconutil --convert icns "$R/AxisCAD.iconset" -o "$R/AxisCAD.icns"
fi
cp "$R/AxisCAD.icns" "$RES"
cp Resources/{NativeParameters,SWProfile,SWMotion}.py "$RES/"
cp Resources/{NativeDepth,NativeFeatureReader,NativeDimensions,NativeSolve,NativeBores,NativeLinks,NativeMateGraph,NativeGeometry,NativeDrive,NativeStreams,NativeGears,NativeRecognition,NativeRadial,NativeImported,NativeBodyEdit,NativeImportCache,NativeInline,NativeDetached,NativeExtruded,NativeBoss,NativeStation,NativeOriginal,NativeEndFace,NativeMidpoint,NativeShank,NativeChamfer,NativeBlend,NativeTurn,NativeShell,NativeOptics,NativeRelief,NativeStrips,NativeFreeSketch}.py "$RES/"
KIT="${AXIS_FEATURE_READER:-"$HOME/Library/Application Support/studio.aerocrafter.AxisCAD/FeatureReader/82a1ac8"}"
if [ -x "$KIT/AxisFeatureReader" ]; then
    mkdir -p "$APP/Contents/Helpers"
    cp "$KIT/AxisFeatureReader" "$APP/Contents/Helpers/"
    cp "$KIT/FeatureReader-Licenses.txt" "$RES/"
fi
cp Resources/{AssemblyReader,SWAppearance,NativeSimple,NativeOpen,NativeReplay}.py "$RES/"
if [ ! -f "$R/Kernel.o" ] || [ build.sh -nt "$R/Kernel.o" ] || [ -n "$(find Sources -name '*.hpp' -newer "$R/Kernel.o" -print -quit)" ] || [ Sources/Kernel.mm -nt "$R/Kernel.o" ] || [ Sources/Kernel.h -nt "$R/Kernel.o" ];then
    clang++ -std=c++17 -O2 -fobjc-arc -Wno-deprecated-declarations -mmacosx-version-min=14.0 -I"$R/headers" -c Sources/Kernel.mm -o "$R/Kernel.o"
fi
FLAGS=(-Onone)
if [ "${1:-}" = test ];then
    FLAGS+=(-D AXIS_TEST)
    clang++ -std=c++17 -fobjc-arc -framework Foundation -L"$OCCT_LIB" -Wl,-rpath,"$OCCT_LIB" "${LIBS[@]}" "$R/Kernel.o" Tests/KernelTests.mm -o "$R/kcheck"
    mkdir -p "$R/testUI"
    "$R/kcheck" "$R/testUI/fixture.step" "$R/round.step"
fi
swiftc -swift-version 5 -j 1 -target arm64-apple-macosx14.0 -whole-module-optimization -parse-as-library -emit-executable -import-objc-header Sources/Kernel.h -module-cache-path "$R/cache" "${FLAGS[@]}" Sources/*.swift "$R/Kernel.o" -L"$OCCT_LIB" "${LIBS[@]}" -lc++ -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$APP/Contents/MacOS/AxisCAD"
python3 scripts/libraries.py "$APP/Contents/MacOS/AxisCAD" "$APP/Contents/Frameworks"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
if [ "${1:-}" = test ];then
    mkdir -p "$R/testUI"; AXIS_SMOKE="$(cd "$R/testUI" && pwd)" "$APP/Contents/MacOS/AxisCAD"
fi
echo "$APP"
