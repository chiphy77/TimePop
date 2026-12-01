import Foundation

struct Config: Codable, Equatable {
    static let maximumAlertMinutes = 7 * 24 * 60
    static let maximumSnoozeMinutes = 24 * 60

    var alertMinutesBefore: [Int] = [10, 5, 0]
    var snoozeMinutes: Int = 5
    var excludedCalendars: [String] = []
    // nil preserves the old exclusion-based setup until the first explicit selection.
    // [] explicitly disables calendar event alerts; reminders are independent.
    var selectedCalendarIDs: [String]?
    var showOnAllDisplays = true
    var includeReminders = true
    var skipDeclined = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Config()
        alertMinutesBefore = (try? c.decode([Int].self, forKey: .alertMinutesBefore)) ?? defaults.alertMinutesBefore
        snoozeMinutes = (try? c.decode(Int.self, forKey: .snoozeMinutes)) ?? defaults.snoozeMinutes
        excludedCalendars = (try? c.decode([String].self, forKey: .excludedCalendars)) ?? defaults.excludedCalendars
        selectedCalendarIDs = try c.decodeIfPresent([String].self, forKey: .selectedCalendarIDs)
        showOnAllDisplays = (try? c.decode(Bool.self, forKey: .showOnAllDisplays)) ?? defaults.showOnAllDisplays
        includeReminders = (try? c.decode(Bool.self, forKey: .includeReminders)) ?? defaults.includeReminders
        skipDeclined = (try? c.decode(Bool.self, forKey: .skipDeclined)) ?? defaults.skipDeclined
        normalize()
    }

    mutating func normalize() {
        alertMinutesBefore = Self.validOffsets(alertMinutesBefore)
        snoozeMinutes = min(Self.maximumSnoozeMinutes, max(1, snoozeMinutes))
        selectedCalendarIDs = selectedCalendarIDs.map { Set($0.filter { !$0.isEmpty }).sorted() }
    }

    func includesEventCalendar(id: String, title: String) -> Bool {
        if let selectedCalendarIDs { return selectedCalendarIDs.contains(id) }
        return !excludedCalendars.contains(title)
    }

    static func validOffsets(_ values: [Int]) -> [Int] {
        let offsets = Set(values.filter { (0...maximumAlertMinutes).contains($0) }).sorted(by: >)
        return offsets.isEmpty ? [0] : offsets
    }
}
