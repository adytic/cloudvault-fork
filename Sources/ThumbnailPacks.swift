import Foundation
import CryptoKit
import ImageIO

// References live inside the authenticated CVIX01 archive. A newer snapshot may
// reference just a subset of an immutable pack, never all its entries implicitly.
struct ThumbnailPack: Codable, Equatable {
    let file: String
    let bytes: Int
    var hashes: [String: Data]
}

struct ThumbnailVault {
    static let maxBytes = 16_000_000
    static let maxImage = 1_000_000
    static let maxEntries = 400
    private let key: String
    private let cacheURL: URL
    private let cacheKey: String

    init(secret: String, channel: Int64, bot: Int64, directory: URL) throws {
        let root = try IndexCipher.key(secret)
        func derive(_ purpose: String) -> String {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: root,
                salt: Data("CloudVault/thumbnail/v1".utf8),
                info: Data("\(purpose)/\(channel)/\(bot)".utf8),
                outputByteCount: 32).withUnsafeBytes { Data($0).base64EncodedString() }
        }
        key = derive("pack")
        cacheKey = derive("catalog")
        let scope = SHA256.hash(data: Data(cacheKey.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        cacheURL = directory.appendingPathComponent("thumbnail-\(scope).catalog")
    }

    private struct Stamp: Codable, Equatable {
        let modified: Date
        let size: Int
        init?(_ url: URL) {
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let date = info.contentModificationDate, let bytes = info.fileSize,
                  bytes > 0, bytes <= ThumbnailVault.maxImage else { return nil }
            modified = date
            size = bytes
        }
    }

    private struct Catalog: Codable {
        var packs: [ThumbnailPack] = []
        var stamps: [String: Stamp] = [:]
    }

    private func read() -> Catalog {
        guard let sealed = try? Data(contentsOf: cacheURL),
              let data = try? IndexCipher.open(sealed, using: cacheKey),
              let catalog = try? PropertyListDecoder().decode(Catalog.self, from: data) else { return Catalog() }
        return catalog
    }

    private func save(_ catalog: Catalog) throws {
        let data = try PropertyListEncoder().encode(catalog)
        try IndexCipher.seal(data, using: cacheKey).write(to: cacheURL, options: [.atomic, .completeFileProtection])
    }

    private static func jpeg(_ data: Data) -> Bool {
        guard data.count <= maxImage, data.starts(with: [0xff, 0xd8]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return false }
        return (1...2048).contains(w) && (1...2048).contains(h)
    }

    private static func excluding(_ ids: Set<String>, from packs: [ThumbnailPack]) -> [ThumbnailPack] {
        packs.compactMap { pack in
            var copy = pack
            copy.hashes = pack.hashes.filter { !ids.contains($0.key) }
            return copy.hashes.isEmpty ? nil : copy
        }
    }

    // The caller supplies the complete list of eligible IDs, even when an image
    // has been evicted locally. Only canonical, app-generated filenames are read.
    func build(ids: [UUID], directory: URL, limit: Int = 12_000_000,
               upload: (Data, Int) async throws -> String) async throws -> [ThumbnailPack] {
        var catalog = read()
        let wanted = Set(ids.map(\.uuidString))
        let saved = catalog.packs.reduce(into: [String: Data]()) { $0.merge($1.hashes) { _, new in new } }
        catalog.packs = Self.excluding(Set(saved.keys).subtracting(wanted), from: catalog.packs)
        catalog.stamps = catalog.stamps.filter { wanted.contains($0.key) }
        var batch = [String: Data]()
        var stamps = [String: Stamp]()
        var size = 0
        var number = 0

        func flush() async throws {
            guard !batch.isEmpty else { return }
            try Task.checkCancellation()
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let sealed = try IndexCipher.seal(encoder.encode(batch), using: key)
            guard sealed.count <= Self.maxBytes else { throw IndexCipher.Failure.invalidArchive }
            number += 1
            let file = try await upload(sealed, number)
            guard !file.isEmpty else { throw IndexCipher.Failure.invalidArchive }
            try Task.checkCancellation()
            let hashes = batch.mapValues { Data(SHA256.hash(data: $0)) }
            catalog.packs = Self.excluding(Set(batch.keys), from: catalog.packs)
            catalog.packs.append(ThumbnailPack(file: file, bytes: sealed.count, hashes: hashes))
            catalog.stamps.merge(stamps) { _, new in new }
            // Retrying after a failed upload does not resend completed packs.
            try save(catalog)
            batch.removeAll()
            stamps.removeAll()
            size = 0
        }

        for id in ids {
            try Task.checkCancellation()
            let name = id.uuidString
            let url = directory.appendingPathComponent(name + ".jpg")
            guard let stamp = Stamp(url) else { continue }
            if saved[name] != nil && catalog.stamps[name] == stamp { continue }
            guard let data = try? Data(contentsOf: url), data.count == stamp.size, Self.jpeg(data) else { continue }
            if saved[name] == Data(SHA256.hash(data: data)) {
                catalog.stamps[name] = stamp
                continue
            }
            if size + data.count > min(limit, 12_000_000) || batch.count >= Self.maxEntries {
                try await flush()
            }
            batch[name] = data
            stamps[name] = stamp
            size += data.count
        }
        try await flush()
        try Task.checkCancellation()
        try save(catalog)
        return catalog.packs
    }

    func existing(ids: Set<UUID>) -> [ThumbnailPack] {
        let packs = read().packs
        let all = Set(packs.flatMap { $0.hashes.keys })
        return Self.excluding(all.subtracting(ids.map(\.uuidString)), from: packs)
    }

    struct Staged {
        var files = [UUID: URL]()
        var verified = [ThumbnailPack]()
        var failed = 0
    }

    // Stage on disk, outside the live gallery. Do not publish anything until
    // the caller has rechecked the account and committed the matching index.
    func stage(_ packs: [ThumbnailPack], wanted: Set<UUID>, directory: URL,
               download: (ThumbnailPack, Int) async throws -> Data) async throws -> Staged {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                              attributes: [.protectionKey: FileProtectionType.complete])
        var result = Staged()
        var needed = Set(wanted.map(\.uuidString))
        for (index, pack) in packs.enumerated() {
            try Task.checkCancellation()
            let ids = needed.intersection(pack.hashes.keys)
            guard !ids.isEmpty else { continue }
            do {
                guard !pack.file.isEmpty, (34...Self.maxBytes).contains(pack.bytes),
                      pack.hashes.count <= Self.maxEntries else { throw IndexCipher.Failure.invalidArchive }
                let encrypted = try await download(pack, index + 1)
                try Task.checkCancellation()
                guard encrypted.count == pack.bytes else { throw IndexCipher.Failure.invalidArchive }
                let plain = try IndexCipher.open(encrypted, using: key)
                let images = try PropertyListDecoder().decode([String: Data].self, from: plain)
                guard images.count <= Self.maxEntries else { throw IndexCipher.Failure.invalidArchive }
                var good = pack
                good.hashes.removeAll()
                for name in ids {
                    try Task.checkCancellation()
                    guard let id = UUID(uuidString: name), let data = images[name],
                          Data(SHA256.hash(data: data)) == pack.hashes[name], Self.jpeg(data) else { continue }
                    let url = directory.appendingPathComponent(id.uuidString + ".jpg")
                    try data.write(to: url, options: [.atomic, .completeFileProtection])
                    result.files[id] = url
                    good.hashes[name] = pack.hashes[name]
                    needed.remove(name)
                }
                if !good.hashes.isEmpty { result.verified.append(good) }
                if good.hashes.count != ids.count { result.failed += 1 }
            } catch is CancellationError { throw CancellationError() } catch {
                try Task.checkCancellation()
                result.failed += 1
            }
        }
        return result
    }

    func remember(_ packs: [ThumbnailPack]) async {
        guard !packs.isEmpty, !Task.isCancelled else { return }
        var catalog = read()
        let ids = Set(packs.flatMap { $0.hashes.keys })
        catalog.packs = Self.excluding(ids, from: catalog.packs)
        for pack in packs {
            if let i = catalog.packs.firstIndex(where: { $0.file == pack.file && $0.bytes == pack.bytes }) {
                catalog.packs[i].hashes.merge(pack.hashes) { _, restored in restored }
            } else {
                catalog.packs.append(pack)
            }
        }
        // Recompute fingerprints from the files actually installed, once.
        catalog.stamps = catalog.stamps.filter { !ids.contains($0.key) }
        try? save(catalog)
    }
}
