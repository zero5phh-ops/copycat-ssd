import Foundation

/// Joins several exports of one chat into the whole conversation. WhatsApp caps an export
/// (about 10,000 messages with media), so a later export of a long chat starts later than an
/// earlier one; a message cleared in WhatsApp is also missing from later exports. The files
/// LINE exports are joined the same way. The files on the SSD are only read: the latest `_chat.txt` and the older ones in "Earlier exports/".
enum WhatsAppMerge {

    /// The chat in `folder`, and how many exports it was put together from.
    static func load(_ folder: URL, app: ChatApp = .whatsApp) -> (messages: [WAMessage], exports: Int)? {
        guard let latest = try? Data(contentsOf: folder.appendingPathComponent(WhatsAppArchive.chatFile)) else { return nil }
        let earlier = folder.appendingPathComponent(WhatsAppArchive.earlierFolder, isDirectory: true)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: earlier.path)) ?? [])
            .filter { $0.hasPrefix("_chat") && $0.hasSuffix(".txt") }.sorted()
        var files: [Data] = []
        for name in names {
            guard let data = try? Data(contentsOf: earlier.appendingPathComponent(name)) else { continue }
            // Usually the newer export simply continues the older one: nothing to add.
            if !continues(content(latest, app), content(data, app)) && !files.contains(data) { files.append(data) }
        }
        files.append(latest)
        let texts = files.map { String(decoding: $0, as: UTF8.self) }
        return (join(texts, app: app), texts.count)
    }

    /// LINE writes the moment of saving into the second line, so no two exports start the same.
    private static func content(_ data: Data, _ app: ChatApp) -> Data {
        guard app == .line else { return data }
        let lines = data.split(separator: 10, maxSplits: 2, omittingEmptySubsequences: false)
        return lines.count == 3 ? Data(lines[2]) : data
    }

    private static func continues(_ newer: Data, _ older: Data) -> Bool {
        var end = older.endIndex
        while end > older.startIndex, older[end - 1] == 10 || older[end - 1] == 13 { end -= 1 }
        return newer.starts(with: older[older.startIndex..<end])
    }

    static func join(_ texts: [String], app: ChatApp = .whatsApp) -> [WAMessage] {
        var parsed = texts.map { app.parseDated($0) }
        // "03/04" alone doesn't tell day from month; another export of the same chat may.
        if parsed.contains(where: { $0.monthFirst == true }) {
            for i in parsed.indices where parsed[i].monthFirst == nil {
                parsed[i] = app.parseDated(texts[i], assumeMonthFirst: true)
            }
        }
        // By the last message, not the file date: an old export can be added after a newer one.
        let order = parsed.indices.sorted {
            let a = lastDate(parsed[$0].messages), b = lastDate(parsed[$1].messages)
            return a != b ? a < b : $0 < $1
        }
        guard let first = order.first else { return [] }
        return order.dropFirst().reduce(parsed[first].messages) { merge(older: $0, newer: parsed[$1].messages) }
    }

    private static func lastDate(_ m: [WAMessage]) -> Date { m.last { $0.date != nil }?.date ?? .distantPast }

    /// Everything in `newer`, plus the messages only `older` has, in their place.
    static func merge(older: [WAMessage], newer: [WAMessage]) -> [WAMessage] {
        guard !older.isEmpty else { return newer }
        guard !newer.isEmpty else { return older }
        var result = newer
        let shifts = timeShifts(older: older, newer: newer)
        let seconds = newer.contains { secondsOf($0) != 0 }

        // 1. The same message: same moment, sender, text and attachment, paired one to one.
        //    A sender `newer` doesn't know may be a contact renamed since: then any sender.
        var waiting: [String: [Int]] = [:]
        let names = Set(newer.map { $0.sender ?? "" })
        for i in newer.indices.reversed() {
            let k = key(newer[i], shift: 0)
            waiting[k, default: []].append(i)
            waiting[k + "\u{1}" + (newer[i].sender ?? ""), default: []].append(i)
        }
        var renamed: [String: [String: Int]] = [:]
        var used = [Bool](repeating: false, count: newer.count)
        var leftovers: [(message: WAMessage, after: Int)] = []
        var anchor = -1, shift = shifts[0]
        for m in older {
            var found: Int?
            let who = m.sender ?? ""
            let known = names.contains(who)
            for s in shifts where found == nil {
                let k = key(m, shift: s) + (known ? "\u{1}" + who : "")
                while let i = waiting[k]?.popLast() {
                    if used[i] { continue }
                    found = i; shift = s
                    if !known, let now = newer[i].sender { renamed[who, default: [:]][now, default: 0] += 1 }
                    break
                }
            }
            if let found { used[found] = true; anchor = found }
            else { leftovers.append((WAMessage(id: 0, date: m.date?.addingTimeInterval(shift), sender: m.sender, text: m.text, attachment: m.attachment), anchor)) }
        }
        guard !leftovers.isEmpty else { return newer }
        // One person, one name: the newest.
        let nameNow = renamed.compactMapValues { $0.max { $0.value < $1.value }?.key }
        leftovers = leftovers.map { l in
            let m = l.message
            return (WAMessage(id: 0, date: m.date, sender: m.sender.map { nameNow[$0] ?? $0 }, text: m.text, attachment: m.attachment), l.after)
        }

        // 2. The same message written differently: "image omitted" in an export without
        //    media, or a message edited since.
        var loose: [String: [Int]] = [:]
        for i in newer.indices where !used[i] && newer[i].date != nil { loose[moment(newer[i]), default: []].append(i) }
        leftovers.removeAll { item in
            let old = item.message
            guard old.date != nil, let list = loose[moment(old)] else { return false }
            for (n, i) in list.enumerated() {
                let new = newer[i]
                let same: Bool
                switch (old.attachment, new.attachment) {
                case (.some, nil): same = isPlaceholder(new.text, seconds)
                    if same { result[i] = WAMessage(id: 0, date: new.date, sender: new.sender, text: old.text, attachment: old.attachment) }
                case (nil, .some): same = isPlaceholder(old.text, seconds)
                case (nil, nil): same = plain(new.text).hasSuffix(">") && !plain(new.text).hasPrefix("<") && !plain(old.text).hasSuffix(">")   // "… <This message was edited>"
                default: same = false
                }
                if same { loose[moment(old)]?.remove(at: n); return true }
            }
            return false
        }

        // 3. Put the rest where they belong: after the message they followed, by time.
        var latest: [Date] = []      // newest time seen so far; WhatsApp's own order is kept
        for m in newer { latest.append(max(latest.last ?? .distantPast, m.date ?? .distantPast)) }
        var slots: [Int: [WAMessage]] = [:]
        for item in leftovers {
            var at = item.after + 1
            if let d = item.message.date {
                var lo = 0, hi = latest.count
                while lo < hi { let mid = (lo + hi) / 2; if latest[mid] >= d { hi = mid } else { lo = mid + 1 } }
                at = max(at, lo)
            }
            slots[at, default: []].append(item.message)
        }
        var out: [WAMessage] = []
        out.reserveCapacity(newer.count + leftovers.count)
        func add(_ m: WAMessage) { out.append(WAMessage(id: out.count, date: m.date, sender: m.sender, text: m.text, attachment: m.attachment)) }
        for i in 0...result.count {
            slots[i]?.forEach(add)
            if i < result.count { add(result[i]) }
        }
        return out
    }

    // MARK: Comparing

    private static func secondsOf(_ m: WAMessage) -> Int { m.date.map { Int($0.timeIntervalSince1970) % 60 } ?? 0 }

    private static func plain(_ s: String) -> String {
        String(s.unicodeScalars.filter { $0 != "\u{200E}" && $0 != "\u{200F}" }).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// iPhone numbers the files by their place in the export ("00000012-PHOTO-….jpg"), so the
    /// same photo has another number in an export that starts elsewhere.
    static func mediaName(_ name: String) -> String {
        guard let dash = name.firstIndex(of: "-"), name.distance(from: name.startIndex, to: dash) >= 6,
              name[..<dash].allSatisfy(\.isNumber) else { return name }
        return String(name[name.index(after: dash)...])
    }

    private static func time(_ d: Date?, _ shift: TimeInterval) -> String { d.map { String(Int($0.timeIntervalSince1970 + shift)) } ?? "-" }
    private static func key(_ m: WAMessage, shift: TimeInterval) -> String {
        time(m.date, shift) + "\u{1}" + (m.attachment.map(mediaName) ?? "") + "\u{1}" + plain(m.text)
    }
    private static func moment(_ m: WAMessage) -> String { time(m.date, 0) + "\u{1}" + (m.sender ?? "") }

    /// With seconds in the times, two unmatched messages of one person at one moment are the
    /// same one whatever the language says. Without seconds it must look like "<Media omitted>".
    private static func isPlaceholder(_ text: String, _ seconds: Bool) -> Bool {
        if seconds { return true }
        let t = plain(text)
        return t.hasPrefix("<") && t.hasSuffix(">")
    }

    /// Exports carry the phone's local time, so one made while travelling is hours off. Found
    /// from longer texts that occur once in both. The most likely shift first; always has one.
    private static func timeShifts(older: [WAMessage], newer: [WAMessage]) -> [TimeInterval] {
        func once(_ list: [WAMessage]) -> [String: Date] {
            var seen: [String: Date?] = [:]
            for m in list where m.attachment == nil {
                guard let d = m.date else { continue }
                let t = plain(m.text)
                guard t.count >= 8 else { continue }
                seen[t] = seen[t] == nil ? .some(d) : .some(nil)
            }
            return seen.compactMapValues { $0 }
        }
        let new = once(newer)
        var votes: [Int: Int] = [:]
        for (t, d) in once(older) {
            guard let n = new[t] else { continue }
            let diff = Int(n.timeIntervalSince(d))
            if diff % 900 == 0, abs(diff) <= 26 * 3600 { votes[diff, default: 0] += 1 }
        }
        // A short chat has few long texts; two are enough when nothing speaks for "no shift".
        let enough = votes[0] == nil ? 2 : 3
        var out = votes.filter { $0.value >= enough }.sorted { $0.value != $1.value ? $0.value > $1.value : abs($0.key) < abs($1.key) }.map { TimeInterval($0.key) }
        if !out.contains(0) { out.append(0) }
        return out
    }

    // MARK: Sharing

    /// The whole chat as one text file, in WhatsApp's own layout.
    static func text(_ messages: [WAMessage]) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd/MM/yyyy, HH:mm:ss"
        return messages.map { m in
            var body = m.attachment.map { "<attached: \($0)>" } ?? ""
            if !m.text.isEmpty { body += (body.isEmpty ? "" : "\n") + m.text }
            return "[\(m.date.map(f.string(from:)) ?? "01/01/1970, 00:00:00")] " + (m.sender.map { $0 + ": " } ?? "") + body
        }.joined(separator: "\n") + "\n"
    }
}

extension ChatApp {
    /// A whole chat as one text file, in that app's own layout.
    func text(_ messages: [WAMessage], chat: String) -> String {
        switch self {
        case .whatsApp: WhatsAppMerge.text(messages)
        case .line: LineParser.text(messages, chat: chat)
        }
    }
}
