import Foundation

// Kotak masuk bersama antara Share Extension dan app utama.
//
// Extension tidak mengupload ke Telegram dan tidak memegang token.
// Ia hanya menyalin lampiran ke container App Group beserta pilihan
// tujuan, lalu app utama mengimpornya ke antrean upload yang sama
// saat dibuka, kembali ke foreground, atau background task berjalan.
// Data utama app (indeks, thumbnail, token Keychain) tidak pindah ke
// container bersama; isinya hanya inbox ini dan snapshot folder.

enum ShareInbox {
    static let appGroupId = "group.com.adit.cloudvaultfork"

    struct EntryMetadata: Codable {
        var id: UUID
        var fileName: String
        // "gallery" atau "files", sama seperti origin VaultItem.
        var origin: String
        var folderId: UUID?
        var createdAt: Date
    }

    struct FolderSnapshot: Codable {
        var id: UUID
        var name: String
        var parentId: UUID?
    }

    // Nil bila entitlement App Group tidak tersedia di perangkat,
    // misalnya dicabut saat penandatanganan ulang. Pemanggil harus
    // menampilkan pesan jujur, bukan crash.
    static var containerURL: URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupId)
    }

    static var inboxURL: URL? {
        containerURL?.appendingPathComponent("ShareInbox", isDirectory: true)
    }

    // Entri yang sudah diklaim app utama dipindah ke sini secara atomik
    // sebelum diimpor, agar pemindaian berikutnya tidak mengimpor dobel.
    static var claimedURL: URL? {
        containerURL?.appendingPathComponent("ShareClaimed", isDirectory: true)
    }

    static var folderSnapshotURL: URL? {
        containerURL?.appendingPathComponent("folders-snapshot.json")
    }

    static func ensureDirectories() -> Bool {
        guard let inbox = inboxURL, let claimed = claimedURL else { return false }
        do {
            try FileManager.default.createDirectory(
                at: inbox, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(
                at: claimed, withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }

    // Nama file aman untuk disimpan di dalam direktori entri:
    // pemisah path dibuang, nama asli dipertahankan semaksimal mungkin.
    static func safeFileName(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "File" : cleaned
    }

    // Tulis entri baru: payload disalin streaming oleh pemanggil ke
    // direktori sementara, metadata ditulis, lalu direktori dipindah
    // atomik ke inbox agar app utama tidak membaca entri setengah jadi.
    static func makeTemporaryEntryDirectory(id: UUID) throws -> URL {
        guard let inbox = inboxURL, ensureDirectories() else {
            throw NSError(domain: "CloudVaultShare", code: 1, userInfo: [
                NSLocalizedDescriptionKey:
                    "Container bersama tidak tersedia. Berbagi belum bisa dipakai di perangkat ini."])
        }
        let dir = inbox.appendingPathComponent(".tmp-\(id.uuidString)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func commitEntry(tempDir: URL, metadata: EntryMetadata) throws {
        guard let inbox = inboxURL else {
            throw NSError(domain: "CloudVaultShare", code: 1, userInfo: [
                NSLocalizedDescriptionKey:
                    "Container bersama tidak tersedia. Berbagi belum bisa dipakai di perangkat ini."])
        }
        let data = try JSONEncoder().encode(metadata)
        try data.write(to: tempDir.appendingPathComponent("metadata.json"),
                       options: [.atomic])
        let destination = inbox.appendingPathComponent(
            metadata.id.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: tempDir, to: destination)
    }

    static func writeFolderSnapshot(_ folders: [FolderSnapshot]) {
        guard let url = folderSnapshotURL,
              let data = try? JSONEncoder().encode(folders) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    static func readFolderSnapshot() -> [FolderSnapshot] {
        guard let url = folderSnapshotURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(
                [FolderSnapshot].self, from: data) else { return [] }
        return decoded
    }

    // Salin file secara streaming per 1 MB, agar file besar tidak
    // dimuat penuh ke memori extension yang batasnya kecil.
    static func copyStreaming(from source: URL, to destination: URL) throws {
        let reader = try FileHandle(forReadingFrom: source)
        defer { try? reader.close() }
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let writer = try FileHandle(forWritingTo: destination)
        defer { try? writer.close() }
        while true {
            let chunk = try reader.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            try writer.write(contentsOf: chunk)
        }
    }
}
