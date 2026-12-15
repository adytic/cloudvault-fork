import SwiftUI
import MapKit
import CoreLocation

// Peta layar penuh ala Apple Photos: pin thumbnail foto, klaster jarak
// 100 meter, strip foto klaster, toggle tampilkan foto, dan jenis peta.
// Klaster berbasis jarak geografis, bukan span layar, jadi dua lokasi
// yang berjarak lebih dari 100 meter tidak pernah menyatu hanya karena
// zoom out. Hanya wilayah yang terlihat yang dihitung, dan thumbnail
// pin dimuat malas secara asinkron dalam ukuran kecil dari file lokal
// yang sudah ada, tanpa mengunduh file asli.

private struct LocatedItem {
    let item: VaultItem
    let coordinate: CLLocationCoordinate2D
}

private struct MapCluster: Identifiable {
    let id: String
    let items: [VaultItem]
    let center: CLLocationCoordinate2D
}

// Jarak klaster dalam meter: hanya foto yang berjarak maksimal sejauh
// ini satu sama lain yang dikelompokkan menjadi satu klaster.
private let mapClusterRadiusMeters = 100.0
// Jumlah anotasi terbanyak yang dirender sekaligus. Batas ini jauh di
// atas jumlah lokasi yang biasa terlihat, dan hanya menjaga peta tetap
// responsif bila ribuan klaster terlihat sekaligus.
private let mapMaxAnnotations = 1000

struct FullMapView: View {
    @EnvironmentObject var store: Store
    let allItems: [VaultItem]
    let focusItem: VaultItem
    let onSelect: (VaultItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cameraPosition: MapCameraPosition
    @State private var visibleRegion: MKCoordinateRegion
    @State private var showPhotos = true
    @State private var satellite = false
    @State private var stripItems: [VaultItem]?
    @State private var locatedItems: [LocatedItem] = []
    @State private var clusters: [MapCluster] = []
    @State private var clusterGeneration = 0

    init(allItems: [VaultItem], focusItem: VaultItem, onSelect: @escaping (VaultItem) -> Void) {
        self.allItems = allItems
        self.focusItem = focusItem
        self.onSelect = onSelect
        let center = Self.coordinate(for: focusItem)
            ?? Self.firstCoordinate(in: allItems)
            ?? CLLocationCoordinate2D(latitude: -6.2088, longitude: 106.8456)
        let span = MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
        let region = MKCoordinateRegion(center: center, span: span)
        _cameraPosition = State(initialValue: .region(region))
        _visibleRegion = State(initialValue: region)
    }

    private static func coordinate(for item: VaultItem) -> CLLocationCoordinate2D? {
        guard let lat = item.metadata?.latitude,
              let lon = item.metadata?.longitude,
              lat >= -90, lat <= 90, lon >= -180, lon <= 180,
              !(lat == 0 && lon == 0) else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    private static func firstCoordinate(in items: [VaultItem]) -> CLLocationCoordinate2D? {
        for item in items {
            if let coordinate = coordinate(for: item) { return coordinate }
        }
        return nil
    }

    var body: some View {
        MapReader { proxy in
            mapContent(proxy)
        }
        .overlay { PrivacyCurtain() }
    }

    private func mapContent(_ proxy: MapProxy) -> some View {
        ZStack {
            Map(position: $cameraPosition) {
                if showPhotos {
                    ForEach(clusters) { cluster in
                        if cluster.items.count == 1, let item = cluster.items.first {
                            Annotation("", coordinate: cluster.center) {
                                Button {
                                    onSelect(item)
                                } label: {
                                    MapPinThumbnailView(item: item, highlighted: item.id == focusItem.id)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Buka \(item.fileName)")
                            }
                        } else {
                            Annotation("", coordinate: cluster.center) {
                                Button {
                                    openCluster(cluster)
                                } label: {
                                    MapClusterView(cluster: cluster)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(cluster.items.count) foto di area ini")
                            }
                        }
                    }
                }
            }
            .mapStyle(satellite ? .imagery : .standard)
            .onMapCameraChange(frequency: .onEnd) { context in
                visibleRegion = context.region
                scheduleClusterUpdate(proxy)
            }
            .ignoresSafeArea()

            VStack {
                topBar
                Spacer()
                bottomControls
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .background(Color.black)
        .task {
            // Daftar lokasi dihitung sekali saat peta dibuka, bukan di
            // setiap render. Item tanpa GPS tidak tampil dan tidak
            // membuat peta gagal.
            locatedItems = allItems.compactMap { item in
                guard let coordinate = Self.coordinate(for: item) else { return nil }
                return LocatedItem(item: item, coordinate: coordinate)
            }
            scheduleClusterUpdate(proxy)
        }
        .onChange(of: showPhotos) { _, _ in
            scheduleClusterUpdate(proxy)
        }
    }

    // Perhitungan klaster berjalan di luar main thread dan hanya
    // dihitung ulang setelah kamera berhenti bergerak. Generasi
    // memastikan hasil perhitungan lama yang terlambat tidak
    // menimpa hasil wilayah terbaru.
    private func scheduleClusterUpdate(_ proxy: MapProxy) {
        clusterGeneration += 1
        guard showPhotos else { clusters = []; return }
        let generation = clusterGeneration
        let region = visibleRegion
        let located = locatedItems
        let focus = focusItem
        Task { @MainActor in
            let computed = await Task.detached(priority: .userInitiated) {
                Self.clusters(for: located, in: region, focusItem: focus)
            }.value
            guard generation == clusterGeneration, showPhotos else { return }

            // Project only after the camera stops. Use actual screen positions
            // so a tilted or rotated map gets the same thumbnail clearance.
            var positions: [CGPoint] = []
            var pins: [MapCluster] = []
            var unprojected: [MapCluster] = []
            for pin in computed {
                if let point = proxy.convert(pin.center, to: .local) {
                    positions.append(point)
                    pins.append(pin)
                } else {
                    unprojected.append(pin)
                }
            }
            let groups = PinGrouping.groups(points: positions)
            let compact = groups.map { indices -> MapCluster in
                let anchor = pins[indices[0]]
                guard indices.count > 1 else { return anchor }
                return MapCluster(id: anchor.id, items: indices.flatMap { pins[$0].items },
                                  center: anchor.center)
            }
            clusters = Array((compact + unprojected).prefix(mapMaxAnnotations))
        }
    }

    // Hanya item di wilayah terlihat (ditambah margin kecil) yang
    // diklaster. Klaster dibentuk dari jarak geografis antar foto,
    // bukan dari ukuran sel layar.
    private static func clusters(
        for located: [LocatedItem],
        in region: MKCoordinateRegion,
        focusItem: VaultItem
    ) -> [MapCluster] {
        let marginLat = region.span.latitudeDelta * 0.65
        let marginLon = region.span.longitudeDelta * 0.65
        let minLat = region.center.latitude - marginLat
        let maxLat = region.center.latitude + marginLat
        let minLon = region.center.longitude - marginLon
        let maxLon = region.center.longitude + marginLon
        var visible = located.filter { entry in
            entry.item.id == focusItem.id
                || (entry.coordinate.latitude >= minLat
                    && entry.coordinate.latitude <= maxLat
                    && entry.coordinate.longitude >= minLon
                    && entry.coordinate.longitude <= maxLon)
        }
        // Foto fokus selalu didahulukan bila jumlah anotasi melebihi
        // batas, agar pin yang ditekan tidak hilang dari peta.
        visible.sort { left, right in
            if (left.item.id == focusItem.id) != (right.item.id == focusItem.id) {
                return left.item.id == focusItem.id
            }
            return left.item.createdAt > right.item.createdAt
        }

        // Zoom cukup dekat: 100 meter sudah cukup lebar di layar untuk
        // menampilkan pin satu per satu, jadi klaster dipecah.
        if region.span.latitudeDelta <= 0.004 {
            return visible.map { entry in
                MapCluster(id: entry.item.id.uuidString, items: [entry.item], center: entry.coordinate)
            }
        }

        // Union-find di atas grid sel 100 meter. Dua foto hanya
        // digabung bila jaraknya benar-benar maksimal 100 meter,
        // termasuk bila keduanya jatuh di sel grid yang bersebelahan.
        let referenceLat = region.center.latitude * .pi / 180
        let metersPerDegreeLon = max(111_320 * cos(referenceLat), 1)
        let cellLat = mapClusterRadiusMeters / 111_320
        let cellLon = mapClusterRadiusMeters / metersPerDegreeLon
        var parent = Array(visible.indices)
        func find(_ index: Int) -> Int {
            var root = index
            while parent[root] != root { root = parent[root] }
            var current = index
            while parent[current] != root {
                let next = parent[current]
                parent[current] = root
                current = next
            }
            return root
        }
        func union(_ a: Int, _ b: Int) {
            let rootA = find(a)
            let rootB = find(b)
            if rootA != rootB { parent[rootB] = rootA }
        }
        func metersBetween(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
            let dx = (a.longitude - b.longitude) * metersPerDegreeLon
            let dy = (a.latitude - b.latitude) * 111_320
            return (dx * dx + dy * dy).squareRoot()
        }
        var buckets: [String: [Int]] = [:]
        for (index, entry) in visible.enumerated() {
            let key = "\(Int(floor(entry.coordinate.latitude / cellLat)))/\(Int(floor(entry.coordinate.longitude / cellLon)))"
            buckets[key, default: []].append(index)
        }
        for (index, entry) in visible.enumerated() {
            let cellX = Int(floor(entry.coordinate.latitude / cellLat))
            let cellY = Int(floor(entry.coordinate.longitude / cellLon))
            for dx in -1...1 {
                for dy in -1...1 {
                    for other in buckets["\(cellX + dx)/\(cellY + dy)"] ?? [] {
                        guard other > index else { continue }
                        if metersBetween(entry.coordinate, visible[other].coordinate) <= mapClusterRadiusMeters {
                            union(index, other)
                        }
                    }
                }
            }
        }
        var grouped: [Int: [LocatedItem]] = [:]
        for index in visible.indices {
            grouped[find(index), default: []].append(visible[index])
        }
        var result = grouped.values.map { entries -> MapCluster in
            let sorted = entries.map { $0.item }.sorted { $0.createdAt > $1.createdAt }
            let count = Double(max(entries.count, 1))
            let center = CLLocationCoordinate2D(
                latitude: entries.map { $0.coordinate.latitude }.reduce(0, +) / count,
                longitude: entries.map { $0.coordinate.longitude }.reduce(0, +) / count)
            return MapCluster(id: sorted.map { $0.id.uuidString }.joined(separator: ","), items: sorted, center: center)
        }
        result.sort { $0.items.first?.createdAt ?? .distantPast > $1.items.first?.createdAt ?? .distantPast }
        return result
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .cloudVaultLiquidGlass(in: Circle())
            }
            .accessibilityLabel("Tutup peta")
            Spacer()
            VStack(spacing: 2) {
                Text("Foto di Sekitar")
                    .font(.subheadline.weight(.semibold))
                Text(showPhotos ? "\(locatedItems.count) foto dengan lokasi" : "Foto disembunyikan")
                    .font(.caption)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .cloudVaultLiquidGlass(in: Capsule())
            Spacer()
            Button {
                satellite.toggle()
            } label: {
                Text(satellite ? "Standar" : "Satelit")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .cloudVaultLiquidGlass(in: Capsule())
            }
            .accessibilityLabel(satellite ? "Ganti ke peta standar" : "Ganti ke peta satelit")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .environment(\.colorScheme, .dark)
    }

    private var bottomControls: some View {
        VStack(spacing: 10) {
            if locatedItems.isEmpty {
                Text("Tidak ada foto dengan lokasi.")
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .cloudVaultLiquidGlass(in: Capsule())
            }
            if let stripItems, showPhotos {
                clusterStrip(items: stripItems)
                    .transition(.opacity)
            }
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.26)) {
                    showPhotos.toggle()
                    if !showPhotos { stripItems = nil }
                }
            } label: {
                Label(showPhotos ? "Sembunyikan Foto di Sekitar" : "Tampilkan Foto di Sekitar",
                      systemImage: showPhotos ? "eye.slash.fill" : "eye.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .cloudVaultLiquidGlass(in: Capsule())
            }
            .accessibilityLabel(showPhotos ? "Sembunyikan Foto di Sekitar" : "Tampilkan Foto di Sekitar")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 20)
        .environment(\.colorScheme, .dark)
    }

    private func clusterStrip(items: [VaultItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(items.count) foto di area ini")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { stripItems = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.9))
                }
                .accessibilityLabel("Tutup strip foto")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(items) { item in
                        Button {
                            onSelect(item)
                        } label: {
                            MapPinThumbnailView(item: item, highlighted: false, size: 64)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Buka \(item.fileName)")
                    }
                }
            }
            .frame(height: 72)
        }
        .padding(12)
        .cloudVaultLiquidGlass(in: RoundedRectangle(cornerRadius: 22))
    }

    private func openCluster(_ cluster: MapCluster) {
        let spanValue = min(visibleRegion.span.latitudeDelta, max(visibleRegion.span.latitudeDelta / 4, 0.002))
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.34)) {
            stripItems = cluster.items
            cameraPosition = .region(MKCoordinateRegion(
                center: cluster.center,
                span: MKCoordinateSpan(latitudeDelta: spanValue, longitudeDelta: spanValue)))
        }
    }
}

// Cache kecil khusus pin peta. Thumbnail peta sengaja tidak ditulis ke
// cache thumbnail grid yang dipakai bersama, agar gambar 96 px tidak
// menggantikan thumbnail grid yang lebih besar.
enum MapPinThumbnailCache {
    static func clear() { cache.removeAllObjects() }
    private static let cache = NSCache<NSString, UIImage>()

    static func image(for itemId: UUID) -> UIImage? {
        cache.object(forKey: itemId.uuidString as NSString)
    }

    static func store(_ image: UIImage, for itemId: UUID) {
        cache.setObject(image, forKey: itemId.uuidString as NSString)
    }
}

private struct MapPinThumbnailView: View {
    let item: VaultItem
    let highlighted: Bool
    var size: CGFloat = 48
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.25)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipped()
            } else {
                Image(systemName: "photo.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(highlighted ? Color.accentColor : Color.white, lineWidth: highlighted ? 3 : 2)
        )
        .shadow(color: .black.opacity(0.35), radius: 4, x: 0, y: 2)
        // Placeholder tampil langsung; thumbnail kecil dimuat malas di
        // latar belakang, dan pemuatan dibatalkan bila pin keluar dari
        // layar sebelum selesai.
        .task(id: "\(item.id)-\(item.thumbnailName ?? "")") {
            image = nil
            if let cached = MapPinThumbnailCache.image(for: item.id) {
                image = cached
                return
            }
            guard let name = item.thumbnailName else { return }
            let url = LocalFiles.thumbsDir.appendingPathComponent(name)
            let loaded = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let data = try? Data(contentsOf: url),
                      let full = UIImage(data: data) else { return nil }
                let target = CGSize(width: 96, height: 96)
                let renderer = UIGraphicsImageRenderer(size: target)
                return renderer.image { _ in
                    let scale = max(target.width / full.size.width, target.height / full.size.height)
                    let scaled = CGSize(width: full.size.width * scale, height: full.size.height * scale)
                    let origin = CGPoint(x: (target.width - scaled.width) / 2, y: (target.height - scaled.height) / 2)
                    full.draw(in: CGRect(origin: origin, size: scaled))
                }
            }.value
            guard !Task.isCancelled, let loaded else { return }
            MapPinThumbnailCache.store(loaded, for: item.id)
            image = loaded
        }
    }
}

private struct MapClusterView: View {
    let cluster: MapCluster

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let first = cluster.items.first {
                MapPinThumbnailView(item: first, highlighted: false)
            }
            Text("\(cluster.items.count)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.8), in: Capsule())
                .overlay(Capsule().stroke(Color.white, lineWidth: 1))
                .offset(x: 6, y: 6)
        }
        .shadow(color: .black.opacity(0.35), radius: 4, x: 0, y: 2)
    }
}
