import SwiftUI

/// Deleting from the album, in two steps like the Photos app: a deleted photo moves to
/// `<account>/Recently Deleted/Photos/YYYY/MM/` on the SSD and can be put back. Only
/// "Delete Permanently" in that list removes the file, and nothing is ever emptied by itself.
enum PhotoTrash {
    static let folder = "Recently Deleted"

    static func root(_ account: URL) -> URL { account.appendingPathComponent(folder, isDirectory: true) }

    static func delete(_ items: [LibItem], account: URL) async -> Int {
        await run(items) { try move($0, under: root(account)) }
    }

    static func putBack(_ items: [LibItem], account: URL) async -> Int {
        await run(items) { try move($0, under: account) }
    }

    /// The only place in the app that removes a photo from the SSD.
    static func erase(_ items: [LibItem], account: URL) async -> Int {
        let trash = root(account).standardizedFileURL.path + "/"
        return await run(items) { item in
            guard item.url.standardizedFileURL.path.hasPrefix(trash) else { throw CocoaError(.fileWriteNoPermission) }
            if let live = item.liveURL, FileManager.default.fileExists(atPath: live.path) { try FileManager.default.removeItem(at: live) }
            try FileManager.default.removeItem(at: item.url)
        }
    }

    /// Returns how many worked; one that fails stays where it was.
    private static func run(_ items: [LibItem], _ work: @escaping @Sendable (LibItem) throws -> Void) async -> Int {
        await Task.detached(priority: .userInitiated) {
            items.reduce(0) { n, item in (try? work(item)) == nil ? n : n + 1 }
        }.value
    }

    /// Moves the photo, with its Live Photo video, to the same month folder under `base`.
    /// If the name is taken there, both files get the same new name so they stay a pair.
    private static func move(_ item: LibItem, under base: URL) throws {
        let fm = FileManager.default
        let dir = base.appendingPathComponent(item.id).deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let files = [item.url] + (item.liveURL.map { [$0] } ?? [])
        let stem = item.url.deletingPathExtension().lastPathComponent
        func targets(_ newStem: String) -> [URL] {
            // "IMG_1.MOV" or "IMG_1_live.MOV": keep what follows the photo's own name.
            files.map { dir.appendingPathComponent(newStem + $0.lastPathComponent.dropFirst(stem.count)) }
        }
        var to = targets(stem)
        var n = 2
        while to.contains(where: { fm.fileExists(atPath: $0.path) }) { to = targets("\(stem)_\(n)"); n += 1 }
        try fm.moveItem(at: files[0], to: to[0])
        if files.count > 1 {
            do { try fm.moveItem(at: files[1], to: to[1]) } catch {
                try? fm.moveItem(at: to[0], to: files[0])
                throw error
            }
        }
    }
}

struct RecentlyDeletedView: View {
    let account: URL
    let onChange: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var groups: [MonthGroup] = []
    @State private var loading = true
    @State private var selected = Set<String>()
    @State private var confirmErase = false
    @State private var working = false
    @State private var toast: String?

    private var items: [LibItem] { groups.flatMap(\.items) }
    private var picked: [LibItem] { items.filter { selected.contains($0.id) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                if loading {
                    ProgressView().padding(.top, 80)
                } else if items.isEmpty {
                    ContentUnavailableView("没有删除的照片", systemImage: "trash").padding(.top, 60)
                } else {
                    Text("这些照片还在 SSD 上，可以放回相簿。不会自动清空；要腾出空间，选了再按「永久删除」。")
                        .font(.footnote).foregroundStyle(Theme.sub)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 3)], spacing: 3) {
                        ForEach(items) { item in
                            ThumbCell(item: item, selecting: true, selected: selected.contains(item.id))
                                .onTapGesture {
                                    if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
                                }
                        }
                    }
                }
            }
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom) {
                if !items.isEmpty {
                    HStack {
                        Button("放回相簿") { Task { await act(erase: false) } }.foregroundStyle(Theme.orange).frame(maxWidth: .infinity)
                        Button("永久删除") { confirmErase = true }.foregroundStyle(.red).frame(maxWidth: .infinity)
                            .confirmationDialog(Text("永久删除 \(picked.count) 项？"), isPresented: $confirmErase, titleVisibility: .visible) {
                                Button("永久删除", role: .destructive) { Task { await act(erase: true) } }
                                Button("取消", role: .cancel) {}
                            } message: {
                                Text("会从 SSD 上删掉，没办法找回。")
                            }
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .disabled(selected.isEmpty || working)
                    .opacity(selected.isEmpty ? 0.5 : 1)
                    .padding(.vertical, 16)
                    .background(.regularMaterial)
                }
            }
            .navigationTitle(Text("最近删除"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                if !items.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button(selected.count == items.count ? "取消全选" : "全选") {
                            selected = selected.count == items.count ? [] : Set(items.map(\.id))
                        }
                    }
                }
            }
            .toast($toast)
        }
        .tint(Theme.orange)
        .interactiveDismissDisabled(working)
        .task { await load() }
    }

    private func load() async {
        let root = PhotoTrash.root(account)
        groups = await Task.detached(priority: .userInitiated) { LibraryStore.scan(root) }.value
        loading = false
    }

    private func act(erase: Bool) async {
        let list = picked
        working = true
        let ok = erase ? await PhotoTrash.erase(list, account: account) : await PhotoTrash.putBack(list, account: account)
        selected.removeAll()
        await load()
        await onChange()
        working = false
        toast = ok < list.count ? String(localized: "❌ 有 \(list.count - ok) 项没成功")
            : erase ? String(localized: "已永久删除 \(ok) 项") : String(localized: "✅ 已放回 \(ok) 项")
    }
}
