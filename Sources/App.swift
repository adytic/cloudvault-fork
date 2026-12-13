import SwiftUI
import LocalAuthentication

@main
struct CloudVaultForkApp: App {
    @StateObject private var store = Store.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        BackgroundScheduler.register()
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
                        BackgroundScheduler.schedule()
                    }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0
    @State private var isLocked = false
    @State private var isAuthenticating = false
    @State private var lockMessage: String?

    var body: some View {
        ZStack {
            Group {
                if store.isConnected {
                    TabView(selection: $tab) {
                        GalleryView(tab: $tab)
                            .toolbar(.hidden, for: .tabBar)
                            .tabItem { Label("Galeri", systemImage: "photo.on.rectangle.angled") }.tag(0)
                        FileManagerView()
                            .tabItem { Label("File", systemImage: "folder") }.tag(1)
                        TransferView()
                            .tabItem { Label("Transfer", systemImage: "arrow.up.arrow.down.circle") }.tag(2)
                            .badge(store.waitingCount + store.activeDownloadCount
                                   + store.failedDownloadCount)
                        SettingsView()
                            .tabItem { Label("Pengaturan", systemImage: "gearshape") }.tag(3)
                    }
                } else {
                    SetupView()
                }
            }

            // Layar privasi: isi app tidak terlihat di app switcher.
            if scenePhase != .active && !isAuthenticating {
                privacyCover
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

    private var privacyCover: some View {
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
