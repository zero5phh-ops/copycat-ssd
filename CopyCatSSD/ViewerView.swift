import AVKit
import CoreImage
import SwiftUI

struct ViewerView: View {
    @State var items: [LibItem]
    @State var index: Int

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var drive: DriveFolder
    @EnvironmentObject private var library: LibraryStore
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var playingLive = false
    @State private var adjusting = false
    @State private var busy: String?
    @State private var toast: String?
    @State private var share: ShareBundle?
    @State private var drag: CGSize = .zero
    @State private var showChrome = true
    @State private var zoomed = false
    @State private var confirmDelete = false

    private var item: LibItem { items[index] }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            media
                .offset(x: drag.width, y: max(0, drag.height))
                // Zoomed in: one finger pans the photo instead of changing photo.
                .gesture(swipe, including: zoomed ? .subviews : .all)
            if showChrome {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    bottomBar
                }
                .transition(.opacity)
            }
            if let busy { BusyOverlay(text: busy) }
        }
        .toast($toast, top: 64)
        .statusBarHidden(!showChrome)
        .task(id: item.id) { await load() }
        .onDisappear { player?.pause() }
        .fullScreenCover(isPresented: $adjusting) {
            AdjustView(item: item) { saved in
                toast = String(localized: "✅ 已另存 \(saved)")
                Task { await library.reload(root: library.root) }
            }
        }
        .sheet(item: $share) { ShareSheet(urls: $0.urls).presentationDetents([.medium, .large]) }
    }

    @ViewBuilder
    private var media: some View {
        if item.isVideo || playingLive, let player {
            VideoPlayer(player: player)
                .onAppear { player.play() }
        } else if let image {
            ZoomableImage(image: image, isZoomed: $zoomed,
                          onTap: { withAnimation { showChrome.toggle() } },
                          onLongPress: { playLive() })
                .ignoresSafeArea()
        } else {
            ProgressView().tint(.white)
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).frame(width: 44, height: 44)
            }
            Spacer()
            VStack(spacing: 2) {
                Text(item.name).font(.system(size: 15, weight: .semibold))
                Text(item.date.formatted(date: .abbreviated, time: .shortened) + " · " + formatBytes(item.size))
                    .font(.system(size: 12)).opacity(0.6)
            }
            Spacer()
            Text("\(index + 1)/\(items.count)").font(.system(size: 12).monospacedDigit()).opacity(0.6).frame(width: 44)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
    }

    private var bottomBar: some View {
        HStack {
            barButton("分享", "square.and.arrow.up") { Task { await doShare() } }
            if !item.isVideo { barButton("调色", "slider.horizontal.3") { adjusting = true } }
            barButton("复制", "plus.square.on.square") { Task { await doDuplicate() } }
            barButton("恢复到相簿", "arrow.uturn.backward.circle") { Task { await doRestore() } }
            barButton("删除", "trash") { confirmDelete = true }
                .confirmationDialog(Text("从 SSD 删除这一项？"), isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("删除", role: .destructive) { Task { await doDelete() } }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("会移到「最近删除」，可以放回。手机相簿里的不受影响。")
                }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
    }

    private func barButton(_ title: LocalizedStringKey, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 21))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .disabled(busy != nil)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { drag = $0.translation }
            .onEnded { v in
                let dx = v.translation.width, dy = v.translation.height
                if dy > 140 && abs(dy) > abs(dx) { dismiss(); return }
                withAnimation(.easeOut(duration: 0.2)) {
                    if dx < -80, index < items.count - 1 { index += 1 }
                    else if dx > 80, index > 0 { index -= 1 }
                    drag = .zero
                }
            }
    }

    // MARK: Loading

    private func load() async {
        player?.pause()
        player = nil
        playingLive = false
        zoomed = false
        image = nil
        if item.isVideo {
            player = AVPlayer(url: item.url)
        } else {
            let url = item.url
            image = await Task.detached(priority: .userInitiated) { Thumbs.decode(url, maxPixel: 2800) }.value
        }
    }

    private func playLive() {
        guard let live = item.liveURL else { return }
        let p = AVPlayer(url: live)
        player = p
        playingLive = true
        NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { _ in
            Task { @MainActor in playingLive = false }
        }
    }

    // MARK: Actions

    private func doShare() async {
        busy = String(localized: "准备中…")
        if let urls = try? await FileActions.shareCopies([item]) { share = ShareBundle(urls: urls) }
        busy = nil
    }

    private func doDuplicate() async {
        busy = String(localized: "复制中…")
        do {
            try await FileActions.duplicate(item)
            toast = String(localized: "✅ 已复制一份")
            await library.reload(root: library.root)
        } catch {
            toast = "❌ " + error.localizedDescription
        }
        busy = nil
    }

    private func doDelete() async {
        guard let account = library.root else { return }
        busy = String(localized: "删除中…")
        player?.pause()
        player = nil
        let gone = index
        let ok = await PhotoTrash.delete([item], account: account) == 1
        busy = nil
        guard ok else { toast = String(localized: "❌ 没法删除，请看看 SSD 还连着吗"); return }
        if items.count == 1 {
            dismiss()
        } else {
            // Step off the last photo before removing it, so the index always exists.
            if gone == items.count - 1 { index = gone - 1 }
            items.remove(at: gone)
            toast = String(localized: "已移到「最近删除」")
        }
        await library.reload(root: library.root)
    }

    private func doRestore() async {
        busy = String(localized: "恢复到相簿…")
        do {
            _ = try await FileActions.restore([item]) { _ in }
            toast = String(localized: "✅ 已恢复到手机相簿")
        } catch {
            toast = "❌ " + error.localizedDescription
        }
        busy = nil
    }
}

// MARK: - Adjust

struct AdjustView: View {
    let item: LibItem
    let onSaved: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var adj = Adjustments()
    @State private var base: CIImage?
    @State private var preview: UIImage?
    @State private var presetThumbs: [UIImage?] = Array(repeating: nil, count: Adjustments.presets.count)
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        ZStack {
            Color(hex: 0x0E0B09).ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button("取消") { dismiss() }
                    Spacer()
                    Text("调色").font(.headline)
                    Spacer()
                    Button("重置") { adj = Adjustments() }.disabled(adj.isIdentity)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(height: 50)

                ZStack {
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFit()
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                presets.padding(.top, 12)
                sliders.padding(.top, 14)

                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red).padding(.top, 6)
                }
                Button {
                    Task { await save() }
                } label: {
                    if saving { ProgressView().tint(.white) } else { Text("另存新档") }
                }
                .buttonStyle(PillButtonStyle())
                .disabled(adj.isIdentity || saving)
                .opacity(adj.isIdentity ? 0.5 : 1)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                Text("原图不会被改动，调好的会另存成 \(item.url.deletingPathExtension().lastPathComponent)_adj.HEIC")
                    .font(.caption2).foregroundStyle(.white.opacity(0.5)).padding(.bottom, 6)
            }
        }
        .task { await prepare() }
        .onChange(of: adj) { _, _ in render() }
    }

    private var presets: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(Adjustments.presets.enumerated()), id: \.offset) { i, preset in
                    let active = adj == preset.1
                    Button { adj = preset.1 } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                Color.white.opacity(0.1)
                                if let t = presetThumbs[i] { Image(uiImage: t).resizable().scaledToFill() }
                            }
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? Theme.orange : .clear, lineWidth: 3))
                            Text(preset.0).font(.system(size: 12, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? Theme.orange : .white)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var sliders: some View {
        VStack(spacing: 6) {
            slider("亮度", $adj.brightness)
            slider("对比", $adj.contrast)
            slider("饱和", $adj.saturation)
            slider("色温", $adj.warmth)
        }
        .padding(.horizontal, 18)
    }

    private func slider(_ title: LocalizedStringKey, _ value: Binding<Double>) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.8).frame(width: 72, alignment: .leading)
            Slider(value: value, in: -1...1).tint(Theme.orange)
            Text(String(format: "%+d", Int((value.wrappedValue * 100).rounded())))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 38, alignment: .trailing)
        }
    }

    private func prepare() async {
        let url = item.url
        guard let small = await Task.detached(priority: .userInitiated, operation: { Thumbs.decode(url, maxPixel: 1600) }).value,
              let ci = CIImage(image: small) else {
            error = String(localized: "读不了这张照片")
            return
        }
        base = ci
        render()
        let thumbBase = ci.transformed(by: CGAffineTransform(scaleX: 160 / ci.extent.width, y: 160 / ci.extent.width))
        presetThumbs = Adjustments.presets.map { preset in
            ColorEditor.context.createCGImage(preset.1.apply(to: thumbBase), from: thumbBase.extent).map { UIImage(cgImage: $0) }
        }
    }

    private func render() {
        guard let base else { return }
        let out = adj.apply(to: base)
        if let cg = ColorEditor.context.createCGImage(out, from: out.extent) {
            preview = UIImage(cgImage: cg)
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            let name = try await ColorEditor.saveAdjusted(item, adj)
            onSaved(name)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
