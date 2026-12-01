import Cocoa

struct CompactAlertContent {
    let modeLabel: String
    let title: String
    let time: String
    let announcement: String
    let primaryTitle: String?
    let redacted: Bool

    static func make(session: AlertModeSession, redacted: Bool, item: AlertItem?, count: Int, hasNew: Bool, now: Date) -> Self {
        if redacted {
            return Self(modeLabel: session.label(now: now), title: "예정된 일정 알림 \(count)개",
                        time: "일정 제목과 내용은 숨겨져 있습니다.",
                        announcement: session.presentationDisplayID == nil ? "메뉴바에서 알림을 다시 확인할 수 있습니다." : "지정한 화면을 찾을 수 없어 내용을 숨겼습니다.",
                        primaryTitle: nil, redacted: true)
        }
        return Self(modeLabel: session.label(now: now), title: item?.title ?? "예정된 일정 알림",
                    time: item.map { alertStatusText(start: $0.start, end: $0.end, reminder: $0.isReminder, now: now) + " · " + dfTime.string(from: $0.start) } ?? "",
                    announcement: hasNew && count > 1 ? "새 알림이 추가되었습니다 · 전체 \(count)개" : "확인할 알림 \(count)개",
                    primaryTitle: item.map { $0.meetingURL != nil ? "회의 참여" : ($0.isReminder ? "미리알림 열기" : "캘린더 보기") }, redacted: false)
    }
}

final class CompactAlertView: NSView {
    private let modeLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(wrappingLabelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let announcement = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let primary = NSButton(title: "회의 참여", target: nil, action: nil)
    private let snooze = NSButton(title: "", target: nil, action: nil)
    private let expand = NSButton(title: "전체 보기", target: nil, action: nil)
    private var errorMessage: String?
    var onPrimary: (() -> Void)?
    var onSnooze: (() -> Void)?
    var onExpand: (() -> Void)?
    var onHide: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.borderWidth = 1
        updateColors()
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 8
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            root.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            root.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16)
        ])
        func add(_ view: NSView, height: CGFloat) {
            root.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
            view.heightAnchor.constraint(equalToConstant: height).isActive = true
        }
        modeLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        modeLabel.textColor = AlertTheme.secondary
        modeLabel.identifier = NSUserInterfaceItemIdentifier("compact-mode")
        modeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let close = NSButton(title: "닫기", target: self, action: #selector(hideTapped))
        close.bezelStyle = .rounded
        close.controlSize = .small
        close.identifier = NSUserInterfaceItemIdentifier("compact-close")
        let header = NSView()
        for view in [modeLabel, close] { view.translatesAutoresizingMaskIntoConstraints = false; header.addSubview(view) }
        NSLayoutConstraint.activate([
            modeLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            modeLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            modeLabel.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -8),
            close.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            close.centerYAnchor.constraint(equalTo: header.centerYAnchor)
        ])
        add(header, height: 22)
        titleLabel.font = .systemFont(ofSize: 20, weight: .bold)
        titleLabel.maximumNumberOfLines = 2
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.identifier = NSUserInterfaceItemIdentifier("compact-title")
        add(titleLabel, height: 52)
        for label in [timeLabel, announcement, hint] {
            label.font = .systemFont(ofSize: 12)
            label.textColor = AlertTheme.secondary
            label.lineBreakMode = .byTruncatingTail
        }
        timeLabel.identifier = NSUserInterfaceItemIdentifier("compact-time")
        announcement.identifier = NSUserInterfaceItemIdentifier("compact-announcement")
        hint.identifier = NSUserInterfaceItemIdentifier("compact-hint")
        add(timeLabel, height: 18)
        add(announcement, height: 18)
        for (button, action, id) in [(primary, #selector(primaryTapped), "compact-primary"),
                                     (snooze, #selector(snoozeTapped), "compact-snooze"),
                                     (expand, #selector(expandTapped), "compact-expand")] {
            button.target = self
            button.action = action
            button.bezelStyle = .rounded
            button.identifier = NSUserInterfaceItemIdentifier(id)
        }
        primary.bezelColor = .systemBlue
        add(NSStackView(views: [primary, snooze, expand]), height: 32)
        add(hint, height: 18)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = AlertTheme.panel.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    func update(_ content: CompactAlertContent, snoozeMinutes: Int) {
        modeLabel.stringValue = content.modeLabel
        titleLabel.stringValue = content.title
        titleLabel.toolTip = content.redacted ? nil : content.title
        titleLabel.setAccessibilityLabel(content.title)
        timeLabel.stringValue = content.time
        announcement.stringValue = content.announcement
        primary.isHidden = content.primaryTitle == nil
        primary.title = content.primaryTitle ?? ""
        expand.isHidden = content.redacted
        snooze.title = content.redacted ? "전체 \(snoozeMinutes)분 뒤 다시 알림" : "\(snoozeMinutes)분 뒤 다시 알림"
        if let errorMessage {
            hint.stringValue = errorMessage
            hint.textColor = AlertTheme.current
        } else {
            hint.stringValue = content.redacted ? "닫아도 알림은 메뉴바에 남습니다." : "전체 보기는 선택한 화면에만 표시합니다."
            hint.textColor = AlertTheme.secondary
        }
        layoutSubtreeIfNeeded()
    }

    func showError(_ message: String) { errorMessage = message; hint.stringValue = message; hint.textColor = AlertTheme.current }
    func clearError() { errorMessage = nil }
    @objc private func primaryTapped() { onPrimary?() }
    @objc private func snoozeTapped() { onSnooze?() }
    @objc private func expandTapped() { onExpand?() }
    @objc private func hideTapped() { onHide?() }
}

private final class CompactAlertPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class CompactAlertWindowController: NSWindowController {
    let compactView: CompactAlertView
    var refresh: (() -> Void)?
    private var ticker: Timer?

    init(frame: NSRect) {
        let panel = CompactAlertPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        compactView = CompactAlertView(frame: NSRect(origin: .zero, size: frame.size))
        panel.contentView = compactView
        super.init(window: panel)
        panel.setFrame(frame, display: false)
        ticker = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh?() }
        RunLoop.main.add(ticker!, forMode: .common)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func close() { ticker?.invalidate(); super.close() }
    deinit { ticker?.invalidate() }
}
