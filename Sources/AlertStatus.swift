import Foundation

struct AlertStatusSource: Equatable {
    let alert: ScheduledAlert
    let title: String
    let calendar: String
    let account: String
    let available: Bool
    var allDay = false
    var canceled = false
    var declined = false
}

enum AlertStatusReason: Equatable {
    case permission, unavailable, calendarExcluded, remindersDisabled
    case allDay, canceled, declined, muted, snoozed(Date), scheduled(Date), ready, finished

    var label: String {
        switch self {
        case .permission: return "접근 권한 필요"
        case .unavailable: return "일정 확인 불가"
        case .calendarExcluded: return "캘린더 선택 해제"
        case .remindersDisabled: return "미리알림 포함 꺼짐"
        case .allDay: return "종일 일정 · 알림 제외"
        case .canceled: return "취소된 일정"
        case .declined: return "거절한 일정 · 제외"
        case .muted: return "이번 일정 알림 꺼짐"
        case .snoozed: return "다시 알림 예약"
        case .scheduled: return "알림 예정"
        case .ready: return "알림 처리 대기"
        case .finished: return "남은 알림 없음"
        }
    }

    var explanation: String {
        switch self {
        case .permission: return "macOS에서 이 일정의 접근 권한을 허용해야 합니다."
        case .unavailable: return "권한·동기화 상태를 확인한 뒤 새로 확인해 주세요."
        case .calendarExcluded: return "캘린더 선택에서 이 캘린더를 선택해야 알림을 받을 수 있습니다."
        case .remindersDisabled: return "설정에서 미리알림 포함을 켜야 합니다."
        case .allDay: return "시간이 지정된 일정만 알림으로 표시합니다."
        case .canceled: return "원본에서 취소된 일정은 알리지 않습니다."
        case .declined: return "현재 ‘거절 일정 제외’ 설정이 적용되어 있습니다."
        case .muted: return "개별 일정의 알림을 꺼둔 상태입니다. 캘린더 선택과 별도로 적용됩니다."
        case .snoozed: return "예약한 시각까지 정규 알림을 중복 표시하지 않습니다."
        case .scheduled: return "다음 알림 시각에 현재 알림 모드로 표시합니다."
        case .ready: return "다음 일정 확인 때 알림을 표시합니다."
        case .finished: return "이미 처리했거나 예정 시각이 지나 남은 정규 알림이 없습니다."
        }
    }
}

struct AlertStatusRow: Equatable {
    let source: AlertStatusSource
    let reason: AlertStatusReason
    let isMuted: Bool
    let canRestore: Bool

    static func make(source: AlertStatusSource, config: Config, state: AlertSchedulerState,
                     eventsAccess: Bool, remindersAccess: Bool, now: Date) -> Self {
        let alert = source.alert
        let muted = state.muted[alert.key] != nil
        let reminder = alert.reference.kind == .reminder
        let hasAccess = reminder ? remindersAccess : eventsAccess
        let selected = reminder ? !config.excludedCalendars.contains(source.calendar)
            : config.includesEventCalendar(id: alert.reference.calendarID, title: source.calendar)
        let allowed = hasAccess && source.available && selected && (!reminder || config.includeReminders)
            && !source.allDay && !source.canceled && !(config.skipDeclined && source.declined)
        let reason: AlertStatusReason
        if !hasAccess { reason = .permission }
        else if !source.available { reason = .unavailable }
        else if reminder && !config.includeReminders { reason = .remindersDisabled }
        else if !selected { reason = .calendarExcluded }
        else if source.canceled { reason = .canceled }
        else if source.allDay { reason = .allDay }
        else if config.skipDeclined && source.declined { reason = .declined }
        else if muted { reason = .muted }
        else if let snooze = state.snoozes[alert.key], snooze.alert.start == alert.start,
                snooze.due.addingTimeInterval(AlertScheduler.lateGrace) >= now { reason = .snoozed(snooze.due) }
        else {
            let fired = state.fired[alert.key].flatMap { $0.start == alert.start ? $0.offsets : nil } ?? []
            let future = Config.validOffsets(config.alertMinutesBefore).filter { !fired.contains($0) }
                .map { alert.start.addingTimeInterval(-Double($0) * 60) }.filter { $0 > now }.min()
            let due = Config.validOffsets(config.alertMinutesBefore).contains {
                !fired.contains($0) && alert.start.addingTimeInterval(-Double($0) * 60) <= now
            }
            reason = due && now <= alert.start.addingTimeInterval(AlertScheduler.lateGrace)
                ? .ready : future.map(AlertStatusReason.scheduled) ?? .finished
        }
        return Self(source: source, reason: reason, isMuted: muted, canRestore: muted && allowed)
    }
}

struct AlertStatusSnapshot {
    let rows: [AlertStatusRow]
    let eventsAccess: Bool
    let remindersAccess: Bool
    let includesReminders: Bool
    let selectedCalendars: Int
    let unavailableCalendars: Int
    let lastTickAt: Date?
    let modeLabel: String
    let redacted: Bool

    var issues: [String] {
        var result: [String] = []
        if !eventsAccess { result.append("캘린더 접근 권한이 필요합니다.") }
        else if selectedCalendars == 0 { result.append("알림 받을 캘린더가 선택되지 않았습니다.") }
        if eventsAccess && unavailableCalendars > 0 { result.append("선택한 캘린더 \(unavailableCalendars)개를 현재 찾을 수 없습니다.") }
        if includesReminders && !remindersAccess { result.append("미리알림 접근 권한이 필요합니다.") }
        if !includesReminders { result.append("미리알림 포함이 꺼져 있습니다.") }
        return result
    }
}

enum AlertRestoreError: LocalizedError {
    case unavailable, saving
    var errorDescription: String? {
        switch self {
        case .unavailable: return "이 일정을 현재 복구할 수 없습니다. 권한과 캘린더 선택을 확인한 뒤 새로 확인하세요."
        case .saving: return "변경을 저장하지 못해 알림 끄기를 유지했습니다. 다시 시도해 주세요."
        }
    }
}
