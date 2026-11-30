// TimePop (타임팝)
// macOS 캘린더·미리알림 일정을 지정 시점(기본 10분/5분/정각)에 모든 모니터 중앙에 대형 팝업으로 표시
// https://github.com/chiphy77/TimePop
import Cocoa
import EventKit

// ===== 설정 =====
// 설정 파일: ~/Library/Application Support/TimePop/config.json (없으면 기본값으로 생성, 변경 시 자동 반영)
struct Config: Codable {
    var alertMinutesBefore: [Int] = [10, 5, 0]   // 알림 시점(분 전)
    var snoozeMinutes: Int = 5                   // '다시 알림' 간격(분)
    var excludedCalendars: [String] = []         // 알림 제외 캘린더 이름
    var showOnAllDisplays: Bool = true           // 모든 모니터에 표시
    var includeReminders: Bool = true            // 미리알림(시간 지정 할 일) 포함
    var skipDeclined: Bool = true                // 거절한 일정 제외

    init() {}
    init(from d: Decoder) throws {               // 누락 키는 기본값 사용
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = Config()
        alertMinutesBefore = (try? c.decode([Int].self, forKey: .alertMinutesBefore)) ?? def.alertMinutesBefore
        snoozeMinutes = (try? c.decode(Int.self, forKey: .snoozeMinutes)) ?? def.snoozeMinutes
        excludedCalendars = (try? c.decode([String].self, forKey: .excludedCalendars)) ?? def.excludedCalendars
        showOnAllDisplays = (try? c.decode(Bool.self, forKey: .showOnAllDisplays)) ?? def.showOnAllDisplays
        includeReminders = (try? c.decode(Bool.self, forKey: .includeReminders)) ?? def.includeReminders
        skipDeclined = (try? c.decode(Bool.self, forKey: .skipDeclined)) ?? def.skipDeclined
    }

    static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TimePop")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("config.json")
    }()
    static var loadedAt: Date?

    static func load() -> Config {
        if !FileManager.default.fileExists(atPath: url.path) {
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try? enc.encode(Config()).write(to: url)
        }
        loadedAt = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        guard let data = try? Data(contentsOf: url) else { return Config() }
        do { return try JSONDecoder().decode(Config.self, from: data) }
        catch { log("설정 파일 오류, 기본값 사용: \(error)"); return Config() }
    }

    // 파일이 변경됐으면 다시 읽기
    static func reloadIfChanged() {
        let m = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        if m != loadedAt { CFG = load(); log("설정 반영: \(CFG.alertMinutesBefore)분 전, 제외 \(CFG.excludedCalendars.count)개") }
    }
}

var CFG = Config.load()
var OFFSETS: [Int] { let o = CFG.alertMinutesBefore.filter { $0 >= 0 }; return o.isEmpty ? [0] : o }
var SNOOZE_MIN: Int { max(1, CFG.snoozeMinutes) }
var EXCLUDED_CALENDARS: Set<String> { Set(CFG.excludedCalendars) }
let LATE_GRACE: TimeInterval = 120       // 시작 후 이 시간(초)까지는 늦게라도 표시

// 밝은 테마 글자색
let TEXT_MAIN = NSColor(srgbRed: 0.07, green: 0.08, blue: 0.10, alpha: 1)
let TEXT_SUB = NSColor(srgbRed: 0.30, green: 0.32, blue: 0.36, alpha: 1)

func log(_ s: String) { FileHandle.standardError.write(("[\(Date())] " + s + "\n").data(using: .utf8)!) }

struct AlertItem {
    let key: String
    let title: String
    let start: Date
    let end: Date?
    let location: String?
    let notes: String?
    let meetingURL: URL?
    let calendarName: String
    let color: NSColor
    let isReminder: Bool
    let eventID: String?
}

let dfDay: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "M월 d일 (E) a h:mm"; return f }()
let dfTime: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "a h:mm"; return f }()

func durationText(_ s: Date, _ e: Date) -> String {
    let m = Int(e.timeIntervalSince(s) / 60)
    if m <= 0 { return "" }
    if m < 60 { return "\(m)분" }
    return m % 60 == 0 ? "\(m / 60)시간" : "\(m / 60)시간 \(m % 60)분"
}

// 구글 캘린더 설명의 HTML 제거
func plainText(_ s: String?) -> String? {
    guard var t = s, !t.isEmpty else { return nil }
    t = t.replacingOccurrences(of: #"(?i)<br\s*/?>|</p>|</div>|</li>"#, with: "\n", options: .regularExpression)
    t = t.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    for (a, b) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] { t = t.replacingOccurrences(of: a, with: b) }
    t = t.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
    t = t.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
}

// 화상회의 링크 추출 (Meet/Zoom/Teams/Webex)
let meetingRegex = try! NSRegularExpression(pattern: #"https?://[^\s<>"']*(meet\.google\.com|zoom\.us|teams\.microsoft\.com|teams\.live\.com|webex\.com)[^\s<>"']*"#, options: [.caseInsensitive])
func findMeetingURL(_ texts: [String?]) -> URL? {
    for t in texts.compactMap({ $0 }) {
        if let m = meetingRegex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let r = Range(m.range, in: t) {
            return URL(string: String(t[r]))
        }
    }
    return nil
}

// ===== 팝업 창 =====
final class AlertWindowController: NSWindowController, NSWindowDelegate {
    let item: AlertItem
    var onSnooze: ((AlertItem) -> Void)?
    var onClose: ((AlertWindowController) -> Void)?
    private let badge = NSTextField(labelWithString: "")
    private let badgeBox = NSView()
    private var ticker: Timer?
    private let W: CGFloat = 860

    let screen: NSScreen
    init(item: AlertItem, index: Int, screen: NSScreen) {
        self.item = item
        self.screen = screen
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 860, height: 400),
                        styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.level = .statusBar                                   // 다른 창 위에 항상 표시
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.appearance = NSAppearance(named: .aqua)                 // 밝은 테마
        p.backgroundColor = NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 1)
        super.init(window: p)
        p.delegate = self
        buildUI()
        position(index: index)
        updateBadge()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.updateBadge() }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func label(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = TEXT_MAIN, lines: Int = 1, width: CGFloat = 760) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.maximumNumberOfLines = lines
        l.cell?.truncatesLastVisibleLine = true
        l.preferredMaxLayoutWidth = width
        l.isSelectable = false
        return l
    }

    private func button(_ t: String, _ sel: Selector) -> NSButton {
        let b = NSButton(title: t, target: self, action: sel)
        b.bezelStyle = .rounded
        b.controlSize = .large
        b.font = .systemFont(ofSize: 18, weight: .semibold)
        return b
    }

    private func iconRow(_ symbol: String, _ text: String) -> NSView {
        let img = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        img.symbolConfiguration = .init(pointSize: 20, weight: .medium)
        img.contentTintColor = TEXT_SUB
        let l = label(text, size: 20, color: TEXT_MAIN, lines: 2, width: 720)
        let r = NSStackView(views: [img, l]); r.spacing = 8; r.alignment = .centerY
        return r
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        // 좌측 캘린더 색상 바
        let bar = NSView(); bar.wantsLayer = true; bar.layer?.backgroundColor = item.color.cgColor  // 캘린더 색
        bar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(bar)

        // 상태 배지 (n분 후 시작 / 지금 시작)
        badgeBox.wantsLayer = true; badgeBox.layer?.cornerRadius = 9
        badge.font = .systemFont(ofSize: 22, weight: .bold); badge.textColor = .white
        badge.translatesAutoresizingMaskIntoConstraints = false
        badgeBox.addSubview(badge)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: badgeBox.leadingAnchor, constant: 16),
            badge.trailingAnchor.constraint(equalTo: badgeBox.trailingAnchor, constant: -16),
            badge.topAnchor.constraint(equalTo: badgeBox.topAnchor, constant: 7),
            badge.bottomAnchor.constraint(equalTo: badgeBox.bottomAnchor, constant: -7)])
        let calColor = item.color.blended(withFraction: 0.35, of: .black) ?? TEXT_SUB
        let calLabel = label((item.isReminder ? "할 일 · " : "") + item.calendarName, size: 18, weight: .semibold, color: calColor, width: 500)
        let topRow = NSStackView(views: [badgeBox, calLabel]); topRow.spacing = 12; topRow.alignment = .centerY

        let title = label(item.title, size: 42, weight: .heavy, lines: 3)

        var timeText = dfDay.string(from: item.start)
        if let e = item.end {
            timeText += " – " + (Calendar.current.isDate(item.start, inSameDayAs: e) ? dfTime.string(from: e) : dfDay.string(from: e))
            let d = durationText(item.start, e); if !d.isEmpty { timeText += "  (\(d))" }
        }
        let time = label(timeText, size: 26, weight: .semibold, color: TEXT_MAIN)

        var rows: [NSView] = [topRow, title, time]
        if let loc = item.location { rows.append(iconRow("mappin.and.ellipse", loc)) }
        if let n = item.notes {
            let nl = label(n, size: 17, color: TEXT_SUB, lines: 6)
            nl.isSelectable = true
            rows.append(nl)
        }

        // 버튼
        let ok = button("확인", #selector(okTapped)); ok.keyEquivalent = "\r"; ok.bezelColor = .systemBlue
        var btns: [NSView] = [button("캘린더에서 보기", #selector(openTapped)), button("\(SNOOZE_MIN)분 후 다시", #selector(snoozeTapped))]
        if item.meetingURL != nil { let j = button("회의 참여", #selector(joinTapped)); j.bezelColor = .systemGreen; btns.append(j) }
        btns.append(ok)
        let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let btnRow = NSStackView(views: [spacer] + btns); btnRow.spacing = 12

        let stack = NSStackView(views: rows + [btnRow])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 16
        stack.setCustomSpacing(20, after: topRow)
        stack.setCustomSpacing(30, after: rows.last!)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        let sw = W - 52 - 44
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            bar.widthAnchor.constraint(equalToConstant: 12),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 52),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 48),
            stack.widthAnchor.constraint(equalToConstant: sw),
            btnRow.widthAnchor.constraint(equalToConstant: sw)])
        stack.layoutSubtreeIfNeeded()
        window?.setContentSize(NSSize(width: W, height: stack.fittingSize.height + 48 + 36))
    }

    private func position(index: Int) {
        guard let w = window else { return }
        let scr = screen.visibleFrame      // 지정된 모니터 중앙
        let off = CGFloat(index * 40)
        w.setFrameOrigin(NSPoint(x: scr.midX - w.frame.width / 2 + off, y: scr.midY - w.frame.height / 2 + scr.height * 0.08 - off))
    }

    private func updateBadge() {
        let diff = item.start.timeIntervalSinceNow
        var text: String; let color: NSColor
        if diff > 60 {
            let m = Int(ceil(diff / 60)); text = "\(m)분 후 시작"
            color = m > 5 ? NSColor(srgbRed: 0.11, green: 0.40, blue: 0.90, alpha: 1) : NSColor(srgbRed: 0.93, green: 0.55, blue: 0.0, alpha: 1)
        } else if diff > 0 {
            text = "곧 시작 · \(Int(diff))초"; color = NSColor(srgbRed: 0.86, green: 0.15, blue: 0.15, alpha: 1)
        } else {
            let m = Int(-diff / 60); text = m == 0 ? "지금 시작" : "시작됨 · \(m)분 경과"; color = NSColor(srgbRed: 0.86, green: 0.15, blue: 0.15, alpha: 1)
        }
        if item.isReminder { text = text.replacingOccurrences(of: "시작", with: "마감") }
        badge.stringValue = text
        badgeBox.layer?.backgroundColor = color.cgColor
    }

    func bringFront(makeKey: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        if makeKey { window?.makeKeyAndOrderFront(nil) }
        window?.orderFrontRegardless()
    }

    @objc private func okTapped() { close() }
    @objc private func snoozeTapped() { onSnooze?(item); close() }
    @objc private func joinTapped() { if let u = item.meetingURL { NSWorkspace.shared.open(u) }; close() }
    @objc private func openTapped() {
        if let id = item.eventID, let u = URL(string: "ical://ekevent/\(id)?method=show&options=more") {
            NSWorkspace.shared.open(u)
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: item.isReminder ? "/System/Applications/Reminders.app" : "/System/Applications/Calendar.app"))
        }
    }
    func windowWillClose(_ notification: Notification) { ticker?.invalidate(); onClose?(self) }
}

// ===== 앱 본체 (메뉴바) =====
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let store = EKEventStore()
    var statusItem: NSStatusItem!
    var timer: Timer?
    var fired: [String: Date] = (UserDefaults.standard.dictionary(forKey: "fired") as? [String: Date]) ?? [:] {
        didSet { UserDefaults.standard.set(fired, forKey: "fired") }
    }
    var snoozes: [(due: Date, item: AlertItem)] = []
    var windows: [AlertWindowController] = []
    var cachedReminders: [AlertItem] = []

    var eventsOK: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    var remindersOK: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "calendar.badge.clock", accessibilityDescription: "TimePop")
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu(); menu.delegate = self; statusItem.menu = menu

        store.requestFullAccessToEvents { ok, err in
            log("캘린더 권한: \(ok) \(err?.localizedDescription ?? "")")
            self.store.requestFullAccessToReminders { ok2, err2 in
                log("미리알림 권한: \(ok2) \(err2?.localizedDescription ?? "")")
                DispatchQueue.main.async { self.store.reset(); self.tick() }
            }
        }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in self?.tick() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.tick() }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 2
        log("TimePop 시작")
    }

    func fetchEvents(from: Date, to: Date) -> [AlertItem] {
        guard eventsOK else { return [] }
        let cals = store.calendars(for: .event).filter { !EXCLUDED_CALENDARS.contains($0.title) && $0.type != .birthday }  // 생일 캘린더 자동 제외
        if cals.isEmpty { return [] }
        var seen = Set<String>()
        return store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: cals)).compactMap { e -> AlertItem? in
            if e.isAllDay || e.status == .canceled { return nil }
            if CFG.skipDeclined, let me = e.attendees?.first(where: { $0.isCurrentUser }), me.participantStatus == .declined { return nil }  // 거절한 일정 제외
            guard e.startDate >= from && e.startDate <= to else { return nil }
            let title = (e.title?.isEmpty == false) ? e.title! : "(제목 없음)"
            let key = "E|\(title)|\(Int(e.startDate.timeIntervalSince1970))"   // 중복 캘린더 동일 일정 1회만
            if seen.contains(key) { return nil }; seen.insert(key)
            let loc = (e.location?.isEmpty == false) ? e.location : nil
            return AlertItem(key: key, title: title, start: e.startDate, end: e.endDate, location: loc, notes: plainText(e.notes),
                             meetingURL: findMeetingURL([e.url?.absoluteString, e.location, e.notes]),
                             calendarName: e.calendar.title, color: e.calendar.color ?? NSColor.systemBlue, isReminder: false, eventID: e.eventIdentifier)
        }.sorted { $0.start < $1.start }
    }

    func refreshReminders(now: Date) {
        guard remindersOK, CFG.includeReminders else { cachedReminders = []; return }
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: now.addingTimeInterval(-LATE_GRACE - 60),
                                                         ending: max(now.addingTimeInterval(Double(OFFSETS.max()! * 60 + 120)), Calendar.current.startOfDay(for: now).addingTimeInterval(86400)), calendars: nil)
        store.fetchReminders(matching: pred) { rs in
            let items: [AlertItem] = (rs ?? []).filter { !EXCLUDED_CALENDARS.contains($0.calendar.title) }.compactMap { r in
                guard let dc = r.dueDateComponents, dc.hour != nil, let due = Calendar.current.date(from: dc) else { return nil }  // 시간 지정된 할 일만
                return AlertItem(key: "R|\(r.calendarItemIdentifier)|\(Int(due.timeIntervalSince1970))", title: r.title ?? "(제목 없음)",
                                 start: due, end: nil, location: nil, notes: plainText(r.notes),
                                 meetingURL: findMeetingURL([r.url?.absoluteString, r.notes]),
                                 calendarName: r.calendar.title, color: r.calendar.color ?? NSColor.systemOrange, isReminder: true, eventID: nil)
            }
            DispatchQueue.main.async {
                if items.count != self.cachedReminders.count { log("오늘 시간 지정 할 일: \(items.count)건") }
                self.cachedReminders = items
            }
        }
    }

    func tick() {
        Config.reloadIfChanged()
        let now = Date()
        fired = fired.filter { now.timeIntervalSince($0.value) < 86400 }
        refreshReminders(now: now)
        let horizon = now.addingTimeInterval(Double(OFFSETS.max()! * 60 + 60))
        var items = fetchEvents(from: now.addingTimeInterval(-LATE_GRACE), to: horizon)
        items += cachedReminders.filter { $0.start >= now.addingTimeInterval(-LATE_GRACE) && $0.start <= horizon }

        for item in items {
            // 도래한 알림 시점 중 아직 안 띄운 것 → 가장 시작에 가까운 것 1회만 표시
            let pending = OFFSETS.filter { now >= item.start.addingTimeInterval(Double(-$0 * 60)) && fired["\(item.key)|\($0)"] == nil }
            guard let off = pending.min() else { continue }
            for o in OFFSETS where o >= off { fired["\(item.key)|\(o)"] = now }
            if now.timeIntervalSince(item.start) > LATE_GRACE { continue }
            log("알림: \(item.title) (\(off)분 전)")
            show(item, sound: off == 0 ? "Hero" : "Glass")
        }
        let due = snoozes.filter { $0.due <= now }
        snoozes.removeAll { $0.due <= now }
        for s in due { show(s.item, sound: "Glass") }
        updateStatusTitle(now: now)
    }

    func show(_ item: AlertItem, sound: String?) {
        if let s = sound { NSSound(named: NSSound.Name(s))?.play() }
        let mouse = NSEvent.mouseLocation
        let existing = windows.filter { $0.item.key == item.key }
        if !existing.isEmpty {
            existing.forEach { $0.bringFront(makeKey: NSMouseInRect(mouse, $0.screen.frame, false)) }
            return
        }
        // 모든 모니터에 동일 팝업 표시 (하나 닫으면 전체 닫힘)
        let index = Set(windows.map { $0.item.key }).count
        let mouseScreen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        for scr in (CFG.showOnAllDisplays ? NSScreen.screens : [mouseScreen]) {
            let wc = AlertWindowController(item: item, index: index, screen: scr)
            wc.onSnooze = { [weak self] it in self?.snoozes.append((Date().addingTimeInterval(Double(SNOOZE_MIN * 60)), it)) }
            wc.onClose = { [weak self] c in
                guard let self else { return }
                self.windows.removeAll { $0 === c }
                let siblings = self.windows.filter { $0.item.key == c.item.key }
                self.windows.removeAll { $0.item.key == c.item.key }
                siblings.forEach { $0.close() }
            }
            windows.append(wc)
            wc.bringFront(makeKey: NSMouseInRect(mouse, scr.frame, false))
        }
    }

    func updateStatusTitle(now: Date) {
        guard let btn = statusItem.button else { return }
        if !eventsOK { btn.title = " 권한 필요"; return }
        if let n = fetchEvents(from: now, to: now.addingTimeInterval(3600)).first {
            let m = Int(ceil(n.start.timeIntervalSince(now) / 60))
            let t = n.title.count > 14 ? String(n.title.prefix(14)) + "…" : n.title
            btn.title = " \(m)분 후 · \(t)"
        } else { btn.title = "" }
    }

    // 메뉴바 메뉴
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let now = Date()
        let endOfDay = Calendar.current.startOfDay(for: now).addingTimeInterval(86400)
        let h = NSMenuItem(title: "오늘 남은 일정", action: nil, keyEquivalent: ""); h.isEnabled = false; menu.addItem(h)
        let list = (fetchEvents(from: now.addingTimeInterval(-LATE_GRACE), to: endOfDay)
                    + cachedReminders.filter { $0.start >= now.addingTimeInterval(-LATE_GRACE) && $0.start < endOfDay }).sorted { $0.start < $1.start }
        if list.isEmpty { let e = NSMenuItem(title: "  남은 일정 없음", action: nil, keyEquivalent: ""); e.isEnabled = false; menu.addItem(e) }
        for it in list.prefix(12) {
            let mi = NSMenuItem(title: "\(dfTime.string(from: it.start))    \(it.isReminder ? "☐ " : "")\(it.title)", action: #selector(previewItem(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = it
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        for (t, s) in [("테스트 알림 보기", #selector(testAlert)), ("설정 파일 열기", #selector(openConfig)), ("캘린더 앱 열기", #selector(openCalendar)), ("캘린더 권한 설정", #selector(openPrivacy))] as [(String, Selector)] {
            let mi = NSMenuItem(title: t, action: s, keyEquivalent: ""); mi.target = self; menu.addItem(mi)
        }
        menu.addItem(.separator())
        let q = NSMenuItem(title: "TimePop 종료", action: #selector(quit), keyEquivalent: "q"); q.target = self; menu.addItem(q)
    }

    @objc func previewItem(_ sender: NSMenuItem) { if let it = sender.representedObject as? AlertItem { show(it, sound: nil) } }
    @objc func testAlert() {
        let now = Date()
        show(AlertItem(key: "TEST|\(UUID().uuidString)", title: "테스트 알림 – 주간 업무 회의", start: now.addingTimeInterval(600), end: now.addingTimeInterval(4200),
                       location: "본사 대회의실", notes: "안건: 주간 진행 현황 공유\n화상회의는 '회의 참여' 버튼으로 바로 입장",
                       meetingURL: URL(string: "https://meet.google.com/"), calendarName: "회사업무", color: .systemBlue, isReminder: false, eventID: nil), sound: "Glass")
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
