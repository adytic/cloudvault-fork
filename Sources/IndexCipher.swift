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

    // A decoded but incompatible index must never be reported as a bad key.
    // Only try keys supplied by the user or retrieved from this app's Keychain.
    enum RecoveryError: LocalizedError {
        case incompatible(String)
        var errorDescription: String? {
            switch self {
            case .incompatible(let field):
                return "Kunci cocok. Isi indeks tidak dapat dibaca (\(field)). Simpan berkas ini dan coba cadangan sebelumnya atau ekspor JSON."
            }
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data, keys: [String]) throws -> T {
        try decodeWithKey(type, from: data, keys: keys).0
    }

    static func decodeWithKey<T: Decodable>(_ type: T.Type, from data: Data, keys: [String]) throws -> (T, String) {
        guard !keys.isEmpty else { throw Failure.invalidKey }
        for key in keys {
            try Task.checkCancellation()
            guard let plain = try? open(data, using: key) else { continue }
            do {
                return (try JSONDecoder().decode(type, from: plain), key)
            } catch let error as DecodingError {
                // Never display or log raw decrypted values or decoder debug descriptions.
                let path: [CodingKey]
                switch error {
                case .keyNotFound(let key, let context): path = context.codingPath + [key]
                case .typeMismatch(_, let context), .valueNotFound(_, let context),
                     .dataCorrupted(let context): path = context.codingPath
                @unknown default: path = []
                }
                let field = path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
                throw RecoveryError.incompatible(field.isEmpty ? "format JSON" : field)
            } catch {
                throw RecoveryError.incompatible("format indeks")
            }
        }
        throw Failure.invalidArchive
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
