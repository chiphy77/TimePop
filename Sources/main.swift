// TimePop (타임팝)
// macOS 캘린더·미리알림 일정을 지정 시점(기본 10분/5분/정각)에 모든 모니터 중앙에 대형 팝업으로 표시
// https://github.com/chiphy77/TimePop
import Cocoa
import EventKit

// ===== 설정 =====
// 설정 파일: ~/Library/Application Support/TimePop/config.json (없으면 기본값으로 생성, 변경 시 자동 반영)
extension Config {
    static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TimePop")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("config.json")
    }()
    static let file = ConfigurationFile(url: url)
    static var loadedAt: Date?

    static func load() -> Config {
        defer { loadedAt = file.modifiedAt }
        do {
            if !FileManager.default.fileExists(atPath: url.path) { try file.save(Config()) }
            return try file.load()
        } catch {
            log("설정 파일 오류, 캘린더 일정 알림 중지: \(error)")
            var fallback = Config()
            fallback.selectedCalendarIDs = []
            return fallback
        }
    }

    @discardableResult static func reloadIfChanged() -> Bool {
        let modifiedAt = file.modifiedAt
        guard modifiedAt != loadedAt else { return false }
        loadedAt = modifiedAt
        do {
            let config = try file.load()
            guard config != CFG else { return false }
            CFG = config
            log("설정 반영: \(CFG.alertMinutesBefore)분 전")
            return true
        } catch {
            log("설정 파일 오류, 이전 설정 유지: \(error)")
            return false
        }
    }

}

var CFG = Config.load()
var OFFSETS: [Int] { Config.validOffsets(CFG.alertMinutesBefore) }
var SNOOZE_MIN: Int { min(Config.maximumSnoozeMinutes, max(1, CFG.snoozeMinutes)) }
let LATE_GRACE: TimeInterval = AlertScheduler.lateGrace       // 시작 후 이 시간(초)까지는 늦게라도 표시

func log(_ s: String) { FileHandle.standardError.write(("[\(Date())] " + s + "\n").data(using: .utf8)!) }

// ===== 앱 본체 (메뉴바) =====
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let provider = CalendarProvider()
    var store: EKEventStore { provider.store }
    var statusItem: NSStatusItem!
    var timer: Timer?
    private var modeTimer: Timer?
    private var lastModeLabel: String?
    var cachedReminders: [AlertItem] = []
    private var previews: [String: AlertItem] = [:]
    private var settingsWindow: SettingsWindowController?
    private var alertStatusWindow: AlertStatusWindowController?
    private var scheduledTestKey: String?
    private var scheduledTestTimer: Timer?
    private var refreshing = false
    private var refreshRequested = false
    private var sourceRevision = 0
    private var requestingReminderAccess = false
    private var lastAlertSoundAt = Date.distantPast
    private var lastSavedState: AlertSchedulerState?
    private let launchedAt = Date()
    private var lastTickAt: Date?
    private var lastReminderFetchAt: Date?
    private var lastDiagnosticAt = Date.distantPast
    private var eventCandidates = 0
    private var deliveryCount = 0
    private lazy var stateFile = AlertStateFile(url: Config.url.deletingLastPathComponent().appendingPathComponent("alerts.json"))
    private lazy var scheduler: AlertScheduler = {
        do {
            let state = try stateFile.load()
            lastSavedState = state
            return AlertScheduler(state: state)
        } catch {
            log("알림 상태 복원 실패: \(error)")
            return AlertScheduler()
        }
    }()

    private lazy var modeFile = AlertModeFile(url: Config.url.deletingLastPathComponent().appendingPathComponent("mode.json"))
    private lazy var modeSession: AlertModeSession = {
        do { return try modeFile.load(now: Date()) }
        catch { log("모드 복원 실패: \(error)"); return AlertModeSession() }
    }()

    private lazy var presenter: AlertPresenter = {
        let presenter = AlertPresenter()
        presenter.onSnooze = { [weak self] item, due in
            guard let self else { return }
            self.scheduler.snooze(item.scheduled, until: due)
            self.persistScheduler()
            DispatchQueue.main.async { [weak self] in self?.updateStatusTitle(now: Date()) }
        }
        presenter.onMute = { [weak self] item in
            guard let self else { return }
            self.scheduler.mute(item.scheduled)
            self.persistScheduler()
            DispatchQueue.main.async { [weak self] in self?.updateStatusTitle(now: Date()) }
        }
        return presenter
    }()

    var eventsOK: Bool { provider.eventsOK }
    var remindersOK: Bool { provider.remindersOK }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "calendar.badge.clock", accessibilityDescription: "TimePop")
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu(); menu.delegate = self; statusItem.menu = menu

        store.requestFullAccessToEvents { [weak self] ok, err in
            log("캘린더 권한: \(ok) \(err?.localizedDescription ?? "")")
            DispatchQueue.main.async {
                guard let self else { return }
                self.sourceChanged()
                self.requestReminderAccessIfNeeded()
            }
        }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in self?.sourceChanged() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.sourceChanged() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.presenter.reconcileScreens()
        }
        timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 2
        RunLoop.main.add(timer!, forMode: .common)
        modeTimer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refreshMode() }
        RunLoop.main.add(modeTimer!, forMode: .common)
        tick()
        log("TimePop 시작")
    }

    private func sourceChanged() {
        sourceRevision += 1
        settingsWindow?.refreshAvailability()
        tick()
    }

    private func requestReminderAccessIfNeeded() {
        guard CFG.includeReminders, !requestingReminderAccess,
              EKEventStore.authorizationStatus(for: .event) != .notDetermined,
              EKEventStore.authorizationStatus(for: .reminder) == .notDetermined else { return }
        requestingReminderAccess = true
        store.requestFullAccessToReminders { [weak self] ok, err in
            log("미리알림 권한: \(ok) \(err?.localizedDescription ?? "")")
            DispatchQueue.main.async {
                self?.requestingReminderAccess = false
                self?.sourceChanged()
            }
        }
    }

    func fetchEvents(from: Date, to: Date) -> [AlertItem] {
        provider.events(from: from, to: to, config: CFG)
    }

    func tick() {
        lastTickAt = Date()
        refreshMode()
        if Config.reloadIfChanged() { sourceRevision += 1 }
        settingsWindow?.refreshAvailability()
        requestReminderAccessIfNeeded()
        var tracking = scheduler.state.snoozes.mapValues { $0.alert }
        presenter.configure(snoozeMinutes: SNOOZE_MIN, allDisplays: CFG.showOnAllDisplays)
        for alert in scheduler.state.muted.values { tracking[alert.key] = alert }
        for item in presenter.orderedItems { tracking[item.key] = item.scheduled }
        // Calendar events and pending snoozes never wait for an async reminder fetch.
        let immediate = provider.immediateSnapshot(now: Date(), config: CFG, tracking: Array(tracking.values))
        eventCandidates = immediate.items.count
        apply(immediate, tracking: tracking)
        recordDiagnostics()
        guard !refreshing else { refreshRequested = true; return }
        refreshing = true
        let revision = sourceRevision
        provider.refreshReminders(now: Date(), config: CFG, tracking: Array(tracking.values)) { [weak self] snapshot in
            guard let self else { return }
            self.refreshing = false
            self.lastReminderFetchAt = Date()
            // Store changes invalidate an in-flight snapshot; periodic refreshes are coalesced.
            if revision == self.sourceRevision { self.apply(snapshot, tracking: tracking) }
            if self.refreshRequested || revision != self.sourceRevision {
                self.refreshRequested = false
                self.tick()
            }
        }
    }

    private func apply(_ snapshot: CalendarSnapshot, tracking: [String: ScheduledAlert]) {
        let now = Date()
        if let reminders = snapshot.reminders { cachedReminders = reminders }
        var items: [String: AlertItem] = [:]
        for item in snapshot.items { items[item.key] = item }
        for (key, resolution) in snapshot.resolved {
            let resolved: AlertResolution = previews[key].map { .available($0) } ?? resolution
            switch resolved {
            case .available(let item):
                scheduler.reconcile(item.scheduled)
                items[key] = item
                if let old = presenter.items[key], old.start != item.start {
                    presenter.remove(key: key, message: "일정 시각이 변경되었습니다")
                } else {
                    presenter.update(item)
                }
            case .missing:
                if let alert = tracking[key] { scheduler.cancel(alert.reference) }
                items.removeValue(forKey: key)
                presenter.remove(key: key)
            case .excluded:
                if let alert = tracking[key] { scheduler.exclude(alert.reference) }
                items.removeValue(forKey: key)
                presenter.remove(key: key)
            case .unavailable:
                items.removeValue(forKey: key)
                presenter.remove(key: key)
            }
        }
        let scheduled = items.values.filter {
            $0.reference.kind != .preview || scheduler.state.snoozes[$0.key] != nil
        }.map { $0.scheduled }.sorted { $0.start < $1.start }
        let deliveries = scheduler.deliveries(for: scheduled, now: now, offsets: OFFSETS)
        deliveryCount += deliveries.count
        persistScheduler()
        // A batch produces one sound even if many schedules become due together.
        if !deliveries.isEmpty {
            lastDiagnosticAt = .distantPast
            let sound = deliveries.contains(where: { $0.offset == 0 }) ? "Hero" : "Glass"
            // Calendar and reminder results may arrive separately for the same time.
            if modeSession.allowsSound && now.timeIntervalSince(lastAlertSoundAt) >= 2 {
                NSSound(named: NSSound.Name(sound))?.play()
                lastAlertSoundAt = now
            }
            log("알림 표시: \(deliveries.count)건")
        }
        let arriving = deliveries.compactMap { items[$0.alert.key] }.filter { canPresent($0) }
        presenter.receive(arriving)
        let activePreviews = Set(presenter.items.keys).union(scheduler.state.snoozes.keys).union(scheduler.state.muted.keys)
        previews = previews.filter { activePreviews.contains($0.key) }
        updateStatusTitle(now: now)
        if alertStatusWindow?.window?.isVisible == true { alertStatusWindow?.reload() }
    }

    private func recordDiagnostics() {
        let now = Date()
        guard now.timeIntervalSince(lastDiagnosticAt) >= 60 else { return }
        let report = AlertRuntimeDiagnostics(recordedAt: now, launchedAt: launchedAt,
            lastTickAt: lastTickAt, lastReminderFetchAt: lastReminderFetchAt, reminderFetchPending: refreshing,
            eventCandidates: eventCandidates, reminderCandidates: cachedReminders.count,
            deliveries: deliveryCount,
            mutedAlerts: scheduler.state.muted.values.filter { $0.reference.kind != .preview }.count,
            snoozedAlerts: scheduler.state.snoozes.values.filter { $0.alert.reference.kind != .preview }.count,
            pendingAlerts: presenter.inbox.alerts.count,
            visibleWindows: presenter.windows.count + presenter.compactWindows.count,
            mode: modeSession.mode.rawValue, calendar: provider.diagnostics(now: now, config: CFG))
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(report).write(to: Config.url.deletingLastPathComponent().appendingPathComponent("diagnostics.json"), options: .atomic)
            lastDiagnosticAt = now
            log("알림 점검: 권한 \(report.calendar.eventAccess), 선택 \(report.calendar.selectedCalendars)개, 오늘 대상 \(report.calendar.todayEligibleEvents)건, 생성 \(report.deliveries)건")
        } catch { log("알림 진단 저장 실패: \(error)") }
    }

    private func persistScheduler() {
        guard lastSavedState != scheduler.state else { return }
        do {
            try stateFile.save(scheduler.state)
            lastSavedState = scheduler.state
        } catch {
            // Keep the in-memory reservation and retry at the next refresh.
            log("알림 상태 저장 실패: \(error)")
        }
    }

    private func canPresent(_ item: AlertItem) -> Bool {
        switch item.reference.kind {
        case .event: return CFG.includesEventCalendar(id: item.reference.calendarID, title: item.calendarName)
        case .reminder: return CFG.includeReminders && !CFG.excludedCalendars.contains(item.calendarName)
        case .preview: return true
        }
    }

    func show(_ item: AlertItem, sound: String?) {
        guard canPresent(item) else { return }
        if let sound, modeSession.allowsSound { NSSound(named: NSSound.Name(sound))?.play() }
        presenter.receive([item])
    }

    func updateStatusTitle(now: Date) {
        guard let btn = statusItem.button else { return }
        if !eventsOK && !(CFG.includeReminders && remindersOK) {
            let prefix = modeSession.mode == .normal ? "" : " \(modeSession.mode.title) \(modeSession.remainingMinutes(now: now))분 ·"
            btn.title = prefix + " 권한 필요"
            btn.toolTip = "TimePop · " + modeSession.label(now: now)
            return
        }
        let horizon = now.addingTimeInterval(3600)
        let upcoming = fetchEvents(from: now, to: horizon) + cachedReminders.filter { $0.start >= now && $0.start <= horizon }
        if let n = upcoming.min(by: { $0.start < $1.start }) {
            let m = Int(ceil(n.start.timeIntervalSince(now) / 60))
            let title = modeSession.menuTitle(n.title, reminder: n.isReminder)
            let t = title.count > 14 ? String(title.prefix(14)) + "…" : title
            btn.title = " \(m)분 후 · \(t)"
        } else { btn.title = "" }
        if !presenter.inbox.alerts.isEmpty { btn.title = " 알림 \(presenter.inbox.alerts.count)개" + btn.title }
        if modeSession.mode != .normal { btn.title = " \(modeSession.mode.title) \(modeSession.remainingMinutes(now: now))분 ·" + btn.title }
        btn.toolTip = "TimePop · " + modeSession.label(now: now)
    }

    // 메뉴바 메뉴
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        refreshMode()
        let now = Date()
        let endOfDay = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        let h = NSMenuItem(title: "오늘 남은 일정", action: nil, keyEquivalent: ""); h.isEnabled = false; menu.addItem(h)
        let list = (fetchEvents(from: now.addingTimeInterval(-LATE_GRACE), to: endOfDay)
                    + cachedReminders.filter { $0.start >= now.addingTimeInterval(-LATE_GRACE) && $0.start < endOfDay }).sorted { $0.start < $1.start }
        if list.isEmpty { let e = NSMenuItem(title: "  남은 일정 없음", action: nil, keyEquivalent: ""); e.isEnabled = false; menu.addItem(e) }
        for it in list.prefix(12) {
            let mi = NSMenuItem(title: "\(dfTime.string(from: it.start))    \(it.isReminder ? "☐ " : "")\(modeSession.menuTitle(it.title, reminder: it.isReminder))", action: #selector(previewItem(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = it
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        let mutedCount = scheduler.state.muted.values.filter { $0.reference.kind != .preview }.count
        let statusTitle = mutedCount == 0 ? "알림 상태…" : "알림 상태… (꺼둔 \(mutedCount)개)"
        let alertStatusItem = NSMenuItem(title: statusTitle, action: #selector(openAlertStatus), keyEquivalent: "")
        alertStatusItem.target = self
        menu.addItem(alertStatusItem)
        if !presenter.inbox.alerts.isEmpty {
            let reopen = NSMenuItem(title: "알림 \(presenter.inbox.alerts.count)개 다시 보기", action: #selector(reopenAlerts), keyEquivalent: "")
            reopen.target = self
            menu.addItem(reopen)
        }
        let modes = NSMenuItem(title: "알림 모드: \(modeSession.mode.title)", action: nil, keyEquivalent: "")
        modes.submenu = AlertModeMenu.make(session: modeSession, displays: AlertDisplay.connected(), now: now,
            selectMode: { [weak self] mode, minutes in self?.selectMode(mode, minutes: minutes) },
            selectDisplay: { [weak self] id in self?.selectPresentationDisplay(id) })
        menu.addItem(modes)
        let settingsItem = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        for (t, s) in [("테스트 알림 3개 보기", #selector(testAlert)), ("설정 파일 열기", #selector(openConfig)), ("캘린더 앱 열기", #selector(openCalendar)), ("캘린더 권한 설정", #selector(openPrivacy))] as [(String, Selector)] {
            let mi = NSMenuItem(title: t, action: s, keyEquivalent: ""); mi.target = self; menu.addItem(mi)
        }
        menu.addItem(.separator())
        let q = NSMenuItem(title: "TimePop 종료", action: #selector(quit), keyEquivalent: "q"); q.target = self; menu.addItem(q)
    }

    @objc func previewItem(_ sender: NSMenuItem) { if let it = sender.representedObject as? AlertItem { show(it, sound: nil) } }
    @objc func reopenAlerts() { presenter.reopen() }
    @objc func testAlert() {
        let now = Date()
        let demo: [(String, TimeInterval, NSColor, Bool)] = [
            ("테스트 · 주간 업무 회의", 0, .systemBlue, false),
            ("테스트 · 고객 미팅", 0, .systemPurple, false),
            ("테스트 · 보고서 제출", 300, .systemOrange, true)
        ]
        let items = demo.map { title, offset, color, isReminder in
            AlertItem(reference: AlertReference(kind: .preview, calendarID: "preview", itemID: UUID().uuidString, occurrence: nil),
                      title: title, start: now.addingTimeInterval(offset), end: isReminder ? nil : now.addingTimeInterval(1800),
                      location: isReminder ? nil : "본사 회의실", notes: "실제 일정을 변경하지 않는 테스트 알림입니다.",
                      meetingURL: isReminder ? nil : URL(string: "https://meet.google.com/"),
                      calendarName: isReminder ? "개인 할 일" : "회사업무", color: color, isReminder: isReminder, eventID: nil)
        }
        for item in items { previews[item.key] = item }
        if modeSession.allowsSound { NSSound(named: NSSound.Name("Glass"))?.play() }
        presenter.receive(items)
        updateStatusTitle(now: now)
    }
    private func refreshMode() {
        let now = Date()
        if modeSession.expire(now: now) {
            do { try modeFile.save(modeSession) }
            catch { log("모드 저장 실패: \(error)") }
        }
        presenter.setModeSession(modeSession)
        let label = modeSession.label(now: now)
        if lastModeLabel != label {
            lastModeLabel = label
            if statusItem != nil { updateStatusTitle(now: now) }
        }
    }

    private func selectMode(_ mode: AlertMode, minutes: Int) {
        modeSession.start(mode, minutes: minutes, now: Date())
        if mode == .presentation {
            settingsWindow?.window?.orderOut(nil)
            alertStatusWindow?.window?.orderOut(nil)
            alertStatusWindow?.reload()
        }
        applyModeSelection()
    }

    private func selectPresentationDisplay(_ id: String?) {
        modeSession.selectPresentationDisplay(id)
        applyModeSelection()
    }

    private func applyModeSelection() {
        // Apply privacy-sensitive transitions before saving, even if disk writes fail.
        refreshMode()
        do { try modeFile.save(modeSession) }
        catch {
            log("모드 저장 실패: \(error)")
            let alert = NSAlert()
            alert.messageText = "모드 설정을 저장하지 못했습니다"
            alert.informativeText = "현재 실행에는 적용했습니다. 앱을 재시작하면 유지되지 않을 수 있습니다.\n" + error.localizedDescription
            alert.runModal()
        }
        updateStatusTitle(now: Date())
    }

    private func settingsSnapshot() -> CalendarSettingsSnapshot {
        if Config.reloadIfChanged() {
            sourceRevision += 1
            DispatchQueue.main.async { [weak self] in self?.tick() }
        }
        return provider.settingsSnapshot(config: CFG)
    }

    private func alertStatusSnapshot() -> AlertStatusSnapshot {
        let settings = settingsSnapshot()
        let now = Date()
        let tracking = Array(scheduler.state.muted.values) + scheduler.state.snoozes.values.map { $0.alert }
        let sources = provider.statusSources(now: now, tracking: tracking, reminders: cachedReminders)
        let rows = sources.map {
            AlertStatusRow.make(source: $0, config: CFG, state: scheduler.state,
                eventsAccess: eventsOK, remindersAccess: remindersOK, now: now)
        }
        let selection = CalendarSelection(config: CFG, calendars: settings.calendars)
        return AlertStatusSnapshot(rows: rows, eventsAccess: eventsOK, remindersAccess: remindersOK,
            includesReminders: CFG.includeReminders,
            selectedCalendars: settings.calendars.filter { selection.selectedIDs.contains($0.id) }.count,
            unavailableCalendars: selection.unavailableIDs(in: settings.calendars).count,
            lastTickAt: lastTickAt, modeLabel: modeSession.label(now: now), redacted: modeSession.hidesMenuTitles)
    }

    @objc func openAlertStatus() {
        if let alertStatusWindow { alertStatusWindow.present(); return }
        let controller = AlertStatusWindowController(loadSnapshot: { [weak self] in
            self?.alertStatusSnapshot() ?? AlertStatusSnapshot(rows: [], eventsAccess: false, remindersAccess: false,
                includesReminders: true, selectedCalendars: 0, unavailableCalendars: 0,
                lastTickAt: nil, modeLabel: "", redacted: true)
        }, restoreAlert: { [weak self] reference in
            guard let self, let row = self.alertStatusSnapshot().rows.first(where: { $0.source.alert.reference == reference }),
                  row.isMuted, row.canRestore, !self.modeSession.hidesMenuTitles else { throw AlertRestoreError.unavailable }
            // Keep the old state if an atomic save fails, so the UI never promises a failed change.
            let result: AlertScheduler?
            do { result = try self.stateFile.restoringMutedAlert(in: self.scheduler, alert: row.source.alert, now: Date(), offsets: OFFSETS) }
            catch { log("알림 복구 저장 실패: \(error)"); throw AlertRestoreError.saving }
            guard let restored = result else { throw AlertRestoreError.unavailable }
            self.scheduler = restored
            self.lastSavedState = restored.state
            self.lastDiagnosticAt = .distantPast
            self.tick()
        }, openSettings: { [weak self] in self?.openSettings() },
           openPermissions: { [weak self] reminder in self?.openAlertPermissions(reminder: reminder) },
           scheduleTest: { [weak self] in self?.scheduleTestAlert() })
        controller.onClose = { [weak self] in self?.alertStatusWindow = nil }
        alertStatusWindow = controller
        controller.present()
    }

    private func openAlertPermissions(reminder: Bool) {
        let kind: EKEntityType = reminder ? .reminder : .event
        if EKEventStore.authorizationStatus(for: kind) == .notDetermined {
            let completion: (Bool, Error?) -> Void = { [weak self] _, _ in
                DispatchQueue.main.async { self?.sourceChanged() }
            }
            if reminder { store.requestFullAccessToReminders(completion: completion) }
            else { store.requestFullAccessToEvents(completion: completion) }
        } else {
            let pane = reminder ? "Privacy_Reminders" : "Privacy_Calendars"
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
        }
    }

    private func scheduleTestAlert() {
        scheduledTestTimer?.invalidate()
        if let key = scheduledTestKey, let previous = previews.removeValue(forKey: key) {
            scheduler.cancel(previous.reference)
            presenter.remove(key: key)
        }
        let start = Date().addingTimeInterval(30)
        let item = AlertItem(reference: AlertReference(kind: .preview, calendarID: "preview", itemID: UUID().uuidString, occurrence: nil),
            title: "테스트 · 예약 알림", start: start, end: start.addingTimeInterval(1800), location: nil,
            notes: "알림 예약과 화면 표시를 확인하는 테스트입니다.", meetingURL: nil,
            calendarName: "테스트", color: .systemBlue, isReminder: false, eventID: nil)
        previews[item.key] = item
        scheduledTestKey = item.key
        scheduler.snooze(item.scheduled, until: start)
        persistScheduler()
        let timer = Timer(fire: start, interval: 0, repeats: false) { [weak self] _ in self?.tick() }
        scheduledTestTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        tick()
    }

    @objc func openSettings() {
        if let settingsWindow { settingsWindow.present(); return }
        let controller = SettingsWindowController(loadSnapshot: { [weak self] in
            self?.settingsSnapshot() ?? CalendarSettingsSnapshot(config: Config(), calendars: [], colors: [:], access: .denied)
        }, saveConfig: { [weak self] config, baseline in
            guard let self else { return }
            if config.selectedCalendarIDs != baseline.selectedCalendarIDs && !self.eventsOK {
                throw ConfigurationError.calendarAccessChanged
            }
            try Config.file.save(config, expecting: baseline)
            CFG = config
            Config.loadedAt = Config.file.modifiedAt
            self.sourceRevision += 1
            // Close settings before any newly eligible alert is presented.
            DispatchQueue.main.async { [weak self] in self?.tick() }
        }, requestAccess: { [weak self] in
            guard let self else { return }
            if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
                self.store.requestFullAccessToEvents { [weak self] _, _ in
                    DispatchQueue.main.async { self?.sourceChanged() }
                }
            } else {
                self.openPrivacy()
            }
        })
        controller.onClose = { [weak self] in self?.settingsWindow = nil }
        settingsWindow = controller
        controller.present()
    }

    @objc func openCalendar() { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app")) }
    @objc func openPrivacy() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!) }
    @objc func openConfig() { NSWorkspace.shared.open(Config.url) }
    @objc func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
