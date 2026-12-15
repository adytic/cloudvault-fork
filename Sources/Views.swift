import SwiftUI
import ActivityKit
import PhotosUI
import Photos
import UniformTypeIdentifiers

// MARK: - Setup

struct SetupView: View {
    @EnvironmentObject var store: Store
    @State private var token = ""
    @State private var channelId = ""
    @State private var isConnecting = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "cloud.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.blue)
                            .accessibilityHidden(true)
                        Text("Cadangkan foto dan video ke channel Telegram milikmu sendiri.")
                            .font(.headline)
                        Text("File dikirim sebagai dokumen asli tanpa kompresi. File besar dipecah otomatis per 19 MB, jadi batas Bot API 50 MB upload dan 20 MB unduh tidak lagi menghalangi.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section("Cara menyiapkan") {
                    stepRow(1, "Buka @BotFather di Telegram, kirim /newbot, lalu ikuti panduannya sampai dapat token bot.")
                    stepRow(2, "Buat channel privat baru di Telegram untuk menyimpan cadanganmu.")
                    stepRow(3, "Tambahkan bot kamu sebagai admin channel, beri izin mengirim dan menghapus pesan.")
                    stepRow(4, "Cari channel ID: teruskan satu pesan dari channel ke bot pencari ID seperti @userinfobot, atau buka channel di Telegram Web dan lihat angka pada alamatnya. Channel ID biasanya diawali -100.")
                }

                Section("Hubungkan") {
                    SecureField("Token bot", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Channel ID, contoh -1001234567890", text: $channelId)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.subheadline)
                    }
                    Button {
                        connect()
                    } label: {
                        HStack {
                            Spacer()
                            if isConnecting {
                                ProgressView()
                            } else {
                                Text("Validasi dan hubungkan")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isConnecting || token.isEmpty || channelId.isEmpty)
                }

                Section {
                    Text("Token disimpan di Keychain perangkat ini dan hanya dipakai untuk bicara ke api.telegram.org. Gallery hanya menampilkan file yang diupload dari app ini di perangkat ini, karena Bot API tidak bisa membaca riwayat channel.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("CloudVault Fork")
        }
    }

    private func stepRow(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .frame(width: 24, height: 24)
                .background(Color.blue.opacity(0.15), in: Circle())
                .foregroundStyle(.blue)
            Text(text)
                .font(.subheadline)
        }
        .padding(.vertical, 2)
    }

    private func connect() {
        isConnecting = true
        errorText = nil
        Task {
            do {
                try await store.connect(token: token, channelId: channelId)
            } catch {
                errorText = safeErrorText(error)
            }
            isConnecting = false
        }
    }
}


// MARK: - Kartu status upload

// Tombol ikon bulat 40pt untuk aksi transfer. Teks tombol yang panjang
// membuat baris transfer penuh, jadi aksinya ikon saja dengan label
// aksesibilitas yang jelas.
struct TransferIconButton: View {
    enum Style {
        case plain
        case prominent
        case destructive
    }

    let systemImage: String
    let label: String
    var style: Style = .plain
    var isDisabled = false
    let action: () -> Void

    private var foreground: Color {
        switch style {
        case .prominent: return .white
        case .plain: return .primary
        case .destructive: return .red
        }
    }

    private var background: Color {
        switch style {
        case .prominent: return .blue
        case .plain: return Color.secondary.opacity(0.16)
        case .destructive: return Color.red.opacity(0.14)
        }
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(foreground)
                .frame(width: 40, height: 40)
                .background(background, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .accessibilityLabel(label)
    }
}

// Ringkasan transfer satu baris: cincin kecil, status singkat, dan
// tombol jeda atau lanjutkan. Statistik besar dan teks penjelasan
// sudah dibuang, angka lengkap ada di Pengaturan.
struct UploadStatusCard: View {
    @EnvironmentObject var store: Store
    var compact = false
    @State private var pendingClear: ClearKind?

    enum ClearKind {
        case all, failedOnly
    }

    private var title: String {
        if store.isClearingQueue { return "Menghapus antrean..." }
        if store.uploadPaused { return "Dijeda" }
        if store.isProcessing { return "Mencadangkan" }
        if store.failedCount > 0 && store.remainingCount == 0 { return "Ada yang gagal" }
        if store.remainingCount > 0 { return "Menunggu" }
        return "Semua terbackup"
    }

    private var subtitle: String {
        var parts: [String] = []
        if store.remainingCount > 0 {
            parts.append("\(store.remainingCount) tersisa")
        } else {
            parts.append("\(store.doneCount) terbackup")
        }
        if store.failedCount > 0 {
            parts.append("\(store.failedCount) gagal")
        }
        if store.activeDownloadCount > 0 {
            parts.append("\(store.activeDownloadCount) unduhan")
        }
        return parts.joined(separator: " · ")
    }

    private var hasMenuActions: Bool {
        store.failedCount > 0
            || store.queueClearCount > 0
            || (!store.uploadPaused && (store.remainingCount > 0 || store.isProcessing))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.blue.opacity(0.2), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: max(0.02, store.backupProgress))
                        .stroke(Color.blue,
                                style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: store.uploadPaused ? "pause.fill" : "arrow.up")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.blue)
                }
                .frame(width: 38, height: 38)
                .accessibilityLabel("Progress cadangan \(Int(store.backupProgress * 100)) persen")

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if store.isClearingQueue {
                    ProgressView()
                        .controlSize(.small)
                } else if store.uploadPaused {
                    TransferIconButton(systemImage: "play.fill", label: "Lanjutkan",
                                       style: .prominent) {
                        store.resumeAllUploads()
                    }
                } else if store.remainingCount > 0 || store.isProcessing {
                    TransferIconButton(systemImage: "pause.fill", label: "Jeda",
                                       style: .prominent) {
                        store.pauseAllUploads()
                    }
                }

                if hasMenuActions && !store.isClearingQueue {
                    Menu {
                        if store.failedCount > 0 {
                            Button {
                                store.retryAllFailed()
                            } label: {
                                Label("Coba lagi yang gagal", systemImage: "arrow.clockwise")
                            }
                        }
                        if !store.uploadPaused
                            && (store.remainingCount > 0 || store.isProcessing) {
                            Button(role: .destructive) {
                                store.stopUploads()
                            } label: {
                                Label("Berhenti", systemImage: "stop.circle.fill")
                            }
                        }
                        if store.failedCount > 0 {
                            Button(role: .destructive) {
                                pendingClear = .failedOnly
                            } label: {
                                Label("Hapus yang gagal", systemImage: "trash")
                            }
                        }
                        if store.queueClearCount > 0 {
                            Button(role: .destructive) {
                                pendingClear = .all
                            } label: {
                                Label("Hapus antrean", systemImage: "trash.fill")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 40, height: 40)
                            .background(Color.secondary.opacity(0.16), in: Circle())
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Aksi lain")
                }
            }

            if store.remainingCount > 0 {
                ProgressView(value: min(max(store.backupProgress, 0), 1))
                    .tint(.blue)
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 14))
        .confirmationDialog(
            pendingClear == .failedOnly ? "Hapus yang gagal?" : "Hapus antrean?",
            isPresented: Binding(
                get: { pendingClear != nil },
                set: { if !$0 { pendingClear = nil } }),
            titleVisibility: .visible
        ) {
            Button(pendingClear == .failedOnly
                   ? "Hapus \(store.failedCount) item gagal"
                   : "Hapus \(store.queueClearCount) item antrean",
                   role: .destructive) {
                let onlyFailed = pendingClear == .failedOnly
                pendingClear = nil
                Task { await store.clearQueue(onlyFailed: onlyFailed) }
            }
            Button("Batal", role: .cancel) { pendingClear = nil }
        } message: {
            Text("Item yang sedang berjalan dihentikan dulu. Potongan yang sudah terkirim ikut dihapus dari channel. Item terbackup dan file asli di perangkat tidak disentuh. Bila upload otomatis masih aktif, item yang belum terbackup bisa masuk antrean lagi pada sesi berikutnya.")
        }
    }
}

// MARK: - Transfer

// Pusat transfer yang ringkas: ringkasan satu baris, daftar yang
// sedang berjalan, antrean, dan yang gagal. Bagian kosong tidak
// ditampilkan sama sekali.
struct TransferView: View {
    @EnvironmentObject var store: Store
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false

    // Baris dibatasi 50 per bagian agar antrean ribuan item tidak
    // dirender sekaligus; sisanya diringkas "+N lainnya".
    private struct RowGroup {
        var rows: [(item: VaultItem, state: TransferState)] = []
        var total = 0
    }

    private var rowGroups: (running: RowGroup, queued: RowGroup, failed: RowGroup) {
        var running = RowGroup(), queued = RowGroup(), failed = RowGroup()
        func add(_ row: (item: VaultItem, state: TransferState)) {
            if row.state.phase.isActive {
                running.total += 1
                if running.rows.count < 50 { running.rows.append(row) }
            } else if row.state.phase.isQueued {
                queued.total += 1
                if queued.rows.count < 50 { queued.rows.append(row) }
            } else if row.state.phase == .failed {
                failed.total += 1
                if failed.rows.count < 50 { failed.rows.append(row) }
            }
        }
        for item in store.items where item.status != .done {
            if let state = store.transferState(for: item, direction: .upload),
               !state.phase.isFinished {
                add((item, state))
            }
        }
        for state in store.transfers.allStates
        where state.direction == .download && !state.phase.isFinished {
            if let item = store.item(id: state.itemId) {
                add((item, state))
            }
        }
        return (running, queued, failed)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    UploadStatusCard()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                let groups = rowGroups
                transferSection(title: "Berjalan", group: groups.running)
                transferSection(title: "Antrean", group: groups.queued)
                transferSection(title: "Gagal", group: groups.failed)

                Section {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 50,
                                 matching: .any(of: [.images, .videos])) {
                        Label("Foto / video", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("File", systemImage: "folder")
                    }
                } header: {
                    sectionHeader("Tambah")
                }

                Section {
                    Toggle("Upload dari galeri", isOn: Binding(
                        get: { store.autoEnabled },
                        set: { store.setAutoEnabled($0) }
                    ))
                    if store.autoEnabled && store.photoAuth == .limited {
                        Label("Izin galeri terbatas", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    sectionHeader("Otomatis")
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.bottom, 24, for: .scrollContent)
            .navigationTitle("Transfer")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { SettingsView() } label: {
                        Image(systemName: "gearshape")
                    }.accessibilityLabel("Pengaturan")
                }
            }
            .onChange(of: pickerItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                handlePicked(newItems)
                pickerItems = []
            }
            .sheet(isPresented: $showFileImporter) {
                DocumentPicker(isPresented: $showFileImporter) { urls in
                    for url in urls { store.addImportedFile(at: url) }
                }
                .ignoresSafeArea()
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(nil)
    }

    @ViewBuilder
    private func transferSection(
        title: String,
        group: RowGroup
    ) -> some View {
        if group.total > 0 {
            Section {
                ForEach(group.rows, id: \.state.id) { row in
                    TransferRow(item: row.item, state: row.state)
                        .listRowInsets(EdgeInsets(top: 6, leading: 12,
                                                  bottom: 6, trailing: 12))
                }
                if group.total > group.rows.count {
                    Text("+\(group.total - group.rows.count) lainnya")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                sectionHeader(title)
            }
        }
    }

    private func handlePicked(_ picked: [PhotosPickerItem]) {
        Task {
            for item in picked {
                if let identifier = item.itemIdentifier {
                    store.addManualAsset(localIdentifier: identifier)
                } else if let data = try? await item.loadTransferable(type: Data.self) {
                    let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
                    let name = isVideo ? "Video-\(Int(Date().timeIntervalSince1970)).mov"
                                       : "Foto-\(Int(Date().timeIntervalSince1970)).jpg"
                    store.addManualData(data, fileName: name, kind: isVideo ? .video : .photo)
                } else {
                    store.statusMessage = "Satu item tidak bisa dibaca dari galeri."
                }
            }
        }
    }
}

// Satu baris transfer ringkas untuk upload dan download: thumbnail,
// nama, fase dan persen, progress tipis, ukuran dan kecepatan, lalu
// aksi ikon di kanan. Fase tidak pernah terpotong label lain.
struct TransferRow: View {
    @EnvironmentObject var store: Store
    let item: VaultItem
    let state: TransferState
    @State private var showCancelConfirm = false

    private var liveItem: VaultItem {
        store.item(id: item.id) ?? item
    }

    private var liveState: TransferState {
        store.transferState(for: liveItem, direction: state.direction) ?? state
    }

    private var phaseColor: Color {
        switch liveState.phase {
        case .failed: return .red
        case .paused, .waitingRateLimit: return .orange
        case .downloadingFromICloud: return .cyan
        case .completed: return .green
        case .waiting, .cancelled: return .secondary
        default: return .blue
        }
    }

    // Detail hanya menggantikan label fase bila isinya lebih berguna,
    // misalnya hitung mundur batas Telegram atau percobaan ulang.
    private var phaseText: String {
        if let detail = liveState.detail, !detail.isEmpty,
           liveState.phase == .waitingRateLimit
            || detail.hasPrefix("Koneksi macet") {
            return detail
        }
        return liveState.phase.label
    }

    var body: some View {
        HStack(spacing: 10) {
            ThumbnailView(item: liveItem)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                Text(liveItem.fileName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Image(systemName: liveState.phase.systemImage)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(phaseColor)
                    Text(phaseText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(phaseColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    if liveState.phase.isActive || liveState.phase.isQueued {
                        Text(liveState.percentText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 34, alignment: .leading)
                    }
                }

                if liveState.phase.isActive || liveState.phase.isQueued
                    || liveState.phase == .failed {
                    ProgressView(value: min(max(liveState.fraction, 0), 1))
                        .tint(phaseColor)
                }

                if let metrics = liveState.metricsLine {
                    Text(metrics)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                if let error = liveState.errorMessage, liveState.phase == .failed {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                if liveState.canRetry {
                    TransferIconButton(systemImage: "arrow.clockwise",
                                       label: "Coba lagi", style: .prominent) {
                        if liveState.direction == .upload {
                            store.retry(liveItem)
                        } else {
                            store.retryDownload(liveItem)
                        }
                    }
                }
                if liveState.canPause {
                    TransferIconButton(systemImage: "pause.fill", label: "Jeda") {
                        store.pauseItem(liveItem)
                    }
                }
                if liveState.canResume {
                    TransferIconButton(systemImage: "play.fill", label: "Lanjutkan",
                                       style: .prominent) {
                        store.resumeItem(liveItem)
                    }
                }
                if liveState.canCancel {
                    TransferIconButton(systemImage: "xmark", label: "Batal",
                                       style: .destructive) {
                        if liveState.direction == .upload {
                            showCancelConfirm = true
                        } else {
                            store.cancelDownload(liveItem)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .confirmationDialog("Batalkan upload ini?",
                            isPresented: $showCancelConfirm,
                            titleVisibility: .visible) {
            Button("Batalkan dan hapus", role: .destructive) {
                store.cancelItem(liveItem)
            }
            Button("Tidak jadi", role: .cancel) {}
        } message: {
            Text("Pesan yang sudah terkirim ke Telegram ikut dihapus. File asli di perangkat tidak disentuh.")
        }
    }
}


// MARK: - Pengaturan

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var showDisconnectConfirm = false
    @State private var cacheText = ""
    @State private var exportURL: URL?
    @State private var showImportPicker = false
    @State private var pendingImport: Store.IndexExport?
    @State private var newBotToken = ""
    @State private var isAddingBot = false
    @State private var botError: String?
    @State private var pendingRemoveBot: BotAccount?

    var body: some View {
        Form {
            storageSection

            Section("Koneksi Telegram") {
                LabeledContent("Bot", value: store.botName.isEmpty ? "-" : store.botName)
                LabeledContent("Channel", value: store.channelTitle.isEmpty ? "-" : store.channelTitle)
                LabeledContent("Channel ID", value: store.channelId)
                LabeledContent("Terbackup", value: "\(store.doneCount) item")
                if store.channelIsPublic {
                    Label("Channel ini publik (punya username). File cadangan sebaiknya di channel privat agar tidak bisa dilihat orang lain.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            Section("Bot Telegram") {
                ForEach(store.bots) { bot in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bot.username)
                            Text(bot.isPrimary ? "Bot utama" : "Bot tambahan")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !bot.isPrimary {
                            Button(role: .destructive) {
                                pendingRemoveBot = bot
                            } label: {
                                Image(systemName: "trash")
                            }
                            .accessibilityLabel("Hapus bot \(bot.username)")
                        }
                    }
                }
                SecureField("Token bot tambahan", text: $newBotToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    addBot()
                } label: {
                    if isAddingBot {
                        ProgressView()
                    } else {
                        Label("Tambah bot", systemImage: "plus.circle")
                    }
                }
                .disabled(isAddingBot || newBotToken.isEmpty)
                if let botError {
                    Text(botError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Text("Bot tambahan harus jadi admin channel yang sama. Upload dirotasi antar bot, jadi batas rate per bot tidak cepat tercapai. Token hanya disimpan di Keychain perangkat ini.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            IndexBackupSection(backup: store.indexBackup)

            Section("Keamanan") {
                Toggle("Kunci app dengan Face ID atau kode sandi", isOn: Binding(
                    get: { store.appLockEnabled },
                    set: { store.setAppLockEnabled($0) }
                ))
                Text("Saat aktif, app terkunci setiap masuk background dan layar privasi menutup isi galeri di app switcher. Kode sandi perangkat selalu bisa dipakai membuka.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    do {
                        exportURL = try store.exportIndexURL()
                    } catch {
                        store.statusMessage = "Gagal membuat ekspor indeks: \(safeErrorText(error))"
                    }
                } label: {
                    Label("Ekspor indeks cadangan", systemImage: "square.and.arrow.up")
                }
                Button {
                    showImportPicker = true
                } label: {
                    Label("Impor indeks cadangan", systemImage: "square.and.arrow.down")
                }
                Text("Bot API tidak bisa membangun ulang daftar file dari riwayat channel, jadi ekspor indeks ini penting sebelum ganti perangkat. File ekspor tidak berisi token bot, tetapi berisi ID pesan dan file Telegram, simpan di tempat aman.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Tampilan Galeri") {
                Stepper(value: Binding(
                    get: { store.gridColumns },
                    set: { store.setGridColumns($0) }
                ), in: 2...6) {
                    Text("\(store.gridColumns) kolom")
                }
                Picker("Jarak antar foto", selection: Binding(
                    get: { store.gridSpacing },
                    set: { store.setGridSpacing($0) }
                )) {
                    Text("Rapat").tag(CGFloat(1))
                    Text("Standar").tag(CGFloat(2))
                    Text("Longgar").tag(CGFloat(4))
                }
                .pickerStyle(.segmented)
                Picker("Tata letak", selection: Binding(
                    get: { store.gridLayoutMosaic },
                    set: { store.setGridLayoutMosaic($0) }
                )) {
                    Text("Kotak").tag(false)
                    Text("Mosaik").tag(true)
                }
                .pickerStyle(.segmented)
                Text("Mosaik menonjolkan satu foto hero per blok, seperti Google Photos: video atau foto portrait menempati lebar 2 kolom dan tinggi 2 baris (3 baris bila sangat portrait), dikelilingi sel kotak yang mengisi grid sampai rapat. Jumlah kolom juga bisa diubah dengan pinch di galeri.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            BackgroundSettings()
            PhotoSettingsSection()
            VideoSettingsSection()
            Section("Upload otomatis") {
                Toggle("Aktif", isOn: Binding(
                    get: { store.autoEnabled },
                    set: { store.setAutoEnabled($0) }
                ))
                Toggle("Sertakan video", isOn: Binding(
                    get: { store.includeVideo },
                    set: { store.setIncludeVideo($0) }
                ))
                .disabled(!store.autoEnabled)
                Toggle("Wi-Fi saja", isOn: Binding(
                    get: { store.wifiOnly },
                    set: { store.setWifiOnly($0) }
                ))
                .disabled(!store.autoEnabled)
                Toggle("Upload juga foto lama yang sudah ada", isOn: Binding(
                    get: { store.backfillOld },
                    set: { store.setBackfillOld($0) }
                ))
                .disabled(!store.autoEnabled)
                Text(store.backfillOld
                     ? "Semua foto dan video di galeri yang belum terbackup akan masuk antrean."
                     : "Hanya foto dan video baru sejak upload otomatis diaktifkan yang masuk antrean.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Toggle("Upload foto burst/menumpuk", isOn: Binding(
                    get: { store.burstStackingEnabled },
                    set: { store.setBurstStackingEnabled($0) }
                ))
                .disabled(!store.autoEnabled)
                Text("Default mati. Saat aktif, foto burst dari Photo Library ditampilkan sebagai satu tumpukan di Galeri dengan badge jumlah, dan mengetuknya membuka isi tumpukan. Upload tetap mengirim tiap foto sebagai item terpisah dengan urutan burst terjaga, dan tidak mengubah item yang sudah terbackup. Opsi ini tidak berlaku untuk foto dari Files atau share sheet yang tidak punya penanda burst.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                photoAuthRow
                Text("iOS menentukan kapan galeri dipindai. Pengiriman yang sudah diserahkan ke iOS bisa berlanjut saat aplikasi ditinggalkan. Jika aplikasi ditutup paksa, buka lagi untuk melanjutkan.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Penyimpanan lokal") {
                NavigationLink {
                    StorageSettings(posters: store.posters)
                } label: {
                    LabeledContent("Kelola penyimpanan", value: cacheText)
                }
                .accessibilityIdentifier("storage.manage")
                Text("Hapus cache tetap menyimpan thumbnail. Pulihkan pratinjau yang hilang di sini.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Batasan yang perlu diketahui") {
                Text("Bot API membatasi upload 50 MB dan unduh 20 MB per dokumen. Karena itu file besar dipecah otomatis per 19 MB ke channel dan digabung lagi saat diunduh, lengkap dengan verifikasi sha256.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Gallery hanya menampilkan item yang diupload dari app ini di perangkat ini. File yang dikirim manual ke channel tidak muncul, karena Bot API tidak bisa membaca riwayat channel.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Batas rate bot Telegram: hindari lebih dari sekitar 1 pesan per detik ke satu chat, 20 pesan per menit ke satu grup, dan sekitar 30 pesan per detik untuk pengiriman massal. Lewat dari itu Telegram membalas HTTP 429 dengan retry_after. Karena semua upload app ini adalah pesan ke channel yang sama, pengiriman diberi jeda minimum 1,1 detik yang naik adaptif saat kena 429, dan respons 429 ditunggu sesuai retry_after lalu dicoba lagi tersebar.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("Putuskan koneksi dan hapus data lokal", role: .destructive) {
                    showDisconnectConfirm = true
                }
            }
        }
        .navigationTitle("Pengaturan")
        .toolbar(.visible, for: .navigationBar)
        .onAppear {
            store.refreshPhotoAuth()
            refreshCache()
            Task { await store.refreshChannelInfo() }
        }
        .sheet(isPresented: Binding(
            get: { exportURL != nil },
            set: { if !$0 { exportURL = nil } }
        )) {
            if let exportURL {
                ActivityView(items: [exportURL])
            }
        }
        .fileImporter(isPresented: $showImportPicker,
                      allowedContentTypes: [.json],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    pendingImport = try store.parseIndexImport(at: url)
                } catch {
                    store.statusMessage = safeErrorText(error)
                }
            case .failure(let error):
                store.statusMessage = "Gagal membuka file indeks: \(safeErrorText(error))"
            }
        }
        .confirmationDialog("Impor indeks cadangan?",
                            isPresented: Binding(
                                get: { pendingImport != nil },
                                set: { if !$0 { pendingImport = nil } }
                            ),
                            titleVisibility: .visible) {
            Button("Gabung dengan indeks sekarang") {
                if let pendingImport { store.applyIndexImport(pendingImport, merge: true) }
                pendingImport = nil
                refreshCache()
            }
            Button("Ganti indeks sekarang", role: .destructive) {
                if let pendingImport { store.applyIndexImport(pendingImport, merge: false) }
                pendingImport = nil
                refreshCache()
            }
            Button("Batal", role: .cancel) { pendingImport = nil }
        } message: {
            if let pendingImport {
                Text("File berisi \(pendingImport.items.count) item dan \(pendingImport.folders.count) folder. Gabung menambahkan yang belum ada. Ganti menimpa indeks sekarang, file di channel Telegram tidak ikut terhapus.")
            }
        }
        .confirmationDialog("Hapus bot ini?",
                            isPresented: Binding(
                                get: { pendingRemoveBot != nil },
                                set: { if !$0 { pendingRemoveBot = nil } }),
                            titleVisibility: .visible) {
            Button("Hapus bot", role: .destructive) {
                if let pendingRemoveBot {
                    store.removeBot(pendingRemoveBot)
                }
                pendingRemoveBot = nil
            }
            Button("Batal", role: .cancel) { pendingRemoveBot = nil }
        } message: {
            if let pendingRemoveBot {
                let affected = store.affectedFileCount(forBot: pendingRemoveBot)
                if affected > 0 {
                    Text("Bot \(pendingRemoveBot.username) masih memiliki \(affected) file terbackup. Tanpa bot ini, file tersebut tidak bisa diunduh atau dihapus dari app sampai bot ditambahkan lagi.")
                } else {
                    Text("Bot \(pendingRemoveBot.username) dihapus dari daftar dan tokennya dihapus dari Keychain.")
                }
            }
        }
        .confirmationDialog("Putuskan koneksi?",
                            isPresented: $showDisconnectConfirm,
                            titleVisibility: .visible) {
            Button("Putuskan dan hapus data lokal", role: .destructive) {
                store.disconnect()
            }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Token, indeks gallery, thumbnail, dan unduhan di perangkat ini dihapus. File yang sudah ada di channel Telegram tetap aman.")
        }
    }

    private func addBot() {
        isAddingBot = true
        botError = nil
        let token = newBotToken
        Task {
            do {
                try await store.addBot(token: token)
                newBotToken = ""
            } catch {
                botError = safeErrorText(error)
                newBotToken = ""
            }
            isAddingBot = false
        }
    }

    private var storageSection: some View {
        Section("Penyimpanan") {
            LabeledContent("Total file", value: "\(store.doneCount)")
            LabeledContent("Total ukuran", value: formatBytes(store.totalDoneBytes))
            ForEach(store.categoryStats) { stat in
                HStack(spacing: 12) {
                    Image(systemName: CategoryStyle.icon(stat.category))
                        .foregroundStyle(CategoryStyle.color(stat.category))
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    Text(stat.category)
                    Spacer()
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.2))
                            Capsule()
                                .fill(CategoryStyle.color(stat.category))
                                .frame(width: max(6, geo.size.width * fraction(stat.bytes)))
                        }
                    }
                    .frame(width: 110, height: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(formatBytes(stat.bytes))
                            .foregroundStyle(.secondary)
                        Text("\(stat.count) file")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(minWidth: 64, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(stat.category), \(stat.count) file, \(formatBytes(stat.bytes))")
            }
            if store.doneCount == 0 {
                Text("Belum ada file terbackup. Rincian per kategori akan muncul di sini.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Galeri", value: "\(store.galleryDoneCount) file, \(formatBytes(store.galleryDoneBytes))")
            LabeledContent("File", value: "\(store.filesDoneCount) file, \(formatBytes(store.filesDoneBytes))")
            LabeledContent("Cache lokal", value: cacheText)
            LabeledContent("Antrean menunggu",
                           value: "\(store.waitingCount) file, \(formatBytes(store.queueBytes))")
            if store.failedCount > 0 {
                LabeledContent("Gagal",
                               value: "\(store.failedCount) file, \(formatBytes(store.failedBytes))")
            }
        }
    }

    private func fraction(_ bytes: Int64) -> CGFloat {
        guard store.totalDoneBytes > 0 else { return 0 }
        return CGFloat(bytes) / CGFloat(store.totalDoneBytes)
    }

    @ViewBuilder
    private var photoAuthRow: some View {
        switch store.photoAuth {
        case .authorized:
            LabeledContent("Izin galeri", value: "Akses penuh")
        case .limited:
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Izin galeri", value: "Terbatas")
                Text("Upload otomatis hanya mencakup foto yang kamu pilih untuk app ini.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                Button("Buka Pengaturan iOS") { openSystemSettings() }
            }
        case .denied, .restricted:
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Izin galeri", value: "Ditolak")
                Text("Upload otomatis tidak bisa memindai galeri tanpa izin.")
                    .font(.footnote)
                    .foregroundStyle(.red)
                Button("Buka Pengaturan iOS") { openSystemSettings() }
            }
        default:
            Button("Minta izin galeri") {
                Task { await store.requestPhotoAccess() }
            }
        }
    }

    private func refreshCache() {
        cacheText = formatBytes(store.storageSnapshot.total)
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

private struct VideoSettingsSection: View {
    @AppStorage("stream.enabled") private var streaming = true
    @AppStorage("stream.showBuffer") private var showBuffer = true
    @AppStorage("stream.prefetch") private var prefetch = 2
    @AppStorage("stream.cache") private var cacheMB = 250
    @AppStorage("stream.resume") private var resume = true

    var body: some View {
        Section {
            Toggle("Streaming video", isOn: $streaming)
            if streaming {
                Toggle("Tampilkan info buffer", isOn: $showBuffer)
                Picker("Muat lebih awal", selection: $prefetch) {
                    Text("Nonaktif").tag(0)
                    Text("1 bagian").tag(1)
                    Text("2 bagian").tag(2)
                }
                Picker("Cache sementara", selection: $cacheMB) {
                    ForEach([80, 150, 250], id: \.self) { size in Text("\(size) MB").tag(size) }
                }
            }
            Toggle("Lanjutkan dari posisi terakhir", isOn: $resume)
        } header: {
            Text("Pemutaran video")
        } footer: {
            Text("Streaming memakai kualitas asli. Memuat bagian berikutnya bisa menambah penggunaan kuota. Cache dilepas saat kamu keluar dari video.")
        }
    }
}

private struct PhotoSettingsSection: View {
    @AppStorage("gallery.autoPhotos") private var automatic = true

    var body: some View {
        Section {
            Toggle("Muat foto dari Telegram", isOn: $automatic)
        } header: {
            Text("Foto dan Live Photo")
        } footer: {
            Text("Saat dibuka, foto hingga 80 MB dimuat otomatis, termasuk video pasangan. Data seluler bisa terpakai. Cache otomatis dibatasi 200 MB. Matikan untuk memuat secara manual.")
        }
    }
}

private struct BackgroundSettings: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var phase
    @AppStorage("backup.activity") private var enabled = true
    @State private var allowed = ActivityAuthorizationInfo().areActivitiesEnabled
    @State private var refresh = UIApplication.shared.backgroundRefreshStatus == .available

    var body: some View {
        Section {
            Toggle("Live Activity cadangan", isOn: $enabled)
                .onChange(of: enabled) { _, _ in
                    store.activityNotice = nil
                    BackupActivity.shared.refresh(store)
                }
            LabeledContent("Penyegaran latar belakang", value: refresh ? "Tersedia" : "Dibatasi")
            if enabled && !allowed {
                Text("Live Activity dinonaktifkan di iOS. Periksa izin aplikasi di Pengaturan.")
            }
            if let notice = store.activityNotice { Text(notice).font(.footnote) }
        } header: {
            Text("Cadangan latar belakang")
        } footer: {
            Text("Mulai pencadangan saat CloudVault terbuka untuk menampilkan progres di Layar Terkunci dan Dynamic Island. Nama file disembunyikan. Persentase dihitung per item.")
        }
        .onChange(of: phase) { _, value in
            if value == .active {
                allowed = ActivityAuthorizationInfo().areActivitiesEnabled
                refresh = UIApplication.shared.backgroundRefreshStatus == .available
            }
        }
    }
}
