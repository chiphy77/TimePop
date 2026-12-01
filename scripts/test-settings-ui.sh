#!/bin/bash
# Requires a macOS GUI session. No EventKit, app activation, or real settings writes.
set -euo pipefail
cd "$(dirname "$0")/.."

TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/timepop-ui-tests.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT

swiftc -swift-version 5 -O -parse-as-library \
  -module-cache-path "$TEST_DIR/module-cache" \
  Sources/Configuration.swift Sources/ConfigurationFile.swift Sources/CalendarSelection.swift \
  Sources/SettingsWindowController.swift Tests/SettingsWindowTests.swift \
  -framework Cocoa -o "$TEST_DIR/TimePopSettingsTests"
"$TEST_DIR/TimePopSettingsTests" "$@"
