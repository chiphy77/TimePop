import Foundation

// Arrival order remains stable throughout a presentation. Hiding the board does
// not mark other schedules complete, and a later delivery can open it again.
struct AlertInbox {
    private(set) var alerts: [ScheduledAlert] = []
    private(set) var isPresented = false

    mutating func deliver(_ incoming: [ScheduledAlert]) {
        for alert in incoming {
            if let index = alerts.firstIndex(where: { $0.key == alert.key }) {
                alerts[index] = alert
            } else {
                alerts.append(alert)
            }
        }
        if !incoming.isEmpty { isPresented = true }
    }

    mutating func update(_ alert: ScheduledAlert) {
        guard let index = alerts.firstIndex(where: { $0.key == alert.key }) else { return }
        alerts[index] = alert
    }

    mutating func remove(key: String) {
        alerts.removeAll { $0.key == key }
        if alerts.isEmpty { isPresented = false }
    }

    mutating func hide() { isPresented = false }
    mutating func present() { isPresented = !alerts.isEmpty }
}
