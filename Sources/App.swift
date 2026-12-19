import SwiftUI
import LocalAuthentication
import CryptoKit
import UniformTypeIdentifiers

@main
struct CloudVaultForkApp: App {
    @UIApplicationDelegateAdaptor(BackupAppDelegate.self) private var appDelegate
    @StateObject private var store = Store.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        BackgroundScheduler.register()
        Task { await BackupTransport.shared.restore() }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-NavigationFixture") {
            Store.shared.loadNavigationFixture()
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        store.onForeground()
                    } else if phase == .background {
                        // Selalu jadwalkan agar file dari share sheet
                        // ikut terimpor dan terupload di latar belakang.
                        BackgroundScheduler.enteringBackground(store)
                    }
                }
        }
    }
}

enum VaultTab: Hashable {
    case library, collections, files, transfers, search
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: VaultTab = .library
    @State private var isLocked = false
    @State private var isAuthenticating = false
    @State private var lockMessage: String?

    var body: some View {
        ZStack {
            Group {
                if store.isConnected {
                    vaultTabs
                } else {
                    SetupView()
                }
            }

            // Layar privasi: isi app tidak terlihat di app switcher.
            if scenePhase != .active && !isAuthenticating {
                PrivacyCurtain()
            }

            if isLocked && store.appLockEnabled {
                lockScreen
            }
        }
        .onAppear {
            if store.appLockEnabled {
                isLocked = true
                authenticate()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || phase == .inactive {
                if store.appLockEnabled && !isAuthenticating {
                    isLocked = true
                }
            } else if phase == .active, isLocked, store.appLockEnabled, !isAuthenticating {
                authenticate()
            }
        }
        .onChange(of: store.isConnected) { _, connected in
            if !connected { tab = .library }
        }
        .onChange(of: store.appLockEnabled) { _, enabled in
            if !enabled {
                isLocked = false
            }
        }
        .alert("Info", isPresented: Binding(
            get: { store.statusMessage != nil },
            set: { if !$0 { store.statusMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.statusMessage = nil }
        } message: {
            Text(store.statusMessage ?? "")
        }
    }

    private var transferBadge: Int {
        store.waitingCount + store.activeDownloadCount + store.failedDownloadCount + store.failedCount
    }

    // A single platform tab bar owns selection, search, badges and tab history.
    @ViewBuilder private var vaultTabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $tab) {
                Tab("Galeri", systemImage: "photo.on.rectangle", value: VaultTab.library) {
                    GalleryTab(page: .library, tab: $tab)
                }
                Tab("Koleksi", systemImage: "rectangle.stack", value: VaultTab.collections) {
                    GalleryTab(page: .collections, tab: $tab)
                }
                Tab("File", systemImage: "folder", value: VaultTab.files) { FileManagerView() }
                Tab("Transfer", systemImage: "arrow.up.arrow.down.circle", value: VaultTab.transfers) {
                    TransferView()
                }.badge(transferBadge)
                Tab(value: VaultTab.search, role: .search) {
                    GalleryTab(page: .search, tab: $tab)
                }
            }
        } else {
            TabView(selection: $tab) {
                GalleryTab(page: .library, tab: $tab)
                    .tabItem { Label("Galeri", systemImage: "photo.on.rectangle") }.tag(VaultTab.library)
                GalleryTab(page: .collections, tab: $tab)
                    .tabItem { Label("Koleksi", systemImage: "rectangle.stack") }.tag(VaultTab.collections)
                FileManagerView()
                    .tabItem { Label("File", systemImage: "folder") }.tag(VaultTab.files)
                TransferView()
                    .tabItem { Label("Transfer", systemImage: "arrow.up.arrow.down.circle") }
                    .tag(VaultTab.transfers).badge(transferBadge)
                GalleryTab(page: .search, tab: $tab)
                    .tabItem { Label("Cari", systemImage: "magnifyingglass") }.tag(VaultTab.search)
            }
        }
    }

    private var lockScreen: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.blue)
                Text("App terkunci")
                    .font(.title3.weight(.semibold))
                Text("Gunakan Face ID, Touch ID, atau kode sandi perangkat untuk membuka.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                if let lockMessage {
                    Text(lockMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                Button {
                    authenticate()
                } label: {
                    Label(isAuthenticating ? "Memeriksa" : "Buka kunci", systemImage: "faceid")
                        .fontWeight(.semibold)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isAuthenticating)
            }
            .padding()
        }
    }

    private func authenticate() {
        guard store.appLockEnabled, !isAuthenticating else { return }
        let context = LAContext()
        context.localizedFallbackTitle = "Gunakan kode sandi"
        var error: NSError?
        // deviceOwnerAuthentication: biometrik bila ada, selalu bisa
        // memakai kode sandi perangkat, jadi user tidak terkunci permanen.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // Perangkat tanpa kode sandi: jangan kunci user keluar.
            isLocked = false
            lockMessage = nil
            store.statusMessage = "Kunci app tidak bisa dipakai karena perangkat belum punya kode sandi. Atur kode sandi iOS dulu, lalu aktifkan lagi."
            return
        }
        isAuthenticating = true
        context.evaluatePolicy(.deviceOwnerAuthentication,
                               localizedReason: "Buka CloudVault Fork") { success, authError in
            Task { @MainActor in
                isAuthenticating = false
                if success {
                    isLocked = false
                    lockMessage = nil
                } else {
                    isLocked = true
                    lockMessage = "Autentikasi gagal atau dibatalkan. Coba lagi."
                    _ = authError
                }
            }
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
final class StreamFixture: URLProtocol {
    static let movie = ProcessInfo.processInfo.environment["TEST_STREAM"].flatMap { Data(base64Encoded: $0) }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "test.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let clip = Self.movie else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let bytes = url.lastPathComponent == "0" ? clip.prefix(1100) : clip.dropFirst(1100)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                      headerFields: ["Content-Length": String(bytes.count)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(bytes))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private extension Store {
    func loadWebPFixture() throws {
        let data = Data(base64Encoded: "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA")!
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        let size = Int64(data.count)
        let api = TelegramAPI(token: "fixture")
        for name in ["test.webp", "TEST.WeBp", "test.webp.part001of2", "test.jpg", "index.cvbackup"] {
            let upload = try api.prepareDocument(sourceURL: url, offset: 0, length: size,
                fileName: name, chatId: "fixture", caption: "#CloudVault\n" + name)
            defer { upload.cleanup() }
            let body = try Data(contentsOf: upload.bodyURL)
            let wireName = name.lowercased().hasSuffix(".webp") ? name + ".bin" : name
            precondition(body.range(of: Data("name=\"disable_content_type_detection\"\r\n\r\ntrue\r\n".utf8)) != nil)
            precondition(body.range(of: Data("#CloudVault\n\(name)\r\n".utf8)) != nil)
            let header = Data("name=\"document\"; filename=\"\(wireName)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
            let start = body.range(of: header)!.upperBound
            precondition(body[start...] == data + Data("\r\n--\(upload.boundary)--\r\n".utf8))
        }
        func file(_ fields: String) throws -> TelegramFileInfo {
            let response = #"{"ok":true,"result":{"message_id":123,\#(fields)}}"#
            return try TelegramAPI.decodeDocument(Data(response.utf8)).backupFile(expectedSize: size)
        }
        let valid = try file(#""document":{"file_id":"original","file_size":\#(size),"thumbnail":{"file_id":"thumb"}}"#)
        precondition(valid.fileId == "original" && valid.thumbnail?.fileId == "thumb")
        let invalid: [(String, UploadReceiptError)] = [
            (#""sticker":{"file_id":"converted"}"#, .sticker),
            (#""photo":[{"file_id":"small"}]"#, .missingID),
            (#""document":{"file_id":" "}"#, .missingID),
            (#""document":{"file_id":"changed","file_size":1}"#, .sizeChanged)
        ]
        for (fields, expected) in invalid {
            do {
                _ = try file(fields)
                preconditionFailure("Invalid receipt accepted")
            } catch let error as UploadReceiptError {
                precondition(error == expected)
            }
        }
        fixtureDocuments = ["original": data]
        var example = VaultItem(fileName: "test.webp", kind: .photo, createdAt: Date(), fileSize: size)
        example.sha256 = sha256Hex(ofFileAt: url)
        items = [example]
        let ticket = UploadTicket(item: example.id, channel: channelId, index: 0, paired: false,
            size: size, bot: "fixture", username: nil, fingerprint: example.sha256, body: "", wifiOnly: true)
        rejectRestoredReceipt(ticket, issue: .sticker)
        precondition(items[0].status == .failed && items[0].parts == nil && items[0].telegramFileId == nil)
        isConnected = true
    }


    func loadNavigationFixture() {
        guard !isConnected, items.isEmpty, token == nil else { return }
        if ProcessInfo.processInfo.arguments.contains("-WebPFixture") {
            try! loadWebPFixture()
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-FilterFixture") {
            checkBackupFilterFixture()
        }
        if ProcessInfo.processInfo.arguments.contains("-RecoveryFixture") {
            let picker = DocumentPicker.makePicker(backupOnly: true)
            precondition(picker.allowsMultipleSelection)
            let types = DocumentPicker.openingTypes(backupOnly: true)
            for ext in ["json", "cvbackup"] {
                let type = UTType(filenameExtension: ext)!
                precondition(types.contains(where: { type.conforms(to: $0) }))
            }
            let example = VaultItem(fileName: "Contoh.jpg", kind: .photo, status: .done, createdAt: Date())
            let original = Store.IndexExport(items: [example], folders: [])
            let json = try! JSONEncoder().encode(original)
            let imported = try! Store.IndexExport.parse(json)
            precondition(imported.items == original.items)
            let oldToken = ProcessInfo.processInfo.arguments.contains("-ChangedRecoveryKey") ? "previous-test-token" : "test-only"
            let key = try! BackupKeyMode.automatic.resolve(manual: nil, token: oldToken, channel: -100, bot: 1)
            // Simulate a valid, authenticated archive whose original account differs.
            let args = ProcessInfo.processInfo.arguments
            let archivedBot: Int64 = args.contains("-DifferentOwner") ? 2 : 1
            let archivedChannel: Int64 = args.contains("-DifferentChannel") ? -200 : -100
            var archive = BackupArchive(version: 1, channel: archivedChannel, bot: archivedBot, payload: imported)
            if args.contains("-PackPreview") {
                archive.thumbnails = [ThumbnailPack(file: "test-pack", bytes: 4096,
                    hashes: [example.id.uuidString: Data(repeating: 1, count: 32)])]
            }
            let bytes = try! IndexCipher.seal(JSONEncoder().encode(archive), using: key)
            let checked = try! BackupArchive.decode(bytes, keys: [key])
            precondition(checked.payload.items == original.items)
            precondition(checked.thumbnails == archive.thumbnails)
            precondition((checked.vault != nil) == args.contains("-PackPreview"))
            let fields = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(checked)) as! [String: Any]
            precondition(fields["vault"] == nil)
            var mixed = example
            let legacy = VaultPart(index: 0, messageId: 10, telegramFileId: "x", size: 8, botId: "primary")
            let other = VaultPart(index: 1, messageId: 11, telegramFileId: "y", size: 8, botId: "3")
            mixed.parts = [legacy, other]
            mixed.livePhoto = LivePhotoComponent(fileName: "motion.mov", parts: [other, legacy])
            let multi = BackupArchive(version: 1, channel: -100, bot: 2,
                                      payload: Store.IndexExport(items: [mixed], folders: []))
            let restored = multi.boundPayload().items[0]
            precondition(restored.botId == "2" && restored.parts?.compactMap { $0.botId } == ["2", "3"])
            precondition(restored.livePhoto?.botId == "2" && restored.livePhoto?.parts?.compactMap { $0.botId } == ["3", "2"])
            precondition(multi.payload.items[0] == mixed)
            let info = #"{"id":-100,"pinned_message":{"message_id":17,"document":{"file_id":"fixture","file_name":"CloudVault-100.cvbackup"}}}"#
            fixtureDocuments = ["chat": Data(info.utf8), "index": bytes]
            if args.contains("-OlderBackup") {
                let activeKey = try! BackupKeyMode.automatic.resolve(manual: nil, token: "test-only", channel: -100, bot: 1)
                fixtureDocuments["older"] = try! IndexCipher.seal(JSONEncoder().encode(archive), using: activeKey)
            }
            if args.contains("-LocalRecoveryFiles") {
                var older = original
                older.exportedAt = original.exportedAt.addingTimeInterval(-60)
                let root = FileManager.default.temporaryDirectory
                let files = ["bad.json", "latest.json", "old.json"].map { root.appendingPathComponent($0) }
                try! Data("{}".utf8).write(to: files[0])
                try! json.write(to: files[1])
                try! JSONEncoder().encode(older).write(to: files[2])
                fixtureDocuments["urls"] = try! JSONEncoder().encode(files)
            }
            isConnected = true
            return
        }
        let colors: [UIColor] = [.systemIndigo, .systemOrange, .systemTeal, .systemGray, .systemYellow, .black]
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 96))
        let posters = colors.map { color in
            renderer.image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
                UIColor.white.withAlphaComponent(0.36).setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 30, y: 15, width: 80, height: 80))
            }
        }
        if let clip = StreamFixture.movie {
            // Start with a clean preference without overriding taps via the argument domain.
            UserDefaults.standard.removeObject(forKey: "stream.showBuffer")
            var video = VaultItem(fileName: "Streaming.mp4", kind: .video, status: .done, createdAt: Date())
            video.fileSize = Int64(clip.count)
            ThumbnailImageCache.store(posters[0], for: video.id)
            items = [video]
            isConnected = true
            return
        }
        if let encoded = ProcessInfo.processInfo.environment["TEST_MOTION"],
           let clip = Data(base64Encoded: encoded), let still = posters[0].jpegData(compressionQuality: 0.9) {
            func hash(_ data: Data) -> String {
                SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            }
            // No PHAsset or iCloud access. The two files deliberately lack matching
            // Live Photo metadata so recovery must offer the separate motion clip.
            fixtureDocuments = ["still": still, "motion": clip]
            var photo = VaultItem(fileName: "Pemulihan.jpg", kind: .photo, status: .done, createdAt: Date())
            photo.metadata = MediaMetadata(pixelWidth: 96, pixelHeight: 96, formatName: "JPEG",
                deviceMake: "Apple", deviceModel: "iPhone 15", lensModel: "Kamera belakang",
                focalLengthMM: 5.96, focalLength35MM: 52, aperture: 1.6, iso: 80,
                shutterSeconds: 1.0 / 14, exposureBiasEV: 0, flashFired: true, captureDate: Date())
            photo.status = .waiting
            photo.fileSize = Int64(still.count + clip.count)
            photo.sha256 = hash(still)
            photo.livePhoto = LivePhotoComponent(fileName: "Pemulihan.mp4", fileSize: Int64(clip.count),
                                                sha256: hash(clip))
            photo.fileName = "Menyiapkan.jpg"
            items = [photo]
            // Simulate an out-of-order response after relaunch and a duplicate
            // completion. Only the final missing component may finish this item.
            func receipt(_ paired: Bool, _ bytes: Data, _ id: String) -> UploadReceipt {
                let ticket = UploadTicket(item: photo.id, channel: channelId, index: 0,
                    paired: paired, size: Int64(bytes.count), bot: paired ? "b" : "a",
                    username: nil, fingerprint: hash(bytes), body: "", wifiOnly: true)
                return UploadReceipt(ticket: ticket, message: paired ? 2 : 1, file: id, thumbnail: nil)
            }
            let motion = receipt(true, clip, "motion")
            applyReceipt(motion)
            applyReceipt(motion)
            precondition(items[0].status == .waiting && items[0].livePhoto?.parts?.count == 1)
            applyReceipt(receipt(false, still, "still"))
            precondition(items[0].status == .done && items[0].livePhoto?.botId == "b" && items[0].botId == "a")
            // Start without a Photos asset, local files, or Telegram thumbnail.
            // The UI test can open Pemulihan.jpg only after the disk round trip.
            Task { @MainActor in
                let loaded = await self.posters.load(self.items[0], store: self)
                precondition(loaded != nil && self.items[0].thumbnailName != nil)
                precondition(self.items[0].downloadedName == nil && self.items[0].livePhoto?.downloadedName == nil)
                ThumbnailImageCache.clear()
                let fromDisk = await self.posters.load(self.items[0], store: self)
                precondition(fromDisk != nil)
                let jpeg = ThumbnailMaker.telegramJPEG(for: photo.id)!
                let cg = UIImage(data: jpeg)!.cgImage!
                precondition(max(cg.width, cg.height) <= 320 && jpeg.count < 200_000)
                let url = LocalFiles.thumbsDir.appendingPathComponent(self.items[0].thumbnailName!)
                let body = try! TelegramAPI(token: "fixture").prepareDocument(
                    sourceURL: url, offset: 0, length: 1, fileName: "test.part001of2",
                    chatId: "fixture", caption: "Test", thumbnail: jpeg)
                defer { body.cleanup() }
                let bytes = try! Data(contentsOf: body.bodyURL)
                precondition(bytes.range(of: jpeg) != nil)
                self.items[0].fileName = "Pemulihan.jpg"
            }
            isConnected = true
            return
        }
        items = (0..<180).map { i in
            let date = Date(timeIntervalSince1970: 1_785_000_000 - Double(i / 12) * 86400)
            let item = VaultItem(fileName: "Contoh \(i).jpg", kind: .photo, status: .done, createdAt: date)
            ThumbnailImageCache.store(posters[i % posters.count], for: item.id)
            return item
        }
        isConnected = true
    }
}
#endif

struct PrivacyCurtain: View {
    @Environment(\.scenePhase) private var phase
    var body: some View {
        if phase != .active { cover }
    }

    private var cover: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "cloud.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.blue)
                Text("CloudVault Fork")
                    .font(.headline)
            }
        }
    }
}
