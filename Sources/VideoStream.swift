import Foundation
import AVFoundation
import UniformTypeIdentifiers

enum VideoStreamError: Error {
    case invalidParts, invalidRange, unavailable, invalidResponse, invalidLength
}

// Telegram documents are arbitrary byte slices, not individually playable clips.
struct VideoLayout {
    let starts: [Int64]
    let sizes: [Int64]
    let total: Int64

    init(parts: [(index: Int, size: Int64)], total: Int64) throws {
        var starts = [Int64]()
        var position: Int64 = 0
        for (i, part) in parts.enumerated() {
            guard part.index == i, part.size > 0, part.size <= 20 * 1024 * 1024,
                  position <= Int64.max - part.size else { throw VideoStreamError.invalidParts }
            starts.append(position)
            position += part.size
        }
        guard position == total, total > 0 else { throw VideoStreamError.invalidParts }
        self.starts = starts
        self.sizes = parts.map { $0.size }
        self.total = total
    }

    func part(at offset: Int64) -> Int? {
        guard offset >= 0, offset < total else { return nil }
        var left = 0, right = starts.count
        while left + 1 < right {
            let mid = (left + right) / 2
            if starts[mid] <= offset { left = mid } else { right = mid }
        }
        return left
    }

    // While probing or waiting, reserve all bandwidth for AVFoundation.
    func prefetchCount(playing: Bool, limit: Int, index: Int, received: Int64) -> Int {
        guard playing, limit > 0, sizes.indices.contains(index) else { return 0 }
        let filled = Double(received) / Double(sizes[index])
        return min(limit, sizes.count - index - 1, filled >= 0.9 ? 2 : filled >= 0.6 ? 1 : 0)
    }

    // A server may ignore Range. Only trust a suffix with exact bounds.
    func responseStart(index: Int, requested: Int64, response: HTTPURLResponse) -> Int64? {
        let size = sizes[index]
        let start: Int64
        switch response.statusCode {
        case 200: start = 0
        case 206 where requested > 0 && requested < size:
            guard response.value(forHTTPHeaderField: "Content-Range") ==
                "bytes \(requested)-\(size - 1)/\(size)" else { return nil }
            start = requested
        default: return nil
        }
        let length = response.expectedContentLength
        return length < 0 || length == size - start ? start : nil
    }

    func end(offset: Int64, length: Int, toEnd: Bool) throws -> Int64 {
        guard offset >= 0, offset <= total, length >= 0 else { throw VideoStreamError.invalidRange }
        return toEnd ? total : offset + min(Int64(length), total - offset)
    }
}

// AVFoundation callbacks, URLSession delegate events and file I/O share one
// serial queue. Neither network URLs nor bot tokens are passed to AVPlayer.
final class VideoStream: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate, @unchecked Sendable {
    typealias Resolve = @Sendable (Int) async throws -> URL
    private let queue = DispatchQueue(label: "cloudvault.video.resource", qos: .userInitiated)
    private let layout: VideoLayout
    private let type: UTType
    private let resolve: Resolve
    private let capacity: Int
    private let lookAhead: Int
    private let configuration: URLSessionConfiguration
    private var session: URLSession?
    private var requests: [AVAssetResourceLoadingRequest] = []
    private var cache: [Int: Slot] = [:]
    private var order: [Int] = []
    private var closed = false
    private var playing = false
    private var started = false

    func setPlaying(_ active: Bool) {
        queue.async { [self] in
            guard !closed, playing != active else { return }
            playing = active
            if active { started = true }
            pump()
        }
    }
    private var speculativeFailures = Set<Int>()
    let asset: AVURLAsset
    private var received: Int64 = 0
    private var measured: Int64 = 0
    private var lastSample = ProcessInfo.processInfo.systemUptime
    private var speed: Int64 = 0

    struct Sample: Equatable {
        let cached: Int64
        let total: Int64
        let bytesPerSecond: Int64
        let completeParts: Int
        let parts: Int
    }

    func snapshot() async -> Sample {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastSample >= 0.95 {
                    speed = Int64(Double(received - measured) / (now - lastSample))
                    measured = received
                    lastSample = now
                }
                continuation.resume(returning: Sample(
                    cached: cache.values.reduce(Int64(0)) { $0 + $1.count },
                    total: layout.total, bytesPerSecond: speed,
                    completeParts: cache.values.filter { $0.complete && $0.base == 0 }.count, parts: layout.sizes.count))
            }
        }
    }

    private final class Slot {
        let id = UUID()
        let file: FileHandle
        // File offset zero holds byte 'base' of the Telegram document.
        var base: Int64 = 0
        var count: Int64 = 0
        var complete = false
        var resolver: Task<Void, Never>?
        var task: URLSessionDataTask?

        init() throws {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            guard FileManager.default.createFile(atPath: url.path, contents: nil,
                                                 attributes: [.posixPermissions: 0o600]) else {
                throw VideoStreamError.unavailable
            }
            // Unlink immediately. Closing the handle also releases the cache
            // on cancellation, eviction, or process termination.
            defer { try? FileManager.default.removeItem(at: url) }
            file = try FileHandle(forUpdating: url)
        }

        func dispose() {
            resolver?.cancel()
            task?.cancel()
            try? file.close()
        }
    }

    init(layout: VideoLayout, ext: String, prefetch: Int, cacheMB: Int,
         configuration: URLSessionConfiguration = .ephemeral, resolve: @escaping Resolve) throws {
        guard ["mov", "mp4", "m4v"].contains(ext),
              let type = UTType(filenameExtension: ext) else { throw VideoStreamError.unavailable }
        self.type = type
        self.layout = layout
        self.resolve = resolve
        self.configuration = configuration
        self.lookAhead = min(2, max(0, prefetch))
        let bytes = Int64(min(250, max(80, cacheMB))) * 1024 * 1024
        self.capacity = min(32, max(4, Int(bytes / (layout.sizes.max() ?? 1))))
        self.asset = AVURLAsset(url: URL(string: "cvstream://media/\(UUID().uuidString).\(ext)")!)
        super.init()
        asset.resourceLoader.setDelegate(self, queue: queue)
    }

    func close() {
        queue.async { self.shutdown() }
    }

    private func shutdown() {
        guard !closed else { return }
        closed = true
        for request in requests where !request.isCancelled && !request.isFinished {
            request.finishLoading(with: URLError(.cancelled))
        }
        requests.removeAll()
        for slot in cache.values { slot.dispose() }
        cache.removeAll()
        order.removeAll()
        session?.invalidateAndCancel()
        session = nil
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard !closed, request.request.url?.scheme == "cvstream" else { return false }
        if let info = request.contentInformationRequest {
            info.contentType = type.identifier
            info.contentLength = layout.total
            info.isByteRangeAccessSupported = true
        }
        guard request.dataRequest != nil else { request.finishLoading(); return true }
        requests.insert(request, at: 0)
        pump()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        requests.removeAll { $0 === request }
        pump()
    }

    // Return the index whose next bytes the player needs. currentOffset is
    // advanced by AVFoundation after each respond(with:), including seeks.
    private func serve(_ request: AVAssetResourceLoadingRequest) throws -> Int? {
        guard let data = request.dataRequest else { throw VideoStreamError.invalidRange }
        let end = try layout.end(offset: data.requestedOffset, length: data.requestedLength,
                                 toEnd: data.requestsAllDataToEndOfResource)
        while data.currentOffset < end {
            if request.isCancelled { return nil }
            let offset = data.currentOffset
            guard let index = layout.part(at: offset) else { throw VideoStreamError.invalidRange }
            let local = offset - layout.starts[index]
            guard let slot = cache[index] else { return index }
            if local < slot.base {
                // Backward seek into an uncached prefix of a ranged download.
                discard(index)
                return index
            }
            let limit = slot.base + slot.count
            let available = slot.complete ? limit : min(limit, layout.sizes[index] - 1)
            guard local < available else { return index }
            let size = Int(min(256 * 1024, min(available - local, end - offset)))
            try slot.file.seek(toOffset: UInt64(local - slot.base))
            guard let bytes = try slot.file.read(upToCount: size), !bytes.isEmpty else {
                throw VideoStreamError.invalidLength
            }
            touch(index)
            data.respond(with: bytes)
            guard data.currentOffset > offset else { throw VideoStreamError.invalidRange }
        }
        request.finishLoading()
        return nil
    }

    private func touch(_ index: Int) {
        if order.last == index { return }
        order.removeAll { $0 == index }
        order.append(index)
    }

    private func discard(_ index: Int) {
        cache.removeValue(forKey: index)?.dispose()
        order.removeAll { $0 == index }
    }

    private func pump() {
        guard !closed else { return }
        var needed: [Int] = []
        var offsets: [Int: Int64] = [:]
        for request in requests where !request.isFinished && !request.isCancelled {
            do {
                if let i = try serve(request), let data = request.dataRequest {
                    if offsets[i] == nil { needed.append(i) }
                    offsets[i] = min(offsets[i] ?? Int64.max, data.currentOffset - layout.starts[i])
                }
            } catch { request.finishLoading(with: VideoStreamError.invalidRange) }
        }
        requests.removeAll { $0.isFinished || $0.isCancelled }
        guard let first = needed.first else { return }
        var wanted = Array(needed.prefix(3))
        // A tail metadata probe often temporarily replaces the first request.
        // Keep its prefix so the first frame doesn't need a second download.
        if !started, cache[0]?.base == 0, !wanted.contains(0), wanted.count < 3 {
            wanted.append(0)
        }
        let count = layout.prefetchCount(playing: playing, limit: lookAhead, index: first,
                                         received: cache[first]?.count ?? 0)
        // When crossing a boundary the old second prefetch becomes the
        // immediate successor. Keep it rather than restarting it at 60%.
        if playing, lookAhead > 0, cache[first + 1]?.complete == false,
           wanted.count < 3, !wanted.contains(first + 1) {
            wanted.append(first + 1)
        }
        if count > 0 {
            for next in (first + 1)..<(first + 1 + count)
                where !wanted.contains(next) && !speculativeFailures.contains(next) && wanted.count < 3 {
                wanted.append(next)
            }
        }
        // A seek supersedes obsolete transfers, but completed slots stay in LRU.
        for i in Array(cache.keys) where cache[i]?.complete == false && !wanted.contains(i) {
            discard(i)
        }
        for i in wanted {
            if let slot = cache[i] {
                let priority = needed.contains(i) ? URLSessionTask.highPriority : URLSessionTask.lowPriority
                if let task = slot.task, task.priority != priority { task.priority = priority }
                continue
            }
            if cache.count >= capacity, let victim = order.first(where: { !wanted.contains($0) }) { discard(victim) }
            let offset = offsets[i] ?? 0
            do { try start(i, priority: needed.contains(i), base: offset >= 256 * 1024 ? offset : 0) }
            catch {
                if needed.contains(i) { fail(i); return }
                speculativeFailures.insert(i)
            }
        }
    }

    private func start(_ index: Int, priority: Bool, base: Int64) throws {
        let slot = try Slot()
        slot.base = base
        cache[index] = slot
        touch(index)
        let resolve = self.resolve
        let id = slot.id
        slot.resolver = Task { [weak self] in
            let url = try? await resolve(index)
            guard !Task.isCancelled, let self else { return }
            self.queue.async {
                guard !self.closed, let slot = self.cache[index], slot.id == id else { return }
                guard let url else { self.fail(index); return }
                if self.session == nil {
                    let delegateQueue = OperationQueue()
                    delegateQueue.maxConcurrentOperationCount = 1
                    delegateQueue.underlyingQueue = self.queue
                    self.session = URLSession(configuration: self.configuration, delegate: self,
                                              delegateQueue: delegateQueue)
                }
                var request = URLRequest(url: url)
                if base > 0 { request.setValue("bytes=\(base)-", forHTTPHeaderField: "Range") }
                let task = self.session?.dataTask(with: request)
                task?.priority = priority ? URLSessionTask.highPriority : URLSessionTask.lowPriority
                slot.task = task
                task?.resume()
            }
        }
    }

    private func fail(_ index: Int) {
        discard(index)
        speculativeFailures.insert(index)
        for request in requests where !request.isCancelled && !request.isFinished {
            if let data = request.dataRequest, layout.part(at: data.currentOffset) == index {
                request.finishLoading(with: VideoStreamError.unavailable)
            }
        }
        requests.removeAll { $0.isFinished || $0.isCancelled }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let (index, slot) = cache.first(where: { $0.value.task === dataTask }),
              let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            return
        }
        if slot.base > 0, [400, 416].contains(http.statusCode),
           let url = dataTask.originalRequest?.url {
            // Endpoint rejected Range. Retry once from byte zero.
            slot.base = 0
            let retry = session.dataTask(with: url)
            retry.priority = dataTask.priority
            slot.task = retry
            completionHandler(.cancel)
            retry.resume()
            return
        }
        guard let start = layout.responseStart(index: index, requested: slot.base, response: http) else {
            completionHandler(.cancel)
            fail(index)
            return
        }
        slot.base = start
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let (index, slot) = cache.first(where: { $0.value.task === dataTask }) else { return }
        do {
            guard Int64(data.count) <= layout.sizes[index] - slot.base - slot.count else { throw VideoStreamError.invalidLength }
            try slot.file.seek(toOffset: UInt64(slot.count))
            try slot.file.write(contentsOf: data)
            received += Int64(data.count)
            slot.count += Int64(data.count)
            pump()
        } catch { fail(index) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let (index, slot) = cache.first(where: { $0.value.task === task }) else { return }
        guard error == nil, slot.base + slot.count == layout.sizes[index] else { fail(index); return }
        slot.complete = true
        slot.task = nil
        pump()
    }
}
