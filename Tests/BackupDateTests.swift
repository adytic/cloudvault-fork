import Foundation

@main
struct BackupDateTests {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 16))!
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11))!
        let activation = midnight.addingTimeInterval(86400)
        var rule = BackupDateRule(after: day, calendar: calendar)
        precondition(rule.start == midnight)
        precondition(rule.holds(automatic: true, created: midnight.addingTimeInterval(-0.001)))
        precondition(!rule.holds(automatic: true, created: midnight))
        precondition(!rule.holds(automatic: false, created: day))
        let suite = UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        precondition(BackupDateRule.load(from: prefs) == nil)
        rule.save(to: prefs)
        precondition(BackupDateRule.load(from: prefs) == rule)
        for backfill in [true, false] {
            precondition(BackupDateRule.scanStart(rule: rule, backfill: backfill, activated: activation) == midnight)
            precondition(BackupDateRule.scanStart(rule: nil, backfill: backfill, activated: activation) == (backfill ? nil : activation))
        }
        let photosOnly = BackupFilter(rule: rule, includeVideo: false)
        precondition(photosOnly.excludes(video: true, created: midnight))
        precondition(photosOnly.excludes(video: false, created: nil))
        precondition(photosOnly.excludes(video: false, created: day))
        precondition(!photosOnly.excludes(video: false, created: midnight))
        let wider = BackupFilter(rule: nil, includeVideo: false)
        precondition(wider.excludes(video: true, created: midnight))
        precondition(!wider.excludes(video: false, created: day))
        let both = BackupFilter(rule: rule, includeVideo: true)
        precondition(!both.excludes(video: true, created: midnight))
        precondition(both.excludes(video: true, created: day))
        rule.enabled = false
        precondition(!BackupFilter(rule: rule, includeVideo: true).active)
        rule.save(to: prefs)
        precondition(BackupDateRule.load(from: prefs) == rule)
        precondition(!rule.holds(automatic: true, created: day))
        precondition(BackupDateRule.scanStart(rule: rule, backfill: false, activated: activation) == activation)
        precondition(BackupDateRule.scanStart(rule: rule, backfill: true, activated: activation) == nil)

        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        for (month, date, hours) in [(3, 8, 23), (11, 1, 25)] {
            let noon = calendar.date(from: DateComponents(year: 2026, month: month, day: date, hour: 12))!
            let boundary = BackupDateRule(after: noon, calendar: calendar)
            precondition(boundary.start.timeIntervalSince(boundary.day) == Double(hours * 3600))
            precondition(calendar.component(.hour, from: boundary.start) == 0)
        }
        print("Backup date checks passed")
    }
}
