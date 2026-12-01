import Cocoa

enum CalendarAccessState {
    case allowed, notRequested, denied, restricted
}

struct CalendarSettingsSnapshot {
    let config: Config
    let calendars: [CalendarDescriptor]
    let colors: [String: NSColor]
    let access: CalendarAccessState
}

private final class CalendarListDocumentView: NSView {
    override var isFlipped: Bool { true }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let loadSnapshot: () -> CalendarSettingsSnapshot
    private let saveConfig: (Config, Config) throws -> Void
    private let requestAccess: () -> Void
    var onClose: (() -> Void)?

    private var snapshot: CalendarSettingsSnapshot
    private var baseline: Config
    private var selection: CalendarSelection
    private var initialSelectionIDs: Set<String>
    private let calendarRows = NSStackView()
    private let calendarScroll = NSScrollView()
    private let selectionSummary = NSTextField(wrappingLabelWithString: "")
    private let selectionNote = NSTextField(wrappingLabelWithString: "")
    private let permissionButton = NSButton(title: "", target: nil, action: nil)
    private let selectAllButton = NSButton(title: "전체 선택", target: nil, action: nil)
    private let clearButton = NSButton(title: "전체 해제", target: nil, action: nil)
    private let alertTimes = NSTextField(string: "")
    private let snooze = NSTextField(string: "")
    private let allDisplays = NSButton(checkboxWithTitle: "모든 모니터에 알림 표시", target: nil, action: nil)
    private let reminders = NSButton(checkboxWithTitle: "시간이 지정된 미리알림도 표시", target: nil, action: nil)
    private let skipDeclined = NSButton(checkboxWithTitle: "거절한 일정은 알리지 않기", target: nil, action: nil)
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    init(loadSnapshot: @escaping () -> CalendarSettingsSnapshot,
         saveConfig: @escaping (Config, Config) throws -> Void, requestAccess: @escaping () -> Void) {
        self.loadSnapshot = loadSnapshot
        self.saveConfig = saveConfig
        self.requestAccess = requestAccess
        let initial = loadSnapshot()
        snapshot = initial
        baseline = initial.config
        selection = CalendarSelection(config: initial.config, calendars: initial.calendars)
        initialSelectionIDs = selection.selectedIDs
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "TimePop 설정"
        window.minSize = NSSize(width: 680, height: 680)
        if let visible = NSScreen.main?.visibleFrame {
            var frame = window.frame
            frame.size.height = max(window.minSize.height, min(frame.height, visible.height - 24))
            window.setFrame(frame, display: false)
        }
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildUI()
        populateFields()
        renderCalendars()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    func present() {
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func refreshAvailability() {
        let latest = loadSnapshot()
        guard latest.calendars != snapshot.calendars || latest.colors != snapshot.colors || latest.access != snapshot.access else { return }
        snapshot = latest
        // Keep unsaved choices, including temporarily unavailable calendars.
        renderCalendars()
    }

    private func text(_ value: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
                      color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: value)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.preferredMaxLayoutWidth = 640
        return label
    }

    private func configure(_ button: NSButton, action: Selector) {
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24)
        ])
        func add(_ view: NSView) {
            root.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        }

        add(text("알림 설정", size: 24, weight: .bold))
        add(text("알림을 받을 캘린더와 시간을 선택하세요.", color: .secondaryLabelColor))

        configure(selectAllButton, action: #selector(selectAllTapped))
        configure(clearButton, action: #selector(clearTapped))
        configure(permissionButton, action: #selector(permissionTapped))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let calendarHeader = NSStackView(views: [text("알림 받을 캘린더", size: 15, weight: .semibold), spacer, selectAllButton, clearButton])
        calendarHeader.spacing = 8
        add(calendarHeader)

        calendarRows.orientation = .vertical
        calendarRows.alignment = .leading
        calendarRows.spacing = 10
        calendarRows.translatesAutoresizingMaskIntoConstraints = false
        let document = CalendarListDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(calendarRows)
        calendarScroll.documentView = document
        calendarScroll.hasVerticalScroller = true
        calendarScroll.autohidesScrollers = true
        calendarScroll.drawsBackground = false
        calendarScroll.borderType = .bezelBorder
        add(calendarScroll)
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: calendarScroll.contentView.widthAnchor),
            calendarRows.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 14),
            calendarRows.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -14),
            calendarRows.topAnchor.constraint(equalTo: document.topAnchor, constant: 14),
            calendarRows.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -14),
            calendarScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 100)
        ])
        calendarScroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        selectionSummary.font = .systemFont(ofSize: 13, weight: .medium)
        selectionSummary.identifier = NSUserInterfaceItemIdentifier("selection-summary")
        selectionSummary.preferredMaxLayoutWidth = 640
        selectionNote.font = .systemFont(ofSize: 12)
        selectionNote.textColor = .secondaryLabelColor
        selectionNote.preferredMaxLayoutWidth = 640
        add(selectionSummary)
        add(selectionNote)
        add(permissionButton)

        let divider = NSBox()
        divider.boxType = .separator
        add(divider)
        add(text("알림 방식", size: 15, weight: .semibold))
        alertTimes.setAccessibilityLabel("일정 시작 몇 분 전에 알림을 표시할지 입력")
        alertTimes.identifier = NSUserInterfaceItemIdentifier("alert-times")
        alertTimes.placeholderString = "10, 5, 0"
        alertTimes.toolTip = "0은 시작 시각입니다. 0~10,080분을 쉼표로 구분하세요."
        snooze.setAccessibilityLabel("다시 알림 간격, 분")
        snooze.identifier = NSUserInterfaceItemIdentifier("snooze-minutes")
        snooze.toolTip = "1~1,440분 사이의 정수"
        let timesLabel = text("시작 전 알림")
        timesLabel.widthAnchor.constraint(equalToConstant: 110).isActive = true
        alertTimes.widthAnchor.constraint(equalToConstant: 230).isActive = true
        let timesRow = NSStackView(views: [timesLabel, alertTimes, text("분 전 · 0 = 정각", size: 12, color: .secondaryLabelColor)])
        timesRow.spacing = 10
        add(timesRow)
        let snoozeLabel = text("다시 알림 간격")
        snoozeLabel.widthAnchor.constraint(equalToConstant: 110).isActive = true
        snooze.widthAnchor.constraint(equalToConstant: 80).isActive = true
        let snoozeRow = NSStackView(views: [snoozeLabel, snooze, text("분")])
        snoozeRow.spacing = 10
        add(snoozeRow)
        for checkbox in [allDisplays, reminders, skipDeclined] { add(checkbox) }
        add(text("캘린더 선택과 미리알림 설정은 별개입니다. 종일·생일 일정은 제외합니다.", size: 12, color: .secondaryLabelColor))

        errorLabel.textColor = .systemRed
        errorLabel.identifier = NSUserInterfaceItemIdentifier("settings-error")
        errorLabel.preferredMaxLayoutWidth = 640
        errorLabel.isHidden = true
        add(errorLabel)
        let reload = NSButton(title: "다시 불러오기", target: self, action: #selector(reloadTapped))
        reload.toolTip = "저장하지 않은 변경을 취소하고 최신 설정을 불러옵니다."
        reload.bezelStyle = .rounded
        let cancel = NSButton(title: "취소", target: self, action: #selector(cancelTapped))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        let save = NSButton(title: "저장", target: self, action: #selector(saveTapped))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        let footerSpacer = NSView()
        footerSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let footer = NSStackView(views: [reload, footerSpacer, cancel, save])
        footer.spacing = 10
        add(footer)
    }

    private func populateFields() {
        alertTimes.stringValue = baseline.alertMinutesBefore.map(String.init).joined(separator: ", ")
        snooze.stringValue = String(baseline.snoozeMinutes)
        allDisplays.state = baseline.showOnAllDisplays ? .on : .off
        reminders.state = baseline.includeReminders ? .on : .off
        skipDeclined.state = baseline.skipDeclined ? .on : .off
    }

    private func renderCalendars() {
        let scrollOrigin = calendarScroll.contentView.bounds.origin
        for row in calendarRows.arrangedSubviews {
            calendarRows.removeArrangedSubview(row)
            row.removeFromSuperview()
        }
        let allowed = snapshot.access == .allowed
        selectAllButton.isEnabled = allowed && !snapshot.calendars.isEmpty
        clearButton.isEnabled = allowed
        permissionButton.isHidden = allowed
        permissionButton.isEnabled = snapshot.access != .restricted
        permissionButton.title = snapshot.access == .notRequested ? "캘린더 접근 허용" : "캘린더 권한 설정 열기"
        if !allowed {
            calendarRows.addArrangedSubview(text(snapshot.access == .restricted
                ? "이 Mac에서는 캘린더 접근이 제한되어 있습니다."
                : "캘린더 접근을 허용하면 선택할 수 있는 목록이 표시됩니다.", color: .secondaryLabelColor))
        } else if snapshot.calendars.isEmpty {
            calendarRows.addArrangedSubview(text("사용할 수 있는 캘린더가 없습니다. 캘린더 앱에서 계정 연결을 확인하세요.", color: .secondaryLabelColor))
        } else {
            for group in CalendarSelection.groups(snapshot.calendars) {
                let groupLabel = text(group.title, size: 12, weight: .semibold, color: .secondaryLabelColor)
                calendarRows.addArrangedSubview(groupLabel)
                groupLabel.widthAnchor.constraint(equalTo: calendarRows.widthAnchor).isActive = true
                for calendar in group.calendars {
                    let checkbox = NSButton(checkboxWithTitle: calendar.title, target: self, action: #selector(calendarToggled(_:)))
                    checkbox.identifier = NSUserInterfaceItemIdentifier(calendar.id)
                    checkbox.state = selection.selectedIDs.contains(calendar.id) ? .on : .off
                    checkbox.setAccessibilityLabel("\(group.title), \(calendar.title)")
                    checkbox.toolTip = "\(group.title) · \(calendar.title)"
                    checkbox.cell?.lineBreakMode = .byTruncatingTail
                    checkbox.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                    let dot = NSView()
                    dot.wantsLayer = true
                    dot.layer?.backgroundColor = (snapshot.colors[calendar.id] ?? .systemBlue).cgColor
                    dot.layer?.cornerRadius = 5
                    dot.widthAnchor.constraint(equalToConstant: 10).isActive = true
                    dot.heightAnchor.constraint(equalToConstant: 10).isActive = true
                    let row = NSStackView(views: [dot, checkbox])
                    row.spacing = 8
                    row.alignment = .centerY
                    calendarRows.addArrangedSubview(row)
                    row.widthAnchor.constraint(equalTo: calendarRows.widthAnchor).isActive = true
                }
            }
        }
        updateSummary()
        calendarRows.layoutSubtreeIfNeeded()
        calendarScroll.contentView.scroll(to: scrollOrigin)
        calendarScroll.reflectScrolledClipView(calendarScroll.contentView)
    }

    private func updateSummary() {
        let unavailable = selection.unavailableIDs(in: snapshot.calendars).count
        if snapshot.access != .allowed {
            selectionSummary.stringValue = "캘린더 선택을 변경하려면 접근 권한이 필요합니다."
            selectionNote.stringValue = "저장된 캘린더 선택은 유지됩니다. 다른 알림 설정은 변경할 수 있습니다."
        } else if selection.selectedIDs.isEmpty {
            selectionSummary.stringValue = "선택 0개 — 저장하면 캘린더 일정 알림이 꺼집니다."
            selectionNote.stringValue = "미리알림은 아래의 미리알림 설정에 따라 표시됩니다."
        } else {
            selectionSummary.stringValue = "선택 \(selection.selectedIDs.count)개 · 사용 가능 \(selection.selectedIDs.count - unavailable)개"
            if unavailable > 0 {
                selectionNote.stringValue = "선택한 캘린더 \(unavailable)개를 찾을 수 없습니다. 선택은 유지되며, 계정 연결이나 접근 권한을 확인해 주세요."
            } else if baseline.selectedCalendarIDs == nil {
                selectionNote.stringValue = "현재 알림 대상이 미리 선택되어 있습니다. 저장하면 선택한 캘린더만 사용합니다."
            } else {
                selectionNote.stringValue = "선택한 캘린더의 일정만 알려드립니다. 새 캘린더는 자동으로 선택하지 않습니다."
            }
        }
    }

    @objc private func calendarToggled(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        selection.setSelected(sender.state == .on, id: id)
        updateSummary()
    }

    @objc private func selectAllTapped() { selection.selectAll(snapshot.calendars); renderCalendars() }
    @objc private func clearTapped() { selection.clear(); renderCalendars() }
    @objc private func permissionTapped() { requestAccess() }
    @objc private func cancelTapped() { close() }

    @objc private func reloadTapped() {
        snapshot = loadSnapshot()
        baseline = snapshot.config
        selection = CalendarSelection(config: baseline, calendars: snapshot.calendars)
        initialSelectionIDs = selection.selectedIDs
        populateFields()
        errorLabel.isHidden = true
        renderCalendars()
    }

    @objc private func saveTapped() {
        do {
            var config = baseline
            if snapshot.access != .allowed, selection.selectedIDs != initialSelectionIDs {
                throw ConfigurationError.calendarAccessChanged
            }
            do { config.alertMinutesBefore = try SettingsInput.alertMinutes(alertTimes.stringValue) }
            catch { window?.makeFirstResponder(alertTimes); throw error }
            do { config.snoozeMinutes = try SettingsInput.snoozeMinutes(snooze.stringValue) }
            catch { window?.makeFirstResponder(snooze); throw error }
            if snapshot.access == .allowed { config.selectedCalendarIDs = selection.selectedIDs.sorted() }
            config.showOnAllDisplays = allDisplays.state == .on
            config.includeReminders = reminders.state == .on
            config.skipDeclined = skipDeclined.state == .on
            try saveConfig(config, baseline)
            close()
        } catch {
            errorLabel.stringValue = error.localizedDescription
            errorLabel.isHidden = false
        }
    }

    func windowWillClose(_ notification: Notification) { onClose?() }
}
