import Foundation

// getChat returns one pinned message, selected by its original sending date.
// This reference survives a fresh install and requires no local message history.
struct ChannelPin: Decodable {
    let messageId: Int
    let caption: String?
    let document: Document?

    enum CodingKeys: String, CodingKey {
        case messageId = "message_id"
        case caption, document
    }

    struct Document: Codable {
        let fileId: String
        let fileName: String?
        let fileSize: Int64?
        enum CodingKeys: String, CodingKey {
            case fileId = "file_id"
            case fileName = "file_name"
            case fileSize = "file_size"
        }
    }

    enum Problem: LocalizedError {
        case missing, oversized, invalid
        var errorDescription: String? {
            switch self {
            case .missing:
                return "Cadangan tidak ditemukan di pesan sematan terbaru. Cari #CloudVaultIndex di channel, sematkan pesan .cvbackup terbaru, lalu coba lagi."
            case .oversized:
                return "Cadangan melebihi batas unduhan bot 20 MB. Gunakan versi yang lebih kecil atau pilih berkas lokal."
            case .invalid:
                return "Dokumen sematan tidak lengkap atau bukan cadangan terenkripsi CloudVault. Coba versi lain."
            }
        }
    }

    static let limit: Int64 = 20 * 1024 * 1024

    static func resolve(_ pin: ChannelPin?) throws -> Document {
        guard let pin, pin.messageId > 0, let doc = pin.document, !doc.fileId.isEmpty,
              let name = doc.fileName, name.lowercased().hasSuffix(".cvbackup"),
              (pin.caption?.split(whereSeparator: { $0.isWhitespace }).first == "#CloudVaultIndex"
               || name.hasPrefix("CloudVault-")) else { throw Problem.missing }
        if let size = doc.fileSize {
            guard size <= limit else { throw Problem.oversized }
            guard size >= 34 else { throw Problem.invalid }
        }
        return doc
    }

    static func read(_ url: URL, document: Document) throws -> Data {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= limit, document.fileSize == nil || document.fileSize == Int64(size),
              case let .encrypted(bytes) = try RecoveryFile.read(url) else { throw Problem.invalid }
        return bytes
    }

    // If pinning failed, rotate a different version. Never retire the current
    // recovery point merely because a new upload completed.
    static func rotation(_ ids: [Int], protecting pin: Int?) -> (keep: [Int], retire: Int?) {
        var keep = ids
        guard keep.count > 7, let index = keep.firstIndex(where: { $0 != pin }) else { return (keep, nil) }
        let retire = keep.remove(at: index)
        return (keep, retire)
    }
}

// Telegram only reports one pin. Store document references for this installation,
// never bot tokens, payloads or keys. File IDs are specific to the bot.
struct IndexReference: Codable {
    let channel: Int64
    let bot: Int64
    let message: Int
    let document: ChannelPin.Document

    static func recent(_ records: [Self], channel: Int64, bot: Int64,
                       pin: ChannelPin?) -> [Self] {
        var entries = records.filter { $0.channel == channel && $0.bot == bot }
        if let pin, let doc = try? ChannelPin.resolve(pin) {
            entries.insert(Self(channel: channel, bot: bot, message: pin.messageId, document: doc), at: 0)
        }
        var ids = Set<Int>()
        var files = Set<String>()
        return Array(entries.sorted { $0.message > $1.message }.filter { entry in
            let doc = entry.document
            guard entry.message > 0, !doc.fileId.isEmpty,
                  doc.fileSize.map({ (34...ChannelPin.limit).contains($0) }) ?? true,
                  !ids.contains(entry.message), !files.contains(doc.fileId) else { return false }
            ids.insert(entry.message)
            files.insert(doc.fileId)
            return true
        }.prefix(7))
    }
}

// Archive the last working key before changing the active one. The writer
// must confirm each Keychain write. Retrying a partial migration is idempotent.
enum AutomaticKeyRotation {
    enum Slot { case history, current }

    static func save(_ next: String, current: String?, history: String?,
                     write: (Slot, String, Bool) throws -> Void) throws {
        guard next != current else { return }
        if let current {
            var previous = try history.map { try JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
            if !previous.contains(current) {
                previous.append(current)
                let encoded = String(decoding: try JSONEncoder().encode(previous), as: UTF8.self)
                try write(.history, encoded, history != nil)
            }
        }
        try write(.current, next, current != nil)
    }
}
