import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Share → CopyCat SSD": saves a note (text + its pictures/files) into this
/// phone's account on the SSD, `Accounts/<name>/Notes/`. If the SSD can't be
/// reached from here, it is kept in the app group's Inbox and the app moves it
/// onto the SSD the next time it runs with the drive plugged in.
/// A WhatsApp "Export Chat" goes to `Accounts/<name>/WhatsApp/<chat>/` instead, unzipped,
/// and LINE's "Export chat history" to `Accounts/<name>/LINE/<chat>/`.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareCard(model: model) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        host.didMove(toParent: self)
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        Task { await model.save(items) }
    }
}

@MainActor
final class ShareModel: ObservableObject {
    enum State { case working, done(String, String), failed(String) }
    @Published var state = State.working

    func save(_ items: [NSExtensionItem]) async {
        do {
            let note = try await Collector.collect(items)
            // Off the main thread, so the card keeps spinning and iOS doesn't think we hung.
            let result = try await Task.detached(priority: .userInitiated) { try Self.write(note) }.value
            state = .done(result.onSSD ? String(localized: "已存到 SSD") : String(localized: "先存在手机里"), result.detail)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    nonisolated private static func write(_ note: SharedNote) throws -> NoteWriter.Result {
        // A big WhatsApp export: keep the .zip as it is; the app unpacks it.
        if let zip = note.files.first(where: { $0.pathExtension.lowercased() == "zip" }),
           WhatsAppArchive.fileSize(zip) > WhatsAppArchive.bigZipBytes,
           let chat = try? ZipReader(url: zip),
           chat.entries.contains(where: { WhatsAppArchive.isChatText($0.fileName) }) {
            return try WhatsAppWriter.writeZip(zip)
        }
        let tmp = FileManager.default.temporaryDirectory
        if let line = try LineArchive.stage(files: note.files, texts: note.texts, in: tmp) { return try WhatsAppWriter.write(line) }
        let staged: WhatsAppArchive.Staged?
        do {
            staged = try autoreleasepool { try WhatsAppArchive.stage(files: note.files, in: tmp) }
        } catch {
            throw ShareError("这个 WhatsApp 导出档打不开：\(error.localizedDescription)")
        }
        return try staged.map { try WhatsAppWriter.write($0) } ?? NoteWriter.write(note)
    }
}

struct ShareCard: View {
    @ObservedObject var model: ShareModel
    var close: () -> Void
    private let orange = Color(red: 1, green: 0.478, blue: 0.239)

    var body: some View {
        VStack(spacing: 14) {
            switch model.state {
            case .working:
                ProgressView()
                Text("正在存到 SSD…").font(.headline)
            case let .done(title, detail):
                Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
                Text(title).font(.headline)
                Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            case let .failed(why):
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 44)).foregroundStyle(orange)
                Text("没有存到").font(.headline)
                Text(why).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if case .working = model.state {} else {
                Button(action: close) {
                    Text("完成").bold().frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Capsule().fill(orange)).foregroundStyle(.white)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 340)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(.systemBackground)))
        .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.25).ignoresSafeArea())
    }
}

/// What was shared: text pieces and file copies (in a temp folder of the extension).
struct SharedNote: Sendable {
    var texts: [String] = []
    var files: [URL] = []
}

enum Collector {
    static func collect(_ items: [NSExtensionItem]) async throws -> SharedNote {
        var note = SharedNote()
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        var textSeen = Set<String>()
        func addText(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, textSeen.insert(t).inserted { note.texts.append(t) }
        }
        for item in items {
            if let a = item.attributedContentText?.string { addText(a) }
            for p in item.attachments ?? [] {
                if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) ||
                    (!p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) &&
                     !p.hasItemConformingToTypeIdentifier(UTType.url.identifier)) {
                    // A picture, video, PDF or other file.
                    let type = p.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .data) == true }
                        ?? p.registeredTypeIdentifiers.first ?? UTType.data.identifier
                    if let url = await copyFile(p, type: type, into: tmp) { note.files.append(url) }
                } else if p.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                          !p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let u = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                        if u.isFileURL {
                            let dest = unique(tmp.appendingPathComponent(u.lastPathComponent))
                            if (try? FileManager.default.copyItem(at: u, to: dest)) != nil { note.files.append(dest) }
                        } else {
                            addText(u.absoluteString)
                        }
                    }
                } else if let s = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) {
                    if let str = s as? String { addText(str) }
                    else if let data = s as? Data, let str = String(data: data, encoding: .utf8) { addText(str) }
                    else if let u = s as? URL, let str = try? String(contentsOf: u, encoding: .utf8) { addText(str) }
                }
            }
        }
        if note.texts.isEmpty && note.files.isEmpty { throw ShareError("没有收到可以存的内容") }
        return note
    }

    private static func copyFile(_ p: NSItemProvider, type: String, into dir: URL) async -> URL? {
        await withCheckedContinuation { cont in
            _ = p.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                guard let url else { cont.resume(returning: nil); return }
                var name = p.suggestedName ?? url.deletingPathExtension().lastPathComponent
                let ext = url.pathExtension.isEmpty ? (UTType(type)?.preferredFilenameExtension ?? "") : url.pathExtension
                if !ext.isEmpty && !name.lowercased().hasSuffix("." + ext.lowercased()) { name += "." + ext }
                let dest = unique(dir.appendingPathComponent(name))
                cont.resume(returning: (try? FileManager.default.copyItem(at: url, to: dest)) != nil ? dest : nil)
            }
        }
    }

    static func unique(_ url: URL) -> URL {
        var candidate = url
        var n = 2
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent()
                .appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}

struct ShareError: LocalizedError {
    let text: String
    init(_ t: String.LocalizationValue) { text = String(localized: t) }
    var errorDescription: String? { text }
}

enum NoteWriter {
    static let group = "group.com.lonnypang.ssdbackup"

    struct Result: Sendable { let onSSD: Bool; let detail: String }

    /// The SSD folder for this phone's account, while the drive can be opened from here.
    /// Call `stop` when done writing.
    static func openSSD() -> (root: URL, account: URL, stop: () -> Void)? {
        let defaults = UserDefaults(suiteName: group)
        let account = defaults?.string(forKey: "myFolder")
        guard let data = defaults?.data(forKey: "driveBookmark") else { return nil }
        var stale = false
        guard let root = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        let ok = root.startAccessingSecurityScopedResource()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            if ok { root.stopAccessingSecurityScopedResource() }
            return nil
        }
        var dir = root
        if let account { dir = dir.appendingPathComponent("Accounts").appendingPathComponent(account) }
        return (root, dir, { if ok { root.stopAccessingSecurityScopedResource() } })
    }

    static func write(_ note: SharedNote) throws -> Result {
        let defaults = UserDefaults(suiteName: group)
        let account = defaults?.string(forKey: "myFolder")
        let accountName = defaults?.string(forKey: "myName")

        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmm"
        let name = f.string(from: Date()) + " " + title(note)

        // 1. Straight onto the SSD, if this extension can open the drive.
        if let data = defaults?.data(forKey: "driveBookmark") {
            var stale = false
            if let root = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                let ok = root.startAccessingSecurityScopedResource()
                defer { if ok { root.stopAccessingSecurityScopedResource() } }
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue {
                    var dir = root
                    if let account { dir = dir.appendingPathComponent("Accounts").appendingPathComponent(account) }
                    dir = dir.appendingPathComponent("Notes", isDirectory: true)
                    if let saved = try? save(note, name: name, in: dir) {
                        let path = (account.map { "Accounts/\($0)/" } ?? "") + "Notes/" + saved
                        return Result(onSSD: true, detail: path)
                    }
                }
            }
        }

        // 2. Otherwise keep it in the inbox; the app moves it when the SSD is plugged in.
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw ShareError("打不开 CopyCat SSD 的资料夹")
        }
        let dir = container.appendingPathComponent("Inbox", isDirectory: true)
            .appendingPathComponent(account ?? "_", isDirectory: true)
            .appendingPathComponent("Notes", isDirectory: true)
        _ = try save(note, name: name, in: dir)
        let who = accountName.map { String(localized: "「\($0)」的") } ?? ""
        return Result(onSSD: false, detail: String(localized: "SSD 现在连不上。下次插上 SSD 并打开 CopyCat SSD，会自动搬进\(who) Notes 资料夹。"))
    }

    /// Text only → one .txt file. With pictures/files → a folder holding note.txt and them.
    private static func save(_ note: SharedNote, name: String, in dir: URL) throws -> String {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let text = note.texts.joined(separator: "\n\n")
        if note.files.isEmpty {
            let url = Collector.unique(dir.appendingPathComponent(name + ".txt"))
            try writeAtomically(Data(text.utf8), to: url)
            return url.lastPathComponent
        }
        let folder = Collector.unique(dir.appendingPathComponent(name, isDirectory: true))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if !text.isEmpty { try writeAtomically(Data(text.utf8), to: folder.appendingPathComponent("note.txt")) }
        for file in note.files {
            let dest = Collector.unique(folder.appendingPathComponent(file.lastPathComponent))
            let part = dest.appendingPathExtension("part")
            try fm.copyItem(at: file, to: part)
            try fm.moveItem(at: part, to: dest)
        }
        return folder.lastPathComponent + "/"
    }

    private static func writeAtomically(_ data: Data, to url: URL) throws {
        let part = url.appendingPathExtension("part")
        try data.write(to: part)
        try FileManager.default.moveItem(at: part, to: url)
    }

    /// First line of the note, safe as a file name.
    static func title(_ note: SharedNote) -> String {
        let first = note.texts.first?
            .split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        var t = first.isEmpty ? (note.files.first?.deletingPathExtension().lastPathComponent ?? String(localized: "笔记")) : first
        for bad in ["/", ":", "\\", "?", "*", "\"", "<", ">", "|"] { t = t.replacingOccurrences(of: bad, with: " ") }
        if t.hasPrefix(".") { t = "_" + t }
        return String(t.prefix(40)).trimmingCharacters(in: .whitespaces)
    }
}

/// A chat export → `Accounts/<name>/WhatsApp/<chat>/` (or `LINE/`) on the SSD, or the inbox when
/// the SSD can't be reached. Exporting the same chat again updates that folder.
enum WhatsAppWriter {
    static func write(_ chat: WhatsAppArchive.Staged) throws -> NoteWriter.Result {
        let defaults = UserDefaults(suiteName: NoteWriter.group)
        let account = defaults?.string(forKey: "myFolder")
        let accountName = defaults?.string(forKey: "myName")
        defer { try? FileManager.default.removeItem(at: chat.folder) }   // the extension's temp copy
        let counts = chat.app == .line ? String(localized: "\(chat.messages) 条讯息") : String(localized: "\(chat.messages) 条讯息 · \(chat.media) 个附件")

        if let ssd = NoteWriter.openSSD() {
            defer { ssd.stop() }
            let dest = ssd.account.appendingPathComponent(chat.app.rawValue, isDirectory: true)
                .appendingPathComponent(chat.name, isDirectory: true)
            if (try? WhatsAppArchive.merge(chat.folder, into: dest)) != nil {
                let path = (account.map { "Accounts/\($0)/" } ?? "") + "\(chat.app.rawValue)/\(chat.name)/"
                return NoteWriter.Result(onSSD: true, detail: path + "\n" + counts)
            }
        }

        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NoteWriter.group) else {
            throw ShareError("打不开 CopyCat SSD 的资料夹")
        }
        let dest = container.appendingPathComponent("Inbox", isDirectory: true)
            .appendingPathComponent(account ?? "_", isDirectory: true)
            .appendingPathComponent(chat.app.rawValue, isDirectory: true)
            .appendingPathComponent(chat.name, isDirectory: true)
        try WhatsAppArchive.merge(chat.folder, into: dest)
        let who = accountName.map { String(localized: "「\($0)」的") } ?? ""
        return NoteWriter.Result(onSSD: false, detail: String(localized: "SSD 现在连不上。下次插上 SSD 并打开 CopyCat SSD，会自动搬进\(who) \(chat.app.rawValue) 资料夹。") + "\n" + counts)
    }

    /// A big export: the .zip itself goes into `<account>/WhatsApp/` (or the inbox), streamed,
    /// with no unzipping here. The app's WhatsApp tab unpacks it into the chat's folder.
    static func writeZip(_ zip: URL) throws -> NoteWriter.Result {
        let fm = FileManager.default
        let defaults = UserDefaults(suiteName: NoteWriter.group)
        let account = defaults?.string(forKey: "myFolder")
        let accountName = defaults?.string(forKey: "myName")
        defer { try? fm.removeItem(at: zip) }   // the extension's temp copy
        let mb = max(1, Int((Double(WhatsAppArchive.fileSize(zip)) / 1_048_576).rounded()))
        let name = WhatsAppArchive.chatName(fromFileName: zip.lastPathComponent) ?? zip.deletingPathExtension().lastPathComponent

        func copy(into dir: URL) throws {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = Collector.unique(dir.appendingPathComponent(zip.lastPathComponent))
            let part = dest.appendingPathExtension("part")
            try? fm.removeItem(at: part)
            do {
                try fm.copyItem(at: zip, to: part)
                try fm.moveItem(at: part, to: dest)
            } catch {
                try? fm.removeItem(at: part)
                throw error
            }
        }

        if let ssd = NoteWriter.openSSD() {
            defer { ssd.stop() }
            if (try? copy(into: ssd.account.appendingPathComponent(WhatsAppArchive.kind, isDirectory: true))) != nil {
                return NoteWriter.Result(onSSD: true, detail: String(localized: "「\(name)」\(mb) MB。打开 CopyCat SSD 的「聊天」页，会自动解压。"))
            }
        }

        guard let container = fm.containerURL(forSecurityApplicationGroupIdentifier: NoteWriter.group) else {
            throw ShareError("打不开 CopyCat SSD 的资料夹")
        }
        try copy(into: container.appendingPathComponent("Inbox", isDirectory: true)
            .appendingPathComponent(account ?? "_", isDirectory: true)
            .appendingPathComponent(WhatsAppArchive.kind, isDirectory: true))
        let who = accountName.map { String(localized: "「\($0)」的") } ?? ""
        return NoteWriter.Result(onSSD: false, detail: String(localized: "SSD 现在连不上。下次插上 SSD 并打开 CopyCat SSD，会自动搬进\(who) WhatsApp 资料夹并解压。") + "\n\(mb) MB")
    }
}
