import Foundation

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw TestFailure(description: message) }
}

@main
struct AlertSchedulingTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func alert(_ id: String = "event-a", calendar: String = "work", kind: AlertKind = .event,
                      start: Date = start, occurrence: Date? = nil) -> ScheduledAlert {
        ScheduledAlert(reference: AlertReference(kind: kind, calendarID: calendar, itemID: id, occurrence: occurrence), start: start)
    }

    static func main() throws {
        let tests: [(String, () throws -> Void)] = [
            ("10분·5분·정각에 한 번씩만 표시", stagedAlerts),
            ("늦은 시작과 절전 복귀 시 가장 최근 단계만 표시", lateDelivery),
            ("한국 시각 오전·오후 구분과 정각 직후 복귀", koreanScheduleTimes),
            ("동시 일정과 중복 조회 결과 구분", simultaneousEvents),
            ("같은 식별자의 다른 캘린더와 반복 회차 구분", identities),
            ("다시 알림 중 정규 단계 억제와 정각 병합", snoozeCollision),
            ("시작 후에도 지정한 다시 알림 시각에 표시", snoozeAfterStart),
            ("재시작 후 다시 알림과 처리 기록 복원", persistence),
            ("예약 중 일정 이동 시 이전 다시 알림 취소", rescheduledEvent),
            ("취소·완료된 항목의 예약 제거", cancellation),
            ("권한 미확인 시 예약 보존", unresolvedSource),
            ("여러 날 전 알림의 기록 보존", longOffsets),
            ("유예 시간이 지난 알림은 표시하지 않음", expiredAlerts),
            ("기본값·누락 키·잘못된 설정 범위 처리", configuration),
            ("허용 회의 도메인과 위장 링크 구분", meetingLinks),
            ("없는 상태 파일과 손상된 파일 구분", invalidState),
            ("기존 제외 설정을 최초 선택 후보에 반영", legacyCalendarSelection),
            ("선택한 식별자만 허용하고 이름 변경과 새 캘린더 구분", selectedCalendars),
            ("선택 0개와 설정 전 상태를 구별해 저장", emptyCalendarSelection),
            ("사용 불가 캘린더의 선택 보존과 계정별 목록 구분", unavailableCalendars),
            ("설정 저장·복원과 알 수 없는 키 보존", configurationPersistence),
            ("외부 변경·손상 파일을 저장으로 덮어쓰지 않음", configurationConflicts),
            ("설정 화면의 알림 시점과 간격 입력 검증", settingsInput),
            ("여러 알림의 도착 순서와 기존 항목 갱신", inboxArrival),
            ("화면 숨김과 새 알림 재표시 구분", inboxVisibility),
            ("개별 처리 후 나머지 알림 유지", inboxRemoval),
            ("이번 회차 알림 끄기와 다음 회차 구분", mutedOccurrence),
            ("알림 끄기 저장 복원과 구버전 상태 호환", mutedPersistence),
            ("임시 모드 시간·만료·일반 모드 복귀", modeLifecycle),
            ("모드 저장과 재시작 시 남은 시간 복원", modePersistence),
            ("일반·회의 모드의 표시 화면 정책", meetingPolicy),
            ("발표 지정 화면과 연결 해제 시 내용 숨김", presentationPolicy),
            ("발표 중 메뉴 제목 숨김과 모드별 알림음", modePrivacy),
            ("다시 켜기는 지나간 단계를 재생하지 않고 다음 단계부터 표시", unmuteFuture),
            ("다시 켜기 저장 복원과 다른 회차 상태 보존", unmutePersistence),
            ("지난 일정 복구와 중복 복구의 안전한 처리", unmuteExpired),
            ("알림 상태의 권한·선택 해제·꺼짐 구분", statusReasons),
            ("알림 상태의 대기·다시 알림·종료 구분", statusScheduling),
            ("캘린더 재선택과 개별 알림 끄기의 독립 상태", statusSelectionRecovery),
            ("권한·선택·미리알림 설정 안내", statusIssues),
            ("일정 시각 변경 시 옛 표시 기록을 적용하지 않음", statusMoved),
            ("복구 저장 실패 시 알림 끄기 상태 보존", unmuteSaveFailure),
            ("캘린더 제외 시 예약만 취소하고 개별 끄기·표시 기록 보존", excludedState)
        ]
        for (name, test) in tests {
            try test()
            print("PASS \(name)")
        }
        print("\(tests.count)개 시나리오 통과 (개인 캘린더 접근 없음)")
    }

    static func stagedAlerts() throws {
        var scheduler = AlertScheduler()
        let event = alert()
        try expect(scheduler.deliveries(for: [event], now: start.addingTimeInterval(-601), offsets: [10, 5, 0]).isEmpty, "아직 알림 시점이 아님")
        for (offset, delta) in [(10, -600.0), (5, -300.0), (0, 0.0)] {
            let now = start.addingTimeInterval(delta)
            let output = scheduler.deliveries(for: [event], now: now, offsets: [10, 5, 0])
            try expect(output.count == 1 && output[0].offset == offset, "각 단계에 한 번 표시해야 함")
            try expect(scheduler.deliveries(for: [event], now: now.addingTimeInterval(15), offsets: [10, 5, 0]).isEmpty, "같은 단계 재표시 금지")
        }
    }

    static func lateDelivery() throws {
        var scheduler = AlertScheduler()
        let output = scheduler.deliveries(for: [alert()], now: start.addingTimeInterval(20), offsets: [10, 5, 0])
        try expect(output.count == 1 && output[0].offset == 0, "지난 세 단계를 동시에 표시하지 않아야 함")
        try expect(scheduler.deliveries(for: [alert()], now: start.addingTimeInterval(35), offsets: [10, 5, 0]).isEmpty, "복귀 후 중복 표시 금지")
    }

    static func koreanScheduleTimes() throws {
        let formatter = ISO8601DateFormatter()
        let morning = formatter.date(from: "2026-01-01T11:30:00+09:00")!
        let evening = formatter.date(from: "2026-01-01T23:30:00+09:00")!
        let wake = formatter.date(from: "2026-01-01T11:30:35+09:00")!
        let morningAlert = alert("morning", start: morning)
        let eveningAlert = alert("evening", start: evening)
        var scheduler = AlertScheduler()
        let delivered = scheduler.deliveries(for: [morningAlert, eveningAlert], now: wake, offsets: [20, 10, 5, 0])
        try expect(delivered.count == 1 && delivered[0].alert.key == morningAlert.key && delivered[0].offset == 0,
                   "오전 정각 35초 후 복귀하면 오전 일정만 한 번 표시")
        try expect(scheduler.deliveries(for: [morningAlert, eveningAlert], now: wake.addingTimeInterval(15), offsets: [20, 10, 5, 0]).isEmpty,
                   "오후 일정을 오전에 당겨 표시하지 않고 오전 일정은 중복 표시하지 않음")
        let eveningNotice = evening.addingTimeInterval(-1200)
        let later = scheduler.deliveries(for: [eveningAlert], now: eveningNotice, offsets: [20, 10, 5, 0])
        try expect(later.count == 1 && later[0].offset == 20, "오후 11시 30분 일정은 오후 11시 10분에 첫 알림")
    }

    static func simultaneousEvents() throws {
        var scheduler = AlertScheduler()
        let a = alert("a"), b = alert("b")
        let output = scheduler.deliveries(for: [a, b, a], now: start, offsets: [0])
        try expect(Set(output.map { $0.alert.key }) == Set([a.key, b.key]), "동일 시각 별개 일정은 둘 다, 중복 조회는 한 번 표시")
    }

    static func identities() throws {
        let first = alert(occurrence: start)
        let second = alert(start: start.addingTimeInterval(86400), occurrence: start.addingTimeInterval(86400))
        try expect(first.key != second.key, "반복 회차는 독립적이어야 함")
        try expect(alert(calendar: "personal").key != alert(calendar: "work").key, "계정·캘린더가 다르면 구별해야 함")
        try expect(alert(kind: .reminder).key != alert().key, "일정과 미리알림을 구별해야 함")
        let unusualA = alert("b:c", calendar: "a"), unusualB = alert("c", calendar: "a:b")
        try expect(unusualA.key != unusualB.key, "식별자 구분자 충돌 방지")
        var scheduler = AlertScheduler()
        _ = scheduler.deliveries(for: [first], now: start, offsets: [0])
        try expect(scheduler.deliveries(for: [second], now: second.start, offsets: [0]).count == 1, "첫 회차 처리가 다음 회차를 막지 않아야 함")
    }

    static func snoozeCollision() throws {
        var scheduler = AlertScheduler()
        let event = alert()
        _ = scheduler.deliveries(for: [event], now: start.addingTimeInterval(-600), offsets: [10, 5, 0])
        scheduler.snooze(event, until: start)
        try expect(scheduler.deliveries(for: [event], now: start.addingTimeInterval(-300), offsets: [10, 5, 0]).isEmpty, "다시 알림 대기 중 5분 전 알림 억제")
        let output = scheduler.deliveries(for: [event], now: start, offsets: [10, 5, 0])
        try expect(output.count == 1 && output[0].offset == nil, "정각과 다시 알림은 한 번으로 병합")
        try expect(scheduler.deliveries(for: [event], now: start.addingTimeInterval(15), offsets: [10, 5, 0]).isEmpty, "다시 알림 직후 지난 단계 재표시 금지")
    }

    static func snoozeAfterStart() throws {
        var scheduler = AlertScheduler()
        scheduler.snooze(alert(), until: start.addingTimeInterval(300))
        try expect(scheduler.deliveries(for: [alert()], now: start.addingTimeInterval(300), offsets: [10, 5, 0]).count == 1, "명시적인 다시 알림에는 시작 후 유예 제한을 적용하지 않음")
    }

    static func persistence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TimePop-tests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = AlertStateFile(url: directory.appendingPathComponent("nested/alerts.json"))
        var scheduler = AlertScheduler()
        _ = scheduler.deliveries(for: [alert()], now: start.addingTimeInterval(-600), offsets: [10, 5, 0])
        scheduler.snooze(alert(), until: start)
        try file.save(scheduler.state)
        var restored = AlertScheduler(state: try file.load())
        try expect(restored.state == scheduler.state, "상태 파일 왕복 복원")
        try expect(restored.deliveries(for: [alert()], now: start.addingTimeInterval(-300), offsets: [10, 5, 0]).isEmpty, "재시작 후에도 다시 알림 대기 유지")
        try expect(restored.deliveries(for: [alert()], now: start, offsets: [10, 5, 0]).count == 1, "복원한 예약 표시")
        try file.save(restored.state)
        var secondRestart = AlertScheduler(state: try file.load())
        try expect(secondRestart.deliveries(for: [alert()], now: start.addingTimeInterval(15), offsets: [10, 5, 0]).isEmpty, "처리한 알림을 재시작 후 다시 표시하지 않음")
    }

    static func rescheduledEvent() throws {
        var scheduler = AlertScheduler()
        let old = alert(), moved = alert(start: start.addingTimeInterval(3600))
        _ = scheduler.deliveries(for: [old], now: start.addingTimeInterval(-600), offsets: [10, 5, 0])
        scheduler.snooze(old, until: start)
        scheduler.reconcile(moved)
        try expect(scheduler.state.snoozes.isEmpty, "이동 전 예약 제거")
        try expect(scheduler.deliveries(for: [moved], now: start, offsets: [10, 5, 0]).isEmpty, "이전 시작 시각에는 표시하지 않음")
        try expect(scheduler.deliveries(for: [moved], now: moved.start.addingTimeInterval(-600), offsets: [10, 5, 0]).first?.offset == 10, "새 시각의 단계는 다시 예약")
    }

    static func cancellation() throws {
        for kind in [AlertKind.event, .reminder] {
            var scheduler = AlertScheduler()
            let item = alert(kind: kind)
            scheduler.snooze(item, until: start)
            scheduler.cancel(item.reference)
            try expect(scheduler.deliveries(for: [], now: start, offsets: [0]).isEmpty && scheduler.state.snoozes.isEmpty, "취소·완료된 원본의 예약을 표시하지 않음")
        }
    }

    static func unresolvedSource() throws {
        var scheduler = AlertScheduler()
        scheduler.snooze(alert(), until: start)
        _ = scheduler.deliveries(for: [], now: start.addingTimeInterval(-15), offsets: [0])
        try expect(scheduler.state.snoozes.count == 1, "권한이 없다는 이유로 원본 삭제를 확정하지 않음")
        try expect(scheduler.deliveries(for: [alert()], now: start, offsets: [0]).count == 1, "다시 확인한 원본으로 예약 표시")
    }

    static func longOffsets() throws {
        var scheduler = AlertScheduler()
        let event = alert(start: start.addingTimeInterval(3 * 86400))
        try expect(scheduler.deliveries(for: [event], now: start, offsets: [4320, 0]).count == 1, "3일 전 알림")
        try expect(scheduler.deliveries(for: [event], now: start.addingTimeInterval(86401), offsets: [4320, 0]).isEmpty, "24시간이 지나도 동일 단계 재표시 금지")
    }

    static func expiredAlerts() throws {
        var scheduler = AlertScheduler()
        try expect(scheduler.deliveries(for: [alert()], now: start.addingTimeInterval(121), offsets: [10, 5, 0]).isEmpty, "일반 알림 유예 제한")
        scheduler.snooze(alert(), until: start.addingTimeInterval(300))
        try expect(scheduler.deliveries(for: [alert()], now: start.addingTimeInterval(421), offsets: [0]).isEmpty, "오래 지난 다시 알림을 복귀 시 재생하지 않음")
    }

    static func configuration() throws {
        let partial = try JSONDecoder().decode(Config.self, from: Data(#"{"includeReminders":false}"#.utf8))
        try expect(partial.alertMinutesBefore == [10, 5, 0] && !partial.includeReminders, "누락 키 기본값과 명시적 false 보존")
        let invalid = try JSONDecoder().decode(Config.self, from: Data("{\"alertMinutesBefore\":[-1,5,5,0,\(Int.max)],\"snoozeMinutes\":\(Int.max)}".utf8))
        try expect(invalid.alertMinutesBefore == [5, 0] && invalid.snoozeMinutes == 1440, "과도한 값·중복 제거, 곱셈 오버플로 방지")
        try expect(Config.validOffsets([Int.min, Int.max]) == [0], "유효한 시점이 없으면 정각 사용")
        var negative = Config(); negative.snoozeMinutes = Int.min; negative.normalize()
        try expect(negative.snoozeMinutes == 1, "음수 다시 알림 최소값")
    }

    static func meetingLinks() throws {
        for text in ["https://meet.google.com/abc-defg-hij", "https://us02web.zoom.us/j/123?pwd=abc", "https://zoom.us/j/123?pwd=abc!", "https://teams.microsoft.com/l/meetup-join/123", "https://example.webex.com/meet/a"] {
            try expect(findMeetingURL([text])?.absoluteString == text, "정상 회의 링크 보존: \(text)")
        }
        for text in ["https://meet.google.com.example.org/meeting", "https://example.org/?next=zoom.us", "https://evilzoom.us/123", "https://zoom.us@example.org/", "https://user@zoom.us/123"] {
            try expect(findMeetingURL([text]) == nil, "위장·리다이렉트·사용자정보 링크 거부: \(text)")
        }
        let mixed = "https://example.org/?next=zoom.us 그리고 https://meet.google.com/abc-defg-hij"
        try expect(findMeetingURL([mixed])?.host == "meet.google.com", "첫 번째 비회의 URL을 건너뛰고 실제 링크 탐색")
        try expect(findMeetingURL(["참여 (https://meet.google.com/abc-defg-hij)"])?.absoluteString == "https://meet.google.com/abc-defg-hij", "설명 괄호를 회의 주소에 포함하지 않음")
        try expect(findMeetingURL(["<a href=\"https://zoom.us/j/1?a=1&amp;b=2\">참여</a>"])?.query == "a=1&b=2", "HTML 쿼리 구분자 복원")
    }

    static func invalidState() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TimePop-tests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = AlertStateFile(url: directory.appendingPathComponent("alerts.json"))
        let empty = try file.load()
        try expect(empty == AlertSchedulerState(), "처음 실행할 때 빈 상태")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file.url)
        do {
            _ = try file.load()
            throw TestFailure(description: "손상된 파일을 정상 상태로 취급해서는 안 됨")
        } catch is DecodingError { }
    }

    static let calendars = [
        CalendarDescriptor(id: "work", title: "일정", accountID: "account-a", accountTitle: "Google"),
        CalendarDescriptor(id: "personal", title: "일정", accountID: "account-b", accountTitle: "Google"),
        CalendarDescriptor(id: "holiday", title: "공휴일", accountID: "account-a", accountTitle: "Google")
    ]

    static func legacyCalendarSelection() throws {
        let legacy = try JSONDecoder().decode(Config.self, from: Data(#"{"excludedCalendars":["공휴일"]}"#.utf8))
        try expect(legacy.selectedCalendarIDs == nil, "업데이트만으로 기존 동작을 바꾸지 않음")
        let draft = CalendarSelection(config: legacy, calendars: calendars)
        try expect(draft.selectedIDs == Set(["work", "personal"]), "기존 제외 규칙을 최초 체크 상태에 반영")
        try expect(legacy.includesEventCalendar(id: "new", title: "새 일정"), "최초 선택 저장 전에는 기존 제외 기반 동작 유지")
    }

    static func selectedCalendars() throws {
        var config = Config()
        config.selectedCalendarIDs = ["work"]
        config.excludedCalendars = ["일정"]
        try expect(config.includesEventCalendar(id: "work", title: "일정"), "명시적으로 선택한 캘린더는 기존 이름 제외보다 우선")
        try expect(!config.includesEventCalendar(id: "personal", title: "일정"), "같은 이름의 미선택 캘린더는 제외")
        try expect(config.includesEventCalendar(id: "work", title: "변경된 이름"), "이름이 바뀌어도 선택 유지")
        try expect(!config.includesEventCalendar(id: "new", title: "새 캘린더"), "새 캘린더를 자동 선택하지 않음")
        let output = [alert(calendar: "work"), alert(calendar: "personal")].filter {
            config.includesEventCalendar(id: $0.reference.calendarID, title: "일정")
        }
        var scheduler = AlertScheduler()
        try expect(scheduler.deliveries(for: output, now: start, offsets: [0]).map { $0.alert.reference.calendarID } == ["work"], "선택한 캘린더의 일정만 알림")
    }

    static func emptyCalendarSelection() throws {
        var config = Config()
        config.selectedCalendarIDs = []
        let restored = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(config))
        try expect(restored.selectedCalendarIDs == [] && !restored.includesEventCalendar(id: "work", title: "일정"), "빈 선택을 전체 선택으로 해석하지 않음")
        try expect(restored.includeReminders, "캘린더 선택 해제로 미리알림까지 꺼지지 않음")
        try expect(CalendarSelection(config: restored, calendars: calendars).selectedIDs.isEmpty, "설정 화면을 다시 열어도 빈 선택 유지")
        do {
            _ = try JSONDecoder().decode(Config.self, from: Data(#"{"selectedCalendarIDs":"work"}"#.utf8))
            throw TestFailure(description: "잘못된 선택 형식을 전체 캘린더 허용으로 바꾸면 안 됨")
        } catch is DecodingError { }
    }

    static func unavailableCalendars() throws {
        var config = Config()
        config.selectedCalendarIDs = ["work", "temporarily-unavailable"]
        var draft = CalendarSelection(config: config, calendars: calendars)
        try expect(draft.unavailableIDs(in: calendars) == Set(["temporarily-unavailable"]), "목록에서 사라져도 선택 보존")
        draft.selectAll(calendars)
        try expect(draft.selectedIDs.contains("temporarily-unavailable"), "전체 선택 시 기존 사용 불가 선택도 보존")
        draft.setSelected(false, id: "work")
        try expect(!draft.selectedIDs.contains("work") && draft.selectedIDs.contains("personal"), "같은 제목의 다른 캘린더에 영향을 주지 않음")
        let groups = CalendarSelection.groups(calendars)
        try expect(groups.count == 2 && Set(groups.map { $0.title }).count == 2, "이름이 같은 계정도 별도 그룹과 표시명으로 구분")
        try expect(groups.flatMap { $0.calendars }.count == 3, "같은 제목 때문에 캘린더 목록을 합치지 않음")
        draft.clear()
        try expect(draft.selectedIDs.isEmpty, "전체 해제는 사용 불가 선택도 명시적으로 해제")
    }

    static func configurationPersistence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TimePop-settings-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = ConfigurationFile(url: directory.appendingPathComponent("config.json"))
        var original = Config()
        original.excludedCalendars = ["공휴일"]
        try file.save(original)
        var raw = try JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as! [String: Any]
        raw["futureOption"] = ["enabled": true]
        try JSONSerialization.data(withJSONObject: raw).write(to: file.url, options: .atomic)
        let baseline = try file.load()
        var edited = baseline
        edited.selectedCalendarIDs = ["work"]
        edited.alertMinutesBefore = [15, 5, 0]
        try file.save(edited, expecting: baseline)
        let restored = try file.load()
        try expect(restored == edited, "다시 시작해도 선택과 기본 설정 복원")
        raw = try JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as! [String: Any]
        try expect((raw["futureOption"] as? [String: Bool])?["enabled"] == true, "알 수 없는 설정 키 보존")
        try expect(restored.excludedCalendars == original.excludedCalendars, "미리알림에도 쓰이는 기존 제외 목록 보존")
    }

    static func configurationConflicts() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TimePop-settings-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = ConfigurationFile(url: directory.appendingPathComponent("config.json"))
        let baseline = Config()
        try file.save(baseline)
        var external = baseline
        external.includeReminders = false
        try file.save(external)
        var draft = baseline
        draft.selectedCalendarIDs = ["work"]
        do {
            try file.save(draft, expecting: baseline)
            throw TestFailure(description: "외부 변경을 알리지 않고 덮어씀")
        } catch ConfigurationError.changedExternally { }
        let latest = try file.load()
        try expect(latest == external, "충돌 시 외부 수정 내용 보존")
        let malformed = Data(#"{"selectedCalendarIDs":42}"#.utf8)
        try malformed.write(to: file.url)
        do {
            try file.save(draft, expecting: baseline)
            throw TestFailure(description: "손상된 설정을 덮어씀")
        } catch is DecodingError { }
        let retained = try Data(contentsOf: file.url)
        try expect(retained == malformed, "오류 복구를 위해 원본 파일 보존")
    }

    static func settingsInput() throws {
        let valid = try SettingsInput.alertMinutes(" 10, 5, 0, 5 ")
        try expect(valid == [10, 5, 0], "쉼표 입력과 중복 정리")
        for text in ["", "10,", "10,회의", "-1", "10081", String(Int.max)] {
            do {
                _ = try SettingsInput.alertMinutes(text)
                throw TestFailure(description: "잘못된 입력을 허용함: \(text)")
            } catch SettingsInputError.alertTimes { }
        }
        for text in ["0", "-1", "1441", "1.5", "", String(Int.max)] {
            do {
                _ = try SettingsInput.snoozeMinutes(text)
                throw TestFailure(description: "잘못된 다시 알림을 허용함: \(text)")
            } catch SettingsInputError.snooze { }
        }
    }

    static func inboxArrival() throws {
        var inbox = AlertInbox()
        let a = alert("a"), b = alert("b"), c = alert("c", start: start.addingTimeInterval(-60))
        inbox.deliver([a, b])
        inbox.deliver([c, a])
        try expect(inbox.alerts.map { $0.key } == [a.key, b.key, c.key], "새 알림이 더 급해도 읽고 있는 목록을 재정렬하지 않음")
        let moved = alert("a", start: start.addingTimeInterval(300))
        inbox.update(moved)
        try expect(inbox.alerts.count == 3 && inbox.alerts[0] == moved, "동일 일정은 기존 위치에서 갱신")
    }

    static func inboxVisibility() throws {
        var inbox = AlertInbox()
        inbox.deliver([alert()])
        inbox.hide()
        try expect(!inbox.isPresented && inbox.alerts.count == 1, "화면 닫기만으로 다른 알림을 처리 완료하지 않음")
        inbox.present()
        try expect(inbox.isPresented, "메뉴에서 다시 보기")
        inbox.hide()
        inbox.deliver([alert("next")])
        try expect(inbox.isPresented && inbox.alerts.count == 2, "새 알림 도착 시 보존한 알림과 함께 재표시")
    }

    static func inboxRemoval() throws {
        var inbox = AlertInbox()
        let a = alert("a"), b = alert("b")
        inbox.deliver([a, b])
        inbox.remove(key: a.key)
        try expect(inbox.alerts == [b] && inbox.isPresented, "다른 일정은 계속 표시")
        inbox.remove(key: b.key)
        try expect(inbox.alerts.isEmpty && !inbox.isPresented, "마지막 알림 처리 후 화면 종료")
    }

    static func mutedOccurrence() throws {
        var scheduler = AlertScheduler()
        let first = alert(occurrence: start)
        scheduler.snooze(first, until: start)
        scheduler.mute(first)
        try expect(scheduler.state.snoozes.isEmpty, "알림 끄기는 다시 알림도 취소")
        try expect(scheduler.deliveries(for: [first], now: start, offsets: [10, 5, 0]).isEmpty, "이번 회차의 모든 남은 단계 억제")
        let moved = alert(start: start.addingTimeInterval(600), occurrence: start)
        try expect(scheduler.deliveries(for: [moved], now: moved.start, offsets: [0]).isEmpty, "같은 회차의 시각 변경 후에도 알림 끄기 유지")
        let next = alert(start: start.addingTimeInterval(86400), occurrence: start.addingTimeInterval(86400))
        try expect(scheduler.deliveries(for: [next], now: next.start, offsets: [0]).count == 1, "다음 반복 회차에는 영향 없음")
        let task = alert(kind: .reminder, occurrence: start)
        scheduler.mute(task)
        let nextTask = alert(kind: .reminder, start: start.addingTimeInterval(86400), occurrence: start.addingTimeInterval(86400))
        try expect(scheduler.deliveries(for: [nextTask], now: nextTask.start, offsets: [0]).count == 1, "같은 미리알림 식별자의 다음 반복 마감도 별도 회차")
    }

    static func mutedPersistence() throws {
        var scheduler = AlertScheduler()
        scheduler.mute(alert())
        let data = try JSONEncoder().encode(scheduler.state)
        var restored = AlertScheduler(state: try JSONDecoder().decode(AlertSchedulerState.self, from: data))
        try expect(restored.deliveries(for: [alert()], now: start, offsets: [0]).isEmpty, "재시작 후에도 이번 일정 알림 끄기 유지")
        let legacy = try JSONDecoder().decode(AlertSchedulerState.self, from: Data(#"{"fired":{},"snoozes":{}}"#.utf8))
        try expect(legacy.muted.isEmpty, "기존 알림 상태 파일을 그대로 읽음")
        restored.snooze(alert(), until: start)
        try expect(restored.deliveries(for: [alert()], now: start, offsets: [0]).count == 1, "사용자가 다시 알림을 명시하면 해당 일정만 재개")
    }

    static func modeLifecycle() throws {
        var session = AlertModeSession()
        try expect(session.mode == .normal && session.expiresAt == nil, "기본 일반 모드")
        session.selectPresentationDisplay("private")
        session.start(.meeting, minutes: 30, now: start)
        try expect(session.remainingMinutes(now: start.addingTimeInterval(1)) == 30, "남은 분은 올림")
        try expect(session.remainingMinutes(now: start.addingTimeInterval(60)) == 29, "분 단위 갱신")
        try expect(!session.expire(now: start.addingTimeInterval(1799)), "만료 전에는 유지")
        try expect(session.expire(now: start.addingTimeInterval(1800)), "정확한 만료 시각에 복귀")
        try expect(session.mode == .normal && session.expiresAt == nil && session.presentationDisplayID == "private", "일반 모드로 복귀하고 화면 선호 보존")
        session.start(.presentation, minutes: Int.max, now: start)
        try expect(session.remainingMinutes(now: start) == 240, "비정상 유지 시간 상한")
        session.start(.meeting, minutes: Int.min, now: start)
        try expect(session.expiresAt == start.addingTimeInterval(60), "비정상 유지 시간 하한")
        session.start(.normal, minutes: 30, now: start)
        try expect(session.expiresAt == nil && !session.expire(now: start), "일반 모드는 만료 예약 없음")
    }

    static func modePersistence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = AlertModeFile(url: directory.appendingPathComponent("mode.json"))
        let absent = try file.load(now: start)
        try expect(absent == AlertModeSession(), "파일 없으면 일반 모드")
        var session = AlertModeSession()
        session.start(.presentation, minutes: 60, now: start)
        session.selectPresentationDisplay("private")
        try file.save(session)
        let restored = try file.load(now: start.addingTimeInterval(1800))
        try expect(restored == session && restored.remainingMinutes(now: start.addingTimeInterval(1800)) == 30, "재시작이 종료 시각을 연장하지 않음")
        let expired = try file.load(now: start.addingTimeInterval(3600))
        try expect(expired.mode == .normal && expired.presentationDisplayID == "private", "만료된 파일은 일반 모드로 복원")
        let incomplete = try JSONDecoder().decode(AlertModeSession.self, from: Data(#"{"mode":"meeting"}"#.utf8))
        var missingExpiry = incomplete
        try expect(missingExpiry.expire(now: start) && missingExpiry.mode == .normal, "종료 시각 없는 임시 모드는 종료")
    }

    static func meetingPolicy() throws {
        var session = AlertModeSession()
        func policy(_ all: Bool) -> AlertPresentationPolicy {
            AlertPresentationPolicy.resolve(session: session, availableIDs: ["left", "right"], preferredID: "right", allDisplays: all)
        }
        try expect(policy(true).displayIDs == ["left", "right"] && !policy(true).compact, "일반 모드는 모든 화면 설정 반영")
        try expect(policy(false).displayIDs == ["right"], "일반 단일 화면")
        session.start(.meeting, minutes: 15, now: start)
        try expect(policy(true).displayIDs == ["right"] && policy(true).compact && !policy(true).redacted, "회의 중에는 설정과 무관하게 현재 화면 작은 알림")
        let fallback = AlertPresentationPolicy.resolve(session: session, availableIDs: ["left"], preferredID: "gone", allDisplays: true)
        try expect(fallback.displayIDs == ["left"], "현재 화면이 사라지면 연결 화면 사용")
    }

    static func presentationPolicy() throws {
        var session = AlertModeSession()
        session.start(.presentation, minutes: 30, now: start)
        func policy(_ screens: [String]) -> AlertPresentationPolicy {
            AlertPresentationPolicy.resolve(session: session, availableIDs: screens, preferredID: "left", allDisplays: true)
        }
        try expect(policy(["left", "right"]).redacted && policy(["left", "right"]).displayIDs == ["left"], "지정 전에는 모든 내용 숨김")
        session.selectPresentationDisplay("right")
        try expect(!policy(["left", "right"]).redacted && policy(["left", "right"]).displayIDs == ["right"], "지정한 화면 하나에서만 내용 표시")
        try expect(policy(["left"]).redacted && policy(["left"]).displayIDs == ["left"], "지정 화면이 없으면 대체 화면에서 내용을 노출하지 않음")
        try expect(policy([]).displayIDs.isEmpty && policy([]).redacted, "연결 화면 없음")
    }

    static func modePrivacy() throws {
        var session = AlertModeSession()
        try expect(session.allowsSound && session.menuTitle("고객 비밀 일정", reminder: false) == "고객 비밀 일정", "일반 모드 제목과 알림음")
        session.start(.meeting, minutes: 15, now: start)
        try expect(!session.allowsSound && !session.hidesMenuTitles, "회의 모드는 소리만 끔")
        session.start(.presentation, minutes: 15, now: start)
        try expect(!session.allowsSound && session.menuTitle("고객 비밀 일정", reminder: false) == "예정된 일정", "발표 중 메뉴 제목 숨김")
        session.selectPresentationDisplay("private")
        try expect(session.menuTitle("개인 할 일", reminder: true) == "예정된 할 일", "지정 화면이 있어도 공유될 수 있는 메뉴바는 계속 숨김")
    }

    static func unmuteFuture() throws {
        var scheduler = AlertScheduler()
        let a = alert()
        _ = scheduler.deliveries(for: [a], now: start.addingTimeInterval(-600), offsets: [10, 5, 0])
        scheduler.mute(a)
        let now = start.addingTimeInterval(-420)
        try expect(scheduler.unmute(a.reference, now: now, offsets: [10, 5, 0]), "해당 회차만 복구")
        try expect(scheduler.deliveries(for: [a], now: now, offsets: [10, 5, 0]).isEmpty, "복구 직후 지난 알림을 띄우지 않음")
        try expect(scheduler.deliveries(for: [a], now: start.addingTimeInterval(-300), offsets: [10, 5, 0]).first?.offset == 5, "다음 남은 5분 전 알림")
        try expect(scheduler.deliveries(for: [a], now: start, offsets: [10, 5, 0]).first?.offset == 0, "정각 알림도 복구")
    }

    static func unmutePersistence() throws {
        let a = alert(occurrence: start), other = alert("other"), next = alert(start: start.addingTimeInterval(86400), occurrence: start.addingTimeInterval(86400))
        var scheduler = AlertScheduler()
        [a, other, next].forEach { scheduler.mute($0) }
        _ = scheduler.unmute(a.reference, now: start.addingTimeInterval(-420), offsets: [10, 5, 0])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = AlertStateFile(url: directory.appendingPathComponent("alerts.json"))
        try file.save(scheduler.state)
        var restored = AlertScheduler(state: try file.load())
        try expect(Set(restored.state.muted.keys) == Set([other.key, next.key]), "다른 일정과 다른 반복 회차를 바꾸지 않음")
        try expect(restored.deliveries(for: [a, other], now: start.addingTimeInterval(-420), offsets: [10, 5, 0]).isEmpty, "재시작도 지난 단계 재생 금지")
        try expect(restored.deliveries(for: [a, other], now: start.addingTimeInterval(-300), offsets: [10, 5, 0]).map { $0.alert.key } == [a.key], "복구한 회차만 표시")
    }

    static func unmuteExpired() throws {
        var scheduler = AlertScheduler()
        let a = alert()
        scheduler.mute(a)
        try expect(scheduler.unmute(a.reference, now: start.addingTimeInterval(300), offsets: [10, 5, 0]), "지난 일정도 끄기 기록 해제")
        try expect(!scheduler.unmute(a.reference, now: start.addingTimeInterval(300), offsets: [10, 5, 0]), "중복 요청은 새 상태를 만들지 않음")
        try expect(scheduler.deliveries(for: [a], now: start.addingTimeInterval(300), offsets: [10, 5, 0]).isEmpty, "이미 끝난 알림을 뒤늦게 생성하지 않음")
    }

    static func statusSource(_ item: ScheduledAlert = alert(), available: Bool = true, allDay: Bool = false,
                             canceled: Bool = false, declined: Bool = false) -> AlertStatusSource {
        AlertStatusSource(alert: item, title: "가상 일정", calendar: "업무", account: "가상 계정", available: available,
                          allDay: allDay, canceled: canceled, declined: declined)
    }

    static func statusReasons() throws {
        var config = Config(), scheduler = AlertScheduler()
        scheduler.mute(alert())
        func row(_ source: AlertStatusSource, access: Bool = true) -> AlertStatusRow {
            AlertStatusRow.make(source: source, config: config, state: scheduler.state,
                                eventsAccess: access, remindersAccess: true, now: start.addingTimeInterval(-900))
        }
        try expect(row(statusSource()).reason == .muted && row(statusSource()).canRestore, "개별 끄기는 복구 가능")
        config.selectedCalendarIDs = []
        let excluded = row(statusSource())
        try expect(excluded.reason == .calendarExcluded && excluded.isMuted && !excluded.canRestore, "선택 해제와 끄기가 겹치면 먼저 캘린더 선택 안내")
        try expect(row(statusSource(), access: false).reason == .permission, "권한 문제를 선택 문제와 구분")
        config.selectedCalendarIDs = nil
        try expect(row(statusSource(available: false)).reason == .unavailable, "동기화·삭제 등 확인 불가 구분")
        try expect(row(statusSource(allDay: true)).reason == .allDay, "종일 일정 제외 안내")
        try expect(row(statusSource(canceled: true)).reason == .canceled, "취소 일정 제외 안내")
        try expect(row(statusSource(declined: true)).reason == .declined, "거절 일정 제외 안내")
        config.includeReminders = false
        try expect(row(statusSource(alert(kind: .reminder))).reason == .remindersDisabled, "미리알림 포함 꺼짐 구분")
    }

    static func statusScheduling() throws {
        let config = Config(), source = statusSource()
        var scheduler = AlertScheduler()
        func row(_ now: Date) -> AlertStatusRow {
            AlertStatusRow.make(source: source, config: config, state: scheduler.state, eventsAccess: true, remindersAccess: true, now: now)
        }
        try expect(row(start.addingTimeInterval(-900)).reason == .scheduled(start.addingTimeInterval(-600)), "첫 예정 시각 표시")
        try expect(row(start.addingTimeInterval(-420)).reason == .ready, "놓친 단계가 있으면 다음 조회 처리 대기")
        _ = scheduler.deliveries(for: [alert()], now: start.addingTimeInterval(-420), offsets: [10, 5, 0])
        try expect(row(start.addingTimeInterval(-420)).reason == .scheduled(start.addingTimeInterval(-300)), "이미 처리한 단계와 다음 단계 구분")
        scheduler.snooze(alert(), until: start.addingTimeInterval(300))
        try expect(row(start).reason == .snoozed(start.addingTimeInterval(300)), "명시적인 다시 알림 예약 우선")
        try expect(row(start.addingTimeInterval(500)).reason == .finished, "오래 지난 예약은 표시 예정으로 안내하지 않음")
    }

    static func statusSelectionRecovery() throws {
        var config = Config(), scheduler = AlertScheduler()
        scheduler.mute(alert())
        config.selectedCalendarIDs = []
        let off = AlertStatusRow.make(source: statusSource(), config: config, state: scheduler.state, eventsAccess: true, remindersAccess: true, now: start)
        config.selectedCalendarIDs = ["work"]
        let selected = AlertStatusRow.make(source: statusSource(), config: config, state: scheduler.state, eventsAccess: true, remindersAccess: true, now: start)
        try expect(off.reason == .calendarExcluded && selected.reason == .muted && selected.canRestore, "선택과 개별 복구를 구분")
        try expect(scheduler.state.muted.count == 1, "상태 확인 자체가 사용자 선택을 바꾸지 않음")
    }

    static func statusIssues() throws {
        let snapshot = AlertStatusSnapshot(rows: [], eventsAccess: true, remindersAccess: false, includesReminders: true,
            selectedCalendars: 0, unavailableCalendars: 2, lastTickAt: nil, modeLabel: "일반 모드", redacted: false)
        try expect(snapshot.issues.count == 3 && snapshot.issues.contains { $0.contains("선택되지") } && snapshot.issues.contains { $0.contains("미리알림") }, "각 설정·권한 문제를 별도 안내")
        let disabled = AlertStatusSnapshot(rows: [], eventsAccess: false, remindersAccess: false, includesReminders: false,
            selectedCalendars: 0, unavailableCalendars: 2, lastTickAt: nil, modeLabel: "일반 모드", redacted: false)
        try expect(disabled.issues.count == 2 && !disabled.issues.contains { $0.contains("찾을 수") }, "권한 없음을 캘린더 삭제로 단정하지 않음")
    }

    static func statusMoved() throws {
        var scheduler = AlertScheduler()
        _ = scheduler.deliveries(for: [alert()], now: start.addingTimeInterval(-600), offsets: [10, 5, 0])
        let moved = alert(start: start.addingTimeInterval(7200))
        let row = AlertStatusRow.make(source: statusSource(moved), config: Config(), state: scheduler.state,
            eventsAccess: true, remindersAccess: true, now: start)
        try expect(row.reason == .scheduled(moved.start.addingTimeInterval(-600)), "옛 시작 시각의 표시 기록은 새 시각에 적용하지 않음")
    }

    static func unmuteSaveFailure() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let blocker = directory.appendingPathComponent("not-a-directory")
        try Data("block".utf8).write(to: blocker)
        let file = AlertStateFile(url: blocker.appendingPathComponent("alerts.json"))
        var scheduler = AlertScheduler()
        scheduler.mute(alert())
        var failed = false
        do { _ = try file.restoringMutedAlert(in: scheduler, alert: alert(), now: start.addingTimeInterval(-420), offsets: [10, 5, 0]) }
        catch { failed = true }
        try expect(failed && scheduler.state.muted[alert().key] != nil, "저장할 수 없으면 사용자 상태를 바꾸지 않음")
        let valid = AlertStateFile(url: directory.appendingPathComponent("alerts.json"))
        guard let restored = try valid.restoringMutedAlert(in: scheduler, alert: alert(), now: start.addingTimeInterval(-420), offsets: [10, 5, 0]) else {
            throw TestFailure(description: "정상 저장은 복구 결과를 반환해야 함")
        }
        let persisted = try valid.load()
        try expect(restored.state == persisted && persisted.muted.isEmpty, "복구 결과와 디스크가 동일")
    }

    static func excludedState() throws {
        var scheduler = AlertScheduler()
        let a = alert("muted"), b = alert("snoozed")
        let earlier = start.addingTimeInterval(-600)
        _ = scheduler.deliveries(for: [a, b], now: earlier, offsets: [10, 5, 0])
        scheduler.mute(a)
        scheduler.snooze(b, until: start)
        scheduler.exclude(a.reference)
        scheduler.exclude(b.reference)
        try expect(scheduler.state.snoozes.isEmpty && scheduler.state.muted[a.key] != nil && scheduler.state.fired.count == 2,
                   "선택 해제는 예약만 취소하고 이미 표시한 단계와 사용자의 개별 끄기는 유지")
        try expect(scheduler.deliveries(for: [a, b], now: earlier.addingTimeInterval(30), offsets: [10, 5, 0]).isEmpty,
                   "재선택 직후 옛 단계가 중복 재생되지 않음")
        try expect(scheduler.deliveries(for: [a, b], now: start.addingTimeInterval(-300), offsets: [10, 5, 0]).map { $0.alert.key } == [b.key],
                   "개별 끄기는 계속 유지하고 나머지 일정의 다음 단계만 허용")
    }
}
