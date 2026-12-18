import Foundation

/// "After" excludes the entire selected day. Keep the calendar boundary fixed
/// across travel, relaunches and background scans, even on 23/25-hour days.
struct BackupDateRule: Codable, Equatable {
    private static let preference = "automaticBackupDateRule"
    let day: Date
    let start: Date
    let timeZone: TimeZone
    var enabled: Bool

    init(after date: Date, calendar: Calendar = .current) {
        day = calendar.startOfDay(for: date)
        start = calendar.dateInterval(of: .day, for: date)?.end ?? .distantFuture
        timeZone = calendar.timeZone
        enabled = true
    }

    static func load(from defaults: UserDefaults) -> Self? {
        guard let data = defaults.data(forKey: preference),
              let rule = try? JSONDecoder().decode(Self.self, from: data),
              rule.start > rule.day else { return nil }
        return rule
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.preference) }
    }

    static func scanStart(rule: Self?, backfill: Bool, activated: Date?) -> Date? {
        if let rule, rule.enabled { return rule.start }
        return backfill ? nil : activated
    }

    func holds(automatic: Bool, created: Date) -> Bool {
        enabled && automatic && created < start
    }
}

/// A queue hold is reversible. The first-activation date only limits discovery.
struct BackupFilter: Equatable {
    let start: Date?
    let includeVideo: Bool

    init(rule: BackupDateRule?, includeVideo: Bool) {
        start = rule?.enabled == true ? rule?.start : nil
        self.includeVideo = includeVideo
    }

    var active: Bool { start != nil || !includeVideo }

    func excludes(video: Bool, created: Date?) -> Bool {
        if video && !includeVideo { return true }
        guard let start else { return false }
        guard let created else { return true }
        return created < start
    }
}
