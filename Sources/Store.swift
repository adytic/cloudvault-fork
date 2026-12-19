import Foundation
import Photos
import Network
import UIKit
import BackgroundTasks
import CryptoKit
import Combine

@MainActor
final class Store: ObservableObject {
    static let shared = Store()
    let indexBackup = IndexBackup()
    private var foldersLoadFailed = false

    @Published var items: [VaultItem] = [] {
        didSet { refreshStats(); galleryRevision &+= 1 }
    }
    private(set) var galleryRevision = 0
    // Statistik antrean dihitung sekali tiap items berubah (satu lintasan),
    // bukan difilter ulang di setiap body SwiftUI.
    private(set) var waitingCount = 0
    private(set) var pausedCount = 0
    private(set) var doneCount = 0
    private(set) var failedCount = 0
    private(set) var queueClearCount = 0
    private(set) var totalDoneBytes: Int64 = 0
    private(set) var queueBytes: Int64 = 0
    private(set) var failedBytes: Int64 = 0
    private(set) var galleryDoneCount = 0
    private(set) var galleryDoneBytes: Int64 = 0
    private(set) var filesDoneCount = 0
    private(set) var filesDoneBytes: Int64 = 0
    @Published private(set) var isClearingQueue = false
    // Indeks id ke item agar baris UI tidak memindai ribuan item.
    private var itemById: [UUID: VaultItem] = [:]
    func item(id: UUID) -> VaultItem? { itemById[id] }
    @Published var folders: [VaultFolder] = []
    @Published var channelIsPublic = false
    @Published var appLockEnabled = false
    @Published var isConnected = false
    @Published var botName = ""
    // Daftar bot terdaftar, bot utama selalu pertama. Token di Keychain.
    @Published var bots: [BotAccount] = []
    @Published var channelTitle = ""
    @Published var channelId = ""
    @Published var autoEnabled = false
    @Published var wifiOnly = true
    @Published var includeVideo = true
    @Published var backfillOld = false
    @Published private(set) var backupDateRule: BackupDateRule?
    private(set) var filterHeldCount = 0
    private var unknownCaptureDates = Set<UUID>()
    private var countTask: Task<Void, Never>?
    @Published private var skippedOutsideQueue: Set<String>?
    var backupFilter: BackupFilter { BackupFilter(rule: backupDateRule, includeVideo: includeVideo) }
    var skippedMediaCount: Int? {
        guard autoEnabled, backupFilter.active, let skippedOutsideQueue else { return nil }
        return skippedOutsideQueue.count + filterHeldCount
    }
    @Published var photoAuth: PHAuthorizationStatus = .notDetermined
    @Published var isProcessing = false
    @Published var isScanning = false
    // Satu sumber kebenaran status transfer upload dan download.
    // objectWillChange-nya diteruskan ke Store di init, jadi semua
    // layar yang membaca Store ikut diperbarui.
    let transfers = TransferCenter()
    @Published var uploadPaused = false
    @Published var gridColumns = 5
    // Jarak antar sel grid galeri dalam poin, dan tata letak grid.
    @Published var gridSpacing: CGFloat = 1
    @Published var gridLayoutMosaic = false
    // Default mati: foto burst tetap tampil dan terupload satu per satu.
    @Published var burstStackingEnabled = false
    @Published var statusMessage: String?

    private let defaults = UserDefaults.standard
    private var monitor: NWPathMonitor?
    private(set) var isOnWifi = false
    private(set) var isOnline = true
    // Maksimal 3 item diproses bersamaan; transfer sendDocument-nya sendiri
    // dibatasi gerbang global SendGate (3 bersamaan, awal berjarak 1,1 detik).
    private var activeItemTasks: [UUID: Task<Void, Never>] = [:]
    private let sendGate = BotSendGate()
    private var clearingItemIds: Set<UUID> = []
    // Item auto yang dihapus dari antrean pada sesi ini tidak langsung
    // diantrekan ulang oleh pemindaian berikutnya di sesi yang sama.
    private var sessionExcludedLocalIds: Set<String> = []
    private var individuallyPausedIds: Set<UUID> = []
    private var cancelRequestedIds: Set<UUID> = []
    private var deletingItemIds: Set<UUID> = []
    private var stopRequested = false
    private var retryNotBefore: [UUID: Date] = [:]
    // Hash yang sedang diupload item lain, agar file sama tidak terupload dobel.
    private var hashClaims: [String: UUID] = [:]
    // Tugas unduhan yang sedang berjalan per item. Semua pemanggil
    // (viewer, file manager, simpan, bagikan) berbagi tugas yang sama.
    private var downloadTasks: [UUID: Task<URL, Error>] = [:]
    private let downloadGate = DownloadGate()
    let posters = PosterLoader()
    @Published var posterRevision = 0
    @Published var networkRevision = 0
    private var previewUse: [UUID: Date] = [:]
    private var visiblePhotos = Set<UUID>()
    #if DEBUG && targetEnvironment(simulator)
    var fixtureDocuments = [String: Data]()
    #endif
    private var transfersCancellable: AnyCancellable?

    private var observer: PhotoChangeObserver?
    private var autoActivatedAt: Date?
    // Bila indeks ada tetapi gagal dibaca (mis. perangkat terkunci dan file
    // protection lengkap), jangan pernah menimpanya dengan indeks kosong.
    private var indexLoadFailed = false

    var token: String? { KeychainStore.loadToken() }
    var api: TelegramAPI? { token.map { TelegramAPI(token: $0) } }

    var primaryBot: BotAccount? { bots.first(where: { $0.isPrimary }) ?? bots.first }

    // API untuk bot pemilik. botId kosong berarti bot utama (indeks lama).
    func ownerAPI(forBotId botId: String?) -> TelegramAPI? {
        guard let botId, botId != primaryBot?.id else { return api }
        guard let bot = bots.first(where: { $0.id == botId }),
              let botToken = KeychainStore.loadToken(
                accountName: KeychainStore.accountName(
                    forBotId: bot.id, isPrimary: bot.isPrimary))
        else { return nil }
        return TelegramAPI(token: botToken)
    }

    func botUsername(forBotId botId: String?, recorded: String?) -> String {
        if let recorded, !recorded.isEmpty { return recorded }
        if let botId, let bot = bots.first(where: { $0.id == botId }) {
            return bot.username
        }
        return botName.isEmpty ? "bot utama" : botName
    }

    // Pesan jelas bila bot pemilik file sudah tidak terdaftar.
    func missingBotMessage(botId: String?, recordedUsername: String?) -> String {
        let name = botUsername(forBotId: botId, recorded: recordedUsername)
        return "File ini dikirim oleh bot \(name) yang sudah tidak terdaftar. Tambahkan lagi bot itu di Pengaturan untuk mengunduh atau menghapusnya."
    }

    private func persistBots() {
        if let data = try? JSONEncoder().encode(bots) {
            defaults.set(data, forKey: "botAccounts")
        }
    }

    private func loadBots() {
        if let data = defaults.data(forKey: "botAccounts"),
           let decoded = try? JSONDecoder().decode([BotAccount].self, from: data),
           !decoded.isEmpty {
            bots = decoded
        } else if token != nil {
            // Pengguna lama: bot yang sudah ada jadi bot utama pertama.
            bots = [BotAccount(
                id: "primary",
                username: botName.isEmpty ? "Bot utama" : botName,
                isPrimary: true)]
            persistBots()
        }
    }

    // Jumlah file yang potongannya dimiliki bot ini, untuk peringatan
    // sebelum bot tambahan dihapus.
    func affectedFileCount(forBot bot: BotAccount) -> Int {
        items.filter { item in
            item.botId == bot.id
                || (item.parts ?? []).contains { $0.botId == bot.id }
                || item.livePhoto?.botId == bot.id
                || (item.livePhoto?.parts ?? []).contains { $0.botId == bot.id }
        }.count
    }

    func addBot(token rawToken: String, expectedBot: Int64? = nil,
                expectedChannel: Int64? = nil) async throws {
        let cleanToken = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else {
            throw VaultError.message("Token bot masih kosong.")
        }
        guard isConnected, !channelId.isEmpty else {
            throw VaultError.message("Hubungkan bot utama dan channel dulu.")
        }
        let originalChannel = channelId
        let originalBot = primaryBot?.id
        let candidate = TelegramAPI(token: cleanToken)
        let me = try await candidate.getMe()
        if let expectedBot, me.id != expectedBot {
            throw VaultError.message("Token ini milik bot lain. Masukkan token bot \(expectedBot).")
        }
        let username = me.username.map { "@\($0)" } ?? (me.firstName ?? "Bot")
        let botId = String(me.id)
        guard !bots.contains(where: { $0.id == botId || $0.username == username }) else {
            throw VaultError.message("Bot \(username) sudah terdaftar.")
        }
        let chat = try await candidate.getChat(chatId: originalChannel)
        if let expectedChannel, chat.id != expectedChannel {
            throw VaultError.message("Channel aktif tidak sesuai dengan cadangan.")
        }
        let status = try await candidate.getChatMemberStatus(
            chatId: String(chat.id), userId: me.id)
        guard status == "administrator" || status == "creator" else {
            throw VaultError.message(
                "Bot \(username) belum jadi admin channel \(channelTitle). Jadikan bot itu admin channel dulu, lalu coba lagi.")
        }
        try Task.checkCancellation()
        guard isConnected, channelId == originalChannel, primaryBot?.id == originalBot,
              !bots.contains(where: { $0.id == botId || $0.username == username }) else {
            throw VaultError.message("Koneksi atau daftar bot berubah. Coba lagi.")
        }
        let account = KeychainStore.accountName(forBotId: botId, isPrimary: false)
        if KeychainStore.loadToken(accountName: account) != cleanToken {
            KeychainStore.saveToken(cleanToken, accountName: account)
        }
        guard KeychainStore.loadToken(accountName: account) == cleanToken else {
            throw VaultError.message("Token bot tambahan tidak dapat disimpan.")
        }
        bots.append(BotAccount(id: botId, username: username, isPrimary: false))
        persistBots()
        if expectedBot == nil {
            statusMessage = "Bot \(username) ditambahkan. Upload kini dirotasi antar \(bots.count) bot."
        }
    }

    func removeBot(_ bot: BotAccount) {
        guard !bot.isPrimary else { return }
        KeychainStore.deleteToken(
            accountName: KeychainStore.accountName(forBotId: bot.id, isPrimary: false))
        bots.removeAll { $0.id == bot.id }
        persistBots()
        statusMessage = "Bot \(bot.username) dihapus dari daftar."
    }

    var hasActiveQueue: Bool { waitingCount > 0 || failedCount > 0 }
    var remainingCount: Int { waitingCount }
    // Ring progress jujur: byte terbackup terhadap byte terbackup + antrean aktif.
    var backupProgress: Double {
        let total = totalDoneBytes + queueBytes
        guard total > 0 else { return doneCount > 0 ? 1 : 0 }
        // Byte yang sedang terkirim ikut dihitung agar ring bergerak halus
        // walau beberapa transfer berjalan bersamaan.
        let inFlight = activeItemTasks.keys.reduce(Int64(0)) { sum, id in
            let sent = transfers.transferredBytes(itemId: id, direction: .upload)
            let cap = transfers.state(itemId: id, direction: .upload)?.totalBytes ?? sent
            return sum + min(sent, cap)
        }
        return min(1, Double(totalDoneBytes + inFlight) / Double(total))
    }

    // MARK: Statistik penyimpanan
    var doneItems: [VaultItem] { items.filter { $0.status == .done } }
    var queueItems: [VaultItem] { items.filter { [.waiting, .uploading, .paused].contains($0.status) && !heldByBackupFilter($0) } }
    var failedItems: [VaultItem] { items.filter { $0.status == .failed && !heldByBackupFilter($0) } }

    private func refreshStats() {
        var waiting = 0, paused = 0, done = 0, failed = 0, clear = 0, held = 0
        var doneBytes: Int64 = 0, qBytes: Int64 = 0, fBytes: Int64 = 0
        var gCount = 0, fCount = 0
        var gBytes: Int64 = 0, fileBytes: Int64 = 0
        for item in items {
            if heldByBackupFilter(item) { held += 1; continue }
            switch item.status {
            case .waiting, .uploading:
                waiting += 1; clear += 1; qBytes += item.fileSize
            case .paused:
                waiting += 1; paused += 1; clear += 1; qBytes += item.fileSize
            case .failed:
                failed += 1; clear += 1; fBytes += item.fileSize
            case .done:
                done += 1; doneBytes += item.fileSize
                if item.isGalleryOrigin { gCount += 1; gBytes += item.fileSize }
                else { fCount += 1; fileBytes += item.fileSize }
            case .skipped, .cancelled:
                break
            }
        }
        itemById = Dictionary(items.map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        filterHeldCount = held
        waitingCount = waiting; pausedCount = paused
        doneCount = done; failedCount = failed; queueClearCount = clear
        totalDoneBytes = doneBytes; queueBytes = qBytes; failedBytes = fBytes
        galleryDoneCount = gCount; galleryDoneBytes = gBytes
        filesDoneCount = fCount; filesDoneBytes = fileBytes
    }

    struct CategoryStat: Identifiable {
        let category: String
        let count: Int
        let bytes: Int64
        var id: String { category }
    }

    var categoryStats: [CategoryStat] {
        var totals: [String: (count: Int, bytes: Int64)] = [:]
        for item in items where item.status == .done {
            var entry = totals[item.category] ?? (0, 0)
            entry.count += 1
            entry.bytes += item.fileSize
            totals[item.category] = entry
        }
        return ["Videos", "Images", "Audio", "PDFs", "Documents", "Archives"]
            .compactMap { category in
                guard let entry = totals[category] else { return nil }
                return CategoryStat(category: category, count: entry.count,
                                    bytes: entry.bytes)
            }
    }

    private init() {
        channelId = defaults.string(forKey: "channelId") ?? ""
        channelTitle = defaults.string(forKey: "channelTitle") ?? ""
        botName = defaults.string(forKey: "botName") ?? ""
        autoEnabled = defaults.bool(forKey: "autoEnabled")
        wifiOnly = defaults.object(forKey: "wifiOnly") as? Bool ?? true
        includeVideo = defaults.object(forKey: "includeVideo") as? Bool ?? true
        backfillOld = defaults.bool(forKey: "backfillOld")
        backupDateRule = BackupDateRule.load(from: defaults)
        gridColumns = min(6, max(2, defaults.object(forKey: "gridColumns") as? Int ?? 5))
        gridSpacing = CGFloat(defaults.object(forKey: "gridSpacing") as? Double ?? 1)
        gridLayoutMosaic = defaults.bool(forKey: "gridLayoutMosaic")
        burstStackingEnabled = defaults.bool(forKey: "burstStackingEnabled")
        channelIsPublic = defaults.bool(forKey: "channelIsPublic")
        appLockEnabled = defaults.bool(forKey: "appLockEnabled")
        uploadPaused = defaults.bool(forKey: "uploadPaused")
        individuallyPausedIds = Set((defaults.stringArray(forKey: "individuallyPausedIds") ?? [])
            .compactMap { UUID(uuidString: $0) })
        if let stamp = defaults.object(forKey: "autoActivatedAt") as? Date {
            autoActivatedAt = stamp
        }
        transfersCancellable = transfers.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
        KeychainStore.migrateAccessibility()
        isConnected = token != nil && !channelId.isEmpty
        loadBots()
        photoAuth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        loadIndex()
        loadFolders()
        expireTrash()
        startNetworkMonitor()
        if autoEnabled && isConnected {
            registerPhotoObserver()
        }
        // Item yang tertinggal di status uploading saat app ditutup kembali menunggu.
        // Item lama yang dilewati karena di atas 50 MB kini bisa dipecah per
        // 19 MB, jadi dikembalikan menunggu bila sumbernya masih ada.
        var changed = false
        for index in items.indices {
            if items[index].origin == nil {
                items[index].origin = items[index].effectiveOrigin
                changed = true
            }
            if items[index].status == .uploading {
                items[index].status = .waiting
                changed = true
            } else if items[index].status == .skipped,
                      items[index].localIdentifier != nil || items[index].stagedFileURL != nil {
                items[index].status = .waiting
                items[index].errorMessage = nil
                items[index].retryCount = 0
                changed = true
            }
        }
        if changed { saveIndex() }
        seedUploadTransferStates()
        importShareInbox()
    }

    // Status transfer awal untuk antrean yang bertahan dari sesi
    // sebelumnya, agar tab Transfer langsung menampilkannya.
    private func seedUploadTransferStates() {
        // Batch: ribuan item antrean tidak boleh mempublikasikan state
        // satu per satu saat app dibuka.
        var seeds: [(item: VaultItem, phase: TransferPhase)] = []
        for item in items {
            switch item.status {
            case .waiting, .uploading: seeds.append((item, .waiting))
            case .paused: seeds.append((item, .paused))
            case .failed: seeds.append((item, .failed))
            case .done, .skipped, .cancelled: break
            }
        }
        transfers.beginMany(seeds.map {
            (itemId: $0.item.id, direction: .upload, phase: $0.phase,
             totalBytes: $0.item.fileSize,
             partCount: max($0.item.partCount, 1),
             errorMessage: $0.phase == .failed
                ? ($0.item.errorMessage ?? "Upload gagal.") : nil,
             partBytes: Dictionary(
                uniqueKeysWithValues: ($0.item.parts ?? []).map { ($0.index, $0.size) }))
        })
    }

    // Status transfer untuk UI: dari pusat transfer bila ada, selain
    // itu disintesis dari status item agar baris antrean lama tetap
    // tampil sebelum mesin transfer menyentuhnya.
    func transferState(for item: VaultItem,
                       direction: TransferDirection) -> TransferState? {
        if let state = transfers.state(itemId: item.id, direction: direction) {
            return state
        }
        guard direction == .upload else { return nil }
        let phase: TransferPhase
        switch item.status {
        case .waiting: phase = .waiting
        case .uploading: phase = .uploading
        case .paused: phase = .paused
        case .failed: phase = .failed
        case .done: phase = .completed
        case .skipped, .cancelled: return nil
        }
        var state = TransferState(itemId: item.id, direction: .upload, phase: phase)
        state.totalBytes = item.fileSize
        state.transferredBytes = (item.parts ?? []).reduce(0) { $0 + $1.size }
        state.fraction = item.fileSize > 0
            ? Double(state.transferredBytes) / Double(item.fileSize) : 0
        state.errorMessage = item.errorMessage
        state.partCount = max(item.partCount, 1)
        return state
    }

    var activeDownloadCount: Int {
        transfers.activeStates.filter { $0.direction == .download }.count
    }
    var failedDownloadCount: Int {
        transfers.failedStates.filter { $0.direction == .download }.count
    }
    var hasActiveTransfers: Bool {
        hasActiveQueue || activeDownloadCount > 0 || failedDownloadCount > 0
    }

    // MARK: Indeks

    private func loadIndex() {
        let url = LocalFiles.indexURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([VaultItem].self, from: data) else {
            indexLoadFailed = true
            return
        }
        items = decoded
        indexLoadFailed = false
        LocalFiles.protect(url)
    }

    @discardableResult
    func saveIndex() -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        if !fixtureDocuments.isEmpty { return false }
        #endif
        guard !indexLoadFailed else { return false }
        guard let data = try? JSONEncoder().encode(items) else { return false }
        do {
            try data.write(to: LocalFiles.indexURL, options: [.atomic, .completeFileProtection])
        } catch {
            statusMessage = "Gagal menyimpan indeks lokal. Periksa ruang perangkat."
            return false
        }
        indexBackup.changed(self)
        return true
    }

    private func loadFolders() {
        let url = LocalFiles.foldersURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([VaultFolder].self, from: data) else {
            foldersLoadFailed = true
            return
        }
        folders = decoded
        LocalFiles.protect(url)
        writeFolderSnapshot()
    }

    func saveFolders() {
        guard !foldersLoadFailed else { return }
        indexBackup.changed(self)
        guard let data = try? JSONEncoder().encode(folders) else { return }
        try? data.write(to: LocalFiles.foldersURL, options: [.atomic, .completeFileProtection])
        writeFolderSnapshot()
    }

    // Snapshot folder untuk Share Extension, disimpan ke container
    // App Group. Bila container tidak tersedia, diam saja: app utama
    // tetap jalan, extension yang menampilkan pesan jujur.
    private func writeFolderSnapshot() {
        ShareInbox.writeFolderSnapshot(folders.map {
            ShareInbox.FolderSnapshot(id: $0.id, name: $0.name, parentId: $0.parentId)
        })
    }

    // MARK: Folder virtual

    func folderName(_ id: UUID?) -> String {
        guard let id else { return "Beranda" }
        return folders.first(where: { $0.id == id })?.name ?? "Beranda"
    }

    func breadcrumb(for folderId: UUID?) -> String {
        var names: [String] = []
        var current = folderId
        var guardCount = 0
        while let id = current, guardCount < 32 {
            guard let folder = folders.first(where: { $0.id == id }) else { break }
            names.insert(folder.name, at: 0)
            current = folder.parentId
            guardCount += 1
        }
        return (["Beranda"] + names).joined(separator: " / ")
    }

    @discardableResult
    func createFolder(name: String, parentId: UUID?) -> VaultFolder? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            statusMessage = "Nama folder masih kosong."
            return nil
        }
        let folder = VaultFolder(name: clean, parentId: parentId)
        folders.append(folder)
        saveFolders()
        return folder
    }

    func renameFolder(_ folder: VaultFolder, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].name = clean
        saveFolders()
    }

    func deleteFolder(_ folder: VaultFolder) {
        // Item dan subfolder pindah ke Beranda, file tidak ikut terhapus.
        for index in items.indices where items[index].folderId == folder.id {
            items[index].folderId = nil
        }
        for index in folders.indices where folders[index].parentId == folder.id {
            folders[index].parentId = nil
        }
        folders.removeAll { $0.id == folder.id }
        saveIndex()
        saveFolders()
    }

    func moveItem(_ item: VaultItem, to folderId: UUID?) {
        var copy = item
        copy.folderId = folderId
        update(copy)
    }

    func renameItem(_ item: VaultItem, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var copy = item
        copy.fileName = clean
        update(copy)
    }

    func toggleStar(_ item: VaultItem) {
        var copy = item
        copy.isStarred = !(copy.isStarred ?? false)
        update(copy)
    }

    func setAppLockEnabled(_ enabled: Bool) {
        appLockEnabled = enabled
        defaults.set(enabled, forKey: "appLockEnabled")
    }

    // MARK: Ekspor dan impor indeks

    struct IndexExport: Codable {
        var version: Int = 1
        var exportedAt: Date = Date()
        var channelTitle: String?
        var items: [VaultItem]
        var folders: [VaultFolder]

        static func parse(_ data: Data) throws -> Self {
            let decoded: Self
            do { decoded = try JSONDecoder().decode(Self.self, from: data) }
            catch {
                throw VaultError.message("JSON tidak sesuai dengan ekspor indeks CloudVault Fork. Pilih berkas hasil Ekspor indeks cadangan.")
            }
            guard decoded.version == 1,
                  Set(decoded.items.map(\.id)).count == decoded.items.count,
                  Set(decoded.folders.map(\.id)).count == decoded.folders.count,
                  decoded.items.allSatisfy({ !$0.fileName.isEmpty && $0.fileSize >= 0 }) else {
                throw VaultError.message("Versi indeks belum didukung atau data item tidak valid.")
            }
            return decoded
        }
    }

    func snapshotForBackup() throws -> IndexExport {
        guard !indexLoadFailed, !foldersLoadFailed else {
            throw VaultError.message("Indeks lokal tidak terbaca. Pencadangan ditunda.")
        }
        var ready = items.filter { $0.status == .done }
        for i in ready.indices {
            ready[i].thumbnailName = nil
            ready[i].downloadedName = nil
            ready[i].livePhoto?.downloadedName = nil
            ready[i].errorMessage = nil
        }
        return IndexExport(channelTitle: channelTitle, items: ready, folders: folders)
    }

    func exportIndexURL() throws -> URL {
        // Ekspor sengaja tanpa token bot dan tanpa channel ID.
        let payload = IndexExport(channelTitle: channelTitle.isEmpty ? nil : channelTitle,
                                  items: items, folders: folders)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)
        let stamp = Date().formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CloudVaultFork-indeks-\(stamp).json")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    func applyIndexImport(_ payload: IndexExport, merge: Bool,
                          staged: [UUID: URL] = [:]) throws -> String {
        guard !indexLoadFailed, !foldersLoadFailed, UIApplication.shared.isProtectedDataAvailable else {
            throw VaultError.message("Indeks lokal belum terbaca. Buka kunci perangkat dan coba lagi.")
        }
        guard activeItemTasks.isEmpty, downloadTasks.isEmpty, !BackupTransport.shared.hasRestored,
              !isProcessing, !isScanning, !indexBackup.busy, !isClearingQueue, deletingItemIds.isEmpty else {
            throw VaultError.message("Jeda unggahan atau tunggu hingga transfer dan pemindaian selesai, lalu ketuk lagi.")
        }
        guard !payload.items.isEmpty || !payload.folders.isEmpty else {
            throw VaultError.message("Cadangan kosong. Pilih versi lain.")
        }

        var next = merge ? items : []
        var nextFolders = merge ? folders : []
        let before = next.count, beforeFolders = nextFolders.count
        let knownIds = Set(next.map(\.id))
        let knownHashes = Set(next.compactMap { $0.sha256 })
        let knownFiles = Set(next.compactMap { $0.telegramFileId })
        let knownFolders = Set(nextFolders.map(\.id))
        nextFolders += payload.folders.filter { !knownFolders.contains($0.id) }
        let validFolders = Set(nextFolders.map(\.id))
        for var item in payload.items where !knownIds.contains(item.id) {
            if let hash = item.sha256, knownHashes.contains(hash) { continue }
            if let file = item.telegramFileId, knownFiles.contains(file) { continue }
            if let folder = item.folderId, !validFolders.contains(folder) { item.folderId = nil }
            // Paths in an exported index refer to another installation.
            item.thumbnailName = nil
            item.downloadedName = nil
            item.livePhoto?.downloadedName = nil
            if item.status == .uploading || item.status == .waiting { item.status = .paused }
            if item.origin == nil { item.origin = item.effectiveOrigin }
            next.append(item)
        }
        let added = next.count - before, addedFolders = nextFolders.count - beforeFolders
        var installed: [URL] = []
        var committed = false
        defer {
            if !committed { for url in installed { try? FileManager.default.removeItem(at: url) } }
        }
        if !staged.isEmpty {
            let directory = LocalFiles.thumbsDir
            let originals = Dictionary(uniqueKeysWithValues: payload.items.map { ($0.id, $0) })
            for i in next.indices {
                let item = next[i]
                guard let source = staged[item.id], item.deletedAt == nil, item.kind != .file,
                      let original = originals[item.id], item.kind == original.kind,
                      item.sha256 == original.sha256, item.telegramFileId == original.telegramFileId else { continue }
                let name = item.id.uuidString + ".jpg"
                let target = directory.appendingPathComponent(name)
                // Do not overwrite thumbnails generated since the preview was opened.
                do {
                    try FileManager.default.moveItem(at: source, to: target)
                    installed.append(target)
                    next[i].thumbnailName = name
                } catch { continue }
            }
        }
        if added == 0 && addedFolders == 0 && installed.isEmpty { return "Semua item dan folder sudah ada di indeks lokal." }

        // Report success only after both protected files have been written.
        let encoder = JSONEncoder()
        let itemData = try encoder.encode(next)
        let folderData = try encoder.encode(nextFolders)
        let previousFolders = try encoder.encode(folders)
        let options: Data.WritingOptions = [.atomic, .completeFileProtection]
        try folderData.write(to: LocalFiles.foldersURL, options: options)
        do {
            try itemData.write(to: LocalFiles.indexURL, options: options)
        } catch {
            try previousFolders.write(to: LocalFiles.foldersURL, options: options)
            throw error
        }
        committed = true
        invalidatePosters()
        folders = nextFolders
        items = next
        writeFolderSnapshot()
        indexBackup.changed(self)
        let previews = installed.isEmpty ? "" : " \(installed.count) thumbnail dipulihkan."
        return "\(added) item dan \(addedFolders) folder dipulihkan." + previews + " Buka Galeri atau File untuk memeriksanya."
    }

    func update(_ item: VaultItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            var latest = item
            latest.deletedAt = items[index].deletedAt
            items[index] = latest
            saveIndex()
        }
    }

    // MARK: Jaringan

    private func startNetworkMonitor() {
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                let wasReady = self.isOnline && self.isOnWifi
                self.isOnline = path.status == .satisfied
                self.isOnWifi = path.usesInterfaceType(.wifi)
                if !wasReady && self.isOnline && self.isOnWifi { self.networkRevision &+= 1 }
                if self.isOnline {
                    self.processQueue()
                    self.indexBackup.resume(self)
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "cloudvaultfork.network"))
    }

    // MARK: Setup dan disconnect

    func connect(token rawToken: String, channelId rawChannelId: String) async throws {
        let cleanToken = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanChannel = rawChannelId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { throw VaultError.message("Token bot masih kosong.") }
        guard !cleanChannel.isEmpty else { throw VaultError.message("Channel ID masih kosong.") }
        let candidate = TelegramAPI(token: cleanToken)
        let me = try await candidate.getMe()
        let chat = try await candidate.getChat(chatId: cleanChannel)
        KeychainStore.saveToken(cleanToken)
        let primaryUsername = me.username.map { "@\($0)" } ?? (me.firstName ?? "Bot")
        bots = [BotAccount(id: String(me.id), username: primaryUsername,
                           isPrimary: true)]
            + bots.filter { !$0.isPrimary }
        persistBots()
        channelId = cleanChannel
        channelTitle = chat.title ?? "Channel \(chat.id)"
        botName = me.username.map { "@\($0)" } ?? (me.firstName ?? "Bot")
        defaults.set(channelId, forKey: "channelId")
        defaults.set(channelTitle, forKey: "channelTitle")
        defaults.set(botName, forKey: "botName")
        channelIsPublic = chat.username != nil
        defaults.set(channelIsPublic, forKey: "channelIsPublic")
        isConnected = true
        if channelIsPublic {
            statusMessage = "Peringatan: channel ini publik (punya username @\(chat.username ?? "")). File cadangan sebaiknya disimpan di channel privat agar tidak bisa dilihat orang lain."
        }
    }

    func refreshChannelInfo() async {
        guard isConnected, let api, !channelId.isEmpty else { return }
        guard let chat = try? await api.getChat(chatId: channelId) else { return }
        if let title = chat.title, !title.isEmpty {
            channelTitle = title
            defaults.set(channelTitle, forKey: "channelTitle")
        }
        channelIsPublic = chat.username != nil
        defaults.set(channelIsPublic, forKey: "channelIsPublic")
    }

    func disconnect() {
        invalidatePosters()
        try? FileManager.default.removeItem(at: receiptFolder)
        BackupTransport.shared.cancelRestored()
        indexBackup.stop()
        foldersLoadFailed = false
        uploadPaused = false
        defaults.removeObject(forKey: "uploadPaused")
        individuallyPausedIds = []
        defaults.removeObject(forKey: "individuallyPausedIds")
        for task in activeItemTasks.values { task.cancel() }
        for task in downloadTasks.values { task.cancel() }
        downloadTasks = [:]
        transfers.removeAll()
        cancelRequestedIds = []
        isProcessing = false
        setAutoEnabled(false)
        for bot in bots where !bot.isPrimary {
            KeychainStore.deleteToken(
                accountName: KeychainStore.accountName(
                    forBotId: bot.id, isPrimary: false))
        }
        bots = []
        defaults.removeObject(forKey: "botAccounts")
        KeychainStore.deleteToken()
        channelId = ""
        channelTitle = ""
        botName = ""
        channelIsPublic = false
        for key in ["channelId", "channelTitle", "botName", "channelIsPublic"] {
            defaults.removeObject(forKey: key)
        }
        items = []
        folders = []
        indexLoadFailed = false
        saveIndex()
        saveFolders()
        LocalFiles.clearDirectory(LocalFiles.thumbsDir)
        LocalFiles.clearDirectory(LocalFiles.downloadsDir)
        isConnected = false
    }

    // MARK: Pengaturan auto-upload

    func setAutoEnabled(_ enabled: Bool) {
        resetSkippedCount()
        autoEnabled = enabled
        defaults.set(enabled, forKey: "autoEnabled")
        if enabled {
            if autoActivatedAt == nil {
                autoActivatedAt = Date()
                defaults.set(autoActivatedAt, forKey: "autoActivatedAt")
            }
            registerPhotoObserver()
            BackgroundScheduler.schedule()
            Task {
                await requestPhotoAccess()
                await scanPhotoLibrary()
                processQueue()
            }
        } else {
            unregisterPhotoObserver()
        }
    }

    func setWifiOnly(_ value: Bool) {
        wifiOnly = value
        defaults.set(value, forKey: "wifiOnly")
        if !value { processQueue() }
    }

    func setIncludeVideo(_ value: Bool) {
        includeVideo = value
        defaults.set(value, forKey: "includeVideo")
        filtersChanged()
    }

    func setBackupDateRule(_ rule: BackupDateRule) {
        guard backupDateRule != rule else { return }
        rule.save(to: defaults)
        backupDateRule = rule
        filtersChanged()
    }

    private func filtersChanged() {
        resetSkippedCount()
        refreshStats()
        BackupActivity.shared.refresh(self)
        guard autoEnabled else { return }
        Task {
            await scanPhotoLibrary()
            processQueue()
        }
    }

    // A held item stays in the index with all its uploaded parts. Expanding
    // the date range releases it without re-enqueuing a duplicate asset.
    private func pendingAutomatic(_ item: VaultItem) -> Bool {
        item.source == "auto" && (item.status == .waiting || item.status == .paused || item.status == .failed)
    }

    func heldByBackupFilter(_ item: VaultItem) -> Bool {
        pendingAutomatic(item) && backupFilter.excludes(video: item.kind == .video,
            created: unknownCaptureDates.contains(item.id) ? nil : item.createdAt)
    }

    // Refresh known assets independently of the date predicate. Edits in Photos
    // can move a queued asset across the boundary in either direction.
    private func refreshPendingDates() {
        let pending = items.indices.filter { pendingAutomatic(items[$0]) && items[$0].localIdentifier != nil }
        guard !pending.isEmpty else { unknownCaptureDates.removeAll(); return }
        let ids = pending.compactMap { items[$0].localIdentifier }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var dates = [String: Date]()
        var undated = Set<String>()
        assets.enumerateObjects { asset, _, _ in
            if let date = asset.creationDate { dates[asset.localIdentifier] = date }
            else { undated.insert(asset.localIdentifier) }
        }
        applyPendingDates(pending, dates: dates, undated: undated)
    }

    private func applyPendingDates(_ pending: [Int], dates: [String: Date], undated: Set<String>, persist: Bool = true) {
        var next = items
        var changed = false
        var missing = Set<UUID>()
        for i in pending {
            guard let id = next[i].localIdentifier else { continue }
            if undated.contains(id) { missing.insert(next[i].id) }
            guard let date = dates[id], date != next[i].createdAt else { continue }
            next[i].createdAt = date
            next[i].metadata?.captureDate = date
            changed = true
        }
        unknownCaptureDates = missing
        if changed {
            items = next
            if persist { saveIndex() }
        } else {
            refreshStats()
        }
    }

    #if DEBUG
    // Run on the empty simulator fixture only, without writing a vault index.
    func checkBackupFilterFixture() {
        precondition(items.isEmpty && !isConnected)
        let previous = (includeVideo, backupDateRule, autoEnabled)
        let rule = BackupDateRule(after: Date())
        includeVideo = false
        backupDateRule = rule
        autoEnabled = true
        let video = VaultItem(localIdentifier: "v", fileName: "v.mov", kind: .video, createdAt: rule.day, source: "auto")
        var photo = VaultItem(localIdentifier: "p", fileName: "p.jpg", kind: .photo, createdAt: rule.day, source: "auto")
        var manual = video
        manual.id = UUID()
        manual.localIdentifier = "m"
        manual.source = "manual"
        items = [video, photo, manual]
        skippedOutsideQueue = ["outside"]
        precondition(skippedMediaCount == 3 && queueItems.map { $0.id } == [manual.id])
        applyPendingDates([0, 1], dates: ["v": rule.start, "p": rule.start], undated: [], persist: false)
        precondition(filterHeldCount == 1 && waitingCount == 2 && items[1].createdAt == rule.start)
        applyPendingDates([0, 1], dates: ["p": rule.day], undated: [], persist: false)
        precondition(filterHeldCount == 2 && waitingCount == 1)
        backupDateRule = nil
        refreshStats()
        precondition(filterHeldCount == 1 && heldByBackupFilter(items[0]))
        photo.status = .done
        precondition(!heldByBackupFilter(photo))
        items = []
        skippedOutsideQueue = nil
        (includeVideo, backupDateRule, autoEnabled) = previous
    }
    #endif

    private func resetSkippedCount() {
        countTask?.cancel()
        countTask = nil
        skippedOutsideQueue = nil
    }

    // Count unique Photos identifiers off the main thread, without exporting
    // originals. Queue entries are counted separately as their status changes.
    private func countSkippedMedia() {
        countTask?.cancel()
        let filter = backupFilter
        guard filter.active else { skippedOutsideQueue = nil; return }
        countTask = Task { [weak self] in
            let worker = Task.detached(priority: .utility) { () -> Set<String> in
                let options = PHFetchOptions()
                options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                    PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
                let assets = PHAsset.fetchAssets(with: options)
                var ids = Set<String>()
                assets.enumerateObjects { asset, _, stop in
                    if Task.isCancelled { stop.pointee = true; return }
                    if filter.excludes(video: asset.mediaType == .video, created: asset.creationDate) {
                        ids.insert(asset.localIdentifier)
                    }
                }
                return ids
            }
            var ids = await withTaskCancellationHandler(operation: { await worker.value },
                                                        onCancel: { worker.cancel() })
            guard !Task.isCancelled, let self, self.autoEnabled, self.backupFilter == filter else { return }
            for item in self.items where item.isGalleryOrigin {
                if let id = item.localIdentifier { ids.remove(id) }
            }
            ids.subtract(self.defaults.stringArray(forKey: self.exclusionsKey) ?? [])
            ids.subtract(self.sessionExcludedLocalIds)
            self.skippedOutsideQueue = ids
        }
    }

    func setBackfillOld(_ value: Bool) {
        backfillOld = value
        defaults.set(value, forKey: "backfillOld")
        if value && autoEnabled {
            Task { await scanPhotoLibrary(); processQueue() }
        }
    }

    func setGridColumns(_ value: Int) {
        gridColumns = min(6, max(2, value))
        defaults.set(gridColumns, forKey: "gridColumns")
    }

    func setGridSpacing(_ value: CGFloat) {
        gridSpacing = min(6, max(1, value))
        defaults.set(Double(gridSpacing), forKey: "gridSpacing")
    }

    func setGridLayoutMosaic(_ value: Bool) {
        gridLayoutMosaic = value
        defaults.set(value, forKey: "gridLayoutMosaic")
    }

    func setBurstStackingEnabled(_ value: Bool) {
        burstStackingEnabled = value
        defaults.set(value, forKey: "burstStackingEnabled")
    }

    func requestPhotoAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        photoAuth = status
    }

    func refreshPhotoAuth() {
        photoAuth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    private func registerPhotoObserver() {
        guard observer == nil else { return }
        let newObserver = PhotoChangeObserver { [weak self] in
            Task { @MainActor in
                guard let self, self.autoEnabled else { return }
                await self.scanPhotoLibrary()
                self.processQueue()
            }
        }
        observer = newObserver
        PHPhotoLibrary.shared().register(newObserver)
    }

    private func unregisterPhotoObserver() {
        if let observer {
            PHPhotoLibrary.shared().unregisterChangeObserver(observer)
        }
        observer = nil
    }

    // MARK: Scan galeri

    func scanPhotoLibrary() async {
        guard autoEnabled, isConnected, !isScanning, !indexLoadFailed,
              UIApplication.shared.isProtectedDataAvailable else { return }
        refreshPhotoAuth()
        guard photoAuth == .authorized || photoAuth == .limited else { resetSkippedCount(); return }
        isScanning = true
        refreshPendingDates()
        countSkippedMedia()
        defer { isScanning = false }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        var predicates: [NSPredicate] = []
        if includeVideo {
            predicates.append(NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                          PHAssetMediaType.image.rawValue,
                                          PHAssetMediaType.video.rawValue))
        } else {
            predicates.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue))
        }
        if let since = BackupDateRule.scanStart(rule: backupDateRule, backfill: backfillOld, activated: autoActivatedAt) {
            predicates.append(NSPredicate(format: "creationDate >= %@", since as NSDate))
        }
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)

        let fetch = PHAsset.fetchAssets(with: options)
        var known = Set(items.filter { $0.isGalleryOrigin }.compactMap { $0.localIdentifier })
        known.formUnion(defaults.stringArray(forKey: exclusionsKey) ?? [])
        known.formUnion(sessionExcludedLocalIds)
        var newItems: [VaultItem] = []
        fetch.enumerateObjects { asset, _, stop in
            if Task.isCancelled { stop.pointee = true; return }
            if known.contains(asset.localIdentifier) { return }
            let resources = PHAssetResource.assetResources(for: asset)
            let primary = resources.first { $0.type == .photo || $0.type == .video } ?? resources.first
            let fileName = primary?.originalFilename ?? "IMG_\(asset.localIdentifier.prefix(8))"
            let live = PhotoExporter.livePhotoComponent(for: asset)
            let size = ((primary?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0)
                + (live?.fileSize ?? 0)
            var item = VaultItem(
                localIdentifier: asset.localIdentifier,
                fileName: fileName,
                kind: asset.mediaType == .video ? .video : .photo,
                createdAt: asset.creationDate ?? Date(),
                fileSize: size,
                duration: asset.mediaType == .video ? asset.duration : nil,
                source: "auto"
            )
            item.livePhoto = live
            item.metadata = MetadataExtractor.basic(asset: asset, fileName: fileName)
            item.burstKey = asset.burstIdentifier
            item.origin = "gallery"
            newItems.append(item)
        }
        if !newItems.isEmpty {
            items.append(contentsOf: newItems)
            transfers.beginMany(newItems.map {
                (itemId: $0.id, direction: .upload, phase: .waiting,
                 totalBytes: $0.fileSize, partCount: nil,
                 errorMessage: nil, partBytes: [:])
            })
            saveIndex()
        }
    }

    // MARK: Antrean upload

    @Published var activityNotice: String?
    var hasRestoredUploads: Bool { BackupTransport.shared.hasRestored }
    private var receiptFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TransferReceipts", isDirectory: true)
    }

    // Receipts contain no bot token or media. Keep them until a protected
    // index write succeeds, including completions received while locked.
    func acceptReceipt(_ receipt: UploadReceipt) {
        guard channelId == receipt.ticket.channel else { return }
        let folder = receiptFolder
        let url = folder.appendingPathComponent(UUID().uuidString + ".json")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            try JSONEncoder().encode(receipt).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            activityNotice = "Bukti unggahan belum tersimpan. Periksa ruang perangkat."
        }
        applyReceipt(receipt, at: url)
    }

    func rejectRestoredReceipt(_ ticket: UploadTicket, issue: UploadReceiptError) {
        guard ticket.channel == channelId, let stored = item(id: ticket.item),
              stored.status == .waiting || stored.status == .uploading,
              ticket.fingerprint == (ticket.paired ? stored.livePhoto?.sha256 : stored.sha256),
              !ticket.paired || stored.livePhoto != nil else { return }
        let parts = ticket.paired ? stored.livePhoto?.parts : stored.parts
        guard parts?.contains(where: { $0.index == ticket.index }) != true else { return }
        let reason = safeErrorText(issue)
        transfers.fail(itemId: ticket.item, direction: .upload, message: reason)
        mutateItem(ticket.item) {
            $0.status = .failed
            $0.errorMessage = reason
        }
    }

    func applyReceipt(_ receipt: UploadReceipt, at url: URL? = nil) {
        guard !indexLoadFailed else { return }
        let ticket = receipt.ticket
        if !UIApplication.shared.isProtectedDataAvailable && item(id: ticket.item) == nil { return }
        guard ticket.channel == channelId, let i = items.firstIndex(where: { $0.id == ticket.item }),
              ticket.fingerprint == (ticket.paired ? items[i].livePhoto?.sha256 : items[i].sha256),
              !ticket.paired || items[i].livePhoto != nil else {
            if let url { try? FileManager.default.removeItem(at: url) }
            return
        }
        var stored = items[i]
        let part = VaultPart(index: ticket.index, messageId: receipt.message, telegramFileId: receipt.file,
                             size: ticket.size, botId: ticket.bot, botUsername: ticket.username)
        var parts = (ticket.paired ? stored.livePhoto?.parts : stored.parts) ?? []
        if !parts.contains(where: { $0.index == ticket.index }) {
            parts.append(part)
            parts.sort { $0.index < $1.index }
            if ticket.paired {
                stored.livePhoto?.parts = parts
                if ticket.index == 0 {
                    stored.livePhoto?.telegramMessageId = receipt.message
                    stored.livePhoto?.telegramFileId = receipt.file
                    stored.livePhoto?.botId = ticket.bot
                    stored.livePhoto?.botUsername = ticket.username
                }
            } else {
                stored.parts = parts
                if ticket.index == 0 {
                    stored.telegramMessageId = receipt.message
                    stored.telegramFileId = receipt.file
                    stored.botId = ticket.bot
                    stored.botUsername = ticket.username
                    if let thumb = receipt.thumbnail { stored.thumbnailFileId = thumb }
                }
            }
        }
        func complete(_ parts: [VaultPart]?, _ size: Int64) -> Bool {
            size > 0 && PhotoRecovery.valid((parts ?? []).map { ($0.index, $0.size, $0.telegramFileId) }, expected: size)
        }
        if activeItemTasks[ticket.item] == nil, stored.status == .waiting,
           complete(stored.parts, stored.primaryFileSize),
           stored.livePhoto.map({ complete($0.parts, $0.fileSize) }) ?? true {
            stored.status = .done
            stored.errorMessage = nil
            transfers.complete(itemId: ticket.item, direction: .upload)
        }
        items[i] = stored
        if UIApplication.shared.isProtectedDataAvailable, saveIndex() {
            if let url { try? FileManager.default.removeItem(at: url) }
        }
    }

    func unlockUploads() {
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        if indexLoadFailed {
            loadIndex()
            guard !indexLoadFailed else { return }
            for i in items.indices where items[i].status == .uploading && activeItemTasks[items[i].id] == nil {
                items[i].status = .waiting
            }
            seedUploadTransferStates()
        }
        if !isConnected && !channelId.isEmpty && token != nil {
            isConnected = true
            loadBots()
            if autoEnabled { registerPhotoObserver() }
        }
        if let files = try? FileManager.default.contentsOfDirectory(at: receiptFolder, includingPropertiesForKeys: nil) {
            for url in files where url.pathExtension == "json" {
                if let bytes = try? Data(contentsOf: url),
                   let receipt = try? JSONDecoder().decode(UploadReceipt.self, from: bytes) {
                    applyReceipt(receipt, at: url)
                }
            }
        }
        processQueue()
        BackupActivity.shared.watch(self)
    }


    func processQueue() {
        guard isConnected, !uploadPaused, !isClearingQueue else { return }
        stopRequested = false
        scheduleNext()
    }

    // Luncurkan item menunggu sampai 3 item aktif bersamaan. Item diklaim
    // dengan mengubah statusnya jadi uploading sebelum tugas dibuat, jadi
    // item yang sama tidak pernah terlaunch dua kali. Selesainya satu item
    // memicu peluncuran item berikutnya.
    private func scheduleNext() {
        defer {
            BackupActivity.shared.watch(self)
            if !isProcessing && !isScanning {
                BackupActivity.shared.refresh(self)
                BackgroundScheduler.finishGrace()
            }
        }
        guard BackupTransport.shared.ready, !indexLoadFailed, UIApplication.shared.isProtectedDataAvailable else { return }
        guard isConnected, !uploadPaused, !isClearingQueue else {
            isProcessing = !activeItemTasks.isEmpty
            return
        }
        while activeItemTasks.count < 3, let next = nextWaitingItem() {
            var claimed = next
            claimed.status = .uploading
            claimed.errorMessage = nil
            if claimed.origin == nil { claimed.origin = claimed.effectiveOrigin }
            update(claimed)
            transfers.begin(itemId: claimed.id, direction: .upload,
                            phase: .preparing, totalBytes: claimed.fileSize,
                            partCount: max(claimed.partCount, 1))
            let itemId = claimed.id
            let task = Task { [weak self] in
                guard let self else { return }
                await self.upload(claimed)
                self.activeItemTasks[itemId] = nil
                self.isProcessing = !self.activeItemTasks.isEmpty
                self.scheduleNext()
            }
            activeItemTasks[itemId] = task
        }
        isProcessing = !activeItemTasks.isEmpty
    }

    // MARK: Kontrol upload (jeda, berhenti, lanjutkan, batal)

    private func persistPausedIds() {
        defaults.set(individuallyPausedIds.map { $0.uuidString }, forKey: "individuallyPausedIds")
    }

    func pauseAllUploads() {
        BackupTransport.shared.cancelRestored()
        uploadPaused = true
        defaults.set(true, forKey: "uploadPaused")
        // Membatalkan semua transfer yang sedang berjalan; potongan yang
        // sudah sampai tetap tercatat dan dilanjutkan nanti.
        for task in activeItemTasks.values { task.cancel() }
    }

    func stopUploads() {
        BackupTransport.shared.cancelRestored()
        // Berhenti: sesi saat ini dihentikan, item tetap di antrean dan
        // antrean tidak jalan lagi sampai Lanjutkan ditekan.
        stopRequested = true
        uploadPaused = true
        defaults.set(true, forKey: "uploadPaused")
        for task in activeItemTasks.values { task.cancel() }
    }

    func resumeAllUploads() {
        uploadPaused = false
        stopRequested = false
        defaults.set(false, forKey: "uploadPaused")
        var resumedIds: [UUID] = []
        for index in items.indices where items[index].status == .paused
            && !individuallyPausedIds.contains(items[index].id) {
            items[index].status = .waiting
            resumedIds.append(items[index].id)
        }
        transfers.setPhaseMany(itemIds: resumedIds, direction: .upload,
                               phase: .waiting)
        saveIndex()
        processQueue()
    }

    func pauseItem(_ item: VaultItem) {
        BackupTransport.shared.cancelRestored(item.id)
        individuallyPausedIds.insert(item.id)
        persistPausedIds()
        if let task = activeItemTasks[item.id] {
            // Hanya transfer item ini yang dibatalkan, item lain tetap jalan.
            task.cancel()
        } else if let index = items.firstIndex(where: { $0.id == item.id }),
                  [.waiting, .failed].contains(items[index].status) {
            items[index].status = .paused
            transfers.setPhase(itemId: item.id, direction: .upload, phase: .paused)
            saveIndex()
        }
    }

    func resumeItem(_ item: VaultItem) {
        individuallyPausedIds.remove(item.id)
        persistPausedIds()
        uploadPaused = false
        stopRequested = false
        defaults.set(false, forKey: "uploadPaused")
        if let index = items.firstIndex(where: { $0.id == item.id }),
           items[index].status == .paused {
            items[index].status = .waiting
            items[index].errorMessage = nil
            transfers.setPhase(itemId: item.id, direction: .upload, phase: .waiting)
            saveIndex()
        }
        processQueue()
    }

    func cancelItem(_ item: VaultItem) {
        BackupTransport.shared.cancelRestored(item.id)
        if let task = activeItemTasks[item.id] {
            cancelRequestedIds.insert(item.id)
            task.cancel()
        } else {
            Task {
                do { try await delete(item) }
                catch { statusMessage = "Gagal membatalkan: \(safeErrorText(error))" }
            }
        }
    }

    private func nextWaitingItem() -> VaultItem? {
        // Terbaru dulu, sesuai urutan gallery.
        let waiting = items.filter { $0.status == .waiting && !heldByBackupFilter($0) }
            .sorted { $0.createdAt > $1.createdAt }
        for item in waiting {
            if activeItemTasks[item.id] != nil || BackupTransport.shared.owns(item.id) { continue }
            if let notBefore = retryNotBefore[item.id], notBefore > Date() { continue }
            if item.source == "auto" {
                if !autoEnabled { continue }
                if wifiOnly && !isOnWifi { continue }
            }
            if !isOnline { return nil }
            return item
        }
        return nil
    }

    private func currentItem(_ id: UUID) -> VaultItem? {
        items.first(where: { $0.id == id })
    }

    // Mutasi indeks selalu lewat item tersimpan terbaru di MainActor, jadi
    // potongan yang selesai bersamaan dan edit user (folder, bintang, nama)
    // tidak saling menimpa dari salinan lama.
    private func mutateItem(_ id: UUID, _ change: (inout VaultItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
        saveIndex()
    }

    private func publishProgress(itemId: UUID, totalParts: Int, size: Int64, force: Bool = false) {
        let sent = min(transfers.transferredBytes(itemId: itemId, direction: .upload), size)
        let fraction = size > 0 ? 0.15 + 0.85 * Double(sent) / Double(size) : 0.15
        // Semua byte terkirim tetapi potongan belum tercatat berarti
        // sedang menunggu respons Telegram, bukan masih mengupload.
        let current = currentItem(itemId)
        let recordedParts = (current?.parts?.count ?? 0)
            + (current?.livePhoto?.parts?.count ?? 0)
        let waiting = size > 0 && sent >= size && recordedParts < totalParts
        transfers.setPhase(
            itemId: itemId, direction: .upload,
            phase: waiting ? .waitingResponse : .uploading,
            fraction: fraction,
            partCount: totalParts, totalBytes: size)
        _ = force
    }

    private func recordPartProgress(itemId: UUID, partIndex: Int, partSent: Int64,
                                    totalParts: Int, size: Int64,
                                    displayIndex: Int? = nil) {
        // Fraksi keseluruhan: 15 persen pertama untuk persiapan dan
        // ekspor, sisanya byte yang benar-benar terkirim.
        let sentBefore = transfers.transferredBytes(itemId: itemId, direction: .upload)
        let fraction = size > 0
            ? 0.15 + 0.85 * Double(min(sentBefore, size)) / Double(size)
            : 0.15
        transfers.recordPartBytes(
            itemId: itemId, direction: .upload, partIndex: partIndex,
            partBytesSent: partSent, phase: .uploading, fraction: fraction,
            partCount: totalParts, totalBytes: size,
            displayPartIndex: displayIndex)
        // Fraksi dihitung dari byte sebelum laporan ini, perbarui sekali
        // lagi agar progress bar memakai byte terbaru. Byte penuh
        // berarti menunggu respons Telegram, tanpa angka kecepatan.
        let sent = min(transfers.transferredBytes(itemId: itemId, direction: .upload), size)
        if size > 0 {
            transfers.setPhase(
                itemId: itemId, direction: .upload,
                phase: sent >= size ? .waitingResponse : .uploading,
                fraction: 0.15 + 0.85 * Double(sent) / Double(size))
        }
    }

    private func transferStarted(itemId: UUID) {
        transfers.transferStarted(itemId: itemId, direction: .upload)
    }

    private func transferEnded(itemId: UUID) {
        transfers.transferEnded(itemId: itemId, direction: .upload)
    }

    // Satu potongan: siapkan body multipart ke file sementara, ambil izin
    // gerbang global (maksimal 3 transfer, awal berjarak 1,1 detik), lalu
    // stream dari file. Hasil potongan langsung dicatat ke indeks.
    // size/totalParts adalah milik dokumen ini (foto still atau video
    // pasangan), totalSize/totalPartsAll milik seluruh item untuk
    // progress. Kunci byte komponen pasangan diberi offset agar tidak
    // bertabrakan dengan potongan foto still.
    private func uploadPart(api: TelegramAPI, item: VaultItem, fileURL: URL,
                            size: Int64, totalParts: Int, index: Int,
                            paired: Bool = false, documentName: String? = nil,
                            totalSize: Int64? = nil,
                            totalPartsAll: Int? = nil,
                            displayOffset: Int = 0) async throws {
        if Task.isCancelled { throw CancellationError() }
        // Only previously prepared transfers may continue while the source
        // is protected. Leave the next slice queued until the device unlocks.
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        let docName = documentName ?? item.fileName
        let progressSize = totalSize ?? size
        let progressParts = totalPartsAll ?? totalParts
        let partKey = index + (paired ? 10000 : 0)
        let partSize = min(chunkBytes, size - Int64(index) * chunkBytes)
        let partName = totalParts == 1
            ? docName
            : "\(docName).part\(String(format: "%03d", index + 1))of\(totalParts)"
        let dateText = item.createdAt.formatted(date: .abbreviated, time: .shortened)
        let shortId = String(item.id.uuidString.prefix(8))
        // Caption hanya nama file, tanggal, dan info bagian.
        // Lokasi GPS dan metadata sensitif tidak pernah ikut.
        let liveLine = paired ? "\nLive Photo" : ""
        let caption = totalParts == 1
            ? "#CloudVault\n\(docName)\n\(dateText)\(liveLine)"
            : "#CloudVault\n\(docName)\n\(dateText)\(liveLine)\nbagian \(index + 1)/\(totalParts) · \(shortId)"
        let channel = channelId
        let itemId = item.id
        // Body dibangun di luar MainActor agar penyalinan file tidak
        // membekukan UI, dan sebelum gerbang agar awal transfer tepat
        // setelah slot pacing diberikan.
        let prepared = try await Task.detached(priority: .utility) {
            try api.prepareDocument(sourceURL: fileURL,
                                    offset: Int64(index) * chunkBytes,
                                    length: partSize,
                                    fileName: partName,
                                    chatId: channel,
                                    caption: caption,
                                    thumbnail: index == 0 && !paired && item.kind != .file
                                        ? ThumbnailMaker.telegramJPEG(for: itemId) : nil)
        }.value
        defer { prepared.cleanup() }

        var rateLimitWaits = 0
        var stallRetries = 0
        while true {
            // Rotasi antar bot yang sehat. Gerbang memilih bot,
            // menjaga pacing per bot, dan mengistirahatkan bot yang
            // kena 429 sementara bot lain tetap jalan.
            let botIds = bots.map { $0.id }
            guard !botIds.isEmpty else {
                throw VaultError.message("Tidak ada bot terdaftar.")
            }
            let chosenBotId = try await sendGate.acquire(botIds: botIds)
            let chosenBot = bots.first(where: { $0.id == chosenBotId })
            guard let sendAPI = ownerAPI(forBotId: chosenBotId) else {
                await sendGate.release()
                throw VaultError.message(missingBotMessage(
                    botId: chosenBotId, recordedUsername: chosenBot?.username))
            }
            transfers.setPhase(itemId: itemId, direction: .upload,
                               phase: .uploading,
                               partIndex: displayOffset + index,
                               partCount: progressParts, totalBytes: progressSize)
            transferStarted(itemId: itemId)
            do {
                let ticket = UploadTicket(item: itemId, channel: channel, index: index,
                    paired: paired, size: partSize, bot: chosenBotId, username: chosenBot?.username,
                    fingerprint: paired ? item.livePhoto?.sha256 : item.sha256,
                    body: prepared.bodyURL.lastPathComponent, wifiOnly: item.source == "auto" && wifiOnly)
                _ = try await BackupTransport.shared.upload(prepared, api: sendAPI, ticket: ticket) { [weak self] sent, total in
                    guard total > 0 else { return }
                    let partSent = min(partSize, Int64(Double(sent) / Double(total) * Double(partSize)))
                    Task { @MainActor in
                        self?.recordPartProgress(itemId: itemId, partIndex: partKey,
                                                 partSent: partSent,
                                                 totalParts: progressParts,
                                                 size: progressSize,
                                                 displayIndex: displayOffset + index)
                    }
                }
                transferEnded(itemId: itemId)
                await sendGate.noteSuccess(botId: chosenBotId)
                await sendGate.release()
                recordPartProgress(itemId: itemId, partIndex: partKey,
                                   partSent: partSize,
                                   totalParts: progressParts, size: progressSize,
                                   displayIndex: displayOffset + index)
                publishProgress(itemId: itemId, totalParts: progressParts,
                                size: progressSize, force: true)
                return
            } catch VaultError.rateLimited(let retryAfter) {
                transferEnded(itemId: itemId)
                // Bot ini diistirahatkan selama retry_after dan interval
                // pacing-nya naik. Bot lain tetap jalan.
                await sendGate.noteRateLimited(
                    botId: chosenBotId, retryAfter: retryAfter)
                await sendGate.release()
                // 429 bukan kegagalan: kirim potongan yang sama lagi
                // tanpa mengurangi retry. Byte potongan ini ditolak,
                // jadi progress kembali ke byte yang tercatat.
                rateLimitWaits += 1
                guard rateLimitWaits <= 20 else {
                    throw VaultError.message("Batas Telegram tercapai berulang kali. Coba lagi nanti.")
                }
                transfers.resetPartBytes(itemId: itemId, direction: .upload,
                                         partIndex: partKey)
                if bots.count <= 1 {
                    // Satu bot: tunggu retry_after plus jitter di luar
                    // gerbang dengan hitung mundur singkat, agar tiga
                    // transfer tidak mencoba lagi pada detik yang sama.
                    let jitter = Double.random(in: 0...3)
                    let deadline = Date().addingTimeInterval(
                        Double(retryAfter) + jitter)
                    while true {
                        if Task.isCancelled { throw CancellationError() }
                        let remaining = deadline.timeIntervalSinceNow
                        if remaining <= 0 { break }
                        transfers.setPhase(
                            itemId: itemId, direction: .upload,
                            phase: .waitingRateLimit,
                            detail: "Coba lagi \(Int(remaining.rounded(.up))) dtk",
                            partIndex: displayOffset + index,
                            partCount: progressParts,
                            totalBytes: progressSize)
                        try await Task.sleep(nanoseconds: UInt64(
                            min(remaining, 1) * 1_000_000_000))
                    }
                } else {
                    // Multi bot: langsung antre lagi, gerbang memilih
                    // bot sehat lain atau menunggu bot yang istirahat.
                    transfers.setPhase(
                        itemId: itemId, direction: .upload,
                        phase: .waitingRateLimit,
                        detail: "Coba lagi bot lain",
                        partIndex: displayOffset + index,
                        partCount: progressParts,
                        totalBytes: progressSize)
                }
            } catch {
                transferEnded(itemId: itemId)
                await sendGate.release()
                // Macet atau jaringan putus sesaat: kirim ulang potongan
                // ini otomatis dengan backoff, maksimal 3 kali, di luar
                // gerbang agar slotnya bebas untuk transfer lain. Bila
                // server sebenarnya sudah menerima tetapi responsnya
                // hilang, pengiriman ulang bisa membuat pesan duplikat
                // di channel. Itu dipilih daripada stuck selamanya.
                guard error.isRetryableStall, !Task.isCancelled else {
                    throw error
                }
                stallRetries += 1
                guard stallRetries <= 3 else {
                    throw VaultError.message(
                        "Upload macet berulang kali dan respons Telegram tidak datang. Periksa koneksi, lalu coba lagi.")
                }
                transfers.resetPartBytes(itemId: itemId, direction: .upload,
                                         partIndex: partKey)
                let backoff = Double(stallRetries) * 3
                transfers.setPhase(
                    itemId: itemId, direction: .upload, phase: .uploading,
                    detail: "Koneksi macet, mencoba lagi",
                    partIndex: displayOffset + index,
                    partCount: progressParts,
                    totalBytes: progressSize)
                try await Task.sleep(
                    nanoseconds: UInt64(backoff * 1_000_000_000))
                if Task.isCancelled { throw CancellationError() }
            }
        }
    }

    private func upload(_ original: VaultItem) async {
        guard let api else {
            mutateItem(original.id) { $0.status = .waiting }
            return
        }
        var item = original
        transfers.begin(itemId: item.id, direction: .upload,
                        phase: .preparing, totalBytes: item.fileSize,
                        partCount: max(item.partCount, 1))
        var seed: [Int: Int64] = [:]
        for part in item.parts ?? [] { seed[part.index] = part.size }
        for part in item.livePhoto?.parts ?? [] {
            seed[part.index + 10000] = part.size
        }
        transfers.seedPartBytes(itemId: item.id, direction: .upload, parts: seed)

        var tempURL: URL?
        var pairedTempURL: URL?
        var isExportTemp = false
        var claimedHash: String?
        defer {
            if let claimedHash, hashClaims[claimedHash] == item.id {
                hashClaims[claimedHash] = nil
            }
        }
        do {
            let fileURL: URL
            var asset: PHAsset?
            if let localId = item.localIdentifier,
               let found = PHAsset.fetchAssets(withLocalIdentifiers: [localId], options: nil).firstObject {
                asset = found
                // A launch or network callback may schedule before the next scan.
                if item.source == "auto" {
                    if let date = found.creationDate {
                        unknownCaptureDates.remove(item.id)
                        item.createdAt = date
                        item.metadata?.captureDate = date
                    } else {
                        unknownCaptureDates.insert(item.id)
                    }
                    if backupFilter.excludes(video: item.kind == .video, created: found.creationDate) {
                        item.status = .waiting
                        update(item)
                        transfers.setPhase(itemId: item.id, direction: .upload, phase: .waiting)
                        return
                    }
                }
                // Live Photo: ekspor foto still dan video pasangannya.
                // Item lama yang belum punya komponen pasangan dilengkapi
                // di sini dari asetnya.
                let isLive = PhotoExporter.isLivePhoto(found)
                if found.mediaSubtypes.contains(.photoLive), !isLive {
                    throw VaultError.message("Video pasangan Live Photo tidak tersedia. Cadangan belum lengkap.")
                }
                if isLive, item.livePhoto == nil {
                    item.livePhoto = PhotoExporter.livePhotoComponent(for: found)
                }
                // Fase iCloud hanya ditampilkan bila progressHandler
                // benar-benar melaporkan unduhan, atau ekspor berjalan
                // lebih dari 2 detik. Ekspor lokal yang cepat tetap
                // berfase Menyiapkan dan tidak berkedip.
                let exportStartedAt = Date()
                let itemId = item.id
                let longExportTimer = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled, let self else { return }
                    if self.transfers.state(itemId: itemId, direction: .upload)?.phase == .preparing {
                        self.transfers.setPhase(
                            itemId: itemId, direction: .upload,
                            phase: .downloadingFromICloud,
                            detail: "Menyiapkan file asli dari iCloud")
                    }
                }
                // Kemajuan ekspor dipetakan ke 15 persen pertama.
                // Live Photo membaginya untuk kedua komponen.
                func exportProgress(base: Double, span: Double)
                    -> (Double) -> Void {
                    { [weak self] fraction in
                        Task { @MainActor in
                            guard let self else { return }
                            let mapped = base + fraction * span
                            if fraction > 0, fraction < 1 {
                                self.transfers.setPhase(
                                    itemId: itemId, direction: .upload,
                                    phase: .downloadingFromICloud,
                                    fraction: mapped,
                                    detail: "Mengunduh file asli dari iCloud, \(Int(fraction * 100))%")
                            } else if Date().timeIntervalSince(exportStartedAt) > 2 {
                                self.transfers.setPhase(
                                    itemId: itemId, direction: .upload,
                                    phase: .downloadingFromICloud,
                                    fraction: mapped,
                                    detail: "Menyiapkan file asli dari iCloud")
                            } else {
                                self.transfers.setPhase(
                                    itemId: itemId, direction: .upload,
                                    phase: .preparing,
                                    fraction: mapped)
                            }
                        }
                    }
                }
                do {
                    fileURL = try await PhotoExporter.exportOriginal(
                        asset: found,
                        progress: exportProgress(base: 0,
                                                 span: isLive ? 0.075 : 0.15))
                    tempURL = fileURL
                    isExportTemp = true
                    if isLive {
                        pairedTempURL = try await PhotoExporter.exportPairedVideo(
                            asset: found,
                            progress: exportProgress(base: 0.075, span: 0.075))
                    }
                } catch {
                    longExportTimer.cancel()
                    if let pairedTempURL {
                        try? FileManager.default.removeItem(at: pairedTempURL)
                    }
                    throw error
                }
                longExportTimer.cancel()
                transfers.setPhase(itemId: itemId,
                                   direction: .upload,
                                   phase: .preparing, fraction: 0.15,
                                   detail: "Memeriksa file dan metadata")
            } else if let staged = item.stagedFileURL {
                fileURL = staged
                tempURL = staged
            } else {
                throw VaultError.message("File sumber tidak ditemukan lagi di perangkat.")
            }

            func fileSizeOf(_ url: URL) -> Int64 {
                Int64((try? FileManager.default.attributesOfItem(
                    atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0)
            }
            let stillSize = fileSizeOf(fileURL)
            var pairedSize: Int64 = 0
            if let pairedTempURL {
                pairedSize = fileSizeOf(pairedTempURL)
                if item.livePhoto == nil {
                    item.livePhoto = LivePhotoComponent(
                        fileName: pairedTempURL.lastPathComponent)
                }
                item.livePhoto?.fileSize = pairedSize
                if item.livePhoto?.sha256 == nil {
                    item.livePhoto?.sha256 = sha256Hex(ofFileAt: pairedTempURL)
                }
            }
            // Ukuran item adalah total kedua komponen Live Photo.
            if let live = item.livePhoto {
                guard stillSize > 0, pairedSize > 0, live.sha256 != nil else {
                    throw VaultError.message("Foto atau video pasangan kosong. Cadangan Live Photo belum lengkap.")
                }
            }
            let size = stillSize + pairedSize
            item.fileSize = size
            if item.sha256 == nil {
                item.sha256 = sha256Hex(ofFileAt: fileURL)
            }
            if item.isLivePhoto, item.sha256 == nil {
                throw VaultError.message("Foto utama gagal diperiksa.")
            }
            // Deteksi duplikat berdasarkan isi file, bukan nama. Live
            // Photo hanya duplikat bila kedua komponennya sama.
            let nothingSent = (item.parts ?? []).isEmpty
                && (item.livePhoto?.parts ?? []).isEmpty
            if nothingSent, let hash = item.sha256,
               items.contains(where: { $0.id != item.id && $0.status == .done
                   && $0.sha256 == hash
                   && $0.livePhoto?.sha256 == item.livePhoto?.sha256
                   && $0.effectiveOrigin == item.effectiveOrigin }) {
                transfers.remove(itemId: item.id, direction: .upload)
                items.removeAll { $0.id == item.id }
                saveIndex()
                statusMessage = "\(item.fileName) sudah terbackup (isi file sama), jadi tidak diupload ulang."
                if let pairedTempURL {
                    try? FileManager.default.removeItem(at: pairedTempURL)
                }
                if let tempURL {
                    try? FileManager.default.removeItem(at: tempURL)
                    item.stagedPath = nil
                }
                return
            }
            // File sama yang sedang diupload item lain: tunda item ini
            // sampai item itu selesai, lalu cek duplikat lagi. Tanpa ini
            // upload paralel bisa mengirim isi yang sama dua kali.
            if let hash = item.sha256, nothingSent {
                if let owner = hashClaims[hash], owner != item.id {
                    transfers.setPhase(itemId: item.id, direction: .upload,
                                       phase: .waiting,
                                       detail: "Menunggu file yang sama selesai diupload")
                    mutateItem(item.id) { $0.status = .waiting }
                    retryNotBefore[item.id] = Date().addingTimeInterval(3)
                    if isExportTemp, let tempURL {
                        try? FileManager.default.removeItem(at: tempURL)
                    }
                    if let pairedTempURL {
                        try? FileManager.default.removeItem(at: pairedTempURL)
                    }
                    Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        self?.processQueue()
                    }
                    return
                }
                hashClaims[hash] = item.id
                claimedHash = hash
            }
            // Metadata lengkap dari file original dan PHAsset.
            let extracted = await MetadataExtractor.extract(fileURL: fileURL, kind: item.kind, asset: asset)
            if var existing = item.metadata {
                existing.mergeMissing(from: extracted)
                // Nilai hasil ekstrak file lebih lengkap, pakai sebagai dasar.
                var merged = extracted
                merged.mergeMissing(from: existing)
                item.metadata = merged
            } else {
                item.metadata = extracted
            }
            if item.duration == nil {
                item.duration = item.metadata?.durationSeconds
            }
            // Tanggal tampil dan caption mengikuti tanggal ambil metadata
            // untuk item bukan dari Photo Library. Item galeri sudah memakai
            // PHAsset.creationDate sejak dibuat.
            if item.localIdentifier == nil,
               let capture = MetadataExtractor.saneCaptureDate(item.metadata?.captureDate) {
                item.createdAt = capture
            }
            let preparedItem = item
            mutateItem(item.id) { stored in
                stored.fileSize = preparedItem.fileSize
                stored.sha256 = preparedItem.sha256
                stored.metadata = preparedItem.metadata
                stored.duration = preparedItem.duration
                stored.createdAt = preparedItem.createdAt
                if let preparedLive = preparedItem.livePhoto {
                    // Potongan pasangan yang sudah tercatat dipertahankan.
                    var live = stored.livePhoto ?? preparedLive
                    live.fileName = preparedLive.fileName
                    live.fileSize = preparedLive.fileSize
                    live.sha256 = preparedLive.sha256
                    stored.livePhoto = live
                }
                if stored.origin == nil { stored.origin = stored.effectiveOrigin }
            }
            item = currentItem(item.id) ?? item

            // Buat thumbnail bila belum ada atau file-nya hilang/rusak.
            let thumbReadable = item.thumbnailName.map {
                UIImage(contentsOfFile: LocalFiles.thumbsDir.appendingPathComponent($0).path) != nil
            } ?? false
            if !thumbReadable {
                let thumb: UIImage?
                if item.kind == .video {
                    thumb = await ThumbnailMaker.fromVideoFile(fileURL)
                } else if item.kind == .photo {
                    thumb = ThumbnailMaker.fromImageFile(fileURL)
                } else {
                    thumb = nil
                }
                if let thumb {
                    let name = ThumbnailMaker.save(thumb, for: item.id)
                    mutateItem(item.id) { $0.thumbnailName = name }
                    item.thumbnailName = name
                }
            }

            if Task.isCancelled { throw CancellationError() }

            // Chunking: tiap dokumen dipecah per 19 MB agar tiap
            // potongan di bawah batas unduh Bot API 20 MB. Live Photo
            // mengupload foto still dan video pasangan sebagai dokumen
            // terpisah dalam satu item. Potongan yang belum tercatat
            // dikirim sampai 3 bersamaan, dibatasi gerbang global.
            struct UploadDocument {
                let url: URL
                let size: Int64
                let name: String
                let paired: Bool
                let totalParts: Int
                let displayOffset: Int
            }
            let stillParts = max(1, Int((stillSize + chunkBytes - 1) / chunkBytes))
            var documents = [UploadDocument(
                url: fileURL, size: stillSize, name: item.fileName,
                paired: false, totalParts: stillParts, displayOffset: 0)]
            if let pairedTempURL, let live = item.livePhoto {
                documents.append(UploadDocument(
                    url: pairedTempURL, size: pairedSize, name: live.fileName,
                    paired: true,
                    totalParts: max(1, Int((pairedSize + chunkBytes - 1) / chunkBytes)),
                    displayOffset: stillParts))
            }
            if let live = item.livePhoto, pairedTempURL == nil {
                // Sumber pasangan tidak tersedia lagi. Hanya boleh
                // selesai bila potongannya sudah lengkap tercatat.
                let expected = max(1, Int((live.fileSize + chunkBytes - 1) / chunkBytes))
                let recorded = Set((currentItem(item.id)?.livePhoto?.parts ?? [])
                    .map { $0.index })
                guard recorded.count >= expected else {
                    throw VaultError.message("Video pasangan Live Photo tidak ditemukan lagi di perangkat.")
                }
            }
            let totalPartsAll = documents.reduce(0) { $0 + $1.totalParts }
            let current = currentItem(item.id)
            var jobs: [(doc: UploadDocument, index: Int)] = []
            for doc in documents {
                let recorded = Set(((doc.paired
                    ? current?.livePhoto?.parts : current?.parts) ?? [])
                    .filter { $0.index < doc.totalParts }.map { $0.index })
                for index in 0..<doc.totalParts where !recorded.contains(index) {
                    jobs.append((doc, index))
                }
            }
            publishProgress(itemId: item.id, totalParts: totalPartsAll,
                            size: size, force: true)

            let snapshot = item
            try await withThrowingTaskGroup(of: Void.self) { group in
                var nextPosition = 0
                while nextPosition < min(3, jobs.count) {
                    let job = jobs[nextPosition]
                    nextPosition += 1
                    group.addTask {
                        try await self.uploadPart(
                            api: api, item: snapshot, fileURL: job.doc.url,
                            size: job.doc.size, totalParts: job.doc.totalParts,
                            index: job.index, paired: job.doc.paired,
                            documentName: job.doc.name,
                            totalSize: size, totalPartsAll: totalPartsAll,
                            displayOffset: job.doc.displayOffset)
                    }
                }
                while try await group.next() != nil {
                    if UIApplication.shared.isProtectedDataAvailable && nextPosition < jobs.count {
                        let job = jobs[nextPosition]
                        nextPosition += 1
                        group.addTask {
                            try await self.uploadPart(
                                api: api, item: snapshot, fileURL: job.doc.url,
                                size: job.doc.size,
                                totalParts: job.doc.totalParts,
                                index: job.index, paired: job.doc.paired,
                                documentName: job.doc.name,
                                totalSize: size, totalPartsAll: totalPartsAll,
                                displayOffset: job.doc.displayOffset)
                        }
                    }
                }
            }

            transfers.setPhase(itemId: item.id, direction: .upload,
                               phase: .verifying, fraction: 0.99,
                               detail: "Memastikan semua bagian terkirim")
            let finalItem = currentItem(item.id)
            let finalParts = (finalItem?.parts ?? [])
                .filter { $0.index < stillParts }
                .sorted { $0.index < $1.index }
            let pairedDoc = documents.first(where: { $0.paired })
            let finalPairedParts = (finalItem?.livePhoto?.parts ?? [])
                .filter { $0.index < (pairedDoc?.totalParts ?? Int.max) }
                .sorted { $0.index < $1.index }
            let expectedPaired = pairedDoc?.totalParts
                ?? item.livePhoto.map {
                    max(1, Int(($0.fileSize + chunkBytes - 1) / chunkBytes))
                } ?? 0
            if !UIApplication.shared.isProtectedDataAvailable,
               finalParts.count < stillParts || finalPairedParts.count < expectedPaired {
                throw CancellationError()
            }
            if item.isLivePhoto {
                try validatePhotoParts(finalParts, size: stillSize, label: "Foto utama")
                try validatePhotoParts(finalPairedParts, size: pairedSize, label: "Video pasangan")
            }
            guard finalParts.count == stillParts,
                  finalPairedParts.count == expectedPaired else {
                throw VaultError.message("Sebagian potongan belum terkirim. Coba lagi untuk melanjutkannya.")
            }
            mutateItem(item.id) { stored in
                stored.status = .done
                stored.parts = finalParts
                if let first = finalParts.first {
                    stored.telegramMessageId = first.messageId
                    stored.telegramFileId = first.telegramFileId
                }
                if pairedDoc != nil, var live = stored.livePhoto {
                    live.parts = finalPairedParts
                    if let first = finalPairedParts.first {
                        live.telegramMessageId = first.messageId
                        live.telegramFileId = first.telegramFileId
                    }
                    stored.livePhoto = live
                }
                stored.retryCount = 0
                stored.errorMessage = nil
            }
            item.status = .done
            transfers.complete(itemId: item.id, direction: .upload)
            item.stagedPath = nil
            if let tempURL {
                try? FileManager.default.removeItem(at: tempURL)
            }
            if let pairedTempURL {
                try? FileManager.default.removeItem(at: pairedTempURL)
            }
        } catch {
            if let pairedTempURL {
                try? FileManager.default.removeItem(at: pairedTempURL)
            }
            let wasCancelled = !UIApplication.shared.isProtectedDataAvailable || Task.isCancelled || error is CancellationError
                || (error as? URLError)?.code == .cancelled
            if cancelRequestedIds.contains(item.id) {
                cancelRequestedIds.remove(item.id)
                if clearingItemIds.contains(item.id) {
                    // Hapus antrean massal: item dan pesan channel-nya
                    // dibersihkan batch di latar belakang, bukan di sini.
                    if let tempURL { try? FileManager.default.removeItem(at: tempURL) }
                    return
                }
                individuallyPausedIds.remove(item.id)
                persistPausedIds()
                // Hapus pesan potongan yang sudah terkirim, lalu itemnya.
                // Snapshot dari indeks agar potongan paralel yang baru
                // tercatat ikut terhapus.
                let snapshot = currentItem(item.id) ?? item
                if let tempURL { try? FileManager.default.removeItem(at: tempURL) }
                item.stagedPath = nil
                deletingItemIds.insert(item.id)
                do { try await delete(snapshot) }
                catch { statusMessage = "Upload dibatalkan, tetapi sebagian pesan di Telegram gagal dihapus: \(safeErrorText(error))" }
                deletingItemIds.remove(item.id)
                return
            } else if wasCancelled && !(error is UploadReceiptError) {
                // Bila user sudah menekan Lanjutkan sebelum pembatalan
                // selesai diproses, item kembali menunggu dan langsung
                // diluncurkan lagi oleh penjadwal.
                let newStatus: ItemStatus =
                    (individuallyPausedIds.contains(item.id)
                     || (uploadPaused && !stopRequested)) ? .paused : .waiting
                transfers.setPhase(
                    itemId: item.id, direction: .upload,
                    phase: newStatus == .paused ? .paused : .waiting,
                    detail: newStatus == .paused
                        ? "Upload dijeda, lanjutkan untuk meneruskan"
                        : "Upload dihentikan, lanjutkan untuk meneruskan")
                mutateItem(item.id) {
                    $0.status = newStatus
                    $0.errorMessage = nil
                }
                if isExportTemp, let tempURL {
                    try? FileManager.default.removeItem(at: tempURL)
                }
            } else {
                let newRetryCount = (currentItem(item.id)?.retryCount ?? item.retryCount) + 1
                if isExportTemp, let tempURL {
                    try? FileManager.default.removeItem(at: tempURL)
                }
                if newRetryCount < 3 && !(error is UploadReceiptError) {
                    transfers.setPhase(
                        itemId: item.id, direction: .upload, phase: .waiting,
                        detail: "Gagal, dicoba lagi otomatis: \(safeErrorText(error))")
                    mutateItem(item.id) {
                        $0.status = .waiting
                        $0.retryCount = newRetryCount
                        $0.errorMessage = safeErrorText(error)
                    }
                    // Backoff tanpa menahan slot paralel item lain.
                    let delay = pow(2.0, Double(newRetryCount)) * 5
                    retryNotBefore[item.id] = Date().addingTimeInterval(delay)
                    Task { [weak self] in
                        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                        self?.processQueue()
                    }
                } else {
                    transfers.fail(itemId: item.id, direction: .upload,
                                   message: safeErrorText(error))
                    mutateItem(item.id) {
                        $0.status = .failed
                        $0.retryCount = newRetryCount
                        $0.errorMessage = safeErrorText(error)
                    }
                }
            }
        }
    }

    func retry(_ item: VaultItem) {
        retryNotBefore[item.id] = nil
        individuallyPausedIds.remove(item.id)
        persistPausedIds()
        uploadPaused = false
        stopRequested = false
        defaults.set(false, forKey: "uploadPaused")
        var copy = item
        copy.status = .waiting
        copy.retryCount = 0
        copy.errorMessage = nil
        transfers.begin(itemId: item.id, direction: .upload, phase: .waiting,
                        totalBytes: item.fileSize,
                        partCount: max(item.partCount, 1))
        transfers.seedPartBytes(
            itemId: item.id, direction: .upload,
            parts: Dictionary(uniqueKeysWithValues: (item.parts ?? []).map { ($0.index, $0.size) }))
        update(copy)
        processQueue()
    }

    func retryAllFailed() {
        uploadPaused = false
        stopRequested = false
        defaults.set(false, forKey: "uploadPaused")
        var retriedIds: [UUID] = []
        for index in items.indices where items[index].status == .failed && !heldByBackupFilter(items[index]) {
            retryNotBefore[items[index].id] = nil
            items[index].status = .waiting
            items[index].retryCount = 0
            items[index].errorMessage = nil
            retriedIds.append(items[index].id)
        }
        transfers.setPhaseMany(itemIds: retriedIds, direction: .upload,
                               phase: .waiting)
        saveIndex()
        processQueue()
    }

    // MARK: Hapus antrean

    // Batalkan backup yang tidak jadi: hapus semua item antrean
    // (menunggu, berjalan, dijeda, gagal) atau hanya yang gagal.
    // Item berjalan dihentikan dulu dengan aman lewat jalur batal yang
    // sama seperti Batal per item, potongan yang sudah terkirim ikut
    // dihapus dari channel memakai bot pemiliknya. Item terbackup dan
    // file asli di perangkat tidak disentuh.
    func clearQueue(onlyFailed: Bool) async {
        guard !isClearingQueue else { return }
        let targetIds = Set(items.compactMap { item -> UUID? in
            guard !heldByBackupFilter(item) else { return nil }
            let match = onlyFailed ? item.status == .failed
                : [.waiting, .uploading, .paused, .failed].contains(item.status)
            return match ? item.id : nil
        })
        guard !targetIds.isEmpty else { return }
        isClearingQueue = true
        clearingItemIds = targetIds
        defer {
            isClearingQueue = false
            clearingItemIds = []
            processQueue()
        }
        // Item auto yang dihapus tidak langsung diantrekan ulang pada
        // sesi ini. Pada sesi berikutnya, bila upload otomatis masih
        // aktif dan file belum terbackup, item bisa masuk lagi.
        for item in items where targetIds.contains(item.id) {
            if let localId = item.localIdentifier {
                sessionExcludedLocalIds.insert(localId)
            }
            individuallyPausedIds.remove(item.id)
            retryNotBefore[item.id] = nil
        }
        persistPausedIds()
        // Hentikan yang sedang berjalan (maksimal 3) dan tunggu berhenti.
        // Jalur batalnya melewati delete per item karena batch ini yang
        // membersihkan, jadi tidak ada tunggu jaringan di sini.
        var running: [Task<Void, Never>] = []
        for id in targetIds {
            if let task = activeItemTasks[id] {
                cancelRequestedIds.insert(id)
                task.cancel()
                running.append(task)
            }
        }
        for task in running { await task.value }

        // Kumpulkan sisa pembersihan dari snapshot terbaru dalam satu
        // lintasan: file lokal, kunci staging, dan pesan channel yang
        // benar-benar sudah terkirim. Item antrean biasa tanpa potongan
        // tidak memanggil jaringan sama sekali.
        var localFiles: [URL] = []
        var stagingKeys: [String] = []
        var channelTargets: [(api: TelegramAPI, messageId: Int)] = []
        var missingBotCount = 0
        var removed = 0
        for item in items where targetIds.contains(item.id) {
            removed += 1
            if let thumb = item.thumbnailName {
                localFiles.append(LocalFiles.thumbsDir.appendingPathComponent(thumb))
            }
            if let downloaded = item.downloadedName {
                localFiles.append(LocalFiles.downloadsDir.appendingPathComponent(downloaded))
            }
            if let downloaded = item.livePhoto?.downloadedName {
                localFiles.append(LocalFiles.downloadsDir.appendingPathComponent(downloaded))
            }
            if let staged = item.stagedFileURL {
                localFiles.append(staged)
            }
            stagingKeys.append("staging-\(item.id.uuidString)")
            for part in item.parts ?? [] {
                localFiles.append(partCacheURL(itemId: item.id, index: part.index))
            }
            for part in item.livePhoto?.parts ?? [] {
                localFiles.append(partCacheURL(
                    itemId: item.id, index: part.index + 10000))
            }
            downloadTasks[item.id]?.cancel()
            downloadTasks[item.id] = nil
            ThumbnailImageCache.remove(for: item.id)
            guard api != nil else { continue }
            var targets: [(messageId: Int, botId: String?)] = []
            if let parts = item.parts, !parts.isEmpty {
                targets = parts.map { ($0.messageId, $0.botId) }
            } else if let messageId = item.telegramMessageId {
                targets = [(messageId, item.botId)]
            }
            // Pesan video pasangan Live Photo ikut dibersihkan.
            if let parts = item.livePhoto?.parts, !parts.isEmpty {
                targets += parts.map { ($0.messageId, $0.botId) }
            } else if let messageId = item.livePhoto?.telegramMessageId {
                targets.append((messageId, item.livePhoto?.botId))
            }
            for target in targets {
                if let ownerAPI = ownerAPI(forBotId: target.botId) {
                    channelTargets.append((ownerAPI, target.messageId))
                } else {
                    missingBotCount += 1
                }
            }
        }

        // Satu operasi hapus, satu simpan indeks, satu publikasi UI.
        // Versi lama memanggil delete() per item: ribuan kali encode dan
        // tulis seluruh indeks di MainActor, app membeku.
        items.removeAll { targetIds.contains($0.id) }
        transfers.removeMany(itemIds: targetIds)
        saveIndex()
        statusMessage = onlyFailed
            ? "\(removed) item gagal dihapus dari antrean."
            : "Antrean dikosongkan, \(removed) item dihapus."

        // Pembersihan file lokal dan pesan channel di latar belakang,
        // tidak menahan antrean. Kegagalan dilaporkan ringkas dan item
        // tidak dikembalikan ke antrean.
        let channel = channelId
        Task.detached(priority: .utility) { [weak self] in
            for url in localFiles {
                try? FileManager.default.removeItem(at: url)
            }
            for key in stagingKeys {
                UserDefaults.standard.removeObject(forKey: key)
            }
            var failures = missingBotCount
            var tooOldCount = 0
            var next = 0
            // Kode hasil: 0 terhapus, 1 gagal, 2 terlalu lama untuk dihapus bot.
            // Pesan lebih dari 48 jam bukan kegagalan batch dan item tidak
            // dikembalikan ke antrean.
            await withTaskGroup(of: Int.self) { group in
                func launch() {
                    guard next < channelTargets.count else { return }
                    let target = channelTargets[next]
                    let stagger = next % 3
                    next += 1
                    group.addTask {
                        if stagger > 0 {
                            try? await Task.sleep(
                                nanoseconds: UInt64(stagger) * 300_000_000)
                        }
                        do {
                            try await target.api.deleteMessage(
                                chatId: channel, messageId: target.messageId)
                            return 0
                        } catch {
                            let text = safeErrorText(error)
                            if text.localizedCaseInsensitiveContains("not found") { return 0 }
                            if isTooOldToDeleteError(error) { return 2 }
                            return 1
                        }
                    }
                }
                for _ in 0..<min(3, channelTargets.count) { launch() }
                while let code = await group.next() {
                    if code == 1 { failures += 1 }
                    if code == 2 { tooOldCount += 1 }
                    launch()
                }
            }
            if failures > 0 {
                await MainActor.run { [weak self] in
                    self?.statusMessage =
                        "Antrean dihapus. \(failures) pesan di channel gagal dibersihkan."
                }
            } else if tooOldCount > 0 {
                await MainActor.run { [weak self] in
                    self?.statusMessage =
                        "Antrean dihapus. Beberapa pesan di channel tidak bisa dihapus bot karena sudah lebih dari 48 jam."
                }
            }
        }
    }

    // MARK: Tambah manual

    func addManualAsset(localIdentifier: String, folderId: UUID? = nil, origin: String = "gallery") {
        guard !items.contains(where: { $0.localIdentifier == localIdentifier && $0.status == .done
            && $0.effectiveOrigin == origin }) else {
            statusMessage = "Item itu sudah terbackup."
            return
        }
        if var queued = items.first(where: {
            $0.localIdentifier == localIdentifier && $0.effectiveOrigin == origin && heldByBackupFilter($0)
        }) {
            // Explicit manual selection overrides only this item's date hold.
            queued.source = "manual"
            queued.folderId = folderId
            queued.status = .waiting
            queued.retryCount = 0
            queued.errorMessage = nil
            individuallyPausedIds.remove(queued.id)
            persistPausedIds()
            retryNotBefore[queued.id] = nil
            update(queued)
            transfers.setPhase(itemId: queued.id, direction: .upload, phase: .waiting)
            processQueue()
            return
        }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject else {
            statusMessage = "Foto tidak ditemukan di galeri."
            return
        }
        let resources = PHAssetResource.assetResources(for: asset)
        let primary = resources.first { $0.type == .photo || $0.type == .video } ?? resources.first
        let live = PhotoExporter.livePhotoComponent(for: asset)
        let size = ((primary?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0)
            + (live?.fileSize ?? 0)
        var item = VaultItem(
            localIdentifier: localIdentifier,
            fileName: primary?.originalFilename ?? "Foto",
            kind: asset.mediaType == .video ? .video : .photo,
            createdAt: asset.creationDate ?? Date(),
            fileSize: size,
            duration: asset.mediaType == .video ? asset.duration : nil,
            source: "manual"
        )
        item.livePhoto = live
        item.metadata = MetadataExtractor.basic(asset: asset, fileName: item.fileName)
        item.burstKey = asset.burstIdentifier
        item.folderId = folderId
        item.origin = origin
        if origin == "gallery" { skippedOutsideQueue?.remove(localIdentifier) }
        items.append(item)
        transfers.begin(itemId: item.id, direction: .upload, phase: .waiting,
                        totalBytes: item.fileSize)
        saveIndex()
        processQueue()
    }

    func addManualData(_ data: Data, fileName: String, kind: ItemKind, folderId: UUID? = nil, origin: String = "gallery") {
        let size = Int64(data.count)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if items.contains(where: { $0.status == .done && $0.sha256 == hash && $0.effectiveOrigin == origin }) {
            statusMessage = "\(fileName) sudah terbackup (isi file sama), jadi tidak diupload ulang."
            return
        }
        let capture = MetadataExtractor.captureDate(data: data, kind: kind)
        var item = VaultItem(fileName: fileName, kind: kind, createdAt: capture ?? Date(),
                             fileSize: size, source: "manual")
        if let capture {
            var meta = MediaMetadata()
            meta.captureDate = capture
            item.metadata = meta
        }
        item.sha256 = hash
        item.folderId = folderId
        item.origin = origin
        let staged = LocalFiles.baseDir.appendingPathComponent("staging-\(item.id.uuidString)-\(fileName)")
        do {
            try data.write(to: staged, options: [.atomic, .completeFileProtection])
            item.stagedPath = staged.lastPathComponent
            items.append(item)
            transfers.begin(itemId: item.id, direction: .upload, phase: .waiting,
                            totalBytes: item.fileSize)
            saveIndex()
            processQueue()
        } catch {
            statusMessage = "Gagal menyiapkan file: \(safeErrorText(error))"
        }
    }

    @discardableResult
    func addImportedFile(at url: URL, folderId: UUID? = nil, origin: String = "files",
                         silent: Bool = false) -> Bool {
        // URL bisa berupa salinan picker (asCopy, di container app) atau
        // security-scoped dari pemilih lama. Keduanya ditangani di sini.
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        // Salinan picker tinggal di Documents/Inbox container app. Setelah
        // disalin ke staging, salinan itu dibersihkan agar tidak dobel.
        let isPickerCopy = url.path.contains("/Documents/Inbox/")
        defer {
            if isPickerCopy { try? FileManager.default.removeItem(at: url) }
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            if !silent { statusMessage = "File \(url.lastPathComponent) tidak ditemukan lagi, jadi tidak masuk antrean. Coba pilih ulang." }
            return false
        }
        let ext = url.pathExtension.lowercased()
        let kind: ItemKind
        if ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp"].contains(ext) {
            kind = .photo
        } else if ["mp4", "mov", "m4v"].contains(ext) {
            kind = .video
        } else {
            kind = .file
        }
        var item = VaultItem(fileName: url.lastPathComponent, kind: kind,
                             createdAt: Date(), fileSize: 0, source: "file")
        let staged = LocalFiles.baseDir.appendingPathComponent("staging-\(item.id.uuidString)-\(url.lastPathComponent)")
        do {
            try? FileManager.default.removeItem(at: staged)
            try FileManager.default.copyItem(at: url, to: staged)
            LocalFiles.protect(staged)
            // Ukuran dihitung dari hasil salinan, bukan dari URL asal, agar
            // file besar dan ekstensi asing tetap tercatat apa adanya.
            let size = Int64((try? staged.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            guard size > 0 else {
                try? FileManager.default.removeItem(at: staged)
                if !silent { statusMessage = "File \(item.fileName) kosong (0 byte), jadi tidak masuk antrean." }
                return false
            }
            item.fileSize = size
            item.sha256 = sha256Hex(ofFileAt: staged)
            if let hash = item.sha256,
               items.contains(where: { $0.status == .done && $0.sha256 == hash && $0.effectiveOrigin == origin }) {
                try? FileManager.default.removeItem(at: staged)
                if !silent { statusMessage = "\(item.fileName) sudah terbackup (isi file sama), jadi tidak diupload ulang." }
                // Sudah terbackup berarti entri berbagi selesai ditangani.
                return true
            }
            if let capture = MetadataExtractor.captureDate(fileURL: staged, kind: kind) {
                item.createdAt = capture
                var meta = MediaMetadata()
                meta.captureDate = capture
                item.metadata = meta
            }
            item.folderId = folderId
            item.origin = origin
            item.stagedPath = staged.lastPathComponent
            items.append(item)
            transfers.begin(itemId: item.id, direction: .upload, phase: .waiting,
                            totalBytes: item.fileSize)
            saveIndex()
            processQueue()
            return true
        } catch {
            try? FileManager.default.removeItem(at: staged)
            if !silent { statusMessage = "Gagal membaca file \(url.lastPathComponent): \(safeErrorText(error))" }
            return false
        }
    }

    // MARK: Kotak masuk berbagi (Share Extension)

    private var isImportingShareInbox = false

    // Impor file yang dibagikan lewat share sheet. Extension menyalin
    // lampiran ke container App Group; di sini entri diklaim dengan
    // pindah atomik ke folder claimed, lalu dimasukkan ke antrean
    // upload yang sama dengan origin dan folder pilihan pengguna.
    // Entri yang sudah pernah diimpor dicatat agar tidak dobel bila
    // app dibuka berkali-kali atau berhenti di tengah impor.
    func importShareInbox() {
        guard !isImportingShareInbox,
              let inbox = ShareInbox.inboxURL,
              let claimed = ShareInbox.claimedURL,
              ShareInbox.ensureDirectories() else { return }
        isImportingShareInbox = true
        defer { isImportingShareInbox = false }

        let fm = FileManager.default
        // Sisa claimed dari sesi sebelumnya diproses juga; penanda
        // entri terimpor mencegah dobel.
        var entryDirs: [URL] = []
        for base in [claimed, inbox] {
            let contents = (try? fm.contentsOfDirectory(
                at: base, includingPropertiesForKeys: nil)) ?? []
            entryDirs += contents.filter {
                !$0.lastPathComponent.hasPrefix(".tmp-")
            }
        }
        guard !entryDirs.isEmpty else { return }

        var importedIds = Set(defaults.stringArray(
            forKey: "importedShareEntryIds") ?? [])
        var imported = 0
        var failed = 0
        for dir in entryDirs {
            let entryId = dir.lastPathComponent
            var workingDir = dir
            if dir.deletingLastPathComponent().path == inbox.path {
                // Klaim atomik: pindah ke claimed. Bila gagal, entri
                // sedang ditangani pemindaian lain, lewati.
                let target = claimed.appendingPathComponent(entryId, isDirectory: true)
                try? fm.removeItem(at: target)
                do {
                    try fm.moveItem(at: dir, to: target)
                    workingDir = target
                } catch {
                    continue
                }
            }
            defer { try? fm.removeItem(at: workingDir) }
            if importedIds.contains(entryId) { continue }
            guard let data = try? Data(contentsOf: workingDir
                    .appendingPathComponent("metadata.json")),
                  let metadata = try? JSONDecoder().decode(
                    ShareInbox.EntryMetadata.self, from: data) else {
                failed += 1
                continue
            }
            let payload = workingDir.appendingPathComponent(metadata.fileName)
            guard fm.fileExists(atPath: payload.path) else {
                failed += 1
                continue
            }
            let origin = metadata.origin == "gallery" ? "gallery" : "files"
            // Folder pilihan bisa saja sudah dihapus; jatuh ke Beranda.
            let folderId = origin == "files"
                ? metadata.folderId.flatMap { id in
                    folders.contains(where: { $0.id == id }) ? id : nil
                  }
                : nil
            if addImportedFile(at: payload, folderId: folderId,
                               origin: origin, silent: true) {
                imported += 1
                importedIds.insert(entryId)
            } else {
                failed += 1
            }
        }
        // Simpan penanda terimpor, dibatasi agar tidak tumbuh tanpa akhir.
        defaults.set(Array(importedIds.suffix(500)),
                     forKey: "importedShareEntryIds")
        if imported > 0 {
            statusMessage = imported == 1
                ? "1 file dari berbagi masuk antrean upload."
                : "\(imported) file dari berbagi masuk antrean upload."
            processQueue()
        } else if failed > 0 {
            statusMessage = "File dari berbagi gagal diimpor. Coba bagikan lagi."
        }
    }

    // MARK: Unduh dan hapus

    func downloadedURL(for item: VaultItem) -> URL? {
        guard let name = item.downloadedName else { return nil }
        let url = LocalFiles.downloadsDir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func pairedDownloadedURL(for item: VaultItem) -> URL? {
        guard let name = item.livePhoto?.downloadedName else { return nil }
        let url = LocalFiles.downloadsDir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // Live Photo baru dianggap terunduh bila kedua komponen ada lokal.
    func isFullyDownloaded(_ item: VaultItem) -> Bool {
        downloadedURL(for: item) != nil
            && (!item.isLivePhoto || pairedDownloadedURL(for: item) != nil)
    }

    // Unduhan terstruktur: satu tugas bersama per item, maksimal 3
    // potongan berjalan bersamaan lewat gerbang global, progress byte
    // nyata, cache potongan untuk melanjutkan, lalu fase menggabungkan
    // dan memverifikasi sha256. Semua pemanggil (viewer, file manager,
    // simpan, bagikan) menunggu tugas yang sama, tidak dobel.
    private func documentParts(stored: [VaultPart]?, fileSize: Int64,
                       fileId: String?, messageId: Int?,
                       botId: String?, botUsername: String?)
        throws -> [VaultPart] {
        if let stored, !stored.isEmpty {
            return stored.sorted { $0.index < $1.index }
        }
        guard fileSize <= maxDownloadBytes else {
            throw VaultError.message("File lama ini \(formatBytes(fileSize)) tersimpan sebagai satu dokumen dan melebihi batas unduh Bot API 20 MB. Buka channel Telegram untuk mengambilnya langsung.")
        }
        guard let fileId else {
            throw VaultError.message("File belum terupload, jadi belum bisa diunduh.")
        }
        return [VaultPart(index: 0, messageId: messageId ?? 0,
                          telegramFileId: fileId, size: fileSize,
                          botId: botId, botUsername: botUsername)]
    }

    func videoSource(_ item: VaultItem, prefetch: Int, cacheMB: Int, posterOnly: Bool = false) throws -> VideoStream {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-NavigationFixture"), let clip = StreamFixture.movie {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StreamFixture.self]
            let size = Int64(clip.count)
            let layout = try VideoLayout(parts: [(0, 1100), (1, size - 1100)], total: size)
            return try VideoStream(layout: layout, ext: "mp4", prefetch: prefetch, cacheMB: cacheMB,
                                   configuration: config) { URL(string: "https://test.invalid/\($0)")! }
        }
        #endif
        guard item.kind == .video, item.status == .done else { throw VideoStreamError.unavailable }
        let parts = try documentParts(stored: item.parts, fileSize: item.primaryFileSize,
                                      fileId: item.telegramFileId, messageId: item.telegramMessageId,
                                      botId: item.botId, botUsername: item.botUsername)
        let layout = try VideoLayout(parts: parts.map { ($0.index, $0.size) }, total: item.primaryFileSize)
        let sources = try parts.map { part -> (TelegramAPI, String) in
            guard let api = ownerAPI(forBotId: part.botId) else {
                throw VaultError.message(missingBotMessage(botId: part.botId, recordedUsername: part.botUsername))
            }
            return (api, part.telegramFileId)
        }
        let ext = (item.fileName as NSString).pathExtension.lowercased()
        let config = URLSessionConfiguration.ephemeral
        if posterOnly {
            config.allowsCellularAccess = false
            config.timeoutIntervalForResource = 45
        }
        return try VideoStream(layout: layout, ext: ext, prefetch: prefetch, cacheMB: cacheMB,
                               configuration: config) { index in
            let (api, id) = sources[index]
            return try await api.fileURL(fileId: id)
        }
    }

    private func validatePhotoParts(_ parts: [VaultPart], size: Int64, label: String) throws {
        guard PhotoRecovery.valid(parts.map { ($0.index, $0.size, $0.telegramFileId) }, expected: size) else {
            throw VaultError.message("\(label) tidak lengkap di indeks Telegram. Periksa cadangan sebelum menghapus foto asli.")
        }
    }

    func viewingPhoto(_ id: UUID, active: Bool) {
        if active {
            visiblePhotos.insert(id)
            if item(id: id)?.downloadedName?.hasPrefix("preview-") == true { previewUse[id] = Date() }
        } else {
            visiblePhotos.remove(id)
        }
    }

    private func trimPreviews() {
        let entries = items.compactMap { item -> (UUID, Int64, Date)? in
            guard item.downloadedName?.hasPrefix("preview-") == true else { return nil }
            return (item.id, item.fileSize, previewUse[item.id] ?? .distantPast)
        }
        let victims = Set(PhotoRecovery.evictions(entries, protected: visiblePhotos.union(downloadTasks.keys)))
        guard !victims.isEmpty else { return }
        var revised = items
        for i in revised.indices where victims.contains(revised[i].id) {
            let id = revised[i].id
            for name in [revised[i].downloadedName, revised[i].livePhoto?.downloadedName].compactMap({ $0 })
                where name.hasPrefix("preview-\(id.uuidString)") && name == (name as NSString).lastPathComponent {
                try? FileManager.default.removeItem(at: LocalFiles.downloadsDir.appendingPathComponent(name))
            }
            revised[i].downloadedName = nil
            revised[i].livePhoto?.downloadedName = nil
            previewUse[id] = nil
            transfers.remove(itemId: id, direction: .download)
        }
        items = revised
        saveIndex()
    }

    func download(_ item: VaultItem, preview: Bool = false, recheck: Bool = false) async throws -> URL {
        if let running = downloadTasks[item.id] {
            if recheck { throw VaultError.message("Tunggu sampai unduhan selesai, lalu periksa kembali.") }
            return try await running.value
        }
        let auto = (preview || item.downloadedName?.hasPrefix("preview-") == true)
            && item.kind == .photo && item.fileSize > 0 && item.fileSize <= PhotoRecovery.maximumAutomaticSize
            && (item.downloadedName == nil || item.downloadedName?.hasPrefix("preview-") == true)
        if auto { previewUse[item.id] = Date() }
        if !recheck, let existing = downloadedURL(for: item), isFullyDownloaded(item) {
            transfers.complete(itemId: item.id, direction: .download)
            return existing
        }
        let task = Task { [weak self] () throws -> URL in
            guard let self else { throw CancellationError() }
            defer {
                self.downloadTasks[item.id] = nil
                if auto { self.trimPreviews() }
            }
            return try await self.performDownload(item, preview: auto, recheck: recheck)
        }
        downloadTasks[item.id] = task
        return try await task.value
    }

    // Mulai unduhan tanpa menunggu, untuk tombol Coba lagi di tab
    // Transfer. Kegagalan tercatat di status transfer.
    func startDownload(_ item: VaultItem) {
        guard !isFullyDownloaded(item), downloadTasks[item.id] == nil else { return }
        Task { [weak self] in
            _ = try? await self?.download(item)
        }
    }

    func cancelDownload(_ item: VaultItem) {
        downloadTasks[item.id]?.cancel()
    }

    func retryDownload(_ item: VaultItem) {
        startDownload(item)
    }

    private func partCacheURL(itemId: UUID, index: Int) -> URL {
        LocalFiles.downloadPartsDir
            .appendingPathComponent("\(itemId.uuidString)-\(index).part")
    }

    private func cachedPartSize(itemId: UUID, index: Int) -> Int64? {
        let url = partCacheURL(itemId: itemId, index: index)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value,
              size > 0 else { return nil }
        return size
    }

    private func performDownload(_ item: VaultItem, preview: Bool, recheck: Bool) async throws -> URL {
        let itemId = item.id
        #if DEBUG && targetEnvironment(simulator)
        let fixture = !fixtureDocuments.isEmpty
        #else
        let fixture = false
        #endif
        do {
            guard fixture || api != nil else {
                throw VaultError.message("Belum terhubung ke Telegram.")
            }
            // Dokumen yang diunduh: file utama dan, untuk Live Photo,
            // video pasangannya. Kunci cache pasangan diberi offset.
            struct DownloadDocument {
                let parts: [VaultPart]
                let size: Int64
                let sha256: String?
                let fileName: String
                let paired: Bool
                let displayOffset: Int
                var keyOffset: Int { paired ? 10000 : 0 }
            }
            let primaryParts = try documentParts(
                stored: item.parts, fileSize: item.primaryFileSize,
                fileId: item.telegramFileId, messageId: item.telegramMessageId,
                botId: item.botId, botUsername: item.botUsername)
            var documents = [DownloadDocument(
                parts: primaryParts, size: item.primaryFileSize,
                sha256: item.sha256, fileName: item.fileName,
                paired: false, displayOffset: 0)]
            if let live = item.livePhoto {
                guard !(live.parts ?? []).isEmpty || live.telegramFileId != nil else {
                    throw VaultError.message("Indeks tidak memuat video pasangan. Pertahankan foto asli dan periksa cadangan Telegram.")
                }
                documents.append(DownloadDocument(
                    parts: try documentParts(
                        stored: live.parts, fileSize: live.fileSize,
                        fileId: live.telegramFileId,
                        messageId: live.telegramMessageId,
                        botId: live.botId, botUsername: live.botUsername),
                    size: live.fileSize, sha256: live.sha256,
                    fileName: live.fileName, paired: true,
                    displayOffset: primaryParts.count))
            }
            if item.isLivePhoto {
                for doc in documents {
                    try validatePhotoParts(doc.parts, size: doc.size, label: doc.paired ? "Video pasangan" : "Foto utama")
                }
            }
            let allParts = documents.flatMap { $0.parts }
            // Semua potongan harus bisa diunduh bot pemiliknya.
            for part in allParts where !fixture && ownerAPI(forBotId: part.botId) == nil {
                throw VaultError.message(missingBotMessage(
                    botId: part.botId, recordedUsername: part.botUsername))
            }
            let totalBytes = item.fileSize > 0
                ? item.fileSize
                : allParts.reduce(Int64(0)) { $0 + $1.size }
            transfers.begin(itemId: itemId, direction: .download,
                            phase: .waiting, totalBytes: totalBytes,
                            partCount: allParts.count)
            // Potongan yang sudah ada di cache dihitung sejak awal,
            // jadi coba lagi melanjutkan sisanya saja.
            var cached: [Int: Int64] = [:]
            var jobs: [(doc: DownloadDocument, part: VaultPart)] = []
            for doc in documents {
                for part in doc.parts {
                    let key = part.index + doc.keyOffset
                    if !recheck, let size = cachedPartSize(itemId: itemId, index: key),
                       part.size == 0 || size == part.size {
                        cached[key] = size
                    } else {
                        if cachedPartSize(itemId: itemId, index: key) != nil {
                            try? FileManager.default.removeItem(
                                at: partCacheURL(itemId: itemId, index: key))
                        }
                        jobs.append((doc, part))
                    }
                }
            }
            transfers.seedPartBytes(itemId: itemId, direction: .download, parts: cached)

            if !jobs.isEmpty {
                transfers.setPhase(itemId: itemId, direction: .download,
                                   phase: .downloadingFromTelegram,
                                   detail: jobs.count == allParts.count
                                       ? nil
                                       : "Melanjutkan \(jobs.count) dari \(allParts.count) bagian",
                                   partCount: allParts.count,
                                   totalBytes: totalBytes)
                try await withThrowingTaskGroup(of: Void.self) { group in
                    var nextPosition = 0
                    while nextPosition < min(3, jobs.count) {
                        let job = jobs[nextPosition]
                        nextPosition += 1
                        group.addTask {
                            try await self.downloadPart(
                                item: item, part: job.part,
                                partCount: allParts.count,
                                totalBytes: totalBytes,
                                keyOffset: job.doc.keyOffset,
                                displayOffset: job.doc.displayOffset)
                        }
                    }
                    while try await group.next() != nil {
                        if nextPosition < jobs.count {
                            let job = jobs[nextPosition]
                            nextPosition += 1
                            group.addTask {
                                try await self.downloadPart(
                                    item: item, part: job.part,
                                    partCount: allParts.count,
                                    totalBytes: totalBytes,
                                    keyOffset: job.doc.keyOffset,
                                    displayOffset: job.doc.displayOffset)
                            }
                        }
                    }
                }
            }
            if Task.isCancelled { throw CancellationError() }

            // Gabungkan tiap dokumen dari cache dan verifikasi.
            var destinations: [Bool: (url: URL, name: String)] = [:]
            for doc in documents {
                let ext = (doc.fileName as NSString).pathExtension
                let base = (preview ? "preview-" : "") + itemId.uuidString + (doc.paired ? "-live" : "")
                let name = ext.isEmpty ? base : "\(base).\(ext)"
                let destination = LocalFiles.downloadsDir.appendingPathComponent(name)
                let tempDestination = LocalFiles.downloadsDir
                    .appendingPathComponent("\(base).partial")
                transfers.setPhase(itemId: itemId, direction: .download,
                                   phase: .merging, fraction: 0.92,
                                   detail: doc.parts.count > 1
                                       ? "Menggabungkan \(doc.parts.count) bagian"
                                       : "Menyiapkan file",
                                   partCount: allParts.count,
                                   totalBytes: totalBytes)
                let partURLs = doc.parts.map {
                    partCacheURL(itemId: itemId, index: $0.index + doc.keyOffset)
                }
                try await Task.detached(priority: .utility) {
                    try? FileManager.default.removeItem(at: tempDestination)
                    FileManager.default.createFile(atPath: tempDestination.path, contents: nil)
                    let writer = try FileHandle(forWritingTo: tempDestination)
                    do {
                        for partURL in partURLs {
                            let reader = try FileHandle(forReadingFrom: partURL)
                            while true {
                                let chunk = reader.readData(ofLength: 1024 * 1024)
                                if chunk.isEmpty { break }
                                try writer.write(contentsOf: chunk)
                            }
                            try? reader.close()
                        }
                        try writer.close()
                    } catch {
                        try? writer.close()
                        try? FileManager.default.removeItem(at: tempDestination)
                        throw error
                    }
                }.value
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: tempDestination)
                    throw CancellationError()
                }
                transfers.setPhase(itemId: itemId, direction: .download,
                                   phase: .verifying, fraction: 0.97,
                                   detail: "Memeriksa ukuran dan sha256",
                                   partCount: allParts.count,
                                   totalBytes: totalBytes)
                let mergedSize = Int64((try? FileManager.default.attributesOfItem(
                    atPath: tempDestination.path)[.size] as? NSNumber)?.int64Value ?? 0)
                let expectedHash = doc.sha256
                let hashOK = await Task.detached(priority: .utility) {
                    expectedHash == nil
                        || sha256Hex(ofFileAt: tempDestination) == expectedHash
                }.value
                if (doc.size > 0 && mergedSize != doc.size) || !hashOK || (item.isLivePhoto && mergedSize == 0) {
                    try? FileManager.default.removeItem(at: tempDestination)
                    for part in doc.parts {
                        try? FileManager.default.removeItem(at: partCacheURL(
                            itemId: itemId, index: part.index + doc.keyOffset))
                    }
                    throw VaultError.message("Verifikasi hasil unduhan gagal. Cache potongan dibersihkan, coba unduh lagi.")
                }
                if Task.isCancelled || currentItem(itemId) == nil {
                    try? FileManager.default.removeItem(at: tempDestination)
                    throw CancellationError()
                }
                if FileManager.default.fileExists(atPath: destination.path) {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: tempDestination)
                } else {
                    try FileManager.default.moveItem(at: tempDestination, to: destination)
                }
                LocalFiles.protect(destination)
                for part in doc.parts {
                    try? FileManager.default.removeItem(at: partCacheURL(
                        itemId: itemId, index: part.index + doc.keyOffset))
                }
                destinations[doc.paired] = (destination, name)
            }
            guard let primary = destinations[false] else {
                throw VaultError.message("Hasil unduhan tidak ditemukan.")
            }

            var copy = currentItem(itemId) ?? item
            copy.downloadedName = primary.name
            if var live = copy.livePhoto, let paired = destinations[true] {
                live.downloadedName = paired.name
                copy.livePhoto = live
            }
            if copy.localIdentifier == nil, copy.metadata?.captureDate == nil,
               copy.kind != .file {
                let extracted = await MetadataExtractor.extract(
                    fileURL: primary.url, kind: copy.kind, asset: nil)
                if var existing = copy.metadata {
                    existing.mergeMissing(from: extracted)
                    copy.metadata = existing
                } else {
                    copy.metadata = extracted
                }
                if let capture = MetadataExtractor.saneCaptureDate(copy.metadata?.captureDate) {
                    copy.createdAt = capture
                }
                if copy.duration == nil {
                    copy.duration = copy.metadata?.durationSeconds
                }
            }
            guard var latest = currentItem(itemId), !Task.isCancelled else { throw CancellationError() }
            latest.downloadedName = primary.name
            latest.livePhoto?.downloadedName = destinations[true]?.name
            if latest.metadata == nil { latest.metadata = copy.metadata }
            if latest.localIdentifier == nil { latest.createdAt = copy.createdAt }
            if latest.duration == nil { latest.duration = copy.duration }
            update(latest)
            transfers.complete(itemId: itemId, direction: .download)
            return primary.url
        } catch {
            let wasCancelled = Task.isCancelled || error is CancellationError
                || (error as? URLError)?.code == .cancelled
            if wasCancelled {
                transfers.setPhase(itemId: itemId, direction: .download,
                                   phase: .cancelled,
                                   detail: "Unduhan dibatalkan, potongan yang selesai tetap di cache")
            } else {
                transfers.fail(itemId: itemId, direction: .download,
                               message: safeErrorText(error))
            }
            throw error
        }
    }

    private func downloadPart(item: VaultItem, part: VaultPart,
                              partCount: Int, totalBytes: Int64,
                              keyOffset: Int = 0,
                              displayOffset: Int = 0) async throws {
        #if DEBUG && targetEnvironment(simulator)
        if let bytes = fixtureDocuments[part.telegramFileId] {
            if ProcessInfo.processInfo.arguments.contains("-SlowMediaFixture") {
                transfers.setPhase(itemId: item.id, direction: .download,
                                   phase: .downloadingFromTelegram, fraction: 0.42)
                try await Task.sleep(nanoseconds: 60_000_000_000)
            }
            try bytes.write(to: partCacheURL(itemId: item.id, index: part.index + keyOffset), options: .atomic)
            return
        }
        #endif
        // Unduh memakai bot pemilik potongan ini.
        guard let api = ownerAPI(forBotId: part.botId) else {
            throw VaultError.message(missingBotMessage(
                botId: part.botId, recordedUsername: part.botUsername))
        }
        let itemId = item.id
        var stallRetries = 0
        while true {
        try await downloadGate.acquire()
        transfers.transferStarted(itemId: itemId, direction: .download)
        do {
            transfers.setPhase(itemId: itemId, direction: .download,
                               phase: .downloadingFromTelegram,
                               partIndex: displayOffset + part.index,
                               partCount: partCount,
                               totalBytes: totalBytes)
            let destination = partCacheURL(
                itemId: itemId, index: part.index + keyOffset)
            try await api.downloadFile(fileId: part.telegramFileId, to: destination) { [weak self] written, _ in
                Task { @MainActor in
                    guard let self else { return }
                    let sent = self.transfers.transferredBytes(
                        itemId: itemId, direction: .download)
                    let fraction = totalBytes > 0
                        ? 0.9 * Double(min(sent, totalBytes)) / Double(totalBytes)
                        : 0
                    self.transfers.recordPartBytes(
                        itemId: itemId, direction: .download,
                        partIndex: part.index + keyOffset,
                        partBytesSent: written,
                        phase: .downloadingFromTelegram, fraction: fraction,
                        partCount: partCount, totalBytes: totalBytes,
                        displayPartIndex: displayOffset + part.index)
                }
            }
            // Periksa ukuran sebelum melepas gerbang, agar catch tidak
            // melepas slot yang sama untuk kedua kalinya.
            let size = cachedPartSize(
                itemId: itemId, index: part.index + keyOffset) ?? part.size
            if part.size > 0, size != part.size {
                try? FileManager.default.removeItem(at: destination)
                throw VaultError.message("Bagian \(part.index + 1) terunduh tidak utuh. Coba lagi untuk melanjutkannya.")
            }
            LocalFiles.protect(destination)
            let sent = transfers.transferredBytes(itemId: itemId, direction: .download)
            transfers.recordPartBytes(
                itemId: itemId, direction: .download,
                partIndex: part.index + keyOffset,
                partBytesSent: size, phase: .downloadingFromTelegram,
                fraction: totalBytes > 0
                    ? 0.9 * Double(min(sent, totalBytes)) / Double(totalBytes) : 0,
                partCount: partCount, totalBytes: totalBytes, force: true,
                displayPartIndex: displayOffset + part.index)
            transfers.transferEnded(itemId: itemId, direction: .download)
            await downloadGate.release()
            return
        } catch {
            transfers.transferEnded(itemId: itemId, direction: .download)
            await downloadGate.release()
            // Macet: unduh ulang potongan ini otomatis, maksimal 3
            // kali dengan backoff di luar gerbang. Potongan lain yang
            // sudah selesai tetap di cache.
            guard error.isRetryableStall, !Task.isCancelled else {
                throw error
            }
            stallRetries += 1
            guard stallRetries <= 3 else {
                throw VaultError.message(
                    "Unduhan macet berulang kali. Periksa koneksi, lalu coba lagi.")
            }
            transfers.resetPartBytes(itemId: itemId, direction: .download,
                                     partIndex: part.index + keyOffset)
            transfers.setPhase(
                itemId: itemId, direction: .download,
                phase: .downloadingFromTelegram,
                detail: "Koneksi macet, mencoba lagi",
                partIndex: displayOffset + part.index,
                partCount: partCount,
                totalBytes: totalBytes)
            try await Task.sleep(
                nanoseconds: UInt64(Double(stallRetries) * 3 * 1_000_000_000))
            if Task.isCancelled { throw CancellationError() }
        }
        }
    }

    func ensureMetadata(for item: VaultItem) async {
        guard let current = items.first(where: { $0.id == item.id }) else { return }
        let needsExtraction = current.metadata == nil
            || (current.metadata?.deviceModel == nil && current.kind != .file)
            || (current.metadata?.captureDate == nil && current.kind != .file)
            || (current.metadata?.placeName == nil && current.metadata?.placeNameChecked != true && current.metadata?.latitude != nil)
        guard needsExtraction else { return }
        var updated = current
        var extracted: MediaMetadata?
        if current.status != .done, let localId = current.localIdentifier,
           let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localId], options: nil).firstObject {
            extracted = await MetadataExtractor.extract(asset: asset, fileName: current.fileName,
                                                        kind: current.kind)
        } else if current.kind != .file,
                  let fileURL = downloadedURL(for: current) ?? current.stagedFileURL,
                  FileManager.default.fileExists(atPath: fileURL.path) {
            // Item lama dari Files: baca metadata dari salinan lokal yang ada.
            extracted = await MetadataExtractor.extract(fileURL: fileURL, kind: current.kind,
                                                        asset: nil)
        }
        if let extracted {
            if var existing = updated.metadata {
                var merged = extracted
                merged.mergeMissing(from: existing)
                existing = merged
                updated.metadata = existing
            } else {
                updated.metadata = extracted
            }
        } else if var meta = updated.metadata {
            await MetadataExtractor.fillPlaceName(&meta)
            updated.metadata = meta
        } else {
            return
        }
        if updated.duration == nil {
            updated.duration = updated.metadata?.durationSeconds
        }
        // Perbarui tanggal kelompok ke tanggal ambil metadata untuk item
        // bukan Photo Library. Caption Telegram lama tidak diubah.
        if updated.localIdentifier == nil,
           let capture = MetadataExtractor.saneCaptureDate(updated.metadata?.captureDate) {
            updated.createdAt = capture
        }
        // Metadata extraction can finish after a Telegram download. Keep the
        // latest file references and any edits made while awaiting geocoding.
        guard var latest = currentItem(item.id) else { return }
        latest.metadata = updated.metadata
        if latest.duration == nil { latest.duration = updated.duration }
        if latest.localIdentifier == nil { latest.createdAt = updated.createdAt }
        update(latest)
    }

    // Mengembalikan true bila ada pesan channel yang tidak bisa dihapus
    // bot karena sudah lebih dari 48 jam; itemnya tetap terhapus lokal.
    @discardableResult
    func delete(_ item: VaultItem) async throws -> Bool {
        if let current = currentItem(item.id), current.status == .done && current.deletedAt == nil {
            try setTrashed([item.id], trash: true)
            return false
        }
        // Item yang sedang diupload dihapus lewat jalur batal agar transfer
        // berhenti dulu dan potongan yang baru tercatat ikut terhapus.
        // Jalur batal itu sendiri memanggil delete lagi dengan penanda
        // deletingItemIds, jadi tidak berputar.
        if let task = activeItemTasks[item.id], !deletingItemIds.contains(item.id),
           currentItem(item.id)?.status == .uploading {
            cancelRequestedIds.insert(item.id)
            task.cancel()
            return false
        }
        var hitTooOldToDelete = false
        if api != nil {
            // Hapus pesan memakai bot pemilik tiap potongan. Bila bot
            // pemilik sudah tidak terdaftar, berhenti dengan pesan
            // jelas dan item tidak dihapus dari indeks.
            var targets: [(messageId: Int, botId: String?, username: String?)] = []
            if let parts = item.parts, !parts.isEmpty {
                targets = parts.map {
                    ($0.messageId, $0.botId, $0.botUsername)
                }
            } else if let messageId = item.telegramMessageId {
                targets = [(messageId, item.botId, item.botUsername)]
            }
            // Hapus item menghapus pesan kedua komponen Live Photo.
            if let parts = item.livePhoto?.parts, !parts.isEmpty {
                targets += parts.map {
                    ($0.messageId, $0.botId, $0.botUsername)
                }
            } else if let messageId = item.livePhoto?.telegramMessageId {
                targets.append((messageId, item.livePhoto?.botId,
                                item.livePhoto?.botUsername))
            }
            for target in targets {
                guard let ownerAPI = ownerAPI(forBotId: target.botId) else {
                    throw VaultError.message(missingBotMessage(
                        botId: target.botId,
                        recordedUsername: target.username))
                }
                do {
                    try await ownerAPI.deleteMessage(
                        chatId: channelId, messageId: target.messageId)
                } catch {
                    let text = safeErrorText(error)
                    // Pesan yang sudah terhapus pada percobaan sebelumnya dilewati.
                    if text.localizedCaseInsensitiveContains("not found") { continue }
                    // Pesan lebih dari 48 jam tidak bisa dihapus bot.
                    // Lanjutkan potongan lain, lalu hapus lokal; jangan
                    // gagalkan seluruh penghapusan dengan error mentah.
                    if isTooOldToDeleteError(error) {
                        hitTooOldToDelete = true
                        continue
                    }
                    throw error
                }
            }
        }
        if let thumb = item.thumbnailName {
            try? FileManager.default.removeItem(at: LocalFiles.thumbsDir.appendingPathComponent(thumb))
        }
        if let downloaded = item.downloadedName {
            try? FileManager.default.removeItem(at: LocalFiles.downloadsDir.appendingPathComponent(downloaded))
        }
        if let downloaded = item.livePhoto?.downloadedName {
            try? FileManager.default.removeItem(at: LocalFiles.downloadsDir.appendingPathComponent(downloaded))
        }
        if let staged = item.stagedFileURL {
            try? FileManager.default.removeItem(at: staged)
        }
        downloadTasks[item.id]?.cancel()
        downloadTasks[item.id] = nil
        for part in item.parts ?? [] {
            try? FileManager.default.removeItem(
                at: partCacheURL(itemId: item.id, index: part.index))
        }
        for part in item.livePhoto?.parts ?? [] {
            try? FileManager.default.removeItem(
                at: partCacheURL(itemId: item.id, index: part.index + 10000))
        }
        transfers.remove(itemId: item.id)
        if item.deletedAt != nil {
            try commitTrash(items.filter { $0.id != item.id })
        } else {
            items.removeAll { $0.id == item.id }
            saveIndex()
        }
        return hitTooOldToDelete
    }
    private var exclusionsKey: String { "deletedAssets-" + channelId }

    private func rememberDeletion(_ removed: [VaultItem]) {
        var ids = Set(defaults.stringArray(forKey: exclusionsKey) ?? [])
        ids.formUnion(removed.filter { $0.isGalleryOrigin }.compactMap { $0.localIdentifier })
        defaults.set(Array(ids), forKey: exclusionsKey)
    }

    // Write once per batch and publish only after the atomic write succeeds.
    private func commitTrash(_ next: [VaultItem]) throws {
        guard !indexLoadFailed else { throw VaultError.message("Indeks tidak terbaca.") }
        try JSONEncoder().encode(next).write(to: LocalFiles.indexURL,
                                              options: [.atomic, .completeFileProtection])
        items = next
        indexBackup.changed(self)
    }

    func setTrashed(_ ids: Set<UUID>, trash: Bool) throws {
        var next = items
        let now = Date()
        var count = 0
        for i in next.indices where ids.contains(next[i].id) {
            guard next[i].status == .done, (next[i].deletedAt == nil) == trash,
                  !deletingItemIds.contains(next[i].id) else {
                throw VaultError.message("Hanya item yang selesai diunggah dan tidak sedang dihapus yang dapat dipindahkan.")
            }
            if let date = next[i].deletedAt, TrashPolicy.remaining(date) == 0 {
                throw VaultError.message("Masa pemulihan sudah habis.")
            }
            next[i].deletedAt = trash ? now : nil
            count += 1
        }
        guard count == ids.count, count > 0 else { throw VaultError.message("Pilihan sudah berubah.") }
        try commitTrash(next)
    }

    func expireTrash() {
        let expired = items.filter { item in
            guard let date = item.deletedAt, item.status == .done else { return false }
            return TrashPolicy.remaining(date) == 0 && !deletingItemIds.contains(item.id)
                && downloadTasks[item.id] == nil
        }
        guard !expired.isEmpty else { return }
        let ids = Set(expired.map { $0.id })
        do {
            try commitTrash(items.filter { !ids.contains($0.id) })
            rememberDeletion(expired)
            transfers.removeMany(itemIds: ids)
            for item in expired {
                for name in [item.downloadedName, item.livePhoto?.downloadedName].compactMap({ $0 }) {
                    if name == (name as NSString).lastPathComponent, name != ".", name != "..", !name.isEmpty {
                        try? FileManager.default.removeItem(at: LocalFiles.downloadsDir.appendingPathComponent(name))
                    }
                }
                if let name = item.thumbnailName, name == (name as NSString).lastPathComponent,
                   name != ".", name != "..", !name.isEmpty {
                    try? FileManager.default.removeItem(at: LocalFiles.thumbsDir.appendingPathComponent(name))
                }
            }
        } catch { statusMessage = "Gagal membersihkan Baru Dihapus." }
    }

    func purgeTrash(_ id: UUID) async throws -> Bool {
        guard let item = currentItem(id), item.deletedAt != nil, item.status == .done,
              api != nil, deletingItemIds.insert(id).inserted else {
            throw VaultError.message("Item atau bot tidak tersedia.")
        }
        defer { deletingItemIds.remove(id) }
        let retained = try await delete(item)
        rememberDeletion([item])
        return retained
    }

    func removeLocalOnly(_ item: VaultItem) {
        downloadTasks[item.id]?.cancel()
        downloadTasks[item.id] = nil
        transfers.remove(itemId: item.id)
        if let thumb = item.thumbnailName {
            try? FileManager.default.removeItem(at: LocalFiles.thumbsDir.appendingPathComponent(thumb))
        }
        if let staged = item.stagedFileURL {
            try? FileManager.default.removeItem(at: staged)
        }
        items.removeAll { $0.id == item.id }
        saveIndex()
    }

    // MARK: Cache

    private func storageCategory(_ item: VaultItem) -> LocalMedia {
        switch item.kind {
        case .photo: return .photos
        case .video: return .videos
        case .file: return .files
        }
    }

    var storageSnapshot: MediaStorage {
        var owners = [UUID: LocalMedia]()
        for item in items { owners[item.id] = storageCategory(item) }
        return MediaStorage.scan(downloads: LocalFiles.downloadsDir, thumbnails: LocalFiles.thumbsDir,
                                 owners: owners)
    }

    private func invalidatePosters() {
        posterRevision &+= 1
        ThumbnailImageCache.clear()
        MapPinThumbnailCache.clear()
        posters.cancel()
    }

    func clearCache(_ category: LocalMedia? = nil) throws {
        guard downloadTasks.isEmpty, activeItemTasks.isEmpty, !BackupTransport.shared.hasRestored,
              UIApplication.shared.isProtectedDataAvailable, !indexLoadFailed else {
            throw VaultError.message("Tunggu hingga transfer selesai dan perangkat terbuka.")
        }
        let snapshot = storageSnapshot
        try snapshot.clear(category)
        var updated = items
        if category == .thumbnails {
            invalidatePosters()
            for i in updated.indices { updated[i].thumbnailName = nil }
        } else {
            for i in updated.indices where category == nil || storageCategory(updated[i]) == category {
                let id = updated[i].id
                previewUse[id] = nil
                updated[i].downloadedName = nil
                updated[i].livePhoto?.downloadedName = nil
                transfers.remove(itemId: id, direction: .download)
            }
        }
        items = updated
        if !saveIndex() { throw VaultError.message("Indeks lokal belum berhasil disimpan.") }
    }

    func onForeground() {
        BackgroundScheduler.finishGrace()
        unlockUploads()
        guard !indexLoadFailed else { return }
        expireTrash()
        importShareInbox()
        refreshPhotoAuth()
        Task { await refreshChannelInfo() }
        if autoEnabled && isConnected {
            Task {
                await scanPhotoLibrary()
                processQueue()
            }
        } else if isConnected {
            processQueue()
        }
    }
}

// Field staging disimpan terpisah agar VaultItem tetap sederhana di Core.swift.
extension VaultItem {
    var stagedPath: String? {
        get { UserDefaults.standard.string(forKey: "staging-\(id.uuidString)") }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: "staging-\(id.uuidString)")
            } else {
                UserDefaults.standard.removeObject(forKey: "staging-\(id.uuidString)")
            }
        }
    }
    var stagedFileURL: URL? {
        guard let stagedPath else { return nil }
        let url = LocalFiles.baseDir.appendingPathComponent(stagedPath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

// MARK: - Ekspor original dari Photos

enum PhotoExporter {
    static func isLivePhoto(_ asset: PHAsset) -> Bool {
        asset.mediaType == .image && asset.mediaSubtypes.contains(.photoLive)
            && pairedVideoResource(asset) != nil
    }

    static func pairedVideoResource(_ asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        return resources.first(where: { $0.type == .pairedVideo })
            ?? resources.first(where: { $0.type == .fullSizePairedVideo })
    }

    static func resourceSize(_ resource: PHAssetResource?) -> Int64 {
        (resource?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
    }

    // Komponen placeholder Live Photo untuk item baru dari galeri.
    static func livePhotoComponent(for asset: PHAsset) -> LivePhotoComponent? {
        guard isLivePhoto(asset), let paired = pairedVideoResource(asset) else {
            return nil
        }
        return LivePhotoComponent(fileName: paired.originalFilename,
                                  fileSize: resourceSize(paired))
    }

    static func exportOriginal(asset: PHAsset, progress: @escaping (Double) -> Void) async throws -> URL {
        let resources = PHAssetResource.assetResources(for: asset)
        // Untuk Live Photo yang diambil adalah foto still, bukan video
        // pasangannya; pasangan diekspor terpisah.
        let still = resources.first(where: { $0.type == .photo })
            ?? resources.first(where: { $0.type == .fullSizePhoto })
        guard let resource = (asset.mediaType == .video
                ? resources.first(where: { $0.type == .video })
                    ?? resources.first(where: { $0.type == .fullSizeVideo })
                : still)
                ?? resources.first(where: { $0.type != .pairedVideo
                    && $0.type != .fullSizePairedVideo })
                ?? resources.first else {
            throw VaultError.message("Sumber file asli tidak ditemukan di galeri.")
        }
        return try await exportResource(resource, progress: progress)
    }

    static func exportPairedVideo(asset: PHAsset,
                                  progress: @escaping (Double) -> Void) async throws -> URL {
        guard let resource = pairedVideoResource(asset) else {
            throw VaultError.message("Video pasangan Live Photo tidak ditemukan di galeri.")
        }
        return try await exportResource(resource, progress: progress)
    }

    private static func exportResource(_ resource: PHAssetResource,
                                       progress: @escaping (Double) -> Void) async throws -> URL {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString)-\(resource.originalFilename)")
        // requestData (bukan writeData) karena mengembalikan ID
        // permintaan, jadi jeda/batal benar-benar menghentikan unduhan
        // iCloud yang sedang berjalan. Data ditulis mengalir ke file.
        // Kotak ini juga menjaga continuation selesai tepat sekali dan
        // mencatat aktivitas terakhir untuk watchdog kemacetan, karena
        // completion handler Photos tidak selalu dipanggil setelah
        // permintaan dibatalkan.
        final class ExportBox: @unchecked Sendable {
            private let lock = NSLock()
            private var requestId: PHAssetResourceDataRequestID?
            private var continuation: CheckedContinuation<Void, Error>?
            private var cancelled = false
            private var finished = false
            private var writeError: Error?
            private var lastActivityAt = Date()

            func setContinuation(_ continuation: CheckedContinuation<Void, Error>) {
                lock.lock()
                self.continuation = continuation
                let shouldCancel = cancelled
                lock.unlock()
                if shouldCancel { finish(throwing: CancellationError()) }
            }

            func set(_ id: PHAssetResourceDataRequestID) {
                lock.lock(); requestId = id; let shouldCancel = cancelled; lock.unlock()
                if shouldCancel {
                    PHAssetResourceManager.default().cancelDataRequest(id)
                }
            }

            func touch() {
                lock.lock()
                lastActivityAt = Date()
                lock.unlock()
            }

            func cancel() {
                lock.lock(); cancelled = true; let id = requestId; lock.unlock()
                if let id {
                    PHAssetResourceManager.default().cancelDataRequest(id)
                }
                // Bila completion tidak pernah datang setelah batal,
                // selesaikan sendiri agar ekspor tidak menggantung.
                DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [weak self] in
                    self?.finish(throwing: CancellationError())
                }
            }

            func recordWriteError(_ error: Error) {
                lock.lock()
                if writeError == nil { writeError = error }
                lock.unlock()
                cancel()
            }

            var storedWriteError: Error? {
                lock.lock(); defer { lock.unlock() }
                return writeError
            }

            // Tidak ada data atau kemajuan iCloud selama 120 detik
            // berarti macet. Batasnya longgar karena unduhan iCloud
            // video besar memang bisa lambat, tetapi tidak diam total.
            func checkStall(now: Date = Date()) {
                lock.lock()
                let stalled = !finished && !cancelled
                    && now.timeIntervalSince(lastActivityAt) > 120
                let id = requestId
                lock.unlock()
                guard stalled else { return }
                if let id {
                    PHAssetResourceManager.default().cancelDataRequest(id)
                }
                finish(throwing: VaultError.stalled(
                    "Unduhan dari iCloud macet. Periksa koneksi, lalu coba lagi."))
            }

            func finish() { resume(with: .success(())) }
            func finish(throwing error: Error) { resume(with: .failure(error)) }

            private func resume(with result: Result<Void, Error>) {
                lock.lock()
                guard !finished, let continuation else { lock.unlock(); return }
                finished = true
                self.continuation = nil
                lock.unlock()
                continuation.resume(with: result)
            }
        }
        let box = ExportBox()
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        options.progressHandler = { fraction in
            box.touch()
            progress(fraction)
        }
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let writer = try FileHandle(forWritingTo: destination)
        let watchdog = Task.detached(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                box.checkStall()
            }
        }
        defer { watchdog.cancel() }
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    box.setContinuation(continuation)
                    let requestId = PHAssetResourceManager.default().requestData(
                        for: resource, options: options,
                        dataReceivedHandler: { data in
                            box.touch()
                            do {
                                try writer.write(contentsOf: data)
                            } catch {
                                box.recordWriteError(error)
                            }
                        },
                        completionHandler: { error in
                            if let writeError = box.storedWriteError {
                                box.finish(throwing: writeError)
                            } else if let error {
                                box.finish(throwing: error)
                            } else {
                                box.finish()
                            }
                        })
                    box.set(requestId)
                }
            } onCancel: {
                box.cancel()
            }
            try writer.close()
        } catch {
            try? writer.close()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        if Task.isCancelled {
            try? FileManager.default.removeItem(at: destination)
            throw CancellationError()
        }
        return destination
    }
}

final class PhotoChangeObserver: NSObject, PHPhotoLibraryChangeObserver {
    private let onChange: () -> Void
    init(onChange: @escaping () -> Void) { self.onChange = onChange }
    func photoLibraryDidChange(_ changeInstance: PHChange) { onChange() }
}

// MARK: - Background tasks

enum BackgroundScheduler {
    static let processingId = "com.adit.cloudvaultfork.auto-upload"
    static let refreshId = "com.adit.cloudvaultfork.refresh"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: processingId, using: nil) { task in
            handle(task)
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshId, using: nil) { task in
            handle(task)
        }
    }

    static func schedule() {
        let processing = BGProcessingTaskRequest(identifier: processingId)
        processing.requiresNetworkConnectivity = true
        processing.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(processing)

        let refresh = BGAppRefreshTaskRequest(identifier: refreshId)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(refresh)
    }

    @MainActor private static var grace: UIBackgroundTaskIdentifier = .invalid

    @MainActor static func enteringBackground(_ store: Store) {
        schedule()
        guard store.isProcessing || store.isScanning, grace == .invalid else { return }
        grace = UIApplication.shared.beginBackgroundTask(withName: "Siapkan cadangan") {
            Task { @MainActor in finishGrace() }
        }
    }

    @MainActor static func finishGrace() {
        guard grace != .invalid else { return }
        let id = grace
        grace = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    private static func handle(_ task: BGTask) {
        // One owner completes the task. Expiration cancels the scheduler,
        // not the file transfers already handed to the system.
        let work = Task { @MainActor in
            schedule()
            let store = Store.shared
            guard UIApplication.shared.isProtectedDataAvailable else {
                task.setTaskCompleted(success: false)
                return
            }
            while !BackupTransport.shared.ready && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard !Task.isCancelled else { task.setTaskCompleted(success: false); return }
            store.unlockUploads()
            store.importShareInbox()
            if !Task.isCancelled && store.autoEnabled && store.isConnected {
                await store.scanPhotoLibrary()
            }
            if !Task.isCancelled { store.processQueue() }
            if task is BGProcessingTask {
                while !Task.isCancelled && (store.isProcessing || store.isScanning || !BackupTransport.shared.ready) {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            task.setTaskCompleted(success: !Task.isCancelled && UIApplication.shared.isProtectedDataAvailable)
        }
        task.expirationHandler = { work.cancel() }
    }
}
