import Foundation

/// The apps whose chats are shown in the Chats tab. The raw value is the folder on the SSD:
/// `<account>/WhatsApp/<chat>/`, `<account>/LINE/<chat>/`.
enum ChatApp: String, CaseIterable, Sendable {
    case whatsApp = "WhatsApp"
    case line = "LINE"

    func parseDated(_ text: String, assumeMonthFirst: Bool = false) -> (messages: [WAMessage], monthFirst: Bool?) {
        switch self {
        case .whatsApp: WhatsAppParser.parseDated(text, assumeMonthFirst: assumeMonthFirst)
        case .line: LineParser.parseDated(text, assumeMonthFirst: assumeMonthFirst)
        }
    }
}

/// Reads LINE's "Export chat history" text file. LINE doesn't document it; this follows
/// public samples, in the languages they exist in:
///
///     [LINE] Chat history with Alice
///     Saved on: 2026/03/08, 22:10
///
///     2026/01/25 Sun
///     07:53⇥Alice⇥morning!
///     08:10⇥Bob⇥"good morning          ← several lines: in quotes
///     how did you sleep?"
///     08:13⇥⇥Alice unsent a message.   ← no sender: a system line
///
/// Pictures, stickers and voice messages are only words here ("[Photo]"); LINE leaves them out.
enum LineParser {
    private static let dateLine = try! NSRegularExpression(pattern:
        #"^(?:([^\d\s,]{1,12})[,.]?\s+)?(\d{1,4})\s?[./\-年]\s?(\d{1,2})\s?[./\-月]\s?(\d{1,4})日?\.?\s*(?:[(（]?([^\d\s()（）]{1,14})[)）]?)?\s*$"#)
    private static let messageLine = try! NSRegularExpression(pattern:
        #"^(上午|下午|午前|午後|오전|오후|AM|PM|am|pm)?\s?(\d{1,2}):(\d{2})(?:[\s\x{202F}\x{00A0}]?([AaPp])\.?[Mm]\.?)?\t(.*)$"#)

    /// The first line of every export starts with "[LINE]".
    static func isExport(_ text: String) -> Bool {
        text.prefix(40).trimmingCharacters(in: ignorable).hasPrefix("[LINE]")
    }

    private static let ignorable = CharacterSet(charactersIn: "\u{FEFF}\u{200E}\u{200F}").union(.whitespacesAndNewlines)

    /// The chat's name from the first line: "[LINE] Aliceとのトーク履歴" → "Alice".
    static func chatName(_ text: String) -> String? {
        guard isExport(text) else { return nil }
        let first = text.trimmingCharacters(in: ignorable).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let title = first.dropFirst("[LINE]".count).trimmingCharacters(in: ignorable)
        let before = ["Chat history with ", "Chat history in ", "Chat with ", "與", "与", "ประวัติการแชทกับ", "Riwayat obrolan dengan ", "Riwayat obrolan di "]
        let after = ["とのトーク履歴", "のトーク履歴", "的聊天記錄", "的聊天紀錄", "的聊天记录", "님과의 대화", "님과 대화한 내용"]
        var name = title
        var cut = false
        for a in after where name.hasSuffix(a) { name = String(name.dropLast(a.count)); cut = true; break }
        for b in before where name.lowercased().hasPrefix(b.lowercased()) {
            // "與…" alone may be how the chat's own name starts.
            if b.count == 1 && !cut { continue }
            name = String(name.dropFirst(b.count)); break
        }
        name = name.trimmingCharacters(in: ignorable)
        return name.isEmpty ? (title.isEmpty ? nil : title) : name
    }

    private struct Day { let a: Int, b: Int, c: Int; let weekday: Int? }
    private struct Raw { let day: Int; let hour: Int; let minute: Int; let sender: String?; var lines: [String] }

    static func parse(_ text: String) -> [WAMessage] { parseDated(text).messages }

    static func parseDated(_ text: String, assumeMonthFirst: Bool = false) -> (messages: [WAMessage], monthFirst: Bool?) {
        var days: [Day] = []
        var raws: [Raw] = []
        var lines: [String] = []
        text.enumerateLines { line, _ in lines.append(line) }
        var quoteEnd = -1      // up to this line everything belongs to a message in quotes
        for (n, line) in lines.enumerated() {
            let range = NSRange(location: 0, length: (line as NSString).length)
            if let m = messageLine.firstMatch(in: line, range: range) {
                func g(_ i: Int) -> String? { group(m, i, line) }
                var h = (Int(g(2)!) ?? 0) % 24
                let mark = (g(1) ?? g(4) ?? "").lowercased()
                if ["下午", "午後", "오후", "pm", "p"].contains(mark) && h < 12 { h += 12 }
                if ["上午", "午前", "오전", "am", "a"].contains(mark) && h == 12 { h = 0 }
                let parts = (g(5) ?? "").split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                // One column, or an empty name: "Alice unsent a message."
                let sender = parts.count == 2 ? parts[0].trimmingCharacters(in: ignorable) : ""
                let body = parts.count == 2 ? parts[1] : parts.first ?? ""
                raws.append(Raw(day: days.count - 1, hour: h, minute: Int(g(3)!) ?? 0, sender: sender.isEmpty ? nil : sender, lines: [body]))
                if body.hasPrefix("\"") {
                    // Ends at the last closing quote before the next message. None: just a message that starts with one.
                    var k = n + 1
                    while k < lines.count, messageLine.firstMatch(in: lines[k], range: NSRange(location: 0, length: (lines[k] as NSString).length)) == nil {
                        if lines[k].hasSuffix("\"") { quoteEnd = k }
                        k += 1
                    }
                }
            } else if n > quoteEnd, let day = day(line, range) {
                days.append(day)
            } else if !raws.isEmpty, raws[raws.count - 1].day == days.count - 1 {
                raws[raws.count - 1].lines.append(line)
            }
        }

        // Order of day and month: the year in front, a value above 12, or the weekday tells.
        let yearFirst = days.contains { $0.a > 31 }
        var known: Bool? = yearFirst ? false : nil
        if !yearFirst {
            if days.contains(where: { $0.a > 12 }) { known = false }
            else if days.contains(where: { $0.b > 12 }) { known = true }
            else {
                let dayVotes = days.filter { $0.weekday != nil && weekday(of: $0, yearFirst: false, monthFirst: false) == $0.weekday }.count
                let monthVotes = days.filter { $0.weekday != nil && weekday(of: $0, yearFirst: false, monthFirst: true) == $0.weekday }.count
                if dayVotes != monthVotes { known = monthVotes > dayVotes }
            }
        }
        let monthFirst = known ?? assumeMonthFirst

        let cal = calendar
        let comps = days.map { components($0, yearFirst: yearFirst, monthFirst: monthFirst) }
        var out: [WAMessage] = []
        out.reserveCapacity(raws.count)
        for (i, r) in raws.enumerated() {
            var date: Date?
            if comps.indices.contains(r.day) {
                var c = comps[r.day]
                c.hour = r.hour; c.minute = r.minute; c.second = 0
                date = cal.date(from: c)
            }
            out.append(WAMessage(id: i, date: date, sender: r.sender, text: body(r.lines), attachment: nil))
        }
        return (out, known)
    }

    private static func group(_ m: NSTextCheckingResult, _ i: Int, _ line: String) -> String? {
        let r = m.range(at: i)
        return r.location == NSNotFound ? nil : (line as NSString).substring(with: r)
    }

    private static func day(_ line: String, _ range: NSRange) -> Day? {
        guard range.length >= 8, range.length <= 48, let m = dateLine.firstMatch(in: line, range: range) else { return nil }
        let a = Int(group(m, 2, line)!) ?? 0, b = Int(group(m, 3, line)!) ?? 0, c = Int(group(m, 4, line)!) ?? 0
        let ok = a >= 1000 ? (1...12).contains(b) && (1...31).contains(c)
            : c >= 1000 && (1...31).contains(a) && (1...31).contains(b) && min(a, b) <= 12
        guard ok else { return nil }
        let name = (group(m, 1, line) ?? group(m, 5, line) ?? "").lowercased()
        let week = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"].firstIndex { name.hasPrefix($0) }.map { $0 + 1 }
        return Day(a: a, b: b, c: c, weekday: week)
    }

    private static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal
    }

    private static func components(_ d: Day, yearFirst: Bool, monthFirst: Bool) -> DateComponents {
        if d.a > 31 { return DateComponents(year: d.a, month: d.b, day: d.c) }
        return monthFirst ? DateComponents(year: d.c, month: d.a, day: d.b) : DateComponents(year: d.c, month: d.b, day: d.a)
    }

    private static func weekday(of d: Day, yearFirst: Bool, monthFirst: Bool) -> Int? {
        calendar.date(from: components(d, yearFirst: yearFirst, monthFirst: monthFirst)).map { calendar.component(.weekday, from: $0) }
    }

    /// Blank lines before the next date are layout. Several lines come in quotes, which go.
    private static func body(_ lines: [String]) -> String {
        var l = lines
        while l.count > 1, l.last!.trimmingCharacters(in: .whitespaces).isEmpty { l.removeLast() }
        var t = l.joined(separator: "\n")
        if l.count > 1, t.hasPrefix("\""), t.hasSuffix("\"") {
            t = String(t.dropFirst().dropLast()).replacingOccurrences(of: "\"\"", with: "\"")
        }
        return t.trimmingCharacters(in: ignorable)
    }

    // MARK: Sharing

    static func text(_ messages: [WAMessage], chat: String) -> String {
        let cal = calendar
        func f(_ format: String) -> DateFormatter {
            let x = DateFormatter()
            x.locale = Locale(identifier: "en_US_POSIX"); x.calendar = cal; x.dateFormat = format
            return x
        }
        let day = f("yyyy/MM/dd EEE"), time = f("HH:mm")
        var out = "[LINE] Chat history with \(chat)\nSaved on: \(f("yyyy/MM/dd, HH:mm").string(from: Date()))\n"
        var last = ""
        for m in messages {
            let d = m.date.map(day.string(from:)) ?? ""
            if d != last { out += "\n\(d)\n"; last = d }
            let body = m.text.contains("\n") ? "\"" + m.text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : m.text
            out += "\(m.date.map(time.string(from:)) ?? "00:00")\t\(m.sender ?? "")\t\(body)\n"
        }
        return out
    }
}

/// Saving a LINE export into `<account>/LINE/<chat>/_chat.txt`, exactly as LINE wrote it.
/// Exporting the chat again works like WhatsApp's: WhatsAppArchive.merge keeps the older text.
enum LineArchive {
    /// If one of the shared files or texts is a LINE export, puts it into a folder under `tmp`.
    static func stage(files: [URL], texts: [String], in tmp: URL) throws -> WhatsAppArchive.Staged? {
        let data = files.lazy.filter { $0.pathExtension.lowercased() == "txt" || $0.pathExtension.isEmpty }
            .compactMap { file -> Data? in
                guard let h = try? FileHandle(forReadingFrom: file) else { return nil }
                defer { try? h.close() }
                guard let head = try? h.read(upToCount: 200), LineParser.isExport(String(decoding: head, as: UTF8.self)) else { return nil }
                return try? Data(contentsOf: file)
            }.first ?? texts.first(where: LineParser.isExport).map { Data($0.utf8) }
        guard let data else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let messages = LineParser.parse(text)
        guard !messages.isEmpty else { return nil }    // a layout we can't read: better kept as a note
        let out = tmp.appendingPathComponent("line-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try data.write(to: out.appendingPathComponent(WhatsAppArchive.chatFile))
        return .init(app: .line, name: WhatsAppArchive.safeName(LineParser.chatName(text) ?? "LINE"), folder: out, messages: messages.count, media: 0)
    }
}
