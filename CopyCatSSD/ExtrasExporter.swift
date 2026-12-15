import Contacts
import EventKit
import Foundation

struct SimpleError: LocalizedError {
    let text: String
    init(_ text: String.LocalizationValue) { self.text = String(localized: text) }
    var errorDescription: String? { text }
}

/// Contacts → .vcf and calendar → .ics, both openable on any computer.
enum ExtrasExporter {
    static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmm"
        return f.string(from: Date())
    }

    @MainActor
    static func exportContacts(to root: URL) async throws -> String {
        let granted = try await CNContactStore().requestAccess(for: .contacts)
        guard granted else { throw SimpleError("没有联系人权限：到 设置 → CopyCat SSD → 通讯录 打开") }
        let (data, count) = try await Task.detached(priority: .userInitiated) { () -> (Data, Int) in
            let store = CNContactStore()
            let request = CNContactFetchRequest(keysToFetch: [CNContactVCardSerialization.descriptorForRequiredKeys()])
            var list: [CNContact] = []
            try store.enumerateContacts(with: request) { contact, _ in list.append(contact) }
            return (try CNContactVCardSerialization.data(with: list), list.count)
        }.value
        if sameAsLast(data, .contacts, root) { return String(localized: "联系人 \(count) 个，跟上次一样") }
        let dir = root.appendingPathComponent("Contacts", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "contacts-\(stamp()).vcf"
        try data.write(to: dir.appendingPathComponent(name))
        return String(localized: "联系人 \(count) 个，已存到 SSD")
    }

    @MainActor
    static func exportCalendar(to root: URL) async throws -> String {
        let store = EKEventStore()
        guard try await store.requestFullAccessToEvents() else {
            throw SimpleError("没有日历权限：到 设置 → CopyCat SSD → 日历 打开")
        }
        let cal = Calendar.current
        let now = Date()
        let end = cal.date(byAdding: .year, value: 3, to: now)!
        var chunkStart = cal.date(byAdding: .year, value: -15, to: now)!
        var seen = Set<String>()
        var events: [EKEvent] = []
        // EventKit only searches up to 4 years at a time.
        while chunkStart < end {
            let chunkEnd = min(cal.date(byAdding: .year, value: 1, to: chunkStart)!, end)
            let predicate = store.predicateForEvents(withStart: chunkStart, end: chunkEnd, calendars: nil)
            for e in store.events(matching: predicate) {
                let key = (e.calendarItemExternalIdentifier ?? e.eventIdentifier ?? UUID().uuidString)
                    + "@\(e.startDate.timeIntervalSince1970)"
                if seen.insert(key).inserted { events.append(e) }
            }
            chunkStart = chunkEnd
        }
        let ics = ICSWriter.make(events)
        if sameAsLast(Data(ics.utf8), .calendar, root) { return String(localized: "日历事件 \(events.count) 个，跟上次一样") }
        let dir = root.appendingPathComponent("Calendar", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "calendar-\(stamp()).ics"
        try Data(ics.utf8).write(to: dir.appendingPathComponent(name))
        return String(localized: "日历事件 \(events.count) 个，已存到 SSD")
    }

    /// All reminders (done and not done, every list) → .ics (VTODO) for apps + .csv for Excel.
    @MainActor
    static func exportReminders(to root: URL) async throws -> String {
        let store = EKEventStore()
        guard try await store.requestFullAccessToReminders() else {
            throw SimpleError("没有提醒事项权限：到 设置 → CopyCat SSD → 提醒事项 打开")
        }
        let reminders: [EKReminder] = await withCheckedContinuation { cont in
            store.fetchReminders(matching: store.predicateForReminders(in: nil)) { cont.resume(returning: $0 ?? []) }
        }
        let sorted = reminders.sorted {
            let a = ($0.calendar?.title ?? "", $0.isCompleted ? 1 : 0, $0.creationDate ?? .distantPast)
            let b = ($1.calendar?.title ?? "", $1.isCompleted ? 1 : 0, $1.creationDate ?? .distantPast)
            return a < b
        }
        let todos = Data(ICSWriter.makeTodos(sorted).utf8)
        let open = sorted.filter { !$0.isCompleted }.count
        if sameAsLast(todos, .reminders, root) { return String(localized: "提醒事项 \(sorted.count) 个，跟上次一样") }
        let dir = root.appendingPathComponent("Reminders", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let s = stamp()
        try todos.write(to: dir.appendingPathComponent("reminders-\(s).ics"))
        try ReminderCSV.make(sorted).write(to: dir.appendingPathComponent("reminders-\(s).csv"))
        return String(localized: "提醒事项 \(sorted.count) 个（未完成 \(open)），已存到 SSD")
    }
}

extension ExtrasExporter {
    /// The extras that go along with "Start Backup" (ticked on the backup page).
    enum Extra: String, CaseIterable, Identifiable {
        case contacts, calendar, reminders
        var id: String { rawValue }
        var key: String { "alsoBackup.\(rawValue)" }
        var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
        var title: String {
            switch self {
            case .contacts: return String(localized: "联系人")
            case .calendar: return String(localized: "日历")
            case .reminders: return String(localized: "提醒事项")
            }
        }
        var icon: String {
            switch self {
            case .contacts: return "person.crop.circle"
            case .calendar: return "calendar"
            case .reminders: return "checklist"
            }
        }
        @MainActor func export(to root: URL) async throws -> String {
            switch self {
            case .contacts: return try await exportContacts(to: root)
            case .calendar: return try await exportCalendar(to: root)
            case .reminders: return try await exportReminders(to: root)
            }
        }
        /// Asks iOS for access when the box is ticked, so the backup itself never stops to ask.
        @MainActor func requestAccess() async -> Bool {
            switch self {
            case .contacts: return (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
            case .calendar: return (try? await EKEventStore().requestFullAccessToEvents()) ?? false
            case .reminders: return (try? await EKEventStore().requestFullAccessToReminders()) ?? false
            }
        }
    }

    /// Exports every ticked extra; one result line each.
    @MainActor
    static func runSelected(root: URL) async -> [String] {
        var lines: [String] = []
        for extra in Extra.allCases where extra.isOn {
            do { lines.append("✅ " + (try await extra.export(to: root))) }
            catch { lines.append("❌ " + error.localizedDescription) }
        }
        return lines
    }

    /// True when the newest file of this kind already holds the same thing
    /// (ignoring the DTSTAMP export time), so a backup without changes adds no file.
    static func sameAsLast(_ data: Data, _ kind: ExtrasImporter.Kind, _ root: URL) -> Bool {
        guard let last = ExtrasImporter.files(kind, in: root).first, let old = try? Data(contentsOf: last) else { return false }
        func norm(_ d: Data) -> String {
            String(decoding: d, as: UTF8.self).components(separatedBy: .newlines)
                .filter { !$0.hasPrefix("DTSTAMP:") && !$0.hasPrefix("REV:") && !$0.isEmpty }
                .joined(separator: "\n")
        }
        return norm(old) == norm(data)
    }
}

/// Excel-friendly CSV (UTF-8 with BOM so Chinese shows correctly).
enum ReminderCSV {
    static func make(_ items: [EKReminder]) -> Data {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        func date(_ c: DateComponents?) -> String {
            guard let c, let d = Calendar.current.date(from: c) else { return "" }
            f.dateFormat = c.hour == nil ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm"
            return f.string(from: d)
        }
        func plain(_ d: Date?) -> String {
            guard let d else { return "" }
            f.dateFormat = "yyyy-MM-dd HH:mm"
            return f.string(from: d)
        }
        func cell(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        func priority(_ p: Int) -> String {
            switch p {
            case 1...4: return String(localized: "高")
            case 5: return String(localized: "中")
            case 6...9: return String(localized: "低")
            default: return ""
            }
        }
        var rows = [String(localized: "清单,标题,备注,到期,优先级,已完成,完成时间,建立时间,链接")]
        for r in items {
            rows.append([
                r.calendar?.title ?? "", r.title ?? "", r.notes ?? "", date(r.dueDateComponents),
                priority(r.priority), r.isCompleted ? String(localized: "是") : "", plain(r.completionDate), plain(r.creationDate),
                r.url?.absoluteString ?? "",
            ].map(cell).joined(separator: ","))
        }
        return Data([0xEF, 0xBB, 0xBF]) + Data(rows.joined(separator: "\r\n").utf8)
    }
}

/// Minimal RFC 5545 writer. Repeating events are written as their individual
/// occurrences, which is what an archive wants anyway.
enum ICSWriter {
    static func make(_ events: [EKEvent]) -> String {
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//SSD Backup//iOS//EN", "CALSCALE:GREGORIAN"]
        let now = utc(Date())
        for e in events {
            lines.append("BEGIN:VEVENT")
            let uid = (e.calendarItemExternalIdentifier ?? e.eventIdentifier ?? UUID().uuidString) + "-" + utc(e.startDate)
            lines.append("UID:" + escape(uid))
            lines.append("DTSTAMP:" + now)
            if e.isAllDay {
                lines.append("DTSTART;VALUE=DATE:" + day(e.startDate))
                let endDay = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: e.endDate))!
                lines.append("DTEND;VALUE=DATE:" + day(endDay))
            } else {
                lines.append("DTSTART:" + utc(e.startDate))
                lines.append("DTEND:" + utc(e.endDate))
            }
            lines.append("SUMMARY:" + escape(e.title ?? ""))
            if let loc = e.location, !loc.isEmpty { lines.append("LOCATION:" + escape(loc)) }
            if let notes = e.notes, !notes.isEmpty { lines.append("DESCRIPTION:" + escape(notes)) }
            if let url = e.url { lines.append("URL:" + escape(url.absoluteString)) }
            if let calTitle = e.calendar?.title { lines.append("CATEGORIES:" + escape(calTitle)) }
            // Birthdays / holidays / subscriptions come back by themselves; the import skips these.
            if let c = e.calendar, c.type == .birthday || c.type == .subscription || !c.allowsContentModifications {
                lines.append("X-COPYCAT-READONLY:1")
            }
            lines.append("END:VEVENT")
        }
        lines.append("END:VCALENDAR")
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    static func makeTodos(_ items: [EKReminder]) -> String {
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//CopyCat SSD//iOS//EN"]
        let now = utc(Date())
        for r in items {
            lines.append("BEGIN:VTODO")
            lines.append("UID:" + escape(r.calendarItemExternalIdentifier ?? r.calendarItemIdentifier))
            lines.append("DTSTAMP:" + now)
            if let c = r.creationDate { lines.append("CREATED:" + utc(c)) }
            lines.append("SUMMARY:" + escape(r.title ?? ""))
            if let n = r.notes, !n.isEmpty { lines.append("DESCRIPTION:" + escape(n)) }
            if let c = r.dueDateComponents, let d = Calendar.current.date(from: c) {
                lines.append(c.hour == nil ? "DUE;VALUE=DATE:" + day(d) : "DUE:" + utc(d))
            }
            if r.priority > 0 { lines.append("PRIORITY:\(r.priority)") }
            if r.isCompleted {
                lines.append("STATUS:COMPLETED")
                if let d = r.completionDate { lines.append("COMPLETED:" + utc(d)) }
            } else {
                lines.append("STATUS:NEEDS-ACTION")
            }
            if let url = r.url { lines.append("URL:" + escape(url.absoluteString)) }
            if let list = r.calendar?.title { lines.append("CATEGORIES:" + escape(list)) }
            lines.append("END:VTODO")
        }
        lines.append("END:VCALENDAR")
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    private static let utcFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return f
    }()

    static func utc(_ d: Date) -> String { utcFormatter.string(from: d) }
    static func day(_ d: Date) -> String { dayFormatter.string(from: d) }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "")
    }

    /// Lines longer than 75 bytes are folded (never splitting a UTF-8 character).
    static func fold(_ line: String) -> String {
        var out = ""
        var bytes = 0
        for ch in line {
            let n = String(ch).utf8.count
            if bytes + n > 74 {
                out += "\r\n "
                bytes = 1
            }
            out.append(ch)
            bytes += n
        }
        return out
    }
}
