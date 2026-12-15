import Foundation

@main
struct MediaStorageTests {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let downloads = root.appendingPathComponent("downloads")
        let thumbs = root.appendingPathComponent("thumbnails")
        let parts = downloads.appendingPathComponent("parts")
        for dir in [parts, thumbs] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        let photo = UUID(), video = UUID()
        let still = downloads.appendingPathComponent("preview-\(photo).heic")
        let motion = downloads.appendingPathComponent("preview-\(photo)-live.mov")
        let movie = downloads.appendingPathComponent("\(video).mp4")
        let part = parts.appendingPathComponent("\(video)-1.part")
        let file = downloads.appendingPathComponent("unindexed.bin")
        let poster = thumbs.appendingPathComponent("\(photo).jpg")
        let index = root.appendingPathComponent("index.json")
        for url in [still, motion, movie, part, file, poster, index] {
            try Data([1,2,3]).write(to: url)
        }
        func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }
        func scan() -> MediaStorage {
            MediaStorage.scan(downloads: downloads, thumbnails: thumbs, owners: [photo: .photos, video: .videos])
        }
        let usage = scan()
        precondition(usage.total == 18 && usage.downloads == 15)
        precondition(usage.sizes[.videos] == 6 && usage.sizes[.photos] == 6)
        try usage.clear(.photos)
        precondition(!exists(still) && !exists(motion) && exists(movie) && exists(poster))
        try scan().clear(.videos)
        precondition(!exists(movie) && !exists(part) && exists(file) && exists(poster))
        try scan().clear(nil)
        precondition(!exists(file) && exists(poster) && scan().downloads == 0)
        try scan().clear(.thumbnails)
        precondition(!exists(poster) && exists(index))
        print("Cache isolation, Live Photo pairs, partial downloads and persistent thumbnails passed")
    }
}
