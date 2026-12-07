# TimePop

Big, unmissable full-screen calendar & reminder alerts for macOS — on every display, right on time (10 / 5 / 0 min).

TimePop is a lightweight menu bar app. It watches your macOS Calendar and Reminders and dims **every connected display** with a centered alert panel when schedules become due. Simultaneous alerts appear as separate cards on the same screen.

> [한국어 안내는 아래에 있습니다.](#한국어)

## Features

- **Staged alerts** — 10 min before, 5 min before and at start time (configurable)
- **Every display** — one full-screen board per monitor; actions are synchronized across displays
- **Centered presentation** — dimmed background, a panel sized to the initial content, and overlay scrolling only when the list overflows
- **Multiple alerts** — independent cards; new arrivals preserve existing card positions, scroll and keyboard focus
- **Live countdown badge** — blue (> 5 min) → orange (≤ 5 min) → red (started)
- **One-click join** — detects Google Meet, Zoom, Teams and Webex links
- **Snooze** — remind again in 5 minutes (configurable); reservations survive app restarts and are rechecked against the original item before display
- **Reminders support** — reminders with a due time get the same popup
- **Menu bar** — next event countdown and today's remaining schedule
- **Calendar selection** — select calendars by account in settings; only selected calendars trigger event alerts, and choices survive restarts
- **Per-occurrence mute** — turn off the remaining alerts for one occurrence, including after restarting; later recurring occurrences are unaffected
- Skips all-day events, declined events and birthday calendars; deduplicates repeated query results while keeping separate events with the same title and time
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

Menu bar icon → **설정… (Settings)** to select calendars, alert times, snooze interval, displays and reminders. Select calendars and choose **저장 (Save)** to apply immediately. Selecting none disables calendar event alerts; reminders use their own setting.

Until the first selection is saved, existing exclusion-based settings remain in effect. After saving, new calendars are not selected automatically. Temporarily unavailable selections are preserved and identified in settings.

For advanced configuration, use **설정 파일 열기 (Open settings file)** or edit `~/Library/Application Support/TimePop/config.json`. File edits apply within 15 seconds. Invalid files keep the last valid settings; an invalid file at startup disables calendar event alerts until repaired.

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
| `alertMinutesBefore` | Minutes before start (`0` = at start, maximum 10,080 / 7 days); invalid values are ignored, duplicates removed, and no valid values falls back to `[0]` |
| `snoozeMinutes` | Snooze interval, limited to 1–1,440 minutes |
| `selectedCalendarIDs` | Calendar identifiers selected in settings; omitted / `null` = legacy exclusion rules, `[]` = no calendar event alerts |
| `excludedCalendars` | Reminder list names to ignore; also applies to calendars until an explicit calendar selection is saved |
| `showOnAllDisplays` | `false` = only the display under the mouse pointer |
| `includeReminders` | Alert for reminders with a due time |
| `skipDeclined` | Ignore events you declined |

Log: `~/Library/Logs/TimePop.log`

Alert history, snooze reservations and per-occurrence mutes: `~/Library/Application Support/TimePop/alerts.json`.
Only item identifiers and scheduling state are stored there, not event titles or notes. A changed start time cancels the old snooze and follows the updated schedule. A deleted, canceled, completed, or excluded item is removed from pending snoozes. Normal late alerts and overdue snoozes have a two-minute grace period; snoozes can explicitly be scheduled after an event starts.

Starting with 0.3.1, the running app writes a local `diagnostics.json` in the same directory, periodically while it runs and when notification state changes. It includes permission state, selected/available calendar counts, today's event times and exclusion flags, the last poll time and delivery counts. Titles, notes, meeting links, account names and item identifiers are omitted. This helps distinguish a failed lookup from a timer or presentation problem; startup permission logs alone do not establish ongoing alert health.

The first upgrade to identifier-based alert history may repeat a previously shown alert once. The old title-based history cannot reliably distinguish separate events and is not imported; existing settings are preserved.

## Alert screen

The panel is centered horizontally and vertically. Its initial height follows the number of alerts (up to three cards within the screen limit), then stays fixed while open so new arrivals do not move existing controls. The background dims the desktop instead of filling it with white. A scrollbar is enabled only for overflowing content and overlays the list without changing its width. macOS Reduce Transparency uses an opaque dark backdrop.

Close the screen with **화면 닫기** or **Esc**. Remaining scheduled stages still fire, and pending cards can be reopened from **알림 N개 다시 보기** in the menu bar. A new alert opens the screen again when hidden; when already visible, it appends to the existing board and announces its title and start/deadline status without taking focus again.

Use **회의 참여** to open a detected meeting link. A successful open hides all alert screens and preserves other pending cards; it does not assume actual attendance or cancel later stages. A failed open keeps the card and displays an error. **자세히** shows full notes and URLs. **이 일정 알림 끄기** stops only the current occurrence's remaining alerts and snoozes; it does not modify the source event or complete a reminder.

Handled cards leave a disabled placeholder while the board is open so other buttons do not move. Closing and reopening the board removes these placeholders. The hidden card list is held only for the current app session; snoozes and per-occurrence mutes are persisted separately.

Open **알림 상태… (Alert status)** from the menu bar to inspect upcoming schedules and muted occurrences. The window distinguishes missing permission, calendar deselection, per-occurrence mute, snooze, all-day/declined exclusions and elapsed stages. It shows the calendar and account alongside each title. **꺼둔 알림만 보기** filters muted occurrences, and **다시 켜기** restores only that occurrence's future alert stages. Already elapsed stages are marked handled, so restoring does not replay them. A failed save leaves the occurrence muted. Calendar selection and permission must allow the item before it can be restored. Deselecting a calendar cancels its snoozes while retaining per-occurrence mutes and delivered-stage history, so selecting it again does not replay old stages. Presentation mode hides titles/calendar names and disables restoration until normal mode.

**30초 후 테스트 알림** schedules one local preview through the regular scheduler, without creating a Calendar event. The current meeting/presentation mode also applies. Repeating the test replaces the previous scheduled test. Tests are held by the current running app and are canceled after restarting; real-item snoozes and mutes remain persistent.

Use **알림 모드** in the menu bar to choose **회의 모드** or **발표 모드** for 15/30/60/120 minutes. Both disable sound and automatic app activation. Meeting mode shows a small notification on one display; new arrivals preserve the selected alert and action target. **전체 보기** explicitly expands the board on that display only.

Presentation mode hides titles in notifications, the menu bar and schedule menus by default. **발표 알림 표시** can explicitly designate a display for notification details; TimePop does not detect whether that display is shared. If it disconnects, notification details are hidden on the fallback display, including when the board was expanded. Hidden notifications offer **전체 N분 뒤 다시 알림** and close; other pending alerts stay available in the menu bar.

The mode and its end time are stored in `~/Library/Application Support/TimePop/mode.json`. Restarting does not extend the selected duration. When a mode ends, existing notifications close and remain pending for manual reopening; subsequent alerts use normal mode. Automatic meeting/presentation detection remains future work.

## Development

Run `bash scripts/test.sh` for scheduling, persistence, configuration and meeting-link regression tests. Tests use virtual schedules and temporary files; they do not launch the app, access Calendar/Reminders, or change user settings. Building a binary does not install or restart the running app.

In a macOS GUI session, `bash scripts/test-settings-ui.sh` checks the settings controls using fixture calendars and in-memory save callbacks. Optionally pass an absolute PNG path to render a preview; the fixture window is briefly drawn behind other apps without activation. No EventKit or real user settings are used.

`bash scripts/test-alert-ui.sh` checks the full-screen board, compact modes, redaction and mode menus with virtual schedules/displays and fake link actions. Optionally pass an absolute output directory for PNG previews. Preview rendering briefly orders a fixture window behind other apps; tests never open real meeting links, request calendar permissions or restart the installed app.

Run `bash scripts/check-running.sh` for a read-only check of the installed version, signature, running login agent, executable path and startup permission logs. See [validation results and remaining real-use checks (Korean)](docs/VALIDATION.md) for the exact scope and unverified scenarios.

## Roadmap

See the [detailed update plan (Korean)](docs/ROADMAP.md) for full-screen alerts, simultaneous alerts, calendar selection, and meeting/presentation modes.

- [x] Calendar selection — show event alerts only for selected calendars and persist the selection across restarts
- [x] Settings window (calendars, alert times, snooze interval, displays, reminders)
- [x] Full-screen cards, simultaneous alerts, stable new arrivals and per-occurrence controls
- [x] Alert status and per-occurrence recovery with save-failure handling
- [x] Manual meeting/presentation modes with timed return, compact alerts and presentation redaction
- [ ] Supported-app meeting/presentation detection
- [ ] Sound selection in settings
- [ ] English UI (currently Korean)
- [ ] Notarized release & Homebrew Cask
- [ ] App icon

## License

[MIT](LICENSE)

---

## 한국어

**타임팝(TimePop)** — 시간 되면 화면으로 알려주는 맥 일정 알림 앱.

macOS 캘린더·미리알림 일정을 **10분 전 / 5분 전 / 정각**에 **모니터별 전체화면 하나**에서 보여줍니다. 여러 일정은 개별 카드로 표시하며, 새 알림이 와도 보고 있던 카드·스크롤·버튼 위치를 유지합니다.

배경은 작업 화면을 어둡게 낮추고, 알림 영역을 화면의 **가로·세로 중앙**에 표시합니다. 처음 표시한 일정 수에 맞춰 영역 높이를 정하며, 내용이 넘칠 때만 오버레이 스크롤바를 사용합니다.

- 구글 캘린더: macOS 캘린더 앱에 구글 계정 추가하면 자동 연동
- 구글 할 일: Apple 미리알림으로 동기화하면 시간 지정 할 일도 알림
- 회의 링크(Meet·Zoom·Teams·Webex) 감지 → '회의 참여' 버튼
- 종일·거절·생일 일정 제외, 동일 조회 결과는 중복 제거하고 제목·시각이 같은 별개 일정은 구분
- 다시 알림 예약은 재시작 후에도 유지하고, 표시 전에 원본 일정의 변경·취소·완료 여부 확인
- 계정별 캘린더 선택: 선택한 캘린더의 일정만 알림 표시, 선택 내용은 재시작 후에도 유지

### 설치

```bash
git clone https://github.com/chiphy77/TimePop.git
cd TimePop
./scripts/install.sh
```

캘린더·미리알림 접근 요청 시 **허용**. 로그인 시 자동 실행됩니다.

### 설정

메뉴바 아이콘 → **설정…** → 알림 받을 캘린더 선택 → **저장**. 선택한 캘린더의 일정만 알림을 표시하며, 모두 해제하면 캘린더 일정 알림이 꺼집니다. 미리알림은 별도 설정입니다.

처음 저장하기 전에는 기존 제외 설정을 유지합니다. 저장 후 새로 추가된 캘린더는 자동 선택하지 않습니다. 일시적으로 찾을 수 없는 캘린더의 선택은 유지하며 설정 화면에 개수를 표시합니다.

**설정 파일 열기**로 `config.json`을 직접 수정할 수도 있습니다(15초 내 반영). 잘못된 파일을 읽으면 실행 중에는 이전 설정을 유지하고, 시작 시 읽기 실패하면 캘린더 일정 알림을 중지합니다. 설정 창을 연 뒤 외부에서 파일을 변경하면 덮어쓰지 않고 다시 불러오도록 안내합니다.

알림 시점은 0~10,080분(7일), 다시 알림은 1~1,440분(24시간) 범위입니다. 유효한 알림 시점이 없으면 정각 알림을 사용합니다. 다시 알림 대기 중에는 같은 일정의 정규 알림을 중복 표시하지 않습니다.

새 식별 방식으로 처음 업데이트하면 이미 본 알림이 한 번 더 표시될 수 있습니다. 기존 설정은 유지됩니다. 절전·종료 등으로 다시 알림 시각이 2분 넘게 지난 예약은 만료됩니다.

### 전체화면 알림 사용

| 버튼 | 동작 |
|---|---|
| 회의 참여 | 링크가 열리면 모든 알림 화면을 내리고 다른 미처리 알림은 보존. 이후 정규 알림은 유지 |
| 5분 뒤 다시 알림 | 해당 일정만 다시 예약. 예정 시각과 시작·마감 시각을 넘기는지 버튼 아래에서 미리 확인 |
| 이 일정 알림 끄기 | 이번 회차의 남은 알림과 다시 알림 중지. 원본 일정·할 일 완료 상태와 다음 반복 회차에는 영향 없음 |
| 자세히 | 전체 제목·메모·회의 주소 확인 |
| 화면 닫기 / Esc | 화면만 닫기. 메뉴바의 ‘알림 N개 다시 보기’로 다시 열 수 있으며 다음 알림도 유지 |

처리한 카드는 다른 버튼의 위치를 유지하도록 비활성 자리로 남습니다. 화면을 닫았다 다시 열면 정리됩니다. 숨긴 카드 목록은 현재 실행 중에만 유지하며, 다시 알림 예약과 이번 회차 알림 끄기는 재시작 후에도 유지됩니다.

### 알림 상태 확인과 다시 켜기

메뉴바 → **알림 상태…**에서 오늘부터 7일간 조회된 일정과 꺼둔 알림을 확인합니다. 일정별로 제목·계정·캘린더·시각·알림 상태를 함께 보여줍니다. 권한 부족, 캘린더 선택 해제, 개별 알림 끄기, 다시 알림 예약, 종일·거절 일정 제외, 남은 알림 없음이 구분됩니다.

**꺼둔 알림만 보기** → 해당 일정의 **다시 켜기**를 누르면 이번 회차의 앞으로 남은 알림만 복구합니다. 이미 지난 알림을 한꺼번에 다시 띄우지 않습니다. 캘린더 선택·권한 문제가 있으면 이를 먼저 해결하도록 안내하며, 저장 실패 시 기존 알림 끄기 상태를 유지합니다. 원본 일정과 다른 회차는 변경하지 않습니다.

발표 모드에서는 이 창에서도 제목·계정·캘린더를 숨기고 복구를 비활성화합니다. **30초 후 테스트 알림**으로 원본 캘린더에 일정을 추가하지 않고 예약·표시 경로를 확인할 수 있습니다. 현재 알림 모드를 따르며, 테스트를 반복하면 이전 예약을 대체합니다. 테스트 예약은 앱 재시작 후 취소됩니다.

메뉴바의 **테스트 알림 3개 보기**로 동시 일정과 예정된 할 일을 확인할 수 있습니다. 선택한 알림 모드도 적용됩니다.

### 회의·발표 모드

메뉴바 → **알림 모드** → **회의 모드 / 발표 모드** → **15분·30분·1시간·2시간** 중 선택합니다. 메뉴바에 모드와 남은 시간이 표시됩니다.

| 모드 | 알림 표시 |
|---|---|
| 일반 | 설정한 모니터의 전체화면 알림 |
| 회의 | 한 화면의 작은 알림. 참여·다시 알림·전체 보기 제공 |
| 발표 | 기본은 제목·내용을 숨긴 작은 알림. 메뉴바와 일정 목록의 제목도 숨김 |

회의·발표 모드에서는 알림음과 자동 포커스 전환을 끕니다. 새 알림이 와도 읽던 일정과 버튼의 대상은 유지하고 개수로 추가 도착을 안내합니다. **전체 보기**를 직접 누르면 해당 화면에서만 전체화면을 엽니다.

발표 중 내용을 보고 싶으면 **발표 알림 표시**에서 화면을 직접 지정합니다. 지정 화면에는 내용이 표시되며 화면 공유 여부는 자동 확인하지 않습니다. 지정 화면이 사라지면 다른 화면에서는 내용을 숨깁니다. 내용 숨김 상태의 **전체 N분 뒤 다시 알림**은 대기 중인 모든 알림에 적용됩니다.

유지 시간이 끝나거나 **일반 모드로 전환**을 누르면 임시 모드를 종료합니다. 기존 알림 화면은 닫고 미처리 알림은 메뉴바에 보존합니다. 다음 알림부터 일반 모드로 표시하며, 만료만으로 기존 알림을 갑자기 전체화면으로 확대하지 않습니다. 모드와 종료 시각은 별도 `mode.json`에 저장해 재시작 후에도 남은 시간을 유지합니다. 회의 참석·발표·화면 공유 자동 감지는 향후 계획입니다.

### 향후 계획

[상세 업데이트 기획안](docs/ROADMAP.md)에 전체화면·다중 알림, 캘린더 선택, 회의·발표 모드와 구현·검증 순서를 정리했습니다.

[검증 기록과 실사용 확인 절차](docs/VALIDATION.md)에서 자동 검증·실행 상태 확인 결과와 아직 남은 실제 회의·화면 공유 검증을 구분합니다.

- [x] **알림 캘린더 선택** — 설정 화면에서 선택한 캘린더의 일정만 알림 표시. 모두 해제하면 캘린더 일정 알림 중지. 선택 내용은 앱 재시작 후에도 유지.
- [x] **수동 회의·발표 모드** — 작은 알림, 발표 내용 숨김·지정 화면, 유지 시간과 자동 종료.
- [x] **알림 상태와 복구** — 표시되지 않는 이유 확인, 꺼둔 회차만 다시 켜기, 지난 단계 재표시 방지.
- [ ] **자동 감지** — 사용하는 회의·발표 앱의 지원 가능성과 정확도를 검증한 후 적용.
