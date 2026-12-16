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
    @State private var verifiedChannel: String?
    @State private var verifiedBot: String?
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

            if let encrypted, payload == nil, !loading {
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

            if let payload {
                Section("Pratinjau") {
                    if let title = payload.channelTitle { LabeledContent("Channel", value: title) }
                    LabeledContent("Diekspor", value: payload.exportedAt.formatted())
                    LabeledContent("Item", value: "\(payload.items.count)")
                    LabeledContent("Folder", value: "\(payload.folders.count)")
                    if verifiedChannel == nil {
                        Text("JSON tidak terenkripsi. Gunakan ekspor milikmu dan periksa channel yang terhubung.")
                            .font(.footnote)
                    }
                    if !payload.items.isEmpty || !payload.folders.isEmpty {
                        Button(empty ? "Pulihkan indeks" : "Gabungkan tanpa menimpa") {
                            commit(payload, merge: true)
                        }
                        .accessibilityIdentifier("recovery.commit")
                        if !empty, verifiedChannel == nil {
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

    private func cancel() {
        operation = UUID()
        work?.cancel()
        work = nil
        loading = false
        fraction = nil
        secret = ""
    }

    private func open(_ url: URL?) {
        cancel()
        name = url?.lastPathComponent ?? ""
        manual = false
        connection = ""
        result = nil
        payload = nil
        encrypted = nil
        verifiedChannel = nil
        verifiedBot = nil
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
                    keys = [try mode.resolve(manual: entered, token: account.token,
                                             channel: account.chat.id, bot: account.bot)]
                }
                try Task.checkCancellation()
                phase = "Memeriksa cadangan…"
                let archive = try await Task.detached(priority: .userInitiated) {
                    try BackupArchive.decode(bytes, keys: keys)
                }.value
                try Task.checkCancellation()
                guard account.chat.id == archive.channel, account.bot == archive.bot,
                      store.channelId == channel, account.matches(store) else {
                    throw VaultError.message("Hubungkan bot utama dan channel yang sama dengan cadangan.")
                }
                verifiedChannel = channel
                verifiedBot = String(account.bot)
                payload = archive.payload
                encrypted = nil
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

    private func commit(_ value: Store.IndexExport, merge: Bool) {
        do {
            if let verifiedChannel {
                guard store.channelId == verifiedChannel, store.primaryBot?.id == verifiedBot else {
                    throw VaultError.message("Koneksi berubah. Pilih ulang berkas.")
                }
            }
            result = try store.applyIndexImport(value, merge: merge)
            payload = nil
            error = nil
        } catch { self.error = safeErrorText(error) }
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
        return store.token == token
    }
}
