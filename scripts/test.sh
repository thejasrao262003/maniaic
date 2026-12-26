#!/bin/bash
# Runs the unit tests. The Command Line Tools don't always find their own test macros, so point at them.
set -euo pipefail
cd "$(dirname "$0")/.."
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$plugins" ]; then swift test -Xswiftc -plugin-path -Xswiftc "$plugins" "$@"; else swift test "$@"; fi
