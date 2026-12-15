import Foundation

enum RecoveryFile {
    case encrypted(Data)
    case json(Data)

    enum Problem: LocalizedError {
        case empty, tooLarge, unsupported, incomplete
        var errorDescription: String? {
            switch self {
            case .empty: return "Berkas kosong. Unduh ulang dari Telegram atau File."
            case .tooLarge: return "Berkas terlalu besar. Batas JSON 128 MiB dan .cvbackup 48 MB."
            case .unsupported: return "Isi berkas tidak dikenali. Pilih ekspor indeks JSON atau berkas .cvbackup CloudVault."
            case .incomplete: return "Berkas belum lengkap. Unduh ulang hingga selesai lalu coba lagi."
            }
        }
    }

    static func read(_ url: URL) throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        guard length != 0 else { throw Problem.empty }
        guard length <= 128 * 1024 * 1024 else { throw Problem.tooLarge }
        try handle.seek(toOffset: 0)
        var bytes = Data()
        while bytes.count < Int(length) {
            try Task.checkCancellation()
            guard let next = try handle.read(upToCount: min(1024 * 1024, Int(length) - bytes.count)),
                  !next.isEmpty else { throw Problem.incomplete }
            bytes.append(next)
        }
        if bytes.starts(with: Data("CVIX01".utf8)) {
            guard bytes.count <= 48_000_000 else { throw Problem.tooLarge }
            guard bytes.count >= 34 else { throw Problem.incomplete }
            return .encrypted(bytes)
        }
        if bytes.starts(with: [0xef, 0xbb, 0xbf]) { bytes.removeFirst(3) }
        guard let first = bytes.first(where: { ![9, 10, 13, 32].contains($0) }),
              first == 123 || first == 91 else { throw Problem.unsupported }
        return .json(bytes)
    }
}
