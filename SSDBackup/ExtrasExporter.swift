import Contacts
import EventKit
import Foundation

struct SimpleError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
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
        guard granted else { throw SimpleError("没有联系人权限：到 设置 → SSD 备份 → 通讯录 打开") }
        let (data, count) = try await Task.detached(priority: .userInitiated) { () -> (Data, Int) in
            let store = CNContactStore()
            let request = CNContactFetchRequest(keysToFetch: [CNContactVCardSerialization.descriptorForRequiredKeys()])
            var list: [CNContact] = []
            try store.enumerateContacts(with: request) { contact, _ in list.append(contact) }
            return (try CNContactVCardSerialization.data(with: list), list.count)
        }.value
        let dir = root.appendingPathComponent("Contacts", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "contacts-\(stamp()).vcf"
        try data.write(to: dir.appendingPathComponent(name))
        return "联系人 \(count) 个 → Contacts/\(name)"
    }

    @MainActor
    static func exportCalendar(to root: URL) async throws -> String {
        let store = EKEventStore()
        guard try await store.requestFullAccessToEvents() else {
            throw SimpleError("没有日历权限：到 设置 → SSD 备份 → 日历 打开")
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
        let dir = root.appendingPathComponent("Calendar", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "calendar-\(stamp()).ics"
        try Data(ics.utf8).write(to: dir.appendingPathComponent(name))
        return "日历事件 \(events.count) 个 → Calendar/\(name)"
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
            lines.append("END:VEVENT")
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
