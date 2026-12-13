import SwiftUI

struct PhotoGroup: Identifiable, Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    let id: String
    let title: String
    let icon: String
    let items: [VaultItem]
}

struct PhotoCollections: View {
    @EnvironmentObject private var store: Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let photos: [VaultItem]
    let open: (PhotoGroup) -> Void
    let showMap: (VaultItem) -> Void
    let trash: () -> Void
    @State private var collapsed: Set<String> = []
    @State private var memories: [PhotoGroup] = []
    @State private var pins: [PhotoGroup] = []
    @State private var albums: [PhotoGroup] = []

    private func rebuild() {
        let days = Dictionary(grouping: photos) { Calendar.current.startOfDay(for: $0.createdAt) }
        memories = days.keys.sorted(by: >).prefix(12).map { day in
            let group = days[day] ?? []
            let place = group.compactMap { $0.metadata?.placeName }.first { !$0.isEmpty }
            let title = place ?? day.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "id_ID")))
            return PhotoGroup(id: "day-\(day.timeIntervalSince1970)", title: title, icon: "photo.stack", items: group)
        }
        pins = [
            PhotoGroup(id: "favorites", title: "Favorit", icon: "heart.fill", items: photos.filter { $0.isStarred == true }),
            PhotoGroup(id: "recent", title: "Baru Disimpan", icon: "clock.fill", items: Array(photos.sorted { $0.addedAt > $1.addedAt }.prefix(100))),
            PhotoGroup(id: "map", title: "Peta", icon: "map.fill", items: photos.filter { $0.metadata?.latitude != nil && $0.metadata?.longitude != nil })
        ]
        albums = [
            PhotoGroup(id: "videos", title: "Video", icon: "video.fill", items: photos.filter { $0.kind == .video }),
            PhotoGroup(id: "live", title: "Live Photos", icon: "livephoto", items: photos.filter(\.isLivePhoto)),
            PhotoGroup(id: "screens", title: "Tangkapan Layar", icon: "iphone", items: photos.filter { $0.metadata?.assetTraits?.contains("Tangkapan layar") == true })
        ]
        let byFolder = Dictionary(grouping: photos, by: \.folderId)
        for folder in store.folders {
            if let members = byFolder[folder.id] {
                albums.append(PhotoGroup(id: folder.id.uuidString, title: folder.name, icon: "folder.fill", items: members))
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !memories.isEmpty { row("Memori", memories, hero: true) }
                row("Dipin", pins)
                row("Album", albums)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Utilitas").font(.title2.bold())
                    Button(action: trash) {
                        HStack {
                            Label("Baru Dihapus", systemImage: "trash").font(.headline)
                            Spacer()
                            Text("\(store.items.lazy.filter { $0.deletedAt != nil }.count)")
                            Image(systemName: "chevron.right")
                        }
                        .padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    }
                }.padding(.horizontal)
            }.padding(.vertical, 14)
        }
        .onAppear { rebuild() }
        .onChange(of: photos) { _, _ in rebuild() }
        .onChange(of: store.folders) { _, _ in rebuild() }
    }

    private func row(_ title: String, _ groups: [PhotoGroup], hero: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                    if !collapsed.insert(title).inserted { collapsed.remove(title) }
                }
            } label: {
                HStack {
                    Text(title).font(.title2.bold()).foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(collapsed.contains(title) ? -90 : 0))
                        .font(.caption.bold()).foregroundStyle(.blue)
                        .frame(width: 30, height: 30).background(.thinMaterial, in: Circle())
                }
            }.buttonStyle(.plain).padding(.horizontal)
            if !collapsed.contains(title) {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 9) {
                        ForEach(groups) { group in
                            Button {
                                if group.id == "map", let focus = group.items.first { showMap(focus) }
                                else { open(group) }
                            } label: {
                                card(group, hero: hero)
                            }
                            .buttonStyle(PhotoPressStyle())
                            .disabled(group.items.isEmpty)
                            .accessibilityLabel("\(group.title), \(group.items.count) item")
                        }
                    }.scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    private func card(_ group: PhotoGroup, hero: Bool) -> some View {
        Color(white: 0.18)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let item = group.items.first { ThumbnailView(item: item).id(item.id) }
                else { Image(systemName: group.icon).font(.largeTitle).foregroundStyle(.secondary) }
            }
            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom))
            .overlay(alignment: .topTrailing) {
                if !hero && !group.items.isEmpty {
                    Image(systemName: group.icon).shadow(radius: 3).padding(10)
                }
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.title).font(hero ? .title3.bold() : .subheadline.weight(.medium)).lineLimit(2)
                    if hero, let first = group.items.first {
                        Text(first.createdAt.formatted(.dateTime.day().month().year().locale(Locale(identifier: "id_ID"))))
                            .font(.caption.bold()).textCase(.uppercase)
                    }
                }.padding(hero ? 18 : 10)
            }
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: hero ? 32 : 16, style: .continuous))
            .containerRelativeFrame(.horizontal, count: hero ? 5 : 3, span: hero ? 3 : 1, spacing: 9)
    }
}

struct RecentlyDeletedView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID> = []
    @State private var confirm = false
    @State private var busy = false
    @State private var message: String?
    private var removed: [VaultItem] {
        store.items.filter { $0.deletedAt != nil }.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    var body: some View {
        NavigationStack {
            let list = removed
            List {
                Section {
                    ForEach(list) { item in
                        Button {
                            if !selected.insert(item.id).inserted { selected.remove(item.id) }
                        } label: {
                            HStack(spacing: 12) {
                                ThumbnailView(item: item).frame(width: 58, height: 58)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                VStack(alignment: .leading) {
                                    Text(item.fileName).lineLimit(1).truncationMode(.middle)
                                    if let date = item.deletedAt {
                                        Text("\(TrashPolicy.remaining(date)) hari lagi").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(.blue)
                            }
                        }.buttonStyle(.plain)
                    }
                } footer: {
                    Text("Setelah 30 hari, entri dan cache dibersihkan saat CloudVault dibuka. Pesan Telegram dan foto asli di perangkat tetap ada.")
                }
            }
            .overlay {
                if list.isEmpty { ContentUnavailableView("Tidak ada item", systemImage: "trash") }
            }
            .navigationTitle("Baru Dihapus")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Tutup") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selected.count == list.count ? "Batal" : "Pilih Semua") {
                        selected = selected.count == list.count ? [] : Set(list.map(\.id))
                    }.disabled(list.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button("Pulihkan (\(selected.count))") {
                        do { try store.setTrashed(selected, trash: false); selected = [] }
                        catch { message = safeErrorText(error) }
                    }
                    Spacer()
                    if busy { ProgressView() }
                    Button("Hapus Permanen", role: .destructive) { confirm = true }
                }
                .padding().background(.bar).disabled(selected.isEmpty)
            }
            .disabled(busy)
            .confirmationDialog("Hapus permanen \(selected.count) item?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Hapus dari CloudVault dan coba hapus pesan Telegram", role: .destructive) {
                    busy = true
                    Task { await purge() }
                }
                Button("Batal", role: .cancel) {}
            } message: {
                Text("Tidak bisa diurungkan. Pesan lama mungkin tetap ada di Telegram. Foto asli di perangkat tetap ada.")
            }
            .alert("Baru Dihapus", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") {}
            } message: { Text(message ?? "") }
        }
        .interactiveDismissDisabled(busy)
        .onAppear { store.expireTrash() }
        .onChange(of: store.galleryRevision) { _, _ in selected.formIntersection(removed.map(\.id)) }
    }

    @MainActor private func purge() async {
        defer { busy = false }
        var retained = 0
        let ids = selected
        for id in ids {
            do {
                if try await store.purgeTrash(id) { retained += 1 }
                selected.remove(id)
            } catch {
                message = "Penghapusan berhenti. Periksa pesan di Telegram. \(safeErrorText(error))"
                return
            }
        }
        if retained > 0 { message = "Pesan untuk \(retained) item masih ada di Telegram." }
    }
}
