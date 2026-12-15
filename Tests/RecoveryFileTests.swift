import Foundation

@main
struct RecoveryFileTests {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let json = Data(#"{"version":1,"items":[],"folders":[]}"#.utf8)
        let key = IndexCipher.generate()
        let sealed = try IndexCipher.seal(json, using: key)
        for filename in ["indeks.json", "cadangan.cvbackup", "Telegram (1).bin", "tanpa ekstensi"] {
            let url = dir.appendingPathComponent(filename)
            try (Data([0xef,0xbb,0xbf]) + json).write(to: url)
            guard case let .json(decoded) = try RecoveryFile.read(url) else { fatalError() }
            precondition(decoded == json)
            try sealed.write(to: url)
            guard case let .encrypted(bytes) = try RecoveryFile.read(url) else { fatalError() }
            let plain = try IndexCipher.open(bytes, using: key)
            precondition(plain == json)
            precondition((try? IndexCipher.open(bytes, using: IndexCipher.generate())) == nil)
            for bad in [Data(), Data("CVIX01".utf8), Data("invalid".utf8)] {
                try bad.write(to: url)
                precondition((try? RecoveryFile.read(url)) == nil)
            }
        }
        print("JSON, encrypted archive, generic provider names, wrong key and invalid data checks passed")
    }
}
