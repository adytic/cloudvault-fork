import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Gaya kategori

enum CategoryStyle {
    static func icon(_ category: String) -> String {
        switch category {
        case "Videos": return "video.fill"
        case "Images": return "photo.fill"
        case "Audio": return "music.note"
        case "PDFs": return "doc.richtext.fill"
        case "Archives": return "archivebox.fill"
        default: return "doc.fill"
        }
    }

    static func color(_ category: String) -> Color {
        switch category {
        case "Videos": return .pink
        case "Images": return .cyan
        case "Audio": return .orange
        case "PDFs": return .red
        case "Archives": return .purple
        default: return .blue
        }
    }
}

// MARK: - File manager

private enum FileSort: String, CaseIterable {
    case name = "Nama"
    case date = "Tanggal"
    case size = "Ukuran"
}

struct FileManagerView: View {
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            FolderContentView(folderId: nil, path: $path)
                .navigationDestination(for: UUID.self) { folderId in
                    FolderContentView(folderId: folderId, path: $path)
                }
        }
    }
}

struct FolderContentView: View {
    @EnvironmentObject var store: Store
    let folderId: UUID?
    @Binding var path: [UUID]

    @State private var searchText = ""
    @State private var sort: FileSort = .date
    @State private var sortAscending = false
    @State private var categoryFilter: String?
    @State private var starredOnly = false
    @AppStorage(MediaLoadingStyle.key) private var loadingStyle = MediaLoadingStyle.compact
    @AppStorage("fileGridLayout") private var gridLayout = false

    @State private var showFileImporter = false
    @State private var showPhotoPicker = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showNewFolder = false
    @State private var newFolderName = ""

    @State private var viewerItemId: UUID?
    @State private var shareURL: URL?
    @State private var infoItem: VaultItem?
    @State private var renameItem: VaultItem?
    @State private var renameText = ""
    @State private var moveItem: VaultItem?
    @State private var deleteItem: VaultItem?
    @State private var renameFolder: VaultFolder?
    @State private var renameFolderText = ""
    @State private var deleteFolder: VaultFolder?
    @State private var cancelUploadItem: VaultItem?
    @State private var busyItemId: UUID?

    private var title: String {
        folderId == nil ? "File" : store.folderName(folderId)
    }

    private var subfolders: [VaultFolder] {
        guard searchText.isEmpty, !starredOnly, categoryFilter == nil else { return [] }
        return store.folders
            .filter { $0.parentId == folderId }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var visibleItems: [VaultItem] {
        var result = store.items.filter { $0.deletedAt == nil && $0.isFilesOrigin }.filter { item in
            if starredOnly {
                return item.isStarred ?? false
            }
            if !searchText.isEmpty {
                return true
            }
            return item.folderId == folderId
        }
        if let categoryFilter {
            result = result.filter { $0.category == categoryFilter }
        }
        if !searchText.isEmpty {
            result = result.filter {
                $0.fileName.localizedCaseInsensitiveContains(searchText)
                    || ($0.metadata?.placeName?.localizedCaseInsensitiveContains(searchText) ?? false)
                    || ($0.metadata?.deviceName?.localizedCaseInsensitiveContains(searchText) ?? false)
            }
        }
        switch sort {
        case .name:
            result.sort {
                let order = $0.fileName.localizedCaseInsensitiveCompare($1.fileName)
                return sortAscending ? order == .orderedAscending : order == .orderedDescending
            }
        case .date:
            result.sort { sortAscending ? $0.createdAt < $1.createdAt : $0.createdAt > $1.createdAt }
        case .size:
            result.sort { sortAscending ? $0.fileSize < $1.fileSize : $0.fileSize > $1.fileSize }
        }
        return result
    }

    private var mediaItems: [VaultItem] {
        visibleItems.filter { $0.kind == .photo || $0.kind == .video }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            content
            addMenu
                .padding(.trailing, 20)
                .padding(.bottom, 20)
        }
        .navigationTitle(title)
        .searchable(text: $searchText, prompt: "Cari file")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    gridLayout.toggle()
                } label: {
                    Image(systemName: gridLayout ? "list.bullet" : "square.grid.2x2")
                }
                .accessibilityLabel(gridLayout ? "Tampilan daftar" : "Tampilan grid")

                Menu {
                    Picker("Urutkan", selection: $sort) {
                        ForEach(FileSort.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    Button(sortAscending ? "Urutan: naik" : "Urutan: turun") {
                        sortAscending.toggle()
                    }
                    Divider()
                    Button {
                        starredOnly.toggle()
                    } label: {
                        Label("Berbintang", systemImage: starredOnly ? "star.fill" : "star")
                    }
                    Menu("Kategori") {
                        Button("Semua kategori") { categoryFilter = nil }
                        ForEach(["Images", "Videos", "Audio", "PDFs", "Documents", "Archives"], id: \.self) { category in
                            Button(category) { categoryFilter = category }
                        }
                    }
                    Divider()
                    NavigationLink { SettingsView() } label: {
                        Label("Pengaturan", systemImage: "gearshape")
                    }
                    if categoryFilter != nil || starredOnly {
                        Button("Hapus filter") {
                            categoryFilter = nil
                            starredOnly = false
                        }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel("Urutkan dan saring")
            }
        }
        .sheet(isPresented: $showFileImporter) {
            DocumentPicker(isPresented: $showFileImporter) { urls in
                for url in urls { store.addImportedFile(at: url, folderId: folderId, origin: "files") }
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $pickerItems,
                      maxSelectionCount: 50, matching: .any(of: [.images, .videos]))
        .onChange(of: pickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            handlePicked(newItems)
            pickerItems = []
        }
        .alert("Folder baru", isPresented: $showNewFolder) {
            TextField("Nama folder", text: $newFolderName)
            Button("Buat") {
                _ = store.createFolder(name: newFolderName, parentId: folderId)
                newFolderName = ""
            }
            Button("Batal", role: .cancel) { newFolderName = "" }
        }
        .alert("Ganti nama file", isPresented: Binding(
            get: { renameItem != nil },
            set: { if !$0 { renameItem = nil } }
        )) {
            TextField("Nama file", text: $renameText)
            Button("Simpan") {
                if let renameItem { store.renameItem(renameItem, to: renameText) }
                renameItem = nil
            }
            Button("Batal", role: .cancel) { renameItem = nil }
        } message: {
            Text("Nama hanya berubah di indeks app ini, nama dokumen di channel Telegram tetap.")
        }
        .alert("Ganti nama folder", isPresented: Binding(
            get: { renameFolder != nil },
            set: { if !$0 { renameFolder = nil } }
        )) {
            TextField("Nama folder", text: $renameFolderText)
            Button("Simpan") {
                if let renameFolder { store.renameFolder(renameFolder, to: renameFolderText) }
                renameFolder = nil
            }
            Button("Batal", role: .cancel) { renameFolder = nil }
        }
        .confirmationDialog("Pindah ke folder",
                            isPresented: Binding(
                                get: { moveItem != nil },
                                set: { if !$0 { moveItem = nil } }
                            ),
                            titleVisibility: .visible) {
            Button("Beranda") {
                if let moveItem { store.moveItem(moveItem, to: nil) }
                moveItem = nil
            }
            ForEach(store.folders.sorted { $0.name < $1.name }) { folder in
                Button(store.breadcrumb(for: folder.id)) {
                    if let moveItem { store.moveItem(moveItem, to: folder.id) }
                    moveItem = nil
                }
            }
            Button("Batal", role: .cancel) { moveItem = nil }
        }
        .confirmationDialog("Hapus file ini?",
                            isPresented: Binding(
                                get: { deleteItem != nil },
                                set: { if !$0 { deleteItem = nil } }
                            ),
                            titleVisibility: .visible) {
            Button(deleteItem?.status == .done ? "Pindahkan ke Baru Dihapus" : "Batalkan dan hapus unggahan", role: .destructive) {
                if let item = deleteItem {
                    Task {
                        do {
                            if item.status == .done { try store.setTrashed([item.id], trash: true) }
                            else { _ = try await store.delete(item) }
                        } catch { store.statusMessage = safeErrorText(error) }
                    }
                }
                deleteItem = nil
            }
            Button("Batal", role: .cancel) { deleteItem = nil }
        } message: {
            Text(deleteItem?.status == .done ? "Pulihkan selama 30 hari di Galeri → Koleksi → Baru Dihapus. Pesan Telegram tetap ada." : "Unggahan belum selesai. Pembatalan ini tidak dapat dipulihkan.")
        }
        .confirmationDialog("Hapus folder ini?",
                            isPresented: Binding(
                                get: { deleteFolder != nil },
                                set: { if !$0 { deleteFolder = nil } }
                            ),
                            titleVisibility: .visible) {
            Button("Hapus folder", role: .destructive) {
                if let deleteFolder { store.deleteFolder(deleteFolder) }
                deleteFolder = nil
            }
            Button("Batal", role: .cancel) { deleteFolder = nil }
        } message: {
            Text("Isi folder pindah ke Beranda. File tidak ikut terhapus.")
        }
        .confirmationDialog("Batalkan upload ini?",
                            isPresented: Binding(
                                get: { cancelUploadItem != nil },
                                set: { if !$0 { cancelUploadItem = nil } }
                            ),
                            titleVisibility: .visible) {
            Button("Batalkan dan hapus dari antrean", role: .destructive) {
                if let cancelUploadItem { store.cancelItem(cancelUploadItem) }
                cancelUploadItem = nil
            }
            Button("Tidak jadi", role: .cancel) { cancelUploadItem = nil }
        } message: {
            Text("Item dihapus dari daftar dan pesan potongan yang sudah terkirim ke Telegram ikut dihapus. File asli di perangkat tidak disentuh.")
        }
        .sheet(item: $infoItem) { item in
            ItemInfoSheet(item: item)
        }
        .sheet(isPresented: Binding(
            get: { shareURL != nil },
            set: { if !$0 { shareURL = nil } }
        )) {
            if let shareURL { ActivityView(items: [shareURL]) }
        }
        .fullScreenCover(isPresented: Binding(
            get: { viewerItemId != nil },
            set: { if !$0 { viewerItemId = nil } }
        )) {
            if let viewerItemId {
                ViewerView(items: mediaItems, initialId: viewerItemId) {
                    self.viewerItemId = nil
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if subfolders.isEmpty && visibleItems.isEmpty {
            emptyState
        } else if gridLayout {
            gridContent
        } else {
            listContent
        }
    }

    private var headerSummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            if folderId != nil {
                Text(store.breadcrumb(for: folderId))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if folderId == nil && searchText.isEmpty && !starredOnly {
                Text("\(store.filesDoneCount) file terbackup, total \(formatBytes(store.filesDoneBytes))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if starredOnly {
                Label("Menampilkan file berbintang dari semua folder", systemImage: "star.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if let categoryFilter {
                Text("Kategori: \(categoryFilter)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var listContent: some View {
        List {
            if store.hasActiveTransfers {
                Section {
                    UploadStatusCard(compact: true)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            Section {
                headerSummary
            }
            if !subfolders.isEmpty {
                Section("Folder") {
                    ForEach(subfolders) { folder in
                        folderRow(folder)
                    }
                }
            }
            if !visibleItems.isEmpty {
                Section("File") {
                    ForEach(visibleItems) { item in
                        fileRow(item)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var gridContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if store.hasActiveTransfers {
                    UploadStatusCard(compact: true)
                }
                headerSummary
                    .padding(.horizontal)
                if !subfolders.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                        GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(subfolders) { folder in
                            folderCard(folder)
                        }
                    }
                    .padding(.horizontal)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                    GridItem(.flexible(), spacing: 12),
                                    GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(visibleItems) { item in
                        fileCard(item)
                    }
                }
                .padding(.horizontal)
                Color.clear.frame(height: 72)
            }
            .padding(.vertical, 10)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: searchText.isEmpty ? "folder" : "magnifyingglass")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)
            Text(searchText.isEmpty ? "Folder ini kosong" : "Tidak ada hasil")
                .font(.headline)
            Text(searchText.isEmpty
                 ? "Tekan tombol tambah untuk upload file, upload foto atau video, atau membuat folder."
                 : "Coba kata kunci atau filter lain.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var addMenu: some View {
        Menu {
            Button {
                showFileImporter = true
            } label: {
                Label("Upload file", systemImage: "doc.badge.plus")
            }
            Button {
                showPhotoPicker = true
            } label: {
                Label("Upload foto atau video", systemImage: "photo.badge.plus")
            }
            Button {
                showNewFolder = true
            } label: {
                Label("Buat folder", systemImage: "folder.badge.plus")
            }
        } label: {
            Image(systemName: "plus")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Color.blue, in: Circle())
                .shadow(radius: 6, y: 3)
        }
        .accessibilityLabel("Tambah")
    }

    // MARK: Baris dan kartu

    private func folderItemCount(_ folder: VaultFolder) -> Int {
        store.items.filter { $0.deletedAt == nil && $0.isFilesOrigin && $0.folderId == folder.id }.count
    }

    private func folderRow(_ folder: VaultFolder) -> some View {
        HStack(spacing: 12) {
            Button {
                path.append(folder.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "folder.fill")
                        .font(.title2)
                        .foregroundStyle(.yellow)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(folder.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("\(folderItemCount(folder)) file")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            folderMenu(folder)
        }
    }

    private func activeTransfer(for item: VaultItem) -> TransferState? {
        if let upload = store.transferState(for: item, direction: .upload),
           upload.phase.isActive || upload.phase.isQueued
            || upload.phase == .failed {
            return upload
        }
        if let download = store.transferState(for: item, direction: .download),
           download.phase.isActive || download.phase.isQueued
            || download.phase == .failed {
            return download
        }
        return nil
    }

    private func compactDownload(_ item: VaultItem) -> TransferState? {
        guard loadingStyle == .compact, let state = activeTransfer(for: item),
              state.direction == .download, state.phase.isActive || state.phase == .waiting else { return nil }
        return state
    }

    private func folderCard(_ folder: VaultFolder) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "folder.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.yellow)
                Spacer()
                folderMenu(folder)
            }
            Button {
                path.append(folder.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(folder.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(folderItemCount(folder)) file")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
    }

    private func folderMenu(_ folder: VaultFolder) -> some View {
        Menu {
            Button {
                renameFolderText = folder.name
                renameFolder = folder
            } label: {
                Label("Ganti nama", systemImage: "pencil")
            }
            Button(role: .destructive) {
                deleteFolder = folder
            } label: {
                Label("Hapus folder", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Menu folder \(folder.name)")
    }

    private func fileRow(_ item: VaultItem) -> some View {
        HStack(spacing: 12) {
            Button {
                open(item)
            } label: {
                HStack(spacing: 12) {
                    fileIcon(item, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text(item.fileName)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if item.isStarred ?? false {
                                Image(systemName: "star.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        Text(detailLine(item))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let transfer = activeTransfer(for: item), compactDownload(item) == nil {
                            ProgressView(value: min(max(transfer.fraction, 0), 1))
                                .tint(transfer.phase == .downloadingFromICloud
                                      ? .cyan
                                      : transfer.phase == .failed ? .red : .blue)
                            Text(["\(transfer.phase.label) \(transfer.percentText)",
                                  transfer.metricsLine]
                                    .compactMap { $0 }
                                    .joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(
                                    transfer.phase == .downloadingFromICloud
                                        ? Color.cyan : Color.secondary)
                                .lineLimit(2)
                            if transfer.phase == .failed,
                               let error = transfer.errorMessage {
                                Text(error)
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                    .lineLimit(2)
                            }
                        }
                    }
                    Spacer()
                    if let state = compactDownload(item) {
                        MediaLoadingRing(item: item, label: state.phase.label, fraction: state.fraction)
                    } else if busyItemId == item.id {
                        ProgressView()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            fileMenu(item)
        }
        .padding(.vertical, 2)
    }

    private func fileCard(_ item: VaultItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Button {
                    open(item)
                } label: {
                    fileIcon(item, size: nil)
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1, contentMode: .fit)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(alignment: .bottomTrailing) {
                            if let state = compactDownload(item) {
                                MediaLoadingRing(item: item, label: state.phase.label, fraction: state.fraction)
                                    .padding(6).allowsHitTesting(false)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                fileMenu(item)
                    .background(Color.black.opacity(0.35), in: Circle())
                    .foregroundStyle(.white)
                    .padding(4)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(item.fileName)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if item.isStarred ?? false {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                Text(detailLine(item))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if let transfer = activeTransfer(for: item), compactDownload(item) == nil {
                    Label("\(transfer.phase.label) \(transfer.percentText)",
                          systemImage: transfer.phase.systemImage)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(
                            transfer.phase == .downloadingFromICloud
                                ? Color.cyan
                                : transfer.phase == .failed
                                    ? Color.red : Color.blue)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private func fileIcon(_ item: VaultItem, size: CGFloat?) -> some View {
        if item.kind == .photo || item.kind == .video {
            ThumbnailView(item: item)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(CategoryStyle.color(item.category).opacity(0.15))
                Image(systemName: CategoryStyle.icon(item.category))
                    .font(size == nil ? .largeTitle : .title3)
                    .foregroundStyle(CategoryStyle.color(item.category))
            }
            .frame(width: size, height: size)
        }
    }

    private func detailLine(_ item: VaultItem) -> String {
        var parts = [item.createdAt.formatted(date: .abbreviated, time: .omitted),
                     formatBytes(item.fileSize)]
        // Sudah terbackup tidak perlu label status; status lain tetap.
        if item.status != .done {
            parts.append(item.status.label)
        }
        if item.isLivePhoto {
            parts.append("Live Photo")
        }
        if item.isChunked {
            parts.append("\(item.partCount) bagian")
        }
        return parts.joined(separator: " · ")
    }

    private func fileMenu(_ item: VaultItem) -> some View {
        Menu {
            Button {
                open(item)
            } label: {
                Label("Buka", systemImage: "eye")
            }
            Button {
                Task { await download(item, thenShare: false) }
            } label: {
                Label("Unduh", systemImage: "arrow.down.circle")
            }
            .disabled(item.status != .done)
            Button {
                Task { await download(item, thenShare: true) }
            } label: {
                Label("Bagikan", systemImage: "square.and.arrow.up")
            }
            .disabled(item.status != .done)
            Button {
                store.toggleStar(item)
            } label: {
                Label((item.isStarred ?? false) ? "Hapus bintang" : "Beri bintang",
                      systemImage: (item.isStarred ?? false) ? "star.slash" : "star")
            }
            Button {
                renameText = item.fileName
                renameItem = item
            } label: {
                Label("Ganti nama", systemImage: "pencil")
            }
            Button {
                moveItem = item
            } label: {
                Label("Pindah ke folder", systemImage: "folder")
            }
            Button {
                infoItem = item
            } label: {
                Label("Info", systemImage: "info.circle")
            }
            if item.status == .failed {
                Button {
                    store.retry(item)
                } label: {
                    Label("Coba upload lagi", systemImage: "arrow.clockwise")
                }
            }
            if let download = store.transferState(for: item, direction: .download),
               download.phase.isActive || download.phase == .waiting {
                Button(role: .destructive) {
                    store.cancelDownload(item)
                } label: {
                    Label("Batal unduh", systemImage: "xmark.circle")
                }
            }
            if store.transferState(for: item, direction: .download)?.phase == .failed {
                Button {
                    store.retryDownload(item)
                } label: {
                    Label("Coba unduh lagi", systemImage: "arrow.down.circle")
                }
            }
            if [.waiting, .uploading, .failed].contains(item.status) {
                Button {
                    store.pauseItem(item)
                } label: {
                    Label("Jeda upload", systemImage: "pause.circle.fill")
                }
            }
            if item.status == .paused {
                Button {
                    store.resumeItem(item)
                } label: {
                    Label("Lanjutkan upload", systemImage: "play.circle.fill")
                }
            }
            if item.status != .done {
                Button(role: .destructive) {
                    cancelUploadItem = item
                } label: {
                    Label("Batalkan upload", systemImage: "xmark.circle")
                }
            }
            Divider()
            Button(role: .destructive) {
                deleteItem = item
            } label: {
                Label("Hapus", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Menu file \(item.fileName)")
    }

    // MARK: Aksi

    private func open(_ item: VaultItem) {
        if item.kind == .photo || item.kind == .video {
            viewerItemId = item.id
        } else {
            Task { await download(item, thenShare: true) }
        }
    }

    private func download(_ item: VaultItem, thenShare: Bool) async {
        busyItemId = item.id
        defer { busyItemId = nil }
        do {
            let url = try await store.download(item)
            if thenShare {
                shareURL = url
            } else {
                store.statusMessage = "\(item.fileName) selesai diunduh ke cache app."
            }
        } catch {
            if !(error is CancellationError) {
                store.statusMessage = safeErrorText(error)
            }
        }
    }

    private func handlePicked(_ picked: [PhotosPickerItem]) {
        Task {
            for pickedItem in picked {
                if let identifier = pickedItem.itemIdentifier {
                    store.addManualAsset(localIdentifier: identifier, folderId: folderId, origin: "files")
                } else if let data = try? await pickedItem.loadTransferable(type: Data.self) {
                    let isVideo = pickedItem.supportedContentTypes.contains { $0.conforms(to: .movie) }
                    let name = isVideo ? "Video-\(Int(Date().timeIntervalSince1970)).mov"
                                       : "Foto-\(Int(Date().timeIntervalSince1970)).jpg"
                    store.addManualData(data, fileName: name,
                                        kind: isVideo ? .video : .photo, folderId: folderId, origin: "files")
                } else {
                    store.statusMessage = "Satu item tidak bisa dibaca dari galeri."
                }
            }
        }
    }
}

// MARK: - Info file

struct ItemInfoSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let item: VaultItem

    private var liveItem: VaultItem {
        store.item(id: item.id) ?? item
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Nama file", value: liveItem.fileName)
                    LabeledContent("Jenis", value: liveItem.kind.label)
                    LabeledContent("Kategori", value: liveItem.category)
                    LabeledContent("Tanggal ambil", value: liveItem.createdAt.formatted(date: .long, time: .shortened))
                    if abs(liveItem.addedAt.timeIntervalSince(liveItem.createdAt)) > 60 {
                        LabeledContent("Tanggal unggah", value: liveItem.addedAt.formatted(date: .long, time: .shortened))
                    }
                    LabeledContent("Ukuran", value: formatBytes(liveItem.fileSize))
                    LabeledContent("Status", value: liveItem.status.label)
                    if liveItem.likelyTooOldToDelete {
                        LabeledContent("Hapus", value: "Pesan di channel sudah lebih dari 48 jam dan tidak bisa dihapus bot.")
                    }
                    LabeledContent("Folder", value: store.folderName(liveItem.folderId))
                    if liveItem.isChunked {
                        LabeledContent("Potongan chunk", value: "\(liveItem.partCount) bagian")
                    }
                    if let duration = liveItem.duration {
                        LabeledContent("Durasi", value: formatDuration(duration))
                    }
                }
                if let meta = liveItem.metadata {
                    Section("Metadata") {
                        if let device = meta.deviceName {
                            LabeledContent("Perangkat", value: device)
                        }
                        if let format = meta.formatName {
                            LabeledContent("Format", value: format)
                        }
                        if let width = meta.pixelWidth, let height = meta.pixelHeight {
                            LabeledContent("Dimensi", value: "\(width) x \(height)")
                        }
                        if let lens = meta.lensModel {
                            LabeledContent("Lensa", value: lens)
                        }
                        if let place = meta.placeName {
                            LabeledContent("Lokasi", value: place)
                        }
                        if let codec = meta.codecName {
                            LabeledContent("Codec", value: codec)
                        }
                        if let traits = meta.assetTraits, !traits.isEmpty {
                            LabeledContent("Jenis aset", value: traits.joined(separator: ", "))
                        }
                    }
                }
                if let error = liveItem.errorMessage {
                    Section("Catatan") {
                        Text(error).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Info file")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Selesai") { dismiss() }
                }
            }
            .task { await store.ensureMetadata(for: liveItem) }
        }
        .presentationDetents([.medium, .large])
    }
}
