# TimePop

Big, unmissable calendar & reminder popups for macOS — on every display, right on time (10 / 5 / 0 min).

TimePop is a lightweight menu bar app. It watches your macOS Calendar and Reminders and, when an event is about to start, pops a large alert in the center of **every connected display** that stays until you dismiss it.

> [한국어 안내는 아래에 있습니다.](#한국어)

## Features

- **Staged alerts** — 10 min before, 5 min before and at start time (configurable)
- **Every display** — same popup on all monitors; dismiss one, all close
- **Live countdown badge** — blue (> 5 min) → orange (≤ 5 min) → red (started)
- **One-click join** — detects Google Meet, Zoom, Teams and Webex links
- **Snooze** — remind again in 5 minutes (configurable)
- **Reminders support** — reminders with a due time get the same popup
- **Menu bar** — next event countdown and today's remaining schedule
- Skips all-day events, declined events, birthday calendars and duplicate events
- 100% local: reads Calendar/Reminders via EventKit, no network, no account

Works with any account synced to the macOS Calendar app (Google, iCloud, Exchange, CalDAV).
**Google Tasks** appear once they are synced to Apple Reminders.

## Requirements

- macOS 14 Sonoma or later (Apple Silicon or Intel)
- Xcode Command Line Tools (`xcode-select --install`) to build from source

## Install

```bash
git clone https://github.com/chiphy77/TimePop.git
cd TimePop
./scripts/install.sh
```

Allow **Calendar** and **Reminders** access when macOS asks. TimePop starts automatically at login.

Uninstall: `./scripts/uninstall.sh`

## Configuration

Menu bar icon → **설정 파일 열기 (Open settings file)**, or edit
`~/Library/Application Support/TimePop/config.json`. Changes apply within 15 seconds.

```json
{
  "alertMinutesBefore": [10, 5, 0],
  "snoozeMinutes": 5,
  "excludedCalendars": ["Holidays in South Korea"],
  "showOnAllDisplays": true,
  "includeReminders": true,
  "skipDeclined": true
}
```

| Key | Description |
|---|---|
| `alertMinutesBefore` | Minutes before start to show alerts (`0` = at start) |
| `snoozeMinutes` | Snooze interval |
| `excludedCalendars` | Calendar / reminder list names to ignore |
| `showOnAllDisplays` | `false` = only the display under the mouse pointer |
| `includeReminders` | Alert for reminders with a due time |
| `skipDeclined` | Ignore events you declined |

Log: `~/Library/Logs/TimePop.log`

## Roadmap

- [ ] Settings window (calendar picker, alert times, sounds)
- [ ] English UI (currently Korean)
- [ ] Notarized release & Homebrew Cask
- [ ] App icon

## License

[MIT](LICENSE)

---

## 한국어

**타임팝(TimePop)** — 시간 되면 화면으로 알려주는 맥 일정 알림 앱.

macOS 캘린더·미리알림 일정을 **10분 전 / 5분 전 / 정각**에 **모든 모니터 중앙**에 큰 팝업으로 띄웁니다. 확인을 누를 때까지 사라지지 않습니다.

- 구글 캘린더: macOS 캘린더 앱에 구글 계정 추가하면 자동 연동
- 구글 할 일: Apple 미리알림으로 동기화하면 시간 지정 할 일도 알림
- 회의 링크(Meet·Zoom·Teams·Webex) 감지 → '회의 참여' 버튼
- 종일·거절·생일 일정 제외, 같은 일정 중복 표시 안 함

### 설치

```bash
git clone https://github.com/chiphy77/TimePop.git
cd TimePop
./scripts/install.sh
```

캘린더·미리알림 접근 요청 시 **허용**. 로그인 시 자동 실행됩니다.

### 설정

메뉴바 아이콘 → **설정 파일 열기** → `config.json` 수정 (15초 내 자동 반영).
