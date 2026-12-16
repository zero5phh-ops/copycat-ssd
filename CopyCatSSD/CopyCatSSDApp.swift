import SwiftUI

@main
struct CopyCatSSDApp: App {
    @StateObject private var drive = DriveFolder()
    @StateObject private var engine = BackupEngine()
    @StateObject private var library = LibraryStore()
    @StateObject private var accounts = AccountStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(drive)
                .environmentObject(engine)
                .environmentObject(library)
                .environmentObject(accounts)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var drive: DriveFolder
    @EnvironmentObject private var engine: BackupEngine
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var inboxToast: String?
    @State private var tab = ProcessInfo.processInfo.arguments.contains("-albumTab") ? 1
        : ProcessInfo.processInfo.arguments.contains("-whatsappTab") ? 2
        : ProcessInfo.processInfo.arguments.contains("-dataTab") ? 3 : 0

    private let poll = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        TabView(selection: $tab) {
            BackupView()
                .tabItem { Label("备份", systemImage: "arrow.down.to.line") }
                .tag(0)
            GalleryView()
                .tabItem { Label("相簿", systemImage: "photo.on.rectangle") }
                .tag(1)
            DataView()
                .tabItem { Label("资料", systemImage: "tray.full") }
                .tag(3)
            WhatsAppView()
                .tabItem { Label("聊天", systemImage: "bubble.left.and.bubble.right") }
                .tag(2)
        }
        .tint(Theme.orange)
        .preferredColorScheme(.light)
        .toast($inboxToast)
        .passwordTransfer()
        .onReceive(poll) { _ in
            guard engine.phase == .idle else { return }
            let was = drive.isAvailable
            drive.refresh()
            if was != drive.isAvailable { driveChanged() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app locks every album again.
            if phase == .background { accounts.lockAll(); Vault.shared.lockAll() }
            if phase == .active { accounts.refreshBiometry() }
            if phase == .active, engine.phase == .idle {
                drive.refresh()
                driveChanged()
            }
        }
        .onChange(of: engine.phase) { _, phase in
            if phase == .idle { Task { await library.reload(root: accounts.viewingFolder) } }
        }
        .onChange(of: accounts.viewingFolder) { _, folder in
            Task { await library.reload(root: folder) }
        }
        .onChange(of: accounts.myFolder) { _, folder in
            engine.refreshCounts(root: folder)
        }
        .task {
            accounts.refreshBiometry()
            #if DEBUG
            Self.debugShareWhatsApp()
            #endif
            driveChanged()
        }
    }

    #if DEBUG
    /// `-shareWhatsApp <file>` (WhatsApp .zip/.txt or LINE .txt) (simulator tests): the share extension's path when the
    /// SSD can't be reached from it — unzip into the inbox — so the flush below moves it.
    private static func debugShareWhatsApp() {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-shareWhatsApp"), a.indices.contains(i + 1),
              let inbox = SharedInbox.inbox else { return }
        let file = URL(fileURLWithPath: a[i + 1])
        let tmp = FileManager.default.temporaryDirectory
        guard let staged = (try? LineArchive.stage(files: [file], texts: [], in: tmp)) ?? (try? WhatsAppArchive.stage(files: [file], in: tmp)) else { print("shareWhatsApp: not a chat"); return }
        let owner = SharedInbox.defaults?.string(forKey: "myFolder") ?? "_"
        let dest = inbox.appendingPathComponent(owner).appendingPathComponent(staged.app.rawValue).appendingPathComponent(staged.name)
        let merged = try? WhatsAppArchive.merge(staged.folder, into: dest)
        try? FileManager.default.removeItem(at: staged.folder)
        print("shareWhatsApp: \(staged.name) \(staged.messages) messages, \(staged.media) media, added \(merged?.added ?? -1)")
    }
    #endif

    private func driveChanged() {
        accounts.load(root: drive.availableURL)
        if let root = drive.availableURL {
            // Off the main thread: a big WhatsApp export can take a while to copy, and a
            // frozen app on return from the background gets killed by iOS.
            let me = accounts.me?.folder
            Task {
                let moved = await Task.detached(priority: .userInitiated) { SharedInbox.flush(root: root, myFolder: me) }.value
                if moved > 0 { inboxToast = String(localized: "已把分享的 \(moved) 项存进 SSD") }
            }
        }
        engine.refreshCounts(root: accounts.myFolder)
        Task { await library.reload(root: accounts.viewingFolder) }
    }
}
