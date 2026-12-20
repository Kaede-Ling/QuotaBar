#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/Toolchain.sh"
out="${1:-.build}"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
name="QuotaBar-$version-universal.dmg"
work="$(mktemp -d "${TMPDIR:-/tmp}/QuotaBar.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"

image="$work/image"
app="$image/QuotaBar.app"
binary="$app/Contents/MacOS/QuotaBar"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp LICENSE Resources/QuotaBar.icns Resources/*.svg "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
for arch in arm64 x86_64; do
    swiftc "${common[@]}" -target "$arch-apple-macosx26.0" -O Sources/*.swift -o "$work/$arch"
done
xcrun lipo -create "$work/arm64" "$work/x86_64" -output "$binary"
xcrun lipo "$binary" -verify_arch arm64
xcrun lipo "$binary" -verify_arch x86_64
codesign --force --sign - "$app"
codesign --verify --strict --all-architectures "$app"
ln -s /Applications "$image/Applications"
hdiutil create -quiet -volname QuotaBar -fs HFS+ -format UDZO -srcfolder "$image" "$work/$name"
hdiutil verify -quiet "$work/$name"
mv "$work/$name" "$out/$name"
shasum -a 256 "$out/$name"
