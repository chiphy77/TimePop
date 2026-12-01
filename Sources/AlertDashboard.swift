import Cocoa

enum AlertAction { case primary, snooze, mute }

private final class AlertListDocument: NSView {
    override var isFlipped: Bool { true }
}

enum AlertTheme {
    static func adaptive(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
    static let panel = adaptive(NSColor(srgbRed: 0.80, green: 0.83, blue: 0.87, alpha: 1),
                                NSColor(srgbRed: 0.13, green: 0.15, blue: 0.18, alpha: 1))
    static let card = adaptive(NSColor(srgbRed: 0.86, green: 0.89, blue: 0.93, alpha: 1),
                               NSColor(srgbRed: 0.18, green: 0.20, blue: 0.235, alpha: 1))
    static let secondary = adaptive(NSColor(srgbRed: 0.28, green: 0.31, blue: 0.35, alpha: 1),
                                    NSColor(srgbRed: 0.73, green: 0.77, blue: 0.82, alpha: 1))
    static let current = adaptive(NSColor(srgbRed: 0.70, green: 0.14, blue: 0.09, alpha: 1),
                                 NSColor(srgbRed: 1, green: 0.55, blue: 0.50, alpha: 1))
    static let soon = adaptive(NSColor(srgbRed: 0.58, green: 0.32, blue: 0, alpha: 1),
                              NSColor(srgbRed: 1, green: 0.72, blue: 0.35, alpha: 1))
    static let upcoming = adaptive(NSColor(srgbRed: 0.09, green: 0.33, blue: 0.75, alpha: 1),
                                  NSColor(srgbRed: 0.50, green: 0.70, blue: 1, alpha: 1))
}

private func dashboardLabel(_ text: String = "", size: CGFloat = 14, weight: NSFont.Weight = .regular) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = .systemFont(ofSize: size, weight: weight)
    label.maximumNumberOfLines = 1
    label.cell?.truncatesLastVisibleLine = true
    return label
}

final class AlertCardView: NSView {
    static let height: CGFloat = 252
    private(set) var item: AlertItem
    private var resolved = true
    private var snoozeMinutes = 5
    private var errorMessage: String?
    private let status = dashboardLabel(size: 13, weight: .semibold)
    private let calendarLabel = dashboardLabel(size: 13)
    private let calendarDot = NSView()
    private let titleLabel = dashboardLabel(size: 28, weight: .bold)
    private let timeLabel = dashboardLabel(size: 15, weight: .medium)
    private let locationLabel = dashboardLabel(size: 13)
    private let errorLabel = dashboardLabel(size: 12)
    private let primary = NSButton(title: "", target: nil, action: nil)
    private let snooze = NSButton(title: "", target: nil, action: nil)
    private let mute = NSButton(title: "이 일정 알림 끄기", target: nil, action: nil)
    private let details = NSButton(title: "자세히", target: nil, action: nil)
    private var popover: NSPopover?
    var onAction: ((AlertAction, String) -> Void)?

    init(item: AlertItem, snoozeMinutes: Int, now: Date) {
        self.item = item
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(item.key)
        wantsLayer = true
        layer?.backgroundColor = AlertTheme.card.cgColor
        layer?.cornerRadius = 14
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        heightAnchor.constraint(equalToConstant: Self.height).isActive = true

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16)
        ])
        func add(_ view: NSView, height: CGFloat) {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            view.heightAnchor.constraint(equalToConstant: height).isActive = true
        }
        status.widthAnchor.constraint(equalToConstant: 180).isActive = true
        calendarLabel.textColor = .labelColor
        calendarLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        calendarDot.wantsLayer = true
        calendarDot.layer?.cornerRadius = 5
        calendarDot.widthAnchor.constraint(equalToConstant: 10).isActive = true
        calendarDot.heightAnchor.constraint(equalToConstant: 10).isActive = true
        let metadata = NSStackView(views: [status, calendarDot, calendarLabel])
        metadata.alignment = .centerY
        metadata.spacing = 12
        add(metadata, height: 22)
        titleLabel.maximumNumberOfLines = 2
        status.identifier = NSUserInterfaceItemIdentifier("card-status")
        titleLabel.setAccessibilityLabel(item.title)
        add(titleLabel, height: 64)
        add(timeLabel, height: 20)
        locationLabel.textColor = AlertTheme.secondary
        add(locationLabel, height: 18)

        for (button, selector) in [(primary, #selector(primaryTapped)), (snooze, #selector(snoozeTapped)),
                                   (mute, #selector(muteTapped)), (details, #selector(detailsTapped))] {
            button.target = self
            button.action = selector
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.font = .systemFont(ofSize: 14, weight: button === primary ? .semibold : .regular)
        }
        primary.bezelColor = .systemBlue
        primary.identifier = NSUserInterfaceItemIdentifier("primary")
        snooze.identifier = NSUserInterfaceItemIdentifier("snooze")
        mute.identifier = NSUserInterfaceItemIdentifier("mute")
        details.identifier = NSUserInterfaceItemIdentifier("details")
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let actions = NSStackView(views: [primary, snooze, mute, spacer, details])
        actions.spacing = 8
        add(actions, height: 34)
        errorLabel.textColor = AlertTheme.current
        errorLabel.identifier = NSUserInterfaceItemIdentifier("card-error")
        add(errorLabel, height: 18)
        update(item, snoozeMinutes: snoozeMinutes, now: now)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = AlertTheme.card.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    func update(_ item: AlertItem, snoozeMinutes: Int, now: Date) {
        self.snoozeMinutes = snoozeMinutes
        snooze.title = "\(snoozeMinutes)분 뒤 다시 알림"
        if resolved || self.item != item {
            self.item = item
            resolved = false
            titleLabel.stringValue = item.title
            titleLabel.toolTip = item.title
            titleLabel.textColor = .labelColor
            titleLabel.setAccessibilityLabel(item.title)
            calendarLabel.stringValue = (item.isReminder ? "할 일 · " : "") + item.calendarName
            calendarLabel.toolTip = calendarLabel.stringValue
            calendarDot.layer?.backgroundColor = item.color.cgColor
            calendarDot.layer?.opacity = 1
            timeLabel.stringValue = dfDay.string(from: item.start) + (item.end.map {
                " – " + (Calendar.current.isDate(item.start, inSameDayAs: $0) ? dfTime.string(from: $0) : dfDay.string(from: $0))
            } ?? "")
            locationLabel.stringValue = item.location ?? (item.meetingURL != nil ? "온라인 회의" : "")
            locationLabel.toolTip = item.location
            primary.title = item.meetingURL != nil ? "회의 참여" : (item.isReminder ? "미리알림 열기" : "캘린더에서 보기")
            for button in [primary, snooze, mute, details] { button.isEnabled = true }
            errorLabel.stringValue = ""
            errorMessage = nil
        }
        updateTime(now)
    }

    func updateTime(_ now: Date) {
        guard !resolved else { return }
        let seconds = item.start.timeIntervalSince(now)
        status.stringValue = alertStatusText(start: item.start, end: item.end, reminder: item.isReminder, now: now)
        if !item.isReminder, let end = item.end, end <= now {
            status.textColor = AlertTheme.secondary
        } else if seconds <= 0 {
            status.textColor = AlertTheme.current
        } else if seconds <= 60 {
            status.textColor = AlertTheme.soon
        } else {
            status.textColor = seconds <= 300 ? AlertTheme.soon : AlertTheme.upcoming
        }
        if errorMessage == nil {
            let due = now.addingTimeInterval(Double(snoozeMinutes) * 60)
            var hint = "다시 알림 예정: " + dfTime.string(from: due)
            if due >= item.start {
                let minutes = max(0, Int(due.timeIntervalSince(item.start) / 60))
                let boundary = item.isReminder ? "마감" : "시작"
                hint += minutes == 0 ? " · \(boundary) 시각 이후" : " · \(boundary) \(minutes)분 후"
            }
            errorLabel.stringValue = hint
            errorLabel.toolTip = hint
            errorLabel.textColor = AlertTheme.secondary
        }
    }

    func resolve(_ message: String) {
        guard !resolved else { return }
        resolved = true
        popover?.close()
        status.stringValue = "처리됨"
        status.textColor = AlertTheme.secondary
        titleLabel.stringValue = message
        titleLabel.textColor = AlertTheme.secondary
        titleLabel.toolTip = nil
        titleLabel.setAccessibilityLabel(message)
        calendarLabel.stringValue = ""
        calendarDot.layer?.opacity = 0
        timeLabel.stringValue = ""
        locationLabel.stringValue = "다른 알림은 계속 표시됩니다."
        errorLabel.stringValue = ""
        errorLabel.toolTip = nil
        errorMessage = nil
        for button in [primary, snooze, mute, details] { button.isEnabled = false }
    }

    func showError(_ message: String) {
        errorMessage = message
        errorLabel.stringValue = message
        errorLabel.toolTip = message
        errorLabel.textColor = AlertTheme.current
    }

    func closeDetails() { popover?.close(); popover = nil }

    @objc private func primaryTapped() { onAction?(.primary, item.key) }
    @objc private func snoozeTapped() { onAction?(.snooze, item.key) }
    @objc private func muteTapped() { onAction?(.mute, item.key) }
    @objc private func detailsTapped() {
        let viewController = NSViewController()
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: min(600, max(320, bounds.width - 40)), height: 360))
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: scroll.bounds)
        text.backgroundColor = AlertTheme.card
        text.textColor = .labelColor
        text.isEditable = false
        text.isSelectable = true
        text.font = .systemFont(ofSize: 15)
        text.textContainerInset = NSSize(width: 16, height: 16)
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        text.string = [item.title, timeLabel.stringValue, item.location, item.notes, item.meetingURL?.absoluteString]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        scroll.documentView = text
        viewController.view = scroll
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = viewController
        self.popover = popover
        popover.show(relativeTo: details.bounds, of: details, preferredEdge: .maxY)
    }
}

final class AlertDashboardView: NSView {
    let contentSurface = NSView()
    private var preferredSurfaceHeight: NSLayoutConstraint!
    private var initialCardCount: Int?
    private let summary = dashboardLabel(size: 14)
    private let incomingLabel = dashboardLabel(size: 14, weight: .semibold)
    private let incomingButton = NSButton(title: "보기", target: nil, action: nil)
    private let overflowLabel = dashboardLabel(size: 12)
    let scrollView = NSScrollView()
    private let rows = NSStackView()
    private(set) var cards: [String: AlertCardView] = [:]
    private var activeItems: [AlertItem] = []
    private var incomingKey: String?
    private var scrollObserver: NSObjectProtocol?
    var onAction: ((AlertAction, String) -> Void)?
    var onHide: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        contentSurface.wantsLayer = true
        contentSurface.layer?.cornerRadius = 20
        contentSurface.layer?.borderWidth = 1
        contentSurface.layer?.shadowColor = NSColor.black.cgColor
        contentSurface.layer?.shadowOpacity = 0.25
        contentSurface.layer?.shadowRadius = 24
        contentSurface.layer?.shadowOffset = CGSize(width: 0, height: -6)
        contentSurface.translatesAutoresizingMaskIntoConstraints = false
        contentSurface.identifier = NSUserInterfaceItemIdentifier("alert-surface")
        addSubview(contentSurface)
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        contentSurface.addSubview(root)
        let preferredWidth = contentSurface.widthAnchor.constraint(equalToConstant: 960)
        preferredWidth.priority = .defaultHigh
        preferredSurfaceHeight = contentSurface.heightAnchor.constraint(equalToConstant: 460)
        preferredSurfaceHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            contentSurface.centerXAnchor.constraint(equalTo: centerXAnchor),
            contentSurface.centerYAnchor.constraint(equalTo: centerYAnchor),
            contentSurface.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -64),
            contentSurface.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, constant: -64),
            contentSurface.heightAnchor.constraint(lessThanOrEqualToConstant: 1000),
            preferredWidth,
            preferredSurfaceHeight,
            root.leadingAnchor.constraint(equalTo: contentSurface.leadingAnchor, constant: 24),
            root.trailingAnchor.constraint(equalTo: contentSurface.trailingAnchor, constant: -24),
            root.topAnchor.constraint(equalTo: contentSurface.topAnchor, constant: 24),
            root.bottomAnchor.constraint(equalTo: contentSurface.bottomAnchor, constant: -24)
        ])
        func add(_ view: NSView, height: CGFloat? = nil) {
            root.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
            if let height { view.heightAnchor.constraint(equalToConstant: height).isActive = true }
        }
        summary.textColor = AlertTheme.secondary
        summary.identifier = NSUserInterfaceItemIdentifier("dashboard-summary")
        incomingLabel.identifier = NSUserInterfaceItemIdentifier("incoming-message")
        overflowLabel.identifier = NSUserInterfaceItemIdentifier("overflow-message")
        let heading = NSStackView(views: [dashboardLabel("일정 알림", size: 30, weight: .bold), summary])
        heading.orientation = .vertical
        heading.alignment = .leading
        heading.spacing = 5
        let close = NSButton(title: "화면 닫기", target: self, action: #selector(hideTapped))
        close.bezelStyle = .rounded
        close.controlSize = .large
        close.keyEquivalent = "\u{1b}"
        close.toolTip = "현재 화면만 닫습니다. 다음 알림은 유지되며 메뉴바에서 다시 볼 수 있습니다."
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let header = NSStackView(views: [heading, spacer, close])
        header.alignment = .centerY
        add(header, height: 56)

        let banner = NSView()
        banner.wantsLayer = true
        banner.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.08).cgColor
        banner.layer?.cornerRadius = 8
        incomingLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        incomingButton.target = self
        incomingButton.action = #selector(showIncoming)
        incomingButton.bezelStyle = .rounded
        incomingButton.isHidden = true
        let bannerRow = NSStackView(views: [incomingLabel, incomingButton])
        bannerRow.spacing = 12
        bannerRow.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(bannerRow)
        NSLayoutConstraint.activate([
            bannerRow.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 14),
            bannerRow.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -14),
            bannerRow.centerYAnchor.constraint(equalTo: banner.centerYAnchor)
        ])
        add(banner, height: 44)
        incomingLabel.stringValue = "일정별로 참여하거나 다시 알림을 예약할 수 있습니다."

        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 14
        rows.translatesAutoresizingMaskIntoConstraints = false
        let document = AlertListDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)
        scrollView.documentView = document
        // An overlay scroller never changes the content width when it appears.
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            rows.topAnchor.constraint(equalTo: document.topAnchor),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor)
        ])
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView, queue: .main) { [weak self] _ in self?.updateOverflow() }
        add(scrollView)
        let hint = dashboardLabel("화면을 닫아도 다음 알림은 예정대로 표시됩니다.", size: 12)
        hint.textColor = AlertTheme.secondary
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        overflowLabel.textColor = AlertTheme.secondary
        overflowLabel.setContentHuggingPriority(.required, for: .horizontal)
        let footer = NSStackView(views: [hint, overflowLabel])
        footer.spacing = 12
        add(footer, height: 24)
        updateSurfaceAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) } }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSurfaceAppearance()
    }

    private func updateSurfaceAppearance() {
        let opaqueBackdrop = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        layer?.backgroundColor = NSColor.black.withAlphaComponent(opaqueBackdrop ? 1 : 0.75).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            contentSurface.layer?.backgroundColor = AlertTheme.panel.cgColor
            contentSurface.layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    func update(items: [AlertItem], incoming: Set<String>, resolutions: [String: String], snoozeMinutes: Int, now: Date) {
        let origin = scrollView.contentView.bounds.origin
        if initialCardCount == nil, !items.isEmpty {
            let count = min(3, items.count)
            initialCardCount = count
            // Lock the size for this presentation; arrivals only extend the list.
            preferredSurfaceHeight.constant = 208 + CGFloat(count) * AlertCardView.height + CGFloat(count - 1) * rows.spacing
        }
        activeItems = items
        let activeKeys = Set(items.map { $0.key })
        for item in items {
            if let card = cards[item.key] {
                card.update(item, snoozeMinutes: snoozeMinutes, now: now)
            } else {
                let card = AlertCardView(item: item, snoozeMinutes: snoozeMinutes, now: now)
                card.onAction = { [weak self] action, key in self?.onAction?(action, key) }
                cards[item.key] = card
                rows.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            }
        }
        for (key, card) in cards where !activeKeys.contains(key) { card.resolve(resolutions[key] ?? "알림이 해제되었습니다") }
        if let item = items.first(where: { incoming.contains($0.key) }) {
            incomingKey = item.key
            let status = alertStatusText(start: item.start, end: item.end, reminder: item.isReminder, now: now)
            incomingLabel.stringValue = "새 알림 \(incoming.count)개 · \(status) · \(item.title)"
            incomingLabel.toolTip = incomingLabel.stringValue
            incomingButton.isHidden = false
        } else if let key = incomingKey, !activeKeys.contains(key) {
            incomingKey = nil
            incomingButton.isHidden = true
            incomingLabel.stringValue = "일정별로 참여하거나 다시 알림을 예약할 수 있습니다."
        }
        layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        updateTime(now)
    }

    func updateTime(_ now: Date) {
        for item in activeItems { cards[item.key]?.updateTime(now) }
        let due = activeItems.filter { $0.start <= now }.count
        summary.stringValue = "지금 확인 \(due)개 · 예정 \(activeItems.count - due)개 · 전체 \(activeItems.count)개"
        updateOverflow()
    }

    func closeDetails() { cards.values.forEach { $0.closeDetails() } }

    private func updateOverflow() {
        if let document = scrollView.documentView {
            let needsScroll = document.frame.height > scrollView.contentView.bounds.height + 1
            if scrollView.hasVerticalScroller != needsScroll {
                scrollView.hasVerticalScroller = needsScroll
                scrollView.tile()
            }
        }
        let visible = scrollView.documentVisibleRect
        var above = 0, below = 0
        for item in activeItems {
            guard let card = cards[item.key] else { continue }
            if card.frame.minY < visible.minY - 1 { above += 1 }
            if card.frame.maxY > visible.maxY + 1 { below += 1 }
        }
        overflowLabel.stringValue = above + below == 0 ? "모든 알림 표시 중" : "위에 \(above)개 · 아래에 \(below)개 더"
    }

    @objc private func showIncoming() {
        guard let key = incomingKey, let card = cards[key] else { return }
        card.scrollToVisible(card.bounds)
    }
    @objc private func hideTapped() { onHide?() }
}

private final class AlertOverlayPanel: NSPanel {
    var onDismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { onDismiss?() }
    override func performClose(_ sender: Any?) { onDismiss?() }
}

final class AlertDashboardWindowController: NSWindowController {
    let dashboard: AlertDashboardView
    private var ticker: Timer?

    init(frame: NSRect, now: @escaping () -> Date) {
        let panel = AlertOverlayPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        dashboard = AlertDashboardView(frame: NSRect(origin: .zero, size: frame.size))
        panel.contentView = dashboard
        super.init(window: panel)
        panel.onDismiss = { [weak self] in self?.dashboard.onHide?() }
        panel.setFrame(frame, display: false)
        ticker = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.dashboard.updateTime(now()) }
        RunLoop.main.add(ticker!, forMode: .common)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func close() { ticker?.invalidate(); dashboard.closeDetails(); super.close() }
    deinit { ticker?.invalidate() }
}
