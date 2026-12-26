#!/bin/sh
# Builds the emulator core and its tests, and runs them. No firmware needed.
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product ipodsim
swift test
