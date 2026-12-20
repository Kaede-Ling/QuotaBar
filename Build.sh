#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/Toolchain.sh"
out="${1:-.build}"
app="$out/QuotaBar.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp LICENSE Resources/QuotaBar.icns Resources/*.svg "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
swiftc "${flags[@]}" -O Sources/*.swift -o "$app/Contents/MacOS/QuotaBar"
codesign --force --sign - --identifier local.kaede.QuotaBar "$app"
codesign --verify --strict "$app"
