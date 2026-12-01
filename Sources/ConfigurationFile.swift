import Foundation

enum ConfigurationError: LocalizedError {
    case changedExternally
    case calendarAccessChanged

    var errorDescription: String? {
        switch self {
        case .changedExternally:
            return "설정 파일이 다른 곳에서 변경되었습니다. ‘다시 불러오기’로 최신 설정을 확인한 뒤 저장하세요."
        case .calendarAccessChanged:
            return "캘린더 접근 권한이 변경되었습니다. 권한을 확인하고 ‘다시 불러오기’를 누른 뒤 저장하세요."
        }
    }
}

struct ConfigurationFile {
    let url: URL

    var modifiedAt: Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }

    func load() throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
    }

    func save(_ config: Config, expecting baseline: Config? = nil) throws {
        var object: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            let data = try Data(contentsOf: url)
            let current = try JSONDecoder().decode(Config.self, from: data)
            if let baseline, current != baseline { throw ConfigurationError.changedExternally }
            object = (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        } else if baseline != nil {
            throw ConfigurationError.changedExternally
        }
        // Preserve unknown keys and the legacy exclusions when writing from the UI.
        let encoded = try JSONEncoder().encode(config)
        let fields = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        object.removeValue(forKey: "selectedCalendarIDs")
        object.merge(fields) { _, new in new }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
