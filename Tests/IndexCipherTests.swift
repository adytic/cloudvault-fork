import Foundation

@main
struct IndexCipherTests {
    static func main() throws {
        let key = IndexCipher.generate()
        let data = Data("foto dan folder 📷".utf8)
        let sealed = try IndexCipher.seal(data, using: key)
        let second = try IndexCipher.seal(data, using: key)
        let plain = try IndexCipher.open(sealed, using: key)
        precondition(plain == data && sealed != second)
        precondition((try? IndexCipher.open(sealed, using: IndexCipher.generate())) == nil)
        precondition((try? IndexCipher.key("invalid")) == nil)
        for offset in [0, 6, sealed.count - 1] {
            var broken = sealed
            broken[offset] ^= 1
            precondition((try? IndexCipher.open(broken, using: key)) == nil)
        }
        let token = "test-only-secret"
        func automatic(_ value: String, channel: Int64 = -1001234, bot: Int64 = 42) throws -> String {
            try BackupKeyMode.automatic.resolve(manual: nil, token: value, channel: channel, bot: bot)
        }
        let derived = try automatic(token)
        // Independent HKDF-SHA256 test vector. Old backups need a stable derivation.
        precondition(derived == "hxAVvuitgFP2GHKIP3elXGP/BP+EqnLUWr/Gvx5PWEw=")
        let archive = try IndexCipher.seal(data, using: derived)
        let restored = try IndexCipher.open(archive, using: automatic(token))
        precondition(restored == data)
        precondition((try? automatic("")) == nil)
        for wrong in [try automatic("rotated"), try automatic(token, channel: -1009999),
                      try automatic(token, bot: 43)] {
            precondition((try? IndexCipher.open(archive, using: wrong)) == nil)
        }
        precondition(BackupKeyMode.existing(nil) == .manual)
        precondition(BackupKeyMode.existing("unknown") == .manual)
        precondition(BackupKeyMode.existing("automatic") == .automatic)
        let manual = BackupKeyMode.manual
        precondition((try? manual.resolve(manual: nil, token: token, channel: 1, bot: 2)) == nil)
        precondition((try? manual.resolve(manual: "", token: token, channel: 1, bot: 2)) == nil)
        let legacyKey = try manual.resolve(manual: key, token: token, channel: 1, bot: 2)
        let legacy = try IndexCipher.open(sealed, using: legacyKey)
        precondition(legacy == data && (try? IndexCipher.open(sealed, using: derived)) == nil)
        let savedKey = try manual.resolve(manual: derived, token: "rotated", channel: -1001234, bot: 42)
        let fallback = try IndexCipher.open(archive, using: savedKey)
        precondition(fallback == data)
        // Fixed CVIX01 bytes exercise legacy decoding independently of seal().
        let previous = Data(base64Encoded: "Q1ZJWDAxAAECAwQFBgcICQoLK2exeqac4ljbCM+7gK/sFvMJcIPScbbpcaGQedo=")!
        let previousPlain = try IndexCipher.open(previous, using: "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=")
        precondition(previousPlain == Data("legacy CVIX01".utf8))
        struct Index: Decodable { let version: Int }
        let example = try IndexCipher.seal(Data(#"{"version":1}"#.utf8), using: key)
        let result = try IndexCipher.decode(Index.self, from: example, keys: [derived, key])
        precondition(result.version == 1)
        do {
            _ = try IndexCipher.decode(Index.self, from: example, keys: [derived])
            preconditionFailure("Wrong key accepted")
        } catch IndexCipher.Failure.invalidArchive {}
        let mismatch = try IndexCipher.seal(Data(#"{"version":"private-value"}"#.utf8), using: key)
        do {
            _ = try IndexCipher.decode(Index.self, from: mismatch, keys: [key, derived])
            preconditionFailure("Incompatible index accepted")
        } catch IndexCipher.RecoveryError.incompatible(let field) {
            precondition(field == "version")
        }
        print("IndexCipher tests passed")
    }
}
