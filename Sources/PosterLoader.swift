import Foundation
import UIKit
import Photos
import AVFoundation
import CryptoKit
import Combine

@MainActor
final class PosterLoader: ObservableObject {
    private let gate = DownloadGate()
    private var batch: Task<Void, Never>?
    private var generation = UUID()
    @Published private(set) var progress: (done: Int, total: Int)?
    @Published private(set) var report: String?

    func cancel() {
        batch?.cancel()
        batch = nil
        generation = UUID()
        progress = nil
        report = nil
    }

    func rebuild(_ store: Store) {
        guard batch == nil else { return }
        let ids = store.items.filter { $0.deletedAt == nil && $0.kind != .file && $0.status == .done }.map(\.id)
        let token = generation
        progress = (0, ids.count)
        report = nil
        batch = Task { [weak store] in
            guard let store else { return }
            var restored = 0, unavailable = 0
            for (i, id) in ids.enumerated() {
                guard token == generation, !Task.isCancelled else { return }
                if let item = store.item(id: id), item.deletedAt == nil {
                    let existing = await Self.diskImage(item)
                    if existing == nil {
                        if await load(item, store: store, manual: true) != nil { restored += 1 }
                        else { unavailable += 1 }
                    }
                }
                guard token == generation, !Task.isCancelled else { return }
                progress = (i + 1, ids.count)
            }
            report = "\(restored) dipulihkan · \(unavailable) belum tersedia"
            progress = nil
            batch = nil
        }
    }

    private static func diskImage(_ item: VaultItem) async -> UIImage? {
        guard let name = item.thumbnailName, name == (name as NSString).lastPathComponent else { return nil }
        let url = LocalFiles.thumbsDir.appendingPathComponent(name)
        return await Task.detached(priority: .utility) {
            UIImage(contentsOfFile: url.path)?.preparingForDisplay()
        }.value
    }

    func load(_ input: VaultItem, store: Store, manual: Bool = false) async -> UIImage? {
        let token = generation
        let id = input.id
        if !manual, let image = ThumbnailImageCache.image(for: id) { return image }
        guard let item = store.item(id: id), item.kind != .file else { return nil }
        if !manual, let image = await Self.diskImage(item) {
            guard generation == token, !Task.isCancelled else { return nil }
            ThumbnailImageCache.store(image, for: id)
            return image
        }
        if !manual { try? await Task.sleep(nanoseconds: 220_000_000) }
        guard !Task.isCancelled, token == generation else { return nil }
        do { try await gate.acquire() } catch { return nil }
        defer { Task { await gate.release() } }
        guard generation == token, !Task.isCancelled else { return nil }
        if !manual, let cached = ThumbnailImageCache.image(for: id) { return cached }
        let poster: UIImage?
        if manual, let cached = ThumbnailImageCache.image(for: id) {
            poster = cached
        } else {
            poster = await recover(item, store: store, manual: manual, token: token)
        }
        guard let poster, !Task.isCancelled, generation == token, var current = store.item(id: id),
              current.sha256 == item.sha256, current.deletedAt == item.deletedAt,
              let name = ThumbnailMaker.save(poster, for: id) else { return nil }
        if current.thumbnailName != name {
            current.thumbnailName = name
            store.update(current)
        }
        return poster
    }

    private func recover(_ item: VaultItem, store: Store, manual: Bool, token: UUID) async -> UIImage? {
        if let local = item.localIdentifier,
           let asset = PHAsset.fetchAssets(withLocalIdentifiers: [local], options: nil).firstObject,
           let image = await Self.requestPoster(for: asset, network: item.status != .done) {
            return image
        }
        if let url = store.downloadedURL(for: item) ?? item.stagedFileURL {
            if item.kind == .video {
                if let result = await ThumbnailMaker.fromVideoFile(url) { return result }
            } else if let result = await Task.detached(priority: .utility, operation: {
                ThumbnailMaker.fromImageFile(url)
            }).value { return result }
        }
        guard token == generation, !Task.isCancelled, item.status == .done else { return nil }
        if let file = item.thumbnailFileId, let api = store.ownerAPI(forBotId: item.botId) {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temp) }
            do {
                try await api.downloadFile(fileId: file, to: temp)
                if let result = ThumbnailMaker.fromImageFile(temp) { return result }
            } catch { /* Older thumbnails can expire. Try the backed-up media. */ }
        }
        guard token == generation, !Task.isCancelled, item.deletedAt == nil,
              manual || UserDefaults.standard.object(forKey: "poster.automatic") as? Bool != false else { return nil }
        #if DEBUG && targetEnvironment(simulator)
        if let id = item.telegramFileId, let bytes = store.fixtureDocuments[id] { return UIImage(data: bytes) }
        #endif
        guard store.isOnline, store.isOnWifi else { return nil }
        if item.kind == .video {
            guard let stream = try? store.videoSource(item, prefetch: 0, cacheMB: 80, posterOnly: true) else { return nil }
            defer { stream.close() }
            return await withTaskCancellationHandler {
                await ThumbnailMaker.fromAsset(stream.asset)
            } onCancel: { stream.close() }
        }
        guard manual || UserDefaults.standard.object(forKey: "gallery.autoPhotos") as? Bool != false else { return nil }
        return try? await recoverStill(item, store: store, token: token)
    }

    // Use only the still component of a Live Photo. Never touch the normal
    // downloads folder, transfer records, or the paired MOV.
    private func recoverStill(_ item: VaultItem, store: Store, token: UUID) async throws -> UIImage? {
        let size = item.primaryFileSize
        guard size > 0, size <= PhotoRecovery.maximumAutomaticSize else { return nil }
        var parts = (item.parts ?? []).sorted { $0.index < $1.index }
        if parts.isEmpty, let file = item.telegramFileId {
            parts = [VaultPart(index: 0, messageId: 0, telegramFileId: file, size: size, botId: item.botId)]
        }
        guard PhotoRecovery.valid(parts.map { ($0.index, $0.size, $0.telegramFileId) }, expected: size) else { return nil }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        try Data().write(to: temp, options: .completeFileProtection)
        let writer = try FileHandle(forWritingTo: temp)
        defer { try? writer.close() }
        for part in parts {
            guard !Task.isCancelled, generation == token, store.isOnWifi,
                  let api = store.ownerAPI(forBotId: part.botId ?? item.botId) else { return nil }
            let slice = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: slice) }
            try await api.downloadFile(fileId: part.telegramFileId, to: slice, cellular: false)
            try Task.checkCancellation()
            try await Task.detached(priority: .utility) {
                let data = try Data(contentsOf: slice, options: .mappedIfSafe)
                guard Int64(data.count) == part.size else { throw VideoStreamError.invalidLength }
                try writer.write(contentsOf: data)
            }.value
        }
        return await Task.detached(priority: .utility) { () -> UIImage? in
            if let expected = item.sha256, sha256Hex(ofFileAt: temp) != expected { return nil }
            return ThumbnailMaker.fromImageFile(temp)
        }.value
    }

    private static func requestPoster(for asset: PHAsset, network: Bool) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = network
            // highQualityFormat memanggil callback sekali dengan hasil akhir,
            // bukan versi degraded yang harus ditunggu lanjutannya.
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            var resumed = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 400, height: 400),
                contentMode: .aspectFill,
                options: options
            ) { result, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? NSNumber)?.boolValue ?? false
                if degraded { return }
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: result)
            }
        }
    }
}
