import Contacts
import EventKit
import Foundation

/// The other direction of ExtrasExporter: .vcf / .ics on the SSD → back into the
/// phone's Contacts, Calendar and Reminders. Reads the SSD only; never changes it.
/// Anything that is already on the phone is skipped, so importing twice is harmless.
enum ExtrasImporter {
    enum Kind: String, Identifiable {
        case contacts, calendar, reminders
        var id: String { rawValue }
        var folder: String {
            switch self {
            case .contacts: return "Contacts"
            case .calendar: return "Calendar"
            case .reminders: return "Reminders"
            }
        }
        var ext: String { self == .contacts ? "vcf" : "ics" }
    }

    /// Backup files of one kind in an account folder, newest first.
    static func files(_ kind: Kind, in root: URL) -> [URL] {
        let dir = root.appendingPathComponent(kind.folder, isDirectory: true)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let list = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return list
            .filter { $0.pathExtension.lowercased() == kind.ext }
            .sorted { modified($0) > modified($1) }
    }

    static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    static func run(_ kind: Kind, from file: URL) async throws -> String {
        switch kind {
        case .contacts: return try await importContacts(from: file)
        case .calendar: return try await importCalendar(from: file)
        case .reminders: return try await importReminders(from: file)
        }
    }

    // MARK: Contacts

    struct Count { var added = 0, skipped = 0, readOnly = 0 }

    @MainActor
    static func importContacts(from file: URL) async throws -> String {
        let incoming = try await Task.detached { try CNContactVCardSerialization.contacts(with: Data(contentsOf: file)) }.value
        let n = try await addContacts(incoming)
        return String(localized: "联系人：新增 \(n.added) 个，跳过 \(n.skipped) 个（手机上已有）")
    }

    /// Adds the contacts the phone doesn't have yet.
    @MainActor
    static func addContacts(_ incoming: [CNContact]) async throws -> Count {
        guard try await CNContactStore().requestAccess(for: .contacts) else {
            throw SimpleError("没有联系人权限：到 设置 → CopyCat SSD → 通讯录 打开")
        }
        let (added, skipped) = try await Task.detached(priority: .userInitiated) { () -> (Int, Int) in
            let store = CNContactStore()
            let keys = [CNContactGivenNameKey, CNContactMiddleNameKey, CNContactFamilyNameKey,
                        CNContactOrganizationNameKey, CNContactPhoneNumbersKey, CNContactEmailAddressesKey] as [CNKeyDescriptor]
            var known = Set<String>()
            try store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, _ in
                known.formUnion(fingerprints(c))
            }
            var added = 0, skipped = 0
            var request = CNSaveRequest()
            var pending = 0
            for c in incoming {
                let prints = fingerprints(c)
                if prints.isEmpty || !prints.isDisjoint(with: known) { skipped += 1; continue }
                known.formUnion(prints)
                guard let m = c.mutableCopy() as? CNMutableContact else { continue }
                request.add(m, toContainerWithIdentifier: nil)
                pending += 1
                if pending == 100 {
                    try store.execute(request)
                    added += pending; pending = 0; request = CNSaveRequest()
                }
            }
            if pending > 0 { try store.execute(request); added += pending }
            return (added, skipped)
        }.value
        return Count(added: added, skipped: skipped)
    }

    /// Same person = same name and a shared phone number or email
    /// (or, with neither, the same name alone).
    static func fingerprints(_ c: CNContact) -> Set<String> {
        func has(_ k: String) -> Bool { c.isKeyAvailable(k) }
        let parts = [CNContactGivenNameKey, CNContactMiddleNameKey, CNContactFamilyNameKey].filter(has).map { key -> String in
            switch key {
            case CNContactGivenNameKey: return c.givenName
            case CNContactMiddleNameKey: return c.middleName
            default: return c.familyName
            }
        }
        var name = parts.joined().lowercased().filter { !$0.isWhitespace }
        if name.isEmpty, has(CNContactOrganizationNameKey) { name = c.organizationName.lowercased().filter { !$0.isWhitespace } }
        var handles: [String] = []
        if has(CNContactPhoneNumbersKey) {
            for p in c.phoneNumbers {
                let digits = p.value.stringValue.filter(\.isNumber)
                if digits.count >= 6 { handles.append("p" + String(digits.suffix(8))) }
            }
        }
        if has(CNContactEmailAddressesKey) {
            for e in c.emailAddresses { handles.append("e" + (e.value as String).lowercased()) }
        }
        if handles.isEmpty { return name.isEmpty ? [] : ["n:" + name] }
        return Set(handles.map { name + "|" + $0 })
    }

    // MARK: Calendar

    @MainActor
    static func importCalendar(from file: URL) async throws -> String {
        let text = try String(contentsOf: file, encoding: .utf8)
        let n = try await addEvents(ICSReader.parse(text).filter { $0.name == "VEVENT" })
        if n.readOnly > 0 {
            return String(localized: "日历：新增 \(n.added) 个，跳过 \(n.skipped) 个（手机上已有），生日/假期等订阅日历 \(n.readOnly) 个不用导入")
        }
        return String(localized: "日历：新增 \(n.added) 个，跳过 \(n.skipped) 个（手机上已有）")
    }

    /// Adds the events the phone doesn't have yet; leaves out birthday/holiday/subscribed ones.
    @MainActor
    static func addEvents(_ events: [ICSReader.Component]) async throws -> Count {
        let store = EKEventStore()
        guard try await store.requestFullAccessToEvents() else {
            throw SimpleError("没有日历权限：到 设置 → CopyCat SSD → 日历 打开")
        }
        var added = 0, skipped = 0, readOnly = 0

        // What is already on the phone, over the span the file covers.
        var known = Set<String>()
        let starts = events.compactMap { $0.date("DTSTART")?.date }
        if let first = starts.min(), let last = starts.max() {
            let cal = Calendar.current
            var from = cal.date(byAdding: .day, value: -1, to: first)!
            let to = cal.date(byAdding: .day, value: 2, to: last)!
            while from < to {
                let next = min(cal.date(byAdding: .year, value: 1, to: from)!, to)
                for e in store.events(matching: store.predicateForEvents(withStart: from, end: next, calendars: nil)) {
                    known.insert(eventKey(e.title ?? "", e.startDate))
                }
                from = next
            }
        }

        // Older backups have no read-only mark: also go by the names of such calendars.
        let readOnlyNames = Set(store.calendars(for: .event).filter { $0.type == .birthday || $0.type == .subscription }.map(\.title))
            .union(["Birthdays", "生日", "Siri Suggestions", "Siri 建议"])
        var calendars = Dictionary(store.calendars(for: .event).map { ($0.title, $0) }, uniquingKeysWith: { a, b in a.allowsContentModifications ? a : b })
        var pending = 0
        for v in events {
            guard let start = v.date("DTSTART") else { skipped += 1; continue }
            let title = v.text("SUMMARY") ?? ""
            let key = eventKey(title, start.date)
            if known.contains(key) { skipped += 1; continue }
            let calName = v.text("CATEGORIES")
            // Birthdays, holidays and other subscribed calendars come back on their own.
            if v.text("X-COPYCAT-READONLY") != nil || calName.map(readOnlyNames.contains) == true { readOnly += 1; continue }
            if let calName, let existing = calendars[calName], !existing.allowsContentModifications { readOnly += 1; continue }
            guard let target = calendar(named: calName, in: store, cache: &calendars, type: .event) else { skipped += 1; continue }

            let e = EKEvent(eventStore: store)
            e.calendar = target
            e.title = title
            e.isAllDay = start.dateOnly
            e.startDate = start.date
            if let end = v.date("DTEND")?.date, end > start.date {
                e.endDate = start.dateOnly ? end.addingTimeInterval(-1) : end
            } else {
                e.endDate = start.dateOnly ? start.date.addingTimeInterval(86_399) : start.date.addingTimeInterval(3600)
            }
            e.location = v.text("LOCATION")
            e.notes = v.text("DESCRIPTION")
            if let u = v.text("URL") { e.url = URL(string: u) }
            try store.save(e, span: .thisEvent, commit: false)
            known.insert(key)
            added += 1; pending += 1
            if pending == 100 { try store.commit(); pending = 0 }
        }
        if pending > 0 { try store.commit() }
        return Count(added: added, skipped: skipped, readOnly: readOnly)
    }

    static func eventKey(_ title: String, _ start: Date) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines) + "|" + String(Int(start.timeIntervalSince1970 / 60))
    }

    /// The writable calendar/list with this name; made if missing; else the default one.
    @MainActor
    static func calendar(named name: String?, in store: EKEventStore, cache: inout [String: EKCalendar], type: EKEntityType) -> EKCalendar? {
        let fallback = type == .event ? store.defaultCalendarForNewEvents : store.defaultCalendarForNewReminders()
        guard let name, !name.isEmpty else { return fallback }
        if let c = cache[name], c.allowsContentModifications { return c }
        guard let source = fallback?.source else { return fallback }
        let c = EKCalendar(for: type, eventStore: store)
        c.title = name
        c.source = source
        do { try store.saveCalendar(c, commit: true) } catch { return fallback }
        cache[name] = c
        return c
    }

    // MARK: Reminders

    @MainActor
    static func importReminders(from file: URL) async throws -> String {
        let text = try String(contentsOf: file, encoding: .utf8)
        let n = try await addReminders(ICSReader.parse(text).filter { $0.name == "VTODO" })
        return String(localized: "提醒事项：新增 \(n.added) 个，跳过 \(n.skipped) 个（手机上已有）")
    }

    /// Adds the reminders the phone doesn't have yet.
    @MainActor
    static func addReminders(_ todos: [ICSReader.Component]) async throws -> Count {
        let store = EKEventStore()
        guard try await store.requestFullAccessToReminders() else {
            throw SimpleError("没有提醒事项权限：到 设置 → CopyCat SSD → 提醒事项 打开")
        }
        let existing: [EKReminder] = await withCheckedContinuation { cont in
            store.fetchReminders(matching: store.predicateForReminders(in: nil)) { cont.resume(returning: $0 ?? []) }
        }
        var known = Set(existing.map { reminderKey($0.title ?? "", $0.dueDateComponents.flatMap { Calendar.current.date(from: $0) }) })
        var lists = Dictionary(store.calendars(for: .reminder).map { ($0.title, $0) }, uniquingKeysWith: { a, b in a.allowsContentModifications ? a : b })
        var added = 0, skipped = 0, pending = 0
        for v in todos {
            let title = v.text("SUMMARY") ?? ""
            let due = v.date("DUE")
            let key = reminderKey(title, due?.date)
            if title.isEmpty || known.contains(key) { skipped += 1; continue }
            guard let list = calendar(named: v.text("CATEGORIES"), in: store, cache: &lists, type: .reminder) else { skipped += 1; continue }
            let r = EKReminder(eventStore: store)
            r.calendar = list
            r.title = title
            r.notes = v.text("DESCRIPTION")
            if let due {
                let fields: Set<Calendar.Component> = due.dateOnly ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute]
                r.dueDateComponents = Calendar.current.dateComponents(fields, from: due.date)
            }
            if let p = v.text("PRIORITY").flatMap(Int.init), (0...9).contains(p) { r.priority = p }
            if let u = v.text("URL") { r.url = URL(string: u) }
            if v.text("STATUS") == "COMPLETED" {
                r.isCompleted = true
                if let d = v.date("COMPLETED")?.date { r.completionDate = d }
            }
            try store.save(r, commit: false)
            known.insert(key)
            added += 1; pending += 1
            if pending == 100 { try store.commit(); pending = 0 }
        }
        if pending > 0 { try store.commit() }
        return Count(added: added, skipped: skipped)
    }

    static func reminderKey(_ title: String, _ due: Date?) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines) + "|" + (due.map { String(Int($0.timeIntervalSince1970 / 60)) } ?? "-")
    }
}

/// Minimal RFC 5545 reader: enough for the files this app writes and for
/// ordinary .ics files from other apps (VEVENT / VTODO, dates, text fields).
enum ICSReader {
    struct Prop { let name: String; let params: [String: String]; let value: String }

    struct Component {
        let name: String
        var props: [Prop] = []

        func first(_ n: String) -> Prop? { props.first { $0.name == n } }
        func text(_ n: String) -> String? {
            guard let v = first(n)?.value else { return nil }
            let s = ICSReader.unescape(v)
            return s.isEmpty ? nil : s
        }
        func date(_ n: String) -> (date: Date, dateOnly: Bool)? {
            guard let p = first(n) else { return nil }
            return ICSReader.date(p)
        }

        /// A whole .ics file holding just this item (for sharing one event or reminder).
        func icsFile() -> String {
            var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//CopyCat SSD//iOS//EN", "BEGIN:" + name]
            for p in props where !p.name.hasPrefix("X-COPYCAT") {
                let params = p.params.sorted { $0.key < $1.key }.map { ";\($0.key)=" + ($0.value.contains(where: { ":;,".contains($0) }) ? "\"\($0.value)\"" : $0.value) }.joined()
                lines.append(p.name + params + ":" + p.value)
            }
            lines += ["END:" + name, "END:VCALENDAR"]
            return lines.map(ICSWriter.fold).joined(separator: "\r\n") + "\r\n"
        }
    }

    static func parse(_ text: String) -> [Component] {
        let unfolded = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n ", with: "")
            .replacingOccurrences(of: "\n\t", with: "")
        var out: [Component] = []
        var current: Component?
        var nested = 0   // inside a VALARM etc.
        for raw in unfolded.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            guard let p = prop(line) else { continue }
            if p.name == "BEGIN" {
                if current == nil, p.value == "VEVENT" || p.value == "VTODO" { current = Component(name: p.value) }
                else if current != nil { nested += 1 }
                continue
            }
            if p.name == "END" {
                if nested > 0 { nested -= 1 }
                else if let c = current, p.value == c.name { out.append(c); current = nil }
                continue
            }
            if nested == 0 { current?.props.append(p) }
        }
        return out
    }

    static func prop(_ line: String) -> Prop? {
        // The value starts at the first ':' that is not inside a quoted parameter.
        var inQuote = false
        var split: String.Index?
        for i in line.indices {
            let ch = line[i]
            if ch == "\"" { inQuote.toggle() }
            else if ch == ":" && !inQuote { split = i; break }
        }
        guard let split else { return nil }
        let head = line[..<split].split(separator: ";").map(String.init)
        guard let name = head.first?.uppercased() else { return nil }
        var params: [String: String] = [:]
        for part in head.dropFirst() {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { params[kv[0].uppercased()] = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
        }
        return Prop(name: name, params: params, value: String(line[line.index(after: split)...]))
    }

    static func unescape(_ s: String) -> String {
        var out = ""
        var it = s.makeIterator()
        while let ch = it.next() {
            guard ch == "\\", let n = it.next() else { out.append(ch); continue }
            switch n {
            case "n", "N": out.append("\n")
            default: out.append(n)
            }
        }
        return out
    }

    static func date(_ p: Prop) -> (date: Date, dateOnly: Bool)? {
        let v = p.value.trimmingCharacters(in: .whitespaces)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if p.params["VALUE"] == "DATE" || v.count == 8 {
            f.dateFormat = "yyyyMMdd"
            f.timeZone = .current
            return f.date(from: String(v.prefix(8))).map { ($0, true) }
        }
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        if v.hasSuffix("Z") {
            f.timeZone = TimeZone(identifier: "UTC")
            return f.date(from: String(v.dropLast())).map { ($0, false) }
        }
        f.timeZone = p.params["TZID"].flatMap(TimeZone.init(identifier:)) ?? .current
        return f.date(from: v).map { ($0, false) }
    }
}
