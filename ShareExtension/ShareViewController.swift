import UIKit
import SwiftUI
import UniformTypeIdentifiers

// Share Extension CloudVault Fork.
//
// Extension ini tidak mengupload ke Telegram dan tidak memegang token.
// Tugasnya hanya menyalin lampiran ke kotak masuk App Group beserta
// pilihan tujuan (Galeri atau File dan foldernya). App utama yang
// mengimpornya ke antrean upload saat dibuka atau background task
// berjalan, dengan chunk, multi bot, pacing, dan watchdog yang sama.

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let providers = (extensionContext?.inputItems as? [NSExtensionItem])?
            .flatMap { $0.attachments ?? [] } ?? []
        let model = ShareModel(providers: providers)
        model.onFinish = { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        model.onCancel = { [weak self] in
            self?.extensionContext?.cancelRequest(
                withError: NSError(domain: "CloudVaultShare", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "Dibatalkan."]))
        }
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

@MainActor
final class ShareModel: ObservableObject {
    struct Attachment: Identifiable {
        let id = UUID()
        let provider: NSItemProvider
        let displayName: String
        let isMedia: Bool
    }

    @Published var attachments: [Attachment] = []
    @Published var destination: String = "files" // "gallery" atau "files"
    @Published var folderId: UUID?
    @Published var folders: [ShareInbox.FolderSnapshot] = []
    @Published var isCopying = false
    @Published var copiedCount = 0
    @Published var errorText: String?
    @Published var doneText: String?

    var onFinish: (() -> Void)?
    var onCancel: (() -> Void)?

    var containerAvailable: Bool { ShareInbox.containerURL != nil }
    // Galeri hanya untuk foto dan video. Bila ada lampiran lain,
    // tujuan dikunci ke File.
    var galleryAllowed: Bool {
        !attachments.isEmpty && attachments.allSatisfy { $0.isMedia }
    }

    init(providers: [NSItemProvider]) {
        attachments = providers.enumerated().map { index, provider in
            let isMedia = provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
            let name = provider.suggestedName.map { ShareInbox.safeFileName($0) }
                ?? (isMedia ? "Media \(index + 1)" : "File \(index + 1)")
            return Attachment(provider: provider, displayName: name, isMedia: isMedia)
        }
        folders = ShareInbox.readFolderSnapshot()
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if galleryAllowed { destination = "gallery" }
    }

    func folderLabel(_ folder: ShareInbox.FolderSnapshot) -> String {
        var names = [folder.name]
        var current = folder
        var hops = 0
        while let parentId = current.parentId, hops < 16,
              let parent = folders.first(where: { $0.id == parentId }) {
            names.insert(parent.name, at: 0)
            current = parent
            hops += 1
        }
        return names.joined(separator: " / ")
    }

    func upload() {
        guard !isCopying else { return }
        guard containerAvailable else {
            errorText = "Berbagi belum bisa dipakai di perangkat ini. Buka CloudVault Fork lalu coba lagi."
            return
        }
        isCopying = true
        errorText = nil
        copiedCount = 0
        let origin = galleryAllowed && destination == "gallery" ? "gallery" : "files"
        let chosenFolder = origin == "files" ? folderId : nil
        Task {
            var failures: [String] = []
            for attachment in attachments {
                do {
                    try await copyToInbox(attachment, origin: origin,
                                          folderId: chosenFolder)
                    copiedCount += 1
                } catch {
                    failures.append(attachment.displayName)
                }
            }
            isCopying = false
            if copiedCount > 0 {
                doneText = failures.isEmpty
                    ? "\(copiedCount) file masuk antrean. Upload berjalan saat CloudVault Fork dibuka."
                    : "\(copiedCount) file masuk antrean, \(failures.count) gagal dibaca."
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                onFinish?()
            } else {
                errorText = "File gagal dibaca, jadi tidak ada yang masuk antrean."
            }
        }
    }

    private func copyToInbox(_ attachment: Attachment, origin: String,
                             folderId: UUID?) async throws {
        let provider = attachment.provider
        // Pilih tipe terbaik: file URL dulu, lalu gambar/video, lalu
        // tipe pertama yang terdaftar.
        let preferred = [UTType.fileURL, .image, .movie, .data, .item]
            .map { $0.identifier }
        let typeId = preferred.first {
            provider.hasItemConformingToTypeIdentifier($0)
        } ?? provider.registeredTypeIdentifiers.first
        guard let typeId else {
            throw NSError(domain: "CloudVaultShare", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Jenis file tidak dikenal."])
        }

        let entryId = UUID()
        let tempDir = try ShareInbox.makeTemporaryEntryDirectory(id: entryId)
        do {
            // loadFileRepresentation memberi file sementara yang hanya
            // berlaku di dalam completion handler, jadi salin streaming
            // ke inbox di sana juga.
            let fileName: String = try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: typeId) { url, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let url else {
                        continuation.resume(throwing: NSError(
                            domain: "CloudVaultShare", code: 4, userInfo: [
                                NSLocalizedDescriptionKey: "File tidak tersedia."]))
                        return
                    }
                    do {
                        // Nama asli: dari file sumber bila ada ekstensinya,
                        // selain itu nama saran provider.
                        var name = ShareInbox.safeFileName(url.lastPathComponent)
                        if (name as NSString).pathExtension.isEmpty,
                           let suggested = provider.suggestedName {
                            name = ShareInbox.safeFileName(suggested)
                        }
                        if (name as NSString).pathExtension.isEmpty,
                           let ext = UTType(typeId)?.preferredFilenameExtension {
                            name += ".\(ext)"
                        }
                        let destination = tempDir.appendingPathComponent(name)
                        try ShareInbox.copyStreaming(from: url, to: destination)
                        let size = (try? destination.resourceValues(
                            forKeys: [.fileSizeKey]).fileSize) ?? 0
                        guard size > 0 else {
                            throw NSError(domain: "CloudVaultShare", code: 5,
                                          userInfo: [NSLocalizedDescriptionKey:
                                            "File kosong (0 byte)."])
                        }
                        continuation.resume(returning: name)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
            let metadata = ShareInbox.EntryMetadata(
                id: entryId, fileName: fileName, origin: origin,
                folderId: folderId, createdAt: Date())
            try ShareInbox.commitEntry(tempDir: tempDir, metadata: metadata)
        } catch {
            try? FileManager.default.removeItem(at: tempDir)
            throw error
        }
    }
}

struct ShareView: View {
    @ObservedObject var model: ShareModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.attachments.isEmpty {
                        Text("Tidak ada file yang dibagikan.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.attachments) { attachment in
                            Label(attachment.displayName,
                                  systemImage: attachment.isMedia ? "photo" : "doc")
                                .lineLimit(1)
                        }
                    }
                } header: {
                    Text(model.attachments.count == 1
                         ? "1 file" : "\(model.attachments.count) file")
                }

                if !model.containerAvailable {
                    Section {
                        Text("Berbagi belum bisa dipakai di perangkat ini. Buka CloudVault Fork lalu coba lagi.")
                            .foregroundStyle(.red)
                    }
                } else {
                    Section("Tujuan") {
                        Picker("Tujuan", selection: $model.destination) {
                            Text("Galeri").tag("gallery")
                            Text("File").tag("files")
                        }
                        .pickerStyle(.segmented)
                        .disabled(!model.galleryAllowed)
                        if model.destination == "files" || !model.galleryAllowed {
                            Picker("Folder", selection: $model.folderId) {
                                Text("Beranda").tag(UUID?.none)
                                ForEach(model.folders, id: \.id) { folder in
                                    Text(model.folderLabel(folder))
                                        .tag(UUID?.some(folder.id))
                                }
                            }
                        }
                    }
                }

                if let errorText = model.errorText {
                    Section {
                        Text(errorText).foregroundStyle(.red)
                    }
                }
                if let doneText = model.doneText {
                    Section {
                        Label(doneText, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
            }
            .navigationTitle("CloudVault Fork")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { model.onCancel?() }
                        .disabled(model.isCopying)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isCopying {
                        ProgressView()
                    } else {
                        Button("Upload") { model.upload() }
                            .disabled(model.attachments.isEmpty
                                      || !model.containerAvailable
                                      || model.doneText != nil)
                    }
                }
            }
            .overlay {
                if model.isCopying {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Menyalin \(model.copiedCount) dari \(model.attachments.count)...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }
}
