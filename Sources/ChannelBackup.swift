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

    struct Document: Decodable {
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
