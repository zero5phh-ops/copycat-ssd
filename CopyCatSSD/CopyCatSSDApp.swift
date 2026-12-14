import SwiftUI

@main
struct CopyCatSSDApp: App {
    @StateObject private var drive = DriveFolder()
    @StateObject private var engine = BackupEngine()
    @StateObject private var library = LibraryStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(drive)
                .environmentObject(engine)
                .environmentObject(library)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var drive: DriveFolder
    @EnvironmentObject private var engine: BackupEngine
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.scenePhase) private var scenePhase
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
        .onReceive(poll) { _ in
            guard engine.phase == .idle else { return }
            let was = drive.isAvailable
            drive.refresh()
            if was != drive.isAvailable { driveChanged() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, engine.phase == .idle {
                drive.refresh()
                driveChanged()
            }
        }
        .onChange(of: engine.phase) { _, phase in
            if phase == .idle { Task { await library.reload(root: drive.availableURL) } }
        }
        .task { driveChanged() }
    }

    private func driveChanged() {
        engine.refreshCounts(root: drive.availableURL)
        Task { await library.reload(root: drive.availableURL) }
    }
}
