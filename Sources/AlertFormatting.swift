import Foundation

func alertStatusText(start: Date, end: Date?, reminder: Bool, now: Date) -> String {
    let seconds = start.timeIntervalSince(now)
    if !reminder, let end, end <= now { return "종료된 일정" }
    if seconds <= 0 {
        let minutes = max(0, Int(-seconds / 60))
        return reminder ? (minutes == 0 ? "지금 마감" : "마감 \(minutes)분 경과")
            : (minutes == 0 ? "지금 시작" : "시작 \(minutes)분 경과")
    }
    let unit = seconds <= 60 ? "\(Int(ceil(seconds)))초" : "\(Int(ceil(seconds / 60)))분"
    return unit + " 후 " + (reminder ? "마감" : "시작")
}

let dfDay: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "M월 d일 (E) a h:mm"; return f }()
let dfTime: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "a h:mm"; return f }()

func durationText(_ s: Date, _ e: Date) -> String {
    let m = Int(e.timeIntervalSince(s) / 60)
    if m <= 0 { return "" }
    if m < 60 { return "\(m)분" }
    return m % 60 == 0 ? "\(m / 60)시간" : "\(m / 60)시간 \(m % 60)분"
}

// 구글 캘린더 설명의 HTML 제거
func plainText(_ s: String?) -> String? {
    guard var t = s, !t.isEmpty else { return nil }
    t = t.replacingOccurrences(of: #"(?i)<br\s*/?>|</p>|</div>|</li>"#, with: "\n", options: .regularExpression)
    t = t.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    for (a, b) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] { t = t.replacingOccurrences(of: a, with: b) }
    t = t.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
    t = t.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
}
