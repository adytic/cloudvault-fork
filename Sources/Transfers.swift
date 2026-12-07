import Foundation
import Combine

// MARK: - Model transfer terpusat
//
// Satu sumber kebenaran status transfer per item, untuk upload maupun
// download. Galeri, File, viewer, dan tab Transfer membaca model yang
// sama, jadi fase dan progress tidak lagi berupa teks ad-hoc yang
// tersebar di tiap layar.

enum TransferDirection: String, Equatable {
    case upload
    case download

    var label: String {
        switch self {
        case .upload: return "Upload"
        case .download: return "Unduh"
        }
    }

    var systemImage: String {
        switch self {
        case .upload: return "arrow.up.circle.fill"
        case .download: return "arrow.down.circle.fill"
        }
    }
}

enum TransferPhase: String, Equatable {
    case waiting
    case preparing
    case downloadingFromICloud
    case uploading
    case waitingResponse
    case downloadingFromTelegram
    case merging
    case verifying
    case paused
    case waitingRateLimit
    case failed
    case completed
    case cancelled

    var label: String {
        switch self {
        case .waiting: return "Menunggu"
        case .preparing: return "Menyiapkan"
        case .downloadingFromICloud: return "Mengunduh dari iCloud"
        case .uploading: return "Mengupload"
        case .waitingResponse: return "Menunggu Telegram"
        case .downloadingFromTelegram: return "Mengunduh"
        case .merging: return "Menggabungkan"
        case .verifying: return "Memverifikasi"
        case .paused: return "Dijeda"
        case .waitingRateLimit: return "Menunggu batas"
        case .failed: return "Gagal"
        case .completed: return "Selesai"
        case .cancelled: return "Dibatalkan"
        }
    }

    var systemImage: String {
        switch self {
        case .waiting: return "clock.fill"
        case .preparing: return "gearshape.fill"
        case .downloadingFromICloud: return "icloud.and.arrow.down.fill"
        case .uploading: return "arrow.up.circle.fill"
        case .waitingResponse: return "hourglass"
        case .downloadingFromTelegram: return "arrow.down.circle.fill"
        case .merging: return "square.stack.3d.up.fill"
        case .verifying: return "checkmark.shield.fill"
        case .paused: return "pause.circle.fill"
        case .waitingRateLimit: return "hourglass"
        case .failed: return "exclamationmark.circle.fill"
        case .completed: return "checkmark.circle.fill"
        case .cancelled: return "xmark.circle.fill"
        }
    }

    // Fase yang sedang benar-benar berjalan, ditampilkan di bagian
    // "Sedang berjalan" tab Transfer.
    var isActive: Bool {
        switch self {
        case .preparing, .downloadingFromICloud, .uploading,
             .waitingResponse, .downloadingFromTelegram, .merging,
             .verifying, .waitingRateLimit:
            return true
        case .waiting, .paused, .failed, .completed, .cancelled:
            return false
        }
    }

    var isQueued: Bool { self == .waiting || self == .paused }
    var isFinished: Bool { self == .completed || self == .cancelled }
}

struct TransferState: Identifiable, Equatable {
    let itemId: UUID
    let direction: TransferDirection
    var phase: TransferPhase
    // Fraksi keseluruhan 0 sampai 1, termasuk fase persiapan dan
    // penggabungan, agar progress bar tidak melompat.
    var fraction: Double = 0
    var transferredBytes: Int64 = 0
    var totalBytes: Int64 = 0
    var bytesPerSecond: Double?
    var etaSeconds: Double?
    var detail: String?
    var errorMessage: String?
    var partIndex: Int?
    var partCount: Int?
    var updatedAt: Date = Date()

    var id: String { "\(direction.rawValue)-\(itemId.uuidString)" }

    var percentText: String { "\(Int((min(max(fraction, 0), 1) * 100).rounded()))%" }

    // Baris ringkas byte, kecepatan, dan sisa waktu. Hanya angka nyata
    // yang ditampilkan; kecepatan kosong berarti belum terukur.
    var metricsLine: String? {
        var parts: [String] = []
        if totalBytes > 0 {
            parts.append("\(formatBytes(transferredBytes)) dari \(formatBytes(totalBytes))")
        }
        if let partIndex, let partCount, partCount > 1 {
            parts.append("bagian \(partIndex + 1)/\(partCount)")
        }
        let moving = phase == .uploading || phase == .downloadingFromTelegram
            || phase == .downloadingFromICloud
        if moving, let speed = bytesPerSecond, speed > 0 {
            parts.append("\(formatBytes(Int64(speed)))/detik")
            if let etaSeconds, etaSeconds.isFinite, etaSeconds > 0 {
                parts.append("sisa ~\(formatDuration(etaSeconds))")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // Aksi yang tersedia per fase dan arah. Upload bisa dijeda, download
    // hanya bisa dibatalkan dan dicoba lagi, sesuai perilaku mesinnya.
    var canPause: Bool {
        direction == .upload
            && [.waiting, .preparing, .downloadingFromICloud, .uploading,
                .waitingResponse, .waitingRateLimit, .failed].contains(phase)
    }
    var canResume: Bool { direction == .upload && phase == .paused }
    var canRetry: Bool { phase == .failed }
    var canCancel: Bool {
        switch direction {
        case .upload:
            return phase != .completed && phase != .cancelled
        case .download:
            return phase.isActive || phase == .waiting
        }
    }
}

// Kecepatan dari jendela bergerak byte yang benar-benar berpindah.
// Jam aktif hanya berjalan selagi ada transfer yang hidup, jadi waktu
// persiapan, pacing, dan tunggu batas Telegram tidak ikut dihitung.
struct TransferSpeedTracker {
    private var cumulative: Int64 = 0
    private var activeSeconds: Double = 0
    private var lastTick: Date?
    private var activeTransfers = 0
    private var samples: [(activeTime: Double, cumulative: Int64)] = []
    private var lastRecordAt: Date?

    mutating func transferStarted(now: Date = Date()) {
        activeTransfers += 1
        if activeTransfers == 1 {
            lastTick = now
            samples.append((activeSeconds, cumulative))
        }
    }

    mutating func transferEnded(now: Date = Date()) {
        tick(now: now)
        activeTransfers = max(0, activeTransfers - 1)
        if activeTransfers == 0 { lastTick = nil }
    }

    private mutating func tick(now: Date) {
        if let lastTick, activeTransfers > 0 {
            activeSeconds += max(0, now.timeIntervalSince(lastTick))
        }
        lastTick = now
    }

    mutating func record(delta: Int64, now: Date = Date()) {
        guard delta > 0 else { return }
        tick(now: now)
        cumulative += delta
        lastRecordAt = now
        samples.append((activeSeconds, cumulative))
        while samples.count > 2, samples[1].activeTime < activeSeconds - 5 {
            samples.removeFirst()
        }
    }

    // Kecepatan saat ini, dihitung terhadap waktu sekarang, bukan
    // waktu laporan byte terakhir. Sebelumnya jam aktif membeku di
    // laporan terakhir, jadi angka basi seperti 8 KB/detik tetap
    // tampil selamanya saat transfer sebenarnya sudah berhenti.
    // Bila tidak ada byte bergerak lebih dari 4 detik, kecepatan
    // dianggap tidak ada dan disembunyikan UI.
    func bytesPerSecond(now: Date = Date()) -> Double? {
        guard let lastRecordAt, now.timeIntervalSince(lastRecordAt) <= 4
        else { return nil }
        var projected = activeSeconds
        if let lastTick, activeTransfers > 0 {
            projected += max(0, now.timeIntervalSince(lastTick))
        }
        let window = samples.filter { $0.activeTime >= projected - 5 }
        guard let first = window.first else { return nil }
        let dt = projected - first.activeTime
        guard dt >= 0.5, cumulative > first.cumulative else { return nil }
        return Double(cumulative - first.cumulative) / dt
    }
}

// Pusat status transfer. Store memilikinya dan meneruskan
// objectWillChange-nya, jadi semua layar yang membaca Store ikut
// diperbarui setiap status transfer berubah.
@MainActor
final class TransferCenter: ObservableObject {
    @Published private(set) var states: [String: TransferState] = [:]

    private var partBytes: [String: [Int: Int64]] = [:]
    private var trackers: [String: TransferSpeedTracker] = [:]
    private var lastPublish: [String: Date] = [:]
    private var decayTask: Task<Void, Never>?

    init() {
        // Segarkan kecepatan transfer aktif tiap 2 detik agar angka
        // yang sudah basi hilang dari layar walau tidak ada laporan
        // byte baru, misalnya saat menunggu respons Telegram.
        decayTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.refreshSpeeds()
            }
        }
    }

    private func refreshSpeeds() {
        for (key, state) in states where state.phase.isActive {
            let speed = trackers[key]?.bytesPerSecond()
            guard speed != state.bytesPerSecond else { continue }
            var updated = state
            updated.bytesPerSecond = speed
            if let speed, speed > 0, updated.totalBytes > updated.transferredBytes {
                updated.etaSeconds = Double(updated.totalBytes - updated.transferredBytes) / speed
            } else {
                updated.etaSeconds = nil
            }
            states[key] = updated
        }
    }

    static func key(itemId: UUID, direction: TransferDirection) -> String {
        "\(direction.rawValue)-\(itemId.uuidString)"
    }

    func state(itemId: UUID, direction: TransferDirection) -> TransferState? {
        states[Self.key(itemId: itemId, direction: direction)]
    }

    var allStates: [TransferState] {
        states.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    var activeStates: [TransferState] {
        allStates.filter { $0.phase.isActive }
    }

    var queuedStates: [TransferState] {
        allStates.filter { $0.phase.isQueued }
    }

    var failedStates: [TransferState] {
        allStates.filter { $0.phase == .failed }
    }

    func hasActiveTransfer(itemId: UUID) -> Bool {
        TransferDirection.allCasesForLookup.contains {
            state(itemId: itemId, direction: $0)?.phase.isActive == true
        }
    }

    // Mulai atau segarkan transfer. Byte per potongan yang sudah
    // tercatat dipertahankan agar resume tidak mengulang dari nol.
    @discardableResult
    func begin(itemId: UUID, direction: TransferDirection, phase: TransferPhase,
               totalBytes: Int64, partCount: Int? = nil) -> TransferState {
        let key = Self.key(itemId: itemId, direction: direction)
        var state = states[key] ?? TransferState(itemId: itemId, direction: direction, phase: phase)
        state.phase = phase
        if totalBytes > 0 { state.totalBytes = totalBytes }
        if let partCount { state.partCount = partCount }
        state.errorMessage = nil
        state.detail = nil
        state.bytesPerSecond = nil
        state.etaSeconds = nil
        state.updatedAt = Date()
        states[key] = state
        return state
    }

    func setPhase(itemId: UUID, direction: TransferDirection, phase: TransferPhase,
                  fraction: Double? = nil, detail: String? = nil,
                  errorMessage: String? = nil, partIndex: Int? = nil,
                  partCount: Int? = nil, totalBytes: Int64? = nil) {
        let key = Self.key(itemId: itemId, direction: direction)
        var state = states[key] ?? TransferState(itemId: itemId, direction: direction, phase: phase)
        state.phase = phase
        if let fraction { state.fraction = min(max(fraction, 0), 1) }
        // Detail selalu diganti, termasuk dikosongkan, agar teks fase
        // sebelumnya tidak tertinggal di fase berikutnya.
        state.detail = detail
        if phase != .failed { state.errorMessage = errorMessage }
        else if let errorMessage { state.errorMessage = errorMessage }
        if let partIndex { state.partIndex = partIndex }
        if let partCount { state.partCount = partCount }
        if let totalBytes, totalBytes > 0 { state.totalBytes = totalBytes }
        // Byte tampil selalu dari catatan per potongan terbaru, bukan
        // sisa laporan lama yang tertahan throttle publikasi.
        if let byPart = partBytes[key] {
            state.transferredBytes = byPart.values.reduce(0, +)
        }
        if !phase.isActive || phase == .waitingResponse
            || phase == .waitingRateLimit {
            state.bytesPerSecond = nil
            state.etaSeconds = nil
        }
        state.updatedAt = Date()
        states[key] = state
        lastPublish[key] = Date()
    }

    // Catat byte satu potongan. Nilai per potongan hanya naik, jadi
    // laporan progress yang datang tidak berurutan tidak membuat
    // progress mundur. Byte yang berpindah ulang setelah 429 tetap
    // dihitung sebagai kecepatan jaringan nyata.
    func recordPartBytes(itemId: UUID, direction: TransferDirection,
                         partIndex: Int, partBytesSent: Int64,
                         phase: TransferPhase, fraction: Double,
                         partCount: Int? = nil, totalBytes: Int64? = nil,
                         force: Bool = false, displayPartIndex: Int? = nil) {
        let key = Self.key(itemId: itemId, direction: direction)
        var byPart = partBytes[key] ?? [:]
        let previous = byPart[partIndex] ?? 0
        byPart[partIndex] = max(previous, partBytesSent)
        partBytes[key] = byPart
        let delta = partBytesSent >= previous ? partBytesSent - previous : partBytesSent
        if delta > 0 {
            var tracker = trackers[key] ?? TransferSpeedTracker()
            tracker.record(delta: delta)
            trackers[key] = tracker
        }
        let now = Date()
        // Throttle hanya menahan hitungan kecepatan, bukan byte dan
        // fraksi. Sebelumnya laporan terakhir yang tertahan membuat
        // transferredBytes basi (65,5 KB) sementara fraksi dari jalur
        // lain sudah 100 persen, jadi bar penuh padahal byte kecil.
        let throttled = !force && lastPublish[key].map {
            now.timeIntervalSince($0) < 0.2
        } ?? false
        if !throttled { lastPublish[key] = now }
        var state = states[key] ?? TransferState(itemId: itemId, direction: direction, phase: phase)
        state.phase = phase
        state.fraction = min(max(fraction, 0), 1)
        state.transferredBytes = byPart.values.reduce(0, +)
        if let totalBytes, totalBytes > 0 { state.totalBytes = totalBytes }
        // partIndex adalah kunci byte per potongan (komponen pasangan
        // Live Photo memakai offset), displayPartIndex untuk teks.
        state.partIndex = displayPartIndex ?? partIndex
        if let partCount { state.partCount = partCount }
        let speed = throttled ? state.bytesPerSecond
            : trackers[key]?.bytesPerSecond()
        state.bytesPerSecond = speed
        if let speed, speed > 0, state.totalBytes > state.transferredBytes {
            state.etaSeconds = Double(state.totalBytes - state.transferredBytes) / speed
        } else {
            state.etaSeconds = nil
        }
        state.updatedAt = now
        states[key] = state
    }

    // Tandai potongan yang sudah ada di cache lokal sebagai terkirim,
    // tanpa menghitungnya ke kecepatan jaringan.
    func seedPartBytes(itemId: UUID, direction: TransferDirection,
                       parts: [Int: Int64]) {
        let key = Self.key(itemId: itemId, direction: direction)
        var byPart = partBytes[key] ?? [:]
        for (index, bytes) in parts {
            byPart[index] = max(byPart[index] ?? 0, bytes)
        }
        partBytes[key] = byPart
        if var state = states[key] {
            state.transferredBytes = byPart.values.reduce(0, +)
            state.updatedAt = Date()
            states[key] = state
        }
    }

    // Nolkan byte satu potongan sebelum dikirim ulang setelah macet
    // atau ditolak 429, agar progress tidak tetap 100 persen selama
    // menunggu dan pengiriman ulang. Fraksi dihitung ulang dari byte
    // potongan yang benar-benar sudah tercatat.
    func resetPartBytes(itemId: UUID, direction: TransferDirection,
                        partIndex: Int) {
        let key = Self.key(itemId: itemId, direction: direction)
        partBytes[key]?[partIndex] = 0
        if var state = states[key] {
            state.transferredBytes = partBytes[key]?.values.reduce(0, +) ?? 0
            if state.totalBytes > 0 {
                let ratio = Double(min(state.transferredBytes, state.totalBytes))
                    / Double(state.totalBytes)
                // Upload menyisihkan 15 persen pertama untuk persiapan.
                state.fraction = direction == .upload
                    ? 0.15 + 0.85 * ratio : ratio
            } else {
                state.fraction = 0
            }
            state.bytesPerSecond = nil
            state.etaSeconds = nil
            state.updatedAt = Date()
            states[key] = state
        }
    }

    func transferredBytes(itemId: UUID, direction: TransferDirection) -> Int64 {
        partBytes[Self.key(itemId: itemId, direction: direction)]?.values.reduce(0, +) ?? 0
    }

    func transferStarted(itemId: UUID, direction: TransferDirection) {
        let key = Self.key(itemId: itemId, direction: direction)
        var tracker = trackers[key] ?? TransferSpeedTracker()
        tracker.transferStarted()
        trackers[key] = tracker
    }

    func transferEnded(itemId: UUID, direction: TransferDirection) {
        let key = Self.key(itemId: itemId, direction: direction)
        guard var tracker = trackers[key] else { return }
        tracker.transferEnded()
        trackers[key] = tracker
    }

    func complete(itemId: UUID, direction: TransferDirection) {
        let key = Self.key(itemId: itemId, direction: direction)
        var state = states[key] ?? TransferState(itemId: itemId, direction: direction, phase: .completed)
        state.phase = .completed
        state.fraction = 1
        if state.totalBytes > 0 { state.transferredBytes = state.totalBytes }
        state.bytesPerSecond = nil
        state.etaSeconds = nil
        state.detail = nil
        state.errorMessage = nil
        state.updatedAt = Date()
        states[key] = state
    }

    func fail(itemId: UUID, direction: TransferDirection, message: String) {
        setPhase(itemId: itemId, direction: direction, phase: .failed,
                 errorMessage: message)
    }

    // MARK: Batch
    // Operasi massal (seed antrean lama, scan galeri, hapus antrean)
    // mengubah salinan lokal sekali lalu menerbitkan sekali. Tanpa ini
    // ribuan item berarti ribuan publikasi dan salinan dictionary.

    func beginMany(_ seeds: [(itemId: UUID, direction: TransferDirection,
                              phase: TransferPhase, totalBytes: Int64,
                              partCount: Int?, errorMessage: String?,
                              partBytes: [Int: Int64])]) {
        guard !seeds.isEmpty else { return }
        var next = states
        for seed in seeds {
            let key = Self.key(itemId: seed.itemId, direction: seed.direction)
            var state = next[key] ?? TransferState(
                itemId: seed.itemId, direction: seed.direction, phase: seed.phase)
            state.phase = seed.phase
            if seed.totalBytes > 0 { state.totalBytes = seed.totalBytes }
            if let partCount = seed.partCount { state.partCount = partCount }
            state.errorMessage = seed.errorMessage
            state.detail = nil
            if !seed.partBytes.isEmpty {
                var byPart = partBytes[key] ?? [:]
                for (index, bytes) in seed.partBytes {
                    byPart[index] = max(byPart[index] ?? 0, bytes)
                }
                partBytes[key] = byPart
                state.transferredBytes = byPart.values.reduce(0, +)
                if state.totalBytes > 0 {
                    state.fraction = min(1, Double(state.transferredBytes)
                                         / Double(state.totalBytes))
                }
            }
            state.updatedAt = Date()
            next[key] = state
        }
        states = next
    }

    func setPhaseMany(itemIds: [UUID], direction: TransferDirection,
                      phase: TransferPhase) {
        guard !itemIds.isEmpty else { return }
        var next = states
        for id in itemIds {
            let key = Self.key(itemId: id, direction: direction)
            var state = next[key] ?? TransferState(
                itemId: id, direction: direction, phase: phase)
            state.phase = phase
            state.detail = nil
            state.errorMessage = nil
            state.bytesPerSecond = nil
            state.etaSeconds = nil
            state.updatedAt = Date()
            next[key] = state
        }
        states = next
    }

    func removeMany(itemIds: Set<UUID>) {
        guard !itemIds.isEmpty else { return }
        var next = states
        for id in itemIds {
            for dir in TransferDirection.allCasesForLookup {
                let key = Self.key(itemId: id, direction: dir)
                next[key] = nil
                partBytes[key] = nil
                trackers[key] = nil
                lastPublish[key] = nil
            }
        }
        states = next
    }

    func remove(itemId: UUID, direction: TransferDirection? = nil) {
        let directions = direction.map { [$0] } ?? TransferDirection.allCasesForLookup
        for dir in directions {
            let key = Self.key(itemId: itemId, direction: dir)
            states[key] = nil
            partBytes[key] = nil
            trackers[key] = nil
            lastPublish[key] = nil
        }
    }

    func removeAll() {
        states = [:]
        partBytes = [:]
        trackers = [:]
        lastPublish = [:]
    }
}

extension TransferDirection {
    static var allCasesForLookup: [TransferDirection] { [.upload, .download] }
}

// Gerbang unduhan global: maksimal 3 potongan diunduh bersamaan, baik
// antar item maupun antar potongan satu file. Tanpa pacing, karena
// batas pesan Telegram hanya berlaku untuk pengiriman.
actor DownloadGate {
    private let maxConcurrent = 3
    private var active = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    func acquire() async throws {
        if active < maxConcurrent, waiters.isEmpty {
            active += 1
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                waiters.append((id: id, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    func release() {
        if waiters.isEmpty {
            active = max(0, active - 1)
        } else {
            waiters.removeFirst().continuation.resume()
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}
