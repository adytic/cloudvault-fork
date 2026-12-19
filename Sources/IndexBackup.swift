import Foundation
import SwiftUI
import UIKit
import CryptoKit
import LocalAuthentication
import UniformTypeIdentifiers

struct BackupArchive: Codable {
    let version: Int
    let channel: Int64
    let bot: Int64
    let payload: Store.IndexExport
    var thumbnails: [ThumbnailPack]?
    // Exists in memory only while inspecting/restoring. Never encode keys.
    var vault: ThumbnailVault?
    enum CodingKeys: String, CodingKey { case version, channel, bot, payload, thumbnails }

    static let limit = 48_000_000

    // The signed-in primary bot can differ from the primary at export.
    // Older records used nil or "primary" for the original bot. Preserve
    // explicit owners, especially for parts sent by a third bot.
    func boundPayload() -> Store.IndexExport {
        var copy = payload
        let original = String(bot)
        func owner(_ value: String?) -> String {
            guard let value, !value.isEmpty, value != "primary" else { return original }
            return value
        }
        func bind(_ parts: [VaultPart]?) -> [VaultPart]? {
            parts?.map { part in
                var result = part
                result.botId = owner(part.botId)
                return result
            }
        }
        copy.items = payload.items.map { item in
            var result = item
            result.botId = owner(item.botId)
            result.parts = bind(item.parts)
            if var live = item.livePhoto {
                live.botId = owner(live.botId)
                live.parts = bind(live.parts)
                result.livePhoto = live
            }
            return result
        }
        return copy
    }

    func fingerprint() async throws -> Data {
        var snapshot = payload
        snapshot.exportedAt = Date(timeIntervalSince1970: 0)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var digest = SHA256()
        digest.update(data: try encoder.encode(snapshot))
        if let thumbnails { digest.update(data: try encoder.encode(thumbnails)) }
        return Data(digest.finalize())
    }

    func send(api: TelegramAPI, secret: String) async throws -> (id: Int, size: Int64, omitted: Bool, document: ChannelPin.Document) {
        var encoded = try JSONEncoder().encode(self)
        var omitted = false
        // Optional references must not turn a channel-restorable index into
        // a local-only file or prevent an otherwise valid backup.
        if thumbnails != nil, encoded.count + 34 > ChannelPin.limit {
            var basic = self
            basic.thumbnails = nil
            let small = try JSONEncoder().encode(basic)
            if small.count + 34 <= ChannelPin.limit || encoded.count + 34 > Self.limit {
                encoded = small
                omitted = true
            }
        }
        let sealed = try IndexCipher.seal(encoded, using: secret)
        guard sealed.count <= Self.limit else {
            throw VaultError.message("Indeks melebihi 48 MB. Ekspor manual diperlukan.")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try sealed.write(to: file, options: [.atomic, .completeFileProtection])
        let stamp = Int(payload.exportedAt.timeIntervalSince1970)
        let upload = try api.prepareDocument(sourceURL: file, offset: 0,
            length: Int64(sealed.count), fileName: "CloudVault-\(stamp).cvbackup",
            chatId: String(channel), caption: "#CloudVaultIndex • \(payload.exportedAt.ISO8601Format())")
        defer { upload.cleanup() }
        try Task.checkCancellation()
        let message = try await api.sendPreparedDocument(upload) { _, _ in }
        let receipt = try message.backupFile(expectedSize: Int64(sealed.count))
        let document = ChannelPin.Document(fileId: receipt.fileId, fileName: "CloudVault-\(stamp).cvbackup",
                                           fileSize: Int64(sealed.count))
        return (message.messageId, Int64(sealed.count), omitted, document)
    }

    static func decode(_ raw: Data, keys: [String]) throws -> Self {
        guard raw.count <= limit else { throw VaultError.message("Cadangan melebihi 48 MB.") }
        let (decoded, secret) = try IndexCipher.decodeWithKey(Self.self, from: raw, keys: keys)
        var archive = decoded
        if archive.thumbnails?.isEmpty == false {
            archive.vault = try ThumbnailVault(secret: secret, channel: archive.channel, bot: archive.bot,
                                               directory: LocalFiles.baseDir)
        }
        let p = archive.payload
        guard archive.version == 1, p.version == 1, archive.bot > 0, archive.channel != 0,
              Set(p.items.map(\.id)).count == p.items.count,
              Set(p.folders.map(\.id)).count == p.folders.count,
              p.items.allSatisfy({ $0.status == .done && !$0.fileName.isEmpty }) else {
            throw VaultError.message("Kunci cocok. Versi indeks belum didukung atau ada item yang tidak valid. Coba cadangan sebelumnya.")
        }
        return archive
    }
}

@MainActor
final class IndexBackup: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var busy = false
    @Published private(set) var last: Date?
    @Published private(set) var message = ""
    private let prefs = UserDefaults.standard
    @Published private(set) var mode: BackupKeyMode = .manual
    private let modePreference = "indexBackupKeyMode"
    private static let manualAccount = "index-backup-v1"
    private static let automaticAccount = "index-backup-auto-v1"
    private static let previousAccount = "index-backup-auto-previous-v1"
    private static let references = "indexBackupReferences"

    static var canUseSavedKeys: Bool {
        [automaticAccount, previousAccount, manualAccount].contains { KeychainStore.hasRecoverySecret($0) }
    }

    static func recentDocuments(channel: Int64, bot: Int64, pin: ChannelPin?) -> [IndexReference] {
        let data = UserDefaults.standard.data(forKey: references) ?? Data()
        let records = (try? JSONDecoder().decode([IndexReference].self, from: data)) ?? []
        return IndexReference.recent(records, channel: channel, bot: bot, pin: pin)
    }

    private var account: String {
        mode == .manual ? Self.manualAccount : Self.automaticAccount
    }

    // Recovery is read-only and also works when preferences were reset.
    // Never enable backup, generate a replacement key or touch the clipboard here.
    static func savedRecoveryKeys() async throws -> [String] {
        let context = LAContext()
        let approved: Bool
        do {
            approved = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason: "Gunakan kunci tersimpan untuk membuka cadangan CloudVault.")
        } catch {
            throw VaultError.message("Verifikasi iPhone belum berhasil. Coba lagi dengan Face ID atau kode sandi.")
        }
        try Task.checkCancellation()
        guard approved else { throw VaultError.message("Verifikasi iPhone diperlukan.") }
        var keys = [automaticAccount, manualAccount].compactMap { name -> String? in
            guard let value = KeychainStore.loadToken(accountName: name),
                  (try? IndexCipher.key(value)) != nil else { return nil }
            return value
        }
        if let raw = KeychainStore.loadToken(accountName: previousAccount),
           let previous = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)) {
            for key in previous where !keys.contains(key) && (try? IndexCipher.key(key)) != nil {
                keys.append(key)
            }
        }
        guard !keys.isEmpty else {
            throw VaultError.message("Tidak ada kunci CloudVault yang dapat diakses di iPhone ini. Coba cadangan sebelumnya atau pilih ekspor JSON.")
        }
        return keys
    }
    @Published var includeThumbnails = UserDefaults.standard.object(forKey: "indexBackupThumbnails") as? Bool ?? true {
        didSet { prefs.set(includeThumbnails, forKey: "indexBackupThumbnails") }
    }
    private var sending: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var session = UUID()
    private var revision = 0
    private let pending = "indexBackupPending"
    private let binding = "indexBackupChannel"
    private let history = "indexBackupHistory"
    private let stamp = "indexBackupDate"
    private let lastPin = "indexBackupLastPin"
    @Published var autoPin = UserDefaults.standard.bool(forKey: "indexBackupAutoPin") {
        didSet { prefs.set(autoPin, forKey: "indexBackupAutoPin") }
    }

    init() {
        mode = .existing(prefs.string(forKey: modePreference))
        enabled = prefs.string(forKey: binding) != nil
        last = prefs.object(forKey: stamp) as? Date
    }

    func stop() {
        sending?.cancel()
        sending = nil
        timer?.cancel()
        timer = nil
        session = UUID()
        enabled = false
        busy = false
        last = nil
        message = ""
        autoPin = false
        for key in [pending, binding, history, stamp, lastPin, modePreference, "indexBackupOwner", "indexBackupHash"] { prefs.removeObject(forKey: key) }
        prefs.removeObject(forKey: Self.references)
        KeychainStore.deleteToken(accountName: account)
        if mode == .automatic { KeychainStore.deleteToken(accountName: Self.previousAccount) }
    }

    func enable(mode requested: BackupKeyMode, key: String?, store: Store) {
        guard !enabled, !busy, store.isConnected, store.token != nil else {
            message = "Hubungkan bot utama terlebih dahulu."
            return
        }
        mode = requested
        if requested == .manual {
            guard let key, (try? IndexCipher.key(key)) != nil else {
                message = "Periksa kunci pemulihan."
                return
            }
            KeychainStore.saveToken(key, accountName: account)
            guard KeychainStore.loadToken(accountName: account) == key else {
                message = "Kunci gagal disimpan di Keychain."
                return
            }
        }
        prefs.set(mode.rawValue, forKey: modePreference)
        prefs.set(store.channelId, forKey: binding)
        enabled = true
        changed(store)
        now(store)
    }

    private func keyForUpload(token: String, channel: Int64, bot: Int64) throws -> String {
        let stored = KeychainStore.loadToken(accountName: account)
        if mode == .manual && stored == nil {
            throw VaultError.message("Kunci terpisah tidak tersedia. Gunakan salinan kunci asli.")
        }
        let key = try mode.resolve(manual: stored, token: token, channel: channel, bot: bot)
        if mode == .automatic, stored != key {
            try AutomaticKeyRotation.save(key, current: stored,
                history: KeychainStore.loadToken(accountName: Self.previousAccount)) { slot, value, replacing in
                let target = slot == .history ? Self.previousAccount : account
                if slot == .current { prefs.removeObject(forKey: "indexBackupHash") }
                try KeychainStore.writeRecoverySecret(value, account: target, replacing: replacing)
            }
        }
        return key
    }

    static func copyLocally(_ key: String) {
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: key]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
    }

    func copyRecoveryKey() async {
        let current = session
        guard enabled else { return }
        do {
            let approved = try await LAContext().evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Salin kunci pemulihan CloudVault ke papan klip selama dua menit.")
            guard approved, session == current, enabled else { return }
            guard let key = KeychainStore.loadToken(accountName: account),
                  (try? IndexCipher.key(key)) != nil else {
                message = "Kunci belum tersedia. Tunggu hingga cadangan pertama berhasil."
                return
            }
            Self.copyLocally(key)
            message = "Kunci disalin selama 2 menit. Simpan terpisah dari Telegram."
        } catch {
            if session == current { message = "Kunci tidak disalin. Verifikasi perangkat diperlukan." }
        }
    }

    func changed(_ store: Store) {
        guard enabled else { return }
        revision += 1
        prefs.set(true, forKey: pending)
        resume(store)
    }

    func resume(_ store: Store, after seconds: UInt64 = 30) {
        guard enabled, !busy, timer == nil, prefs.bool(forKey: pending) else { return }
        timer = Task { [weak self, weak store] in
            do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) }
            catch { return }
            guard let self, let store else { return }
            self.timer = nil
            self.now(store, force: false)
        }
    }

    func now(_ store: Store, force: Bool = true) {
        guard enabled, !busy, store.isConnected, let api = store.api,
              prefs.string(forKey: binding) == store.channelId else { return }
        timer?.cancel()
        timer = nil
        prefs.set(true, forKey: pending)
        guard store.isOnline, !store.wifiOnly || store.isOnWifi else {
            message = "Menunggu jaringan yang diizinkan."
            return
        }
        busy = true
        message = "Mencadangkan…"
        let current = session
        sending = Task {
            var delay: UInt64 = 30
            defer {
                if session == current {
                    busy = false
                    sending = nil
                    resume(store, after: delay)
                }
            }
            do {
                let chat = try await api.getChat(chatId: store.channelId)
                let bot = try await api.getMe()
                guard session == current, store.isConnected, store.token == api.token,
                      prefs.string(forKey: binding) == store.channelId else { return }
                let identity = "\(chat.id)/\(bot.id)"
                if let previous = prefs.string(forKey: "indexBackupOwner"), previous != identity {
                    throw VaultError.message("Channel atau bot berubah. Nonaktifkan cadangan dan periksa akun.")
                }
                prefs.set(identity, forKey: "indexBackupOwner")
                let generation = revision
                var archive = BackupArchive(version: 1, channel: chat.id, bot: bot.id,
                                             payload: try store.snapshotForBackup())
                guard !archive.payload.items.isEmpty || !archive.payload.folders.isEmpty else {
                    prefs.set(false, forKey: pending)
                    message = "Indeks kosong. Pulihkan cadangan lama atau tunggu unggahan selesai."
                    return
                }
                let key = try keyForUpload(token: api.token, channel: chat.id, bot: bot.id)
                var retry = false
                var summary = ""
                if includeThumbnails {
                    let ids = archive.payload.items.filter { $0.kind != .file && $0.deletedAt == nil }.map(\.id)
                    let vault = try ThumbnailVault(secret: key, channel: chat.id, bot: bot.id, directory: LocalFiles.baseDir)
                    message = "Memeriksa \(ids.count) thumbnail…"
                    let packs: [ThumbnailPack]
                    do {
                        packs = try await vault.build(ids: ids, directory: LocalFiles.thumbsDir) { data, number in
                            try Task.checkCancellation()
                            guard session == current else { throw CancellationError() }
                            message = "Mengunggah paket thumbnail \(number)…"
                            let file = try await api.sendThumbnailPack(data, channel: chat.id, cellular: !store.wifiOnly)
                            // Pace sends to the same Telegram channel, including the final index.
                            try await Task.sleep(nanoseconds: 1_100_000_000)
                            return file
                        }
                    } catch {
                        try Task.checkCancellation()
                        packs = vault.existing(ids: Set(ids))
                        retry = true
                        delay = 300
                    }
                    guard current == session else { return }
                    if !packs.isEmpty { archive.thumbnails = packs }
                    let count = packs.reduce(0) { $0 + $1.hashes.count }
                    summary = " \(count)/\(ids.count) thumbnail dalam \(packs.count) paket."
                    if retry { summary += " Paket yang gagal akan dicoba lagi." }
                }
                try Task.checkCancellation()
                guard session == current else { return }
                let hash = try await archive.fingerprint()
                guard session == current else { return }
                if !force, prefs.data(forKey: "indexBackupHash") == hash {
                    prefs.set(retry || revision != generation, forKey: pending)
                    message = "Indeks tidak berubah." + summary
                    return
                }
                message = "Mengunggah indeks…"
                let sent = try await archive.send(api: api, secret: key)
                guard session == current else { return }
                let prior = Self.recentDocuments(channel: chat.id, bot: bot.id, pin: chat.pinnedMessage)
                let latest = IndexReference(channel: chat.id, bot: bot.id, message: sent.id, document: sent.document)
                let records = IndexReference.recent([latest] + prior, channel: chat.id, bot: bot.id, pin: nil)
                prefs.set(try JSONEncoder().encode(records), forKey: Self.references)
                var ids = prefs.array(forKey: history) as? [Int] ?? []
                ids.append(sent.id)
                prefs.set(hash, forKey: "indexBackupHash")
                last = archive.payload.exportedAt
                prefs.set(last, forKey: stamp)
                prefs.set(retry || revision != generation, forKey: pending)
                message = "Cadangan tersedia di #CloudVaultIndex."
                var protected = chat.pinnedMessage?.messageId
                if autoPin {
                    if sent.size > ChannelPin.limit {
                        message = "Cadangan tersimpan. Berkas di atas 20 MB memerlukan pemulihan lewat File."
                    } else {
                        do {
                            try await api.pinBackup(channel: chat.id, message: sent.id)
                            guard session == current else { return }
                            protected = sent.id
                            let previous = prefs.integer(forKey: lastPin)
                            prefs.set(sent.id, forKey: lastPin)
                            message = "Cadangan terbaru disematkan. Siap dipulihkan dari channel."
                            // Only unpin our own tracked backup, never a user's other pin.
                            if previous > 0, previous != sent.id, ids.contains(previous) {
                                try? await api.unpinBackup(channel: chat.id, message: previous)
                            }
                        } catch {
                            guard session == current else { return }
                            message = "Cadangan tersimpan, tetapi gagal disematkan. Periksa izin Edit Pesan bot atau sematkan .cvbackup secara manual."
                        }
                    }
                }
                guard session == current else { return }
                message += sent.omitted ? " Referensi thumbnail tidak disertakan agar indeks tetap dalam batas ukuran." : summary
                let rotation = ChannelPin.rotation(ids, protecting: protected)
                prefs.set(rotation.keep, forKey: history)
                if let retired = rotation.retire {
                    prefs.set(try JSONEncoder().encode(records.filter { $0.message != retired }), forKey: Self.references)
                }
                if let old = rotation.retire {
                    do { try await api.deleteMessage(chatId: String(chat.id), messageId: old) }
                    catch {
                        if session == current { message += " Versi lama gagal dihapus." }
                    }
                }
            } catch {
                guard session == current else { return }
                delay = 300
                message = "Gagal. Dicoba lagi dalam 5 menit. \(safeErrorText(error))"
            }
        }
    }

}

struct IndexBackupSection: View {
    @EnvironmentObject var store: Store
    @ObservedObject var backup: IndexBackup
    @State private var separateKey = false
    @State private var secret = ""
    @State private var confirmed = false
    @State private var stop = false

    private var mode: BackupKeyMode { separateKey ? .manual : .automatic }
    private var key: String? {
        separateKey ? secret.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }
    private var ready: Bool {
        guard separateKey else { return true }
        guard let key else { return false }
        return (try? IndexCipher.key(key)) != nil
    }

    var body: some View {
        Section("Cadangan indeks terenkripsi") {
            if let date = backup.last {
                LabeledContent("Terakhir", value: date.formatted())
            }
            Toggle("Sertakan thumbnail", isOn: $backup.includeThumbnails)
                .disabled(backup.busy)
                .accessibilityIdentifier("backup.thumbnails")
                .onChange(of: backup.includeThumbnails) { _, _ in backup.changed(store) }
            Text("Thumbnail lokal disimpan dalam paket terenkripsi di Telegram. Hanya gambar baru atau berubah yang dikirim. Paket lama tetap tersedia untuk cadangan terdahulu.")
                .font(.footnote).foregroundStyle(.secondary)
            Toggle("Sematkan cadangan terbaru", isOn: $backup.autoPin)
                .disabled(backup.busy)
                .accessibilityIdentifier("backup.autoPin")
            Text("Untuk pemulihan langsung dari channel. Bot utama memerlukan izin Edit Pesan. Berlaku mulai cadangan berikutnya, hingga 20 MB.")
                .font(.footnote).foregroundStyle(.secondary)
            if backup.enabled {
                enabledControls
            } else {
                setupControls.disabled(backup.busy)
            }
            if backup.busy { ProgressView() }
            if !backup.message.isEmpty { Text(backup.message).font(.footnote) }
            Text("Hanya unggahan selesai dan folder. Menyimpan hingga 7 versi per aktivasi jika Telegram mengizinkan penghapusan. Mengikuti pengaturan Wi-Fi.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .onDisappear { secret = ""; confirmed = false }
    }

    @ViewBuilder private var enabledControls: some View {
        LabeledContent("Pemulihan", value: backup.mode == .automatic ? "Tanpa kunci manual" : "Kunci terpisah")
        Button("Cadangkan sekarang") { backup.now(store) }.disabled(backup.busy)
        Button("Salin kunci pemulihan") {
            Task { await backup.copyRecoveryKey() }
        }
        .disabled(backup.busy)
        Text(backup.mode == .automatic
             ? "Kunci lama disimpan di iPhone ini saat token diperbarui. Sebelum pindah perangkat atau mengganti token, simpan salinan kunci di tempat aman."
             : "Kunci asli diperlukan untuk membuka versi ini di perangkat lain.")
            .font(.footnote).foregroundStyle(.secondary)
        Button("Nonaktifkan cadangan", role: .destructive) { stop = true }
            .disabled(backup.busy)
            .confirmationDialog("Hapus juga kunci lokal versi lama dan nonaktifkan cadangan?", isPresented: $stop, titleVisibility: .visible) {
                Button("Nonaktifkan", role: .destructive) { backup.stop() }
                Button("Batal", role: .cancel) {}
            } message: {
                Text("Berkas Telegram tetap ada. Simpan kunci sebelum beralih mode. Cadangan lama tetap memakai metode semula.")
            }
    }

    @ViewBuilder private var setupControls: some View {
        Toggle("Gunakan kunci terpisah", isOn: $separateKey)
            .accessibilityIdentifier("backup.separate")
            .onChange(of: separateKey) { _, _ in
                secret = ""
                confirmed = false
            }
        if separateKey {
            SecureField("Kunci pemulihan", text: $secret)
                .accessibilityIdentifier("backup.key")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: secret) { _, _ in confirmed = false }
            Button("Buat dan salin kunci baru") {
                secret = IndexCipher.generate()
                confirmed = false
                IndexBackup.copyLocally(secret)
            }
            Text("Untuk memulihkan cadangan lama, tempel kunci asli. Kunci baru disalin selama 2 menit. Simpan di pengelola kata sandi.")
                .font(.footnote).foregroundStyle(.secondary)
            Toggle("Saya sudah menyimpan kunci", isOn: $confirmed)
        } else {
            Text("Tanpa kunci manual. Gunakan token bot utama dan channel yang sama untuk memulihkan. Siapa pun yang memiliki token, berkas dan identitas channel dapat membaca indeks. Untuk perlindungan tambahan, gunakan kunci terpisah.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        Button("Aktifkan cadangan otomatis") {
            backup.enable(mode: mode, key: key, store: store)
            if backup.enabled { secret = ""; confirmed = false; separateKey = false }
        }
        .accessibilityIdentifier("backup.enable")
        .disabled(!ready || (separateKey && !confirmed))
        Text("Untuk cadangan lama, gunakan Pulihkan indeks di bagian atas Pengaturan.")
            .font(.footnote).foregroundStyle(.secondary)
    }
}
