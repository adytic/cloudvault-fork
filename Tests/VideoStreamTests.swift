import Foundation
import AVFoundation

// Two 64x64 H.264 keyframes, red then blue, generated with FFmpeg.
private final class Fixture: URLProtocol {
    static let movie = MotionFixture.movie
    static let parts = [Data(movie.prefix(1100)), Data(movie.dropFirst(1100))]
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "test.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let bytes = Self.parts[Int(url.lastPathComponent)!]
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Length": String(bytes.count)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: bytes.prefix(16))
        client?.urlProtocol(self, didLoad: bytes.dropFirst(16))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

// Keep the first response open after 512 KiB. The movie has a front
// moov and a free box padding the file to the size of five Telegram parts.
// A decoder waiting for a full document cannot pass this test.
private final class SlowFixture: URLProtocol {
    static let partSize = 19 * 1024 * 1024
    static let total = 5 * partSize
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "slow.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let index = Int(url.lastPathComponent)!
        let offset = Int(request.value(forHTTPHeaderField: "Range")?.dropFirst(6).dropLast() ?? "0")!
        let length = Self.partSize - offset
        var headers = ["Content-Length": String(length)]
        if offset > 0 { headers["Content-Range"] = "bytes \(offset)-\(Self.partSize - 1)/\(Self.partSize)" }
        let response = HTTPURLResponse(url: url, statusCode: offset == 0 ? 200 : 206,
                                       httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        var chunk = Data()
        if index == 0 && offset == 0 {
            chunk = MotionFixture.movie
            let padding = UInt32(Self.total - chunk.count).bigEndian
            withUnsafeBytes(of: padding) { chunk.append(contentsOf: $0) }
            chunk.append(contentsOf: "free".utf8)
        }
        chunk.count = min(512 * 1024, length)
        client?.urlProtocol(self, didLoad: chunk)
        if length == chunk.count { client?.urlProtocolDidFinishLoading(self) }
    }
    override func stopLoading() {}
}

@main
struct VideoStreamTests {
    static func testFirstFrame() throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SlowFixture.self]
        let layout = try VideoLayout(parts: (0..<5).map { ($0, Int64(SlowFixture.partSize)) },
                                     total: Int64(SlowFixture.total))
        let source = try VideoStream(layout: layout, ext: "mp4", prefetch: 2, cacheMB: 80,
                                     configuration: config) { index in
            precondition(index == 0 || index == 4, "Speculative download during startup")
            return URL(string: "https://slow.invalid/\(index)")!
        }
        defer { source.close() }
        let decoder = AVAssetImageGenerator(asset: source.asset)
        let timeout = DispatchWorkItem { fatalError("Timed out decoding partial response") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timeout)
        defer { timeout.cancel() }
        let image = try decoder.copyCGImage(at: .zero, actualTime: nil)
        precondition(image.width == 64 && image.height == 64)
        print("First frame decoded with only 512 KiB available in the first of five 19 MiB parts")
    }

    static func main() throws {
        try testFirstFrame()
        let layout = try VideoLayout(parts: [(0,19),(1,19),(2,5)], total: 43)
        precondition(layout.part(at: -1) == nil && layout.part(at: 43) == nil)
        precondition([0,18,19,37,38,42].map { layout.part(at: $0) } == [0,0,1,1,2,2])
        let end = try layout.end(offset: 18, length: 3, toEnd: false)
        let tail = try layout.end(offset: 40, length: Int.max, toEnd: false)
        let all = try layout.end(offset: 1, length: 1, toEnd: true)
        precondition(end == 21 && tail == 43 && all == 43)
        precondition((try? VideoLayout(parts: [(0,1),(2,2)], total: 3)) == nil)
        precondition((try? VideoLayout(parts: [(0,1),(0,2)], total: 3)) == nil)
        precondition((try? VideoLayout(parts: [(0,2)], total: 3)) == nil)
        precondition((try? VideoLayout(parts: [(0,0)], total: 0)) == nil)
        precondition(layout.prefetchCount(playing: false, limit: 2, index: 0, received: 19) == 0)
        precondition(layout.prefetchCount(playing: true, limit: 2, index: 0, received: 5) == 0)
        precondition(layout.prefetchCount(playing: true, limit: 2, index: 0, received: 12) == 1)
        precondition(layout.prefetchCount(playing: true, limit: 2, index: 0, received: 18) == 2)
        precondition(layout.prefetchCount(playing: true, limit: 0, index: 0, received: 19) == 0)
        precondition(layout.prefetchCount(playing: true, limit: 2, index: 2, received: 5) == 0)
        func response(_ code: Int, _ length: Int, _ range: String = "") -> HTTPURLResponse {
            HTTPURLResponse(url: URL(string: "https://test.invalid/0")!, statusCode: code,
                httpVersion: "HTTP/1.1", headerFields: ["Content-Length": String(length), "Content-Range": range])!
        }
        precondition(layout.responseStart(index: 0, requested: 11, response: response(200, 19)) == 0)
        precondition(layout.responseStart(index: 0, requested: 11, response: response(206, 8, "bytes 11-18/19")) == 11)
        precondition(layout.responseStart(index: 0, requested: 11, response: response(206, 8, "bytes 10-17/19")) == nil)
        precondition(layout.responseStart(index: 0, requested: 11, response: response(206, 8)) == nil)
        precondition(layout.responseStart(index: 0, requested: 11, response: response(200, 8)) == nil)
        let mock = URLSessionConfiguration.ephemeral
        mock.protocolClasses = [Fixture.self]
        let split = try VideoLayout(parts: Fixture.parts.enumerated().map { ($0.offset, Int64($0.element.count)) },
                                    total: Int64(Fixture.movie.count))
        for count in [0,2] {
            let source = try VideoStream(layout: split, ext: "mp4", prefetch: count, cacheMB: 80,
                                         configuration: mock) { URL(string: "https://test.invalid/\($0)")! }
            defer { source.close() }
            let generator = AVAssetImageGenerator(asset: source.asset)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            for seconds in [1,0] {
                let image = try generator.copyCGImage(at: CMTime(value: Int64(seconds), timescale: 1), actualTime: nil)
                precondition(image.width == 64 && image.height == 64)
            }
        }
        print("Multipart decoding, range checks and backward seek passed")
    }
}
