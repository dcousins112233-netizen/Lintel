#!/bin/bash
# Checks how typed events are read. Doesn't build, install or change the app.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 -O -target "$(uname -m)-apple-macos26.0" Tests/main.swift Sources/EventParser.swift -o build/tests
time build/tests
