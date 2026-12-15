import SwiftUI

/// One VEVENT / VTODO from a backup, ready to show.
struct ICSItem: Identifiable, Hashable {
    let id: Int
    let comp: ICSReader.Component
    let title: String
    let start: Date?
    let end: Date?
    let allDay: Bool
    let location: String?
    let notes: String?
    let url: String?
    let list: String?
    let readOnly: Bool
    let done: Bool
    let completed: Date?
    let priority: Int

    static func == (a: ICSItem, b: ICSItem) -> Bool { a.id == b.id && a.title == b.title }
    func hash(into h: inout Hasher) { h.combine(id); h.combine(title) }

    var haystack: String { [title, location ?? "", notes ?? "", list ?? ""].joined(separator: " ") }

    static func load(_ file: URL, kind: String) async -> [ICSItem] {
        await Task.detached(priority: .userInitiated) { () -> [ICSItem] in
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
            return ICSReader.parse(text).filter { $0.name == kind }.enumerated().map { i, c in
                let start = c.date(kind == "VEVENT" ? "DTSTART" : "DUE")
                var end = c.date("DTEND")?.date
                if start?.dateOnly == true, let e = end { end = e.addingTimeInterval(-1) }   // DTEND is exclusive
                return ICSItem(
                    id: i, comp: c,
                    title: c.text("SUMMARY") ?? String(localized: "（没有标题）"),
                    start: start?.date, end: end, allDay: start?.dateOnly ?? false,
                    location: c.text("LOCATION"), notes: c.text("DESCRIPTION"), url: c.text("URL"),
                    list: c.text("CATEGORIES"),
                    readOnly: c.text("X-COPYCAT-READONLY") != nil,
                    done: c.text("STATUS") == "COMPLETED",
                    completed: c.date("COMPLETED")?.date,
                    priority: c.text("PRIORITY").flatMap(Int.init) ?? 0)
            }
        }.value
    }

    var timeText: String {
        guard let start else { return "" }
        if allDay {
            if let end, !Calendar.current.isDate(end, inSameDayAs: start) {
                return appDate(start, time: false) + " – " + appDate(end, time: false)
            }
            return appDate(start, time: false) + " · " + String(localized: "全天")
        }
        guard let end else { return appDate(start, time: true) }
        if Calendar.current.isDate(end, inSameDayAs: start) {
            return appDate(start, time: true) + " – " + end.formatted(date: .omitted, time: .shortened)
        }
        return appDate(start, time: true) + " – " + appDate(end, time: true)
    }

    var priorityText: String? {
        switch priority {
        case 1...4: return String(localized: "高")
        case 5: return String(localized: "中")
        case 6...9: return String(localized: "低")
        default: return nil
        }
    }
}

// MARK: - Calendar

struct EventsBrowser: View {
    let root: URL
    @State private var files: [URL] = []
    @State private var selected: URL?
    @State private var items: [ICSItem] = []
    @State private var loading = true
    @State private var query = ""
    @State private var showSubscribed = false
    @State private var toast: String?
    @State private var confirmAll = false
    @State private var working = false
    @State private var scrolled = false
    @State private var mode = Mode.month
    @State private var focus = Calendar.current.startOfDay(for: Date())

    enum Mode: String, CaseIterable { case month = "月", week = "7 天", list = "列表" }

    private var shown: [ICSItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return items.filter { (showSubscribed || !$0.readOnly) && (q.isEmpty || $0.haystack.localizedStandardContains(q)) }
    }

    private var months: [(key: String, title: String, items: [ICSItem])] {
        let cal = Calendar.current
        var out: [(key: String, title: String, items: [ICSItem])] = []
        for item in shown {
            guard let s = item.start else { continue }
            let c = cal.dateComponents([.year, .month], from: s)
            let key = String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
            if out.last?.key == key { out[out.count - 1].items.append(item) }
            else { out.append((key, appMonthTitle(s), [item])) }
        }
        return out
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    BackupPicker(files: files, selected: $selected)
                    if items.contains(where: \.readOnly) {
                        Toggle("显示生日、假期等订阅日历", isOn: $showSubscribed)
                    }
                    if !items.isEmpty {
                        Button { confirmAll = true } label: {
                            Label("全部恢复到手机日历", systemImage: "arrow.uturn.backward")
                        }
                        .disabled(working)
                    }
                    if !items.isEmpty {
                        Picker("", selection: $mode) {
                            ForEach(Mode.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)) }
                        }
                        .pickerStyle(.segmented)
                    }
                } footer: {
                    if files.isEmpty && !loading { Text("SSD 上还没有日历备份。先在「备份」页把「一起备份」里的日历勾上，再按开始备份。") }
                }
                if loading && !files.isEmpty {
                    HStack { ProgressView(); Text("正在读取 SSD…").foregroundStyle(Theme.sub) }
                }
                if !query.trimmingCharacters(in: .whitespaces).isEmpty || mode == .list {
                    ForEach(months, id: \.key) { month in
                        Section(month.title) {
                            ForEach(month.items) { item in
                                NavigationLink(value: item) { EventRow(item: item) }.id(item.id)
                            }
                        }
                    }
                } else if mode == .month {
                    Section { MonthGrid(focus: $focus, items: shown) }
                    Section(appDate(focus, time: false)) { dayRows(focus) }
                } else {
                    Section { WeekHeader(focus: $focus) }
                    ForEach(EventDay.week(of: focus), id: \.self) { day in
                        Section(appDate(day, time: false)) { dayRows(day) }
                    }
                }
            }
            .onChange(of: items) { _, _ in
                // Open at today, like the Calendar app.
                guard !scrolled, let next = shown.first(where: { ($0.start ?? .distantPast) >= Calendar.current.startOfDay(for: Date()) }) else { return }
                scrolled = true
                DispatchQueue.main.async { proxy.scrollTo(next.id, anchor: .top) }
            }
        }
        .navigationTitle(Text("日历"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .searchable(text: $query, prompt: Text("搜索标题、地点、备注"))
        .navigationDestination(for: ICSItem.self) { EventDetail(item: $0) }
        .toast($toast)
        .confirmationDialog("全部恢复到手机日历", isPresented: $confirmAll, titleVisibility: .visible) {
            Button("恢复") { Task { await restoreAll() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("手机上已经有的会跳过；生日、假期等订阅日历不会导入。")
        }
        .task {
            files = ExtrasImporter.files(.calendar, in: root)
            if selected == nil { selected = files.first }
            if files.isEmpty { loading = false }
        }
        .task(id: selected) {
            guard let file = selected else { return }
            loading = true
            let list = await ICSItem.load(file, kind: "VEVENT")
                .sorted { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
            guard file == selected else { return }
            scrolled = false
            items = list
            loading = false
        }
    }

    @ViewBuilder
    private func dayRows(_ day: Date) -> some View {
        let list = EventDay.items(shown, on: day)
        if list.isEmpty { Text("没有事件").foregroundStyle(Theme.sub) }
        ForEach(list) { item in NavigationLink(value: item) { EventRow(item: item, showDay: false) } }
    }

    private func restoreAll() async {
        working = true
        defer { working = false }
        do {
            let n = try await ExtrasImporter.addEvents(items.map(\.comp))
            toast = String(localized: "✅ 新增 \(n.added) 个，跳过 \(n.skipped + n.readOnly) 个（手机上已有或订阅日历）")
        } catch {
            toast = "❌ " + error.localizedDescription
        }
    }
}

private struct EventRow: View {
    let item: ICSItem
    var showDay = true
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if showDay { dayBadge }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).foregroundStyle(Theme.ink).lineLimit(2)
                let line = [item.allDay ? String(localized: "全天") : item.start.map { $0.formatted(date: .omitted, time: .shortened) } ?? "",
                            item.location ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                if !line.isEmpty { Text(line).font(.caption).foregroundStyle(Theme.sub).lineLimit(1) }
            }
        }
    }

    private var dayBadge: some View {
            VStack(spacing: 0) {
                Text(item.start.map { String(Calendar.current.component(.day, from: $0)) } ?? "")
                    .font(.system(size: 20, weight: .semibold)).foregroundStyle(item.readOnly ? Theme.sub : Theme.orange)
                Text(item.start.map { weekday($0) } ?? "").font(.caption2).foregroundStyle(Theme.sub)
            }
            .frame(width: 38)
    }

    private func weekday(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        f.setLocalizedDateFormatFromTemplate("EEE")
        return f.string(from: d)
    }
}

struct EventDetail: View {
    let item: ICSItem
    @State private var share: ShareItems?
    @State private var toast: String?

    var body: some View {
        List {
            Section {
                Text(item.title).font(.title3.bold()).textSelection(.enabled)
                if !item.timeText.isEmpty { FieldRow(label: String(localized: "时间"), value: item.timeText) }
                if let l = item.location { FieldRow(label: String(localized: "地点"), value: l) }
                if let c = item.list { FieldRow(label: String(localized: "日历"), value: c) }
            }
            if let n = item.notes { Section { FieldRow(label: String(localized: "备注"), value: n) } }
            if let u = item.url { Section { FieldRow(label: String(localized: "链接"), value: u) } }
            if item.readOnly {
                Section { Text("这是生日、假期等订阅日历的事件，手机会自己同步回来，不用恢复。").font(.footnote).foregroundStyle(Theme.sub) }
            }
        }
        .navigationTitle(Text("事件"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            ItemActions(restoreTitle: "恢复到手机", share: doShare) {
                do { toast = restoreMessage(try await ExtrasImporter.addEvents([item.comp])) }
                catch { toast = "❌ " + error.localizedDescription }
            }
        }
        .sheet(item: $share) { ActivitySheet(items: $0.items).presentationDetents([.medium, .large]) }
        .toast($toast)
    }

    private func doShare() {
        do { share = ShareItems(items: [try ShareFiles.temp(Data(item.comp.icsFile().utf8), name: item.title + ".ics")]) }
        catch { toast = "❌ " + error.localizedDescription }
    }
}

// MARK: - Reminders

struct RemindersBrowser: View {
    enum Show: String, CaseIterable { case open = "未完成", done = "已完成", all = "全部" }

    let root: URL
    @State private var files: [URL] = []
    @State private var selected: URL?
    @State private var items: [ICSItem] = []
    @State private var loading = true
    @State private var query = ""
    @State private var show = Show.open
    @State private var toast: String?
    @State private var confirmAll = false
    @State private var working = false

    private var lists: [(name: String, items: [ICSItem])] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let picked = items.filter {
            (show == .all || $0.done == (show == .done)) && (q.isEmpty || $0.haystack.localizedStandardContains(q))
        }
        var out: [(name: String, items: [ICSItem])] = []
        for item in picked {
            let name = item.list ?? String(localized: "提醒事项")
            if let i = out.firstIndex(where: { $0.name == name }) { out[i].items.append(item) } else { out.append((name, [item])) }
        }
        return out
    }

    var body: some View {
        List {
            Section {
                BackupPicker(files: files, selected: $selected)
                Picker("", selection: $show) {
                    ForEach(Show.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)) }
                }
                .pickerStyle(.segmented)
                if !items.isEmpty {
                    Button { confirmAll = true } label: { Label("全部恢复到手机提醒事项", systemImage: "arrow.uturn.backward") }
                        .disabled(working)
                }
            } footer: {
                if files.isEmpty && !loading { Text("SSD 上还没有提醒事项备份。先在「备份」页把「一起备份」里的提醒事项勾上，再按开始备份。") }
            }
            if loading && !files.isEmpty {
                HStack { ProgressView(); Text("正在读取 SSD…").foregroundStyle(Theme.sub) }
            }
            ForEach(lists, id: \.name) { list in
                Section("\(list.name)（\(list.items.count)）") {
                    ForEach(list.items) { item in
                        NavigationLink(value: item) { ReminderRow(item: item) }
                    }
                }
            }
        }
        .navigationTitle(Text("提醒事项"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .searchable(text: $query, prompt: Text("搜索提醒事项"))
        .navigationDestination(for: ICSItem.self) { ReminderDetail(item: $0) }
        .toast($toast)
        .confirmationDialog("全部恢复到手机提醒事项", isPresented: $confirmAll, titleVisibility: .visible) {
            Button("恢复 \(items.count) 项") { Task { await restoreAll() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("手机上已经有的会跳过，不会重复。已完成的会以已完成状态恢复。")
        }
        .task {
            files = ExtrasImporter.files(.reminders, in: root)
            if selected == nil { selected = files.first }
            if files.isEmpty { loading = false }
        }
        .task(id: selected) {
            guard let file = selected else { return }
            loading = true
            let list = await ICSItem.load(file, kind: "VTODO")
            guard file == selected else { return }
            items = list
            loading = false
        }
    }

    private func restoreAll() async {
        working = true
        defer { working = false }
        do {
            let n = try await ExtrasImporter.addReminders(items.map(\.comp))
            toast = String(localized: "✅ 新增 \(n.added) 个，跳过 \(n.skipped) 个（手机上已有）")
        } catch {
            toast = "❌ " + error.localizedDescription
        }
    }
}

private struct ReminderRow: View {
    let item: ICSItem
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(item.done ? Theme.orange : Theme.sub)
                .font(.system(size: 20))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).foregroundStyle(item.done ? Theme.sub : Theme.ink).lineLimit(2)
                let line = [item.start.map { appDate($0, time: !item.allDay) } ?? "", item.notes ?? ""]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                if !line.isEmpty { Text(line).font(.caption).foregroundStyle(Theme.sub).lineLimit(1) }
            }
        }
    }
}

struct ReminderDetail: View {
    let item: ICSItem
    @State private var share: ShareItems?
    @State private var toast: String?

    var body: some View {
        List {
            Section {
                Text(item.title).font(.title3.bold()).textSelection(.enabled)
                FieldRow(label: String(localized: "状态"), value: item.done ? String(localized: "已完成") : String(localized: "未完成"))
                if let c = item.completed { FieldRow(label: String(localized: "完成时间"), value: appDate(c, time: true)) }
                if let d = item.start { FieldRow(label: String(localized: "到期"), value: appDate(d, time: !item.allDay)) }
                if let p = item.priorityText { FieldRow(label: String(localized: "优先级"), value: p) }
                if let l = item.list { FieldRow(label: String(localized: "清单"), value: l) }
            }
            if let n = item.notes { Section { FieldRow(label: String(localized: "备注"), value: n) } }
            if let u = item.url { Section { FieldRow(label: String(localized: "链接"), value: u) } }
        }
        .navigationTitle(Text("提醒事项"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            ItemActions(restoreTitle: "恢复到手机", share: doShare) {
                do { toast = restoreMessage(try await ExtrasImporter.addReminders([item.comp])) }
                catch { toast = "❌ " + error.localizedDescription }
            }
        }
        .sheet(item: $share) { ActivitySheet(items: $0.items).presentationDetents([.medium, .large]) }
        .toast($toast)
    }

    private func doShare() {
        // Plain text is what most apps accept; the .ics brings it back into Reminders/Calendar apps.
        var text = item.title
        if let d = item.start { text += "\n" + appDate(d, time: !item.allDay) }
        if let n = item.notes { text += "\n" + n }
        do { share = ShareItems(items: [text, try ShareFiles.temp(Data(item.comp.icsFile().utf8), name: item.title + ".ics")]) }
        catch { share = ShareItems(items: [text]) }
    }
}

// MARK: - Month / 7-day

enum EventDay {
    /// Events that touch this day (all-day and multi-day ones on every day they cover).
    static func items(_ list: [ICSItem], on day: Date) -> [ICSItem] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return [] }
        return list.filter {
            guard let s = $0.start else { return false }
            let e = max($0.end ?? s, s)
            return s < end && (e >= start || cal.isDate(s, inSameDayAs: start))
        }
        .sorted { ($0.allDay ? 0 : 1, $0.start ?? .distantPast) < ($1.allDay ? 0 : 1, $1.start ?? .distantPast) }
    }

    /// The 7 days starting at the week's first day (Sunday or Monday, as the phone is set).
    static func week(of day: Date) -> [Date] {
        let cal = Calendar.current
        let first = cal.dateInterval(of: .weekOfYear, for: day)?.start ?? cal.startOfDay(for: day)
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: first) }
    }

    static func weekdaySymbols() -> [String] {
        let f = DateFormatter()
        f.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        let symbols = f.veryShortWeekdaySymbols ?? ["S", "M", "T", "W", "T", "F", "S"]
        let first = Calendar.current.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }
}

private struct PagerHeader: View {
    let title: String
    let back: () -> Void
    let next: () -> Void
    let today: () -> Void
    var body: some View {
        HStack {
            Button(action: back) { Image(systemName: "chevron.left").frame(width: 36, height: 30) }.buttonStyle(.borderless)
            Spacer()
            Text(title).font(.headline)
            Spacer()
            Button("今天", action: today).font(.subheadline).buttonStyle(.borderless)
            Button(action: next) { Image(systemName: "chevron.right").frame(width: 36, height: 30) }.buttonStyle(.borderless)
        }
        .foregroundStyle(Theme.orange)
    }
}

struct MonthGrid: View {
    @Binding var focus: Date
    let items: [ICSItem]

    private var cal: Calendar { Calendar.current }

    private var cells: [Date?] {
        guard let month = cal.dateInterval(of: .month, for: focus) else { return [] }
        let lead = (cal.component(.weekday, from: month.start) - cal.firstWeekday + 7) % 7
        let days = cal.range(of: .day, in: .month, for: focus)?.count ?? 30
        var out: [Date?] = Array(repeating: nil, count: lead)
        for i in 0..<days { out.append(cal.date(byAdding: .day, value: i, to: month.start)) }
        while out.count % 7 != 0 { out.append(nil) }
        return out
    }

    var body: some View {
        VStack(spacing: 8) {
            PagerHeader(title: appMonthTitle(focus),
                        back: { move(-1) }, next: { move(1) },
                        today: { focus = cal.startOfDay(for: Date()) })
            let symbols = EventDay.weekdaySymbols()
            HStack(spacing: 0) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, s in
                    Text(s).font(.caption2).foregroundStyle(Theme.sub).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 6) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day { cell(day) } else { Color.clear.frame(height: 40) }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func cell(_ day: Date) -> some View {
        let count = EventDay.items(items, on: day).count
        let selected = cal.isDate(day, inSameDayAs: focus)
        let today = cal.isDateInToday(day)
        return Button { focus = day } label: {
            VStack(spacing: 3) {
                Text("\(cal.component(.day, from: day))")
                    .font(.system(size: 15, weight: today || selected ? .bold : .regular))
                    .foregroundStyle(selected ? .white : (today ? Theme.orange : Theme.ink))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(selected ? Theme.orange : .clear))
                HStack(spacing: 2) {
                    ForEach(0..<min(count, 3), id: \.self) { _ in Circle().fill(Theme.orange.opacity(0.8)).frame(width: 4, height: 4) }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }

    private func move(_ months: Int) {
        guard let d = cal.date(byAdding: .month, value: months, to: focus),
              let start = cal.dateInterval(of: .month, for: d)?.start else { return }
        focus = start
    }
}

struct WeekHeader: View {
    @Binding var focus: Date

    static func short(_ d: Date?) -> String {
        guard let d else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f.string(from: d)
    }
    var body: some View {
        let days = EventDay.week(of: focus)
        let title = Self.short(days.first) + " – " + Self.short(days.last)
        PagerHeader(title: title,
                    back: { focus = Calendar.current.date(byAdding: .day, value: -7, to: focus) ?? focus },
                    next: { focus = Calendar.current.date(byAdding: .day, value: 7, to: focus) ?? focus },
                    today: { focus = Calendar.current.startOfDay(for: Date()) })
            .font(.subheadline)
            .minimumScaleFactor(0.7)
            .lineLimit(1)
    }
}
