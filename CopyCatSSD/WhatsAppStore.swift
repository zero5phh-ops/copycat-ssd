import Foundation

/// One chat on the SSD: `<account>/WhatsApp/<name>/_chat.txt` plus its media, or
/// `<account>/LINE/<name>/_chat.txt`.
struct WAChat: Identifiable, Hashable, Sendable {
    var id: String { folder.path }
    let app: ChatApp
    let name: String
    let folder: URL
    let messages: [WAMessage]
    let exported: Date?
    let mediaCount: Int
    /// How many exports hold something of this chat; above 1 the messages are joined from them.
    let exports: Int
    var lastDate: Date? { messages.last(where: { $0.date != nil })?.date }

    static func == (a: WAChat, b: WAChat) -> Bool { a.folder == b.folder && a.exported == b.exported && a.messages.count == b.messages.count }
    func hash(into h: inout Hasher) { h.combine(folder) }

    func fileURL(_ name: String) -> URL { folder.appendingPathComponent(name) }
}

struct WAHit: Identifiable, Hashable, Sendable {
    var id: String { chat.id + "#\(message.id)" }
    let chat: WAChat
    let message: WAMessage
}

@MainActor
final class WhatsAppStore: ObservableObject {
    @Published private(set) var chats: [WAChat] = []
    @Published private(set) var loading = false
    private(set) var root: URL?

    func reload(root: URL?) async {
        self.root = root
        guard let root else { chats = []; return }
        loading = true
        let list = await Task.detached(priority: .userInitiated) { () -> [WAChat] in
            // Big exports arrive as a .zip (from the share extension, or copied onto the drive by hand).
            WhatsAppArchive.unpackZips(in: root.appendingPathComponent(WhatsAppArchive.kind, isDirectory: true))
            return Self.scan(root)
        }.value
        if self.root == root { chats = list }
        loading = false
    }

    nonisolated static func scan(_ root: URL) -> [WAChat] {
        ChatApp.allCases.flatMap { scan(root, $0) }.sorted { ($0.lastDate ?? .distantPast) > ($1.lastDate ?? .distantPast) }
    }

    nonisolated private static func scan(_ root: URL, _ app: ChatApp) -> [WAChat] {
        let fm = FileManager.default
        let base = root.appendingPathComponent(app.rawValue, isDirectory: true)
        guard let folders = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var out: [WAChat] = []
        for folder in folders {
            let chatFile = folder.appendingPathComponent(WhatsAppArchive.chatFile)
            guard let chat = WhatsAppMerge.load(folder, app: app) else { continue }
            let messages = chat.messages
            let files = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            var media = files.filter { !$0.hasPrefix(".") && $0 != WhatsAppArchive.chatFile && $0 != WhatsAppArchive.earlierFolder && !$0.hasSuffix(".part") }.count
            if chat.exports > 1 {
                // One photo can be there twice under different numbers; count the messages that have one.
                media = Set(messages.compactMap(\.attachment)).intersection(files).count
            }
            let exported = try? chatFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            out.append(WAChat(app: app, name: folder.lastPathComponent, folder: folder, messages: messages, exported: exported, mediaCount: media, exports: chat.exports))
        }
        return out
    }

    /// Every message whose text, sender or attachment name contains `query` (case and accents ignored).
    nonisolated static func search(_ query: String, in chats: [WAChat], limit: Int = 500) -> [WAHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var hits: [WAHit] = []
        for chat in chats {
            for m in chat.messages.reversed() {
                if m.text.localizedStandardContains(q) || (m.sender?.localizedStandardContains(q) ?? false)
                    || (m.attachment?.localizedStandardContains(q) ?? false) {
                    hits.append(WAHit(chat: chat, message: m))
                    if hits.count >= limit { return hits }
                }
            }
        }
        return hits.sorted { ($0.message.date ?? .distantPast) > ($1.message.date ?? .distantPast) }
    }
}
