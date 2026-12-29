#!/usr/bin/env bash
# Swift Testing ships with both Xcode 16+ and recent Command Line Tools.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEV="$(xcode-select -p)"
FLAGS=(--package-path "$ROOT" --disable-xctest --enable-swift-testing)
FRAMEWORKS="$DEV/Library/Developer/Frameworks"
if [[ -d "$FRAMEWORKS/Testing.framework" && ! -d "$FRAMEWORKS/XCTest.framework" ]]; then
  # CLT omits Xcode's platform search paths and the Foundation testing overlay.
  FLAGS+=(-Xswiftc "-F$FRAMEWORKS" -Xlinker -F"$FRAMEWORKS"
          -Xlinker -rpath -Xlinker "$FRAMEWORKS"
          -Xswiftc -plugin-path -Xswiftc "$DEV/usr/lib/swift/host/plugins/testing"
          -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays)
fi
exec swift test "${FLAGS[@]}" "$@"
