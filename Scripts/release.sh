#!/bin/bash
# Explicit release operation. The notarization step uploads the signed DMG to Apple.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SIGN_IDENTITY:?Set SIGN_IDENTITY to your Developer ID Application identity}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool keychain profile name}"
if [[ "$SIGN_IDENTITY" != "Developer ID Application: "* ]]; then
    echo 'Expected the full Developer ID Application certificate name.' >&2
    exit 2
fi
unset LEAF_BENCH LEAF_ALLOW_FOREGROUND
export LEAF_UNIVERSAL=1
# Never reuse a developer's preview, running application, or inherited
# staging directory. A failed notarization must leave the previous DMG intact.
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.release.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
export LEAF_OUTPUT_DIR="$stage/disk"
Scripts/test.sh
npm ci --ignore-scripts --no-audit --no-fund
Scripts/build.sh
app="$LEAF_OUTPUT_DIR/Leafglide.app"
codesign --verify --deep --strict --verbose=2 "$app"
python3 -B Scripts/verify_bundle.py "$app"
authority() {
    codesign -dvv "$1" 2>&1 | grep -Fx "Authority=$SIGN_IDENTITY"
}
authority "$app"
authority "$app/Contents/MacOS/LeafglideParser"
authority "$app/Contents/PlugIns/ReaderPreview.appex"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
for binary in "$app/Contents/MacOS/Leafglide" "$app/Contents/MacOS/LeafglideParser" "$app/Contents/PlugIns/ReaderPreview.appex/Contents/MacOS/ReaderPreview"; do
    for cpu in arm64 x86_64; do lipo "$binary" -verify_arch "$cpu"; done
done
arch=universal
ln -s /Applications "$LEAF_OUTPUT_DIR/Applications"
name="Leafglide-$version-$arch.dmg"
dmg="$stage/$name"
hdiutil create -format UDZO -volname Leafglide -srcfolder "$LEAF_OUTPUT_DIR" "$dmg"
codesign --force --sign "$SIGN_IDENTITY" --timestamp "$dmg"
codesign --verify --strict "$dmg"
authority "$dmg"
receipt="$stage/submission.json"
submitted=0
xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$receipt" || submitted=$?
if [[ -s "$receipt" ]]; then
    echo "Apple submission $(plutil -extract id raw "$receipt")"
fi
if [[ "$submitted" != 0 || ! -s "$receipt" ]] || [[ "$(plutil -extract status raw "$receipt")" != Accepted ]]; then
    echo 'Notarization was not accepted. Check the submission log before retrying.' >&2
    exit 1
fi
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
hdiutil verify "$dmg"
python3 -B Scripts/verify_bundle.py --disk-image "$dmg"
(cd "$stage" && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")
mv -f "$dmg" "$dmg.sha256" dist/
