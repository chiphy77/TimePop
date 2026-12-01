import Cocoa

struct AlertItem: Equatable {
    let reference: AlertReference
    let title: String
    let start: Date
    let end: Date?
    let location: String?
    let notes: String?
    let meetingURL: URL?
    let calendarName: String
    let color: NSColor
    let isReminder: Bool
    let eventID: String?

    var key: String { reference.key }
    var scheduled: ScheduledAlert { ScheduledAlert(reference: reference, start: start) }
}
