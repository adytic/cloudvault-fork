import SwiftUI

struct IndexRecoveryView: View {
    @EnvironmentObject private var store: Store
    @State private var picking = false
    @State private var selected: [URL] = []
    @State private var note = ""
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
                    #if DEBUG && targetEnvironment(simulator)
                    if ProcessInfo.processInfo.arguments.contains("-LocalRecoveryFiles"),
                       let urls = store.fixtureDocuments["urls"],
                       let inputs = try? JSONDecoder().decode([URL].self, from: urls) {
                        open(inputs)
                        return
                    }
                    #endif
                    open([])
                }
                .accessibilityIdentifier("recovery.channel")
                .disabled(loading)
                Button("Pilih berkas cadangan", systemImage: "folder") {
                    selected = []
                    picking = true
                }
                .accessibilityIdentifier("recovery.pick")
                .disabled(loading)
                if !name.isEmpty { Text(name).font(.subheadline).textSelection(.enabled) }
                if !note.isEmpty { Text(note).font(.footnote).accessibilityIdentifier("recovery.note") }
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
                Text("CloudVault memeriksa sematan dan riwayat di iPhone ini, hingga 7 versi (maksimal 20 MB per berkas). Jika perlu, verifikasi dengan Face ID atau kode sandi. Kamu juga bisa memilih beberapa berkas JSON atau .cvbackup sekaligus.")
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
            guard !selected.isEmpty else { return }
            let urls = selected
            selected = []
            open(urls)
        }) {
            DocumentPicker(isPresented: $picking, backupOnly: true) { urls in
                selected = urls
                if urls.isEmpty { error = "Pilihan tidak diterima. Coba salin berkas ke Di iPhone Saya." }
            }
        }
        .onDisappear {
            if !picking && selected.isEmpty { cancel() }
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

    private func open(_ urls: [URL]) {
        cancel()
        name = urls.first?.lastPathComponent ?? ""
        manual = false
        connection = ""
        result = nil
        payload = nil
        encrypted = nil
        verified = nil
        pending = nil
        vault = nil
        packs = []
        inspect(nil, urls: urls)
    }

    private enum Input {
        case file(URL)
        case telegram(ChannelPin.Document)
        case retry(Data, String)

        var title: String {
            switch self {
            case .file(let url): return url.lastPathComponent
            case .telegram(let document): return document.fileName ?? "CloudVault.cvbackup"
            case .retry(_, let name): return name
            }
        }
    }

    private func inspect(_ retry: Data?, urls: [URL] = [], saved: Bool = false) {
        let entered = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        secret = ""
        let useManual = manual && !saved
        let request = UUID()
        operation = request
        error = nil
        loading = true
        note = ""
        phase = urls.isEmpty ? "Memeriksa channel…" : "Membaca berkas…"
        work = Task { @MainActor in
            defer {
                if operation == request {
                    fraction = nil
                    loading = false
                    work = nil
                }
            }
            do {
                let channel = store.channelId
                var account: RecoveryAccount?
                let inputs: [Input]
                if let retry {
                    inputs = [.retry(retry, name)]
                } else if !urls.isEmpty {
                    inputs = urls.map(Input.file)
                } else {
                    let active = try await RecoveryAccount.connect(store)
                    try Task.checkCancellation()
                    guard active.matches(store), store.channelId == channel else { throw RecoveryRoute.changed }
                    account = active
                    connection = "Bot \(active.bot) · Channel \(active.chat.id)"
                    let docs = try active.documents()
                    inputs = docs.map(Input.telegram)
                }

                var keys: [String]?
                var askedDevice = saved || useManual
                var best: (name: String, value: Store.IndexExport, archive: BackupArchive?)?
                var needsOwner: (String, BackupArchive)?
                var locked: (String, Data)?
                var failure: Error?
                var checked = 0
                for input in inputs {
                    try Task.checkCancellation()
                    checked += 1
                    name = input.title
                    phase = "Memeriksa cadangan \(checked) dari \(inputs.count)…"
                    fraction = nil
                    do {
                        let file: RecoveryFile
                        switch input {
                        case .file(let url):
                            file = try await Task.detached(priority: .userInitiated) { try RecoveryFile.read(url) }.value
                        case .retry(let data, _):
                            file = .encrypted(data)
                        case .telegram(let document):
                            guard let active = account, active.matches(store), channel == store.channelId else {
                                throw RecoveryRoute.changed
                            }
                            let title = input.title
                            let data = try await active.download(document) { received, expected in
                                Task { @MainActor in
                                    guard operation == request, loading, name == title else { return }
                                    let total = document.fileSize ?? expected
                                    if total > 0 { fraction = min(1, max(0, Double(received) / Double(total))) }
                                }
                            }
                            file = .encrypted(data)
                        }
                        try Task.checkCancellation()
                        let value: Store.IndexExport
                        let archive: BackupArchive?
                        switch file {
                        case .json(let data):
                            value = try await Task.detached(priority: .userInitiated) {
                                try Store.IndexExport.parse(data)
                            }.value
                            archive = nil
                        case .encrypted(let bytes):
                            if account == nil { account = try await RecoveryAccount.connect(store) }
                            try Task.checkCancellation()
                            guard let active = account, active.matches(store), channel == store.channelId else {
                                throw RecoveryRoute.changed
                            }
                            connection = "Bot \(active.bot) · Channel \(active.chat.id)"
                            if keys == nil {
                                if saved {
                                    keys = try await IndexBackup.savedRecoveryKeys()
                                } else if useManual {
                                    keys = [try BackupKeyMode.manual.resolve(manual: entered, token: active.token,
                                                                            channel: active.chat.id, bot: active.bot)]
                                } else {
                                    keys = try active.automaticKeys(store)
                                }
                            }
                            let decoded: BackupArchive
                            do {
                                decoded = try await decode(bytes, device: &askedDevice, keys: &keys)
                            } catch {
                                if locked == nil, best == nil, error is IndexCipher.Failure || error is VaultError { locked = (input.title, bytes) }
                                throw error
                            }
                            try Task.checkCancellation()
                            guard active.chat.id == decoded.channel else {
                                throw VaultError.message("Channel cadangan berbeda dari channel aktif. Indeks tidak digabungkan.")
                            }
                            guard !decoded.payload.items.isEmpty || !decoded.payload.folders.isEmpty else {
                                throw VaultError.message("Cadangan kosong. Pilih versi lain.")
                            }
                            if decoded.bot != active.bot && store.ownerAPI(forBotId: String(decoded.bot)) == nil {
                                if needsOwner == nil, best == nil { needsOwner = (input.title, decoded) }
                                continue
                            }
                            if decoded.bot != active.bot {
                                let route = RecoveryRoute(channel: decoded.channel, owner: decoded.bot,
                                                          primary: active.bot, setting: channel)
                                try await route.validate(active, store: store)
                            }
                            archive = decoded
                            value = decoded.payload
                        }
                        try Task.checkCancellation()
                        guard !value.items.isEmpty || !value.folders.isEmpty else {
                            throw VaultError.message("Cadangan kosong. Pilih versi lain.")
                        }
                        if best.map({ value.exportedAt > $0.value.exportedAt }) ?? true {
                            best = (input.title, value, archive)
                            locked = nil
                            needsOwner = nil
                        }
                        // Channel references are already in descending message order.
                        if case .telegram = input { break }
                    } catch {
                        try Task.checkCancellation()
                        if failure == nil { failure = error }
                    }
                }
                try Task.checkCancellation()
                guard operation == request else { return }
                if let best {
                    name = best.name
                    if let archive = best.archive, let account {
                        try await preview(archive, account: account, channel: channel)
                    } else {
                        payload = best.value
                        encrypted = nil
                    }
                    if checked > 1 { note = "\(checked) cadangan diperiksa. Periksa tanggal dan jumlah item sebelum memulihkan." }
                } else if let needsOwner {
                    name = needsOwner.0
                    pending = needsOwner.1
                    encrypted = nil
                } else {
                    if let locked {
                        name = locked.0
                        encrypted = locked.1
                    }
                    if checked > 1 { note = "Tidak ada dari \(checked) cadangan yang bisa langsung dipulihkan." }
                    throw failure ?? ChannelPin.Problem.missing
                }
            } catch {
                guard operation == request, !Task.isCancelled else { return }
                switch error {
                case IndexCipher.Failure.invalidKey:
                    self.error = "Kunci tidak valid. Tempel kunci lengkap yang disimpan saat pencadangan."
                case IndexCipher.Failure.invalidArchive:
                    self.error = "Cadangan belum bisa dibuka. Pilih versi lain atau ekspor JSON. Jika masih ada, gunakan kunci asli."
                default:
                    self.error = safeErrorText(error)
                }
            }
        }
    }

    // Ask for device authentication at most once per search, only after
    // automatic recovery fails. Never persist credentials from this read path.
    @MainActor private func decode(_ bytes: Data, device asked: inout Bool,
                                   keys: inout [String]?) async throws -> BackupArchive {
        guard let available = keys else { throw IndexCipher.Failure.invalidKey }
        do {
            return try await Task.detached(priority: .userInitiated) {
                try BackupArchive.decode(bytes, keys: available)
            }.value
        } catch IndexCipher.Failure.invalidArchive {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-RecoveryFixture") {
                throw IndexCipher.Failure.invalidArchive
            }
            #endif
            guard !asked, IndexBackup.canUseSavedKeys else { throw IndexCipher.Failure.invalidArchive }
            asked = true
            phase = "Verifikasi iPhone untuk membuka versi lama…"
            let saved = try await IndexBackup.savedRecoveryKeys().filter { !available.contains($0) }
            try Task.checkCancellation()
            guard !saved.isEmpty else { throw IndexCipher.Failure.invalidArchive }
            keys = available + saved
            return try await Task.detached(priority: .userInitiated) {
                try BackupArchive.decode(bytes, keys: saved)
            }.value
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

    @MainActor func documents() throws -> [ChannelPin.Document] {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-RecoveryFixture") {
            var docs = [try ChannelPin.resolve(chat.pinnedMessage)]
            if ProcessInfo.processInfo.arguments.contains("-OlderBackup") {
                docs.append(ChannelPin.Document(fileId: "older", fileName: "CloudVault-99.cvbackup", fileSize: nil))
            }
            return docs
        }
        #endif
        let recent = IndexBackup.recentDocuments(channel: chat.id, bot: bot, pin: chat.pinnedMessage)
        if recent.isEmpty { return [try ChannelPin.resolve(chat.pinnedMessage)] }
        return recent.map(\.document)
    }

    @MainActor func automaticKeys(_ store: Store) throws -> [String] {
        let mode = BackupKeyMode.automatic
        var keys = [try mode.resolve(manual: nil, token: token, channel: chat.id, bot: bot)]
        for other in store.bots where !other.isPrimary {
            guard let id = Int64(other.id), id != bot,
                  let api = store.ownerAPI(forBotId: other.id) else { continue }
            if let key = try? mode.resolve(manual: nil, token: api.token, channel: chat.id, bot: id) {
                keys.append(key)
            }
        }
        return keys
    }

    @MainActor static func connect(_ store: Store) async throws -> Self {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-RecoveryFixture"),
           let data = store.fixtureDocuments["index"], let info = store.fixtureDocuments["chat"] {
            let chat = try JSONDecoder().decode(TelegramChat.self, from: info)
            let older = store.fixtureDocuments["older"]
            return Self(token: "test-only", chat: chat, bot: 1) { document, progress in
                if document.fileId == "older", let older { return older }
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
