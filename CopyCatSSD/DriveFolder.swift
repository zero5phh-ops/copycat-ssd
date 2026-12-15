import Foundation

/// The backup folder on the SSD, remembered as a security-scoped bookmark so the
/// user only picks it once. When the drive is unplugged the bookmark cannot be
/// resolved (or the folder is missing) and `isAvailable` turns false.
@MainActor
final class DriveFolder: ObservableObject {
    @Published private(set) var url: URL?
    @Published private(set) var isAvailable = false
    @Published private(set) var freeBytes: Int64?
    @Published private(set) var totalBytes: Int64?
    @Published private(set) var folderName: String?
    @Published private(set) var volumeName: String?

    private let bookmarkKey = "driveBookmark"
    private let folderKey = "driveFolderName"
    private let volumeKey = "driveVolumeName"
    private var accessing: URL?

    var hasChosenFolder: Bool { Self.demo || UserDefaults.standard.data(forKey: bookmarkKey) != nil }

    /// The folder URL, only while the drive is plugged in.
    var availableURL: URL? { isAvailable ? url : nil }

    init() {
        folderName = UserDefaults.standard.string(forKey: folderKey)
        volumeName = UserDefaults.standard.string(forKey: volumeKey)
        refresh()
    }

    func choose(_ picked: URL) throws {
        let ok = picked.startAccessingSecurityScopedResource()
        defer { if ok { picked.stopAccessingSecurityScopedResource() } }
        let data = try picked.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
        SharedInbox.setDrive(bookmark: data)
        UserDefaults.standard.set(picked.lastPathComponent, forKey: folderKey)
        let vol = try? picked.resourceValues(forKeys: [.volumeNameKey]).volumeName
        UserDefaults.standard.set(vol, forKey: volumeKey)
        folderName = picked.lastPathComponent
        volumeName = vol
        refresh()
    }

    /// `-demoDrive` (simulator screenshots): a folder inside the app stands in for the SSD.
    static let demo = ProcessInfo.processInfo.arguments.contains("-demoDrive")

    func refresh() {
        stopAccess()
        if Self.demo {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let folder = docs.appendingPathComponent("iPhone 备份", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            url = folder
            folderName = String(localized: "iPhone 备份")
            volumeName = "Samsung T7"
            isAvailable = true
            freeBytes = 612_000_000_000
            totalBytes = 1_000_000_000_000
            return
        }
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
            url = nil
            isAvailable = false
            freeBytes = nil
            return
        }
        var stale = false
        guard let resolved = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            isAvailable = false
            freeBytes = nil
            return
        }
        url = resolved
        if resolved.startAccessingSecurityScopedResource() { accessing = resolved }
        var isDir: ObjCBool = false
        isAvailable = FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir) && isDir.boolValue
        if isAvailable {
            if stale, let fresh = try? resolved.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(fresh, forKey: bookmarkKey)
            }
            SharedInbox.setDrive(bookmark: UserDefaults.standard.data(forKey: bookmarkKey))
            let vals = try? resolved.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
            freeBytes = vals?.volumeAvailableCapacity.map(Int64.init)
            totalBytes = vals?.volumeTotalCapacity.map(Int64.init)
        } else {
            freeBytes = nil
            totalBytes = nil
        }
    }

    private func stopAccess() {
        accessing?.stopAccessingSecurityScopedResource()
        accessing = nil
    }
}
