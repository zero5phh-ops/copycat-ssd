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
    @State private var tab = ProcessInfo.processInfo.arguments.contains("-albumTab") ? 1 : 0

    private let poll = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        TabView(selection: $tab) {
            BackupView()
                .tabItem { Label("备份", systemImage: "arrow.down.to.line") }
                .tag(0)
            GalleryView()
                .tabItem { Label("相簿", systemImage: "photo.on.rectangle") }
                .tag(1)
        }
        .tint(Theme.orange)
        .preferredColorScheme(.light)
        .toast($inboxToast)
        .onReceive(poll) { _ in
            guard engine.phase == .idle else { return }
            let was = drive.isAvailable
            drive.refresh()
            if was != drive.isAvailable { driveChanged() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app locks every album again.
            if phase == .background { accounts.lockAll() }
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
            driveChanged()
        }
    }

    private func driveChanged() {
        accounts.load(root: drive.availableURL)
        if let root = drive.availableURL {
            let moved = SharedInbox.flush(root: root, myFolder: accounts.me?.folder)
            if moved > 0 { inboxToast = String(localized: "已把分享的 \(moved) 条笔记存进 SSD") }
        }
        engine.refreshCounts(root: accounts.myFolder)
        Task { await library.reload(root: accounts.viewingFolder) }
    }
}
