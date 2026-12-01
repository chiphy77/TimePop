import Foundation

private let meetingLinkCandidates = try! NSRegularExpression(pattern: #"https?://[^\s<>"']+"#, options: .caseInsensitive)
private let meetingDomains = ["meet.google.com", "zoom.us", "teams.microsoft.com", "teams.live.com", "webex.com"]

func findMeetingURL(_ texts: [String?]) -> URL? {
    for text in texts.compactMap({ $0 }) {
        let matches = meetingLinkCandidates.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            var candidate = String(text[range]).replacingOccurrences(of: "&amp;", with: "&")
            // Remove unmatched prose wrappers without changing valid password characters.
            for (opening, closing) in [("(", ")"), ("[", "]"), ("{", "}")] {
                while candidate.hasSuffix(closing),
                      candidate.components(separatedBy: closing).count > candidate.components(separatedBy: opening).count {
                    candidate.removeLast()
                }
            }
            guard let url = URL(string: candidate), let host = url.host?.lowercased(),
                  url.user == nil, url.password == nil,
                  meetingDomains.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { continue }
            return url
        }
    }
    return nil
}
