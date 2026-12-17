import SwiftUI

struct IndexRecoveryView: View {
    @EnvironmentObject private var store: Store
    @State private var picking = false
    @State private var selected: URL?
    @State private var name = ""
    @State private var encrypted: Data?
    @State private var secret = ""
    @State private var manual = false
    @State private var payload: Store.IndexExport?
    @State private var verified: RecoveryRoute?
    @State private var pending: BackupArchive?
    @State private var vault: ThumbnailVault?
    @State private var packs: [ThumbnailPack] = []
    @State private var restoreThumbnails = true
    @State private var botToken = ""
    @State private var loading = false
    @State private var phase = ""
    @State private var fraction: Double?
    @State private var connection = ""
    @State private var operation = UUID()
    @State private var replacing = false
    @State private var error: String?
    @State private var result: String?
    @State private var work: Task<Void, Never>?

    private var empty: Bool { store.items.isEmpty && store.folders.isEmpty }

    var body: some View {
        Form {
            Section {
                Button("Pulihkan dari channel", systemImage: "paperplane.fill") {
                    open(nil)
                }
                .accessibilityIdentifier("recovery.channel")
                .disabled(loading)
                Button("Pilih berkas cadangan", systemImage: "folder") {
                    selected = nil
                    picking = true
                }
                .accessibilityIdentifier("recovery.pick")
                .disabled(loading)
                if !name.isEmpty { Text(name).font(.subheadline).textSelection(.enabled) }
                if loading {
                    if let fraction {
                        ProgressView(value: fraction) { Text(phase) }
                    } else {
                        ProgressView(phase)
                    }
                    Button("Batal", role: .cancel) { cancel() }
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red).accessibilityIdentifier("recovery.error")
                }
                if let result {
                    Label(result, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green).accessibilityIdentifier("recovery.success")
                }
            } footer: {
                Text("CloudVault mengambil .cvbackup dari pesan sematan terbaru di channel terhubung (maksimal 20 MB). Untuk JSON atau cadangan lain, pilih berkas lokal.")
            }

            if let pending, !loading {
                Section("Bot pembuat cadangan") {
                    Text("Kunci cocok dan channel sama. Bot pembuat cadangan belum terhubung.")
                    Text(connection).font(.footnote).foregroundStyle(.secondary)
                    LabeledContent("ID bot asal", value: String(pending.bot))
                        .accessibilityIdentifier("recovery.originalBot")
                    SecureField("Token bot asal", text: $botToken)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("recovery.ownerToken")
                    Button("Tambahkan bot asal dan periksa") { link(pending) }
                        .disabled(botToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Text("Masukkan token hanya di aplikasi. Bot harus menjadi admin channel ini. Setelah diverifikasi, bot disimpan sebagai bot tambahan dan ikut dalam rotasi unggahan. Bot utama tetap sama.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else if let encrypted, payload == nil, !loading {
                Section("Buka cadangan terenkripsi") {
                    if !connection.isEmpty { Text(connection).font(.footnote).foregroundStyle(.secondary) }
                    Button("Coba kunci di iPhone ini", systemImage: "key.fill") {
                        inspect(encrypted, saved: true)
                    }
                    .accessibilityIdentifier("recovery.saved")
                    Text("Verifikasi dengan Face ID atau kode sandi. Kunci yang masih tersimpan di Keychain hanya digunakan di perangkat ini.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Toggle("Gunakan kunci terpisah", isOn: $manual)
                        .onChange(of: manual) { _, _ in secret = "" }
                    if manual {
                        SecureField("Kunci pemulihan lama", text: $secret)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Button(manual ? "Periksa kunci terpisah" : "Coba lagi dengan kunci otomatis") {
                        inspect(encrypted)
                    }
                    .disabled(manual && secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Text("Gunakan bot utama dan channel lama. Jika token berubah atau cadangan memakai kunci terpisah, tempel kunci asli yang sudah disimpan.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            if let payload, !loading {
                Section("Pratinjau") {
                    if let verified, verified.owner != verified.primary {
                        Label("Bot asal \(String(verified.owner)) terverifikasi sebagai bot tambahan.", systemImage: "checkmark.shield")
                            .font(.footnote)
                    }
                    if let title = payload.channelTitle { LabeledContent("Channel", value: title) }
                    LabeledContent("Diekspor", value: payload.exportedAt.formatted())
                    LabeledContent("Item", value: "\(payload.items.count)")
                    LabeledContent("Folder", value: "\(payload.folders.count)")
                    if !packs.isEmpty { thumbnailControls }
                    if verified == nil {
                        Text("JSON tidak terenkripsi. Gunakan ekspor milikmu dan periksa channel yang terhubung.")
                            .font(.footnote)
                    }
                    if !payload.items.isEmpty || !payload.folders.isEmpty {
                        Button(empty ? "Pulihkan indeks" : "Gabungkan tanpa menimpa") {
                            commit(payload, merge: true)
                        }
                        .accessibilityIdentifier("recovery.commit")
                        if !empty, verified == nil {
                            Button("Ganti indeks sekarang", role: .destructive) { replacing = true }
                                .confirmationDialog("Timpa indeks lokal dan folder saat ini?",
                                                    isPresented: $replacing, titleVisibility: .visible) {
                                    Button("Ganti indeks", role: .destructive) { commit(payload, merge: false) }
                                    Button("Batal", role: .cancel) {}
                                } message: {
                                    Text("Item lokal yang tidak ada di berkas akan hilang dari daftar. Cadangan Telegram tidak dihapus.")
                                }
                        }
                    } else {
                        Text("Cadangan kosong. Pilih versi lain dari channel Telegram.")
                    }
                }
            }
        }
        .navigationTitle("Pulihkan indeks")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $picking, onDismiss: {
            guard let url = selected else { return }
            selected = nil
            open(url)
        }) {
            DocumentPicker(isPresented: $picking, backupOnly: true) { urls in
                selected = urls.first
                if urls.isEmpty { error = "Pilihan tidak diterima. Coba salin berkas ke Di iPhone Saya." }
            }
        }
        .onDisappear {
            if !picking && selected == nil { cancel() }
        }
    }

    @ViewBuilder private var thumbnailControls: some View {
        let count = packs.reduce(0) { $0 + $1.hashes.count }
        let size = packs.reduce(Int64(0)) { $0 + Int64(clamping: min(ThumbnailVault.maxBytes, max(0, $1.bytes))) }
        Toggle("Pulihkan thumbnail", isOn: $restoreThumbnails)
            .accessibilityIdentifier("recovery.thumbnails")
        Text("\(count) thumbnail · \(packs.count) paket · \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")
            .font(.footnote).foregroundStyle(.secondary)
        if store.wifiOnly && !store.isOnWifi {
            Text("Sambungkan ke Wi-Fi atau matikan pemulihan thumbnail untuk melanjutkan dengan indeks saja.")
                .font(.footnote).foregroundStyle(.orange)
        } else if !store.isOnWifi {
            Text("Unduhan paket dapat menggunakan data seluler.").font(.footnote)
        }
    }

    private func cancel() {
        operation = UUID()
        work?.cancel()
        work = nil
        loading = false
        fraction = nil
        secret = ""
        botToken = ""
    }

    private func open(_ url: URL?) {
        cancel()
        name = url?.lastPathComponent ?? ""
        manual = false
        connection = ""
        result = nil
        payload = nil
        encrypted = nil
        verified = nil
        pending = nil
        vault = nil
        packs = []
        inspect(nil, url: url)
    }

    private func inspect(_ retry: Data?, url: URL? = nil, saved: Bool = false) {
        let entered = saved ? "" : secret.trimmingCharacters(in: .whitespacesAndNewlines)
        secret = ""
        let mode: BackupKeyMode = manual ? .manual : .automatic
        let request = UUID()
        operation = request
        error = nil
        loading = true
        phase = url == nil ? "Memeriksa channel…" : "Membaca berkas…"
        work = Task { @MainActor in
            defer {
                if operation == request {
                    fraction = nil
                    loading = false
                    work = nil
                }
            }
            do {
                var bytes = retry
                if let url {
                    let file = try await Task.detached(priority: .userInitiated) { try RecoveryFile.read(url) }.value
                    try Task.checkCancellation()
                    switch file {
                    case .json(let data):
                        let decoded = try await Task.detached(priority: .userInitiated) {
                            try Store.IndexExport.parse(data)
                        }.value
                        try Task.checkCancellation()
                        payload = decoded
                        return
                    case .encrypted(let raw):
                        bytes = raw
                        encrypted = raw
                    }
                }
                let channel = store.channelId
                let account = try await RecoveryAccount.connect(store)
                try Task.checkCancellation()
                connection = "Bot \(account.bot) · Channel \(account.chat.id)"
                if bytes == nil {
                    let document = try ChannelPin.resolve(account.chat.pinnedMessage)
                    name = document.fileName ?? "CloudVault.cvbackup"
                    phase = "Mengambil indeks dari Telegram…"
                    let fetched = try await account.download(document) { received, expected in
                        Task { @MainActor in
                            guard operation == request, loading, encrypted == nil else { return }
                            let total = document.fileSize ?? expected
                            if total > 0 { fraction = min(1, max(0, Double(received) / Double(total))) }
                        }
                    }
                    try Task.checkCancellation()
                    encrypted = fetched
                    bytes = fetched
                    fraction = nil
                }
                guard let bytes else { throw ChannelPin.Problem.invalid }
                let keys: [String]
                if saved {
                    phase = "Memverifikasi pemilik iPhone…"
                    keys = try await IndexBackup.savedRecoveryKeys()
                } else {
                    var candidates = [try mode.resolve(manual: entered, token: account.token,
                                                        channel: account.chat.id, bot: account.bot)]
                    // A previously primary bot may now be an additional bot.
                    if mode == .automatic {
                        for bot in store.bots where !bot.isPrimary {
                            guard let id = Int64(bot.id), id != account.bot,
                                  let api = store.ownerAPI(forBotId: bot.id) else { continue }
                            if let key = try? mode.resolve(manual: nil, token: api.token,
                                                           channel: account.chat.id, bot: id) {
                                candidates.append(key)
                            }
                        }
                    }
                    keys = candidates
                }
                try Task.checkCancellation()
                phase = "Memeriksa cadangan…"
                let archive = try await Task.detached(priority: .userInitiated) {
                    try BackupArchive.decode(bytes, keys: keys)
                }.value
                try Task.checkCancellation()
                guard store.channelId == channel, account.matches(store) else {
                    throw VaultError.message("Koneksi berubah selama pemeriksaan. Buka kembali cadangan.")
                }
                guard account.chat.id == archive.channel else {
                    encrypted = nil
                    throw VaultError.message("Kunci cocok, tetapi channel berbeda. Cadangan memakai channel \(archive.channel) dan bot \(archive.bot). Channel aktif \(account.chat.id) dengan bot \(account.bot). Impor dihentikan agar indeks tidak tercampur.")
                }
                if archive.bot != account.bot && store.ownerAPI(forBotId: String(archive.bot)) == nil {
                    pending = archive
                    encrypted = nil
                    return
                }
                try await preview(archive, account: account, channel: channel)
            } catch {
                guard operation == request, !Task.isCancelled else { return }
                switch error {
                case IndexCipher.Failure.invalidKey:
                    self.error = "Kunci tidak valid. Tempel kunci lengkap yang disimpan saat pencadangan."
                case IndexCipher.Failure.invalidArchive:
                    if saved {
                        self.error = "Kunci di iPhone ini tidak dapat membuka cadangan. Coba sematkan cadangan sebelumnya di Telegram, lalu ketuk Pulihkan dari channel."
                    } else if mode == .manual {
                        self.error = "Cadangan tidak dapat diverifikasi. Periksa kunci asli atau coba versi lain."
                    } else {
                        self.error = "Cadangan tidak dapat diverifikasi dengan kunci otomatis. Periksa bot utama dan channel di bawah. Jika sudah sesuai, coba kunci di iPhone ini atau versi cadangan sebelumnya."
                    }
                case is IndexCipher.RecoveryError:
                    encrypted = nil
                    self.error = safeErrorText(error)
                default:
                    self.error = safeErrorText(error)
                }
            }
        }
    }

    private func link(_ archive: BackupArchive) {
        let token = botToken
        botToken = ""
        let channel = store.channelId
        let request = UUID()
        operation = request
        loading = true
        error = nil
        phase = "Memeriksa bot asal…"
        work = Task { @MainActor in
            defer { if operation == request { loading = false; work = nil } }
            do {
                let account = try await RecoveryAccount.connect(store)
                try Task.checkCancellation()
                guard account.chat.id == archive.channel, channel == store.channelId,
                      account.matches(store) else { throw RecoveryRoute.changed }
                if store.ownerAPI(forBotId: String(archive.bot)) == nil {
                    try await store.addBot(token: token, expectedBot: archive.bot,
                                           expectedChannel: archive.channel)
                }
                try await preview(archive, account: account, channel: channel)
            } catch {
                guard operation == request, !Task.isCancelled else { return }
                self.error = safeErrorText(error)
            }
        }
    }

    @MainActor private func preview(_ archive: BackupArchive, account: RecoveryAccount,
                                    channel: String) async throws {
        let route = RecoveryRoute(channel: archive.channel, owner: archive.bot,
                                  primary: account.bot, setting: channel)
        try await route.validate(account, store: store)
        let value = try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return archive.boundPayload()
        }.value
        try Task.checkCancellation()
        guard account.matches(store), channel == store.channelId else { throw RecoveryRoute.changed }
        verified = route
        vault = archive.vault
        packs = archive.thumbnails ?? []
        restoreThumbnails = store.isOnWifi
        payload = value
        pending = nil
        encrypted = nil
    }

    private func commit(_ value: Store.IndexExport, merge: Bool) {
        let route = verified
        let request = UUID()
        operation = request
        loading = true
        error = nil
        phase = "Memeriksa koneksi dan memulihkan indeks…"
        work = Task { @MainActor in
            defer { if operation == request { loading = false; work = nil; fraction = nil } }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                var staged = ThumbnailVault.Staged()
                if let route {
                    let account = try await RecoveryAccount.connect(store)
                    try await route.validate(account, store: store)
                    if restoreThumbnails, !packs.isEmpty, let vault {
                        guard !store.wifiOnly || store.isOnWifi else {
                            throw VaultError.message("Wi-Fi diperlukan. Kamu juga bisa memulihkan indeks saja.")
                        }
                        let source = route.owner == route.primary ? store.api : store.ownerAPI(forBotId: String(route.owner))
                        guard let source else { throw RecoveryRoute.changed }
                        let wanted = Set(value.items.filter {
                            $0.kind != .file && $0.deletedAt == nil && store.item(id: $0.id)?.thumbnailName == nil
                        }.map(\.id))
                        let total = packs.count
                        staged = try await vault.stage(packs, wanted: wanted, directory: folder) { pack, number in
                            try Task.checkCancellation()
                            guard operation == request, account.matches(store), store.channelId == route.setting
                            else { throw CancellationError() }
                            phase = "Mengambil paket thumbnail \(number) dari \(total)…"
                            fraction = Double(number - 1) / Double(total)
                            return try await source.downloadThumbnailPack(pack, cellular: !store.wifiOnly)
                        }
                        fraction = nil
                        phase = "Menyimpan indeks…"
                        let refreshed = try await RecoveryAccount.connect(store)
                        try await route.validate(refreshed, store: store)
                    }
                }
                try Task.checkCancellation()
                guard operation == request else { return }
                var note = try store.applyIndexImport(value, merge: merge, staged: staged.files)
                if staged.failed > 0 {
                    note += " \(staged.failed) paket tidak lengkap. Coba Pulihkan thumbnail yang hilang di penyimpanan lokal."
                }
                if let vault, !staged.verified.isEmpty {
                    let restored = staged.verified
                    Task(priority: .utility) { await vault.remember(restored) }
                }
                result = note
                payload = nil
                verified = nil
                vault = nil
                packs = []
            } catch {
                guard operation == request, !Task.isCancelled else { return }
                self.error = safeErrorText(error)
            }
        }
    }
}

// Re-resolve Telegram's numeric IDs, including @username aliases, before writing.
// An additional bot must prove its own identity and access to the same channel.
private struct RecoveryRoute {
    let channel: Int64
    let owner: Int64
    let primary: Int64
    let setting: String

    static var changed: VaultError { .message("Koneksi berubah. Buka kembali cadangan.") }

    @MainActor func validate(_ account: RecoveryAccount, store: Store) async throws {
        try Task.checkCancellation()
        guard account.chat.id == channel, account.bot == primary, setting == store.channelId,
              account.matches(store) else { throw Self.changed }
        if owner != primary {
            let ownerID = String(owner)
            guard let api = store.ownerAPI(forBotId: ownerID) else {
                throw VaultError.message("Tambahkan kembali bot \(ownerID) melalui Pengaturan → Bot Telegram.")
            }
            let identity = try await api.getMe()
            guard identity.id == owner else {
                throw VaultError.message("Token bot tambahan tidak sesuai dengan bot asal \(ownerID).")
            }
            let chat = try await api.getChat(chatId: String(channel))
            try Task.checkCancellation()
            guard chat.id == channel, store.ownerAPI(forBotId: ownerID)?.token == api.token,
                  setting == store.channelId, account.matches(store) else { throw Self.changed }
        }
    }
}

// Keep credentials scoped to one operation. A manual key retry reuses the
// encrypted bytes, but still checks the current connection and archive owner.
private struct RecoveryAccount {
    let token: String
    let chat: TelegramChat
    let bot: Int64
    let download: (ChannelPin.Document, @escaping (Int64, Int64) -> Void) async throws -> Data

    @MainActor static func connect(_ store: Store) async throws -> Self {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-RecoveryFixture"),
           let data = store.fixtureDocuments["index"], let info = store.fixtureDocuments["chat"] {
            let chat = try JSONDecoder().decode(TelegramChat.self, from: info)
            return Self(token: "test-only", chat: chat, bot: 1) { document, progress in
                guard document.fileId == "fixture" else { throw ChannelPin.Problem.invalid }
                progress(Int64(data.count), Int64(data.count))
                return data
            }
        }
        #endif
        guard let api = store.api else { throw VaultError.message("Hubungkan kembali bot utama.") }
        let chat = try await api.getChat(chatId: store.channelId)
        let bot = try await api.getMe()
        return Self(token: api.token, chat: chat, bot: bot.id) { document, progress in
            try await api.fetchIndex(document, progress: progress)
        }
    }

    @MainActor func matches(_ store: Store) -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-RecoveryFixture"), token == "test-only" { return true }
        #endif
        return store.isConnected && store.token == token
            && (store.primaryBot?.id == String(bot) || store.primaryBot?.id == "primary")
    }
}
