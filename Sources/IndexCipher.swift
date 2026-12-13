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
