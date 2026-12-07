import Foundation

// No titles, notes, meeting URLs, account names or item identifiers are recorded.
struct DiagnosticEvent: Codable {
    let start: Date
    let end: Date
    let selected: Bool
    let allDay: Bool
    let canceled: Bool
    let declined: Bool
}

struct CalendarDiagnostics: Codable {
    let eventAccess: String
    let reminderAccess: String
    let availableCalendars: Int
    let selectedCalendars: Int
    let unavailableSelections: Int
    let todayEligibleEvents: Int
    let todayEvents: [DiagnosticEvent]
}

struct AlertRuntimeDiagnostics: Codable {
    let recordedAt: Date
    let launchedAt: Date
    let lastTickAt: Date?
    let lastReminderFetchAt: Date?
    let reminderFetchPending: Bool
    let eventCandidates: Int
    let reminderCandidates: Int
    let deliveries: Int
    let mutedAlerts: Int
    let snoozedAlerts: Int
    let pendingAlerts: Int
    let visibleWindows: Int
    let mode: String
    let calendar: CalendarDiagnostics
}
