#!/bin/bash
# Stop and remove TimePop (settings in ~/Library/Application Support/TimePop are kept)
set -uo pipefail
LABEL="io.github.chiphy77.timepop"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/TimePop.app"
echo "TimePop removed."
