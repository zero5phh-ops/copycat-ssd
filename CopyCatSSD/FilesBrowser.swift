import QuickLook
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// One folder of `<account>/Files/` on the SSD.
struct FileFolder: Hashable {
    let url: URL
    let title: String
}

/// Browse the Files-app folders backed up to the SSD: open, share, or save a copy back to the phone.
struct FilesBrowser: View {
    let folder: FileFolder
    @State private var entries: [Entry] = []
    @State private var loading = true
    @State private var query = ""
    @State private var hits: [Entry] = []
    @State private var preview: URL?
    @State private var share: ShareItems?
    @State private var exporting: ExportTarget?

    struct Entry: Identifiable, Hashable {
        var id: URL { url }
        let url: URL
        let isFolder: Bool
        let size: Int64
        let date: Date
        let rel: String       // path below this folder, for search results
    }

    static func root(_ account: URL) -> URL { account.appendingPathComponent("Files", isDirectory: true) }

    nonisolated static func list(_ dir: URL) -> [Entry] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { u in
            let v = try? u.resourceValues(forKeys: Set(keys))
            let isFolder = v?.isDirectory == true && v?.isPackage != true
            return Entry(url: u, isFolder: isFolder, size: Int64(v?.fileSize ?? 0), date: v?.contentModificationDate ?? .distantPast, rel: u.lastPathComponent)
        }
        .sorted {
            // Folders first, "_Earlier versions" last, then by name.
            let a = ($0.url.lastPathComponent == FilesBackup.earlier ? 2 : $0.isFolder ? 0 : 1)
            let b = ($1.url.lastPathComponent == FilesBackup.earlier ? 2 : $1.isFolder ? 0 : 1)
            return a != b ? a < b : $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }

    nonisolated static func search(_ dir: URL, _ q: String) -> [Entry] {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [Entry] = []
        let base = dir.standardizedFileURL.path
        for case let u as URL in e where u.lastPathComponent.localizedStandardContains(q) {
            let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            out.append(Entry(url: u, isFolder: v?.isDirectory == true, size: Int64(v?.fileSize ?? 0), date: v?.contentModificationDate ?? .distantPast,
                             rel: String(u.standardizedFileURL.path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))))
            if out.count >= 300 { break }
        }
        return out
    }

    private var shown: [Entry] { query.trimmingCharacters(in: .whitespaces).isEmpty ? entries : hits }

    var body: some View {
        List {
            if !loading && entries.isEmpty {
                Text(folder.title == String(localized: "文件")
                     ? "还没有备份文件。到「备份」页 →「一起备份」→「添加资料夹」，选「我的 iPhone」里的 Downloads 或 iCloud 云盘，再按开始备份。"
                     : "这个资料夹是空的。")
                    .font(.subheadline).foregroundStyle(Theme.sub)
            }
            if loading { HStack { ProgressView(); Text("正在读取 SSD…").foregroundStyle(Theme.sub) } }
            ForEach(shown) { entry in
                if entry.isFolder {
                    NavigationLink(value: FileFolder(url: entry.url, title: title(entry.url))) { row(entry) }
                        .contextMenu { actions(entry) }
                } else {
                    Button { preview = entry.url } label: { row(entry) }
                        .contextMenu { actions(entry) }
                        .swipeActions { actions(entry) }
                }
            }
        }
        .navigationTitle(Text(folder.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .searchable(text: $query, prompt: Text("搜索文件名"))
        .navigationDestination(for: FileFolder.self) { FilesBrowser(folder: $0) }
        .quickLookPreview($preview, in: shown.filter { !$0.isFolder }.map(\.url))
        .sheet(item: $share) { ActivitySheet(items: $0.items).presentationDetents([.medium, .large]) }
        .sheet(item: $exporting) { t in ExportPicker(url: t.url).ignoresSafeArea() }
        .task {
            let dir = folder.url
            entries = await Task.detached(priority: .userInitiated) { Self.list(dir) }.value
            loading = false
        }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { hits = []; return }
            try? await Task.sleep(for: .milliseconds(250))
            let dir = folder.url
            hits = await Task.detached(priority: .userInitiated) { Self.search(dir, q) }.value
        }
    }

    private func title(_ url: URL) -> String {
        url.lastPathComponent == FilesBackup.earlier ? String(localized: "旧版本") : url.lastPathComponent
    }

    private func row(_ e: Entry) -> some View {
        HStack(spacing: 12) {
            FileIcon(url: e.url, isFolder: e.isFolder)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.isFolder ? title(e.url) : e.url.lastPathComponent).foregroundStyle(Theme.ink).lineLimit(2)
                let sub = query.isEmpty
                    ? (e.isFolder ? "" : formatBytes(e.size) + " · " + e.date.formatted(date: .abbreviated, time: .shortened))
                    : e.rel
                if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(Theme.sub).lineLimit(1).truncationMode(.middle) }
            }
        }
    }

    @ViewBuilder
    private func actions(_ e: Entry) -> some View {
        Button { share = ShareItems(items: [e.url]) } label: { Label("分享", systemImage: "square.and.arrow.up") }
            .tint(Theme.orange)
        Button { exporting = ExportTarget(url: e.url) } label: { Label("存到手机「文件」", systemImage: "arrow.uturn.backward") }
            .tint(.blue)
    }
}

struct ExportTarget: Identifiable { let id = UUID(); let url: URL }

/// "Save a copy to…": the system Files picker, copying (never moving) from the SSD.
struct ExportPicker: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
}

private struct FileIcon: View {
    let url: URL
    let isFolder: Bool
    @State private var thumb: UIImage?

    var body: some View {
        Group {
            if isFolder {
                Image(systemName: url.lastPathComponent == FilesBackup.earlier ? "clock.arrow.circlepath" : "folder.fill")
                    .font(.system(size: 22)).foregroundStyle(Theme.orange)
            } else if let thumb {
                Image(uiImage: thumb).resizable().scaledToFill()
            } else {
                Image(systemName: "doc").font(.system(size: 22)).foregroundStyle(Theme.sub)
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task {
            guard !isFolder else { return }
            let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 80, height: 80), scale: 2, representationTypes: .all)
            thumb = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req).uiImage
        }
    }
}
