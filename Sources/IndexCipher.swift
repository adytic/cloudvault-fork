import Foundation
import CryptoKit

enum IndexCipher {
    enum Failure: Error { case invalidKey, invalidArchive }
    private static let header = Data("CVIX01".utf8)

    static func generate() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
    }

    static func key(_ text: String) throws -> SymmetricKey {
        guard let bytes = Data(base64Encoded: text), bytes.count == 32 else {
            throw Failure.invalidKey
        }
        return SymmetricKey(data: bytes)
    }

    static func seal(_ data: Data, using text: String) throws -> Data {
        let box = try AES.GCM.seal(data, using: key(text), authenticating: header)
        guard let combined = box.combined else { throw Failure.invalidArchive }
        return header + combined
    }

    static func open(_ data: Data, using text: String) throws -> Data {
        guard data.starts(with: header) else { throw Failure.invalidArchive }
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(header.count))
        return try AES.GCM.open(box, using: key(text), authenticating: header)
    }
}

// Missing preferences predate automatic recovery. Never silently change an
// existing manual backup to use a token-derived key.
enum BackupKeyMode: String {
    case automatic, manual

    static func existing(_ value: String?) -> Self {
        value.flatMap(Self.init(rawValue:)) ?? .manual
    }

    func resolve(manual: String?, token: String, channel: Int64, bot: Int64) throws -> String {
        switch self {
        case .manual:
            guard let manual else { throw IndexCipher.Failure.invalidKey }
            _ = try IndexCipher.key(manual)
            return manual
        case .automatic:
            guard !token.isEmpty else { throw IndexCipher.Failure.invalidKey }
            // Stable across devices and channel renames. Keep these bytes and
            // the context encoding stable for existing CVIX01 archives.
            let derived = HKDF<SHA256>.deriveKey(
                inputKeyMaterial: SymmetricKey(data: Data(token.utf8)),
                salt: Data("com.adit.cloudvaultfork/index/auto/v1".utf8),
                info: Data("channel=\(channel);bot=\(bot)".utf8),
                outputByteCount: 32)
            return derived.withUnsafeBytes { Data($0).base64EncodedString() }
        }
    }
}
