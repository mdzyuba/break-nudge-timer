#!/bin/bash
# build.sh — generates the Xcode project and builds the Release app.
#
# Usage:
#   Scripts/build.sh
#
# Requires Xcode and xcodegen. Set DEVELOPER_DIR to use an Xcode outside /Applications.

set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Build/Products/Release/BreakNudgeTimer.app"

if ! command -v xcodegen >/dev/null; then
    echo "error: xcodegen not found. Install it with: brew install xcodegen" >&2
    exit 1
fi

# xcodebuild needs full Xcode; if only the Command Line Tools are selected, use Xcode for this build.
if [ -z "${DEVELOPER_DIR:-}" ] && [[ "$(xcode-select -p 2>/dev/null)" != *.app/* ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    if [ ! -d "$DEVELOPER_DIR" ]; then
        echo "error: Xcode not found in /Applications. Install it or set DEVELOPER_DIR." >&2
        exit 1
    fi
fi

xcodegen generate
xcodebuild -project BreakNudgeTimer.xcodeproj -scheme BreakNudgeTimer \
    -configuration Release -derivedDataPath ./build build

echo
echo "Built: $PWD/$APP"
echo "Install with: cp -R \"$PWD/$APP\" /Applications/"
