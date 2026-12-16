import Foundation

/// One message of a chat export: WhatsApp's "Export Chat" or LINE's "Export chat history".
struct WAMessage: Identifiable, Hashable, Sendable {
    let id: Int              // position in the chat
    let date: Date?
    let sender: String?      // nil = a system line ("X added Y", "Messages are end-to-end encrypted")
    var text: String
    var attachment: String?  // file name in the chat folder
}

/// Reads WhatsApp's export format, iPhone and Android, in the common languages:
///   [14/12/2026, 3:18:22 PM] Name: text
///   14/12/2026, 15:18 - Name: text
///   [2026/12/14 下午3:18:22] Name: text
/// A line that doesn't start with a date belongs to the message above it.
enum WhatsAppParser {
    private static let date = #"(\d{1,4})[./\-](\d{1,2})[./\-](\d{1,4})"#
    private static let time = #"(上午|下午|午前|午後)?\s?(\d{1,2})[:.](\d{2})(?:[:.](\d{2}))?(?:[\s\x{202F}\x{00A0}]*([AaPp])\.?\s?[Mm]\.?)?"#
    private static let iOS = try! NSRegularExpression(pattern: #"^[\x{200E}\x{200F}]?\["# + date + #",?\s+"# + time + #"\]\s?(.*)$"#)
    private static let android = try! NSRegularExpression(pattern: #"^[\x{200E}\x{200F}]?"# + date + #",?\s+"# + time + #"\s[-–]\s(.*)$"#)
    private static let attachedTag = try! NSRegularExpression(pattern: #"^<[^<>]{1,40}?[:：]\s*([^<>]+?)>$"#)
    private static let attachedAndroid = try! NSRegularExpression(pattern: #"^(\S+\.[A-Za-z0-9]{2,5})\s\([^()]{3,40}\)$"#)

    private struct Raw {
        var a: Int, b: Int, c: Int, cnAM: String?, h: Int, m: Int, s: Int, ampm: Character?
        var rest: String
    }

    static func parse(_ text: String) -> [WAMessage] { parseDated(text).messages }

    /// Also says whether the dates are month first; nil when the text itself doesn't tell
    /// (no day above 12), and then `assumeMonthFirst` decides.
    static func parseDated(_ text: String, assumeMonthFirst: Bool = false) -> (messages: [WAMessage], monthFirst: Bool?) {
        var raws: [Raw] = []
        var extra: [[Substring]] = []     // continuation lines per message
        let ns = text as NSString
        text.enumerateLines { line, _ in
            let l = line as NSString
            let range = NSRange(location: 0, length: l.length)
            if let m = iOS.firstMatch(in: line, range: range) ?? android.firstMatch(in: line, range: range) {
                func g(_ i: Int) -> String? {
                    let r = m.range(at: i)
                    return r.location == NSNotFound ? nil : l.substring(with: r)
                }
                raws.append(Raw(a: Int(g(1)!) ?? 0, b: Int(g(2)!) ?? 0, c: Int(g(3)!) ?? 0, cnAM: g(4),
                                h: Int(g(5)!) ?? 0, m: Int(g(6)!) ?? 0, s: Int(g(7) ?? "0") ?? 0,
                                ampm: g(8)?.lowercased().first, rest: g(9) ?? ""))
                extra.append([])
            } else if !raws.isEmpty {
                extra[extra.count - 1].append(Substring(line))
            }
        }
        _ = ns

        // Day/month order: a value above 12 tells; otherwise day first (most of the world).
        let yearFirst = raws.contains { $0.a > 31 }
        var monthFirst = assumeMonthFirst
        var known: Bool? = yearFirst ? false : nil
        if !yearFirst {
            let dayFirstSeen = raws.contains { $0.a > 12 }
            let monthFirstSeen = raws.contains { $0.b > 12 }
            if dayFirstSeen || monthFirstSeen {
                monthFirst = monthFirstSeen && !dayFirstSeen
                known = monthFirst
            }
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current

        var out: [WAMessage] = []
        out.reserveCapacity(raws.count)
        for (i, r) in raws.enumerated() {
            var comps = DateComponents()
            if yearFirst { comps.year = r.a; comps.month = r.b; comps.day = r.c }
            else if monthFirst { comps.month = r.a; comps.day = r.b; comps.year = r.c }
            else { comps.day = r.a; comps.month = r.b; comps.year = r.c }
            if let y = comps.year, y < 100 { comps.year = 2000 + y }
            var h = r.h
            let pm = r.ampm == "p" || r.cnAM == "下午" || r.cnAM == "午後"
            let am = r.ampm == "a" || r.cnAM == "上午" || r.cnAM == "午前"
            if pm && h < 12 { h += 12 }
            if am && h == 12 { h = 0 }
            comps.hour = h; comps.minute = r.m; comps.second = r.s

            var rest = r.rest.trimmingCharacters(in: CharacterSet(charactersIn: "\u{200E}\u{200F}"))
            var sender: String?
            if let colon = rest.range(of: ": "), rest.distance(from: rest.startIndex, to: colon.lowerBound) <= 80 {
                sender = String(rest[..<colon.lowerBound]).trimmingCharacters(in: CharacterSet(charactersIn: "\u{200E}\u{200F}~ "))
                rest = String(rest[colon.upperBound...])
            }
            var body = rest.trimmingCharacters(in: CharacterSet(charactersIn: "\u{200E}\u{200F}"))
            for line in extra[i] { body += "\n" + line }
            // Attachment marker on the first line; the rest (a caption) stays text.
            var attachment: String?
            let firstLine = body.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let fl = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: "\u{200E}\u{200F} "))
            let flRange = NSRange(location: 0, length: (fl as NSString).length)
            if let m = attachedTag.firstMatch(in: fl, range: flRange) ?? attachedAndroid.firstMatch(in: fl, range: flRange) {
                let name = (fl as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if name.contains(".") {
                    attachment = name
                    body = String(body.dropFirst(firstLine.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            out.append(WAMessage(id: i, date: cal.date(from: comps), sender: sender, text: body, attachment: attachment))
        }
        return (out, known)
    }
}

/// Saving an export into `<account>/WhatsApp/<chat name>/`, used by the share
/// extension and by the app (moving it from the inbox). Re-exporting a chat updates
/// its folder: new media is added, `_chat.txt` is replaced by the newer export, and
/// the older `_chat.txt` is kept in "Earlier exports/" (the app shows them joined, see
/// WhatsAppMerge). Nothing is ever deleted.
enum WhatsAppArchive {
    static let kind = ChatApp.whatsApp.rawValue
    static let chatFile = "_chat.txt"
    static let earlierFolder = "Earlier exports"

    struct Staged {
        var app = ChatApp.whatsApp
        let name: String
        let folder: URL
        let messages: Int
        let media: Int
    }

    struct Merged { let added: Int; let replacedChat: Bool }

    /// Is this the text file of a chat export?
    static func isChatText(_ fileName: String) -> Bool {
        let n = fileName.lowercased()
        guard n.hasSuffix(".txt") else { return false }
        return n == chatFile || n.hasPrefix("whatsapp")
    }

    /// "WhatsApp Chat - Mum.zip" → "Mum"; "WhatsApp Chat with Mum.txt" → "Mum".
    static func chatName(fromFileName fileName: String) -> String? {
        var n = (fileName as NSString).deletingPathExtension.trimmingCharacters(in: .whitespaces)
        if n.lowercased() == "_chat" || n.isEmpty { return nil }
        if n.lowercased().hasPrefix("whatsapp") {
            if let dash = n.range(of: " - ") { n = String(n[dash.upperBound...]) }
            else if let with = n.range(of: " with ", options: .caseInsensitive) { n = String(n[with.upperBound...]) }
            else if let dengan = n.range(of: " dengan ", options: .caseInsensitive) { n = String(n[dengan.upperBound...]) }
        }
        n = n.trimmingCharacters(in: .whitespaces)
        return n.isEmpty || n.lowercased() == "whatsapp" ? nil : n
    }

    /// Safe as one folder name on any drive (exFAT/FAT too).
    static func safeName(_ s: String) -> String {
        var t = s
        for bad in ["/", ":", "\\", "?", "*", "\"", "<", ">", "|"] { t = t.replacingOccurrences(of: bad, with: " ") }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasPrefix(".") { t.removeFirst() }
        t = String(t.prefix(80)).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "WhatsApp" : t
    }

    /// If the shared files are a WhatsApp export (a .zip holding `_chat.txt`, or the
    /// chat .txt with its media next to it), unpacks it into a folder under `tmp`.
    /// Returns nil when it is something else (then it is a note).
    static func stage(files: [URL], in tmp: URL) throws -> Staged? {
        let fm = FileManager.default
        var chatName: String?
        var chatText: URL?
        var media: [URL] = []
        let out = tmp.appendingPathComponent("wa-" + UUID().uuidString, isDirectory: true)

        for file in files where file.pathExtension.lowercased() == "zip" {
            guard let zip = try? ZipReader(url: file) else { continue }
            let files = zip.entries.filter { !$0.isDirectory && !$0.name.hasPrefix("__MACOSX") && !$0.fileName.hasPrefix(".") }
            guard let text = files.first(where: { isChatText($0.fileName) }) else { continue }
            try fm.createDirectory(at: out, withIntermediateDirectories: true)
            for e in files {
                let dest = out.appendingPathComponent(e.name == text.name ? chatFile : e.fileName)
                if fm.fileExists(atPath: dest.path) { continue }
                try autoreleasepool { try zip.extract(e, to: dest) }
                if e.name != text.name { media.append(dest) }
            }
            chatText = out.appendingPathComponent(chatFile)
            chatName = chatName ?? Self.chatName(fromFileName: file.lastPathComponent) ?? Self.chatName(fromFileName: text.fileName)
            break
        }
        if chatText == nil, let text = files.first(where: { isChatText($0.lastPathComponent) }) {
            try fm.createDirectory(at: out, withIntermediateDirectories: true)
            try fm.copyItem(at: text, to: out.appendingPathComponent(chatFile))
            for f in files where f != text && f.pathExtension.lowercased() != "zip" {
                let dest = out.appendingPathComponent(f.lastPathComponent)
                if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: f, to: dest); media.append(dest) }
            }
            chatText = out.appendingPathComponent(chatFile)
            chatName = Self.chatName(fromFileName: text.lastPathComponent)
        }
        guard let chatText else { return nil }

        let text = (try? String(contentsOf: chatText, encoding: .utf8)) ?? ""
        let messages = WhatsAppParser.parse(text)
        if chatName == nil {
            // No name in the file name: the first people who wrote.
            var seen: [String] = []
            for m in messages { if let s = m.sender, !seen.contains(s) { seen.append(s) }; if seen.count == 2 { break } }
            chatName = seen.isEmpty ? nil : seen.joined(separator: " & ")
        }
        return Staged(name: safeName(chatName ?? "WhatsApp"), folder: out, messages: messages.count, media: media.count)
    }

    /// Copies a staged (or inbox) chat folder into `dest`, keeping everything already there.
    @discardableResult
    static func merge(_ src: URL, into dest: URL) throws -> Merged {
        let fm = FileManager.default
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        var added = 0
        var replacedChat = false
        let items = try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        for item in items where item.pathExtension != "part" {
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let target = dest.appendingPathComponent(item.lastPathComponent, isDirectory: isDir)
            if isDir {
                let m = try merge(item, into: target)
                added += m.added
                continue
            }
            if fm.fileExists(atPath: target.path) {
                if fm.contentsEqual(atPath: item.path, andPath: target.path) { continue }
                if item.lastPathComponent != chatFile && sameSize(item, target) { continue }  // same WhatsApp file name = same file
                // A different version: keep the old one, then put the new one in its place.
                let earlier = dest.appendingPathComponent(earlierFolder, isDirectory: true)
                try fm.createDirectory(at: earlier, withIntermediateDirectories: true)
                let stamp = stampFormatter.string(from: (try? target.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date())
                let base = target.deletingPathExtension().lastPathComponent
                let ext = target.pathExtension
                var keep = earlier.appendingPathComponent("\(base) \(stamp)" + (ext.isEmpty ? "" : ".\(ext)"))
                var n = 2
                while fm.fileExists(atPath: keep.path) {
                    keep = earlier.appendingPathComponent("\(base) \(stamp) \(n)" + (ext.isEmpty ? "" : ".\(ext)")); n += 1
                }
                try fm.moveItem(at: target, to: keep)
                if item.lastPathComponent == chatFile { replacedChat = true }
            } else {
                added += 1
            }
            let part = target.appendingPathExtension("part")
            try? fm.removeItem(at: part)   // a leftover half-copy from an earlier try
            try fm.copyItem(at: item, to: part)
            try fm.moveItem(at: part, to: target)
        }
        return Merged(added: added, replacedChat: replacedChat)
    }

    /// Exports bigger than this are not unzipped inside the share extension (little memory,
    /// little time, and it would need two extra copies on the phone). The .zip is saved as it
    /// is, and the app unpacks it with `unpackZips` the next time it opens the drive.
    static let bigZipBytes: Int64 = 100 * 1024 * 1024

    static func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    private static let unpackLock = NSLock()

    /// Unpacks every WhatsApp export .zip lying in `base` (`<account>/WhatsApp/`) into its
    /// chat folder, like a share would, then keeps the .zip in that chat's "Earlier exports/".
    /// A .zip that is not a chat export is left alone; one that fails stays for the next try.
    /// Returns how many chats were unpacked.
    @discardableResult
    static func unpackZips(in base: URL) -> Int {
        guard unpackLock.try() else { return 0 }   // already running (another reload)
        defer { unpackLock.unlock() }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return 0 }
        let work = base.appendingPathComponent(".unpacking", isDirectory: true)   // hidden: scans skip it
        var done = 0
        for zip in items where zip.pathExtension.lowercased() == "zip" {
            try? fm.removeItem(at: work)   // a half-unpacked leftover from an interrupted try
            do {
                guard let staged = try autoreleasepool(invoking: { try stage(files: [zip], in: work) }) else { continue }
                let dest = base.appendingPathComponent(staged.name, isDirectory: true)
                if fm.fileExists(atPath: dest.path) {
                    try merge(staged.folder, into: dest)
                } else {
                    try fm.moveItem(at: staged.folder, to: dest)   // same drive: instant
                }
                let earlier = dest.appendingPathComponent(earlierFolder, isDirectory: true)
                try fm.createDirectory(at: earlier, withIntermediateDirectories: true)
                var keep = earlier.appendingPathComponent(zip.lastPathComponent)
                var n = 2
                while fm.fileExists(atPath: keep.path) {
                    keep = earlier.appendingPathComponent("\(zip.deletingPathExtension().lastPathComponent) \(n).zip"); n += 1
                }
                try fm.moveItem(at: zip, to: keep)
                done += 1
            } catch {
                // Leave the .zip where it is; the next reload tries again.
            }
        }
        try? fm.removeItem(at: work)
        return done
    }

    private static func sameSize(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        let sa = (try? fm.attributesOfItem(atPath: a.path)[.size] as? NSNumber)?.int64Value
        let sb = (try? fm.attributesOfItem(atPath: b.path)[.size] as? NSNumber)?.int64Value
        return sa != nil && sa == sb
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmm"
        return f
    }()
}
