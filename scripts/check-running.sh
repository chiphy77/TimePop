#!/bin/bash
# Read-only check of the installed app and its registered login agent.
# Does not open calendars, change settings, restart the app, or trigger alerts.
set -euo pipefail
cd "$(dirname "$0")/.."

LABEL=io.github.chiphy77.timepop
DEST="$HOME/Applications/TimePop.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/TimePop.log"
SOURCE="$PWD/build/TimePop.app"

[ -d "$DEST" ] && [ -f "$PLIST" ]
/usr/bin/codesign --verify --deep --strict "$DEST"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$DEST/Contents/Info.plist")
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist")" = "$LABEL" ]
PROGRAM=$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "$PLIST")
[ "$PROGRAM" = "$DEST/Contents/MacOS/TimePop" ]
SERVICE=$(/bin/launchctl print "gui/$(id -u)/$LABEL")
printf '%s\n' "$SERVICE" | /usr/bin/awk '$1 == "state" && $3 == "running" {found=1} END {exit !found}'
PID=$(printf '%s\n' "$SERVICE" | /usr/bin/awk '$1 == "pid" && $2 == "=" {print $3; exit}')
[[ "$PID" =~ ^[0-9]+$ ]]
COMMAND=$(/bin/ps -ww -p "$PID" -o command=)
[ "$COMMAND" = "$PROGRAM" ]

printf 'Installed version: %s (build %s)\n' "$VERSION" "$BUILD"
printf 'Signature: valid\nLaunchAgent: running\nRunning PID: %s\n' "$PID"
printf 'Executable path: matches registered app\n'
printf 'Architectures: %s\n' "$(/usr/bin/lipo -archs "$PROGRAM")"
if [ -f "$SOURCE/Contents/MacOS/TimePop" ]; then
  /usr/bin/cmp -s "$SOURCE/Contents/MacOS/TimePop" "$PROGRAM"
  printf 'Workspace build: identical to installed executable\n'
else
  printf 'Workspace build: unavailable; comparison skipped\n'
fi
if [ -f "$LOG" ]; then
  printf 'Latest startup / permission log entries:\n'
  # Include only allowlisted lines after the latest startup, never event titles.
  /usr/bin/awk '
    /TimePop 시작/ {entries=""}
    /TimePop 시작|캘린더 권한:|미리알림 권한:|설정 파일 오류|저장 실패|복원 실패/ {entries=entries $0 "\n"}
    END {printf "%s", entries}
  ' "$LOG"
fi
printf 'Check finished: app and user settings were not modified.\n'
