import Cocoa

private struct DashboardFailure: Error, CustomStringConvertible {
    let description: String
}

private func verify(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw DashboardFailure(description: message) }
}

private func allViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { allViews($0) } }

private func find<T: NSView>(_ id: String, in view: NSView, as type: T.Type) throws -> T {
    guard let result = allViews(view).first(where: { $0.identifier?.rawValue == id }) as? T else {
        throw DashboardFailure(description: "컨트롤 없음: \(id)")
    }
    return result
}

private final class DashboardFixture {
    var now = Date(timeIntervalSince1970: 1_796_088_600)
    var displays = [
        AlertDisplay(id: "left", frame: NSRect(x: 0, y: 0, width: 1280, height: 800), containsMouse: true),
        AlertDisplay(id: "right", frame: NSRect(x: 1280, y: 0, width: 1280, height: 800), containsMouse: false)
    ]
    var activations = 0
    var openSucceeds = true
    var opened: [URL] = []
    var snoozed: [(String, Date)] = []
    var muted: [String] = []
    lazy var presenter: AlertPresenter = {
        let presenter = AlertPresenter(displays: { [unowned self] in self.displays }, now: { [unowned self] in self.now },
            activate: { [unowned self] in self.activations += 1 }, openURL: { [unowned self] url in
                self.opened.append(url)
                return self.openSucceeds
            }, orderWindows: false)
        presenter.onSnooze = { [unowned self] item, due in self.snoozed.append((item.key, due)) }
        presenter.onMute = { [unowned self] item in self.muted.append(item.key) }
        return presenter
    }()

    func item(_ id: String, title: String = "주간 업무 회의", offset: TimeInterval = 0, reminder: Bool = false) -> AlertItem {
        AlertItem(reference: AlertReference(kind: reminder ? .reminder : .event, calendarID: "fixture", itemID: id, occurrence: nil),
                  title: title, start: now.addingTimeInterval(offset), end: reminder ? nil : now.addingTimeInterval(offset + 1800),
                  location: reminder ? nil : "본사 3층 회의실", notes: "긴 설명은 자세히에서 확인합니다.\n개인 캘린더에 접근하지 않는 가상 알림입니다.",
                  meetingURL: reminder ? nil : URL(string: "https://meet.google.com/abc-defg-hij"),
                  calendarName: reminder ? "개인 할 일" : "회사업무", color: reminder ? .systemOrange : .systemBlue,
                  isReminder: reminder, eventID: nil)
    }
}

private final class AlertStatusFixture {
    var now = Date(timeIntervalSince1970: 1_796_088_600)
    var config = Config()
    var scheduler = AlertScheduler()
    var sources: [AlertStatusSource] = []
    var eventAccess = true
    var reminderAccess = true
    var redacted = false
    var failSave = false
    var restored: [AlertReference] = []
    var permissionRequests: [Bool] = []
    var testRequests = 0
    var settingsRequests = 0

    init() {
        config.selectedCalendarIDs = ["work"]
        for (id, calendar, title, offset) in [("a", "work", "고객 미팅", 600.0), ("b", "work", "보고서 제출", 3600.0), ("c", "personal", "개인 일정", 7200.0)] {
            let alert = ScheduledAlert(reference: AlertReference(kind: .event, calendarID: calendar, itemID: id, occurrence: nil), start: now.addingTimeInterval(offset))
            sources.append(AlertStatusSource(alert: alert, title: title, calendar: calendar == "work" ? "회사업무" : "개인 캘린더", account: "가상 계정", available: true))
        }
        scheduler.mute(sources[0].alert)
        scheduler.mute(sources[2].alert)
    }

    func snapshot() -> AlertStatusSnapshot {
        AlertStatusSnapshot(rows: sources.map { AlertStatusRow.make(source: $0, config: config, state: scheduler.state,
            eventsAccess: eventAccess, remindersAccess: reminderAccess, now: now) }, eventsAccess: eventAccess,
            remindersAccess: reminderAccess, includesReminders: config.includeReminders, selectedCalendars: config.selectedCalendarIDs?.count ?? 0,
            unavailableCalendars: 0, lastTickAt: now, modeLabel: redacted ? "발표 모드" : "일반 모드", redacted: redacted)
    }

    func controller() -> AlertStatusWindowController {
        AlertStatusWindowController(loadSnapshot: { [unowned self] in self.snapshot() }, restoreAlert: { [unowned self] reference in
            if self.failSave { throw AlertRestoreError.saving }
            guard self.scheduler.unmute(reference, now: self.now, offsets: self.config.alertMinutesBefore) else { throw AlertRestoreError.unavailable }
            self.restored.append(reference)
        }, openSettings: { [unowned self] in self.settingsRequests += 1 },
           openPermissions: { [unowned self] in self.permissionRequests.append($0) },
           scheduleTest: { [unowned self] in self.testRequests += 1 })
    }
}

@main
struct AlertDashboardTests {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .aqua)
        let tests: [(String, () throws -> Void)] = [
            ("동시 알림은 모니터마다 전체화면 하나에 표시", simultaneous),
            ("새 알림 도착 시 카드·버튼·키보드 포커스 유지", stableArrival),
            ("스크롤 중 새 알림 도착 시 위치 유지", stableScroll),
            ("같은 일정의 다음 단계는 기존 카드에서 갱신", stageUpdate),
            ("다시 알림은 한 번 예약하고 모든 모니터에 반영", snooze),
            ("개별 처리 후 남은 카드 위치 유지", mute),
            ("회의 링크 실패 시 유지, 성공 시 남은 일정 보존", joining),
            ("화면 닫기와 다시 보기, 새 알림 재표시", hideAndReopen),
            ("모니터 연결 해제와 단일 표시 화면 유지", displayChanges),
            ("작은 화면에서 주요 행동이 잘리지 않음", compactLayout),
            ("시작·마감 상태를 문자로 구분", statusLabels),
            ("밝은·어두운 회색 배경에서 글자 대비 확보", statusContrast),
            ("큰 화면에서 알림 영역의 가로·세로 중앙 배치", centeredPanel),
            ("내용이 넘칠 때만 오버레이 스크롤 사용", conditionalScrolling),
            ("회의 모드는 한 화면 작은 알림과 포커스 유지", meetingMode),
            ("작은 알림의 새 도착과 선택 대상 유지", compactArrival),
            ("발표 모드는 전체화면을 닫고 제목·접근성 내용 숨김", presentationRedaction),
            ("내용 숨김에서 전체 다시 알림과 중복 처리 방지", redactedSnooze),
            ("발표 지정 화면과 명시적 전체 보기", designatedPresentation),
            ("발표 지정 화면 연결 해제 시 전체 보기에서도 내용 숨김", presentationDisconnect),
            ("모드 종료 시 미처리 보존과 다음 알림 일반 표시", modeEnding),
            ("작은 알림의 닫기·재열기와 버튼 배치", compactReopen),
            ("메뉴의 유지 시간과 표시 화면 선택 동작", modeMenu),
            ("알림 상태 창에서 선택 해제와 개별 끄기 구분", statusWindowReasons),
            ("꺼둔 알림 필터와 한 일정만 복구", statusWindowRestore),
            ("복구 저장 실패를 성공으로 안내하지 않음", statusWindowSaveFailure),
            ("발표 상태 창의 제목·캘린더 숨김과 복구 차단", statusWindowPrivacy),
            ("권한 확인 버튼과 빈 목록 안내", statusWindowPermissions),
            ("최소 창 크기에서 상태·행동 컨트롤 배치", statusWindowLayout),
            ("예약 테스트 버튼과 원본 일정 변경 없는 안내", statusWindowTest),
            ("상태 갱신 후 예전 버튼이 다른 일정을 바꾸지 않음", statusWindowStaleAction),
            ("복구·정각 표시·다시 알림·상태 복원 통합", restoredDeliveryIntegration)
        ]
        for (name, test) in tests { try test(); print("PASS \(name)") }
        if CommandLine.arguments.count > 1 { try previews(directory: CommandLine.arguments[1]) }
        print("\(tests.count)개 알림 UI 시나리오 통과 (가상 일정·모니터, 외부 앱 실행 없음)")
    }

    static func simultaneous() throws {
        let f = DashboardFixture()
        let a = f.item("a"), b = f.item("b", title: "고객 미팅")
        f.presenter.receive([a, b])
        try verify(f.presenter.windows.count == 2 && f.activations == 1, "초기 표시는 한 번 활성화하고 화면별 창 하나")
        for display in f.displays {
            let controller = f.presenter.windows[display.id]!
            try verify(controller.window?.frame == display.frame, "모니터 전체 영역 사용")
            try verify(controller.dashboard.cards.count == 2, "동시 일정 구별")
            try verify(controller.window?.defaultButtonCell == nil, "자동 기본 버튼으로 일정이 처리되지 않음")
        }
    }

    static func stableArrival() throws {
        let f = DashboardFixture()
        let a = f.item("a"), b = f.item("b", title: "고객 미팅")
        f.presenter.receive([a, b])
        let window = f.presenter.windows["left"]!
        let card = window.dashboard.cards[a.key]!
        let button = try find("details", in: card, as: NSButton.self)
        let original = button.convert(button.bounds, to: window.dashboard)
        let responder = window.window?.firstResponder
        f.presenter.receive([f.item("new", title: "더 먼저 시작하는 새 일정", offset: -60)])
        try verify(window === f.presenter.windows["left"], "기존 창을 교체하지 않음")
        try verify(card === window.dashboard.cards[a.key], "기존 카드를 재생성하지 않음")
        try verify(original == button.convert(button.bounds, to: window.dashboard), "스크롤바 발생으로도 버튼 위치가 변하지 않음")
        try verify(window.window?.firstResponder === responder && f.activations == 1, "새 알림이 포커스를 가져가지 않음")
        try verify(f.presenter.orderedItems.last?.reference.itemID == "new", "읽던 순서를 바꾸지 않고 아래에 추가")
        let announcement = try find("incoming-message", in: window.dashboard, as: NSTextField.self)
        try verify(announcement.stringValue.contains("1분 경과"), "새 알림의 제목뿐 아니라 시작 상태도 바로 표시")
    }

    static func stableScroll() throws {
        let f = DashboardFixture()
        f.presenter.receive((0..<10).map { f.item("item-\($0)", title: "일정 \($0)") })
        let board = f.presenter.windows["left"]!.dashboard
        board.scrollView.contentView.scroll(to: NSPoint(x: 0, y: 400))
        board.scrollView.reflectScrolledClipView(board.scrollView.contentView)
        let before = board.scrollView.contentView.bounds.origin
        f.presenter.receive([f.item("new", offset: 300)])
        try verify(before.y > 0 && board.scrollView.contentView.bounds.origin == before, "새 카드가 추가되어도 스크롤 위치 유지")
        let overflow = try find("overflow-message", in: board, as: NSTextField.self)
        try verify(overflow.stringValue.contains("아래"), "보이지 않는 일정의 존재 표시")
    }

    static func stageUpdate() throws {
        let f = DashboardFixture()
        let first = f.item("same", title: "처음 제목", offset: 300)
        f.presenter.receive([first])
        let card = f.presenter.windows["left"]!.dashboard.cards[first.key]!
        let updated = f.item("same", title: "변경된 제목", offset: 300)
        f.presenter.receive([updated])
        try verify(f.presenter.inbox.alerts.count == 1 && card.item == updated, "같은 식별자는 기존 카드 갱신")
        try verify(f.activations == 1, "다음 단계도 보고 있는 화면을 다시 활성화하지 않음")
    }

    static func snooze() throws {
        let f = DashboardFixture()
        let a = f.item("a"), b = f.item("b")
        f.presenter.receive([a, b])
        f.presenter.handle(.snooze, key: a.key)
        f.presenter.handle(.snooze, key: a.key)
        try verify(f.snoozed.count == 1 && f.snoozed[0].1 == f.now.addingTimeInterval(300), "모니터 간 중복 클릭도 예약 한 번")
        for controller in f.presenter.windows.values {
            let button = try find("snooze", in: controller.dashboard.cards[a.key]!, as: NSButton.self)
            try verify(!button.isEnabled && controller.dashboard.cards[b.key] != nil, "모든 모니터 동기화와 다른 일정 보존")
        }
    }

    static func mute() throws {
        let f = DashboardFixture()
        let a = f.item("a"), b = f.item("b", title: "두 번째 일정")
        f.presenter.receive([a, b])
        let board = f.presenter.windows["left"]!.dashboard
        let card = board.cards[b.key]!
        let before = card.convert(card.bounds, to: board)
        f.presenter.handle(.mute, key: a.key)
        try verify(f.muted == [a.key] && before == card.convert(card.bounds, to: board), "개별 처리 때문에 다른 버튼이 이동하지 않음")
        f.presenter.handle(.mute, key: b.key)
        try verify(f.presenter.windows.isEmpty && f.presenter.inbox.alerts.isEmpty, "마지막 알림 처리 시 전체 종료")
    }

    static func joining() throws {
        let f = DashboardFixture()
        let a = f.item("a"), b = f.item("b", title: "남은 일정")
        f.presenter.receive([a, b])
        f.openSucceeds = false
        f.presenter.handle(.primary, key: a.key)
        try verify(f.presenter.inbox.isPresented && f.presenter.items.count == 2, "열기 실패 시 알림 보존")
        let error = try find("card-error", in: f.presenter.windows["left"]!.dashboard.cards[a.key]!, as: NSTextField.self)
        f.presenter.windows["left"]!.dashboard.updateTime(f.now)
        try verify(error.stringValue.contains("열지 못했습니다"), "실패와 재시도 안내를 타이머가 지우지 않음")
        f.openSucceeds = true
        f.presenter.handle(.primary, key: a.key)
        try verify(f.presenter.windows.isEmpty && f.presenter.orderedItems == [b], "회의 앱을 가리지 않고 다른 알림은 보존")
        try verify(f.muted.isEmpty, "링크를 열었다는 이유로 참석 완료나 이후 단계 중지를 확정하지 않음")
        f.presenter.reopen()
        try verify(f.presenter.windows.count == 2 && f.presenter.items.count == 1, "남은 알림 다시 보기")
    }

    static func hideAndReopen() throws {
        let f = DashboardFixture()
        f.presenter.receive([f.item("a")])
        f.presenter.windows["left"]!.window?.cancelOperation(nil)
        try verify(!f.presenter.inbox.isPresented && f.presenter.items.count == 1, "닫기는 일정을 삭제하지 않음")
        f.presenter.receive([f.item("b", offset: 300)])
        try verify(f.presenter.windows.count == 2 && f.presenter.items.count == 2 && f.activations == 2, "새 알림이 오면 다시 표시")
    }

    static func displayChanges() throws {
        let f = DashboardFixture()
        f.presenter.receive([f.item("a")])
        let original = f.presenter.windows["left"]!
        f.displays.removeLast()
        f.presenter.reconcileScreens()
        try verify(f.presenter.windows.count == 1 && f.presenter.windows["left"] === original, "연결 해제된 모니터 창만 제거")
        f.displays = [AlertDisplay(id: "left", frame: original.window!.frame, containsMouse: false),
                      AlertDisplay(id: "right", frame: NSRect(x: 1280, y: 0, width: 1280, height: 800), containsMouse: true)]
        f.presenter.configure(snoozeMinutes: 5, allDisplays: false)
        f.presenter.receive([f.item("b")])
        try verify(Set(f.presenter.windows.keys) == Set(["left"]), "마우스 이동만으로 읽던 화면을 다른 모니터로 옮기지 않음")
        f.presenter.hide()
        f.presenter.reopen()
        try verify(Set(f.presenter.windows.keys) == Set(["right"]), "다시 열 때는 현재 마우스 화면 사용")
    }

    static func compactLayout() throws {
        let f = DashboardFixture()
        f.displays = [AlertDisplay(id: "small", frame: NSRect(x: 0, y: 0, width: 640, height: 600), containsMouse: true)]
        let item = f.item("small", title: "긴 제목을 가진 일정도 버튼을 가리지 않고 읽고 판단할 수 있어야 합니다")
        f.presenter.receive([item])
        let board = f.presenter.windows["small"]!.dashboard
        let card = board.cards[item.key]!
        let buttons = try ["primary", "snooze", "mute", "details"].map { try find($0, in: card, as: NSButton.self) }
        let frames = buttons.map { $0.convert($0.bounds, to: card) }
        for frame in frames { try verify(frame.minX >= 0 && frame.maxX <= card.bounds.width + 1, "작은 화면에서 행동 버튼 잘림: \(frame)") }
        for pair in zip(frames, frames.dropFirst()) { try verify(pair.0.maxX <= pair.1.minX + 1, "행동 버튼 겹침") }
    }

    static func statusLabels() throws {
        let f = DashboardFixture()
        let meeting = f.item("meeting", offset: 300), task = f.item("task", title: "보고서 제출", offset: 300, reminder: true)
        f.presenter.receive([meeting, task])
        let board = f.presenter.windows["left"]!.dashboard
        board.updateTime(f.now.addingTimeInterval(300))
        let meetingLabel = try find("card-status", in: board.cards[meeting.key]!, as: NSTextField.self)
        let taskLabel = try find("card-status", in: board.cards[task.key]!, as: NSTextField.self)
        try verify(meetingLabel.stringValue == "지금 시작" && taskLabel.stringValue == "지금 마감", "색상 없이도 회의 시작과 할 일 마감을 구분")
        let hint = try find("card-error", in: board.cards[meeting.key]!, as: NSTextField.self)
        try verify(hint.stringValue.contains("시작 5분 후"), "다시 알림이 시작 시각을 넘기는지 선택 전에 안내")
    }

    static func statusContrast() throws {
        func luminance(_ color: NSColor) -> Double {
            let rgb = color.usingColorSpace(.sRGB)!
            let channels = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { value -> Double in
                let channel = Double(value)
                return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
        }
        let f = DashboardFixture()
        f.presenter.receive([f.item("now"), f.item("soon", offset: 300), f.item("future", offset: 600)])
        var ratios: [Double] = []
        let controller = f.presenter.windows["left"]!
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = NSAppearance(named: name)!
            controller.window?.appearance = appearance
            appearance.performAsCurrentDrawingAppearance {
                for card in controller.dashboard.cards.values {
                    card.viewDidChangeEffectiveAppearance()
                    let background = luminance(NSColor(cgColor: card.layer!.backgroundColor!)!)
                    for id in ["card-status", "card-error"] {
                        let label = try! find(id, in: card, as: NSTextField.self)
                        let foreground = luminance(label.textColor!)
                        ratios.append((max(background, foreground) + 0.05) / (min(background, foreground) + 0.05))
                    }
                }
            }
        }
        try verify(ratios.count == 12 && ratios.allSatisfy { $0 >= 4.5 }, "두 테마의 상태·보조 글자는 실제 카드 배경과 4.5:1 이상 대비")
    }

    static func centeredPanel() throws {
        let f = DashboardFixture()
        f.displays = [AlertDisplay(id: "wide", frame: NSRect(x: 0, y: 0, width: 2560, height: 1440), containsMouse: true)]
        f.presenter.receive([f.item("one")])
        let controller = f.presenter.windows["wide"]!
        let board = controller.dashboard
        let surface = board.contentSurface.frame
        try verify(abs(surface.midX - board.bounds.midX) < 1 && abs(surface.midY - board.bounds.midY) < 1, "내용 영역이 화면 양축의 중앙")
        try verify(surface.width <= 960 && surface.height < board.bounds.height / 2, "적은 내용을 화면 높이만큼 늘리지 않음")
        try verify(controller.window?.isOpaque == false && controller.window?.backgroundColor == .clear, "배경 전체를 불투명 흰색으로 가리지 않음")
        f.presenter.receive([f.item("two"), f.item("three")])
        try verify(surface == board.contentSurface.frame, "새 알림 때문에 중앙 패널 크기와 위치가 움직이지 않음")
    }

    static func conditionalScrolling() throws {
        let f = DashboardFixture()
        f.displays = [AlertDisplay(id: "wide", frame: NSRect(x: 0, y: 0, width: 2560, height: 1440), containsMouse: true)]
        f.presenter.receive([f.item("one")])
        let board = f.presenter.windows["wide"]!.dashboard
        try verify(!board.scrollView.hasVerticalScroller, "내용이 맞으면 스크롤바 없음")
        let surface = board.contentSurface.frame
        f.presenter.receive((1..<10).map { f.item("new-\($0)") })
        try verify(board.scrollView.hasVerticalScroller && board.scrollView.scrollerStyle == .overlay, "넘치는 목록에서만 겹쳐 표시하는 스크롤바")
        try verify(surface == board.contentSurface.frame, "스크롤 발생도 내용 영역의 위치를 바꾸지 않음")
        let initiallyThree = DashboardFixture()
        initiallyThree.displays = f.displays
        initiallyThree.presenter.receive((0..<3).map { initiallyThree.item("initial-\($0)") })
        try verify(initiallyThree.presenter.windows["wide"]!.dashboard.scrollView.hasVerticalScroller == false, "큰 화면에서 처음 도착한 세 일정이 맞으면 스크롤 불필요")
    }


    private static func mode(_ mode: AlertMode, fixture: DashboardFixture, display: String? = nil) -> AlertModeSession {
        var session = AlertModeSession()
        session.start(mode, minutes: 30, now: fixture.now)
        session.selectPresentationDisplay(display)
        return session
    }

    static func meetingMode() throws {
        let f = DashboardFixture()
        f.presenter.setModeSession(mode(.meeting, fixture: f))
        f.presenter.receive([f.item("a")])
        try verify(f.presenter.windows.isEmpty && Set(f.presenter.compactWindows.keys) == ["left"], "회의는 한 화면에 작은 알림")
        let panel = f.presenter.compactWindows["left"]!.window!
        try verify(!panel.canBecomeKey && !panel.canBecomeMain && panel.styleMask.contains(.nonactivatingPanel), "입력 포커스를 가져갈 수 없는 패널")
        try verify(f.activations == 0 && panel.frame.width == 480 && panel.frame.height == 252, "앱 활성화 없이 작은 알림 생성")
        try verify(f.displays[0].visibleFrame.contains(panel.frame), "화면 사용 영역 안에 표시")
    }

    static func compactArrival() throws {
        let f = DashboardFixture()
        f.presenter.setModeSession(mode(.meeting, fixture: f))
        let a = f.item("a", title: "읽던 일정")
        f.presenter.receive([a])
        let controller = f.presenter.compactWindows["left"]!
        let title = try find("compact-title", in: controller.compactView, as: NSTextField.self)
        let button = try find("compact-snooze", in: controller.compactView, as: NSButton.self)
        let before = button.convert(button.bounds, to: controller.compactView)
        f.presenter.receive([f.item("b", title: "더 먼저 시작한 새 일정", offset: -60)])
        try verify(controller === f.presenter.compactWindows["left"] && title.stringValue == a.title, "도착순 정렬로 조작 대상이 바뀌지 않음")
        try verify(button.convert(button.bounds, to: controller.compactView) == before && f.activations == 0, "새 도착으로 버튼 위치나 앱 포커스가 바뀌지 않음")
        let announcement = try find("compact-announcement", in: controller.compactView, as: NSTextField.self)
        try verify(announcement.stringValue.contains("새 알림") && announcement.stringValue.contains("2개"), "새 도착과 전체 개수를 알림")
        controller.compactView.onSnooze?()
        try verify(f.snoozed.map { $0.0 } == [a.key] && f.presenter.inbox.alerts.count == 1, "읽던 일정에만 행동 적용")
    }

    static func presentationRedaction() throws {
        let f = DashboardFixture()
        let item = f.item("secret", title: "공개하면 안 되는 일정명")
        f.presenter.receive([item])
        f.presenter.setModeSession(mode(.presentation, fixture: f))
        try verify(f.presenter.windows.isEmpty && f.presenter.compactWindows.count == 1 && f.activations == 1, "기존 전체화면 제거 후 추가 활성화 없이 마스킹")
        let view = f.presenter.compactWindows["left"]!.compactView
        let strings = allViews(view).flatMap { view -> [String] in
            var result = [view.toolTip ?? "", view.accessibilityLabel() ?? ""]
            if let field = view as? NSTextField { result.append(field.stringValue) }
            if let button = view as? NSButton { result.append(button.title) }
            return result
        }.joined(separator: "\n")
        for secret in [item.title, item.calendarName, item.location!, item.notes!, item.meetingURL!.absoluteString] {
            try verify(!strings.contains(secret), "화면·툴팁·접근성에 개인정보가 남지 않아야 함: \(secret)")
        }
        let primary = try find("compact-primary", in: view, as: NSButton.self)
        let expand = try find("compact-expand", in: view, as: NSButton.self)
        try verify(primary.isHidden && primary.title.isEmpty && expand.isHidden, "숨긴 알림에서 오해할 수 있는 열기·전체보기 제거")
        view.onPrimary?()
        view.onExpand?()
        try verify(f.opened.isEmpty && f.presenter.windows.isEmpty, "숨긴 알림의 상세 열기 방어")
    }

    static func redactedSnooze() throws {
        let f = DashboardFixture()
        f.presenter.setModeSession(mode(.presentation, fixture: f))
        let items = [f.item("a"), f.item("b")]
        f.presenter.receive(items)
        let view = f.presenter.compactWindows["left"]!.compactView
        let button = try find("compact-snooze", in: view, as: NSButton.self)
        try verify(button.title.contains("전체"), "어느 일정에 적용되는지 범위 명시")
        view.onSnooze?()
        view.onSnooze?()
        try verify(Set(f.snoozed.map { $0.0 }) == Set(items.map { $0.key }) && f.snoozed.count == 2, "전체 일정을 한 번씩만 예약")
        try verify(f.presenter.inbox.alerts.isEmpty && f.presenter.compactWindows.isEmpty && f.muted.isEmpty, "다시 알림은 완료나 영구 중지로 처리하지 않음")
    }

    static func designatedPresentation() throws {
        let f = DashboardFixture()
        f.presenter.setModeSession(mode(.presentation, fixture: f, display: "right"))
        let item = f.item("a")
        f.presenter.receive([item])
        try verify(Set(f.presenter.compactWindows.keys) == ["right"] && f.activations == 0, "사용자가 선택한 화면 한 곳만 표시")
        let view = f.presenter.compactWindows["right"]!.compactView
        let title = try find("compact-title", in: view, as: NSTextField.self)
        try verify(title.stringValue == item.title, "명시적으로 선택한 화면에는 내용 표시")
        view.onExpand?()
        try verify(Set(f.presenter.windows.keys) == ["right"] && f.presenter.compactWindows.isEmpty && f.activations == 1, "사용자가 확대한 경우에만 지정 화면 전체보기 활성화")
        f.presenter.receive([f.item("b")])
        try verify(Set(f.presenter.windows.keys) == ["right"] && f.activations == 1, "확대 후 새 알림도 다른 화면이나 포커스를 차지하지 않음")
    }

    static func presentationDisconnect() throws {
        let f = DashboardFixture()
        f.presenter.setModeSession(mode(.presentation, fixture: f, display: "right"))
        let item = f.item("a", title: "지정 화면에만 보이는 제목")
        f.presenter.receive([item])
        f.presenter.expandCompact()
        f.displays.removeLast()
        f.presenter.reconcileScreens()
        try verify(f.presenter.windows.isEmpty && Set(f.presenter.compactWindows.keys) == ["left"], "전체 보기 중 지정 화면이 사라져도 다른 화면에서 전체보기하지 않음")
        let title = try find("compact-title", in: f.presenter.compactWindows["left"]!.compactView, as: NSTextField.self)
        try verify(!title.stringValue.contains(item.title) && title.stringValue.contains("1개"), "대체 화면에서는 내용 숨김")
        f.presenter.hide()
        f.presenter.reopen()
        try verify(f.presenter.windows.isEmpty && f.activations == 1, "다시 보기도 숨김 정책과 포커스 유지")
    }

    static func modeEnding() throws {
        let f = DashboardFixture()
        var session = mode(.meeting, fixture: f)
        f.presenter.setModeSession(session)
        f.presenter.receive([f.item("a")])
        session.expire(now: f.now.addingTimeInterval(1800))
        f.presenter.setModeSession(session)
        try verify(f.presenter.windows.isEmpty && f.presenter.compactWindows.isEmpty && f.presenter.inbox.alerts.count == 1, "모드 만료로 기존 알림을 갑자기 전체화면으로 확대하지 않음")
        try verify(f.activations == 0 && !f.presenter.inbox.isPresented, "만료는 자동 활성화 없음")
        f.presenter.receive([f.item("b")])
        try verify(f.presenter.windows.count == 2 && f.presenter.inbox.alerts.count == 2 && f.activations == 1, "다음 새 알림은 일반 모드로 표시하고 기존 미처리도 유지")
    }

    static func compactReopen() throws {
        let f = DashboardFixture()
        f.presenter.setModeSession(mode(.meeting, fixture: f))
        f.presenter.receive([f.item("a", title: "여러 줄로 표시할 수 있는 긴 일정 제목이 행동 버튼을 가리지 않아야 합니다")])
        let view = f.presenter.compactWindows["left"]!.compactView
        for id in ["compact-primary", "compact-snooze", "compact-expand", "compact-hint", "compact-close"] {
            let control = try find(id, in: view, as: NSView.self)
            let frame = control.convert(control.bounds, to: view)
            try verify(frame.minX >= 0 && frame.maxX <= view.bounds.width + 1 && frame.minY >= 0 && frame.maxY <= view.bounds.height + 1, "작은 패널에서 컨트롤 잘림: \(id) \(frame)")
        }
        view.onHide?()
        try verify(f.presenter.compactWindows.isEmpty && f.presenter.inbox.alerts.count == 1, "닫아도 알림 보존")
        f.presenter.reopen()
        try verify(f.presenter.compactWindows.count == 1 && f.presenter.windows.isEmpty && f.activations == 0, "재열기도 작은 알림, 포커스 유지")
    }

    static func modeMenu() throws {
        let f = DashboardFixture()
        var selected: (AlertMode, Int)?
        var display = "unset"
        let session = mode(.presentation, fixture: f, display: "gone")
        let menu = AlertModeMenu.make(session: session, displays: f.displays, now: f.now,
            selectMode: { selected = ($0, $1) }, selectDisplay: { display = $0 ?? "hidden" })
        let meeting = menu.items.first { $0.title == "회의 모드" }!.submenu!
        try verify(meeting.items.map { $0.title } == ["15분", "30분", "1시간", "2시간"], "네 가지 임시 유지 시간")
        let duration = meeting.items[1]
        try verify(NSApp.sendAction(duration.action!, to: duration.target, from: duration), "메뉴 액션 유지")
        try verify(selected?.0 == .meeting && selected?.1 == 30, "선택한 시간과 모드를 전달")
        let targets = menu.items.first { $0.title == "발표 알림 표시" }!.submenu!
        let hidden = targets.items[0]
        _ = NSApp.sendAction(hidden.action!, to: hidden.target, from: hidden)
        try verify(display == "hidden", "내용 숨김 선택")
        let right = targets.items[2]
        _ = NSApp.sendAction(right.action!, to: right.target, from: right)
        try verify(display == "right" && targets.items.contains { $0.title.contains("찾을 수 없음") }, "표시 화면 선택과 연결 해제 상태 안내")
    }


    static func statusWindowReasons() throws {
        let f = AlertStatusFixture()
        let view = f.controller()
        defer { view.close() }
        try verify(view.displayedRows.count == 3, "선택 해제한 일정도 이유와 함께 표시")
        try verify(view.displayedRows[0].reason == .muted && view.displayedRows[2].reason == .calendarExcluded, "개별 끄기와 캘린더 선택 해제 구분")
        let summary = try find("status-summary", in: view.window!.contentView!, as: NSTextField.self)
        try verify(summary.stringValue.contains("꺼둔 알림 2개"), "꺼둔 개수를 메뉴와 같은 기준으로 표시")
    }

    static func statusWindowRestore() throws {
        let f = AlertStatusFixture(), controller = f.controller()
        defer { controller.close() }
        let filter = try find("status-muted-filter", in: controller.window!.contentView!, as: NSButton.self)
        filter.performClick(nil)
        try verify(controller.displayedRows.count == 2, "꺼둔 알림만 표시")
        let button = controller.tableView(controller.table, viewFor: controller.table.tableColumns[3], row: 0) as! NSButton
        button.performClick(nil)
        try verify(f.restored == [f.sources[0].alert.reference], "누른 회차만 복구")
        try verify(controller.displayedRows.count == 1 && f.scheduler.state.muted[f.sources[2].alert.key] != nil, "다른 일정의 설정 보존")
        let feedback = try find("status-feedback", in: controller.window!.contentView!, as: NSTextField.self)
        try verify(feedback.stringValue.contains("지난 알림은 다시"), "지나간 알림을 재표시하지 않는 범위 설명")
    }

    static func statusWindowSaveFailure() throws {
        let f = AlertStatusFixture(), controller = f.controller()
        defer { controller.close() }
        f.failSave = true
        let button = controller.tableView(controller.table, viewFor: controller.table.tableColumns[3], row: 0) as! NSButton
        button.performClick(nil)
        let feedback = try find("status-feedback", in: controller.window!.contentView!, as: NSTextField.self)
        try verify(f.restored.isEmpty && controller.displayedRows[0].isMuted && feedback.stringValue.contains("저장하지 못해"), "실패하면 끄기를 유지하고 재시도 안내")
    }

    static func statusWindowPrivacy() throws {
        let f = AlertStatusFixture(), controller = f.controller()
        defer { controller.close() }
        f.redacted = true
        controller.reload()
        var strings = ""
        for row in controller.displayedRows.indices {
            for column in controller.table.tableColumns {
                if let cell = controller.tableView(controller.table, viewFor: column, row: row) {
                    for view in allViews(cell) {
                        strings += (view.toolTip ?? "") + (view.accessibilityLabel() ?? "")
                        if let text = view as? NSTextField { strings += text.stringValue }
                    }
                    if let button = cell as? NSButton { try verify(!button.isEnabled, "내용 숨김 상태에서는 복구 차단") }
                }
            }
        }
        for source in f.sources {
            try verify(!strings.contains(source.title) && !strings.contains(source.account) && !strings.contains(source.calendar), "본문·툴팁·접근성에 개인 일정 정보 없음")
        }
        try verify(f.restored.isEmpty, "내용을 보지 못한 상태에서 설정을 바꾸지 않음")
    }

    static func statusWindowPermissions() throws {
        let f = AlertStatusFixture()
        f.eventAccess = false; f.reminderAccess = false; f.sources = []
        let controller = f.controller()
        defer { controller.close() }
        let content = controller.window!.contentView!
        let event = try find("status-event-permission", in: content, as: NSButton.self)
        let reminder = try find("status-reminder-permission", in: content, as: NSButton.self)
        try verify(!event.isHidden && !reminder.isHidden, "빠진 권한마다 확인 버튼 제공")
        event.performClick(nil); reminder.performClick(nil)
        try verify(f.permissionRequests == [false, true], "각 권한의 올바른 경로 호출")
        let issues = try find("status-issues", in: content, as: NSTextField.self)
        try verify(issues.stringValue.contains("접근 권한") && issues.stringValue.contains("일정이 없습니다"), "권한 없음과 빈 목록을 안내")
    }

    static func statusWindowLayout() throws {
        let f = AlertStatusFixture()
        f.eventAccess = false; f.reminderAccess = false
        let controller = f.controller()
        defer { controller.close() }
        let window = controller.window!
        window.setFrame(NSRect(origin: .zero, size: window.minSize), display: false)
        controller.reload()
        let content = window.contentView!
        for id in ["status-summary", "status-issues", "status-muted-filter", "status-test", "status-feedback", "status-table"] {
            let control = try find(id, in: content, as: NSView.self)
            let frame = control.convert(control.bounds, to: content)
            try verify(frame.minX >= -1 && frame.maxX <= content.bounds.width + 1 && frame.minY >= -1 && frame.maxY <= content.bounds.height + 1, "최소 창 크기에서 컨트롤 잘림: \(id) \(frame)")
        }
        try verify(controller.table.enclosingScrollView!.frame.height >= 160, "목록을 읽을 공간 확보")
    }

    static func statusWindowTest() throws {
        let f = AlertStatusFixture(), controller = f.controller()
        defer { controller.close() }
        let button = try find("status-test", in: controller.window!.contentView!, as: NSButton.self)
        button.performClick(nil)
        let feedback = try find("status-feedback", in: controller.window!.contentView!, as: NSTextField.self)
        try verify(f.testRequests == 1 && feedback.stringValue.contains("30초") && feedback.stringValue.contains("원본 캘린더"), "테스트의 시간과 변경 범위 명시")
    }

    static func statusWindowStaleAction() throws {
        let f = AlertStatusFixture(), controller = f.controller()
        defer { controller.close() }
        let oldButton = controller.tableView(controller.table, viewFor: controller.table.tableColumns[3], row: 0) as! NSButton
        _ = f.scheduler.unmute(f.sources[0].alert.reference, now: f.now, offsets: [10, 5, 0])
        controller.reload()
        oldButton.performClick(nil)
        try verify(f.restored.isEmpty && f.scheduler.state.muted[f.sources[2].alert.key] != nil, "오래된 버튼은 다른 대상이나 이미 복구한 상태를 바꾸지 않음")
    }

    static func restoredDeliveryIntegration() throws {
        let f = DashboardFixture()
        let item = f.item("integration", offset: 300)
        var scheduler = AlertScheduler()
        scheduler.mute(item.scheduled)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = AlertStateFile(url: directory.appendingPathComponent("alerts.json"))
        scheduler = try file.restoringMutedAlert(in: scheduler, alert: item.scheduled, now: f.now, offsets: [10, 5, 0])!
        try verify(scheduler.deliveries(for: [item.scheduled], now: f.now, offsets: [10, 5, 0]).isEmpty, "복구 즉시 지난 단계 재생 없음")
        f.now = item.start
        let initial = scheduler.deliveries(for: [item.scheduled], now: f.now, offsets: [10, 5, 0])
        if !initial.isEmpty { f.presenter.receive([item]) }
        try verify(initial.count == 1 && f.presenter.windows.count == 2, "복구 후 정각에 실제 AppKit 알림 화면 생성")
        f.presenter.onSnooze = { value, date in scheduler.snooze(value.scheduled, until: date) }
        f.presenter.handle(.snooze, key: item.key)
        try file.save(scheduler.state)
        scheduler = AlertScheduler(state: try file.load())
        f.now = f.now.addingTimeInterval(300)
        let output = scheduler.deliveries(for: [item.scheduled], now: f.now, offsets: [10, 5, 0])
        if !output.isEmpty { f.presenter.receive([item]) }
        try verify(output.count == 1 && output[0].offset == nil && f.presenter.windows.count == 2, "다시 알림 저장 복원 후 실제 화면 생성")
        try verify(scheduler.deliveries(for: [item.scheduled], now: f.now.addingTimeInterval(15), offsets: [10, 5, 0]).isEmpty, "다시 알림 중복 없음")
    }

    static func previews(directory: String) throws {
        let f = DashboardFixture()
        f.displays = [f.displays[0]]
        f.presenter.receive([f.item("meeting", title: "주간 업무 회의")])
        let window = f.presenter.windows["left"]!.window!
        window.level = .normal
        window.orderBack(nil)
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        try export(window.contentView!, to: URL(fileURLWithPath: directory).appendingPathComponent("centered-single-alert.png"))
        f.presenter.hide()
        f.presenter.receive([f.item("client", title: "고객 미팅")])
        let multiple = f.presenter.windows["left"]!.window!
        multiple.level = .normal
        multiple.orderBack(nil)
        multiple.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        try export(multiple.contentView!, to: URL(fileURLWithPath: directory).appendingPathComponent("fullscreen-alerts.png"))
        f.presenter.receive([f.item("task", title: "보고서 제출", offset: 300, reminder: true)])
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try export(multiple.contentView!, to: URL(fileURLWithPath: directory).appendingPathComponent("incoming-alert.png"))
        f.presenter.hide()
        let wide = DashboardFixture()
        wide.displays = [AlertDisplay(id: "wide", frame: NSRect(x: 0, y: 0, width: 2560, height: 1440), containsMouse: true)]
        wide.presenter.receive([wide.item("wide-one", title: "주간 업무 회의")])
        let wideWindow = wide.presenter.windows["wide"]!.window!
        wideWindow.level = .normal
        wideWindow.orderBack(nil)
        wideWindow.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        try export(wideWindow.contentView!, to: URL(fileURLWithPath: directory).appendingPathComponent("centered-wide-alert.png"))
        wide.presenter.hide()
        let statusFixture = AlertStatusFixture()
        let statusWindow = statusFixture.controller()
        statusWindow.window?.orderBack(nil)
        statusWindow.window?.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        try export(statusWindow.window!.contentView!, to: URL(fileURLWithPath: directory).appendingPathComponent("alert-status.png"))
        statusWindow.close()
        for (mode, display, filename) in [(AlertMode.meeting, nil as String?, "meeting-mode.png"),
                                           (.presentation, nil, "presentation-mode.png"),
                                           (.presentation, "left", "chosen-display-mode.png")] {
            let compact = DashboardFixture()
            compact.presenter.setModeSession(self.mode(mode, fixture: compact, display: display))
            compact.presenter.receive([compact.item("a", title: "고객 미팅", offset: 300), compact.item("b", title: "보고서 제출", offset: 300, reminder: true)])
            let panel = compact.presenter.compactWindows.values.first!.window!
            panel.level = .normal
            panel.orderBack(nil)
            panel.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            try export(panel.contentView!, to: URL(fileURLWithPath: directory).appendingPathComponent(filename))
            compact.presenter.hide()
        }
    }

    static func export(_ view: NSView, to url: URL) throws {
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw DashboardFailure(description: "미리보기 캔버스 실패") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let image = bitmap.cgImage,
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw DashboardFailure(description: "미리보기 배경 실패") }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        // A neutral fixture desktop demonstrates the dimming without capturing user content.
        context.setFillColor(NSColor(srgbRed: 0.22, green: 0.27, blue: 0.34, alpha: 1).cgColor)
        context.fill(bounds)
        context.draw(image, in: bounds)
        guard let result = context.makeImage(), let png = NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:])
        else { throw DashboardFailure(description: "PNG 생성 실패") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
    }
}
