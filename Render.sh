#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/Toolchain.sh"
out="${1:-.build/previews}"
mkdir -p "$out"
work="$(mktemp -d "${TMPDIR:-/tmp}/QuotaBar.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
swiftc "${flags[@]}" Sources/{Quota,Clients,Resets,Monitor,ServiceIcons,MenuBar,Panel,Popup,MenuSettings}.swift Checks/Render.swift -o "$work/render"
"$work/render" "$out" "${@:2}"
