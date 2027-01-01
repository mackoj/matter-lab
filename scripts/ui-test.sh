#!/bin/bash
# Runs the app in a simulator against a lamp on this Mac.
#
# Usage: scripts/ui-test.sh [<simulator>]    RESULTS=<path>.xcresult keeps the screenshots.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build --product lab-light
"$(swift build --show-bin-path)/lab-light" 5547 &
lamp=$!
trap 'kill $lamp 2>/dev/null' EXIT

xcodebuild test -project MatterLab.xcodeproj -scheme MatterLab -quiet \
    -destination "platform=iOS Simulator,name=${1:-iPhone 17}" ${RESULTS:+-resultBundlePath "$RESULTS"}
