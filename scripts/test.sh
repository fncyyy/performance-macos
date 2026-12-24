#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Command Line Tools may put swift-testing outside SwiftPM's plugin search path.
plugin="$(xcode-select -p)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ -f "$plugin" ]]; then
    exec swift test -Xswiftc -load-plugin-library -Xswiftc "$plugin" "$@"
fi
exec swift test "$@"
