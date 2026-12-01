import Cocoa

// Uses fixture calendars and in-memory save callbacks, never EventKit or user settings.
private struct UIAssertion: Error {
    let message: String
}

private func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw UIAssertion(message: message) }
}

private final class SettingsFixture {
    var config = Config()
    var calendars = [
        CalendarDescriptor(id: "work", title: "업무", accountID: "company", accountTitle: "회사 · Google"),
        CalendarDescriptor(id: "project", title: "프로젝트", accountID: "company", accountTitle: "회사 · Google"),
        CalendarDescriptor(id: "family", title: "가족", accountID: "personal", accountTitle: "개인 · iCloud"),
        CalendarDescriptor(id: "personal", title: "개인", accountID: "personal", accountTitle: "개인 · iCloud")
    ]
    var access: CalendarAccessState = .allowed
    var saved: Config?
    var rejectSave = false

    func controller() -> SettingsWindowController {
        SettingsWindowController(loadSnapshot: {
            CalendarSettingsSnapshot(config: self.config, calendars: self.calendars,
                                     colors: ["work": .systemBlue, "project": .systemPurple, "family": .systemOrange, "personal": .systemGreen], access: self.access)
        }, saveConfig: { config, _ in
            if self.rejectSave { throw ConfigurationError.changedExternally }
            self.saved = config
        }, requestAccess: {})
    }
}

private func descendants(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { descendants($0) }
}

private func control<T: NSView>(_ id: String, in controller: SettingsWindowController, as type: T.Type) throws -> T {
    guard let content = controller.window?.contentView,
          let view = descendants(content).first(where: { $0.identifier?.rawValue == id }) as? T else {
        throw UIAssertion(message: "컨트롤 없음: \(id)")
    }
    return view
}

private func press(_ title: String, in controller: SettingsWindowController) throws {
    guard let content = controller.window?.contentView,
          let button = descendants(content).compactMap({ $0 as? NSButton }).first(where: { $0.title == title }) else {
        throw UIAssertion(message: "버튼 없음: \(title)")
    }
    button.performClick(nil)
}

@main
struct SettingsWindowTests {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .aqua)

        let selection = SettingsFixture()
        let selectedWindow = selection.controller()
        try control("family", in: selectedWindow, as: NSButton.self).performClick(nil)
        try control("personal", in: selectedWindow, as: NSButton.self).performClick(nil)
        try press("저장", in: selectedWindow)
        try check(selection.saved?.selectedCalendarIDs == ["project", "work"], "체크한 캘린더만 저장")

        let empty = SettingsFixture()
        let emptyWindow = empty.controller()
        try press("전체 해제", in: emptyWindow)
        let summary = try control("selection-summary", in: emptyWindow, as: NSTextField.self)
        try check(summary.stringValue.contains("꺼집니다"), "선택 0개를 설명")
        try press("저장", in: emptyWindow)
        try check(empty.saved?.selectedCalendarIDs == [], "선택 0개 저장")

        let unavailable = SettingsFixture()
        unavailable.config.selectedCalendarIDs = ["work", "personal"]
        let unavailableWindow = unavailable.controller()
        unavailable.calendars.removeAll { $0.id == "personal" }
        unavailableWindow.refreshAvailability()
        try press("저장", in: unavailableWindow)
        try check(unavailable.saved?.selectedCalendarIDs == ["personal", "work"], "일시적으로 사라진 선택 유지")

        let denied = SettingsFixture()
        denied.access = .denied
        denied.calendars = []
        let deniedWindow = denied.controller()
        try press("저장", in: deniedWindow)
        try check(denied.saved != nil && denied.saved?.selectedCalendarIDs == nil, "권한이 없을 때 기존 선택 방식 보존")

        let revoked = SettingsFixture()
        let revokedWindow = revoked.controller()
        try press("전체 해제", in: revokedWindow)
        revoked.access = .denied
        revoked.calendars = []
        revokedWindow.refreshAvailability()
        try press("저장", in: revokedWindow)
        try check(revoked.saved == nil, "선택 편집 중 권한이 없어지면 변경을 조용히 버리지 않음")
        revokedWindow.close()

        let invalid = SettingsFixture()
        let invalidWindow = invalid.controller()
        try control("alert-times", in: invalidWindow, as: NSTextField.self).stringValue = "10, 잘못된 값"
        try press("저장", in: invalidWindow)
        let inputError = try control("settings-error", in: invalidWindow, as: NSTextField.self)
        try check(invalid.saved == nil && !inputError.isHidden, "입력 오류는 같은 화면에 표시")
        invalidWindow.close()

        let conflict = SettingsFixture()
        conflict.rejectSave = true
        let conflictWindow = conflict.controller()
        try press("저장", in: conflictWindow)
        let conflictError = try control("settings-error", in: conflictWindow, as: NSTextField.self)
        try check(conflict.saved == nil && conflictError.stringValue.contains("다시 불러오기"), "저장 충돌 시 복구 방법 표시")
        conflictWindow.close()

        let preview = SettingsFixture()
        preview.config.selectedCalendarIDs = ["work", "project"]
        let previewWindow = preview.controller()
        guard let window = previewWindow.window, let content = window.contentView else { throw UIAssertion(message: "설정 창 생성 실패") }
        window.setFrame(NSRect(origin: .zero, size: window.minSize), display: false)
        content.layoutSubtreeIfNeeded()
        guard let root = content.subviews.first as? NSStackView else { throw UIAssertion(message: "설정 레이아웃 없음") }
        for view in root.arrangedSubviews where !view.isHidden {
            let frame = view.convert(view.bounds, to: content)
            try check(frame.minY >= 0 && frame.maxY <= content.bounds.height + 1, "최소 창 크기에서 내용이 잘림: \(type(of: view)) \(frame)")
            try check(frame.width > 0 && frame.height > 0, "컨트롤 크기가 0")
        }
        if CommandLine.arguments.count > 1 {
            let url = URL(fileURLWithPath: CommandLine.arguments[1])
            // Native controls finish drawing only after a window is ordered.
            // Keep this fixture behind other apps and never activate it.
            window.orderBack(nil)
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                content.cacheDisplay(in: content.bounds, to: bitmap)
                // cacheDisplay omits the window background. Export an opaque preview
                // so black text is visible in viewers with a dark transparency backdrop.
                guard let image = bitmap.cgImage,
                      let context = CGContext(data: nil, width: image.width, height: image.height,
                                              bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                else { throw UIAssertion(message: "미리보기 배경 생성 실패") }
                let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                context.setFillColor(NSColor.windowBackgroundColor.cgColor)
                context.fill(bounds)
                context.draw(image, in: bounds)
                guard let opaque = context.makeImage(),
                      let png = NSBitmapImageRep(cgImage: opaque).representation(using: .png, properties: [:])
                else { throw UIAssertion(message: "미리보기 생성 실패") }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try png.write(to: url)
            } else { throw UIAssertion(message: "미리보기 캔버스 생성 실패") }
        }
        previewWindow.close()
        print("설정 화면 8개 시나리오 통과 (가상 캘린더, 실제 앱·설정 접근 없음)")
    }
}
