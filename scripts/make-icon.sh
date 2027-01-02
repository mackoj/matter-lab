#!/bin/bash
# Draws the app's icon again, from scripts/make-icon.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
tool=$(mktemp -d)
trap 'rm -rf "${tool:?}"' EXIT
swiftc scripts/make-icon.swift -o "$tool/make-icon"
"$tool/make-icon" App/Assets.xcassets/AppIcon.appiconset
