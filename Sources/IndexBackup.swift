import Foundation
import SwiftUI
import UIKit
import CryptoKit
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
            throw VaultError.message("Kunci salah atau cadangan rusak.")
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
    private let account = "index-backup-v1"
    private var timer: Task<Void, Never>?
    private var session = UUID()
    private var revision = 0
    private let pending = "indexBackupPending"
    private let binding = "indexBackupChannel"
    private let history = "indexBackupHistory"
    private let stamp = "indexBackupDate"

    init() {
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
        for key in [pending, binding, history, stamp, "indexBackupOwner", "indexBackupHash"] { prefs.removeObject(forKey: key) }
        KeychainStore.deleteToken(accountName: account)
    }

    func enable(_ key: String, store: Store) {
        guard !enabled, !busy, store.isConnected else { return }
        KeychainStore.saveToken(key, accountName: account)
        guard KeychainStore.loadToken(accountName: account) == key else {
            message = "Kunci gagal disimpan di Keychain."
            return
        }
        prefs.set(store.channelId, forKey: binding)
        enabled = true
        changed(store)
        now(store)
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
        guard let key = KeychainStore.loadToken(accountName: account) else {
            message = "Kunci tidak tersedia. Aktifkan ulang dengan kunci tersimpan."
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

    func restore(_ url: URL, key: String, store: Store) async {
        guard !busy, !enabled, let api = store.api else { return }
        busy = true
        let current = session
        defer { if current == session { busy = false } }
        do {
            let archive = try await BackupArchive.read(url, secret: key)
            let chat = try await api.getChat(chatId: store.channelId)
            let bot = try await api.getMe()
            guard session == current else { return }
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
    @State private var secret = ""
    @State private var confirmed = false
    @State private var pick = false
    @State private var stop = false


    var body: some View {
        Section("Cadangan indeks terenkripsi") {
            if let date = backup.last {
                LabeledContent("Terakhir", value: date.formatted())
            }
            if backup.enabled {
                Button("Cadangkan sekarang") { backup.now(store) }
                    .disabled(backup.busy)
                Button("Nonaktifkan cadangan", role: .destructive) { stop = true }
                    .confirmationDialog("Hapus kunci dari perangkat ini? Cadangan Telegram tetap ada.", isPresented: $stop) {
                        Button("Nonaktifkan", role: .destructive) { backup.stop() }
                    }
            } else {
                Button("Buat kunci pemulihan baru") {
                    secret = IndexCipher.generate()
                    confirmed = false
                    UIPasteboard.general.setItems([["public.utf8-plain-text": secret]],
                        options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                }
                Text("Kunci baru otomatis disalin selama 2 menit. Simpan di pengelola kata sandi terpisah. Untuk memulihkan, tempel kunci lama.")
                SecureField("Kunci pemulihan", text: $secret)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: secret) { _, _ in confirmed = false }
                Toggle("Saya sudah menyimpan kunci", isOn: $confirmed)
                Button("Aktifkan cadangan otomatis") {
                    backup.enable(secret, store: store)
                    secret = ""
                }
                .disabled(!confirmed || !validKey || backup.busy)
                Button("Pulihkan dari berkas .cvbackup") { pick = true }
                    .disabled(!validKey || backup.busy || !store.items.isEmpty || !store.folders.isEmpty)
                    .fileImporter(isPresented: $pick, allowedContentTypes: [.data]) { result in
                        guard case let .success(url) = result else { return }
                        let key = secret
                        secret = ""
                        Task { await backup.restore(url, key: key, store: store) }
                    }
                Text("Pemulihan perlu indeks kosong, bot utama dan channel yang sama. Cari #CloudVaultIndex di Telegram dan simpan berkas ke File.")
            }
            if !backup.message.isEmpty { Text(backup.message).font(.footnote) }
            Text("Hanya unggahan selesai dan folder. Simpan 7 versi per aktivasi jika Telegram mengizinkan penghapusan. Mengikuti pengaturan Wi-Fi.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .onDisappear { secret = "" }

    }

    private var validKey: Bool { (try? IndexCipher.key(secret)) != nil }
}
