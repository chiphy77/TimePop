#!/bin/bash
# Requires a macOS GUI session. Uses fake schedules/displays and fake link actions.
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/timepop-alert-ui-tests.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT

swiftc -swift-version 5 -O -parse-as-library \
  -module-cache-path "$TEST_DIR/module-cache" \
  Sources/Configuration.swift Sources/AlertScheduling.swift Sources/AlertInbox.swift \
  Sources/AlertMode.swift Sources/CompactAlert.swift Sources/AlertModeMenu.swift \
  Sources/AlertStatus.swift Sources/AlertStatusWindowController.swift \
  Sources/AlertItem.swift Sources/AlertFormatting.swift Sources/AlertDashboard.swift Sources/AlertPresenter.swift \
  Tests/AlertDashboardTests.swift -framework Cocoa -o "$TEST_DIR/TimePopAlertTests"
"$TEST_DIR/TimePopAlertTests" "$@"
