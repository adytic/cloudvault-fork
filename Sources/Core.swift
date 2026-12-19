import Foundation
import Security
import Network
import UIKit
import ImageIO
import AVFoundation
import CryptoKit

// MARK: - Model

enum ItemKind: String, Codable {
    case photo, video, file
    var label: String {
        switch self {
        case .photo: return "Foto"
        case .video: return "Video"
        case .file: return "File"
        }
    }
}

enum ItemStatus: String, Codable {
    case waiting, uploading, done, failed, skipped, paused, cancelled
    var label: String {
        switch self {
        case .waiting: return "Menunggu"
        case .uploading: return "Mengupload"
        case .done: return "Terbackup"
        case .failed: return "Gagal"
        case .skipped: return "Dilewati"
        case .paused: return "Dijeda"
        case .cancelled: return "Dibatalkan"
        }
    }
}

struct VaultItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var localIdentifier: String?
    var fileName: String
    var kind: ItemKind
    var status: ItemStatus = .waiting
    var createdAt: Date
    var addedAt: Date = Date()
    var fileSize: Int64 = 0
    var telegramMessageId: Int?
    var telegramFileId: String?
    var thumbnailFileId: String?
    var duration: Double?
    var errorMessage: String?
    var retryCount: Int = 0
    var source: String = "manual" // auto, manual, file
    var thumbnailName: String?
    var downloadedName: String?
    // Field baru v1.1.0, semua optional agar JSON indeks lama tetap ter-decode.
    var parts: [VaultPart]?
    var sha256: String?
    var metadata: MediaMetadata?
    // Field baru v1.2.0, optional agar JSON lama tetap ter-decode.
    var folderId: UUID?
    var isStarred: Bool?
    var deletedAt: Date?
    // Field baru v1.3.0: asal item, "gallery" atau "files". Optional agar
    // JSON lama tetap ter-decode; dimigrasi saat indeks dimuat.
    var origin: String?
    // Field baru v1.6.0 multi bot: bot pemilik pesan utama/thumbnail.
    // Optional agar JSON lama tetap ter-decode; kosong berarti bot utama.
    var botId: String?
    var botUsername: String?
    // Field baru v1.8.6: kunci burst Photo Library (burstIdentifier).
    // Optional agar JSON lama tetap ter-decode; kosong berarti bukan
    // bagian burst yang diketahui atau berasal dari Files/share sheet.
    var burstKey: String?
    // Field baru v1.8.0: komponen video pasangan Live Photo. Optional
    // agar JSON lama tetap ter-decode. fileSize item adalah total
    // kedua komponen; ukuran foto still adalah sisanya.
    var livePhoto: LivePhotoComponent?

    var isLivePhoto: Bool { livePhoto != nil }
    var primaryFileSize: Int64 {
        guard let livePhoto, livePhoto.fileSize > 0, fileSize > livePhoto.fileSize else {
            return fileSize
        }
        return fileSize - livePhoto.fileSize
    }

    var effectiveOrigin: String {
        if let origin, origin == "gallery" || origin == "files" { return origin }
        return (folderId != nil || source == "file") ? "files" : "gallery"
    }
    var isGalleryOrigin: Bool { effectiveOrigin == "gallery" }
    var isFilesOrigin: Bool { effectiveOrigin == "files" }
    var originLabel: String { isFilesOrigin ? "File" : "Galeri" }

    // Heuristik batas hapus Bot API: pesan di channel kemungkinan besar
    // sudah tidak bisa dihapus bot bila itemnya diunggah lebih dari
    // 48 jam lalu (addedAt adalah tanggal unggah). Bukan bukti pasti,
    // karena antrean besar bisa membuat unggahan selesai belakangan;
    // respons error "message can't be deleted" tetap yang menentukan.
    var likelyTooOldToDelete: Bool {
        status == .done
            && (telegramMessageId != nil || !(parts ?? []).isEmpty)
            && addedAt < Date().addingTimeInterval(-48 * 3600)
    }

    var partCount: Int { (parts?.count ?? 0) + (livePhoto?.parts?.count ?? 0) }
    var isChunked: Bool { partCount > 1 }
    // Item lama satu file di atas batas unduh Bot API, belum ter-chunk.
    var isLegacyOversize: Bool {
        partCount == 0 && fileSize > maxDownloadBytes && status == .done
    }

    var category: String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch kind {
        case .photo: return "Images"
        case .video: return "Videos"
        case .file:
            if ["mp3", "m4a", "wav", "ogg", "flac"].contains(ext) { return "Audio" }
            if ext == "pdf" { return "PDFs" }
            if ["zip", "rar", "7z", "tar", "gz"].contains(ext) { return "Archives" }
            return "Documents"
        }
    }
}

// Satu potongan file hasil chunking. File besar dipecah per 19 MB agar tiap
// potongan di bawah batas unduh Bot API 20 MB dan bisa digabung lagi.
struct VaultPart: Codable, Equatable {
    var index: Int
    var messageId: Int
    var telegramFileId: String
    var size: Int64
    // Bot yang mengirim potongan ini. Optional agar indeks lama tetap
    // ter-decode; kosong berarti bot utama. Unduh dan hapus pesan
    // memakai bot pemilik ini.
    var botId: String?
    var botUsername: String?
}

// Komponen video pasangan Live Photo. Diupload sebagai dokumen
// Telegram terpisah dengan chunk dan pencatatan bot pemilik yang sama
// seperti file utama, tetapi tetap satu item di galeri.
struct LivePhotoComponent: Codable, Equatable {
    var fileName: String
    var fileSize: Int64 = 0
    var sha256: String?
    var parts: [VaultPart]?
    var telegramMessageId: Int?
    var telegramFileId: String?
    var botId: String?
    var botUsername: String?
    var downloadedName: String?
}

// Satu bot Telegram yang terdaftar. Tokennya tidak pernah ada di sini,
// hanya di Keychain. Daftar ini aman disimpan di UserDefaults.
struct BotAccount: Identifiable, Codable, Equatable {
    var id: String
    var username: String
    var isPrimary: Bool
}

struct VaultFolder: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var parentId: UUID?
    var createdAt: Date = Date()
}

enum VaultError: LocalizedError {
    case message(String)
    case rateLimited(retryAfter: Int)
    // Transfer macet: tidak ada byte bergerak melewati ambang watchdog,
    // atau semua byte terkirim tetapi respons tidak kunjung datang.
    // Dibedakan dari batal oleh user agar bisa dicoba lagi otomatis.
    case stalled(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .rateLimited(let seconds):
            return "Batas Telegram tercapai, coba lagi dalam \(seconds) detik."
        case .stalled(let text): return text
        }
    }

    // Kemacetan dan putus jaringan sesaat layak dicoba lagi otomatis.
    // Batal oleh user (URLError.cancelled) sengaja tidak termasuk.
    var isRetryableStall: Bool {
        if case .stalled = self { return true }
        return false
    }
}

extension Error {
    var isRetryableStall: Bool {
        if let vault = self as? VaultError { return vault.isRetryableStall }
        if let urlError = self as? URLError {
            return urlError.code == .timedOut
                || urlError.code == .networkConnectionLost
        }
        return false
    }
}

func formatBytes(_ bytes: Int64) -> String {
    // Format Indonesia dengan koma desimal, contoh 4,1 MB dan 268 KB.
    let units = ["B", "KB", "MB", "GB", "TB"]
    var value = Double(max(bytes, 0))
    var unit = 0
    while value >= 1000, unit < units.count - 1 {
        value /= 1000
        unit += 1
    }
    if unit == 0 {
        return "\(bytes) B"
    }
    let decimals = value < 100 ? 1 : 0
    var text = String(format: "%.*f", decimals, value)
    if text.hasSuffix(".0") { text = String(text.dropLast(2)) }
    text = text.replacingOccurrences(of: ".", with: ",")
    return "\(text) \(units[unit])"
}

// Buang token bot dari teks apa pun sebelum ditampilkan. URL Bot API
// mengandung token, jadi pesan error jaringan tidak boleh tampil mentah.
func sanitizeSecrets(_ text: String) -> String {
    var result = text
    for token in KeychainStore.loadAllTokens() where !token.isEmpty {
        result = result.replacingOccurrences(of: token, with: "[token disembunyikan]")
    }
    result = result.replacingOccurrences(
        of: #"bot[0-9]{5,}:[A-Za-z0-9_-]{20,}"#,
        with: "bot[token disembunyikan]",
        options: .regularExpression)
    result = result.replacingOccurrences(
        of: #"[0-9]{5,}:[A-Za-z0-9_-]{30,}"#,
        with: "[token disembunyikan]",
        options: .regularExpression)
    return result
}

func safeErrorText(_ error: Error) -> String {
    sanitizeSecrets((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
}

// Bot API tidak bisa menghapus pesan yang sudah lebih dari 48 jam:
// deleteMessage mengembalikan "Bad Request: message can't be deleted".
// Kelas error ini bukan kegagalan umum; itemnya tetap bisa dihapus
// dari daftar lokal, hanya pesannya yang tetap ada di channel.
func isTooOldToDeleteError(_ error: Error) -> Bool {
    let text = safeErrorText(error).lowercased()
    return text.contains("can't be deleted")
        || text.contains("can not be deleted")
        || text.contains("cannot be deleted")
        || text.contains("message is too old")
        || text.contains("too old to delete")
}

func formatDuration(_ seconds: Double) -> String {
    let total = Int(seconds.rounded())
    if total >= 3600 {
        return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
    return String(format: "%d:%02d", total / 60, total % 60)
}

let maxDownloadBytes: Int64 = 20 * 1024 * 1024
// Ukuran satu potongan chunk: di bawah batas unduh 20 MB dan jauh di bawah
// batas upload Bot API 50 MB, jadi file sebesar apa pun bisa dicadangkan.
let chunkBytes: Int64 = 19 * 1024 * 1024

func sha256Hex(ofFileAt url: URL) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
        let chunk = handle.readData(ofLength: 1024 * 1024)
        if chunk.isEmpty { break }
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

// MARK: - Keychain

enum KeychainStore {
    private static let service = "com.adit.cloudvaultfork"
    private static let account = "botToken"

    // Akun Keychain per bot. Bot utama memakai akun lama agar token
    // yang sudah tersimpan tetap terbaca, bot tambahan per ID bot.
    static func accountName(forBotId botId: String?, isPrimary: Bool) -> String {
        if isPrimary || botId == nil { return account }
        return "botToken-\(botId!)"
    }

    static func saveToken(_ token: String, accountName: String = account) {
        deleteToken(accountName: accountName)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountName,
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    // Never delete the only copy of a recovery secret before writing its replacement.
    static func writeRecoverySecret(_ value: String, account: String, replacing: Bool) throws {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status: OSStatus
        if replacing {
            status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        } else {
            query.merge(attributes) { _, new in new }
            status = SecItemAdd(query as CFDictionary, nil)
        }
        guard status == errSecSuccess, loadToken(accountName: account) == value else {
            throw VaultError.message("Keychain belum dapat menyimpan kunci. Buka kunci iPhone lalu coba lagi.")
        }
    }

    static func hasRecoverySecret(_ account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func loadToken(accountName: String = account) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountName,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // Semua token bot yang tersimpan, hanya untuk menyensor teks error.
    static func loadAllTokens() -> [String] {
        var tokens: [String] = []
        if let primary = loadToken() { tokens.append(primary) }
        if let data = UserDefaults.standard.data(forKey: "botAccounts"),
           let bots = try? JSONDecoder().decode([BotAccount].self, from: data) {
            for bot in bots where !bot.isPrimary {
                if let token = loadToken(
                    accountName: accountName(forBotId: bot.id, isPrimary: false)) {
                    tokens.append(token)
                }
            }
        }
        return tokens
    }

    // Tulis ulang token lama agar aksesibilitasnya naik ke ThisDeviceOnly
    // (tidak ikut backup atau sinkron iCloud).
    static func migrateAccessibility() {
        if let token = loadToken() {
            saveToken(token)
        }
    }

    static func deleteToken(accountName: String = account) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountName
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Telegram Bot API

struct TelegramUser: Decodable {
    let id: Int64
    let firstName: String?
    let username: String?
    enum CodingKeys: String, CodingKey {
        case id, username
        case firstName = "first_name"
    }
}

struct TelegramChat: Decodable {
    let id: Int64
    let title: String?
    let type: String?
    let username: String?
    let pinnedMessage: ChannelPin?
    enum CodingKeys: String, CodingKey {
        case id, title, type, username
        case pinnedMessage = "pinned_message"
    }
}

struct TelegramFileInfo: Decodable {
    let fileId: String
    let fileSize: Int64?
    let thumbnail: TelegramThumbnail?
    enum CodingKeys: String, CodingKey {
        case fileId = "file_id"
        case fileSize = "file_size"
        case thumbnail
    }
}

struct TelegramThumbnail: Decodable {
    let fileId: String
    enum CodingKeys: String, CodingKey { case fileId = "file_id" }
}

struct TelegramMessage: Decodable {
    let messageId: Int
    let document: TelegramFileInfo?
    let video: TelegramFileInfo?
    let sticker: TelegramFileInfo?
    enum CodingKeys: String, CodingKey {
        case messageId = "message_id"
        case document, video, sticker
    }

    // A successful send may refer to a converted sticker or a resized photo.
    // Neither is proof that the original bytes can be restored.
    func backupFile(expectedSize: Int64) throws -> TelegramFileInfo {
        guard messageId > 0 else { throw UploadReceiptError.missingID }
        if document == nil && sticker != nil { throw UploadReceiptError.sticker }
        guard let file = document ?? video,
              !file.fileId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw UploadReceiptError.missingID
        }
        if let size = file.fileSize, size != expectedSize { throw UploadReceiptError.sizeChanged }
        return file
    }
}

// Telegram already accepted the message. Retrying it blindly creates duplicates.
enum UploadReceiptError: LocalizedError {
    case sticker, missingID, sizeChanged, missingTicket

    var errorDescription: String? {
        switch self {
        case .sticker: return "Telegram menerima stiker. Berkas asli belum dicadangkan."
        case .missingID: return "ID berkas asli tidak tersedia. Periksa channel sebelum mencoba lagi."
        case .sizeChanged: return "Ukuran berkas di Telegram berbeda. Cadangan belum terverifikasi."
        case .missingTicket: return "Referensi unggahan hilang. Periksa channel sebelum mencoba lagi."
        }
    }
}

struct TelegramFilePath: Decodable {
    let filePath: String?
    enum CodingKeys: String, CodingKey { case filePath = "file_path" }
}

private struct TelegramResponseParameters: Decodable {
    let retryAfter: Int?
    enum CodingKeys: String, CodingKey { case retryAfter = "retry_after" }
}

private struct TelegramResponse<T: Decodable>: Decodable {
    let ok: Bool
    let result: T?
    let description: String?
    let errorCode: Int?
    let parameters: TelegramResponseParameters?
    enum CodingKeys: String, CodingKey {
        case ok, result, description, parameters
        case errorCode = "error_code"
    }
    // HTTP 429 dari Bot API membawa parameters.retry_after.
    var rateLimitError: VaultError? {
        guard errorCode == 429 else { return nil }
        return .rateLimited(retryAfter: max(1, parameters?.retryAfter ?? 5))
    }
}

// Satu sesi upload bersama yang dipakai ulang untuk semua transfer, bukan
// sesi baru tiap potongan. Delegate memetakan task ke handler progress-nya
// agar beberapa transfer yang berjalan bersamaan tidak tertukar.
final class UploadSessionManager: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = UploadSessionManager()

    private let lock = NSLock()
    private var progressHandlers: [Int: (Int64, Int64) -> Void] = [:]

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 3
        // Timeout idle dan total yang masuk akal untuk potongan 19 MB.
        // Sebelumnya 300 dan 7200 detik, jadi transfer yang macet bisa
        // menggantung berjam-jam tanpa kabar. Watchdog di bawah adalah
        // penjaga utamanya, timeout ini pagar terakhirnya.
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 1200
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        lock.lock()
        let handler = progressHandlers[task.taskIdentifier]
        lock.unlock()
        handler?(totalBytesSent, totalBytesExpectedToSend)
    }

    // Kotak tugas agar pembatalan Swift Task bisa membatalkan URLSessionTask
    // yang sedang berjalan, termasuk bila batal datang sebelum tugas dibuat.
    // Sekaligus mencatat kemajuan byte untuk watchdog kemacetan.
    private final class TaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionUploadTask?
        private var cancelled = false
        private var stalled = false
        private var finished = false
        private let startedAt = Date()
        private var lastProgressAt = Date()
        private var sentBytes: Int64 = 0
        private var expectedBytes: Int64 = 0
        private var fullAt: Date?

        func set(_ task: URLSessionUploadTask) {
            lock.lock()
            self.task = task
            let shouldCancel = cancelled || stalled
            lock.unlock()
            if shouldCancel { task.cancel() }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let current = task
            lock.unlock()
            current?.cancel()
        }

        func recordProgress(sent: Int64, expected: Int64) {
            lock.lock()
            if sent > sentBytes {
                sentBytes = sent
                lastProgressAt = Date()
            }
            if expected > 0 { expectedBytes = expected }
            if expectedBytes > 0, sentBytes >= expectedBytes, fullAt == nil {
                fullAt = Date()
            }
            lock.unlock()
        }

        func markFinished() {
            lock.lock()
            finished = true
            lock.unlock()
        }

        var isStalled: Bool {
            lock.lock(); defer { lock.unlock() }
            return stalled
        }

        // Macet bila byte berhenti bergerak 45 detik, atau semua byte
        // sudah terkirim tetapi respons Telegram tidak datang dalam
        // 30 detik. Kasus kedua persis yang terlihat di screenshot:
        // 100 persen terkirim, status tidak pernah selesai.
        func checkStall(now: Date = Date()) {
            lock.lock()
            guard !finished, !cancelled, !stalled else { lock.unlock(); return }
            let idleLimit: TimeInterval
            let idleSince: Date
            if let fullAt {
                idleLimit = 30
                idleSince = fullAt
            } else {
                idleLimit = 45
                idleSince = max(startedAt, lastProgressAt)
            }
            guard now.timeIntervalSince(idleSince) > idleLimit else {
                lock.unlock()
                return
            }
            stalled = true
            let current = task
            lock.unlock()
            current?.cancel()
        }
    }

    func upload(request: URLRequest, fromFile fileURL: URL,
                progress: @escaping (Int64, Int64) -> Void) async throws -> Data {
        let box = TaskBox()
        // Watchdog memeriksa kemajuan tiap 2 detik selama tugas hidup.
        let watchdog = Task.detached(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                box.checkStall()
            }
        }
        defer { watchdog.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
                var taskRef: URLSessionUploadTask?
                let task = session.uploadTask(with: request, fromFile: fileURL) { [weak self] data, _, error in
                    box.markFinished()
                    if let self, let taskId = taskRef?.taskIdentifier {
                        self.lock.lock()
                        self.progressHandlers[taskId] = nil
                        self.lock.unlock()
                    }
                    if box.isStalled {
                        continuation.resume(throwing: VaultError.stalled(
                            "Koneksi macet, respons Telegram tidak datang."))
                    } else if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: data ?? Data())
                    }
                }
                taskRef = task
                lock.lock()
                progressHandlers[task.taskIdentifier] = { sent, expected in
                    box.recordProgress(sent: sent, expected: expected)
                    progress(sent, expected)
                }
                lock.unlock()
                box.set(task)
                task.resume()
            }
        } onCancel: {
            box.cancel()
        }
    }
}

// Body multipart yang sudah dibangun ke file sementara, siap di-stream
// dengan upload(fromFile:) tanpa memuat potongan ke memori.
struct PreparedDocumentUpload: Sendable {
    let bodyURL: URL
    let boundary: String

    func cleanup() {
        try? FileManager.default.removeItem(at: bodyURL)
    }
}

// Satu sesi unduhan bersama dengan progress byte nyata per tugas.
// Delegate memetakan task ke handler-nya agar unduhan paralel tidak
// tertukar, dan pembatalan Swift Task membatalkan URLSessionTask-nya.
final class DownloadSessionManager: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = DownloadSessionManager()

    private let lock = NSLock()
    private var progressHandlers: [Int: (Int64, Int64) -> Void] = [:]

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 3
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 1200
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        lock.lock()
        let handler = progressHandlers[downloadTask.taskIdentifier]
        lock.unlock()
        handler?(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // Berkas sementara hanya hidup selama panggilan delegate ini,
        // jadi kotak penyelesaian memindahkannya sekarang juga.
        lock.lock()
        let box = finishBoxes[downloadTask.taskIdentifier]
        lock.unlock()
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        box?.finish(location: location, httpStatus: status)
    }

    private var finishBoxes: [Int: FinishBox] = [:]

    private final class FinishBox: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<URL, Error>?
        private var task: URLSessionDownloadTask?
        private var cancelled = false
        private var finished = false
        private var stalled = false
        private let startedAt = Date()
        private var lastProgressAt = Date()
        private var writtenBytes: Int64 = 0
        let destination: URL

        init(destination: URL) { self.destination = destination }

        func setContinuation(_ continuation: CheckedContinuation<URL, Error>) {
            lock.lock()
            self.continuation = continuation
            let shouldCancel = cancelled
            lock.unlock()
            if shouldCancel { resume(throwing: CancellationError()) }
        }

        func setTask(_ task: URLSessionDownloadTask) {
            lock.lock()
            self.task = task
            let shouldCancel = cancelled
            lock.unlock()
            if shouldCancel { task.cancel() }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let current = task
            lock.unlock()
            current?.cancel()
        }

        func recordProgress(written: Int64) {
            lock.lock()
            if written > writtenBytes {
                writtenBytes = written
                lastProgressAt = Date()
            }
            lock.unlock()
        }

        // Sama seperti upload: byte berhenti 45 detik berarti macet,
        // tugas dibatalkan dan dilaporkan sebagai kemacetan agar
        // pemanggil bisa mencoba lagi, bukan menggantung.
        func checkStall(now: Date = Date()) {
            lock.lock()
            guard !finished, !cancelled, !stalled,
                  now.timeIntervalSince(max(startedAt, lastProgressAt)) > 45
            else { lock.unlock(); return }
            stalled = true
            let current = task
            lock.unlock()
            current?.cancel()
            fail(VaultError.stalled("Unduhan macet, tidak ada data masuk."))
        }

        func finish(location: URL, httpStatus: Int) {
            guard httpStatus == 200 else {
                resume(throwing: VaultError.message("Unduhan gagal (HTTP \(httpStatus))."))
                return
            }
            // Pindahkan sekarang juga, berkas sementara dihapus sistem
            // begitu delegate kembali.
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
                resume(returning: destination)
            } catch {
                resume(throwing: error)
            }
        }

        func fail(_ error: Error) {
            resume(throwing: error)
        }

        private func resume(returning url: URL) {
            lock.lock()
            guard !finished, let continuation else { lock.unlock(); return }
            finished = true
            self.continuation = nil
            lock.unlock()
            continuation.resume(returning: url)
        }

        private func resume(throwing error: Error) {
            lock.lock()
            guard !finished, let continuation else { lock.unlock(); return }
            finished = true
            self.continuation = nil
            lock.unlock()
            continuation.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        lock.lock()
        let box = finishBoxes[task.taskIdentifier]
        finishBoxes[task.taskIdentifier] = nil
        progressHandlers[task.taskIdentifier] = nil
        lock.unlock()
        guard let error else {
            // Sukses sudah diteruskan didFinishDownloadingTo. Bila kotak
            // belum selesai, berarti berkas tidak pernah sampai.
            box?.fail(VaultError.message("Unduhan selesai tanpa berkas. Coba lagi."))
            return
        }
        box?.fail(error)
    }

    func download(from url: URL, to destination: URL, cellular: Bool = true,
                  progress: @escaping (Int64, Int64) -> Void) async throws {
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        request.allowsCellularAccess = cellular
        let box = FinishBox(destination: destination)
        let watchdog = Task.detached(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                box.checkStall()
            }
        }
        defer { watchdog.cancel() }
        let _: URL = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                box.setContinuation(continuation)
                let task = session.downloadTask(with: request)
                lock.lock()
                progressHandlers[task.taskIdentifier] = { written, expected in
                    box.recordProgress(written: written)
                    progress(written, expected)
                }
                finishBoxes[task.taskIdentifier] = box
                lock.unlock()
                box.setTask(task)
                task.resume()
            }
        } onCancel: {
            box.cancel()
        }
        // Status HTTP diperiksa di delegate; pemeriksaan ukuran dan
        // hash potongan dilakukan pemanggil.
        guard FileManager.default.fileExists(atPath: destination.path) else {
            throw VaultError.message("Unduhan gagal, berkas tidak sampai. Coba lagi.")
        }
    }
}

struct TelegramAPI {
    let token: String

    private func url(_ method: String) -> URL {
        URL(string: "https://api.telegram.org/bot\(token)/\(method)")!
    }

    private func call<T: Decodable>(_ method: String, body: [String: Any]) async throws -> T {
        var request = URLRequest(url: url(method))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 60
        let (data, _) = try await URLSession.shared.data(for: request)
        let decoded = try JSONDecoder().decode(TelegramResponse<T>.self, from: data)
        guard decoded.ok, let result = decoded.result else {
            if let rateLimit = decoded.rateLimitError { throw rateLimit }
            throw VaultError.message(sanitizeSecrets(decoded.description ?? "Telegram menolak permintaan (\(method))."))
        }
        return result
    }

    func getMe() async throws -> TelegramUser {
        try await call("getMe", body: [:])
    }

    func getChat(chatId: String) async throws -> TelegramChat {
        try await call("getChat", body: ["chat_id": chatId])
    }

    // Status bot di channel, untuk memastikan bot tambahan benar-benar
    // admin sebelum diterima. getChat saja tidak membuktikan itu.
    func getChatMemberStatus(chatId: String, userId: Int64) async throws -> String {
        struct Member: Decodable { let status: String }
        let member: Member = try await call(
            "getChatMember", body: ["chat_id": chatId, "user_id": userId])
        return member.status
    }

    func pinBackup(channel: Int64, message: Int) async throws {
        let pinned: Bool = try await call("pinChatMessage", body: [
            "chat_id": channel, "message_id": message, "disable_notification": true
        ])
        guard pinned else { throw VaultError.message("Telegram menolak penyematan.") }
    }

    func unpinBackup(channel: Int64, message: Int) async throws {
        guard message > 0 else { return }
        let _: Bool = try await call("unpinChatMessage", body: [
            "chat_id": channel, "message_id": message
        ])
    }

    func fetchIndex(_ document: ChannelPin.Document,
                    progress: @escaping (Int64, Int64) -> Void) async throws -> Data {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        try await downloadFile(fileId: document.fileId, to: temp, progress: progress)
        try Task.checkCancellation()
        return try ChannelPin.read(temp, document: document)
    }

    func deleteMessage(chatId: String, messageId: Int) async throws {
        let _: Bool = try await call("deleteMessage", body: ["chat_id": chatId, "message_id": messageId])
    }

    // Bangun body multipart ke file sementara dengan menyalin irisan file
    // sumber per 1 MB, jadi potongan 19 MB tidak pernah dimuat penuh ke
    // memori dan tidak disalin berkali-kali sebagai Data.
    func prepareDocument(sourceURL: URL, offset: Int64, length: Int64,
                         fileName: String, chatId: String,
                         caption: String, thumbnail: Data? = nil) throws -> PreparedDocumentUpload {
        let boundary = "CloudVaultFork-\(UUID().uuidString)"
        let bodyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("multipart-\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: bodyURL.path, contents: nil)
        do {
            let writer = try FileHandle(forWritingTo: bodyURL)
            defer { try? writer.close() }
            func write(_ text: String) throws {
                try writer.write(contentsOf: Data(text.utf8))
            }
            func field(_ name: String, _ value: String) throws {
                try write("--\(boundary)\r\n")
                try write("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
                try write("\(value)\r\n")
            }
            try field("chat_id", chatId)
            try field("caption", caption)
            try field("disable_content_type_detection", "true")
            if let thumbnail, !thumbnail.isEmpty, thumbnail.count < 200_000 {
                try write("--\(boundary)\r\n")
                try write("Content-Disposition: form-data; name=\"thumbnail\"; filename=\"preview.jpg\"\r\n")
                try write("Content-Type: image/jpeg\r\n\r\n")
                try writer.write(contentsOf: thumbnail)
                try write("\r\n")
            }
            // Change only the multipart filename. Keep WebP bytes, caption,
            // original name in the index, and multipart suffixes unchanged.
            var safeName = fileName.components(separatedBy: CharacterSet.newlines
                .union(CharacterSet(charactersIn: "\"\\"))).joined(separator: "_")
            if safeName.lowercased().hasSuffix(".webp") { safeName += ".bin" }
            try write("--\(boundary)\r\n")
            try write("Content-Disposition: form-data; name=\"document\"; filename=\"\(safeName)\"\r\n")
            try write("Content-Type: application/octet-stream\r\n\r\n")

            let reader = try FileHandle(forReadingFrom: sourceURL)
            defer { try? reader.close() }
            try reader.seek(toOffset: UInt64(offset))
            var remaining = length
            while remaining > 0 {
                let chunk = reader.readData(ofLength: Int(min(Int64(1024 * 1024), remaining)))
                guard !chunk.isEmpty else {
                    throw VaultError.message("File sumber berubah saat dibaca, upload dihentikan.")
                }
                try writer.write(contentsOf: chunk)
                remaining -= Int64(chunk.count)
            }
            try write("\r\n--\(boundary)--\r\n")
        } catch {
            try? FileManager.default.removeItem(at: bodyURL)
            throw error
        }
        return PreparedDocumentUpload(bodyURL: bodyURL, boundary: boundary)
    }

    // Kirim body yang sudah disiapkan lewat sesi bersama dengan streaming
    // dari file. Progress melaporkan byte body terkirim dan totalnya.
    func documentRequest(_ prepared: PreparedDocumentUpload) -> URLRequest {
        var request = URLRequest(url: url("sendDocument"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(prepared.boundary)",
                         forHTTPHeaderField: "Content-Type")
        // Bukan 3600 detik lagi: potongan 19 MB yang sehat selesai jauh
        // di bawah ini, dan watchdog kemacetan menangani sisanya.
        request.timeoutInterval = 600
        return request
    }

    func sendPreparedDocument(_ prepared: PreparedDocumentUpload,
                              progress: @escaping (Int64, Int64) -> Void) async throws -> TelegramMessage {
        let request = documentRequest(prepared)
        let data = try await UploadSessionManager.shared.upload(
            request: request, fromFile: prepared.bodyURL, progress: progress)
        return try Self.decodeDocument(data)
    }

    func sendThumbnailPack(_ data: Data, channel: Int64, cellular: Bool) async throws -> String {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        let upload = try prepareDocument(sourceURL: file, offset: 0, length: Int64(data.count),
            fileName: "CloudVault-\(UUID().uuidString).cvthumb", chatId: String(channel),
            caption: "#CloudVaultThumbs • Pratinjau terenkripsi")
        defer { upload.cleanup() }
        var request = documentRequest(upload)
        request.allowsCellularAccess = cellular
        try Task.checkCancellation()
        let response = try await UploadSessionManager.shared.upload(
            request: request, fromFile: upload.bodyURL, progress: { _, _ in })
        guard let id = try Self.decodeDocument(response).document?.fileId else {
            throw VaultError.message("Telegram tidak mengirim ID paket thumbnail.")
        }
        return id
    }

    func downloadThumbnailPack(_ pack: ThumbnailPack, cellular: Bool) async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try await downloadFile(fileId: pack.file, to: url, cellular: cellular)
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == pack.bytes else {
            throw VaultError.message("Paket thumbnail tidak lengkap.")
        }
        return try Data(contentsOf: url)
    }

    static func decodeDocument(_ data: Data) throws -> TelegramMessage {
        let decoded = try JSONDecoder().decode(TelegramResponse<TelegramMessage>.self, from: data)
        guard decoded.ok, let result = decoded.result else {
            if let rateLimit = decoded.rateLimitError { throw rateLimit }
            throw VaultError.message(sanitizeSecrets(decoded.description ?? "Upload ditolak Telegram."))
        }
        return result
    }

    func fileURL(fileId: String) async throws -> URL {
        let info: TelegramFilePath = try await call("getFile", body: ["file_id": fileId])
        guard let path = info.filePath else {
            throw VaultError.message("Telegram tidak memberi jalur file untuk diunduh.")
        }
        guard let url = URL(string: "https://api.telegram.org/file/bot\(token)/\(path)") else { throw URLError(.badURL) }
        return url
    }

    func downloadFile(fileId: String, to destination: URL, cellular: Bool = true,
                      progress: @escaping (Int64, Int64) -> Void = { _, _ in }) async throws {
        let fileURL = try await self.fileURL(fileId: fileId)
        try await DownloadSessionManager.shared.download(
            from: fileURL, to: destination, cellular: cellular, progress: progress)
        LocalFiles.protect(destination)
    }
}


// Gerbang transfer global multi bot: maksimal 3 sendDocument berjalan
// bersamaan, pengiriman dirotasi antar bot yang sehat, dan awal tiap
// pengiriman per bot berjarak minimal 1,1 detik karena Telegram
// membatasi sekitar 1 pesan per detik per bot ke satu chat. Interval
// pacing per bot adaptif: 429 pada satu bot menaikkan interval bot itu
// bertahap sampai 3 detik dan mengistirahatkannya selama retry_after,
// bot lain tetap jalan. Interval turun perlahan setelah sukses
// beruntun pada bot yang sama.
// Actor memastikan reservasi slot dan antrean izin bebas race.
actor BotSendGate {
    private struct BotSlot {
        var pacingInterval: TimeInterval = 1.1
        var nextStart: Date?
        var restUntil: Date?
        var successStreak = 0
    }

    private let maxConcurrent = 3
    private let baseInterval: TimeInterval = 1.1
    private let maxInterval: TimeInterval = 3.0
    private var active = 0
    private var slots: [String: BotSlot] = [:]
    private var rotation = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []

    // Ambil izin transfer dan pilih botnya. Bot yang paling cepat siap
    // dipilih, seri dipecah rotasi agar beban tersebar. Bila semua bot
    // sedang istirahat atau pacing, pemanggil menunggu di sini.
    func acquire(botIds: [String]) async throws -> String {
        precondition(!botIds.isEmpty)
        if active < maxConcurrent, waiters.isEmpty {
            active += 1
        } else {
            let id = UUID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    waiters.append((id: id, continuation: continuation))
                }
            } onCancel: {
                Task { await self.cancelWaiter(id) }
            }
            // Izin berpindah dari pelepas ke penunggu ini, active tetap.
        }
        do {
            return try await reserve(botIds: botIds)
        } catch {
            release()
            throw error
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

    private func reserve(botIds: [String]) async throws -> String {
        let now = Date()
        var bestId = botIds[0]
        var bestAvailable = Date.distantFuture
        // Mulai dari posisi rotasi agar bot yang sama tidak selalu menang seri.
        for offset in 0..<botIds.count {
            let botId = botIds[(rotation + offset) % botIds.count]
            let slot = slots[botId] ?? BotSlot()
            let available = max(slot.nextStart ?? now, slot.restUntil ?? now)
            if available < bestAvailable {
                bestAvailable = available
                bestId = botId
            }
        }
        rotation += 1
        var slot = slots[bestId] ?? BotSlot()
        let start = max(now, bestAvailable)
        slot.nextStart = start.addingTimeInterval(slot.pacingInterval)
        slots[bestId] = slot
        let wait = start.timeIntervalSince(now)
        if wait > 0 {
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
        if Task.isCancelled { throw CancellationError() }
        return bestId
    }

    // 429 pada satu bot: interval bot itu naik dan bot diistirahatkan
    // selama retry_after plus jitter, agar percobaan ulang tidak
    // berangkat bersamaan. Bot lain tidak terpengaruh.
    func noteRateLimited(botId: String, retryAfter: Int) {
        var slot = slots[botId] ?? BotSlot()
        slot.successStreak = 0
        slot.pacingInterval = min(
            maxInterval, max(slot.pacingInterval * 1.5, slot.pacingInterval + 0.4))
        let rest = Date().addingTimeInterval(
            Double(retryAfter) + Double.random(in: 0...3))
        slot.restUntil = max(slot.restUntil ?? rest, rest)
        let earliest = Date().addingTimeInterval(slot.pacingInterval)
        slot.nextStart = max(slot.nextStart ?? earliest, earliest)
        slots[botId] = slot
    }

    // Sukses beruntun menurunkan interval bot itu perlahan ke dasar.
    func noteSuccess(botId: String) {
        var slot = slots[botId] ?? BotSlot()
        slot.successStreak += 1
        if slot.successStreak >= 10 {
            slot.successStreak = 0
            slot.pacingInterval = max(baseInterval, slot.pacingInterval - 0.2)
        }
        slots[botId] = slot
    }
}

// MARK: - Penyimpanan lokal

enum LocalFiles {
    static var baseDir: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("CloudVaultFork", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        return dir
    }
    static var indexURL: URL { baseDir.appendingPathComponent("index.json") }
    static var foldersURL: URL { baseDir.appendingPathComponent("folders.json") }

    static func protect(_ url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }
    static var thumbsDir: URL { makeDir("thumbnails") }
    static var downloadsDir: URL { makeDir("downloads") }
    // Cache potongan unduhan yang sudah selesai, agar coba lagi
    // melanjutkan potongan sisanya. Di dalam downloadsDir agar ikut
    // terhitung cache dan ikut terhapus saat cache dibersihkan.
    static var downloadPartsDir: URL {
        let dir = downloadsDir.appendingPathComponent("parts", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        return dir
    }

    private static func makeDir(_ name: String) -> URL {
        let dir = baseDir.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        return dir
    }

    static func directorySize(_ dir: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static func clearDirectory(_ dir: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for file in files { try? FileManager.default.removeItem(at: file) }
    }
}

// MARK: - Thumbnail

// Cache thumbnail di memori agar sel grid tidak berkedip saat scroll dan
// thumbnail yang baru diregenerasi langsung tampil di semua tab.
// NSCache aman diakses dari thread mana pun.
enum ThumbnailImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        cache.countLimit = 250
        return cache
    }()

    static func image(for itemId: UUID) -> UIImage? {
        cache.object(forKey: itemId.uuidString as NSString)
    }

    static func store(_ image: UIImage, for itemId: UUID) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        cache.setObject(image, forKey: itemId.uuidString as NSString, cost: cost)
    }

    static func remove(for itemId: UUID) {
        cache.removeObject(forKey: itemId.uuidString as NSString)
    }

    static func clear() {
        cache.removeAllObjects()
    }
}

enum ThumbnailMaker {
    static func save(_ image: UIImage, for itemId: UUID) -> String? {
        let name = "\(itemId.uuidString).jpg"
        let url = LocalFiles.thumbsDir.appendingPathComponent(name)
        guard let data = image.jpegData(compressionQuality: 0.8) else { return nil }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            ThumbnailImageCache.store(image, for: itemId)
            return name
        } catch { return nil }
    }

    static func fromImageFile(_ url: URL, maxPixel: Int = 600) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: frame)
    }

    static func telegramJPEG(for id: UUID) -> Data? {
        let url = LocalFiles.thumbsDir.appendingPathComponent(id.uuidString + ".jpg")
        guard let image = fromImageFile(url, maxPixel: 320) else { return nil }
        for quality: CGFloat in [0.76, 0.55, 0.35] {
            if let bytes = image.jpegData(compressionQuality: quality), bytes.count < 200_000 { return bytes }
        }
        return nil
    }

    static func fromVideoFile(_ url: URL) async -> UIImage? {
        await fromAsset(AVURLAsset(url: url))
    }

    static func fromAsset(_ asset: AVAsset) async -> UIImage? {
        let duration = (try? await asset.load(.duration)) ?? .zero
        let durationSeconds = duration.isNumeric ? CMTimeGetSeconds(duration) : 0
        // Satu titik waktu saja sering gagal, misalnya frame pertama belum
        // ter-decode atau video sangat pendek. Coba beberapa titik dengan
        // toleransi longgar sampai satu berhasil.
        var candidates: [Double] = [0, 0.5, 1]
        if durationSeconds > 2 {
            candidates.append(durationSeconds / 2)
        }
        var seen = Set<Int>()
        for seconds in candidates {
            if Task.isCancelled { return nil }
            let clamped = durationSeconds > 0
                ? min(seconds, max(0, durationSeconds - 0.05))
                : seconds
            let key = Int((clamped * 20).rounded())
            guard seen.insert(key).inserted else { continue }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 600, height: 600)
            generator.requestedTimeToleranceBefore = clamped == 0
                ? .zero
                : CMTime(seconds: 2, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
            if let cgImage = try? await generator.image(
                at: CMTime(seconds: clamped, preferredTimescale: 600)).image {
                return UIImage(cgImage: cgImage)
            }
        }
        return nil
    }

    static func downscale(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return image }
        let scale = maxSide / longest
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: newSize)) }
    }
}
