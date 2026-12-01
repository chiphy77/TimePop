import Foundation

struct CalendarDescriptor: Equatable {
    let id: String
    let title: String
    let accountID: String
    let accountTitle: String
}

struct CalendarGroup {
    let title: String
    let calendars: [CalendarDescriptor]
}

struct CalendarSelection {
    private(set) var selectedIDs: Set<String>

    init(config: Config, calendars: [CalendarDescriptor]) {
        if let selected = config.selectedCalendarIDs {
            selectedIDs = Set(selected)
        } else {
            selectedIDs = Set(calendars.filter { config.includesEventCalendar(id: $0.id, title: $0.title) }.map { $0.id })
        }
    }

    mutating func setSelected(_ selected: Bool, id: String) {
        if selected { selectedIDs.insert(id) } else { selectedIDs.remove(id) }
    }

    mutating func selectAll(_ calendars: [CalendarDescriptor]) {
        selectedIDs.formUnion(calendars.map { $0.id })
    }

    mutating func clear() { selectedIDs.removeAll() }

    func unavailableIDs(in calendars: [CalendarDescriptor]) -> Set<String> {
        selectedIDs.subtracting(calendars.map { $0.id })
    }

    static func groups(_ calendars: [CalendarDescriptor]) -> [CalendarGroup] {
        let accounts = Dictionary(grouping: calendars, by: { $0.accountID }).values.sorted {
            let first = $0[0], second = $1[0]
            let comparison = first.accountTitle.localizedStandardCompare(second.accountTitle)
            return comparison == .orderedSame ? first.accountID < second.accountID : comparison == .orderedAscending
        }
        let titleCounts = Dictionary(grouping: accounts, by: { $0[0].accountTitle }).mapValues { $0.count }
        var titleIndices: [String: Int] = [:]
        return accounts.map { calendars in
            let title = calendars[0].accountTitle
            titleIndices[title, default: 0] += 1
            let displayTitle = titleCounts[title, default: 0] > 1 ? "\(title) · 계정 \(titleIndices[title]!)" : title
            return CalendarGroup(title: displayTitle, calendars: calendars.sorted {
                let comparison = $0.title.localizedStandardCompare($1.title)
                return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
            })
        }
    }
}

enum SettingsInputError: LocalizedError {
    case alertTimes, snooze

    var errorDescription: String? {
        switch self {
        case .alertTimes: return "알림 시점은 0~10,080 사이의 분을 쉼표로 구분해 입력하세요. 예: 10, 5, 0"
        case .snooze: return "다시 알림 간격은 1~1,440분 사이의 정수로 입력하세요."
        }
    }
}

enum SettingsInput {
    static func alertMinutes(_ text: String) throws -> [Int] {
        let parts = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let values = parts.compactMap { Int($0) }
        guard !parts.isEmpty, values.count == parts.count,
              values.allSatisfy({ (0...Config.maximumAlertMinutes).contains($0) }) else { throw SettingsInputError.alertTimes }
        return Config.validOffsets(values)
    }

    static func snoozeMinutes(_ text: String) throws -> Int {
        guard let value = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...Config.maximumSnoozeMinutes).contains(value) else { throw SettingsInputError.snooze }
        return value
    }
}
