import SwiftUI
import AVFoundation

enum MediaLoadingStyle: String {
    static let key = "media.loadingStyle"
    case compact, legacy
}

struct MediaLoadingSettings: View {
    @AppStorage(MediaLoadingStyle.key) private var style = MediaLoadingStyle.compact

    var body: some View {
        Section {
            Picker("Indikator pemuatan", selection: $style) {
                Text("Ringkas").tag(MediaLoadingStyle.compact)
                Text("Legacy").tag(MediaLoadingStyle.legacy)
            }
            .accessibilityIdentifier("media.loading.style")
        } header: {
            Text("Tampilan media")
        } footer: {
            Text("Ringkas menampilkan cincin kecil di sudut media. Ketuk cincin unduhan untuk melihat progres atau membatalkan. Legacy menampilkan rincian langsung.")
        }
    }
}

/// Keep the viewer and file grid in sync without starting another request.
struct MediaLoadingRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let symbol: String
    let label: String
    let fraction: Double?
    var diameter: CGFloat = 26

    init(item: VaultItem, label: String, fraction: Double?, diameter: CGFloat = 26) {
        symbol = item.isLivePhoto ? "livephoto" : item.kind == .video ? "play.fill" : "arrow.down"
        self.label = label
        self.fraction = fraction.flatMap { $0.isFinite && $0 > 0 ? min($0, 1) : nil }
        self.diameter = diameter
    }

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.35))
            Circle().strokeBorder(.white.opacity(0.34), lineWidth: 1.6)
            if let fraction {
                arc(fraction)
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .linear(duration: 0.18), value: fraction)
            } else if reduceMotion {
                arc(0.3).rotationEffect(.degrees(-90))
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
                    arc(0.29).rotationEffect(.degrees(phase * 360))
                }
            }
            Image(systemName: symbol)
                .font(.system(size: diameter * (symbol == "livephoto" ? 0.63 : 0.44), weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: .black.opacity(0.36), radius: 2, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(fraction.map { "\(Int($0 * 100)) persen" } ?? "Sedang memuat"))
    }

    private func arc(_ progress: Double) -> some View {
        Circle().inset(by: 0.9).trim(from: 0, to: CGFloat(progress))
            .stroke(.white, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
    }
}

/// Align to the fitted image, leaving space for transport controls on tall media.
struct MediaCorner<Content: View>: View {
    let mediaSize: CGSize
    let reservedBottom: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let rect = mediaSize.width > 0 && mediaSize.height > 0 && !bounds.isEmpty
                ? AVMakeRect(aspectRatio: mediaSize, insideRect: bounds) : bounds
            let right = min(rect.maxX, bounds.maxX)
            let bottom = min(rect.maxY, bounds.maxY - reservedBottom)
            content()
                .frame(width: 44, height: 44)
                .position(x: max(22, right - 27), y: max(22, bottom - 27))
        }
    }
}
