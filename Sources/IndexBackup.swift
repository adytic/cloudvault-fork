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

    static let limit = 48_000_000

    func fingerprint() async throws -> Data {
        var snapshot = payload
        snapshot.exportedAt = Date(timeIntervalSince1970: 0)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Data(SHA256.hash(data: try encoder.encode(snapshot)))
    }

    func send(api: TelegramAPI, secret: String) async throws -> Int {
        let sealed = try IndexCipher.seal(JSONEncoder().encode(self), using: secret)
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
        return message.messageId
    }

    static func read(_ url: URL, secret: String) async throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard try handle.seekToEnd() <= UInt64(limit) else {
            throw VaultError.message("Berkas cadangan terlalu besar.")
        }
        try handle.seek(toOffset: 0)
        let raw = try handle.read(upToCount: limit + 1) ?? Data()
        let archive: Self
        do {
            let data = try IndexCipher.open(raw, using: secret)
            archive = try JSONDecoder().decode(Self.self, from: data)
        } catch {
            throw IndexCipher.Failure.invalidArchive
        }
        let p = archive.payload
        guard archive.version == 1, p.version == 1,
              Set(p.items.map(\.id)).count == p.items.count,
              Set(p.folders.map(\.id)).count == p.folders.count,
              p.items.allSatisfy({ $0.status == .done && !$0.fileName.isEmpty }) else {
            throw VaultError.message("Format indeks tidak didukung.")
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
    private var account: String {
        mode == .manual ? "index-backup-v1" : "index-backup-auto-v1"
    }
    private var timer: Task<Void, Never>?
    private var session = UUID()
    private var revision = 0
    private let pending = "indexBackupPending"
    private let binding = "indexBackupChannel"
    private let history = "indexBackupHistory"
    private let stamp = "indexBackupDate"

    init() {
        mode = .existing(prefs.string(forKey: modePreference))
        enabled = prefs.string(forKey: binding) != nil
        last = prefs.object(forKey: stamp) as? Date
    }

    func stop() {
        timer?.cancel()
        timer = nil
        session = UUID()
        enabled = false
        busy = false
        last = nil
        message = ""
        for key in [pending, binding, history, stamp, modePreference, "indexBackupOwner", "indexBackupHash"] { prefs.removeObject(forKey: key) }
        KeychainStore.deleteToken(accountName: account)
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
        if mode == .automatic {
            // Preserve a local copy for authenticated export before token rotation.
            if let stored, stored != key {
                throw VaultError.message("Token berubah. Salin kunci lama sebelum mengaktifkan ulang cadangan.")
            }
            if stored == nil {
                KeychainStore.saveToken(key, accountName: account)
                guard KeychainStore.loadToken(accountName: account) == key else {
                    throw VaultError.message("Gagal menyimpan kunci di Keychain.")
                }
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
        Task {
            var delay: UInt64 = 30
            defer {
                if session == current {
                    busy = false
                    resume(store, after: delay)
                }
            }
            do {
                let chat = try await api.getChat(chatId: store.channelId)
                let bot = try await api.getMe()
                guard session == current else { return }
                let identity = "\(chat.id)/\(bot.id)"
                if let previous = prefs.string(forKey: "indexBackupOwner"), previous != identity {
                    throw VaultError.message("Channel atau bot berubah. Nonaktifkan cadangan dan periksa akun.")
                }
                prefs.set(identity, forKey: "indexBackupOwner")
                let key = try keyForUpload(token: api.token, channel: chat.id, bot: bot.id)
                let generation = revision
                let archive = BackupArchive(version: 1, channel: chat.id, bot: bot.id,
                                             payload: try store.snapshotForBackup())
                let hash = try await archive.fingerprint()
                guard session == current else { return }
                if !force, prefs.data(forKey: "indexBackupHash") == hash {
                    prefs.set(revision != generation, forKey: pending)
                    message = "Indeks tidak berubah."
                    return
                }
                let id = try await archive.send(api: api, secret: key)
                guard session == current else { return }
                var ids = prefs.array(forKey: history) as? [Int] ?? []
                ids.append(id)
                prefs.set(Array(ids.suffix(7)), forKey: history)
                prefs.set(hash, forKey: "indexBackupHash")
                last = archive.payload.exportedAt
                prefs.set(last, forKey: stamp)
                prefs.set(revision != generation, forKey: pending)
                message = "Cadangan tersedia di #CloudVaultIndex."
                if ids.count > 7 {
                    do { try await api.deleteMessage(chatId: String(chat.id), messageId: ids[0]) }
                    catch {
                        if session == current { message = "Cadangan tersimpan. Versi lama gagal dihapus." }
                    }
                }
            } catch {
                guard session == current else { return }
                delay = 300
                message = "Gagal. Dicoba lagi dalam 5 menit. \(safeErrorText(error))"
            }
        }
    }

    func restore(_ url: URL, mode: BackupKeyMode, key: String?, store: Store) async {
        guard !busy, !enabled else { return }
        guard let api = store.api else {
            message = "Hubungkan bot utama terlebih dahulu."
            return
        }
        let channel = store.channelId
        busy = true
        let current = session
        defer { if current == session { busy = false } }
        do {
            message = "Memeriksa cadangan…"
            let chat = try await api.getChat(chatId: channel)
            let bot = try await api.getMe()
            guard session == current else { return }
            let secret = try mode.resolve(manual: key, token: api.token, channel: chat.id, bot: bot.id)
            let archive: BackupArchive
            do {
                archive = try await BackupArchive.read(url, secret: secret)
            } catch IndexCipher.Failure.invalidArchive {
                guard session == current else { return }
                message = mode == .automatic
                    ? "Tidak dapat membuka cadangan. Periksa channel dan token bot utama. Untuk cadangan lama atau token yang sudah diganti, gunakan kunci terpisah yang disimpan."
                    : "Kunci salah atau cadangan rusak."
                return
            }
            guard session == current else { return }
            guard store.token == api.token, store.channelId == channel else {
                throw VaultError.message("Koneksi berubah. Pilih ulang berkas cadangan.")
            }
            guard chat.id == archive.channel, bot.id == archive.bot else {
                throw VaultError.message("Hubungkan channel dan bot utama yang sama.")
            }
            try store.restoreEmptyIndex(archive.payload)
            message = "Berhasil memulihkan \(archive.payload.items.count) item. Aktifkan kembali cadangan bila perlu."
        } catch {
            if session == current { message = safeErrorText(error) }
        }
    }
}

struct IndexBackupSection: View {
    @EnvironmentObject var store: Store
    @ObservedObject var backup: IndexBackup
    @State private var separateKey = false
    @State private var secret = ""
    @State private var confirmed = false
    @State private var pick = false
    @State private var stop = false
    @State private var importError: String?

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
        .onDisappear { if !pick { secret = ""; confirmed = false } }
    }

    @ViewBuilder private var enabledControls: some View {
        LabeledContent("Pemulihan", value: backup.mode == .automatic ? "Otomatis" : "Kunci terpisah")
        Button("Cadangkan sekarang") { backup.now(store) }.disabled(backup.busy)
        Button("Salin kunci pemulihan") {
            Task { await backup.copyRecoveryKey() }
        }
        .disabled(backup.busy)
        Text(backup.mode == .automatic
             ? "Sebelum mengganti token bot utama, simpan salinan kunci untuk membuka versi lama."
             : "Kunci asli diperlukan untuk membuka versi ini di perangkat lain.")
            .font(.footnote).foregroundStyle(.secondary)
        Button("Nonaktifkan cadangan", role: .destructive) { stop = true }
            .disabled(backup.busy)
            .confirmationDialog("Hapus kunci lokal dan nonaktifkan cadangan?", isPresented: $stop, titleVisibility: .visible) {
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
                importError = nil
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
        Button("Pulihkan dari berkas .cvbackup") { pick = true }
            .accessibilityIdentifier("backup.restore")
            .disabled(!ready || !store.items.isEmpty || !store.folders.isEmpty)
            .fileImporter(isPresented: $pick, allowedContentTypes: [.data]) { result in
                switch result {
                case .success(let url):
                    importError = nil
                    let choice = mode
                    let entered = key
                    secret = ""
                    confirmed = false
                    Task { await backup.restore(url, mode: choice, key: entered, store: store) }
                case .failure:
                    importError = "Berkas tidak dapat dibuka."
                }
            }
        if let importError { Text(importError).font(.footnote) }
        Text("Pulihkan sebelum mengaktifkan cadangan, saat indeks dan folder kosong. Cari #CloudVaultIndex di Telegram dan simpan berkas ke File. Untuk versi 1.8.10 dan sebelumnya, aktifkan kunci terpisah.")
            .font(.footnote).foregroundStyle(.secondary)
    }
}
