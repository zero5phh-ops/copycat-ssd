import AVFoundation
import AVKit
import QuickLook
import QuickLookThumbnailing
import SwiftUI

/// WhatsApp and LINE chats saved on the SSD (shared in with the apps' own chat export):
/// a list of chats, search across all of them, and a chat view that jumps to a message.
struct WhatsAppView: View {
    @EnvironmentObject private var drive: DriveFolder
    @EnvironmentObject private var accounts: AccountStore
    @StateObject private var store = WhatsAppStore()
    @State private var query = ProcessInfo.processInfo.arguments.firstIndex(of: "-waSearch").flatMap {
        let a = ProcessInfo.processInfo.arguments
        return a.indices.contains($0 + 1) ? a[$0 + 1] : nil
    } ?? ""
    @State private var hits: [WAHit] = []
    @State private var searching = false
    @State private var showSetup = false
    @State private var showHowTo = ProcessInfo.processInfo.arguments.contains("-chatHowTo")
    @State private var path: [WARoute] = []
    @FocusState private var searchFocused: Bool

    @Environment(\.horizontalSizeClass) private var hSize
    /// iPad / unfolded iPhone Duo: the chat open in the right-hand column.
    @State private var selected: WARoute?

    var body: some View {
        Group {
            if hSize == .regular {
                NavigationSplitView {
                    sidebar
                        .navigationSplitViewColumnWidth(min: 320, ideal: 360, max: 420)
                } detail: {
                    NavigationStack {
                        if let route = selected, accounts.viewingFolder != nil {
                            ChatView(chat: route.chat, focus: route.focus, highlight: route.highlight)
                        } else {
                            DetailPlaceholder(icon: "bubble.left.and.bubble.right", text: "在左边选一个聊天")
                        }
                    }
                    .id(selected)
                }
                .navigationSplitViewStyle(.balanced)
                .background(Theme.bg.ignoresSafeArea())
            } else {
                NavigationStack(path: $path) {
                    sidebar
                        .navigationDestination(for: WARoute.self) { route in
                            ChatView(chat: route.chat, focus: route.focus, highlight: route.highlight)
                        }
                }
            }
        }
        .tint(Theme.orange)
        .onAppear { Task { await store.reload(root: accounts.viewingFolder) } }   // also picks up chats just moved in
        .onChange(of: accounts.viewingFolder) { _, folder in
            if folder == nil { selected = nil }
            Task { await store.reload(root: folder) }
        }
        .task(id: "\(query)|\(store.chats.count)|\(store.chats.first?.exported?.timeIntervalSince1970 ?? 0)") { await runSearch() }
        .sheet(isPresented: $showSetup) { AccountSetupView(startCreating: accounts.accounts.isEmpty) }
        .sheet(isPresented: $showHowTo) { HowToSheet() }
        .onChange(of: store.chats) { _, _ in openFromLaunchArgs() }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                content
            }
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
        .refreshable { await store.reload(root: accounts.viewingFolder) }
        .toolbar(.hidden, for: .navigationBar)
    }

    /// A phone pushes the chat; a wide screen shows it in the right-hand column.
    @ViewBuilder
    private func chatLink<Label: View>(_ route: WARoute, @ViewBuilder label: () -> Label) -> some View {
        if hSize == .regular {
            Button { selected = route } label: { label().contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .background(selected == route ? Theme.orangeTint : Color.clear)
        } else {
            NavigationLink(value: route, label: label)
        }
    }

    // MARK: Parts

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("聊天").font(.system(size: 32, weight: .bold))
                Spacer()
                Button { showHowTo = true } label: { Image(systemName: "questionmark.circle").font(.system(size: 21)) }
                    .foregroundStyle(Theme.orange)
                    .accessibilityLabel(Text("怎么存聊天"))
            }
            HStack {
                if !accounts.accounts.isEmpty && drive.availableURL != nil { AccountMenu(showSetup: $showSetup) }
                Spacer()
                Text(statusText).font(.footnote).foregroundStyle(Theme.sub)
            }
            if accounts.viewingFolder != nil && !store.chats.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
                    TextField("搜索所有聊天：关键字、人名", text: $query)
                        .focused($searchFocused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.sub) }
                            .accessibilityLabel(Text("清除"))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    private var statusText: String {
        if drive.availableURL == nil { return String(localized: "SSD 没插上") }
        if accounts.accounts.isEmpty { return "" }
        if accounts.viewingFolder == nil { return String(localized: "已锁上") }
        return String(localized: "\(store.chats.count) 个聊天")
    }

    @ViewBuilder
    private var content: some View {
        if drive.availableURL == nil {
            emptyState(icon: "externaldrive", text: drive.hasChosenFolder ? "插上 SSD 就能看到存好的聊天" : "先到「备份」选择 SSD 上的资料夹")
        } else if accounts.accounts.isEmpty {
            emptyState(icon: "person.crop.circle.badge.plus", text: "SSD 上还没有账号。新建一个，每个人的资料分开放。")
            Button("新建账号") { showSetup = true }.buttonStyle(PillButtonStyle()).padding(.horizontal, 40)
        } else if accounts.viewingFolder == nil, let account = accounts.viewing {
            LockView(account: account)
        } else if store.loading && store.chats.isEmpty {
            ProgressView("正在读取 SSD…").padding(.top, 80)
        } else if store.chats.isEmpty {
            HowToCard().padding(.horizontal, 16).padding(.top, 8)
        } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            results
        } else {
            chatList
        }
    }

    /// Chats of more than one app: then each row says which.
    private var mixed: Bool { Set(store.chats.map(\.app)).count > 1 }

    private var chatList: some View {
        VStack(spacing: 0) {
            ForEach(store.chats) { chat in
                chatLink(WARoute(chat: chat, focus: nil, highlight: nil)) { ChatRow(chat: chat, chevron: hSize != .regular, showApp: mixed) }
                if chat.id != store.chats.last?.id { Divider().padding(.leading, 70) }
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 16)
        .safeAreaInset(edge: .bottom) {
            Button { showHowTo = true } label: { Label("再存一个聊天", systemImage: "plus.bubble") }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.orange)
                .padding(.top, 14)
        }
    }

    private var results: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let nameHits = store.chats.filter { $0.name.localizedStandardContains(q) }
        return VStack(alignment: .leading, spacing: 10) {
            if !nameHits.isEmpty {
                sectionTitle(String(localized: "聊天"))
                VStack(spacing: 0) {
                    ForEach(nameHits) { chat in
                        chatLink(WARoute(chat: chat, focus: nil, highlight: nil)) { ChatRow(chat: chat, chevron: hSize != .regular, showApp: mixed) }
                        if chat.id != nameHits.last?.id { Divider().padding(.leading, 70) }
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            sectionTitle(searching ? String(localized: "搜索中…")
                         : hits.count >= 500 ? String(localized: "讯息（前 500 条）") : String(localized: "讯息（\(hits.count) 条）"))
            if hits.isEmpty && !searching {
                Text("没有找到「\(q)」").font(.subheadline).foregroundStyle(Theme.sub).padding(.vertical, 20).frame(maxWidth: .infinity)
            }
            LazyVStack(spacing: 0) {
                ForEach(hits) { hit in
                    chatLink(WARoute(chat: hit.chat, focus: hit.message.id, highlight: q)) {
                        HitRow(hit: hit, query: q, showChat: store.chats.count > 1)
                    }
                    if hit.id != hits.last?.id { Divider().padding(.leading, 16) }
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(.horizontal, 16)
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.footnote.weight(.semibold)).foregroundStyle(Theme.sub).padding(.horizontal, 4).padding(.top, 4)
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

    private func runSearch() async {
        let q = query
        guard !q.trimmingCharacters(in: .whitespaces).isEmpty else { hits = []; return }
        searching = true
        try? await Task.sleep(for: .milliseconds(250))   // wait for typing to pause
        if Task.isCancelled { return }
        let chats = store.chats
        let found = await Task.detached(priority: .userInitiated) { WhatsAppStore.search(q, in: chats) }.value
        if Task.isCancelled { return }
        hits = found
        searching = false
    }

    /// `-waOpenHit N` (simulator tests): opens the N-th search result once chats are loaded.
    private func openFromLaunchArgs() {
        let a = ProcessInfo.processInfo.arguments
        guard path.isEmpty, let i = a.firstIndex(of: "-waOpenHit"), a.indices.contains(i + 1), let n = Int(a[i + 1]) else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            let q = query.trimmingCharacters(in: .whitespaces)
            let found = WhatsAppStore.search(q, in: store.chats)
            if found.indices.contains(n) {
                let route = WARoute(chat: found[n].chat, focus: found[n].message.id, highlight: q)
                if hSize == .regular { selected = route } else { path = [route] }
            }
        }
    }
}

struct WARoute: Hashable {
    let chat: WAChat
    let focus: Int?
    let highlight: String?
}

// MARK: - Rows

private let senderColors: [Color] = [Color(hex: 0xD9534F), Color(hex: 0x2E86C1), Color(hex: 0x28A745), Color(hex: 0x8E44AD),
                                     Color(hex: 0xE67E22), Color(hex: 0x16A085), Color(hex: 0xC2185B), Color(hex: 0x5D6D7E)]
func senderColor(_ name: String) -> Color {
    var h: UInt32 = 5381
    for u in name.unicodeScalars { h = (h &* 33) &+ u.value }
    return senderColors[Int(h % UInt32(senderColors.count))]
}

private struct ChatRow: View {
    let chat: WAChat
    var chevron = true
    var showApp = false
    var body: some View {
        HStack(spacing: 12) {
            Text(String(chat.name.prefix(1)).uppercased())
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Circle().fill(senderColor(chat.name)))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(chat.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    if showApp {
                        Text(verbatim: chat.app.rawValue).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.sub)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Theme.bg)).fixedSize()
                    }
                }
                Text(detail).font(.footnote).foregroundStyle(Theme.sub).lineLimit(1)
            }
            Spacer()
            if chevron {
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.sub)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .contentShape(Rectangle())
    }
    private var detail: String {
        var parts = [String(localized: "\(chat.messages.count) 条讯息")]
        if chat.mediaCount > 0 { parts.append(String(localized: "\(chat.mediaCount) 个附件")) }
        if let d = chat.lastDate { parts.append(d.formatted(date: .numeric, time: .omitted)) }
        return parts.joined(separator: " · ")
    }
}

private struct HitRow: View {
    let hit: WAHit
    let query: String
    let showChat: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if showChat {
                    Text(hit.chat.name).font(.caption.weight(.semibold)).foregroundStyle(Theme.orange)
                        .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(Theme.orangeTint)).lineLimit(1)
                }
                Text(hit.message.sender ?? String(localized: "系统讯息")).font(.subheadline.weight(.semibold))
                    .foregroundStyle(hit.message.sender.map(senderColor) ?? Theme.sub).lineLimit(1)
                Spacer()
                if let d = hit.message.date {
                    Text(d.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Theme.sub).lineLimit(1)
                }
            }
            Text(highlighted(snippet(hit.message), query)).font(.subheadline).foregroundStyle(Theme.ink).lineLimit(3)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The text around the first match, so the match is visible in three lines.
    private func snippet(_ m: WAMessage) -> String {
        var t = m.text.replacingOccurrences(of: "\n", with: " ")
        if t.isEmpty, let a = m.attachment { t = "📎 " + a }
        guard let r = t.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { return t }
        let start = t.index(r.lowerBound, offsetBy: -40, limitedBy: t.startIndex) ?? t.startIndex
        return (start > t.startIndex ? "…" : "") + String(t[start...])
    }
}

func highlighted(_ text: String, _ query: String?) -> AttributedString {
    var a = AttributedString(text)
    guard let q = query?.trimmingCharacters(in: .whitespaces), !q.isEmpty else { return a }
    var from = text.startIndex
    while let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
        if let ar = Range(NSRange(r, in: text), in: a) {
            a[ar].backgroundColor = Theme.orangeLight.opacity(0.55)
            a[ar].font = .body.bold()
        }
        from = r.upperBound
    }
    return a
}

// MARK: - Chat

struct ChatView: View {
    let chat: WAChat
    let focus: Int?
    let highlight: String?
    @State private var preview: URL?
    @State private var media: MediaTarget?
    @State private var shareURL: ShareBundle?
    @State private var flash: Int?

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(chat.messages) { m in
                    VStack(spacing: 6) {
                        if let day = dayLabel(m) {
                            Text(day).font(.caption.weight(.semibold)).foregroundStyle(Theme.sub)
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(Capsule().fill(Theme.card))
                                .padding(.top, 8)
                        }
                        MessageBubble(message: m, chat: chat, highlight: m.id == focus ? highlight : nil,
                                      flashing: flash == m.id, preview: $preview, media: $media, share: $shareURL)
                    }
                    .id(m.id)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 12))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .onAppear {
                let target = focus ?? chat.messages.last?.id
                guard let target else { return }
                DispatchQueue.main.async { proxy.scrollTo(target, anchor: focus == nil ? .bottom : .center) }
                if focus != nil {
                    // Again after the rows above have measured themselves, then a short glow.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        proxy.scrollTo(target, anchor: .center)
                        flash = target
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { withAnimation { flash = nil } }
                }
            }
        }
        .navigationTitle(chat.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if chat.exports > 1 {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(chat.name).font(.headline).lineLimit(1)
                        Text("\(chat.messages.count) 条讯息 · 合并 \(chat.exports) 份导出").font(.caption2).foregroundStyle(Theme.sub).lineLimit(1)
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { share() } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel(Text("分享"))
            }
        }
        .quickLookPreview($preview)
        .fullScreenCover(item: $media) { MediaViewer(url: $0.url).preferredColorScheme(.dark) }
        .onDisappear { VoicePlayer.shared.stop() }
        .sheet(item: $shareURL) { bundle in ShareSheet(urls: bundle.urls).presentationDetents([.medium, .large]) }
    }

    private func share() {
        var url = chat.fileURL(WhatsAppArchive.chatFile)
        if chat.exports > 1, let whole = try? ShareFiles.temp(Data(chat.app.text(chat.messages, chat: chat.name).utf8), name: "\(chat.app.rawValue) Chat - \(chat.name.prefix(50)).txt") { url = whole }
        shareURL = ShareBundle(urls: [url])
    }

    private func dayLabel(_ m: WAMessage) -> String? {
        guard let d = m.date else { return nil }
        if m.id > 0, let prev = chat.messages[m.id - 1].date, Calendar.current.isDate(prev, inSameDayAs: d) { return nil }
        return d.formatted(date: .complete, time: .omitted)
    }
}

private struct MessageBubble: View {
    let message: WAMessage
    let chat: WAChat
    let highlight: String?
    let flashing: Bool
    @Binding var preview: URL?
    @Binding var media: MediaTarget?
    @Binding var share: ShareBundle?

    var body: some View {
        if message.sender == nil {
            Text(message.text).font(.caption).foregroundStyle(Theme.sub).multilineTextAlignment(.center)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.orangeTint))
                .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(message.sender ?? "").font(.caption.weight(.bold)).foregroundStyle(senderColor(message.sender ?? ""))
                if let a = message.attachment { AttachmentView(chat: chat, name: a, preview: $preview, media: $media, share: $share) }
                if !message.text.isEmpty {
                    Text(highlighted(message.text, highlight)).font(.body).foregroundStyle(Theme.ink).textSelection(.enabled)
                }
                if let d = message.date {
                    Text(d.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(Theme.sub)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(flashing ? Theme.orangeTint : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.orange, lineWidth: flashing ? 2 : 0))
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeOut(duration: 0.3), value: flashing)
        }
    }
}

private struct AttachmentView: View {
    let chat: WAChat
    let name: String
    @Binding var preview: URL?
    @Binding var media: MediaTarget?
    @Binding var share: ShareBundle?
    @State private var thumb: UIImage?
    @Environment(\.displayScale) private var displayScale

    private var url: URL { chat.fileURL(name) }
    private var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
    private var ext: String { (name as NSString).pathExtension.lowercased() }
    private var isVisual: Bool { ["jpg", "jpeg", "png", "heic", "gif", "webp", "mp4", "mov", "m4v", "3gp"].contains(ext) }
    private var isVideo: Bool { ["mp4", "mov", "m4v", "3gp"].contains(ext) }
    private var isAudio: Bool { ["opus", "m4a", "aac", "mp3", "ogg", "wav", "amr", "caf"].contains(ext) }
    private var icon: String {
        switch ext {
        case "opus", "m4a", "aac", "mp3", "ogg", "wav", "amr": return "waveform"
        case "pdf": return "doc.richtext"
        case "vcf": return "person.crop.square"
        default: return "doc"
        }
    }

    var body: some View {
        if !exists {
            Label { Text("附件不在这次导出里：\(name)") } icon: { Image(systemName: "paperclip") }
                .font(.caption).foregroundStyle(Theme.sub)
        } else if isVisual {
            Button { media = MediaTarget(url: url) } label: {
                ZStack {
                    Color(hex: 0xE9E2DA)
                    if let thumb { Image(uiImage: thumb).resizable().scaledToFill() }
                    if isVideo {
                        Image(systemName: "play.circle.fill").font(.system(size: 40)).foregroundStyle(.white).shadow(radius: 3)
                    }
                }
                .frame(width: 220, height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .contextMenu { shareButton }
            .task { thumb = await Self.thumbnail(url, scale: displayScale) }
        } else if isAudio {
            VoiceRow(url: url, sizeText: sizeText, share: $share)
                .contextMenu { shareButton }
        } else {
            Button { preview = url } label: {
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.system(size: 20)).foregroundStyle(Theme.orange)
                        .frame(width: 38, height: 38).background(RoundedRectangle(cornerRadius: 9).fill(Theme.orangeTint))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ext == "opus" ? String(localized: "语音讯息") : name).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(sizeText).font(.caption).foregroundStyle(Theme.sub)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: 260)
            }
            .buttonStyle(.plain)
            .contextMenu { shareButton }
        }
    }

    private var shareButton: some View {
        Button { share = ShareBundle(urls: [url]) } label: { Label("分享", systemImage: "square.and.arrow.up") }
    }

    private var sizeText: String {
        let n = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        return formatBytes(n) + " · " + ext.uppercased()
    }

    static func thumbnail(_ url: URL, scale: CGFloat) async -> UIImage? {
        let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 220, height: 220),
                                               scale: scale, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req).uiImage
    }
}

struct MediaTarget: Identifiable {
    let id = UUID()
    let url: URL
}

/// A photo (pinch to zoom) or video from a chat, full screen, with a share button.
private struct MediaViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var zoomed = false
    @State private var share: ShareBundle?

    private var isVideo: Bool { ["mp4", "mov", "m4v", "3gp"].contains(url.pathExtension.lowercased()) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player).onAppear { player.play() }
            } else if let image {
                ZoomableImage(image: image, isZoomed: $zoomed).ignoresSafeArea()
            } else {
                ProgressView().tint(.white)
            }
            VStack {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).padding(12) }
                        .accessibilityLabel(Text("完成"))
                    Spacer()
                    Button { share = ShareBundle(urls: [url]) } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .semibold)).padding(12) }
                        .accessibilityLabel(Text("分享"))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                Spacer()
            }
        }
        .task {
            if isVideo { player = AVPlayer(url: url) }
            else { image = await Task.detached { UIImage(contentsOfFile: url.path) }.value }
        }
        .onDisappear { player?.pause() }
        .sheet(item: $share) { ShareSheet(urls: $0.urls).presentationDetents([.medium, .large]) }
    }
}

/// A voice message played right in the chat (WhatsApp's .opus included); if the
/// phone can't play the file, the share sheet opens instead.
private struct VoiceRow: View {
    let url: URL
    let sizeText: String
    @Binding var share: ShareBundle?
    @ObservedObject private var player = VoicePlayer.shared

    private var playing: Bool { player.current == url && player.isPlaying }

    var body: some View {
        Button {
            if !player.toggle(url) { share = ShareBundle(urls: [url]) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 17)).foregroundStyle(.white)
                    .frame(width: 38, height: 38).background(Circle().fill(Theme.orange))
                VStack(alignment: .leading, spacing: 4) {
                    Text("语音讯息").font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                    if player.current == url {
                        ProgressTrack(value: player.progress, height: 4).frame(width: 150)
                    } else {
                        Text(sizeText).font(.caption).foregroundStyle(Theme.sub)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: 260)
        }
        .buttonStyle(.plain)
    }
}

/// Plays one voice message at a time. AVAudioPlayer opens WhatsApp's Ogg Opus but
/// won't play it; AVAudioFile decodes it, so this runs it through AVAudioEngine.
@MainActor
final class VoicePlayer: ObservableObject {
    static let shared = VoicePlayer()
    @Published private(set) var current: URL?
    @Published private(set) var isPlaying = false
    @Published private(set) var progress = 0.0
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var length: AVAudioFramePosition = 0
    private var rate = 44_100.0
    private var timer: Timer?
    private var generation = 0

    init() { engine.attach(node) }

    /// Play / pause `url`. False when the file can't be played here.
    func toggle(_ url: URL) -> Bool {
        if current == url {
            if isPlaying { node.pause(); isPlaying = false } else { node.play(); isPlaying = true }
            return true
        }
        stop()
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { return false }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: engine.mainMixerNode, format: file.processingFormat)
        do { try engine.start() } catch { return false }
        length = file.length
        rate = file.processingFormat.sampleRate
        generation += 1
        let gen = generation
        node.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in if self?.generation == gen { self?.stop() } }
        }
        node.play()
        current = url
        isPlaying = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        return true
    }

    private func tick() {
        guard length > 0, let t = node.lastRenderTime, let pt = node.playerTime(forNodeTime: t) else { return }
        progress = min(max(Double(pt.sampleTime) / Double(length) * (rate / pt.sampleRate), 0), 1)
    }

    func stop() {
        generation += 1
        node.stop()
        engine.stop()
        timer?.invalidate()
        timer = nil
        current = nil
        isPlaying = false
        progress = 0
    }
}

// MARK: - How to

private struct HowToCard: View {
    private enum Source: String, CaseIterable { case whatsApp, line, weChat }
    @State private var source: Source = {
        let a = ProcessInfo.processInfo.arguments   // `-chatHowTo line` (simulator tests)
        return a.firstIndex(of: "-chatHowTo").flatMap { a.indices.contains($0 + 1) ? Source(rawValue: a[$0 + 1]) : nil } ?? .whatsApp
    }()

    var body: some View {
        VStack(spacing: 14) {
            Picker("聊天 app", selection: $source) {
                Text(verbatim: "WhatsApp").tag(Source.whatsApp)
                Text(verbatim: "LINE").tag(Source.line)
                Text("微信").tag(Source.weChat)
            }
            .pickerStyle(.segmented)
            switch source {
            case .whatsApp: whatsApp
            case .line: line
            case .weChat: weChat
            }
        }
    }

    private var whatsApp: some View {
        CardBox {
            title("把 WhatsApp 聊天存到 SSD")
            step(1, "在 WhatsApp 打开要存的聊天，点最上面的名字。")
            step(2, "往下拉，点「导出聊天」，选「附加媒体」（要照片和语音）或「不含媒体」。")
            step(3, "在分享选单里选「CopyCat SSD」。")
            Text("存好后可以在这里搜索所有聊天、看照片、听语音。同一个聊天再导出一次，新讯息会接上去；以前导出过的也会合在一起，重复的只显示一次。")
                .font(.footnote).foregroundStyle(Theme.sub)
            Divider()
            Text("限制：一次只能导出一个聊天，要在 WhatsApp 里自己点。WhatsApp 带媒体最多导出约 1 万条讯息（不含媒体约 4 万条）。聊天很长的话，新增的讯息到这个数量之前再导出一次，新旧才接得起来。")
                .font(.caption).foregroundStyle(Theme.sub)
        }
    }

    private var line: some View {
        CardBox {
            title("把 LINE 聊天存到 SSD")
            step(1, "在 LINE 打开要存的聊天，点右上角的选单，再点「设置」。")
            step(2, "点「导出聊天记录」。")
            step(3, "在分享选单里选「CopyCat SSD」。")
            Text("存好后可以在这里看和搜索。同一个聊天再导出一次，新讯息会接上去，重复的只显示一次。")
                .font(.footnote).foregroundStyle(Theme.sub)
            Divider()
            Text("限制：LINE 只导出文字，一次一个聊天。照片、贴图和语音只会显示「[照片]」这类字；要留照片，先在 LINE 里存到手机相簿，再用 CopyCat 备份相簿。这份文字也不能放回 LINE 里恢复。")
                .font(.caption).foregroundStyle(Theme.sub)
        }
    }

    private var weChat: some View {
        CardBox {
            title("用微信自己的备份存到 SSD")
            Text("微信不让别的 app 读取聊天，所以 CopyCat 存不了，也打不开。但微信可以自己备份到同一个 SSD：")
                .font(.subheadline)
            step(1, "把 SSD 插上 iPhone，打开微信：我 → 设置 → 通用 → 聊天记录迁移与备份 → 备份与恢复。")
            step(2, "点「新增一个备份」，位置选这个 SSD。")
            step(3, "选要备份的聊天，开始备份。备份时微信要开着。")
            Divider()
            Text("注意：不要删 SSD 上的「Documents/ChatBackup」，也不要删微信里的那条备份记录，少了一样就恢复不了。备份有加密，只能在微信里恢复。找不到这个选项，先更新微信；微信是分批开放的。")
                .font(.caption).foregroundStyle(Theme.sub)
        }
    }

    private func title(_ t: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 22)).foregroundStyle(Theme.green)
            Text(t).font(.system(size: 17, weight: .bold))
        }
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                .frame(width: 22, height: 22).background(Circle().fill(Theme.orange))
            Text(text).font(.subheadline)
        }
    }
}

private struct HowToSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView { HowToCard().padding(16) }
                .background(Theme.bg)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
