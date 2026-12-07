import Foundation

enum AlertKind: String, Codable {
    case event, reminder, preview
}

// Calendar IDs distinguish accounts; occurrence dates distinguish recurring instances.
// Titles are deliberately absent so a rename cannot create a new alert identity.
struct AlertReference: Codable, Hashable {
    let kind: AlertKind
    let calendarID: String
    let itemID: String
    let occurrence: Date?

    var key: String {
        let parts = [kind.rawValue, calendarID, itemID, occurrence.map { String($0.timeIntervalSince1970) } ?? ""]
        return parts.map { Data($0.utf8).base64EncodedString() }.joined(separator: ":")
    }
}

struct ScheduledAlert: Codable, Equatable {
    let reference: AlertReference
    let start: Date
    var key: String { reference.key }
}

struct FiredAlert: Codable, Equatable {
    let start: Date
    var offsets: Set<Int>
}

struct SnoozedAlert: Codable, Equatable {
    let alert: ScheduledAlert
    let due: Date
}

struct AlertSchedulerState: Codable, Equatable {
    var fired: [String: FiredAlert] = [:]
    var snoozes: [String: SnoozedAlert] = [:]
    var muted: [String: ScheduledAlert] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fired = try c.decodeIfPresent([String: FiredAlert].self, forKey: .fired) ?? [:]
        snoozes = try c.decodeIfPresent([String: SnoozedAlert].self, forKey: .snoozes) ?? [:]
        muted = try c.decodeIfPresent([String: ScheduledAlert].self, forKey: .muted) ?? [:]
    }
}

struct AlertDelivery: Equatable {
    let alert: ScheduledAlert
    // nil denotes an explicit snooze, including one that falls after the start.
    let offset: Int?
}

struct AlertScheduler {
    static let lateGrace: TimeInterval = 120
    private(set) var state: AlertSchedulerState

    init(state: AlertSchedulerState = AlertSchedulerState()) {
        self.state = state
    }

    mutating func snooze(_ alert: ScheduledAlert, until due: Date) {
        // One reservation per occurrence, even when shown on several displays.
        state.snoozes[alert.key] = SnoozedAlert(alert: alert, due: due)
        state.muted.removeValue(forKey: alert.key)
    }

    mutating func mute(_ alert: ScheduledAlert) {
        state.muted[alert.key] = alert
        state.snoozes.removeValue(forKey: alert.key)
    }

    @discardableResult
    mutating func unmute(_ reference: AlertReference, now: Date, offsets: [Int]) -> Bool {
        guard let alert = state.muted.removeValue(forKey: reference.key) else { return false }
        reconcile(alert)
        // Restoring enables future stages without replaying elapsed notifications.
        let passed = Config.validOffsets(offsets).filter {
            alert.start.addingTimeInterval(-Double($0) * 60) <= now
        }
        mark(passed, for: alert)
        return true
    }

    mutating func cancel(_ reference: AlertReference) {
        state.snoozes.removeValue(forKey: reference.key)
        state.fired.removeValue(forKey: reference.key)
        state.muted.removeValue(forKey: reference.key)
    }

    mutating func exclude(_ reference: AlertReference) {
        // Turning a calendar off cancels its reservations, not the user's mute or delivered stages.
        state.snoozes.removeValue(forKey: reference.key)
    }

    mutating func reconcile(_ alert: ScheduledAlert) {
        if state.muted[alert.key] != nil { state.muted[alert.key] = alert }
        if let fired = state.fired[alert.key], fired.start != alert.start {
            state.fired.removeValue(forKey: alert.key)
        }
        if let snooze = state.snoozes[alert.key], snooze.alert.start != alert.start {
            // A moved event must follow its new schedule, not the old snooze.
            state.snoozes.removeValue(forKey: alert.key)
        }
    }

    mutating func deliveries(for alerts: [ScheduledAlert], now: Date, offsets values: [Int]) -> [AlertDelivery] {
        let offsets = Config.validOffsets(values)
        // Keep stages until after the event, even with alerts several days ahead.
        state.fired = state.fired.filter { $0.value.start.addingTimeInterval(86400) >= now }
        state.snoozes = state.snoozes.filter { $0.value.due.addingTimeInterval(Self.lateGrace) >= now }
        state.muted = state.muted.filter { $0.value.start.addingTimeInterval(86400) >= now }
        var seen = Set<String>()
        var result: [AlertDelivery] = []

        for alert in alerts where seen.insert(alert.key).inserted {
            reconcile(alert)
            guard state.muted[alert.key] == nil else { continue }
            let passed = offsets.filter { now >= alert.start.addingTimeInterval(-Double($0) * 60) }
            if let snooze = state.snoozes[alert.key] {
                guard snooze.due <= now else { continue }
                state.snoozes.removeValue(forKey: alert.key)
                mark(passed, for: alert)
                result.append(AlertDelivery(alert: alert, offset: nil))
                continue
            }
            guard now.timeIntervalSince(alert.start) <= Self.lateGrace else { continue }
            let fired = state.fired[alert.key]?.offsets ?? []
            guard let offset = passed.filter({ !fired.contains($0) }).min() else { continue }
            mark(passed, for: alert)
            result.append(AlertDelivery(alert: alert, offset: offset))
        }
        return result
    }

    private mutating func mark(_ offsets: [Int], for alert: ScheduledAlert) {
        var fired = state.fired[alert.key] ?? FiredAlert(start: alert.start, offsets: [])
        fired.offsets.formUnion(offsets)
        state.fired[alert.key] = fired
    }
}

struct AlertStateFile {
    let url: URL

    func load() throws -> AlertSchedulerState {
        guard FileManager.default.fileExists(atPath: url.path) else { return AlertSchedulerState() }
        return try JSONDecoder().decode(AlertSchedulerState.self, from: Data(contentsOf: url))
    }

    func save(_ state: AlertSchedulerState) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(state)
        try data.write(to: url, options: .atomic)
    }

    func restoringMutedAlert(in scheduler: AlertScheduler, alert: ScheduledAlert, now: Date,
                            offsets: [Int]) throws -> AlertScheduler? {
        var restored = scheduler
        restored.reconcile(alert)
        guard restored.unmute(alert.reference, now: now, offsets: offsets) else { return nil }
        try save(restored.state)
        return restored
    }
}
