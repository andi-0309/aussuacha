#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
    ""|test) ;;
    *) echo "Usage: ./build.sh [test]" >&2; exit 64 ;;
esac
swift build -c release -Xswiftc -gnone
if [[ "${1:-}" == test ]]; then
    exec .build/release/aussuacha --self-test
fi
stage="$(mktemp -d .build/bundle.XXXXXX)"
app="$stage/aussuacha.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
sparkle=.build/artifacts/aussuacha/Sparkle
ditto "$sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
cp .build/release/aussuacha "$app/Contents/MacOS/"
strip -S -x "$app/Contents/MacOS/aussuacha"
cp Tools/Info.plist "$app/Contents/"
swift Tools/Icon.swift "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
if [[ -e .build/aussuacha.app ]]; then mv .build/aussuacha.app "$stage/previous.app"; fi
mv "$app" .build/aussuacha.app
echo "Built $PWD/.build/aussuacha.app"
