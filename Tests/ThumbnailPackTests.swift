import Foundation
import ImageIO
import CoreGraphics

@main
struct ThumbnailPackTests {
    static func jpeg(_ red: CGFloat) -> Data {
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: red, green: 0.3, blue: 0.7, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let result = NSMutableData()
        let writer = CGImageDestinationCreateWithData(result as CFMutableData, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(writer, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(writer))
        return result as Data
    }

    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let restored = root.appendingPathComponent("restored")
        try fm.createDirectory(at: restored, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let secret = IndexCipher.generate()
        let vault = try ThumbnailVault(secret: secret, channel: -200, bot: 7, directory: root)
        let ids = (0..<4).map { _ in UUID() }
        func local(_ i: Int) -> URL { root.appendingPathComponent(ids[i].uuidString + ".jpg") }
        let red = jpeg(1), blue = jpeg(0)
        try red.write(to: local(0))
        try blue.write(to: local(1))
        try Data("not a jpeg".utf8).write(to: local(2))
        var files = [String: Data]()
        func send(_ bytes: Data, _ number: Int) async throws -> String {
            precondition(bytes.count <= ThumbnailVault.maxBytes && bytes.range(of: red) == nil)
            let name = String(files.count)
            files[name] = bytes
            return name
        }
        let first = try await vault.build(ids: ids, directory: root, upload: send)
        precondition(first.count == 1 && first[0].hashes.count == 2)
        let again = try await vault.build(ids: ids, directory: root, upload: send)
        precondition(first == again && files.count == 1)
        try fm.removeItem(at: local(0))
        try jpeg(0.5).write(to: local(1), options: .atomic)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 10)], ofItemAtPath: local(1).path)
        let changed = try await vault.build(ids: ids, directory: root, upload: send)
        precondition(files.count == 2 && changed.count == 2)
        precondition(changed[0].hashes.count == 1 && changed[1].hashes.count == 1)
        let opened = try ThumbnailVault(secret: secret, channel: -200, bot: 7, directory: restored)
        let stage = try await opened.stage(changed, wanted: Set(ids), directory: restored) { ref, _ in files[ref.file]! }
        let copy = try Data(contentsOf: stage.files[ids[0]]!)
        precondition(copy == red && stage.files.count == 2 && stage.failed == 0)
        await opened.remember(stage.verified)
        let reused = try await opened.build(ids: ids, directory: restored, upload: send)
        precondition(reused == changed && files.count == 2)
        var bad = files["1"]!
        bad[bad.count - 1] ^= 1
        let partial = try await opened.stage(changed, wanted: Set(ids), directory: root.appendingPathComponent("partial")) {
            ref, _ in ref.file == "1" ? bad : files[ref.file]!
        }
        precondition(partial.failed == 1 && partial.files.count == 1 && partial.files[ids[1]] == nil)
        let wrongBot = try ThumbnailVault(secret: secret, channel: -200, bot: 8, directory: root)
        let wrongChannel = try ThumbnailVault(secret: secret, channel: -201, bot: 7, directory: root)
        let wrongSecret = try ThumbnailVault(secret: IndexCipher.generate(), channel: -200, bot: 7, directory: root)
        for other in [wrongBot, wrongChannel, wrongSecret] {
            let rejected = try await other.stage(first, wanted: Set(ids), directory: restored) { ref, _ in files[ref.file]! }
            precondition(rejected.failed == 1 && rejected.files.isEmpty)
            precondition(other.existing(ids: Set(ids)).isEmpty)
        }
        let one = try await vault.build(ids: [ids[1]], directory: root, upload: send)
        precondition(one.count == 1 && one[0].hashes[ids[0].uuidString] == nil)
        try red.write(to: local(2))
        try blue.write(to: local(3))
        do {
            _ = try await vault.build(ids: ids, directory: root, limit: 1) { data, number in
                if number == 2 { throw URLError(.timedOut) }
                return try await send(data, number)
            }
            preconditionFailure("Expected simulated timeout")
        } catch let error as URLError { precondition(error.code == .timedOut) }
        let resumed = try await vault.build(ids: ids, directory: root, limit: 1, upload: send)
        precondition(resumed.count == 3 && files.count == 4)
        print("Encrypted thumbnail pack round-trip, delta, eviction, partial restore, ownership and retry passed")
    }
}
