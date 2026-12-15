import ActivityKit
import Foundation

// Public lock-screen data deliberately excludes filenames, tokens and account IDs.
struct BackupAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var completed: Int
        var total: Int
        var percent: Int
        var status: String
    }
    let started: Date
}
