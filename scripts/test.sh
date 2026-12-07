#!/bin/bash
# Pure scheduling tests: no EventKit access, app launch, or user settings changes.
set -euo pipefail
cd "$(dirname "$0")/.."

TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/timepop-tests.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT

swiftc -swift-version 5 -O -parse-as-library \
  -module-cache-path "$TEST_DIR/module-cache" \
  Sources/Configuration.swift Sources/ConfigurationFile.swift Sources/CalendarSelection.swift \
  Sources/AlertScheduling.swift Sources/AlertInbox.swift Sources/MeetingLinks.swift Sources/AlertMode.swift Sources/AlertStatus.swift \
  Tests/AlertSchedulingTests.swift -o "$TEST_DIR/TimePopTests"
"$TEST_DIR/TimePopTests"
