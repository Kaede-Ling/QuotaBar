#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/Toolchain.sh"
out="${1:-.build/previews}"
mkdir -p "$out"
work="$(mktemp -d "${TMPDIR:-/tmp}/QuotaBar.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
cp Resources/QuotaBar.icns "$work/"
swiftc "${flags[@]}" Sources/{Quota,Clients,Resets,Monitor,ServiceIcons,MenuBar,Panel,Popup,MenuSettings,Onboarding}.swift Checks/Render.swift -o "$work/render"
"$work/render" "$out" "${@:2}"
