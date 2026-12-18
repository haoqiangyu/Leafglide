#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ! -f node_modules/mermaid/dist/mermaid.min.js ]]; then npm ci --ignore-scripts --no-audit --no-fund; fi
build=(swift build -c release)
if [[ "${LEAF_BENCH:-}" == "1" ]]; then
    "${build[@]}" --disable-automatic-resolution --product Leafglide -Xswiftc -DLEAF_BENCH
    "${build[@]}" --disable-automatic-resolution --product LeafglideParser -Xswiftc -DLEAF_BENCH
elif [[ "${LEAF_UNIVERSAL:-}" == "1" ]]; then
    build+=(--arch arm64 --arch x86_64)
    "${build[@]}" --disable-automatic-resolution
else
    "${build[@]}" --disable-automatic-resolution
fi
BIN="$("${build[@]}" --show-bin-path)"
# Staged previews can be built separately from a running copy.
output="${LEAF_OUTPUT_DIR:-dist}"
APP="$output/Leafglide.app"
if [[ "${LEAF_BENCH:-}" == "1" ]]; then APP="$output/LeafglideBench.app"; fi
# Keep the previous signed bundle available while assembling resources.
# A Finder open midway through a rebuild must see a complete application.
mkdir -p "$output"
TARGET="$APP"
STAGE="$(mktemp -d "$output/.build.XXXXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/${TARGET##*/}"
EXT="$APP/Contents/PlugIns/ReaderPreview.appex"
RES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$EXT/Contents/MacOS" "$RES"
cp "$BIN/Leafglide" "$BIN/LeafglideParser" "$APP/Contents/MacOS/"
if [[ "${LEAF_BENCH:-}" != "1" ]]; then cp "$BIN/ReaderPreview" "$EXT/Contents/MacOS/"; fi
cp Resources/*.md LICENSE COPYING.md "$RES/"
if [[ ! -f .build/AppIcon.icns || Scripts/Icon.swift -nt .build/AppIcon.icns ]]; then
    swift Scripts/Icon.swift .build/AppIcon.iconset
    iconutil -c icns .build/AppIcon.iconset -o .build/AppIcon.icns
fi
cp .build/AppIcon.icns "$RES/"
python3 -B Scripts/bundle.py "$APP" "$BIN"
identity="${SIGN_IDENTITY:--}"
args=(--force --options runtime --sign "$identity")
if [[ "$identity" != "-" ]]; then args+=(--timestamp); fi
if [[ "${LEAF_BENCH:-}" == "1" ]]; then
    rm -rf "$EXT"
    plutil -replace CFBundleIdentifier -string app.leafglide.bench "$APP/Contents/Info.plist"
    plutil -remove CFBundleDocumentTypes "$APP/Contents/Info.plist"
    python3 Fixtures/diagrams.py
    cmp Fixtures/diagrams.json Fixtures/generated/diagrams.json
    python3 Fixtures/stress.py
    cmp Fixtures/stress.json Fixtures/generated/stress.json
    python3 Fixtures/wide.py
    cp Fixtures/generated/W0{1,2,3,4,5}.md "$RES/"
    python3 Fixtures/search.py
    cmp Fixtures/search.json Fixtures/generated/search.json
    cp Fixtures/generated/Q*.md Fixtures/generated/search.json "$RES/"
    cp Fixtures/generated/good.png Fixtures/generated/S*.md Fixtures/generated/stress*.png "$RES/"
    cp Fixtures/generated/C0[1-7].md Fixtures/generated/C15-B.md Fixtures/generated/C12-*.md "$RES/"
    for i in {1..20}; do cp Fixtures/generated/C01.md "$RES/loop-$i.md"; done
else
    # Keep SwiftPM's symbols in .build. A distributed executable must not
    # include the linker's debug map with absolute paths to local sources.
    for binary in "$APP/Contents/MacOS/Leafglide" "$APP/Contents/MacOS/LeafglideParser" "$EXT/Contents/MacOS/ReaderPreview"; do
        if codesign -d "$binary" >/dev/null 2>&1; then
            codesign --remove-signature "$binary"
        fi
        xcrun strip -S -x "$binary"
        if [[ "${LEAF_UNIVERSAL:-}" == "1" ]]; then
            for cpu in arm64 x86_64; do lipo "$binary" -verify_arch "$cpu"; done
        fi
    done
    codesign "${args[@]}" --entitlements .build/Preview.entitlements "$EXT"
fi
codesign "${args[@]}" --entitlements .build/Parser.entitlements "$APP/Contents/MacOS/LeafglideParser"
codesign "${args[@]}" --entitlements .build/Leafglide.entitlements "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
python3 - "$APP" "$TARGET" <<'PYTHON'
import ctypes, os, sys
source, target = sys.argv[1:]
if os.path.lexists(target):
    # macOS RENAME_SWAP exchanges the two directories on the same volume.
    swap = ctypes.CDLL(None, use_errno=True).renamex_np
    if swap(os.fsencode(source), os.fsencode(target), 0x00000002):
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), target)
else:
    os.rename(source, target)
PYTHON
(cd "$TARGET" && pwd)
