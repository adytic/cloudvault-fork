import SwiftUI

struct StorageSettings: View {
    @EnvironmentObject private var store: Store
    @ObservedObject var posters: PosterLoader
    @AppStorage("poster.automatic") private var automatic = true
    @State private var usage = MediaStorage()
    @State private var target: LocalMedia?
    @State private var confirm = false
    @State private var issue: String?

    var body: some View {
        Form {
            Section {
                ForEach([LocalMedia.photos, .videos, .files]) { category in
                    eraseButton(category, bytes: usage.sizes[category, default: 0])
                }
                eraseButton(nil, bytes: usage.downloads)
            } header: {
                Text("Unduhan lokal")
            } footer: {
                Text("Hapus cache mempertahankan thumbnail. Salinan lokal, termasuk unduhan manual, perlu diunduh lagi. Cadangan Telegram dan galeri iPhone tetap ada.")
            }
            Section {
                Toggle("Pulihkan otomatis lewat Wi-Fi", isOn: $automatic)
                if let progress = posters.progress {
                    ProgressView(value: Double(progress.done), total: Double(max(1, progress.total))) {
                        Text("Memeriksa \(progress.done) dari \(progress.total)")
                    }
                    Button("Batalkan pemulihan", role: .cancel) { posters.cancel() }
                } else {
                    Button("Pulihkan thumbnail yang hilang", systemImage: "arrow.clockwise") {
                        posters.rebuild(store)
                    }
                    .accessibilityIdentifier("posters.rebuild")
                    if let report = posters.report {
                        Text(report).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                eraseButton(.thumbnails, bytes: usage.sizes[.thumbnails, default: 0])
            } header: {
                Text("Thumbnail")
            } footer: {
                Text("Galeri memakai pratinjau lokal atau thumbnail Telegram. Jika keduanya hilang, pemulihan bisa mengambil foto asli atau bagian video lewat Wi-Fi. Biarkan aplikasi terbuka selama pemulihan massal.")
            }
            Section("Streaming") {
                Label("Buffer dihapus otomatis", systemImage: "play.rectangle")
                Text("Saat video diputar, buka menu … lalu pilih Hentikan dan hapus buffer streaming. Menutup video juga melepaskan buffer.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let issue { Text(issue).foregroundStyle(.red) }
        }
        .navigationTitle("Penyimpanan lokal")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { usage = store.storageSnapshot }
        .onChange(of: posters.progress == nil) { _, finished in
            if finished { usage = store.storageSnapshot }
        }
        .confirmationDialog(target == .thumbnails ? "Hapus semua thumbnail lokal?" : "Hapus unduhan lokal?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Hapus", role: .destructive) {
                issue = nil
                do { try store.clearCache(target) }
                catch { issue = safeErrorText(error) }
                usage = store.storageSnapshot
            }
            Button("Batal", role: .cancel) {}
        } message: {
            if target == .thumbnails {
                Text("Kotak galeri dapat kosong hingga pratinjau tersedia kembali. Sebagian thumbnail mungkin tidak bisa dipulihkan.")
            } else {
                Text("Kategori yang dihapus — \(target?.rawValue ?? "Semua unduhan"). Thumbnail dan cadangan Telegram dipertahankan.")
            }
        }
    }

    private func eraseButton(_ category: LocalMedia?, bytes: Int64) -> some View {
        Button {
            target = category
            confirm = true
        } label: {
            HStack {
                Text(category == .thumbnails ? "Hapus thumbnail" : category?.rawValue ?? "Hapus cache")
                Spacer()
                Text(formatBytes(bytes)).foregroundStyle(.secondary)
                Image(systemName: "trash").foregroundStyle(.red)
            }
        }
        .disabled(bytes == 0 || posters.progress != nil)
    }
}
