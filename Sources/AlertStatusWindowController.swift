import Cocoa

private final class RestoreAlertButton: NSButton {
    var reference: AlertReference?
}

private final class AlertStatusContentView: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(rect: bounds).fill()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

final class AlertStatusWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let loadSnapshot: () -> AlertStatusSnapshot
    private let restoreAlert: (AlertReference) throws -> Void
    private let openSettings: () -> Void
    private let openPermissions: (Bool) -> Void
    private let scheduleTest: () -> Void
    private(set) var snapshot: AlertStatusSnapshot
    private(set) var displayedRows: [AlertStatusRow] = []
    let table = NSTableView()
    private let summary = NSTextField(wrappingLabelWithString: "")
    private let issues = NSTextField(wrappingLabelWithString: "")
    private let feedback = NSTextField(wrappingLabelWithString: "")
    private let explanation = NSTextField(wrappingLabelWithString: "")
    private let onlyMuted = NSButton(checkboxWithTitle: "꺼둔 알림만 보기", target: nil, action: nil)
    private let eventPermission = NSButton(title: "캘린더 권한 확인", target: nil, action: nil)
    private let reminderPermission = NSButton(title: "미리알림 권한 확인", target: nil, action: nil)
    private var ticker: Timer?
    var onClose: (() -> Void)?

    init(loadSnapshot: @escaping () -> AlertStatusSnapshot,
         restoreAlert: @escaping (AlertReference) throws -> Void,
         openSettings: @escaping () -> Void, openPermissions: @escaping (Bool) -> Void,
         scheduleTest: @escaping () -> Void) {
        self.loadSnapshot = loadSnapshot
        self.restoreAlert = restoreAlert
        self.openSettings = openSettings
        self.openPermissions = openPermissions
        self.scheduleTest = scheduleTest
        snapshot = loadSnapshot()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 680),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "알림 상태"
        window.minSize = NSSize(width: 760, height: 620)
        window.isReleasedWhenClosed = false
        window.contentView = AlertStatusContentView(frame: window.contentView!.bounds)
        super.init(window: window)
        window.delegate = self
        buildContent()
        reload()
        ticker = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            guard let self, self.window?.isVisible == true else { return }
            self.reload()
        }
        RunLoop.main.add(ticker!, forMode: .common)
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { ticker?.invalidate() }
    func windowWillClose(_ notification: Notification) { ticker?.invalidate(); onClose?() }

    func present() {
        reload()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildContent() {
        guard let content = window?.contentView else { return }
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18)
        ])
        func add(_ view: NSView) {
            root.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        }
        let heading = NSTextField(labelWithString: "알림 상태")
        heading.font = .systemFont(ofSize: 24, weight: .bold)
        add(heading)
        summary.identifier = NSUserInterfaceItemIdentifier("status-summary")
        summary.font = .systemFont(ofSize: 13)
        add(summary)
        issues.identifier = NSUserInterfaceItemIdentifier("status-issues")
        issues.textColor = AlertTheme.current
        issues.font = .systemFont(ofSize: 13, weight: .semibold)
        add(issues)
        for (button, selector) in [(eventPermission, #selector(eventPermissionTapped)), (reminderPermission, #selector(reminderPermissionTapped))] {
            button.target = self; button.action = selector; button.bezelStyle = .rounded
        }
        eventPermission.identifier = NSUserInterfaceItemIdentifier("status-event-permission")
        reminderPermission.identifier = NSUserInterfaceItemIdentifier("status-reminder-permission")
        add(NSStackView(views: [eventPermission, reminderPermission]))
        explanation.font = .systemFont(ofSize: 12)
        explanation.textColor = .secondaryLabelColor
        explanation.identifier = NSUserInterfaceItemIdentifier("status-explanation")
        add(explanation)
        onlyMuted.target = self
        onlyMuted.action = #selector(filterTapped)
        onlyMuted.identifier = NSUserInterfaceItemIdentifier("status-muted-filter")
        let refresh = NSButton(title: "새로 확인", target: self, action: #selector(refreshTapped))
        let settings = NSButton(title: "캘린더 선택…", target: self, action: #selector(settingsTapped))
        let test = NSButton(title: "30초 후 테스트 알림", target: self, action: #selector(testTapped))
        test.identifier = NSUserInterfaceItemIdentifier("status-test")
        for button in [refresh, settings, test] { button.bezelStyle = .rounded }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let actions = NSStackView(views: [onlyMuted, spacer, refresh, settings, test])
        actions.spacing = 8
        add(actions)
        table.delegate = self
        table.dataSource = self
        table.rowHeight = 68
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.selectionHighlightStyle = .none
        table.identifier = NSUserInterfaceItemIdentifier("status-table")
        for (id, title, width, minimum) in [("title", "일정 · 캘린더", 330.0, 200.0), ("time", "시작·마감", 160.0, 130.0),
                                          ("reason", "알림 상태", 260.0, 190.0), ("action", "복구", 120.0, 110.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title; column.width = width; column.minWidth = minimum
            table.addTableColumn(column)
        }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        scroll.setContentHuggingPriority(.init(1), for: .vertical)
        add(scroll)
        feedback.identifier = NSUserInterfaceItemIdentifier("status-feedback")
        feedback.font = .systemFont(ofSize: 12)
        feedback.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
        add(feedback)
    }

    func reload() {
        snapshot = loadSnapshot()
        displayedRows = snapshot.rows.filter { onlyMuted.state != .on || $0.isMuted }
        let mutedCount = snapshot.rows.filter { $0.isMuted }.count
        let lastCheck = snapshot.lastTickAt.map { Self.timeFormatter.string(from: $0) } ?? "확인 전"
        summary.stringValue = "\(snapshot.modeLabel) · 선택 캘린더 \(snapshot.selectedCalendars)개 · 꺼둔 알림 \(mutedCount)개 · 최근 확인 \(lastCheck)"
        var messages = snapshot.issues
        if displayedRows.isEmpty { messages.append(onlyMuted.state == .on ? "꺼둔 알림이 없습니다." : "오늘부터 7일 안에 확인할 일정이 없습니다.") }
        issues.stringValue = messages.isEmpty ? "권한과 캘린더 선택을 확인했습니다." : messages.joined(separator: "  ")
        issues.textColor = snapshot.issues.isEmpty ? .secondaryLabelColor : AlertTheme.current
        eventPermission.isHidden = snapshot.eventsAccess
        reminderPermission.isHidden = !snapshot.includesReminders || snapshot.remindersAccess
        explanation.stringValue = snapshot.redacted
            ? "발표 모드에서는 제목과 캘린더를 숨깁니다. 일반 모드로 전환하면 일정별로 복구할 수 있습니다."
            : "오늘부터 7일간의 일정과 꺼둔 알림입니다. 캘린더 선택과 개별 알림 끄기는 별도로 적용됩니다. 다시 켜도 지난 알림은 재표시하지 않습니다."
        table.reloadData()
        if let scroll = table.enclosingScrollView { scroll.reflectScrolledClipView(scroll.contentView) }
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { displayedRows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
        guard displayedRows.indices.contains(index), let id = tableColumn?.identifier.rawValue else { return nil }
        let row = displayedRows[index]
        let source = row.source
        func lines(_ first: String, _ second: String) -> NSView {
            let title = NSTextField(labelWithString: first)
            title.font = .systemFont(ofSize: 13, weight: .medium)
            title.lineBreakMode = .byTruncatingTail
            let detail = NSTextField(labelWithString: second)
            detail.font = .systemFont(ofSize: 11)
            detail.textColor = .secondaryLabelColor
            detail.lineBreakMode = .byTruncatingTail
            let stack = NSStackView(views: [title, detail])
            stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 5
            let cell = NSTableCellView()
            stack.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                title.widthAnchor.constraint(equalTo: stack.widthAnchor), detail.widthAnchor.constraint(equalTo: stack.widthAnchor)
            ])
            return cell
        }
        switch id {
        case "title":
            let title = snapshot.redacted ? (source.alert.reference.kind == .reminder ? "할 일" : "일정") : source.title
            let subtitle = snapshot.redacted ? "내용 숨김" : [source.account, source.calendar].filter { !$0.isEmpty }.joined(separator: " · ")
            let cell = lines(title, subtitle)
            cell.toolTip = snapshot.redacted ? nil : "\(title)\n\(subtitle)"
            return cell
        case "time": return lines(Self.dateFormatter.string(from: source.alert.start), source.allDay ? "종일" : "")
        case "reason":
            let detail: String
            switch row.reason {
            case .scheduled(let date), .snoozed(let date): detail = Self.dateFormatter.string(from: date)
            default: detail = row.isMuted && row.reason != .muted ? "개별 알림 끄기도 적용됨" : ""
            }
            let cell = lines(row.reason.label, detail)
            cell.toolTip = row.reason.explanation
            return cell
        case "action":
            guard row.isMuted else { return nil }
            let button = RestoreAlertButton(title: "다시 켜기", target: self, action: #selector(restoreTapped(_:)))
            button.reference = source.alert.reference
            button.identifier = NSUserInterfaceItemIdentifier("status-restore")
            button.bezelStyle = .rounded
            button.isEnabled = row.canRestore && !snapshot.redacted
            button.toolTip = snapshot.redacted ? "일반 모드에서 일정을 확인한 뒤 복구하세요." : (row.canRestore ? "이번 일정의 남아 있는 알림만 다시 켭니다." : row.reason.explanation)
            return button
        default: return nil
        }
    }

    @objc private func restoreTapped(_ sender: RestoreAlertButton) {
        guard !snapshot.redacted, let reference = sender.reference,
              displayedRows.contains(where: { $0.source.alert.reference == reference && $0.canRestore }) else { return }
        do {
            try restoreAlert(reference)
            feedback.textColor = .labelColor
            feedback.stringValue = "알림을 다시 켰습니다. 남아 있는 알림 시각부터 표시하며, 지난 알림은 다시 띄우지 않습니다."
        } catch {
            feedback.textColor = AlertTheme.current
            feedback.stringValue = error.localizedDescription
        }
        reload()
    }
    @objc private func filterTapped() { reload() }
    @objc private func refreshTapped() { feedback.stringValue = ""; reload() }
    @objc private func settingsTapped() { openSettings() }
    @objc private func eventPermissionTapped() { openPermissions(false) }
    @objc private func reminderPermissionTapped() { openPermissions(true) }
    @objc private func testTapped() {
        scheduleTest()
        feedback.textColor = .labelColor
        feedback.stringValue = "30초 후 테스트 알림을 예약했습니다. 원본 캘린더에는 일정을 추가하지 않습니다."
    }
    private static let dateFormatter: DateFormatter = {
        let value = DateFormatter(); value.locale = Locale(identifier: "ko_KR"); value.dateFormat = "M/d a h:mm"; return value
    }()
    private static let timeFormatter: DateFormatter = {
        let value = DateFormatter(); value.locale = Locale(identifier: "ko_KR"); value.dateFormat = "a h:mm:ss"; return value
    }()
}
