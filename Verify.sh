#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/Toolchain.sh"
work="$(mktemp -d "${TMPDIR:-/tmp}/QuotaBar.XXXXXXXX")"
if [ "${1:-}" != "--corners" ]; then trap 'rm -rf "$work"' EXIT; fi
swiftc "${flags[@]}" -warnings-as-errors Sources/{Quota,Clients,Resets,Monitor,ServiceIcons,MenuBar,Panel,Popup,MenuSettings,Onboarding}.swift Checks/{Verify,ResetChecks,LoginChecks}.swift -o "$work/verify"
mkdir "$work/home"
home="$(cd "$work/home" && pwd -P)"
HOME="$home" CFFIXED_USER_HOME="$home" CODEX_HOME="$home/codex-cli" CLAUDE_CONFIG_DIR="$home/claude-cli" "$work/verify" "$home"
if [ "${1:-}" = "--live" ]; then
    swiftc "${flags[@]}" Sources/{Quota,Clients}.swift Checks/Live.swift -o "$work/live"
    "$work/live"
    swiftc "${flags[@]}" Sources/{Quota,Clients}.swift Checks/Isolation.swift -o "$work/isolation"
    "$work/isolation"
fi
if [ "${1:-}" = "--corners" ]; then
    swiftc "${flags[@]}" Sources/{Quota,Clients,Resets,Monitor,ServiceIcons,MenuBar,Panel,Popup,MenuSettings,Onboarding}.swift Checks/Corners.swift -o "$work/corners"
    "$work/corners" "$work"
    echo "$work"
fi
