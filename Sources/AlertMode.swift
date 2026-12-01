import Foundation

enum AlertMode: String, Codable {
    case normal, meeting, presentation

    var title: String {
        switch self {
        case .normal: return "일반"
        case .meeting: return "회의"
        case .presentation: return "발표"
        }
    }
}

struct AlertModeSession: Codable, Equatable {
    private(set) var mode: AlertMode = .normal
    private(set) var expiresAt: Date?
    private(set) var presentationDisplayID: String?

    var allowsSound: Bool { mode == .normal }
    var hidesMenuTitles: Bool { mode == .presentation }

    mutating func start(_ mode: AlertMode, minutes: Int, now: Date) {
        self.mode = mode
        expiresAt = mode == .normal ? nil : now.addingTimeInterval(Double(min(240, max(1, minutes))) * 60)
    }

    mutating func stop() { mode = .normal; expiresAt = nil }
    mutating func selectPresentationDisplay(_ id: String?) { presentationDisplayID = id }

    @discardableResult mutating func expire(now: Date) -> Bool {
        guard mode != .normal else { return false }
        guard let expiresAt, expiresAt > now else { stop(); return true }
        return false
    }

    func remainingMinutes(now: Date) -> Int {
        guard mode != .normal, let expiresAt else { return 0 }
        return Int(min(240, max(0, ceil(expiresAt.timeIntervalSince(now) / 60))))
    }

    func label(now: Date) -> String {
        mode == .normal ? "일반 모드" : "\(mode.title) 모드 · \(remainingMinutes(now: now))분 남음"
    }

    func menuTitle(_ title: String, reminder: Bool) -> String {
        hidesMenuTitles ? (reminder ? "예정된 할 일" : "예정된 일정") : title
    }
}

struct AlertModeFile {
    let url: URL

    func load(now: Date) throws -> AlertModeSession {
        guard FileManager.default.fileExists(atPath: url.path) else { return AlertModeSession() }
        var session = try JSONDecoder().decode(AlertModeSession.self, from: Data(contentsOf: url))
        session.expire(now: now)
        return session
    }

    func save(_ session: AlertModeSession) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(session).write(to: url, options: .atomic)
    }
}

struct AlertPresentationPolicy: Equatable {
    let compact: Bool
    let redacted: Bool
    let displayIDs: [String]

    static func resolve(session: AlertModeSession, availableIDs: [String], preferredID: String?, allDisplays: Bool) -> Self {
        guard let fallback = availableIDs.first(where: { $0 == preferredID }) ?? availableIDs.first else {
            return Self(compact: session.mode != .normal, redacted: session.mode == .presentation, displayIDs: [])
        }
        switch session.mode {
        case .normal:
            return Self(compact: false, redacted: false, displayIDs: allDisplays ? availableIDs : [fallback])
        case .meeting:
            return Self(compact: true, redacted: false, displayIDs: [fallback])
        case .presentation:
            if let chosen = session.presentationDisplayID, availableIDs.contains(chosen) {
                return Self(compact: true, redacted: false, displayIDs: [chosen])
            }
            // A missing designated display never makes another screen private.
            return Self(compact: true, redacted: true, displayIDs: [fallback])
        }
    }
}
