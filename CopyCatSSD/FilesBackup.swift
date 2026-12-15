import Foundation
import UIKit

/// Folders from the Files app (On My iPhone, iCloud Drive, other providers) that the user
/// picked once; every Start Backup copies what is new or changed into `<account>/Files/<name>/`.
/// Nothing is ever deleted on the SSD: a file deleted on the phone stays, and a file that
/// changed keeps its older copy in `Files/_Earlier versions/`.
@MainActor
final class FilesBackup: ObservableObject {
    struct Source: Codable, Identifiable, Hashable {
        var id = UUID()
        var name: String          // folder name on the SSD (unique)
        var place: String         // "iCloud Drive", "On My iPhone"… for display
        var bookmark: Data
    }

    enum Phase: Equatable { case idle, scanning, copying, stopping }

    @Published private(set) var sources: [Source] = []
    @Published private(set) var phase = Phase.idle
    @Published private(set) var total = 0
    @Published private(set) var done = 0
    @Published private(set) var current = ""
    @Published private(set) var bytes: Int64 = 0
    private var stopRequested = false

    static let shared = FilesBackup()
    private let key = "filesSources"
    static let earlier = "_Earlier versions"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([Source].self, from: data) { sources = list }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(sources), forKey: key)
    }

    func add(_ picked: URL) throws {
        let ok = picked.startAccessingSecurityScopedResource()
        defer { if ok { picked.stopAccessingSecurityScopedResource() } }
        let data = try picked.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        if sources.contains(where: { $0.bookmark == data }) { return }
        var name = ShareFiles.clean(picked.lastPathComponent)
        if name == Self.earlier { name += " 2" }
        var n = 2
        let base = name
        while sources.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { name = "\(base) \(n)"; n += 1 }
        sources.append(Source(name: name, place: Self.place(of: picked), bookmark: data))
        save()
    }

    func remove(_ s: Source) {
        sources.removeAll { $0.id == s.id }
        save()
    }

    func stop() { if phase != .idle { stopRequested = true; phase = .stopping } }

    static func place(of url: URL) -> String {
        let p = url.path
        if p.contains("/Mobile Documents/") { return "iCloud Drive" }
        if p.contains("/File Provider Storage/") || p.contains("/Containers/Shared/AppGroup/") && p.contains("File Provider") { return String(localized: "我的 iPhone") }
        if let vol = try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName, !vol.isEmpty { return vol }
        return String(localized: "文件")
    }

    // MARK: Running

    private struct Item { let src: URL; let rel: String; let size: Int64; let date: Date; let cloud: Bool }

    /// Copies every picked folder; returns one line per folder for the backup page.
    func run(root: URL) async -> [String] {
        guard !sources.isEmpty, phase == .idle else { return [] }
        stopRequested = false
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false; phase = .idle; current = "" }
        var lines: [String] = []
        for source in sources {
            if stopRequested { break }
            lines.append(await copy(source, root: root))
        }
        if stopRequested { lines.append(String(localized: "⏹ 文件备份已停止，下次会接着做")) }
        return lines
    }

    private func copy(_ source: Source, root: URL) async -> String {
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: source.bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return String(localized: "❌ 「\(source.name)」找不到了，请在「一起备份」里重新添加")
        }
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        if stale, let fresh = try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil),
           let i = sources.firstIndex(where: { $0.id == source.id }) {
            sources[i].bookmark = fresh; save()
        }
        phase = .scanning
        current = source.name
        let dest = root.appendingPathComponent("Files", isDirectory: true).appendingPathComponent(source.name, isDirectory: true)
        let earlier = root.appendingPathComponent("Files", isDirectory: true).appendingPathComponent(Self.earlier, isDirectory: true)
            .appendingPathComponent(source.name, isDirectory: true)

        let items = await Task.detached(priority: .userInitiated) { Self.list(folder) }.value
        guard let items else { return String(localized: "❌ 「\(source.name)」读不到，请在「一起备份」里重新添加") }
        let todo = await Task.detached(priority: .userInitiated) { items.filter { Self.needsCopy($0, dest: dest) } }.value
        if todo.isEmpty { return String(localized: "✅ 文件「\(source.name)」\(items.count) 个，都备份过了") }

        phase = .copying
        total = todo.count
        done = 0
        bytes = 0
        var failed = 0
        for item in todo {
            if stopRequested { break }
            current = item.rel
            let result = await Task.detached(priority: .userInitiated) { () -> Int64? in
                Self.copyOne(item, dest: dest, earlier: earlier)
            }.value
            if let n = result { bytes += n } else { failed += 1 }
            done += 1
        }
        let copied = done - failed
        if failed > 0 { return String(localized: "⚠️ 文件「\(source.name)」新存 \(copied) 个，\(failed) 个失败（下次会再试）") }
        return String(localized: "✅ 文件「\(source.name)」新存 \(copied) 个（\(formatBytes(bytes))）")
    }

    // MARK: File work (off the main thread)

    private nonisolated static let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey,
                                                            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]

    /// Every file under the folder (packages such as .pages count as one item and are copied whole).
    private nonisolated static func list(_ folder: URL) -> [Item]? {
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: []) else { return nil }
        var out: [Item] = []
        let base = folder.standardizedFileURL.path
        for case let url as URL in e {
            let name = url.lastPathComponent
            let v = try? url.resourceValues(forKeys: Set(keys))
            if v?.isPackage == true { e.skipDescendants() }
            if v?.isDirectory == true && v?.isPackage != true { continue }
            if name == ".DS_Store" || name.hasPrefix("._") { continue }
            // Older iCloud placeholders: ".Report.pdf.icloud" stands for "Report.pdf".
            var src = url
            var rel = String(url.standardizedFileURL.path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            var cloud = v?.isUbiquitousItem == true && v?.ubiquitousItemDownloadingStatus != .current
            if name.hasPrefix(".") && name.hasSuffix(".icloud") {
                let real = String(name.dropFirst().dropLast(7))
                src = url.deletingLastPathComponent().appendingPathComponent(real)
                rel = (rel as NSString).deletingLastPathComponent
                rel = rel.isEmpty ? real : rel + "/" + real
                cloud = true
            } else if name.hasPrefix(".") {
                continue
            }
            out.append(Item(src: src, rel: rel, size: Int64(v?.fileSize ?? 0), date: v?.contentModificationDate ?? .distantPast, cloud: cloud))
        }
        return out
    }

    /// Already on the SSD = same modification date (and same size when the phone knows it).
    private nonisolated static func needsCopy(_ item: Item, dest: URL) -> Bool {
        let target = dest.appendingPathComponent(item.rel)
        guard let v = try? target.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isDirectoryKey]) else { return true }
        let sameDate = abs((v.contentModificationDate ?? .distantPast).timeIntervalSince(item.date)) < 2
        let sameSize = item.cloud || item.size == 0 || Int64(v.fileSize ?? -1) == item.size
        return !(sameDate && sameSize)
    }

    /// Copies one file (downloading it from iCloud first if needed); returns bytes written.
    private nonisolated static func copyOne(_ item: Item, dest: URL, earlier: URL) -> Int64? {
        let fm = FileManager.default
        let target = dest.appendingPathComponent(item.rel)
        var result: Int64?
        var coordErr: NSError?
        // A coordinated read makes iCloud Drive / other providers download the file first.
        NSFileCoordinator().coordinate(readingItemAt: item.src, options: [.withoutChanges], error: &coordErr) { src in
            do {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                // Keep the version that is already on the SSD.
                if fm.fileExists(atPath: target.path) {
                    let f = DateFormatter()
                    f.locale = Locale(identifier: "en_US_POSIX")
                    f.dateFormat = "yyyy-MM-dd HHmm"
                    let stamp = f.string(from: (try? target.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date())
                    let ext = target.pathExtension
                    let stem = target.deletingPathExtension().lastPathComponent
                    let relDir = (item.rel as NSString).deletingLastPathComponent
                    let keepDir = relDir.isEmpty ? earlier : earlier.appendingPathComponent(relDir, isDirectory: true)
                    try fm.createDirectory(at: keepDir, withIntermediateDirectories: true)
                    var keep = keepDir.appendingPathComponent("\(stem) (\(stamp))" + (ext.isEmpty ? "" : ".\(ext)"))
                    var n = 2
                    while fm.fileExists(atPath: keep.path) {
                        keep = keepDir.appendingPathComponent("\(stem) (\(stamp)) \(n)" + (ext.isEmpty ? "" : ".\(ext)")); n += 1
                    }
                    try fm.moveItem(at: target, to: keep)
                }
                let tmp = target.deletingLastPathComponent().appendingPathComponent(".copying-\(UUID().uuidString)")
                try fm.copyItem(at: src, to: tmp)
                try fm.moveItem(at: tmp, to: target)
                let v = try? src.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                if let d = v?.contentModificationDate { try? fm.setAttributes([.modificationDate: d], ofItemAtPath: target.path) }
                try? fm.setAttributes([.posixPermissions: 0o666], ofItemAtPath: target.path)
                result = Int64(v?.fileSize ?? 0)
            } catch {
                result = nil
            }
        }
        return coordErr == nil ? result : nil
    }
}
