import Cocoa

private final class AlertModeMenuAction: NSObject {
    let perform: () -> Void
    init(_ perform: @escaping () -> Void) { self.perform = perform }
    @objc func run(_ sender: Any?) { perform() }
}

enum AlertModeMenu {
    static func make(session: AlertModeSession, displays: [AlertDisplay], now: Date,
                     selectMode: @escaping (AlertMode, Int) -> Void, selectDisplay: @escaping (String?) -> Void) -> NSMenu {
        func action(_ title: String, _ block: @escaping () -> Void) -> NSMenuItem {
            let handler = AlertModeMenuAction(block)
            let item = NSMenuItem(title: title, action: #selector(AlertModeMenuAction.run(_:)), keyEquivalent: "")
            item.target = handler
            item.representedObject = handler
            return item
        }
        func note(_ title: String) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            return item
        }
        let menu = NSMenu()
        menu.addItem(note(session.label(now: now)))
        menu.addItem(.separator())
        let normal = action("일반 모드로 전환") { selectMode(.normal, 0) }
        normal.state = session.mode == .normal ? .on : .off
        menu.addItem(normal)
        for mode in [AlertMode.meeting, .presentation] {
            let item = NSMenuItem(title: "\(mode.title) 모드", action: nil, keyEquivalent: "")
            item.state = session.mode == mode ? .on : .off
            let durations = NSMenu()
            for (minutes, title) in [(15, "15분"), (30, "30분"), (60, "1시간"), (120, "2시간")] {
                durations.addItem(action(title) { selectMode(mode, minutes) })
            }
            item.submenu = durations
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let target = NSMenuItem(title: "발표 알림 표시", action: nil, keyEquivalent: "")
        let targets = NSMenu()
        let hidden = action("내용 숨김 · 현재 화면") { selectDisplay(nil) }
        hidden.state = session.presentationDisplayID == nil ? .on : .off
        targets.addItem(hidden)
        for (index, display) in displays.enumerated() {
            let title = "\(index + 1). \(display.name) (\(Int(display.frame.width))×\(Int(display.frame.height)))"
            let item = action(title) { selectDisplay(display.id) }
            item.state = session.presentationDisplayID == display.id ? .on : .off
            item.toolTip = "지정한 화면에는 알림 내용이 표시됩니다. 화면 공유 여부는 자동으로 확인하지 않습니다."
            targets.addItem(item)
        }
        if let id = session.presentationDisplayID, !displays.contains(where: { $0.id == id }) {
            targets.addItem(note("지정한 화면을 찾을 수 없음 · 내용 숨김 적용"))
        }
        targets.addItem(.separator())
        targets.addItem(note("지정 화면에서는 알림 내용이 표시됩니다."))
        target.submenu = targets
        menu.addItem(target)
        menu.addItem(.separator())
        menu.addItem(note("회의·발표 중에는 알림음과 자동 포커스 전환을 끕니다."))
        menu.addItem(note("종료 후 새 알림부터 일반 모드로 표시합니다."))
        return menu
    }
}
