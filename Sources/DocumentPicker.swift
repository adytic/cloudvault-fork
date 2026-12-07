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
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = [.data, .item, .content]
        // Ekstensi yang dideklarasikan di Info.plist sebagai imported type,
        // supaya file seperti .ipa dan .dylib dikenali pemilih.
        for ext in ["ipa", "dylib", "deb", "apk", "xapk", "aab", "shortcut", "tweak", "ipsw", "exe"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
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
            parent.isPresented = false
            parent.onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.isPresented = false
        }
    }
}
