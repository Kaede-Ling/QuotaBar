#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
if [ ! -d "$sdk" ]; then sdk="$(xcrun --sdk macosx --show-sdk-path)"; fi
common=(-sdk "$sdk" -swift-version 6 -parse-as-library)
flags=("${common[@]}" -target "$(uname -m)-apple-macosx26.0")
