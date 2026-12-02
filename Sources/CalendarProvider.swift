import Cocoa
import EventKit

enum AlertResolution {
    case available(AlertItem)
    case missing
    // Missing permission is not evidence that the source item was deleted.
    case unavailable
}

struct CalendarSnapshot {
    var items: [AlertItem]
    // nil means this snapshot does not replace the asynchronous reminder list.
    var reminders: [AlertItem]?
    var resolved: [String: AlertResolution]
}

// All EventKit access and snapshot delivery take place on the main queue.
final class CalendarProvider {
    let store = EKEventStore()
    var eventsOK: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    var remindersOK: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    func diagnostics(now: Date, config: Config) -> CalendarDiagnostics {
        func access(_ kind: EKEntityType) -> String {
            switch EKEventStore.authorizationStatus(for: kind) {
            case .notDetermined: return "notDetermined"
            case .restricted: return "restricted"
            case .denied: return "denied"
            case .fullAccess: return "fullAccess"
            case .writeOnly: return "writeOnly"
            @unknown default: return "unknown"
            }
        }
        let calendars = eventsOK ? store.calendars(for: .event).filter { $0.type != .birthday } : []
        let selected = calendars.filter { config.includesEventCalendar(id: $0.calendarIdentifier, title: $0.title) }
        let missing = Set(config.selectedCalendarIDs ?? []).subtracting(calendars.map { $0.calendarIdentifier })
        let start = Calendar.current.startOfDay(for: now)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        let events = calendars.isEmpty ? [] : store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars))
        return CalendarDiagnostics(eventAccess: access(.event), reminderAccess: access(.reminder),
            availableCalendars: calendars.count, selectedCalendars: selected.count,
            unavailableSelections: missing.count, todayEligibleEvents: self.events(from: start, to: end, config: config).count,
            todayEvents: events.sorted { $0.startDate < $1.startDate }.map { event in
                DiagnosticEvent(start: event.startDate, end: event.endDate,
                    selected: config.includesEventCalendar(id: event.calendar.calendarIdentifier, title: event.calendar.title),
                    allDay: event.isAllDay, canceled: event.status == .canceled,
                    declined: event.attendees?.first(where: { $0.isCurrentUser })?.participantStatus == .declined)
            })
    }

    func settingsSnapshot(config: Config) -> CalendarSettingsSnapshot {
        let access: CalendarAccessState
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: access = .allowed
        case .notDetermined: access = .notRequested
        case .restricted: access = .restricted
        default: access = .denied
        }
        let calendars = eventsOK ? store.calendars(for: .event).filter { $0.type != .birthday } : []
        let descriptors = calendars.map {
            CalendarDescriptor(id: $0.calendarIdentifier, title: $0.title,
                               accountID: $0.source.sourceIdentifier, accountTitle: $0.source.title)
        }
        var colors: [String: NSColor] = [:]
        for calendar in calendars { colors[calendar.calendarIdentifier] = calendar.color ?? .systemBlue }
        return CalendarSettingsSnapshot(config: config, calendars: descriptors, colors: colors, access: access)
    }

    func events(from: Date, to: Date, config: Config) -> [AlertItem] {
        guard eventsOK else { return [] }
        let calendars = store.calendars(for: .event).filter {
            $0.type != .birthday && config.includesEventCalendar(id: $0.calendarIdentifier, title: $0.title)
        }
        guard !calendars.isEmpty else { return [] }
        var seen = Set<String>()
        return store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: calendars))
            .compactMap { event -> AlertItem? in
                guard event.startDate >= from, event.startDate <= to,
                      let item = eventItem(event, config: config), seen.insert(item.key).inserted else { return nil }
                return item
            }.sorted { $0.start < $1.start }
    }

    func immediateSnapshot(now: Date, config: Config, tracking: [ScheduledAlert]) -> CalendarSnapshot {
        let horizon = now.addingTimeInterval(Double(Config.validOffsets(config.alertMinutesBefore).max()!) * 60 + 60)
        return CalendarSnapshot(
            items: events(from: now.addingTimeInterval(-AlertScheduler.lateGrace), to: horizon, config: config),
            reminders: nil, resolved: resolve(tracking, config: config))
    }

    func refreshReminders(now: Date, config: Config, tracking: [ScheduledAlert], completion: @escaping (CalendarSnapshot) -> Void) {
        let tracking = tracking.filter { $0.reference.kind == .reminder }
        guard config.includeReminders, remindersOK else {
            completion(CalendarSnapshot(items: [], reminders: [], resolved: resolve(tracking, config: config)))
            return
        }
        let horizon = now.addingTimeInterval(Double(Config.validOffsets(config.alertMinutesBefore).max()!) * 60 + 60)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: now.addingTimeInterval(-AlertScheduler.lateGrace),
            ending: max(tomorrow, horizon), calendars: nil)
        store.fetchReminders(matching: predicate) { [weak self] reminders in
            DispatchQueue.main.async {
                guard let self else { return }
                // Convert only after returning to the main queue, using this request's config.
                let items = (reminders ?? []).compactMap { self.reminderItem($0, config: config) }
                let upcoming = items.filter {
                    $0.start >= now.addingTimeInterval(-AlertScheduler.lateGrace) && $0.start <= horizon
                }
                // Revalidate tracked items immediately before delivery, not before the async fetch.
                completion(CalendarSnapshot(items: upcoming, reminders: items, resolved: self.resolve(tracking, config: config)))
            }
        }
    }

    private func resolve(_ tracking: [ScheduledAlert], config: Config) -> [String: AlertResolution] {
        var resolved: [String: AlertResolution] = [:]
        for alert in tracking {
            switch alert.reference.kind {
            case .event:
                resolved[alert.key] = resolveEvent(alert, config: config)
            case .reminder:
                if !config.includeReminders {
                    resolved[alert.key] = .missing
                } else if !remindersOK {
                    resolved[alert.key] = .unavailable
                } else if let reminder = store.calendarItem(withIdentifier: alert.reference.itemID) as? EKReminder,
                          let item = reminderItem(reminder, config: config), item.reference == alert.reference {
                    resolved[alert.key] = .available(item)
                } else {
                    resolved[alert.key] = .missing
                }
            case .preview:
                resolved[alert.key] = .missing
            }
        }

        return resolved
    }

    private func resolveEvent(_ alert: ScheduledAlert, config: Config) -> AlertResolution {
        // Explicit deselection cancels pending alerts even if permission is unavailable.
        if let selected = config.selectedCalendarIDs, !selected.contains(alert.reference.calendarID) { return .missing }
        guard eventsOK else { return .unavailable }
        if alert.reference.occurrence == nil {
            guard let event = store.calendarItem(withIdentifier: alert.reference.itemID) as? EKEvent,
                  let item = eventItem(event, config: config), item.reference == alert.reference else { return .missing }
            return .available(item)
        }
        // event(withIdentifier:) may return the first occurrence of a series.
        // Match the original occurrence explicitly instead of snoozing the wrong one.
        for date in Set([alert.start, alert.reference.occurrence!]) {
            if let item = events(from: date.addingTimeInterval(-86400), to: date.addingTimeInterval(86400), config: config)
                .first(where: { $0.reference == alert.reference }) {
                return .available(item)
            }
        }
        return .missing
    }

    private func eventItem(_ event: EKEvent, config: Config) -> AlertItem? {
        guard !event.isAllDay, event.status != .canceled,
              event.calendar.type != .birthday,
              config.includesEventCalendar(id: event.calendar.calendarIdentifier, title: event.calendar.title),
              !event.calendarItemIdentifier.isEmpty else { return nil }
        if config.skipDeclined, let me = event.attendees?.first(where: { $0.isCurrentUser }), me.participantStatus == .declined { return nil }
        let recurring = event.hasRecurrenceRules || event.isDetached
        let reference = AlertReference(kind: .event, calendarID: event.calendar.calendarIdentifier,
                                       itemID: event.calendarItemIdentifier,
                                       occurrence: recurring ? (event.occurrenceDate ?? event.startDate) : nil)
        return AlertItem(reference: reference, title: event.title?.isEmpty == false ? event.title! : "(제목 없음)",
                         start: event.startDate, end: event.endDate,
                         location: event.location?.isEmpty == false ? event.location : nil, notes: plainText(event.notes),
                         meetingURL: findMeetingURL([event.url?.absoluteString, event.location, event.notes]),
                         calendarName: event.calendar.title, color: event.calendar.color ?? .systemBlue,
                         isReminder: false, eventID: event.eventIdentifier)
    }

    private func reminderItem(_ reminder: EKReminder, config: Config) -> AlertItem? {
        guard config.includeReminders, !reminder.isCompleted, !config.excludedCalendars.contains(reminder.calendar.title),
              let components = reminder.dueDateComponents, components.hour != nil,
              let due = Calendar.current.date(from: components) else { return nil }
        let reference = AlertReference(kind: .reminder, calendarID: reminder.calendar.calendarIdentifier,
                                       itemID: reminder.calendarItemIdentifier, occurrence: reminder.hasRecurrenceRules ? due : nil)
        return AlertItem(reference: reference, title: reminder.title?.isEmpty == false ? reminder.title! : "(제목 없음)",
                         start: due, end: nil, location: nil, notes: plainText(reminder.notes),
                         meetingURL: findMeetingURL([reminder.url?.absoluteString, reminder.notes]),
                         calendarName: reminder.calendar.title, color: reminder.calendar.color ?? .systemOrange,
                         isReminder: true, eventID: nil)
    }
}
