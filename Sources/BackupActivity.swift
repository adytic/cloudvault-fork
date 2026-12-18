import ActivityKit
import UIKit

@MainActor
final class BackupActivity {
    static let shared = BackupActivity()
    private var ids = Set<UUID>()
    private var ticker: Task<Void, Never>?
    private var last: BackupAttributes.ContentState?
    private var lastUpdate = Date.distantPast
    private var current: Activity<BackupAttributes>?
    private var dismissed = false
    private var attempted = false

    func watch(_ store: Store) {
        guard ticker == nil else { return }
        ticker = Task { [weak store] in
            defer { self.ticker = nil }
            while let store {
                self.refresh(store)
                if !store.isProcessing && !store.hasRestoredUploads { break }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func refresh(_ store: Store) {
        let enabled = UserDefaults.standard.object(forKey: "backup.activity") as? Bool ?? true
        let allowed = enabled && ActivityAuthorizationInfo().areActivitiesEnabled
        if let current, current.activityState == .dismissed || current.activityState == .ended {
            self.current = nil
            dismissed = true
        }
        if current == nil && !dismissed { current = Activity<BackupAttributes>.activities.first }
        let running = store.isProcessing || store.hasRestoredUploads
        if !running && current == nil {
            ids.removeAll()
            dismissed = false
            attempted = false
            return
        }
        ids = ids.filter { id in
            guard let item = store.item(id: id) else { return false }
            return !store.heldByBackupFilter(item)
        }
        if running {
            for item in store.items where item.status == .uploading || item.status == .waiting {
                if store.heldByBackupFilter(item) { continue }
                if item.source != "auto" || store.autoEnabled { ids.insert(item.id) }
            }
        }
        var done = 0, failed = 0
        var partial = 0.0
        for id in ids {
            guard let item = store.item(id: id) else { continue }
            if item.status == .done { done += 1 }
            else if item.status == .failed { failed += 1 }
            else if let transfer = store.transfers.state(itemId: id, direction: .upload) {
                partial += min(1, max(0, transfer.fraction))
            }
        }
        let total = ids.count
        let percent = TransferMetrics.percent(done: done, total: total, partial: partial)
        let label: String
        if store.uploadPaused { label = "Dijeda" }
        else if !store.isOnline { label = "Menunggu jaringan" }
        else if failed > 0 { label = "\(failed) gagal" }
        else if running { label = "Mengunggah" }
        else if done == total && total > 0 { label = "Cadangan selesai" }
        else { label = "Tertunda" }
        let state = BackupAttributes.ContentState(completed: done, total: total, percent: percent, status: label)
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(90))
        guard allowed, running, !store.uploadPaused, total > 0 else {
            if let activity = current {
                current = nil
                let final = total > 0 ? content : activity.content
                let policy: ActivityUIDismissalPolicy = allowed && total > 0 && done == total
                    ? .after(Date().addingTimeInterval(10)) : .immediate
                Task { await activity.end(final, dismissalPolicy: policy) }
            }
            last = nil
            attempted = false
            if !running { ids.removeAll(); dismissed = false }
            return
        }
        if let activity = current {
            guard last != state || Date().timeIntervalSince(lastUpdate) >= 45 else { return }
            last = state
            lastUpdate = Date()
            Task { await activity.update(content) }
        } else if !dismissed && !attempted && UIApplication.shared.applicationState == .active {
            attempted = true
            do {
                store.activityNotice = nil
                current = try Activity.request(attributes: BackupAttributes(started: Date()), content: content, pushType: nil)
                last = state
                lastUpdate = Date()
            } catch {
                store.activityNotice = "Live Activity tidak dapat dimulai. Periksa izin dan tanda tangan ekstensi."
            }
        }
    }
}
