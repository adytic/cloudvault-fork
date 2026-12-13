import Foundation
import AVFoundation

// Two 64x64 H.264 keyframes, red then blue, generated with FFmpeg.
private final class Fixture: URLProtocol {
    static let movie = Data(base64Encoded: """
AAAAIGZ0eXBpc29tAAACAGlzb21pc28yYXZjMW1wNDEAAAMYbW9vdgAAAGxtdmhkAAAAAAAAAAAA
AAAAAAAD6AAAB9AAAQAAAQAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAA
AABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAkN0cmFrAAAAXHRraGQAAAADAAAA
AAAAAAAAAAABAAAAAAAAB9AAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAABAAAAAAAA
AAAAAAAAAABAAAAAAEAAAABAAAAAAAAkZWR0cwAAABxlbHN0AAAAAAAAAAEAAAfQAAAAAAABAAAA
AAG7bWRpYQAAACBtZGhkAAAAAAAAAAAAAAAAAABAAAAAgABVxAAAAAAALWhkbHIAAAAAAAAAAHZp
ZGUAAAAAAAAAAAAAAABWaWRlb0hhbmRsZXIAAAABZm1pbmYAAAAUdm1oZAAAAAEAAAAAAAAAAAAA
ACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAASZzdGJsAAAAunN0c2QAAAAAAAAA
AQAAAKphdmMxAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAEAAQABIAAAASAAAAAAAAAABFUxhdmM2
MS4xOS4xMDEgbGlieDI2NAAAAAAAAAAAAAAAGP//AAAAMGF2Y0MBZBAK/+EAFGdkEAqsuITYCIAA
AAMAgAAAAwECAQAFaO4PLIv9+PgAAAAAEHBhc3AAAAABAAAAAQAAABRidHJ0AAAAAAAACuQAAAAA
AAAAGHN0dHMAAAAAAAAAAQAAAAIAAEAAAAAAHHN0c2MAAAAAAAAAAQAAAAEAAAACAAAAAQAAABxz
dHN6AAAAAAAAAAAAAAACAAACjQAAACwAAAAUc3RjbwAAAAAAAAABAAADSAAAAGF1ZHRhAAAAWW1l
dGEAAAAAAAAAIWhkbHIAAAAAAAAAAG1kaXJhcHBsAAAAAAAAAAAAAAAALGlsc3QAAAAkqXRvbwAA
ABxkYXRhAAAAAQAAAABMYXZmNjEuNy4xMDMAAAAIZnJlZQAAAsFtZGF0AAACXgYF//9a3EXpvebZ
SLeWLNgg2SPu73gyNjQgLSBjb3JlIDE2NCByMzEwOCAzMWUxOWY5IC0gSC4yNjQvTVBFRy00IEFW
QyBjb2RlYyAtIENvcHlsZWZ0IDIwMDMtMjAyMyAtIGh0dHA6Ly93d3cudmlkZW9sYW4ub3JnL3gy
NjQuaHRtbCAtIG9wdGlvbnM6IGNhYmFjPTEgcmVmPTEgZGVibG9jaz0xOjA6MCBhbmFseXNlPTB4
MzoweDExMyBtZT1oZXggc3VibWU9NyBwc3k9MSBwc3lfcmQ9MS4wMDowLjAwIG1peGVkX3JlZj0w
IG1lX3JhbmdlPTE2IGNocm9tYV9tZT0xIHRyZWxsaXM9MSA4eDhkY3Q9MSBjcW09MCBkZWFkem9u
ZT0yMSwxMSBmYXN0X3Bza2lwPTEgY2hyb21hX3FwX29mZnNldD0tMiB0aHJlYWRzPTIgbG9va2Fo
ZWFkX3RocmVhZHM9MSBzbGljZWRfdGhyZWFkcz0wIG5yPTAgZGVjaW1hdGU9MSBpbnRlcmxhY2Vk
PTAgYmx1cmF5X2NvbXBhdD0wIGNvbnN0cmFpbmVkX2ludHJhPTAgYmZyYW1lcz0wIHdlaWdodHA9
MCBrZXlpbnQ9MSBrZXlpbnRfbWluPTEgc2NlbmVjdXQ9NDAgaW50cmFfcmVmcmVzaD0wIHJjPWNy
ZiBtYnRyZWU9MCBjcmY9MjMuMCBxY29tcD0wLjYwIHFwbWluPTAgcXBtYXg9NjkgcXBzdGVwPTQg
aXBfcmF0aW89MS40MCBhcT0xOjEuMDAAgAAAACdliIQEv/7oyfzLKy/j1DezRimzSaccwj0dI/65
B2ZLyCHBWQeLicEAAAAoZYiCAX/+7oK+BTdfxA/DPPH60CFc+OqC9NC+nQ7qVEK2KAW9U6qGYA==
""", options: .ignoreUnknownCharacters)!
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

@main
struct VideoStreamTests {
    static func main() throws {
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
