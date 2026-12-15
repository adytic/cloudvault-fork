import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Pemilih file berbasis UIDocumentPickerViewController.
// SwiftUI fileImporter dengan UTType.item tidak andal untuk ekstensi yang
// tidak dikenal sistem seperti .ipa: file bisa dipilih dan tombol Buka aktif,
// tetapi hasil pilihan tidak diteruskan ke app. Di sini asCopy true membuat
// iOS menyalin file terpilih ke container app, jadi tidak ada lagi urusan
// security-scoped resource saat membaca file besar atau ekstensi asing.
struct DocumentPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    var backupOnly = false
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = Self.makePicker(backupOnly: backupOnly)
        picker.delegate = context.coordinator
        return picker
    }

    static func openingTypes(backupOnly: Bool) -> [UTType] {
        // Providers sometimes advertise a JSON export as plain text or an
        // opaque document. Accept generic file types and check bytes on import.
        var types: [UTType] = [.data, .item, .content]
        if backupOnly {
            types += [.json, .plainText, UTType(exportedAs: "com.adit.cloudvaultfork.cvbackup", conformingTo: .data)]
            if let providerType = UTType(filenameExtension: "cvbackup"), !types.contains(providerType) {
                types.append(providerType)
            }
        }
        // Ekstensi yang dideklarasikan di Info.plist sebagai imported type,
        // supaya file seperti .ipa dan .dylib dikenali pemilih.
        for ext in ["ipa", "dylib", "deb", "apk", "xapk", "aab", "shortcut", "tweak", "ipsw", "exe"] where !backupOnly {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }

    static func makePicker(backupOnly: Bool) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: openingTypes(backupOnly: backupOnly), asCopy: true)
        picker.allowsMultipleSelection = !backupOnly
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let parent: DocumentPicker

        init(parent: DocumentPicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls)
            parent.isPresented = false
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.isPresented = false
        }
    }
}
