#!/bin/bash
# Called after ./bauen.sh. Package only the verified bundle and the offline guide.
set -euo pipefail
cd "$(dirname "$0")/.."
app=".build/aussuacha.app"
plist="$app/Contents/Info.plist"
cmp Tools/Info.plist "$plist"
codesign --verify --strict --deep "$app"
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
binary="$app/Contents/MacOS/aussuacha"
lipo "$binary" -verify_arch arm64
if [[ -n "${GITHUB_REF_NAME:-}" && "${GITHUB_REF_TYPE:-}" == tag && "$GITHUB_REF_NAME" != "v$version" ]]; then
    echo "Tag und App-Version stimmen nicht überein." >&2
    exit 1
fi
stage="$(mktemp -d .build/dmg.XXXXXX)"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Volume"
ditto --noextattr --noqtn "$app" "$stage/Volume/aussuacha.app"
cp docs/Handbuch.md "$stage/Volume/Handbuch.md"
ln -s /Applications "$stage/Volume/Programme"
hdiutil create -quiet -volname "aussuacha $version" -srcfolder "$stage/Volume" \
    -format UDZO -fs HFS+ "$stage/aussuacha.dmg"
hdiutil verify "$stage/aussuacha.dmg"
mv "$stage/aussuacha.dmg" .build/aussuacha.dmg
(cd .build && shasum -a 256 aussuacha.dmg > aussuacha.dmg.sha256 && shasum -a 256 -c aussuacha.dmg.sha256)
