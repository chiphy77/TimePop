import Cocoa

struct AlertDisplay {
    let id: String
    let frame: NSRect
    let containsMouse: Bool
    let visibleFrame: NSRect
    let name: String

    init(id: String, frame: NSRect, containsMouse: Bool, visibleFrame: NSRect? = nil, name: String = "디스플레이") {
        self.id = id
        self.frame = frame
        self.containsMouse = containsMouse
        self.visibleFrame = visibleFrame ?? frame
        self.name = name
    }

    static func connected() -> [AlertDisplay] {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.enumerated().map { index, screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return AlertDisplay(id: number?.stringValue ?? "screen-\(index)", frame: screen.frame,
                                containsMouse: NSMouseInRect(mouse, screen.frame, false), visibleFrame: screen.visibleFrame, name: screen.localizedName)
        }
    }
}

final class AlertPresenter {
    private(set) var inbox = AlertInbox()
    private(set) var items: [String: AlertItem] = [:]
    private(set) var windows: [String: AlertDashboardWindowController] = [:]
    private(set) var compactWindows: [String: CompactAlertWindowController] = [:]
    private(set) var modeSession = AlertModeSession()
    var onSnooze: ((AlertItem, Date) -> Void)?
    var onMute: ((AlertItem) -> Void)?
    private let displays: () -> [AlertDisplay]
    private let now: () -> Date
    private let activate: () -> Void
    private let openURL: (URL) -> Bool
    private let orderWindows: Bool
    private var preferredDisplayID: String?
    private var resolutions: [String: String] = [:]
    private var snoozeMinutes = 5
    private var allDisplays = true
    private var compactSelectedKey: String?
    private var expandedCompact = false
    private var compactHasNew = false

    init(displays: @escaping () -> [AlertDisplay] = AlertDisplay.connected,
         now: @escaping () -> Date = Date.init,
         activate: @escaping () -> Void = { NSApp.activate(ignoringOtherApps: true) },
         openURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }, orderWindows: Bool = true) {
        self.displays = displays
        self.now = now
        self.activate = activate
        self.openURL = openURL
        self.orderWindows = orderWindows
    }

    var orderedItems: [AlertItem] { inbox.alerts.compactMap { items[$0.key] } }
    deinit { windows.values.forEach { $0.close() }; compactWindows.values.forEach { $0.close() } }

    func setModeSession(_ session: AlertModeSession) {
        guard modeSession != session else { return }
        let changed = modeSession.mode != session.mode || (session.mode == .presentation && modeSession.presentationDisplayID != session.presentationDisplayID)
        modeSession = session
        if changed {
            closeWindows()
            expandedCompact = false
            compactHasNew = false
            if session.mode == .normal {
                // Ending a mode never expands old notifications without a user action.
                inbox.hide()
                preferredDisplayID = nil
                compactSelectedKey = nil
            }
        }
        synchronize(incoming: [], activate: false)
    }

    func configure(snoozeMinutes: Int, allDisplays: Bool) {
        let changed = self.snoozeMinutes != snoozeMinutes || self.allDisplays != allDisplays
        self.snoozeMinutes = snoozeMinutes
        self.allDisplays = allDisplays
        if changed { reconcileScreens() }
    }

    func receive(_ incoming: [AlertItem]) {
        guard !incoming.isEmpty else { return }
        let wasPresented = inbox.isPresented
        let sorted = incoming.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            let comparison = $0.title.localizedStandardCompare($1.title)
            return comparison == .orderedSame ? $0.key < $1.key : comparison == .orderedAscending
        }
        let newKeys = Set(sorted.map { $0.key }).subtracting(items.keys)
        if !wasPresented { compactSelectedKey = sorted.first?.key }
        compactHasNew = wasPresented && !newKeys.isEmpty
        for item in sorted { items[item.key] = item; resolutions.removeValue(forKey: item.key) }
        inbox.deliver(sorted.map { $0.scheduled })
        synchronize(incoming: Set(sorted.map { $0.key }), activate: !wasPresented)
    }

    func update(_ item: AlertItem) {
        guard items[item.key] != nil else { return }
        items[item.key] = item
        inbox.update(item.scheduled)
        synchronize(incoming: [], activate: false)
    }

    func remove(key: String, message: String = "알림이 해제되었습니다") {
        items.removeValue(forKey: key)
        inbox.remove(key: key)
        if compactSelectedKey == key {
            compactSelectedKey = inbox.alerts.first?.key
            compactHasNew = false
            compactWindows.values.forEach { $0.compactView.clearError() }
        }
        resolutions[key] = message
        if inbox.alerts.isEmpty { hide() } else { synchronize(incoming: [], activate: false) }
    }

    func hide() {
        inbox.hide()
        closeWindows()
        preferredDisplayID = nil
        compactSelectedKey = nil
        expandedCompact = false
        compactHasNew = false
        resolutions.removeAll()
    }

    private func closeWindows() {
        let closing = Array(windows.values)
        windows.removeAll()
        closing.forEach { $0.close() }
        let compact = Array(compactWindows.values)
        compactWindows.removeAll()
        compact.forEach { $0.close() }
    }

    func reopen() {
        inbox.present()
        synchronize(incoming: [], activate: true)
    }

    func reconcileScreens() { synchronize(incoming: [], activate: false) }

    func handle(_ action: AlertAction, key: String) {
        // Another display may already have handled the same occurrence.
        guard let item = items[key] else { return }
        switch action {
        case .snooze:
            let due = now().addingTimeInterval(Double(snoozeMinutes) * 60)
            onSnooze?(item, due)
            remove(key: key, message: "\(dfTime.string(from: due))에 다시 알려드립니다")
        case .mute:
            onMute?(item)
            remove(key: key, message: "이번 일정의 남은 알림을 껐습니다")
        case .primary:
            let policy = currentPolicy()
            guard !policy.redacted else { return }
            let url: URL
            if let meeting = item.meetingURL {
                url = meeting
            } else if let id = item.eventID,
                      let eventURL = URL(string: "ical://ekevent/\(id)?method=show&options=more") {
                url = eventURL
            } else {
                url = URL(fileURLWithPath: item.isReminder ? "/System/Applications/Reminders.app" : "/System/Applications/Calendar.app")
            }
            guard openURL(url) else {
                windows.values.forEach { $0.dashboard.cards[key]?.showError("링크를 열지 못했습니다. 다시 시도하거나 ‘자세히’에서 주소를 확인하세요.") }
                compactWindows.values.forEach { $0.compactView.showError("열지 못했습니다. 다시 시도해 주세요.") }
                return
            }
            // Opening a link does not prove attendance; future scheduled stages remain.
            if item.meetingURL != nil { remove(key: key) }
            hide()
        }
    }

    private func synchronize(incoming: Set<String>, activate shouldActivate: Bool) {
        guard inbox.isPresented, !inbox.alerts.isEmpty else { return }
        let available = displays()
        guard !available.isEmpty else {
            closeWindows()
            return
        }
        if preferredDisplayID == nil || !available.contains(where: { $0.id == preferredDisplayID }) {
            preferredDisplayID = (available.first(where: { $0.containsMouse }) ?? available[0]).id
        }
        let policy = currentPolicy(available: available)
        if policy.redacted && expandedCompact { expandedCompact = false; closeWindows() }
        if policy.compact && !expandedCompact {
            synchronizeCompact(available: available, policy: policy)
            return
        }
        compactWindows.values.forEach { $0.close() }
        compactWindows.removeAll()
        let desired = available.filter { policy.displayIDs.contains($0.id) }
        let desiredIDs = Set(desired.map { $0.id })
        let focusID = desired.first(where: { $0.id == preferredDisplayID })?.id ?? desired.first?.id
        for id in Array(windows.keys) where !desiredIDs.contains(id) { windows.removeValue(forKey: id)?.close() }
        if shouldActivate { activate() }
        for display in desired {
            let isNew = windows[display.id] == nil
            let controller = windows[display.id] ?? AlertDashboardWindowController(frame: display.frame, now: now)
            windows[display.id] = controller
            controller.dashboard.onHide = { [weak self] in self?.hide() }
            controller.dashboard.onAction = { [weak self] action, key in self?.handle(action, key: key) }
            if controller.window?.frame != display.frame { controller.window?.setFrame(display.frame, display: false) }
            controller.dashboard.update(items: orderedItems, incoming: incoming, resolutions: resolutions,
                                        snoozeMinutes: snoozeMinutes, now: now())
            if orderWindows {
                if isNew { controller.window?.orderFrontRegardless() }
                if shouldActivate && display.id == focusID { controller.window?.makeKeyAndOrderFront(nil) }
            }
        }
    }

    private func currentPolicy(available: [AlertDisplay]? = nil) -> AlertPresentationPolicy {
        AlertPresentationPolicy.resolve(session: modeSession, availableIDs: (available ?? displays()).map { $0.id },
                                         preferredID: preferredDisplayID, allDisplays: allDisplays)
    }

    func expandCompact() {
        guard inbox.isPresented, !currentPolicy().redacted else { return }
        expandedCompact = true
        closeWindows()
        synchronize(incoming: [], activate: true)
    }

    private func synchronizeCompact(available: [AlertDisplay], policy: AlertPresentationPolicy) {
        windows.values.forEach { $0.close() }
        windows.removeAll()
        let desiredIDs = Set(policy.displayIDs)
        for id in Array(compactWindows.keys) where !desiredIDs.contains(id) { compactWindows.removeValue(forKey: id)?.close() }
        if compactSelectedKey.flatMap({ items[$0] }) == nil { compactSelectedKey = inbox.alerts.first?.key }
        for display in available where desiredIDs.contains(display.id) {
            let size = NSSize(width: min(480, display.visibleFrame.width - 32), height: 252)
            let frame = NSRect(x: display.visibleFrame.maxX - size.width - 16,
                               y: display.visibleFrame.maxY - size.height - 16, width: size.width, height: size.height)
            let isNew = compactWindows[display.id] == nil
            let controller = compactWindows[display.id] ?? CompactAlertWindowController(frame: frame)
            compactWindows[display.id] = controller
            if controller.window?.frame != frame { controller.window?.setFrame(frame, display: false) }
            controller.refresh = { [weak self] in self?.refreshCompactContent() }
            controller.compactView.onHide = { [weak self] in self?.hide() }
            controller.compactView.onPrimary = { [weak self] in
                guard let self, let key = self.compactSelectedKey else { return }
                self.handle(.primary, key: key)
            }
            controller.compactView.onSnooze = { [weak self] in
                guard let self else { return }
                if self.currentPolicy().redacted {
                    for item in self.orderedItems { self.handle(.snooze, key: item.key) }
                } else if let key = self.compactSelectedKey { self.handle(.snooze, key: key) }
            }
            controller.compactView.onExpand = { [weak self] in self?.expandCompact() }
            refreshCompactContent()
            if isNew && orderWindows { controller.window?.orderFrontRegardless() }
        }
        refreshCompactContent()
    }

    private func refreshCompactContent() {
        let redacted = currentPolicy().redacted
        let selected = compactSelectedKey.flatMap { items[$0] }
        let content = CompactAlertContent.make(session: modeSession, redacted: redacted, item: selected,
                                               count: inbox.alerts.count, hasNew: compactHasNew, now: now())
        for controller in compactWindows.values { controller.compactView.update(content, snoozeMinutes: snoozeMinutes) }
    }
}
