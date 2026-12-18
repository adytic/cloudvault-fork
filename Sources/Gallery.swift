import SwiftUI
import Photos
import PhotosUI
import AVKit
import UIKit
import MapKit
import CoreLocation

// Kaca cair untuk bar viewer. iOS 26 memakai glassEffect bawaan,
// iOS 17 sampai 25 memakai material tipis dengan gelap tembus pandang
// agar teks dan ikon tetap terbaca di foto terang maupun gelap.
extension View {
    @ViewBuilder
    func cloudVaultLiquidGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(
                .regular.interactive(),
                in: shape
            )
        } else {
            self.background(.thinMaterial, in: shape)
                .overlay(shape.stroke(.primary.opacity(0.13), lineWidth: 0.5).allowsHitTesting(false))
        }
    }
}

// MARK: - Thumbnail

struct ThumbnailView: View {
    @EnvironmentObject var store: Store
    @AppStorage("poster.automatic") private var automatic = true
    let item: VaultItem
    // fill untuk sel grid (di-crop persegi), fit untuk viewer.
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?

    init(item: VaultItem, contentMode: ContentMode = .fill) {
        self.item = item
        self.contentMode = contentMode
        // Ambil dari cache memori sejak render pertama agar tidak berkedip.
        _image = State(initialValue: ThumbnailImageCache.image(for: item.id))
    }

    var body: some View {
        // GeometryReader mengunci gambar ke ukuran yang diberikan pemanggil,
        // jadi ukuran intrinsik thumbnail tidak bisa menguasai layout grid.
        GeometryReader { geo in
            ZStack {
                Color.secondary.opacity(0.15)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else if item.kind == .file {
                    Image(systemName: "doc.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                } else if item.kind == .video {
                    Image(systemName: "video.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "photo")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .clipped()
        .task(id: "\(item.id)-\(item.thumbnailName ?? "")-\(item.downloadedName ?? "")-\(item.thumbnailFileId ?? "")-\(store.posterRevision)-\(store.networkRevision)-\(automatic)") {
            image = ThumbnailImageCache.image(for: item.id)
            if image == nil {
                let loaded = await store.posters.load(item, store: store)
                if !Task.isCancelled { image = loaded }
            }
        }
    }
}

// MARK: - Pemutar video kustom

// AVPlayerLayer tanpa chrome bawaan AVPlayerViewController. Kontrol
// bawaan itulah yang menumpuk dengan bar atas dan toolbar viewer,
// jadi video kini memakai layer polos dengan satu lapis kontrol
// kustom (transport di tengah dan scrubber di atas toolbar bawah).
final class PlayerLayerUIView: UIView {
    var player: AVPlayer? {
        didSet { playerLayer.player = player }
    }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.videoGravity = .resizeAspect
    }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.player = player
        view.backgroundColor = .black
        return view
    }
    func updateUIView(_ view: PlayerLayerUIView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

final class VideoPlaybackMonitor: ObservableObject {
    @Published var progress: Double = 0
    @Published var duration: Double = 0
    @Published var isPlaying = false
    var scrubbing = false
    private var timeObserver: Any?
    private weak var player: AVPlayer?

    @Published var buffering = false
    @Published var sample: VideoStream.Sample?
    @Published var ahead: Double = 0
    @Published var bufferGoal: Double = 0
    private var sampling: Task<Void, Never>?
    private var started = false
    private var requestedEarlyStart = false
    private var resuming = false

    // AVPlayer may stop periodic time callbacks during a stall. Sample its
    // ranges even while waiting, independently of bytes downloaded for prefetch.
    private func observeBuffer(_ stream: VideoStream, player: AVPlayer) {
        sampling = Task { @MainActor [weak self, weak player] in
            while !Task.isCancelled {
                let value = await stream.snapshot()
                guard let self, let player, self.player === player, !Task.isCancelled,
                      let item = player.currentItem else { return }
                if self.sample != value { self.sample = value }
                let now = player.currentTime().seconds
                let total = item.duration.seconds
                let ranges = item.loadedTimeRanges.map { range in
                    (range.timeRangeValue.start.seconds, range.timeRangeValue.end.seconds)
                }
                let seconds = TransferMetrics.buffered(at: now, duration: total, ranges: ranges)
                if total.isFinite, total > 0, self.duration != total { self.duration = total }
                let target = self.started ? TransferMetrics.cruisingSeconds : TransferMetrics.startupSeconds
                let goal = total.isFinite && now.isFinite ? max(0, min(target, total - now)) : 0
                // Bypass conservative startup estimates only once. Never override
                // a pause, a pending resume seek, or AVPlayer's stall recovery.
                if !self.started, !self.requestedEarlyStart, !self.scrubbing, !self.resuming,
                   TransferMetrics.canStart(waiting: player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
                                            ready: item.status == .readyToPlay && !item.isPlaybackBufferEmpty,
                                            ahead: seconds, remaining: total - now) {
                    self.requestedEarlyStart = true
                    player.playImmediately(atRate: 1)
                }
                if self.ahead != seconds { self.ahead = seconds }
                if self.bufferGoal != goal { self.bufferGoal = goal }
                try? await Task.sleep(nanoseconds: self.started ? 500_000_000 : 150_000_000)
            }
        }
    }

    @Published var failed = false
    private(set) var stream: VideoStream?
    private var status: NSKeyValueObservation?
    private var control: NSKeyValueObservation?
    private var failure: NSObjectProtocol?
    private var resumeKey: String?

    func attach(_ player: AVPlayer, stream: VideoStream? = nil, resumeID: UUID? = nil) {
        detach()
        self.player = player
        self.stream = stream
        started = false
        requestedEarlyStart = false
        resuming = false
        if let stream { observeBuffer(stream, player: player) }
        progress = 0
        duration = 0
        isPlaying = false
        buffering = false
        failed = false
        scrubbing = false
        resumeKey = resumeID.map { "resume.video." + $0.uuidString }
        control = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] observed, _ in
            DispatchQueue.main.async { [weak self, weak observed] in
                guard let self, let observed, self.player === observed else { return }
                self.buffering = observed.timeControlStatus == .waitingToPlayAtSpecifiedRate
                self.isPlaying = observed.timeControlStatus != .paused
                let running = observed.timeControlStatus == .playing
                self.stream?.setPlaying(running)
                if running, self.stream != nil, !self.started {
                    self.started = true
                    observed.currentItem?.preferredForwardBufferDuration = TransferMetrics.cruisingSeconds
                }
            }
        }
        status = player.currentItem?.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            let state = item.status
            DispatchQueue.main.async { [weak self] in
                guard let self, self.player?.currentItem === item else { return }
                if state == .failed { self.failed = self.stream != nil }
                if state == .readyToPlay, let key = self.resumeKey {
                    let start = UserDefaults.standard.double(forKey: key)
                    if start >= 5, start < item.duration.seconds - 5 {
                        self.resuming = true
                        self.player?.seek(to: CMTime(seconds: start, preferredTimescale: 600)) { [weak self] _ in
                            DispatchQueue.main.async {
                                guard let self, self.player?.currentItem === item else { return }
                                self.resuming = false
                            }
                        }
                    }
                }
            }
        }
        failure = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
            object: player.currentItem, queue: .main) { [weak self, weak player] _ in
                guard let self, let player, self.player === player else { return }
                self.failed = self.stream != nil
            }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self, weak player] time in
            guard let self, let player, self.player === player else { return }
            let total = player.currentItem?.duration.seconds ?? 0
            if total.isFinite, total > 0 {
                duration = total
                if !scrubbing {
                    progress = min(max(time.seconds / total, 0), 1)
                }
            }

        }
    }

    deinit { detach() }

    func savePosition() {
        guard let key = resumeKey, let player, let item = player.currentItem,
              item.status == .readyToPlay, item.duration.seconds.isFinite else { return }
        let now = player.currentTime().seconds
        guard now.isFinite, now > 0 else { return }
        if now >= 5, now < item.duration.seconds - 5 {
            UserDefaults.standard.set(now, forKey: key)
        } else { UserDefaults.standard.removeObject(forKey: key) }
    }

    func detach() {
        savePosition()
        resumeKey = nil
        status = nil
        control = nil
        if let failure { NotificationCenter.default.removeObserver(failure) }
        failure = nil
        sampling?.cancel()
        sampling = nil
        if sample != nil { sample = nil; ahead = 0; bufferGoal = 0 }
        stream?.close()
        stream = nil
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        player = nil
    }

    func togglePlay(_ player: AVPlayer) {
        if player.timeControlStatus != .paused {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    func skip(_ player: AVPlayer, by seconds: Double) {
        guard let item = player.currentItem else { return }
        let total = item.duration.seconds
        var target = player.currentTime().seconds + seconds
        target = max(target, 0)
        if total.isFinite { target = min(target, total) }
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    func seek(_ player: AVPlayer, progress: Double) {
        guard let item = player.currentItem,
              item.duration.seconds.isFinite, item.duration.seconds > 0 else { return }
        player.seek(to: CMTime(seconds: progress * item.duration.seconds,
                               preferredTimescale: 600))
    }
}

// MARK: - Gallery

private enum GalleryFilter: String, CaseIterable {
    case all = "Semua"
    case photo = "Foto"
    case video = "Video"
}

struct GalleryTab: View {
    let page: VaultTab
    @Binding var tab: VaultTab
    @State private var destination: PhotoGroup?

    var body: some View {
        NavigationStack {
            GalleryView(page: page, tab: $tab, destination: $destination, album: nil)
                .navigationDestination(item: $destination) { group in
                    GalleryView(page: page, tab: $tab, destination: $destination, album: group)
                }
        }
    }
}

private struct GalleryView: View {
    @EnvironmentObject var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(MediaLoadingStyle.key) private var loadingStyle = MediaLoadingStyle.compact
    let page: VaultTab
    @Binding var tab: VaultTab
    @Binding var destination: PhotoGroup?
    let album: PhotoGroup?
    private var collections: Bool { page == .collections && album == nil }
    @Namespace private var zoomSpace
    @State private var zoomFromGrid = false
    @State private var pendingPhoto: UUID?
    @State private var window = GalleryWindow.start
    @State private var dates = GalleryDates()
    @State private var loadedQuery: String?
    @State private var showSettings = false
    @State private var searchPresented = false
    @State private var searchText = ""
    @State private var filter: GalleryFilter = .all
    @State private var selectedId: UUID?
    @State private var showStack = false
    @State private var stackItems: [VaultItem] = []
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var confirmTrash = false
    @State private var showTrash = false
    @State private var mapFocus: VaultItem?
    @State private var galleryItems: [VaultItem] = []
    @State private var filtered: [VaultItem] = []
    @State private var tiles: [GalleryEntry] = []
    @State private var blocks: [Block] = []

    private struct Block: Identifiable {
        let id: UUID
        let entries: [GalleryEntry]
        let layout: PackedGrid
    }

    private var title: String {
        if selecting { return "\(selected.count) dipilih" }
        if collections { return "Koleksi" }
        return album?.title ?? (page == .search ? "Cari" : "Perpustakaan")
    }

    private var queryID: String {
        if collections { return "collections/\(store.galleryRevision)" }
        return "\(selecting)/\(store.galleryRevision)/\(store.gridColumns)/\(store.gridLayoutMosaic)/\(store.burstStackingEnabled)/\(filter.rawValue)/\(album?.id ?? "")/\(searchText)"
    }

    // Transfer progress updates redraw the header, but never rebuild the full grid.
    private func reload() async {
        let request = queryID
        let onlyCollections = collections
        let indexDates = page == .library
        if !galleryItems.isEmpty {
            try? await Task.sleep(for: .milliseconds(searchText.isEmpty ? 45 : 150))
        }
        guard !Task.isCancelled else { return }
        let source = store.items
        let group = album
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = filter
        let stack = store.burstStackingEnabled && !selecting
        let mosaic = store.gridLayoutMosaic
        let columns = store.gridColumns
        let worker = Task.detached(priority: .userInitiated) { () -> ([VaultItem], [VaultItem], [GalleryEntry], [Block], GalleryDates) in
            let photos = source.filter { $0.isGalleryOrigin && $0.deletedAt == nil }
                .sorted { $0.createdAt > $1.createdAt }
            if onlyCollections || Task.isCancelled { return (photos, [], [], [], GalleryDates()) }
            let members = group.map { Set($0.items.map(\.id)) }
            var result = photos.filter { item in
                if let members, !members.contains(item.id) { return false }
                if group?.id == "favorites" && item.isStarred != true { return false }
                if kind == .photo && item.kind != .photo { return false }
                if kind == .video && item.kind != .video { return false }
                if query.isEmpty { return true }
                let fields = [item.fileName, item.metadata?.deviceName ?? "", item.metadata?.placeName ?? "",
                              item.metadata?.formatName ?? "", item.category]
                return fields.contains { $0.localizedCaseInsensitiveContains(query) }
            }
            if group?.id == "recent" { result.sort { $0.addedAt > $1.addedAt } }
            let list = Self.entries(for: result, stacking: stack)
            var packed: [Block] = []
            var timeline = GalleryDates()
            var rowOffset = 0
            if mosaic {
                let size = columns * 16
                for start in stride(from: 0, to: list.count, by: size) {
                    if Task.isCancelled { break }
                    let part = Array(list[start..<min(list.count, start + size)])
                    let layout = PackedGrid(columns: columns, spans: Self.heroSpans(for: part))
                    if indexDates {
                        for (entry, cell) in zip(part, layout.cells) {
                            timeline.record(entry.representative.createdAt, row: rowOffset + cell.y, height: cell.height)
                        }
                        rowOffset += layout.rows
                    }
                    packed.append(Block(id: part[0].id, entries: part, layout: layout))
                }
            }
            if indexDates && !mosaic {
                for (index, entry) in list.enumerated() {
                    timeline.record(entry.representative.createdAt, row: index / columns)
                }
            }
            return (photos, result, list, packed, timeline)
        }
        let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        guard !Task.isCancelled else { return }
        guard request == queryID else { return }
        loadedQuery = request
        dates = result.4
        galleryItems = result.0
        filtered = result.1
        tiles = result.2
        blocks = result.3
        if selecting { selected.formIntersection(filtered.map(\.id)) }
    }

    private static let dateFormatter: DateIntervalFormatter = {
        let formatter = DateIntervalFormatter()
        formatter.locale = Locale(identifier: "id_ID")
        formatter.dateTemplate = "dMMMy"
        return formatter
    }()

    private var subtitle: String {
        if page == .library, let visible = dates.span(in: window) {
            return Self.dateFormatter.string(from: visible.lowerBound, to: visible.upperBound)
        }
        let count = collections ? galleryItems.count : filtered.count
        return "\(count.formatted(.number.locale(Locale(identifier: "id_ID")))) Item"
    }

    @ViewBuilder private var filterMenu: some View {
        Picker("Filter", selection: $filter) {
            ForEach(GalleryFilter.allCases, id: \.self) { option in
                Text(option.rawValue).tag(option)
            }
        }
        Menu("Tata letak") {
            Picker("Tata letak", selection: Binding(get: { store.gridLayoutMosaic },
                                                  set: { store.setGridLayoutMosaic($0) })) {
                Text("Kotak").tag(false)
                Text("Mosaik").tag(true)
            }
            Picker("Kolom", selection: Binding(get: { store.gridColumns },
                                               set: { store.setGridColumns($0) })) {
                ForEach(2...6, id: \.self) { n in Text("\(n) kolom").tag(n) }
            }
            Picker("Jarak", selection: Binding(get: { store.gridSpacing },
                                              set: { store.setGridSpacing($0) })) {
                ForEach([1, 2, 4], id: \.self) { n in Text("\(n) pt").tag(CGFloat(n)) }
            }
        }
    }

    @ViewBuilder private var menuOptions: some View {
        if !collections { filterMenu }
        Section("CloudVault") {
            Button("File", systemImage: "folder") { tab = .files }
            Button("Transfer", systemImage: "arrow.up.arrow.down.circle") { tab = .transfers }
            Button("Pengaturan", systemImage: "gearshape") { showSettings = true }
            Button("Baru Dihapus", systemImage: "trash") { showTrash = true }
        }
    }

    private func toggleSelection() {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
            selecting.toggle()
            selected.removeAll()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.largeTitle.bold()).lineLimit(1).minimumScaleFactor(0.55)
                    .accessibilityAddTraits(.isHeader)
                    .contentTransition(.numericText())
                if store.hasActiveTransfers {
                    Button { tab = .transfers } label: {
                        Label("Transfer aktif", systemImage: "icloud.and.arrow.up")
                            .font(.subheadline.bold()).lineLimit(1)
                    }
                } else {
                    Text(subtitle).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.78)
                        .foregroundStyle(.primary.opacity(0.90))
                        .contentTransition(.opacity)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: subtitle)
                }
            }
            .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !selecting {
                Menu { menuOptions } label: {
                    Image(systemName: collections ? "ellipsis" : "line.3.horizontal.decrease")
                        .font(.headline).frame(width: 44, height: 44)
                        .cloudVaultLiquidGlass(in: Circle())
                }
                .accessibilityLabel("Menu CloudVault")
                .transition(.opacity)
            }
            if collections {
                Button { showSettings = true } label: {
                    Image(systemName: "person.crop.circle.fill").font(.title)
                        .frame(width: 44, height: 44).cloudVaultLiquidGlass(in: Circle())
                }.accessibilityLabel("Pengaturan")
            } else {
                Button(action: toggleSelection) {
                    Text(selecting ? "Batal" : "Pilih")
                        .font(.subheadline.weight(.medium)).lineLimit(1)
                        .padding(.horizontal, 16).frame(height: 44)
                        .cloudVaultLiquidGlass(in: Capsule())
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 6)
    }

    private var selectionBar: some View {
        HStack {
            Button {
                let eligible = filtered.lazy.filter { $0.status == .done }.map(\.id)
                selected = selected.isEmpty ? Set(eligible) : []
            } label: {
                Text(selected.isEmpty ? "Pilih Semua" : "Kosongkan").font(.subheadline.bold())
            }
            Spacer()
            Text("\(selected.count) dipilih").font(.subheadline).monospacedDigit()
                .contentTransition(.numericText())
            Spacer()
            Button(role: .destructive) { confirmTrash = true } label: {
                Image(systemName: "trash").font(.title3).foregroundStyle(.red).frame(width: 44, height: 44)
            }.disabled(selected.isEmpty).opacity(selected.isEmpty ? 0.35 : 1)
                .accessibilityLabel("Pindahkan ke Baru Dihapus")
        }
        .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 4)
        .cloudVaultLiquidGlass(in: Capsule())
        .padding(.horizontal, 16).padding(.bottom, 6)
    }

    @ViewBuilder private var results: some View {
        if loadedQuery == nil && filtered.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filtered.isEmpty {
            emptyState
        } else {
            grid
        }
    }

    private var detailResults: some View {
        results
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(album == nil ? .large : .inline)
            .toolbar(.visible, for: .navigationBar)
            .navigationBarBackButtonHidden(selecting)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !selecting {
                        Menu { menuOptions } label: { Image(systemName: "line.3.horizontal.decrease") }
                            .accessibilityLabel("Menu CloudVault")
                    }
                    Button(selecting ? "Batal" : "Pilih", action: toggleSelection)
                }
            }
    }

    @ViewBuilder private var pageContent: some View {
        if page == .search {
            detailResults
                .searchable(text: $searchText, isPresented: $searchPresented,
                            prompt: "Nama, perangkat, atau tempat")
                .onAppear { if searchText.isEmpty && !selecting { searchPresented = true } }
        } else if album != nil {
            detailResults
        } else if collections {
            PhotoCollections(photos: galleryItems, open: { destination = $0 },
                             showMap: { mapFocus = $0 }, trash: { showTrash = true })
                .galleryTopBar { header }
                .toolbar(.hidden, for: .navigationBar)
        } else {
            results.galleryTopBar { header }
                .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func openPendingPhoto() {
        guard let pending = pendingPhoto else { return }
        pendingPhoto = nil
        zoomFromGrid = false
        selectedId = pending
    }

    var body: some View {
        pageContent
            .toolbar(selecting ? .hidden : .automatic, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting { selectionBar.transition(.opacity) }
            }
            .navigationDestination(isPresented: $showSettings) { SettingsView() }
            .sensoryFeedback(.selection, trigger: selected.count) { _, _ in selecting }
            .task(id: queryID + (tab == page ? "/active" : "/away")) {
                guard tab == page, loadedQuery != queryID else { return }
                await reload()
            }
            .sheet(isPresented: $showTrash) { RecentlyDeletedView() }
            .fullScreenCover(item: $mapFocus, onDismiss: openPendingPhoto) { focus in
                FullMapView(allItems: galleryItems, focusItem: focus) { item in
                    pendingPhoto = item.id
                    mapFocus = nil
                }
            }
            .confirmationDialog("Pindahkan \(selected.count) item ke Baru Dihapus?", isPresented: $confirmTrash, titleVisibility: .visible) {
                Button("Pindahkan", role: .destructive) {
                    do {
                        try store.setTrashed(selected, trash: true)
                        selecting = false
                        selected = []
                    } catch { store.statusMessage = safeErrorText(error) }
                }
                Button("Batal", role: .cancel) {}
            } message: { Text("Pulihkan selama 30 hari di Koleksi. Foto asli dan pesan Telegram tetap ada.") }
            .fullScreenCover(isPresented: Binding(
                get: { selectedId != nil },
                set: { if !$0 { selectedId = nil } }
            )) {
                if let selectedId {
                    ViewerView(items: collections ? galleryItems : filtered, initialId: selectedId) {
                        self.selectedId = nil
                    }
                    .photoZoom(selectedId, in: zoomSpace, enabled: zoomFromGrid && !reduceMotion)
                }
            }
            .sheet(isPresented: $showStack, onDismiss: openPendingPhoto) {
                NavigationStack {
                    ScrollView {
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: store.gridSpacing),
                                           count: 3),
                            spacing: store.gridSpacing
                        ) {
                            ForEach(stackItems) { item in
                                Button {
                                    pendingPhoto = item.id
                                    showStack = false
                                } label: {
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay { ThumbnailView(item: item) }
                                        .clipped()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                    .navigationTitle("Foto burst (\(stackItems.count))")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Selesai") { showStack = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text(galleryItems.isEmpty ? "Belum ada cadangan" : "Tidak ada hasil")
                .font(.headline)
            Text(galleryItems.isEmpty
                 ? "Aktifkan upload otomatis atau upload manual dari menu Transfer. Foto dan video yang terbackup akan tampil di sini."
                 : "Coba kata kunci atau filter lain.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var grid: some View {
        ScrollView {
            if store.gridLayoutMosaic {
                LazyVStack(spacing: store.gridSpacing) {
                    ForEach(blocks) { block in
                        MosaicLayout(columns: store.gridColumns, spacing: store.gridSpacing, packed: block.layout) {
                            ForEach(block.entries) { entry in entryCell(entry, square: false) }
                        }
                    }
                }.padding(.bottom, 10)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: store.gridSpacing),
                                         count: store.gridColumns), spacing: store.gridSpacing) {
                    ForEach(tiles) { entry in entryCell(entry, square: true) }
                }.padding(.bottom, 10)
            }
        }
        .trackGalleryRows(columns: store.gridColumns, spacing: store.gridSpacing, window: $window)
        .scrollDismissesKeyboard(.immediately)
        .id(album?.id ?? "library")
        .gesture(
            MagnificationGesture()
                .onEnded { value in
                    if value > 1.25 {
                        store.setGridColumns(store.gridColumns - 1)
                    } else if value < 0.8 {
                        store.setGridColumns(store.gridColumns + 1)
                    }
                }
        )
    }

// MARK: - Entri grid dan tumpukan burst

    struct GalleryEntry: Identifiable {
        let id: UUID
        let items: [VaultItem]
        var representative: VaultItem { items[0] }
        var isStack: Bool { items.count > 1 }
    }

    nonisolated private static func entries(for items: [VaultItem], stacking: Bool) -> [GalleryEntry] {
        guard stacking else {
            return items.map { GalleryEntry(id: $0.id, items: [$0]) }
        }
        var result: [GalleryEntry] = []
        var pending: [VaultItem] = []
        func flush() {
            if !pending.isEmpty {
                result.append(GalleryEntry(id: pending[0].id, items: pending))
                pending = []
            }
        }
        for item in items {
            if item.kind != .photo {
                flush()
                result.append(GalleryEntry(id: item.id, items: [item]))
                continue
            }
            if let last = pending.last, Self.burstMatches(last, item) {
                pending.append(item)
            } else {
                flush()
                pending = [item]
            }
        }
        flush()
        return result
    }

    // Dua foto satu burst bila burstIdentifier sama, atau bila tidak ada
    // identifier, berurutan dengan selisih pengambilan paling lama 2 detik
    // dan koordinat GPS yang sama (dibulatkan ke 3 desimal, sekitar 100 m).
    // Item yang sudah terbackup tidak berubah: pengelompokan ini hanya
    // tampilan, tiap foto tetap item dan file Telegram terpisah.
    nonisolated private static func burstMatches(_ a: VaultItem, _ b: VaultItem) -> Bool {
        if let keyA = a.burstKey, let keyB = b.burstKey, !keyA.isEmpty {
            return keyA == keyB
        }
        if a.burstKey != nil || b.burstKey != nil { return false }
        guard abs(a.createdAt.timeIntervalSince(b.createdAt)) <= 2 else { return false }
        guard let metaA = a.metadata, let metaB = b.metadata,
              let latA = metaA.latitude, let lonA = metaA.longitude,
              let latB = metaB.latitude, let lonB = metaB.longitude else { return false }
        return (latA * 1000).rounded() == (latB * 1000).rounded()
            && (lonA * 1000).rounded() == (lonB * 1000).rounded()
    }

    // MARK: - Grid hero ala Google Photos

    // Satu hero per blok, dipilih dari komposisi bukan acak: hanya item
    // portrait (tinggi minimal 1,2x lebar) dengan dimensi dari metadata,
    // diutamakan video portrait, lalu foto portrait dengan rasio tertinggi.
    // Tangkapan layar dan tumpukan burst tidak pernah jadi hero, dan item
    // landscape tetap sel kecil 1x1. Hero 2 kolom x 2 baris, atau 2x3 bila
    // rasionya sangat tinggi (di atas 1,8) seperti video portrait di
    // referensi. Tiap blok dimuat saat mendekati layar.
    nonisolated private static func heroSpans(for list: [GalleryEntry]) -> [(colSpan: Int, rowSpan: Int)] {
        var spans = Array(repeating: (colSpan: 1, rowSpan: 1), count: list.count)
        guard list.count >= 6 else { return spans }
        var sinceHero = 5
        var index = 0
        while index < list.count {
            if sinceHero < 7 {
                sinceHero += 1
                index += 1
                continue
            }
            // Cari kandidat hero terbaik dalam 3 entri ke depan, agar hero
            // tidak harus jatuh di entri pertama setelah jeda bila ada
            // kandidat yang lebih menonjol tepat sesudahnya.
            var best: Int?
            var bestScore = 0.0
            for candidate in index..<min(index + 3, list.count) {
                // Hero di 3 entri terakhir akan meninggalkan lubang di
                // ekor grid, karena tidak ada cukup sel kecil untuk
                // mengisi sisi hero. Lewati kandidat seperti itu.
                guard list.count - candidate >= 4 else { continue }
                let score = heroScore(for: list[candidate])
                if score > bestScore {
                    bestScore = score
                    best = candidate
                }
            }
            guard let heroIndex = best else {
                sinceHero += 1
                index += 1
                continue
            }
            let item = list[heroIndex].representative
            if let w = item.metadata?.pixelWidth,
               let h = item.metadata?.pixelHeight, w > 0, h > 0,
               Double(h) > Double(w) * 1.8 {
                spans[heroIndex] = (colSpan: 2, rowSpan: 3)
            } else {
                spans[heroIndex] = (colSpan: 2, rowSpan: 2)
            }
            sinceHero = 0
            index = heroIndex + 1
        }
        return spans
    }

    nonisolated private static func heroScore(for entry: GalleryEntry) -> Double {
        // Tumpukan burst membuka sheet isi, jadi tidak dijadikan hero.
        guard !entry.isStack else { return 0 }
        let item = entry.representative
        guard item.kind == .photo || item.kind == .video else { return 0 }
        guard let w = item.metadata?.pixelWidth,
              let h = item.metadata?.pixelHeight, w > 0, h > 0 else { return 0 }
        let ratio = Double(h) / Double(w)
        guard ratio >= 1.2 else { return 0 }
        // Tangkapan layar bukan foto komposisi, jangan ditonjolkan.
        if item.metadata?.assetTraits?.contains("Tangkapan layar") == true { return 0 }
        var score = ratio
        if item.kind == .video { score += 1.0 }
        return score
    }

    private struct MosaicLayout: Layout {
        let columns: Int
        let spacing: CGFloat
        let packed: PackedGrid

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let width = proposal.width ?? 0
            let step = (width + spacing) / CGFloat(columns)
            return CGSize(width: width, height: max(0, step * CGFloat(packed.rows) - spacing))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let step = (bounds.width + spacing) / CGFloat(columns)
            for (view, cell) in zip(subviews, packed.cells) {
                view.place(at: CGPoint(x: bounds.minX + CGFloat(cell.x) * step,
                                       y: bounds.minY + CGFloat(cell.y) * step),
                           proposal: ProposedViewSize(width: max(0, CGFloat(cell.width) * step - spacing),
                                                      height: max(0, CGFloat(cell.height) * step - spacing)))
            }
        }
    }

    private func entryCell(_ entry: GalleryEntry, square: Bool) -> some View {
        let item = entry.representative
        return Button {
            if selecting {
                guard item.status == .done else {
                    store.statusMessage = "Tunggu sampai unggahan selesai."
                    return
                }
                if !selected.insert(item.id).inserted { selected.remove(item.id) }
            } else if entry.isStack {
                stackItems = entry.items
                showStack = true
            } else {
                zoomFromGrid = true
                selectedId = item.id
            }
        } label: {
            cellContent(item, square: square, stackCount: entry.isStack ? entry.items.count : nil)
        }
        .buttonStyle(PhotoPressStyle())
        .photoSource(item.id, in: zoomSpace, enabled: !reduceMotion)
        .overlay {
            if selecting && selected.contains(item.id) {
                Color.blue.opacity(0.22).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if selecting && item.status == .done {
                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(.white, .blue).shadow(radius: 2).padding(4)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: selected.contains(item.id))
        .accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
        .accessibilityLabel(entry.isStack
            ? "Tumpukan burst, \(entry.items.count) foto, \(item.fileName)"
            : "\(item.fileName), \(item.kind.label), \(item.status.label)")
    }

    @ViewBuilder
    private func cellContent(_ item: VaultItem, square: Bool, stackCount: Int?) -> some View {
        // Sel persegi persis selebar kolom, full-bleed ala Apple Photos.
        // Color.clear menentukan ukuran, thumbnail dan badge hanya overlay.
        // Varian mosaik mengisi ukuran yang diberikan Layout, bukan persegi.
        Group {
            if square {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay {
            ThumbnailView(item: item)
        }
        .overlay(alignment: .bottomLeading) {
            if item.isLivePhoto {
                Image(systemName: "livephoto")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.9), radius: 2)
                    .padding(5)
                    .accessibilityLabel("Live Photo")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !selecting && item.kind == .video {
                Group {
                    if let duration = item.duration ?? item.metadata?.durationSeconds {
                        Text(formatDuration(duration)).monospacedDigit()
                    } else {
                        Image(systemName: "video.fill")
                    }
                }
                .font(.caption2.bold()).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.7)
                .shadow(color: .black, radius: 2, y: 1)
                .padding(5)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.48)],
                                           startPoint: .top, endPoint: .bottom))
            }
        }
        .overlay(alignment: .topTrailing) {
            if let stackCount {
                HStack(spacing: 3) {
                    Image(systemName: "square.stack.fill")
                    Text("\(stackCount)")
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.55), in: Capsule())
                .padding(5)
                .accessibilityLabel("Tumpukan \(stackCount) foto")
            } else {
                statusIcon(item.status)
                    .padding(5)
            }
        }
        .overlay(alignment: .topLeading) {
            if let transfer = activeTransfer(for: item), transfer.direction == .download, loadingStyle == .compact {
                MediaLoadingRing(item: item, label: transfer.phase.label, fraction: transfer.fraction, diameter: 20)
                    .padding(4).allowsHitTesting(false)
            } else if let transfer = activeTransfer(for: item) {
                HStack(spacing: 3) {
                    Image(systemName: transfer.phase.systemImage)
                    Text(transfer.phase == .downloadingFromICloud
                         ? "iCloud \(transfer.percentText)"
                         : transfer.percentText)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    transfer.phase == .downloadingFromICloud
                        ? Color.cyan.opacity(0.85)
                        : Color.black.opacity(0.55),
                    in: Capsule())
                .padding(5)
                .accessibilityLabel(
                    "\(transfer.phase.label) \(transfer.percentText)")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: min(4, store.gridSpacing + 1), style: .continuous))
        .contentShape(Rectangle())
    }

    private func activeTransfer(for item: VaultItem) -> TransferState? {
        if let upload = store.transferState(for: item, direction: .upload),
           upload.phase.isActive {
            return upload
        }
        if let download = store.transferState(for: item, direction: .download),
           download.phase.isActive {
            return download
        }
        return nil
    }

    @ViewBuilder
    private func statusIcon(_ status: ItemStatus) -> some View {
        switch status {
        case .done:
            // Sudah terbackup tampil bersih, tanpa centang hijau.
            EmptyView()
        case .waiting, .uploading:
            Image(systemName: "clock.fill")
                .foregroundStyle(.white, .orange)
                .font(.caption)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.white, .red)
                .font(.caption)
        case .skipped:
            Image(systemName: "nosign")
                .foregroundStyle(.white, .orange)
                .font(.caption)
        case .paused:
            Image(systemName: "pause.circle.fill")
                .foregroundStyle(.white, .yellow)
                .font(.caption)
        case .cancelled:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.white, .gray)
                .font(.caption)
        }
    }
}

// MARK: - Viewer

struct ViewerView: View {
    @EnvironmentObject var store: Store
    let items: [VaultItem]
    let onClose: () -> Void
    @State private var currentId: UUID
    @State private var controlsVisible = true
    @State private var overrideItems: [VaultItem]?
    @State private var showFullMap = false
    @State private var fullMapFocusId: UUID?

    init(items: [VaultItem], initialId: UUID, onClose: @escaping () -> Void) {
        self.items = items
        self.onClose = onClose
        _currentId = State(initialValue: initialId)
    }

    private var displayItems: [VaultItem] {
        overrideItems ?? items
    }

    private var currentItem: VaultItem? {
        store.item(id: currentId) ?? displayItems.first { $0.id == currentId }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $currentId) {
                ForEach(displayItems) { item in
                    ViewerPage(item: item, items: displayItems,
                               currentId: $currentId, onClose: onClose,
                               onDeleted: onClose,
                               controlsVisible: $controlsVisible) { focus in
                        fullMapFocusId = focus.id
                        showFullMap = true
                    }
                    .tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
        .task(id: currentId) {
            // Metadata non-esensial ditunda sampai halaman berhenti:
            // geser cepat membatalkan task ini, jadi reverse geocode
            // dan ekstraksi metadata berat tidak jalan tiap ganti halaman.
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            if let currentItem {
                await store.ensureMetadata(for: currentItem)
            }
        }
        .overlay { PrivacyCurtain() }
        .fullScreenCover(isPresented: $showFullMap) {
            if let focusId = fullMapFocusId,
               let focus = store.item(id: focusId) ?? displayItems.first(where: { $0.id == focusId }) {
                FullMapView(allItems: store.items.filter { $0.deletedAt == nil }, focusItem: focus) { selected in
                    showFullMap = false
                    if displayItems.contains(selected) {
                        currentId = selected.id
                    } else {
                        overrideItems = [selected]
                        currentId = selected.id
                    }
                }
            }
        }
    }
}

struct ViewerPage: View {
    @EnvironmentObject var store: Store
    let item: VaultItem
    let items: [VaultItem]
    @Binding var currentId: UUID
    let onClose: () -> Void
    let onDeleted: () -> Void
    @Binding var controlsVisible: Bool
    let onOpenFullMap: (VaultItem) -> Void
    @State private var showStillOnly = false

    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var scale: CGFloat = 1
    @State private var isBusy = false
    // Kemajuan unduhan iCloud saat memuat aset lokal, nil bila tidak
    // ada unduhan iCloud yang dilaporkan sistem.
    @State private var stillProgress: Double?
    @State private var motionProgress: Double?
    @State private var requestingStill = false
    @State private var requestingMotion = false
    @State private var showDownloadDetails = false
    private var iCloudProgress: Double? { motionProgress ?? stillProgress }
    @State private var message: String?
    @State private var showDeleteConfirm = false
    @State private var showInfo = false
    @State private var infoHeight: PresentationDetent = .large
    @State private var shareURLs: [URL] = []
    @State private var livePhoto: PHLivePhoto?
    @State private var livePlayTrigger = 0
    @State private var mediaSource: PhotoRecovery.Source?
    @State private var photoIssue: String?
    @State private var motionURL: URL?
    @State private var requestedPhotoIDs: [PHImageRequestID] = []
    @State private var photoGeneration = UUID()
    @AppStorage("gallery.autoPhotos") private var autoPhotos = true
    @AppStorage("stream.enabled") private var streaming = true
    @AppStorage(MediaLoadingStyle.key) private var loadingStyle = MediaLoadingStyle.compact
    @AppStorage("stream.showBuffer") private var bufferPreference: Bool?
    private var showBuffer: Bool { bufferPreference ?? (loadingStyle == .legacy) }
    @AppStorage("stream.prefetch") private var prefetch = 2
    @AppStorage("stream.cache") private var cacheMB = 250
    @AppStorage("stream.resume") private var resume = true
    @State private var streamError = false
    @State private var visiblePage = false
    @StateObject private var videoMonitor = VideoPlaybackMonitor()
    @State private var isScrubbingVideo = false

    private var liveItem: VaultItem {
        store.item(id: item.id) ?? item
    }

    private var downloadState: TransferState? {
        store.transferState(for: liveItem, direction: .download)
    }

    private var isDownloading: Bool {
        downloadState?.phase.isActive == true
            || downloadState?.phase == .waiting
    }

    var body: some View {
        ZStack {
            mediaArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        controlsVisible.toggle()
                    }
                }
            if controlsVisible {
                VStack(spacing: 0) {
                    topBar
                        .padding(.top, 8)
                        .padding(.horizontal, 16)
                    secondaryRow
                        .padding(.top, 10)
                        .padding(.horizontal, 16)
                    Spacer()
                    photoStatus.padding(.horizontal, 18).padding(.bottom, 10)
                    if let player {
                        if videoMonitor.stream != nil {
                            if showBuffer {
                                bufferStatus.padding(.bottom, 6)
                            } else if loadingStyle == .legacy && videoMonitor.buffering {
                                ProgressView().controlSize(.small).tint(.white).padding(.bottom, 6)
                            }
                            Button {
                                stopStream()
                                Task { await playVideo() }
                            } label: {
                                Label("Unduh penuh (\(formatBytes(liveItem.fileSize)))", systemImage: "arrow.down.circle")
                                    .font(.subheadline).padding(8).background(.thinMaterial, in: Capsule())
                            }
                        }
                        videoScrubberRow(player: player)
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                            .padding(.bottom, 10)
                    }
                    bottomToolbar
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)
                }
            }
            if loadingStyle == .compact, currentId == item.id {
                compactLoading
            }
            // Transport tengah melayang di tengah layar, di atas media,
            // agar tidak menumpuk toolbar bawah atau scrubber.
            if controlsVisible, let player {
                videoCenterTransport(player: player)
            }
        }
        .task(id: currentId == item.id ? liveItem.status.rawValue : "offscreen") {
            guard currentId == item.id else { return }
            if liveItem.kind == .photo { store.viewingPhoto(item.id, active: true) }
            await loadInitial()
        }
        .onChange(of: currentId) { _, id in
            if id != item.id { leavePage() }
        }
        .onChange(of: isDownloading) { _, active in
            if !active { showDownloadDetails = false }
        }
        .onAppear { visiblePage = true }
        .onDisappear { visiblePage = false; leavePage() }
        .onChange(of: videoMonitor.failed) { _, failed in
            if failed, currentId == item.id, videoMonitor.stream != nil {
                stopStream()
                streamError = true
            }
        }
        .confirmationDialog("Streaming gagal. Coba lagi atau unduh video lengkap.",
                            isPresented: $streamError, titleVisibility: .visible) {
            Button("Coba lagi") { startStream() }
            Button("Unduh dan putar (\(formatBytes(liveItem.fileSize)))") { Task { await playVideo() } }
            Button("Batal", role: .cancel) {}
        }
        .alert("Info", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
        .confirmationDialog("Hapus item ini?",
                            isPresented: $showDeleteConfirm,
                            titleVisibility: .visible) {
            Button(liveItem.status == .done ? "Pindahkan ke Baru Dihapus" : "Batalkan dan hapus unggahan", role: .destructive) {
                Task { await deleteItem() }
            }
            Button("Batal", role: .cancel) {}
        } message: {
            Text(liveItem.status == .done ? "Pulihkan selama 30 hari di Koleksi. Foto asli dan pesan Telegram tetap ada." : "Pembatalan unggahan belum selesai tidak dapat dipulihkan.")
        }
        .sheet(isPresented: $showInfo) { infoSheet }
        .sheet(isPresented: Binding(
            get: { !shareURLs.isEmpty },
            set: { if !$0 { shareURLs = [] } }
        )) {
            if !shareURLs.isEmpty {
                ActivityView(items: shareURLs)
            }
        }
    }

    @ViewBuilder
    private var mediaArea: some View {
        if liveItem.kind == .video {
            if let player {
                PlayerLayerView(player: player)
                    .overlay {
                        if loadingStyle == .legacy, videoMonitor.buffering, videoMonitor.stream == nil {
                            ProgressView("Memuat video…").tint(.white).foregroundStyle(.white)
                                .offset(y: -100).allowsHitTesting(false)
                        }
                    }
            } else if loadingStyle == .compact && (isDownloading || isBusy) {
                ThumbnailView(item: liveItem, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 16) {
                    ThumbnailView(item: liveItem, contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 420)
                    if liveItem.isLegacyOversize {
                        Label("Video lama ini \(formatBytes(liveItem.fileSize)) tersimpan sebagai satu dokumen dan melebihi batas unduh Bot API 20 MB. Buka channel Telegram untuk memutarnya.",
                              systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    } else {
                        if streaming, ["mov", "mp4", "m4v"].contains((liveItem.fileName as NSString).pathExtension.lowercased()) {
                            Button(action: startStream) {
                                Label("Putar streaming", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isBusy || isDownloading || liveItem.status != .done)
                        }
                        Button {
                            Task { await playVideo() }
                        } label: {
                            Label(isDownloading ? "Mengunduh video" : "Unduh dan putar",
                                  systemImage: "play.circle.fill")
                                .font(.headline)
                        }
                        .disabled(isBusy || isDownloading || liveItem.status != .done)
                        if liveItem.status != .done {
                            Text("Video belum selesai terupload.")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    if loadingStyle == .legacy || downloadState?.phase == .failed {
                        transferProgressView
                        iCloudProgressView
                    }
                }
                .padding()
            }
        } else if liveItem.kind == .photo {
            if liveItem.isLivePhoto, let player {
                PlayerLayerView(player: player)
            } else if liveItem.isLivePhoto, let livePhoto, !showStillOnly {
                LivePhotoPlayerView(livePhoto: livePhoto,
                                    playTrigger: livePlayTrigger)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in scale = min(4, max(1, value)) }
                            .onEnded { _ in if scale < 1.05 { scale = 1 } }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation { scale = scale > 1 ? 1 : 2.5 }
                    }
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                        guard liveItem.isLivePhoto, !showStillOnly else { return }
                        Task { await playLivePhoto() }
                    })
            } else {
                ThumbnailView(item: liveItem, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "doc.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.white.opacity(0.85))
                Text(liveItem.fileName)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                if liveItem.isLegacyOversize {
                    Text("File lama ini \(formatBytes(liveItem.fileSize)) tersimpan sebagai satu dokumen dan melebihi batas unduh Bot API 20 MB. Buka channel Telegram untuk mengambilnya.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                }
            }
            .padding()
        }
    }

    private var fittedMediaSize: CGSize {
        if let size = player?.currentItem?.presentationSize, size.width > 0, size.height > 0 { return size }
        if let image { return image.size }
        if let width = liveItem.metadata?.pixelWidth, let height = liveItem.metadata?.pixelHeight,
           width > 0, height > 0 { return CGSize(width: width, height: height) }
        return ThumbnailImageCache.image(for: item.id)?.size ?? .zero
    }

    private var loadingClearance: CGFloat {
        guard controlsVisible else { return 0 }
        if player == nil { return 66 }
        if videoMonitor.stream == nil { return 116 }
        return showBuffer ? 208 : 160
    }

    @ViewBuilder
    private var compactLoading: some View {
        if isDownloading, let state = downloadState {
            MediaCorner(mediaSize: fittedMediaSize, reservedBottom: loadingClearance) {
                Button {
                    showDownloadDetails = true
                } label: {
                    MediaLoadingRing(item: liveItem, label: state.phase.label, fraction: state.fraction)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(state.phase.label))
                .accessibilityValue(Text(state.percentText))
                .accessibilityHint("Tampilkan progres dan tombol batal unduh")
                .accessibilityIdentifier("media.loading.download")
                .popover(isPresented: $showDownloadDetails) {
                    transferProgressView
                        .padding(16)
                        .frame(width: 264)
                        .background(.black.opacity(0.92))
                        .presentationCompactAdaptation(.popover)
                }
            }
        } else if player != nil && videoMonitor.buffering {
            if videoMonitor.stream == nil || !controlsVisible || !showBuffer {
                let goal = videoMonitor.bufferGoal
                MediaCorner(mediaSize: fittedMediaSize, reservedBottom: loadingClearance) {
                    MediaLoadingRing(item: liveItem, label: "Memuat video",
                                     fraction: goal > 0 ? videoMonitor.ahead / goal : nil)
                        .accessibilityIdentifier("media.loading.buffer")
                }
                .allowsHitTesting(false)
            }
        } else if isBusy || requestingStill || requestingMotion {
            MediaCorner(mediaSize: fittedMediaSize, reservedBottom: loadingClearance) {
                MediaLoadingRing(item: liveItem,
                                 label: iCloudProgress != nil ? "Mengunduh dari iCloud" : "Menyiapkan media",
                                 fraction: iCloudProgress)
                    .accessibilityIdentifier("media.loading.prepare")
            }
            .allowsHitTesting(false)
        }
    }


    @ViewBuilder
    private var iCloudProgressView: some View {
        if let iCloudProgress {
            VStack(spacing: 6) {
                Label("Mengunduh dari iCloud, \(Int(iCloudProgress * 100))%",
                      systemImage: "icloud.and.arrow.down.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.cyan)
                ProgressView(value: min(max(iCloudProgress, 0), 1))
                    .tint(.cyan)
                    .frame(maxWidth: 280)
            }
            .accessibilityLabel(
                "Mengunduh dari iCloud, \(Int(iCloudProgress * 100)) persen")
        }
    }

    @ViewBuilder
    private var transferProgressView: some View {
        if let state = downloadState, state.phase.isActive || state.phase == .waiting {
            VStack(spacing: 6) {
                Label("\(state.phase.label), \(state.percentText)",
                      systemImage: state.phase.systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                ProgressView(value: min(max(state.fraction, 0), 1))
                    .tint(.blue)
                    .frame(maxWidth: 280)
                if let metrics = state.metricsLine {
                    Text(metrics)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .monospacedDigit()
                }
                Button {
                    store.cancelDownload(liveItem)
                } label: {
                    Label("Batal unduh", systemImage: "xmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }
        } else if let state = downloadState, state.phase == .failed {
            VStack(spacing: 6) {
                Label(state.errorMessage ?? "Unduhan gagal.",
                      systemImage: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                Button {
                    store.retryDownload(liveItem)
                } label: {
                    Label("Coba unduh lagi", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
            }
        }
    }

    // MARK: - Kontrol viewer gaya Apple Photos

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: onClose) {
                circleIcon("chevron.left")
            }
            .accessibilityLabel("Kembali")
            headerPill
            Menu {
                if videoMonitor.stream != nil {
                    Button("Hentikan dan hapus buffer streaming", systemImage: "stop.circle") {
                        stopStream()
                    }
                }
                if liveItem.kind == .photo, liveItem.status == .done,
                   !store.isFullyDownloaded(liveItem) {
                    Button {
                        Task { await downloadOriginal() }
                    } label: {
                        Label("Unduh asli", systemImage: "arrow.down.circle")
                    }
                }
                Button {
                    Task { await saveToGallery() }
                } label: {
                    Label("Simpan", systemImage: "square.and.arrow.down")
                }
                Button {
                    Task { await share() }
                } label: {
                    Label("Bagikan", systemImage: "square.and.arrow.up")
                }
                Button {
                    store.toggleStar(liveItem)
                } label: {
                    Label((liveItem.isStarred ?? false) ? "Hapus bintang" : "Beri bintang",
                          systemImage: (liveItem.isStarred ?? false) ? "heart.slash" : "heart")
                }
                Button { showInfo = true } label: {
                    Label("Info", systemImage: "info.circle")
                }
                if let meta = liveItem.metadata,
                   meta.latitude != nil, meta.longitude != nil {
                    Button {
                        onOpenFullMap(liveItem)
                    } label: {
                        Label("Tampilkan di Peta", systemImage: "map")
                    }
                }
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Label("Hapus", systemImage: "trash")
                }
            } label: {
                circleIcon("ellipsis")
            }
            .accessibilityLabel("Menu aksi")
            .disabled(isBusy)
        }
    }

    private var headerPill: some View {
        VStack(spacing: 1) {
            if let place = liveItem.metadata?.shortPlaceName, !place.isEmpty {
                Text(place)
                    .font(.headline.weight(.semibold))
                    .lineLimit(1)
                Text(relativeDateText(for: liveItem))
                    .font(.subheadline)
                    .lineLimit(1)
            } else {
                Text(relativeDateText(for: liveItem))
                    .font(.headline.weight(.semibold))
                    .lineLimit(1)
                Text(liveItem.fileName)
                    .font(.caption)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .cloudVaultLiquidGlass(in: Capsule())
        .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 2)
        .accessibilityLabel(headerAccessibilityText(for: liveItem))
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "id_ID")
        formatter.dateFormat = "HH.mm"
        return formatter
    }()

    private static let relativeDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "id_ID")
        formatter.dateFormat = "d MMM yyyy, HH.mm"
        return formatter
    }()

    private func relativeDateText(for item: VaultItem) -> String {
        let time = Self.timeFormatter.string(from: item.createdAt)
        let calendar = Calendar.current
        if calendar.isDateInToday(item.createdAt) {
            return "Hari ini \(time)"
        }
        if calendar.isDateInYesterday(item.createdAt) {
            return "Kemarin \(time)"
        }
        return Self.relativeDateFormatter.string(from: item.createdAt)
    }

    private func headerAccessibilityText(for item: VaultItem) -> String {
        if let place = item.metadata?.shortPlaceName, !place.isEmpty {
            return "\(place), \(relativeDateText(for: item))"
        }
        return "\(relativeDateText(for: item)), \(item.fileName)"
    }

    private var secondaryRow: some View {
        HStack {
            if liveItem.isLivePhoto {
                livePill
            }
            Spacer()
            if videoMonitor.stream != nil {
                Button {
                    bufferPreference = !showBuffer
                } label: {
                    Image(systemName: "waveform")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(showBuffer ? Color.cyan : Color.white)
                        .frame(width: 34, height: 34)
                        .cloudVaultLiquidGlass(in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(showBuffer ? "Sembunyikan info buffer" : "Tampilkan info buffer")
                .accessibilityIdentifier("stream.buffer.toggle")
            }
            sourceBadge
        }
    }

    private var livePill: some View {
        HStack(spacing: 6) {
            Button {
                showStillOnly = false
                Task { await playLivePhoto() }
            } label: {
                Label("LIVE", systemImage: "livephoto")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityLabel("Putar Live Photo")
            Divider().frame(height: 16)
            Menu {
                Button {
                    showStillOnly = false
                    Task { await playLivePhoto() }
                } label: {
                    Label("Putar Live Photo", systemImage: "livephoto.play")
                }
                if player != nil {
                    Button("Kembali ke foto", systemImage: "photo") { closeMotion() }
                } else if let motionURL {
                    Button("Putar video pasangan", systemImage: "film") { playMotion(motionURL) }
                }
                if liveItem.status == .done {
                    Button("Periksa cadangan Telegram (\(formatBytes(liveItem.fileSize)))", systemImage: "checkmark.shield") {
                        closeMotion()
                        Task { await restorePhoto(automatic: false, recheck: true) }
                    }
                }
                Button {
                    closeMotion()
                    showStillOnly.toggle()
                } label: {
                    Label(showStillOnly ? "Tampilkan Live Photo" : "Tampilkan foto still saja",
                          systemImage: showStillOnly ? "livephoto" : "photo")
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Opsi Live Photo")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .cloudVaultLiquidGlass(in: Capsule())
        .disabled(isBusy || isDownloading)
    }

    private var bottomToolbar: some View {
        HStack(spacing: 16) {
            Button {
                Task { await share() }
            } label: {
                circleIcon("square.and.arrow.up")
            }
            .accessibilityLabel("Bagikan")
            HStack(spacing: 28) {
                Button {
                    store.toggleStar(liveItem)
                } label: {
                    Image(systemName: (liveItem.isStarred ?? false) ? "heart.fill" : "heart")
                        .font(.title3)
                        .foregroundStyle((liveItem.isStarred ?? false) ? .red : .white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel((liveItem.isStarred ?? false) ? "Hapus bintang" : "Beri bintang")
                Button {
                    showInfo = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Info")
                Menu {
                    if let meta = liveItem.metadata,
                       meta.latitude != nil, meta.longitude != nil {
                        Button {
                            onOpenFullMap(liveItem)
                        } label: {
                            Label("Tampilkan di Peta", systemImage: "map")
                        }
                    }
                    if liveItem.kind == .photo, liveItem.status == .done,
                       !store.isFullyDownloaded(liveItem) {
                        Button {
                            Task { await downloadOriginal() }
                        } label: {
                            Label("Unduh asli", systemImage: "arrow.down.circle")
                        }
                    }
                    Button {
                        Task { await saveToGallery() }
                    } label: {
                        Label("Simpan", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Menu cepat")
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 2)
            .cloudVaultLiquidGlass(in: Capsule())
            Button {
                showDeleteConfirm = true
            } label: {
                circleIcon("trash")
            }
            .accessibilityLabel("Hapus")
        }
        .disabled(isBusy)
    }

    private func circleIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.headline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .cloudVaultLiquidGlass(in: Circle())
    }

// MARK: - Transport video kustom

    // Satu-satunya kontrol video yang tampil: tombol putar dan lompat
    // 10 detik di tengah, scrubber di atas toolbar bawah. Saat kontrol
    // disembunyikan (ketuk video), tidak ada kontrol yang menumpuk.
    private func videoCenterTransport(player: AVPlayer) -> some View {
        HStack(spacing: 40) {
            Button {
                videoMonitor.skip(player, by: -10)
            } label: {
                Image(systemName: "gobackward.10")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Color.black.opacity(0.45), in: Circle())
            }
            .accessibilityLabel("Mundur 10 detik")
            Button {
                videoMonitor.togglePlay(player)
            } label: {
                Image(systemName: videoMonitor.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background(Color.black.opacity(0.45), in: Circle())
            }
            .accessibilityLabel(videoMonitor.isPlaying ? "Jeda video" : "Putar video")
            Button {
                videoMonitor.skip(player, by: 10)
            } label: {
                Image(systemName: "goforward.10")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Color.black.opacity(0.45), in: Circle())
            }
            .accessibilityLabel("Maju 10 detik")
        }
        .shadow(color: .black.opacity(0.4), radius: 6, x: 0, y: 2)
    }

    private var bufferStatus: some View {
        let goal = videoMonitor.bufferGoal
        let ahead = videoMonitor.ahead
        return VStack(spacing: 3) {
            HStack(spacing: 6) {
                if videoMonitor.buffering {
                    ProgressView().controlSize(.mini).tint(.white)
                }
                Text("Buffer \(ahead, specifier: "%.1f") dtk")
                if let sample = videoMonitor.sample {
                    Text("· \(formatBytes(sample.bytesPerSecond))/dtk")
                    Text("· \(formatBytes(sample.cached))")
                        .accessibilityLabel("Cache \(formatBytes(sample.cached)) dari \(formatBytes(sample.total)), \(sample.completeParts) dari \(sample.parts) bagian lengkap")
                }
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            .shadow(color: .black.opacity(0.85), radius: 2, y: 1)
            if goal > 0 {
                ProgressView(value: min(ahead, goal), total: goal)
                    .progressViewStyle(.linear).tint(.cyan)
                    .accessibilityLabel("Progres buffer")
            }
        }
        .font(.caption2.weight(.medium)).monospacedDigit().foregroundStyle(.white)
        .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: 240)
        .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("stream.buffer.status")
        .allowsHitTesting(false)
    }

    private func videoScrubberRow(player: AVPlayer) -> some View {
        HStack(spacing: 10) {
            Text(Self.formatClock(videoMonitor.progress * videoMonitor.duration))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white)
                .frame(minWidth: 38, alignment: .trailing)
            Slider(
                value: Binding(
                    get: { videoMonitor.progress },
                    set: { videoMonitor.progress = $0 }
                ),
                in: 0...1,
                onEditingChanged: { editing in
                    isScrubbingVideo = editing
                    videoMonitor.scrubbing = editing
                    if !editing {
                        videoMonitor.seek(player, progress: videoMonitor.progress)
                    }
                }
            )
            .tint(.white)
            .accessibilityLabel("Posisi video")
            Text("-\(Self.formatClock(max(videoMonitor.duration - videoMonitor.progress * videoMonitor.duration, 0)))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white)
                .frame(minWidth: 44, alignment: .leading)
        }
        .shadow(color: .black.opacity(0.5), radius: 4, x: 0, y: 1)
    }

    private static func formatClock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    private func actionButton(_ title: String, icon: String, destructive: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                Text(title).font(.caption2)
            }
            .foregroundStyle(destructive ? .red : .white)
        }
    }

    private var infoSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    dateCard
                    deviceCard
                    if let meta = liveItem.metadata,
                       let lat = meta.latitude, let lon = meta.longitude,
                       CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: lat, longitude: lon)) {
                        mapCard(latitude: lat, longitude: lon, placeName: meta.placeName)
                    }
                    backupCard
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Selesai") { showInfo = false }
                }
            }
            .task { await store.ensureMetadata(for: liveItem) }
        }
        .overlay { PrivacyCurtain() }
        .presentationDetents([.medium, .large], selection: $infoHeight)
        .presentationDragIndicator(.visible)
    }

    private var idLocale: Locale { Locale(identifier: "id_ID") }

    private var dateCard: some View {
        HStack(spacing: 14) {
            ThumbnailView(item: liveItem)
                .frame(width: 72, height: 82)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(liveItem.fileName)
                    .font(.headline).lineLimit(2).truncationMode(.middle)
                    .textSelection(.enabled)
                let date = liveItem.metadata?.captureDate ?? liveItem.createdAt
                Text(date.formatted(.dateTime.weekday(.abbreviated).day().month(.wide).year().hour().minute().locale(idLocale)))
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    if liveItem.isLivePhoto {
                        Label("LIVE", systemImage: "livephoto")
                    }
                    if let traits = liveItem.metadata?.assetTraits {
                        Text(traits.filter { $0.lowercased() != "live photo" }.joined(separator: " · "))
                    }
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var deviceCard: some View {
        let meta = liveItem.metadata
        let ext = (liveItem.fileName as NSString).pathExtension.uppercased()
        let format = meta?.formatName ?? ext
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: liveItem.kind == .video ? "video.fill" : "camera.fill")
                    .foregroundStyle(.blue)
                Text(meta?.deviceName ?? liveItem.kind.label)
                    .font(.headline)
                Spacer(minLength: 0)
                if let flash = meta?.flashFired {
                    Image(systemName: flash ? "bolt.fill" : "bolt.slash")
                        .font(.caption).accessibilityLabel(flash ? "Lampu kilat aktif" : "Lampu kilat mati")
                }
                if !format.isEmpty {
                    Text(format).font(.caption.bold())
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(.quaternary, in: Capsule())
                }
            }
            if let lens = meta?.lensModel, !lens.isEmpty {
                Text(lens).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Divider()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], alignment: .leading, spacing: 15) {
                if let w = meta?.pixelWidth, let h = meta?.pixelHeight, w > 0, h > 0 {
                    metric("Resolusi", "\(w) × \(h)")
                }
                if let mp = meta?.megapixels, liveItem.kind == .photo {
                    metric("Megapiksel", mp < 0.01 ? "< 0,01 MP" : "\(trimNumber(mp, digits: mp < 1 ? 2 : 1)) MP")
                }
                if liveItem.fileSize > 0 { metric("Ukuran total", formatBytes(liveItem.fileSize)) }
                if let iso = meta?.iso { metric("ISO", "\(iso)") }
                if let f = meta?.aperture { metric("Bukaan", "ƒ/\(trimNumber(f, digits: 2))") }
                if let meta, let shutter = shutterText(meta) { metric("Rana", shutter) }
                if let mm = meta?.focalLengthMM { metric("Fokus lensa", "\(trimNumber(mm, digits: 2)) mm") }
                if let mm = meta?.focalLength35MM { metric("Ekuiv. 35 mm", "\(trimNumber(mm)) mm") }
                if let ev = meta?.exposureBiasEV { metric("Kompensasi", "\(trimNumber(ev, digits: 2)) EV") }
                if let fps = meta?.frameRate { metric("Laju bingkai", "\(trimNumber(fps, digits: 2)) fps") }
                if let codec = meta?.codecName { metric("Kodek", codec) }
                if let duration = liveItem.duration ?? meta?.durationSeconds, duration.isFinite, duration >= 0 {
                    metric("Durasi", formatDuration(duration))
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }


    private func shutterText(_ meta: MediaMetadata) -> String? {
        guard let seconds = meta.shutterSeconds, seconds > 0 else { return nil }
        if seconds > 0.5 {
            return "\(trimNumber(seconds)) dtk"
        }
        return "1/\(trimNumber((1 / seconds).rounded())) dtk"
    }

    private func trimNumber(_ value: Double, digits: Int = 1) -> String {
        let formatter = NumberFormatter()
        formatter.locale = idLocale
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = digits
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private func mapCard(latitude: Double, longitude: Double, placeName: String?) -> some View {
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return Button {
            // Sheet info ditutup dulu agar peta layar penuh tampil
            // dari viewer, bukan menumpuk di atas sheet.
            showInfo = false
            Task {
                try? await Task.sleep(nanoseconds: 350_000_000)
                onOpenFullMap(liveItem)
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Map(initialPosition: .region(MKCoordinateRegion(
                    center: coordinate,
                    span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
                ))) {
                    Marker("Lokasi", coordinate: coordinate).annotationTitles(.hidden)
                }
                .frame(height: 148)
                .allowsHitTesting(false)
                if let placeName {
                    Text(placeName)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal)
                        .padding(.top, 12)
                }
                HStack {
                    Label("Buka peta", systemImage: "map")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Buka peta layar penuh")
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var backupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Telegram", systemImage: "paperplane.fill").font(.headline)
                Spacer()
                if liveItem.status == .done {
                    Label("Dicadangkan", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green).font(.subheadline.weight(.medium))
                } else { Text(liveItem.status.label).foregroundStyle(.secondary) }
            }
            if let pair = liveItem.livePhoto {
                Divider()
                LabeledContent("Foto utama", value: formatBytes(liveItem.primaryFileSize))
                LabeledContent("Video pasangan", value: formatBytes(pair.fileSize))
            }
            DisclosureGroup("Detail cadangan") {
                VStack(spacing: 10) {
                    LabeledContent("Ditambahkan", value: liveItem.addedAt.formatted(.dateTime.day().month().year().hour().minute().locale(idLocale)))
                    LabeledContent("Sumber", value: liveItem.source == "auto" ? "Otomatis" : liveItem.source == "file" ? "File" : "Manual")
                    LabeledContent("Jenis", value: liveItem.isLivePhoto ? "Live Photo" : liveItem.kind.label)
                    if liveItem.partCount > 0 {
                        LabeledContent("Bagian di Telegram", value: "\(liveItem.partCount)")
                    }
                    if let error = liveItem.errorMessage { Text(error).foregroundStyle(.red) }
                    if liveItem.likelyTooOldToDelete {
                        Text("Bot mungkin tidak bisa menghapus pesan Telegram yang berusia lebih dari 48 jam.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 10)
            }
        }
        .font(.subheadline).padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private func stopPhotoRequests() {
        photoGeneration = UUID()
        for id in requestedPhotoIDs { PHImageManager.default().cancelImageRequest(id) }
        requestedPhotoIDs.removeAll()
        stillProgress = nil
        motionProgress = nil
        requestingStill = false
        requestingMotion = false
    }

    private func leavePage() {
        showDownloadDetails = false
        stopStream()
        if item.kind == .photo {
            stopPhotoRequests()
            store.viewingPhoto(item.id, active: false)
            closeMotion()
            livePhoto = nil
            motionURL = nil
            image = nil
            photoIssue = nil
            mediaSource = nil
            livePlayTrigger = 0
        }
    }

    // Decode gambar di luar main thread agar tampil pertama kali
    // tidak menahan gestur geser.
    private static func decodedImage(at url: URL) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            guard let raw = UIImage(contentsOfFile: url.path) else { return nil }
            return raw.preparingForDisplay() ?? raw
        }.value
    }

    private func loadInitial() async {
        if player != nil { return }
        if liveItem.kind == .video {
            if let url = store.downloadedURL(for: liveItem) {
                mediaSource = .cache
                let newPlayer = AVPlayer(url: url)
                player = newPlayer
                videoMonitor.attach(newPlayer, resumeID: resume ? item.id : nil)
            }
            return
        }
        guard liveItem.kind == .photo else { return }
        stopPhotoRequests()
        let generation = photoGeneration
        if liveItem.status == .done {
            livePhoto = nil
            if !store.isFullyDownloaded(liveItem) {
                try? await Task.sleep(nanoseconds: 320_000_000)
                guard currentId == item.id, !Task.isCancelled, generation == photoGeneration else { return }
            }
            await restorePhoto(automatic: true)
            return
        }
        mediaSource = .device
        if let localId = liveItem.localIdentifier,
           let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localId], options: nil).firstObject {
            if liveItem.isLivePhoto {
                requestingMotion = true
                let liveOptions = PHLivePhotoRequestOptions()
                liveOptions.isNetworkAccessAllowed = true
                liveOptions.deliveryMode = .highQualityFormat
                liveOptions.progressHandler = { fraction, _, _, _ in
                    Task { @MainActor in
                        guard generation == photoGeneration, currentId == item.id else { return }
                        if requestingMotion, fraction > 0, fraction < 1 {
                            mediaSource = .cloud
                            motionProgress = fraction
                        }
                    }
                }
                let liveID = PHImageManager.default().requestLivePhoto(
                    for: asset,
                    targetSize: CGSize(width: 1800, height: 1800),
                    contentMode: .aspectFit,
                    options: liveOptions
                ) { result, _ in
                    Task { @MainActor in
                        guard generation == photoGeneration, currentId == item.id else { return }
                        requestingMotion = false
                        motionProgress = nil
                        if let result { livePhoto = result }
                    }
                }
                requestedPhotoIDs.append(liveID)
            }
            requestingStill = true
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            // Kemajuan unduhan iCloud ditampilkan eksplisit, bukan
            // spinner kosong. Aset lokal tidak memicu handler ini.
            options.progressHandler = { fraction, _, _, _ in
                Task { @MainActor in
                    guard generation == photoGeneration, currentId == item.id else { return }
                    if requestingStill, fraction > 0, fraction < 1 {
                        mediaSource = .cloud
                        stillProgress = fraction
                    }
                }
            }
            let stillID = PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 1800, height: 1800),
                contentMode: .aspectFit,
                options: options
            ) { result, _ in
                Task { @MainActor in
                    guard generation == photoGeneration, currentId == item.id else { return }
                    requestingStill = false
                    stillProgress = nil
                    if let result {
                        image = result
                    }
                }
            }
            requestedPhotoIDs.append(stillID)
        } else if let name = liveItem.thumbnailName {
            image = await Self.decodedImage(
                at: LocalFiles.thumbsDir.appendingPathComponent(name))
        }
    }

    private func downloadOriginal() async {
        await restorePhoto(automatic: false)
    }

    private static func makeLivePhoto(still: URL, paired: URL,
                                      placeholder: UIImage?) async -> PHLivePhoto? {
        await withCheckedContinuation { continuation in
            var resumed = false
            PHLivePhoto.request(
                withResourceFileURLs: [still, paired],
                placeholderImage: placeholder,
                targetSize: CGSize(width: 1800, height: 1800),
                contentMode: .aspectFit
            ) { result, info in
                let cancelled = info[PHLivePhotoInfoCancelledKey] as? Bool == true
                let failed = info[PHLivePhotoInfoErrorKey] != nil
                guard PhotoRecovery.isFinal(degraded: info[PHLivePhotoInfoIsDegradedKey] as? Bool == true,
                                            cancelled: cancelled, failed: failed) else { return }
                DispatchQueue.main.async {
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(returning: cancelled || failed ? nil : result)
                }
            }
        }
    }

    @ViewBuilder
    private var photoStatus: some View {
        if liveItem.kind == .photo, player == nil {
            if isDownloading && loadingStyle == .legacy {
                transferProgressView
                    .padding(12).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
            } else if let photoIssue {
                VStack(spacing: 8) {
                    Text(photoIssue).font(.footnote).multilineTextAlignment(.center).lineLimit(4)
                    Button("Muat dari Telegram") {
                        Task { await restorePhoto(automatic: false, recheck: store.isFullyDownloaded(liveItem)) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy)
                }
                .foregroundStyle(.white).padding(12)
                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 16))
            } else if loadingStyle == .legacy && isBusy {
                ProgressView().tint(.white).padding(12).background(.black.opacity(0.6), in: Circle())
            } else if loadingStyle == .legacy && iCloudProgress != nil {
                iCloudProgressView.padding(12).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
            } else if !isBusy, !isDownloading, motionURL != nil, livePhoto == nil, !showStillOnly {
                Button {
                    Task { await playLivePhoto() }
                } label: {
                    Label("Putar video pasangan", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(12).background(.black.opacity(0.65), in: Capsule())
                }
            }
        }
    }

    private var sourceBadge: some View {
        let source = videoMonitor.stream != nil ? PhotoRecovery.Source.telegram : mediaSource
        return Group {
            if let source {
                let icon = source == .telegram ? "paperplane.fill" :
                    source == .cloud ? "icloud.fill" : "internaldrive.fill"
                Label(source.rawValue, systemImage: icon)
                    .font(.caption.weight(.medium)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .cloudVaultLiquidGlass(in: Capsule())
                    .accessibilityLabel(source.rawValue)
                    .accessibilityIdentifier("media.source")
            }
        }
    }

    private func restorePhoto(automatic: Bool, recheck: Bool = false, play: Bool = false) async {
        guard currentId == item.id, !isBusy, liveItem.status == .done else { return }
        let snapshot = liveItem
        let source = PhotoRecovery.source(backedUp: true, cached: !recheck && store.isFullyDownloaded(snapshot))
        mediaSource = source
        if automatic, source == .telegram,
           !autoPhotos || snapshot.fileSize <= 0 || snapshot.fileSize > PhotoRecovery.maximumAutomaticSize {
            photoIssue = "Unduh foto asli dari Telegram (\(formatBytes(snapshot.fileSize))) untuk membukanya."
            return
        }
        isBusy = true
        photoIssue = nil
        defer { isBusy = false }
        do {
            let still = try await store.download(snapshot, preview: automatic, recheck: recheck)
            guard currentId == item.id, !Task.isCancelled else { return }
            let paired = store.pairedDownloadedURL(for: liveItem)
            if source == .cache {
                let intact = await Task.detached(priority: .utility) {
                    func valid(_ url: URL, size: Int64, hash: String?) -> Bool {
                        guard let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                              bytes > 0, size == 0 || Int64(bytes) == size else { return false }
                        return hash == nil || sha256Hex(ofFileAt: url) == hash
                    }
                    guard valid(still, size: snapshot.primaryFileSize, hash: snapshot.sha256) else { return false }
                    if let live = snapshot.livePhoto {
                        guard let paired else { return false }
                        return valid(paired, size: live.fileSize, hash: live.sha256)
                    }
                    return true
                }.value
                guard intact else { throw VaultError.message("Cache tidak utuh. Muat ulang dari Telegram.") }
            }
            guard let decoded = await Self.decodedImage(at: still) else {
                throw VaultError.message("Foto utama tidak dapat dibaca.")
            }
            guard currentId == item.id, !Task.isCancelled else { return }
            image = decoded
            if snapshot.isLivePhoto {
                guard let paired else { throw VaultError.message("Video pasangan tidak tersedia.") }
                let asset = AVURLAsset(url: paired)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                guard !tracks.isEmpty, try await asset.load(.isPlayable) else {
                    throw VaultError.message("Video pasangan tidak dapat diputar.")
                }
                let result = await Self.makeLivePhoto(still: still, paired: paired, placeholder: decoded)
                guard currentId == item.id, !Task.isCancelled else { return }
                motionURL = paired
                livePhoto = result
                if play {
                    showStillOnly = false
                    if result != nil { livePlayTrigger += 1 }
                    else { playMotion(paired) }
                }
                if recheck {
                    let check = snapshot.sha256 != nil && snapshot.livePhoto?.sha256 != nil
                        ? "SHA-256 kedua file cocok." : "Indeks lama tidak menyertakan kedua hash."
                    let outcome = result == nil
                        ? "iOS tidak dapat menyatukannya. Video pasangan bisa diputar terpisah."
                        : "Live Photo berhasil dibentuk kembali."
                    message = "Foto dan video berhasil diunduh dari Telegram. \(check) \(outcome)"
                }
            }
        } catch {
            guard currentId == item.id, !Task.isCancelled else { return }
            photoIssue = error is CancellationError ? "Unduhan dibatalkan." : safeErrorText(error)
        }
    }

    private func playMotion(_ url: URL) {
        showStillOnly = false
        let movie = AVPlayer(url: url)
        player = movie
        videoMonitor.attach(movie)
        movie.play()
        controlsVisible = true
    }

    private func closeMotion() {
        guard liveItem.isLivePhoto, let player else { return }
        player.pause()
        videoMonitor.detach()
        self.player = nil
    }

    private func playLivePhoto() async {
        guard !isBusy, currentId == item.id else { return }
        closeMotion()
        showStillOnly = false
        if livePhoto != nil { livePlayTrigger += 1 }
        else if let motionURL, FileManager.default.fileExists(atPath: motionURL.path) {
            playMotion(motionURL)
        } else if liveItem.status == .done {
            await restorePhoto(automatic: false, recheck: photoIssue != nil, play: true)
        } else {
            message = "Live Photo belum tersedia. Tunggu hingga pemuatan atau pencadangan selesai."
        }
    }

    private func stopStream() {
        player?.pause()
        if videoMonitor.stream != nil {
            videoMonitor.detach()
            player = nil
        } else { videoMonitor.savePosition() }
    }

    private func startStream() {
        guard currentId == item.id, player == nil else { return }
        do {
            let source = try store.videoSource(liveItem, prefetch: prefetch, cacheMB: cacheMB)
            let media = AVPlayerItem(asset: source.asset)
            media.preferredForwardBufferDuration = 1.25
            let newPlayer = AVPlayer(playerItem: media)
            videoMonitor.attach(newPlayer, stream: source, resumeID: resume ? item.id : nil)
            player = newPlayer
            controlsVisible = true
            newPlayer.play()
        } catch is VideoStreamError {
            streamError = true
        } catch { message = safeErrorText(error) }
    }

    private func playVideo() async {
        isBusy = true
        defer { isBusy = false }
        do {
            let url = try await store.download(liveItem)
            guard visiblePage, currentId == item.id else { return }
            mediaSource = .telegram
            let newPlayer = AVPlayer(url: url)
            player = newPlayer
            videoMonitor.attach(newPlayer, resumeID: resume ? item.id : nil)
            newPlayer.play()
        } catch {
            if !(error is CancellationError) {
                message = safeErrorText(error)
            }
        }
    }

    private func saveToGallery() async {
        isBusy = true
        defer { isBusy = false }
        do {
            let url = try await store.download(liveItem)
            if liveItem.isLivePhoto,
               let paired = store.pairedDownloadedURL(for: liveItem) {
                do {
                    // Simpan utuh: kedua resource dalam satu aset.
                    try await PHPhotoLibrary.shared().performChanges {
                        let request = PHAssetCreationRequest.forAsset()
                        request.addResource(with: .photo, fileURL: url,
                                            options: nil)
                        request.addResource(with: .pairedVideo,
                                            fileURL: paired, options: nil)
                    }
                    message = "Live Photo tersimpan ke galeri perangkat."
                    return
                } catch {
                    // Jatuh ke simpan foto still di bawah, dengan pesan jujur.
                }
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
                message = "Live Photo utuh gagal disimpan, foto stillnya tersimpan ke galeri perangkat."
                return
            }
            try await PHPhotoLibrary.shared().performChanges {
                if liveItem.kind == .video {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                } else {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
            }
            message = "Tersimpan ke galeri perangkat."
        } catch {
            if !(error is CancellationError) {
                message = safeErrorText(error)
            }
        }
    }

    private func share() async {
        isBusy = true
        defer { isBusy = false }
        if store.isFullyDownloaded(liveItem),
           let url = store.downloadedURL(for: liveItem) {
            shareURLs = [url]
            if let paired = store.pairedDownloadedURL(for: liveItem) {
                shareURLs.append(paired)
            }
            return
        }
        do {
            let url = try await store.download(liveItem)
            shareURLs = [url]
            if let paired = store.pairedDownloadedURL(for: liveItem) {
                shareURLs.append(paired)
            }
        } catch {
            guard !(error is CancellationError) else { return }
            if let name = liveItem.thumbnailName {
                shareURLs = [LocalFiles.thumbsDir.appendingPathComponent(name)]
                message = "File asli tidak bisa diunduh, yang dibagikan adalah thumbnail."
            } else {
                message = safeErrorText(error)
            }
        }
    }

    private func deleteItem() async {
        isBusy = true
        defer { isBusy = false }
        do {
            if liveItem.status == .done {
                try store.setTrashed([liveItem.id], trash: true)
                onDeleted()
                return
            }
            let leftChannelMessages = try await store.delete(liveItem)
            if leftChannelMessages {
                // Pesan ditampilkan di alert tingkat app, karena viewer
                // ditutup oleh onDeleted() di bawah.
                store.statusMessage = "Dihapus dari app. Beberapa pesan di channel tidak bisa dihapus bot karena sudah lebih dari 48 jam."
            }
            onDeleted()
        } catch {
            message = "Gagal menghapus: \(safeErrorText(error))"
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// PHLivePhotoView dengan pemicu putar eksplisit. Tahan pada tampilan
// juga memutar lewat gesture bawaan PHLivePhotoView.
struct LivePhotoPlayerView: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    let playTrigger: Int

    final class Coordinator {
        var lastTrigger = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.livePhoto = livePhoto
        return view
    }

    func updateUIView(_ view: PHLivePhotoView, context: Context) {
        if view.livePhoto !== livePhoto {
            view.livePhoto = livePhoto
        }
        if playTrigger != context.coordinator.lastTrigger {
            context.coordinator.lastTrigger = playTrigger
            view.startPlayback(with: .full)
        }
    }
}
