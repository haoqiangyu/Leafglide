#!/bin/bash
# Package an already built local preview. This never submits a build.
set -euo pipefail
cd "$(dirname "$0")/.."
output="${LEAF_OUTPUT_DIR:-dist}"
app="$output/Leafglide.app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
arch="$(lipo -archs "$app/Contents/MacOS/Leafglide" | tr ' ' '-')"
base="Leafglide-$version-macOS-$arch-preview"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/disk" "$stage/verify"
ditto "$app" "$stage/disk/Leafglide.app"
ln -s /Applications "$stage/disk/Applications"
ditto -c -k --keepParent "$app" "$stage/$base.zip"
ditto -x -k "$stage/$base.zip" "$stage/verify"
restored="$stage/verify/Leafglide.app"
codesign --verify --deep --strict --verbose=2 "$restored"
python3 -B Scripts/verify_bundle.py "$restored"
plutil -lint "$restored/Contents/Info.plist" "$restored/Contents/PlugIns/ReaderPreview.appex/Contents/Info.plist"
hdiutil create -format UDZO -volname Leafglide -srcfolder "$stage/disk" "$stage/$base.dmg"
hdiutil verify "$stage/$base.dmg"
mv "$stage/$base.zip" "$stage/$base.dmg" "$output/"
(cd "$output" && shasum -a 256 "$base.zip" "$base.dmg" > "$base.sha256" && shasum -a 256 -c "$base.sha256")
