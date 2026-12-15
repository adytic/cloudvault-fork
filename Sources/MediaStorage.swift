import Foundation

enum LocalMedia: String, CaseIterable, Identifiable {
    case photos = "Foto dan Live Photo"
    case videos = "Video"
    case files = "File dan sisa unduhan"
    case thumbnails = "Thumbnail"
    var id: String { rawValue }
}

// Only enumerate files inside our own cache. Never delete a path supplied by an imported index.
struct MediaStorage {
    var sizes: [LocalMedia: Int64] = [:]
    var files: [LocalMedia: [URL]] = [:]
    var downloads: Int64 { LocalMedia.allCases.filter { $0 != .thumbnails }.reduce(0) { $0 + sizes[$1, default: 0] } }
    var total: Int64 { downloads + sizes[.thumbnails, default: 0] }

    static func scan(downloads: URL, thumbnails: URL, owners: [UUID: LocalMedia]) -> Self {
        var result = Self()
        for root in [downloads, thumbnails] {
            guard let contents = FileManager.default.enumerator(at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]) else { continue }
            for case let url as URL in contents {
                guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]),
                      info.isRegularFile == true, info.isSymbolicLink != true else { continue }
                var name = url.lastPathComponent
                if name.hasPrefix("preview-") { name.removeFirst(8) }
                let owner = UUID(uuidString: String(name.prefix(36))).flatMap { owners[$0] }
                let kind: LocalMedia = root == thumbnails ? .thumbnails : (owner ?? .files)
                result.files[kind, default: []].append(url)
                result.sizes[kind, default: 0] += Int64(info.fileSize ?? 0)
            }
        }
        return result
    }

    func clear(_ category: LocalMedia?) throws {
        for (key, urls) in files where category.map({ $0 == key }) ?? (key != .thumbnails) {
            for url in urls where FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }
}
