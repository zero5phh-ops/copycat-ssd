import ImageIO
import QuickLook
import SwiftUI

/// Notes shared into CopyCat SSD (Accounts/<name>/Notes/): a .txt, or a folder with
/// note.txt and the pictures/files that came with it.
struct NotesBrowser: View {
    let root: URL
    @State private var notes: [Note] = []
    @State private var loading = true
    @State private var query = ""

    struct Note: Identifiable, Hashable {
        let id: URL
        let title: String
        let date: Date
        let text: String
        let attachments: [URL]

        var images: [URL] { attachments.filter { ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp"].contains($0.pathExtension.lowercased()) } }
        var others: [URL] { attachments.filter { !images.contains($0) } }
    }

    static func entries(in root: URL) -> [URL] {
        let dir = root.appendingPathComponent("Notes", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? [])
    }

    /// "2026-12-14 1547 Shopping list" → (date, "Shopping list"), as the share extension names them.
    nonisolated static func split(_ name: String) -> (Date?, String) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmm"
        if name.count > 16, let d = f.date(from: String(name.prefix(15))) {
            return (d, String(name.dropFirst(16)))
        }
        return (nil, name)
    }

    nonisolated static func load(_ urls: [URL]) -> [Note] {
        urls.compactMap { url -> Note? in
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let base = isDir || url.pathExtension.lowercased() == "txt" ? (isDir ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent) : url.lastPathComponent
            let (stamp, title) = split(base)
            let date = stamp ?? ExtrasImporter.modified(url)
            if isDir {
                let files = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                let textURL = files.first { $0.lastPathComponent == "note.txt" }
                let text = textURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                return Note(id: url, title: title, date: date, text: text, attachments: files.filter { $0 != textURL })
            }
            if url.pathExtension.lowercased() == "txt" {
                return Note(id: url, title: title, date: date, text: (try? String(contentsOf: url, encoding: .utf8)) ?? "", attachments: [])
            }
            return Note(id: url, title: title, date: date, text: "", attachments: [url])
        }
        .sorted { $0.date > $1.date }
    }

    private var shown: [Note] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return notes }
        return notes.filter { $0.title.localizedStandardContains(q) || $0.text.localizedStandardContains(q) }
    }

    var body: some View {
        List {
            if notes.isEmpty && !loading {
                Section {
                    Text("还没有笔记。在「备忘录」打开一条笔记 → 分享 → 选「CopyCat SSD」，就会存到 SSD，在这里看得到。")
                        .font(.subheadline).foregroundStyle(Theme.sub)
                }
            }
            if loading { HStack { ProgressView(); Text("正在读取 SSD…").foregroundStyle(Theme.sub) } }
            ForEach(shown) { note in
                NavigationLink(value: note) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(note.title).foregroundStyle(Theme.ink).lineLimit(1)
                        HStack(spacing: 6) {
                            Text(appDate(note.date, time: true))
                            if !note.attachments.isEmpty { Label("\(note.attachments.count)", systemImage: "paperclip").labelStyle(.titleAndIcon) }
                        }
                        .font(.caption).foregroundStyle(Theme.sub)
                        let snippet = note.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                        if !snippet.isEmpty { Text(snippet).font(.caption).foregroundStyle(Theme.sub).lineLimit(2) }
                    }
                }
            }
        }
        .navigationTitle(Text("笔记"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .searchable(text: $query, prompt: Text("搜索笔记"))
        .navigationDestination(for: Note.self) { NoteDetail(note: $0) }
        .task {
            let urls = Self.entries(in: root)
            notes = await Task.detached(priority: .userInitiated) { Self.load(urls) }.value
            loading = false
        }
    }
}

struct NoteDetail: View {
    let note: NotesBrowser.Note
    @State private var share: ShareItems?
    @State private var toast: String?
    @State private var preview: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(appDate(note.date, time: true)).font(.caption).foregroundStyle(Theme.sub)
                if !note.text.isEmpty {
                    Text(note.text).font(.body).foregroundStyle(Theme.ink).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(note.images, id: \.self) { url in
                    NoteImage(url: url).onTapGesture { preview = url }
                }
                ForEach(note.others, id: \.self) { url in
                    Button { preview = url } label: {
                        Label(url.lastPathComponent, systemImage: "doc")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                Text("「存回备忘录」会打开分享选单，在里面选「备忘录」。iPhone 不允许 app 直接写进备忘录。")
                    .font(.caption).foregroundStyle(Theme.sub)
            }
            .padding(18)
        }
        .background(Theme.bg)
        .navigationTitle(Text(note.title))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            ItemActions(restoreTitle: "存回备忘录", share: doShare) { doShare() }
        }
        .sheet(item: $share) { ActivitySheet(items: $0.items).presentationDetents([.medium, .large]) }
        .quickLookPreview($preview, in: note.attachments)
        .toast($toast)
    }

    private func doShare() {
        var items: [Any] = []
        if !note.text.isEmpty { items.append(note.text) }
        // Pictures go as images so Notes puts them inside the note, not as file attachments.
        for url in note.images {
            if let img = UIImage(contentsOfFile: url.path) { items.append(img) } else { items.append(url) }
        }
        items.append(contentsOf: note.others as [Any])
        if items.isEmpty { items = [note.title] }
        share = ShareItems(items: items)
    }
}

private struct NoteImage: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 12).fill(Theme.track).frame(height: 200)
            }
        }
        .task {
            let u = url
            image = await Task.detached { () -> UIImage? in
                guard let src = CGImageSourceCreateWithURL(u as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                             kCGImageSourceCreateThumbnailWithTransform: true,
                                             kCGImageSourceThumbnailMaxPixelSize: 1400]
                return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary).map(UIImage.init(cgImage:))
            }.value
        }
    }
}
