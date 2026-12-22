#!/bin/bash
# Run on the release Mac after GitHub has published the versioned assets.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
read_info() { plutil -extract "$1" raw -o - Tools/Info.plist; }
version="$(read_info CFBundleShortVersionString)"
build="$(read_info CFBundleVersion)"
public="$(read_info SUPublicEDKey)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
url="https://github.com/andi-0309/aussuacha/releases/download/v$version"
mkdir -p .build/publisher
stage="$(mktemp -d "$PWD/.build/feed.XXXXXX")"
cleanup() {
    if [[ -d "$stage/mount/aussuacha.app" ]]; then hdiutil detach -quiet "$stage/mount" || return; fi
    rm -rf "$stage"
}
trap cleanup EXIT
disk="$stage/aussuacha.dmg"
feed="$stage/appcast.xml"
case "${1:-}" in
    --preview)
        cp .build/aussuacha.dmg "$disk"
        output=.build/publisher/appcast.xml
        ;;
    "")
        test "$(git rev-parse HEAD)" = "$(git rev-parse "v$version^{commit}")"
        test -z "$(git status --porcelain --untracked-files=no)"
        curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 "$url/aussuacha.dmg" -o "$disk"
        curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 "$url/aussuacha.dmg.sha256" -o "$disk.sha256"
        (cd "$stage" && shasum -a 256 aussuacha.dmg | cmp - aussuacha.dmg.sha256)
        output=appcast.xml
        ;;
    *) echo "Usage: $0 [--preview]" >&2; exit 64 ;;
esac
hdiutil verify -quiet "$disk"
mkdir "$stage/mount"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$stage/mount" "$disk"
app="$stage/mount/aussuacha.app"
test ! -L "$app"
codesign --verify --deep --strict "$app"
cmp Tools/Info.plist "$app/Contents/Info.plist"
cmp docs/Guide.md "$stage/mount/Guide.md"
cmp .build/artifacts/aussuacha/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework/Sparkle \
    "$app/Contents/Frameworks/Sparkle.framework/Sparkle"
hdiutil detach -quiet "$stage/mount"

signer=.build/publisher/sign-release
if [[ ! -x "$signer" || Tools/SignRelease.swift -nt "$signer" ]]; then
    swiftc -O Tools/SignRelease.swift -o "$signer"
fi
signature="$("$signer" "$public" "$disk")"
cat > "$feed" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
    <channel>
        <title>aussuacha</title>
        <sparkle:bundleIdentifier>$(read_info CFBundleIdentifier)</sparkle:bundleIdentifier>
        <item>
            <title>aussuacha $version</title>
            <sparkle:version>$build</sparkle:version>
            <sparkle:shortVersionString>$version</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>$(read_info LSMinimumSystemVersion)</sparkle:minimumSystemVersion>
            <enclosure url="$url/aussuacha.dmg" length="$(stat -f %z "$disk")" type="application/octet-stream" sparkle:edSignature="$signature"/>
        </item>
    </channel>
</rss>
XML
"$signer" "$public" "$feed"
swift Tools/VerifyUpdate.swift "$feed" "$disk"
mv "$feed" "$output"
echo "Signed feed ready at $output"
