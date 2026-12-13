import SwiftUI

// Use the platform's scrolling backdrop in iOS 26. Older releases fade the
// material with a mask so there is no hard horizontal edge over photographs.
extension View {
    @ViewBuilder
    func galleryTopBar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if #available(iOS 26.0, *) {
            self.safeAreaBar(edge: .top, spacing: 0) { content() }
                .scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self.safeAreaInset(edge: .top, spacing: 0) {
                content().background { FadingHeader() }
            }
        }
    }

    @ViewBuilder
    func trackGalleryRows(columns: Int, spacing: CGFloat,
                          window: Binding<GalleryWindow>) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: GalleryWindow.self) { geo in
                GalleryWindow.rows(
                    width: geo.containerSize.width - geo.contentInsets.leading - geo.contentInsets.trailing,
                    height: geo.containerSize.height - geo.contentInsets.top - geo.contentInsets.bottom,
                    offset: geo.contentOffset.y + geo.contentInsets.top,
                    columns: columns, spacing: spacing)
            } action: { _, rows in
                window.wrappedValue = rows
            }
        } else {
            self
        }
    }

    @ViewBuilder
    func photoSource(_ id: UUID, in namespace: Namespace.ID, enabled: Bool) -> some View {
        if #available(iOS 18.0, *), enabled {
            self.matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    @ViewBuilder
    func photoZoom(_ id: UUID, in namespace: Namespace.ID, enabled: Bool) -> some View {
        if #available(iOS 18.0, *), enabled {
            self.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
    }
}

private struct FadingHeader: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if reduceTransparency {
                Color(uiColor: .systemBackground)
            } else {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Color(uiColor: .systemBackground).opacity(0.27))
                    .mask(LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black.opacity(0.94), location: 0.55),
                        .init(color: .black.opacity(0.72), location: 0.79),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom))
                    .padding(.bottom, -18)
            }
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }
}

struct PhotoPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.965 : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.20), value: configuration.isPressed)
    }
}
