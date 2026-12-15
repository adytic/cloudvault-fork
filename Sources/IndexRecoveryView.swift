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
    @State private var replacing = false
    @State private var error: String?
    @State private var result: String?
    @State private var work: Task<Void, Never>?

    private var empty: Bool { store.items.isEmpty && store.folders.isEmpty }

    var body: some View {
        Form {
            Section {
                Button("Pilih berkas cadangan", systemImage: "folder") {
                    selected = nil
                    picking = true
                }
                .accessibilityIdentifier("recovery.pick")
                .disabled(loading)
                if !name.isEmpty { Text(name).font(.subheadline).textSelection(.enabled) }
                if loading { ProgressView("Memeriksa cadangan…") }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red).accessibilityIdentifier("recovery.error")
                }
                if let result {
                    Label(result, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green).accessibilityIdentifier("recovery.success")
                }
            } footer: {
                Text("Di Telegram, simpan berkas ke File terlebih dahulu. Pilih JSON atau .cvbackup yang sudah selesai diunduh.")
            }

            if let encrypted, payload == nil, !loading {
                Section("Buka cadangan terenkripsi") {
                    Toggle("Gunakan kunci terpisah", isOn: $manual)
                    if manual {
                        SecureField("Kunci pemulihan lama", text: $secret)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Button("Periksa kembali") { inspect(encrypted) }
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
            if !picking && selected == nil { work?.cancel(); secret = "" }
        }
    }

    private func open(_ url: URL) {
        name = url.lastPathComponent
        secret = ""
        manual = false
        result = nil
        error = nil
        payload = nil
        encrypted = nil
        verifiedChannel = nil
        verifiedBot = nil
        loading = true
        work = Task { @MainActor in
            do {
                let file = try await Task.detached(priority: .userInitiated) { try RecoveryFile.read(url) }.value
                try Task.checkCancellation()
                switch file {
                case .json(let data):
                    let decoded = try await Task.detached(priority: .userInitiated) {
                        try Store.IndexExport.parse(data)
                    }.value
                    payload = decoded
                    loading = false
                case .encrypted(let bytes):
                    encrypted = bytes
                    inspect(bytes)
                }
            } catch {
                self.error = safeErrorText(error)
                loading = false
            }
        }
    }

    private func inspect(_ bytes: Data) {
        let entered = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        secret = ""
        let mode: BackupKeyMode = manual ? .manual : .automatic
        error = nil
        loading = true
        work = Task { @MainActor in
            defer { loading = false }
            do {
                guard let api = store.api else { throw VaultError.message("Hubungkan kembali bot utama.") }
                let channel = store.channelId
                let chat = try await api.getChat(chatId: channel)
                let bot = try await api.getMe()
                let key = try mode.resolve(manual: entered, token: api.token, channel: chat.id, bot: bot.id)
                let archive = try await Task.detached(priority: .userInitiated) {
                    try BackupArchive.decode(bytes, secret: key)
                }.value
                try Task.checkCancellation()
                guard chat.id == archive.channel, bot.id == archive.bot,
                      store.channelId == channel, store.token == api.token else {
                    throw VaultError.message("Hubungkan bot utama dan channel yang sama dengan cadangan.")
                }
                verifiedChannel = channel
                verifiedBot = String(bot.id)
                payload = archive.payload
                encrypted = nil
            } catch IndexCipher.Failure.invalidKey {
                self.error = "Kunci tidak valid. Tempel kunci lengkap yang disimpan saat pencadangan."
            } catch IndexCipher.Failure.invalidArchive {
                self.error = mode == .manual
                    ? "Kunci salah atau cadangan rusak. Periksa kunci lama dan unduh ulang berkas jika perlu."
                    : "Kunci otomatis tidak cocok atau berkas rusak. Periksa token dan channel lama atau gunakan kunci terpisah."
            } catch { self.error = safeErrorText(error) }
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
