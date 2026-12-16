import SwiftUI
import UIKit

struct GalleryView: View {
    enum Filter: String, CaseIterable { case all = "全部", photos = "照片", videos = "视频" }

    @EnvironmentObject private var drive: DriveFolder
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var accounts: AccountStore
    @State private var showSetup = false
    @State private var filter = Filter.all
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var viewer: ViewerTarget?
    @State private var busy: String?
    @State private var toast: String?
    @State private var shareURLs: ShareBundle?
    @AppStorage("gridColumns") private var columnCount = 3
    @GestureState private var pinch: CGFloat = 1
    @State private var anchorID: String?
    @State private var levelHint: String?
    @State private var bulk: BulkRestore?
    @State private var confirmDelete = false
    @State private var trash: TrashTarget?

    struct TrashTarget: Identifiable {
        let account: URL
        var id: URL { account }
    }

    struct BulkRestore: Identifiable {
        let id = UUID()
        let label: String
        let items: [LibItem]
    }

    /// Zoom levels, like the Photos app: pinch out = bigger, pinch in = more per row.
    static let levels = [2, 3, 5, 7, 11]

    private var spacing: CGFloat { columnCount >= 7 ? 1 : columnCount >= 5 ? 2 : 3 }
    /// Width the grid has. A wide screen (iPad, unfolded iPhone Duo, landscape) gets more
    /// columns at the same tile size, instead of the phone's tiles blown up.
    @State private var gridWidth: CGFloat = 390
    private var shownColumns: Int {
        max(columnCount, Int((CGFloat(columnCount) * gridWidth / 430).rounded()))
    }
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: spacing), count: shownColumns) }
    private var thumbPixels: CGFloat { columnCount <= 2 ? 600 : columnCount <= 3 ? 320 : columnCount <= 5 ? 200 : 120 }

    /// Live feedback while the fingers move; the real change happens on release.
    private var previewScale: CGFloat { min(max(pinch, 0.8), 1.25) }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { value in changeLevel(by: value.magnification) }
    }

    private func changeLevel(by magnification: CGFloat) {
        let now = Self.levels.firstIndex(of: columnCount) ?? 1
        // One level per pinch, like the Photos app.
        let step = magnification > 1.15 ? -1 : magnification < 0.87 ? 1 : 0
        let next = min(max(now + step, 0), Self.levels.count - 1)
        guard next != now else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            columnCount = Self.levels[next]
        }
        levelHint = String(localized: "\(shownColumns) 列")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                header
                if drive.availableURL == nil {
                    emptyState(icon: "externaldrive", text: drive.hasChosenFolder ? "插上 SSD 就能看到备份的照片" : "先到「备份」选择 SSD 上的资料夹")
                } else if accounts.accounts.isEmpty {
                    emptyState(icon: "person.crop.circle.badge.plus", text: "SSD 上还没有账号。新建一个，每个人的照片分开放。")
                    Button("新建账号") { showSetup = true }
                        .buttonStyle(PillButtonStyle())
                        .padding(.horizontal, 40)
                        .readableColumn()
                } else if accounts.viewingFolder == nil, let account = accounts.viewing {
                    LockView(account: account).readableColumn()
                } else if library.loading && library.groups.isEmpty {
                    ProgressView("正在读取 SSD…").padding(.top, 80)
                } else if visibleGroups.isEmpty {
                    emptyState(icon: "photo.on.rectangle", text: "SSD 里还没有照片，先去「备份」备份一次")
                } else {
                    LazyVGrid(columns: columns, spacing: spacing) {
                        ForEach(visibleGroups) { group in
                            Section {
                                ForEach(group.items) { item in
                                    ThumbCell(item: item, selecting: selecting, selected: selected.contains(item.id),
                                              compact: columnCount >= 7, maxPixel: thumbPixels)
                                        .id(item.id)
                                        .onTapGesture { tap(item) }
                                }
                            } header: {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(group.title).font(.system(size: 17, weight: .bold))
                                    Spacer()
                                    Text("\(group.items.count) 项").font(.footnote).foregroundStyle(Theme.sub)
                                }
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 20)
                                .padding(.top, 18)
                                .padding(.bottom, 6)
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .scaleEffect(previewScale, anchor: .top)
                    .padding(.bottom, selecting ? 150 : 20)
                }
            }
            .scrollPosition(id: $anchorID, anchor: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
            .simultaneousGesture(pinchGesture)
            .overlay(alignment: .center) {
                if let levelHint {
                    Text(levelHint)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(Capsule().fill(Color.black.opacity(0.6)))
                        .transition(.opacity)
                        .task(id: columnCount) {
                            try? await Task.sleep(for: .seconds(0.8))
                            withAnimation { self.levelHint = nil }
                        }
                }
            }
            .background(Theme.bg)
            .refreshable { await library.reload(root: library.root) }
            .toolbar(.hidden, for: .navigationBar)
            .overlay(alignment: .bottom) { if selecting { actionBar.readableColumn(620) } }
            .overlay { if let busy { BusyOverlay(text: busy) } }
            .toast($toast)
        }
        .fullScreenCover(item: $viewer) { target in
            ViewerView(items: target.items, index: target.index)
                .preferredColorScheme(.dark)   // white status bar over the black viewer
        }
        .sheet(item: $trash) { t in
            RecentlyDeletedView(account: t.account) { await library.reload(root: library.root) }
        }
        .onChange(of: accounts.viewingFolder) { _, folder in if folder == nil { trash = nil } }
        .sheet(isPresented: $showSetup) { AccountSetupView(startCreating: accounts.accounts.isEmpty) }
        .onChange(of: accounts.viewingID) { _, _ in
            selecting = false
            selected.removeAll()
        }
        .sheet(item: $shareURLs) { bundle in
            ShareSheet(urls: bundle.urls).presentationDetents([.medium, .large])
        }
        .confirmationDialog("恢复到手机相簿", isPresented: Binding(get: { bulk != nil }, set: { if !$0 { bulk = nil } }),
                            titleVisibility: .visible, presenting: bulk) { b in
            Button("恢复 \(b.items.count) 项") { Task { await restoreBulk(b) } }
            Button("取消", role: .cancel) {}
        } message: { b in
            Text("「\(b.label)」共 \(b.items.count) 项。手机上已经有的会自动跳过，不会重复。恢复时请留在这个画面。")
        }
    }

    // MARK: Parts

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(selecting ? "已选 \(selected.count) 项" : "相簿")
                    .font(.system(size: selecting ? 28 : 32, weight: .bold))
                Spacer()
                if let account = accounts.viewingFolder, !selecting {
                    Menu {
                        if library.total > 0 {
                        Button { askBulk(nil) } label: { Label("全部恢复到手机相簿", systemImage: "arrow.uturn.backward") }
                        Menu("恢复某个月到手机相簿") {
                            ForEach(library.groups) { g in Button(g.title) { askBulk(g) } }
                        }
                        Divider()
                        }
                        Button { trash = TrashTarget(account: account) } label: { Label("最近删除", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 21))
                    }
                    .foregroundStyle(Theme.orange)
                    .disabled(busy != nil)
                    .padding(.trailing, 8)
                }
                if accounts.viewingFolder != nil && library.total > 0 {
                    Button(selecting ? "取消" : "选择") {
                        selecting.toggle()
                        selected.removeAll()
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.orange)
                }
            }
            if !selecting {
                HStack {
                    if !accounts.accounts.isEmpty && drive.availableURL != nil {
                        AccountMenu(showSetup: $showSetup)
                    }
                    Spacer()
                    Text(drive.availableURL == nil ? "SSD 没插上" : accounts.accounts.isEmpty ? "" : accounts.viewingFolder == nil ? "已锁上" : "\(library.total) 项")
                        .font(.footnote)
                        .foregroundStyle(Theme.sub)
                }
                if accounts.viewingFolder != nil {
                Picker("", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                }
            } else {
                Text("点一下选，再点一下取消").font(.footnote).foregroundStyle(Theme.sub)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    private func emptyState(icon: String, text: LocalizedStringKey) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(Theme.sub.opacity(0.6))
            Text(text).font(.subheadline).foregroundStyle(Theme.sub).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 120)
        .padding(.horizontal, 40)
    }

    private var actionBar: some View {
        VStack(spacing: 14) {
            Button { Task { await restoreSelected() } } label: {
                Label("恢复到手机相簿", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(PillButtonStyle())
            HStack {
                Button("复制一份") { Task { await duplicateSelected() } }.frame(maxWidth: .infinity)
                Button("分享") { Task { await shareSelected() } }.frame(maxWidth: .infinity)
                Button("删除") { confirmDelete = true }.foregroundStyle(.red).frame(maxWidth: .infinity)
                    .confirmationDialog(Text("从 SSD 删除 \(selected.count) 项？"), isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("删除", role: .destructive) { Task { await deleteSelected() } }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("会移到「最近删除」，可以放回。手机相簿里的不受影响。")
                    }
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.orange)
        }
        .disabled(selected.isEmpty || busy != nil)
        .opacity(selected.isEmpty ? 0.5 : 1)
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(.regularMaterial)
    }

    private var visibleGroups: [MonthGroup] {
        switch filter {
        case .all: return library.groups
        case .photos, .videos:
            let wantVideo = filter == .videos
            return library.groups.compactMap { g in
                let items = g.items.filter { $0.isVideo == wantVideo }
                return items.isEmpty ? nil : MonthGroup(id: g.id, title: g.title, items: items)
            }
        }
    }

    private var selectedItems: [LibItem] {
        library.groups.flatMap(\.items).filter { selected.contains($0.id) }
    }

    // MARK: Actions

    private func tap(_ item: LibItem) {
        if selecting {
            if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
            return
        }
        let flat = visibleGroups.flatMap(\.items)
        viewer = ViewerTarget(items: flat, index: flat.firstIndex(of: item) ?? 0)
    }

    private func restoreSelected() async {
        let items = selectedItems
        busy = String(localized: "恢复中 \(0) / \(items.count)")
        do {
            let n = try await FileActions.restore(items) { done in busy = String(localized: "恢复中 \(done) / \(items.count)") }
            toast = String(localized: "✅ 已恢复 \(n) 项到手机相簿")
            selecting = false
            selected.removeAll()
        } catch {
            toast = "❌ " + error.localizedDescription
        }
        busy = nil
    }

    private func askBulk(_ group: MonthGroup?) {
        // An "_edited" file is the edited look of a photo that is restored anyway.
        let items = (group?.items ?? library.groups.flatMap(\.items)).filter { $0.tag != .edited }
        guard !items.isEmpty else { return }
        bulk = BulkRestore(label: group?.title ?? String(localized: "全部"), items: items)
    }

    private func restoreBulk(_ b: BulkRestore) async {
        guard let root = library.root else { return }
        busy = String(localized: "正在对照手机相簿…")
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false; busy = nil }
        do {
            let todo = try await FileActions.notOnPhone(b.items, root: root)
            let skipped = b.items.count - todo.count
            guard !todo.isEmpty else {
                toast = String(localized: "✅ 这 \(b.items.count) 项手机上都有了")
                return
            }
            busy = String(localized: "恢复中 \(0) / \(todo.count)")
            let n = try await FileActions.restore(todo) { done in busy = String(localized: "恢复中 \(done) / \(todo.count)") }
            toast = String(localized: "✅ 已恢复 \(n) 项，跳过 \(skipped) 项（手机上已有）")
        } catch {
            toast = "❌ " + error.localizedDescription
        }
    }

    private func duplicateSelected() async {
        let items = selectedItems
        busy = String(localized: "复制中…")
        var ok = 0
        for item in items {
            if (try? await FileActions.duplicate(item)) != nil { ok += 1 }
        }
        busy = nil
        toast = ok == items.count ? String(localized: "✅ 已复制 \(ok) 项") : String(localized: "复制了 \(ok) / \(items.count) 项")
        selecting = false
        selected.removeAll()
        await library.reload(root: library.root)
    }

    private func deleteSelected() async {
        guard let account = library.root else { return }
        let items = selectedItems
        busy = String(localized: "删除中…")
        let ok = await PhotoTrash.delete(items, account: account)
        selecting = false
        selected.removeAll()
        await library.reload(root: library.root)
        busy = nil
        toast = ok == items.count ? String(localized: "已移到「最近删除」") : String(localized: "❌ 有 \(items.count - ok) 项没成功")
    }

    private func shareSelected() async {
        busy = String(localized: "准备中…")
        do {
            shareURLs = ShareBundle(urls: try await FileActions.shareCopies(selectedItems))
        } catch {
            toast = "❌ " + error.localizedDescription
        }
        busy = nil
    }
}

struct ViewerTarget: Identifiable {
    let id = UUID()
    let items: [LibItem]
    let index: Int
}

struct ShareBundle: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ThumbCell: View {
    let item: LibItem
    let selecting: Bool
    let selected: Bool
    var compact = false
    var maxPixel: CGFloat = 300
    @State private var image: UIImage?
    @State private var duration: String?

    var body: some View {
        Color(hex: 0xE9E2DA)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if item.isVideo && !compact {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill").font(.system(size: 9))
                        Text(duration ?? "").font(.system(size: 11, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
                    .padding(6)
                }
            }
            .overlay(alignment: .topLeading) {
                Group {
                    if compact {
                        EmptyView()
                    } else if item.liveURL != nil {
                        Image(systemName: "livephoto").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).shadow(radius: 2)
                    } else if let tag = item.tag {
                        Text(tag == .adjusted ? "调色" : tag == .copy ? "副本" : "已编辑")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Capsule().fill(Color.black.opacity(0.35)))
                    }
                }
                .padding(6)
            }
            .overlay {
                if selecting && selected {
                    Rectangle().strokeBorder(Theme.orange, lineWidth: 3)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selecting {
                    ZStack {
                        Circle().fill(selected ? Theme.orange : Color.black.opacity(0.2))
                        Circle().strokeBorder(.white, lineWidth: 1.8)
                        if selected {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        }
                    }
                    .frame(width: 22, height: 22)
                    .padding(6)
                }
            }
            .contentShape(Rectangle())
            .task(id: "\(item.id)#\(Int(maxPixel))") {
                // Keep the old (smaller) picture until the sharper one is ready.
                if let sharper = await Thumbs.shared.image(for: item, maxPixel: maxPixel) { image = sharper }
                if item.isVideo { duration = await Thumbs.duration(item.url) }
            }
    }
}

struct BusyOverlay: View {
    let text: String
    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text(text).font(.subheadline.weight(.semibold).monospacedDigit())
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
