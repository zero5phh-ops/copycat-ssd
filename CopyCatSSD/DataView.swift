import SwiftUI
import UIKit

/// The "Data" tab: look inside the contacts / calendar / reminders backups and the
/// shared notes on the SSD, without importing anything. Every item can be shared,
/// or put back on the phone on its own.
struct DataView: View {
    @EnvironmentObject private var drive: DriveFolder
    @EnvironmentObject private var accounts: AccountStore
    @State private var showSetup = false
    @State private var path = NavigationPath()
    @State private var summary: [DataRoute: String] = [:]

    @Environment(\.horizontalSizeClass) private var hSize
    /// iPad / unfolded iPhone Duo: what the right-hand column shows.
    @State private var selected: DataRoute?

    var body: some View {
        Group {
            if hSize == .regular {
                NavigationSplitView {
                    sidebar
                        .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 400)
                } detail: {
                    NavigationStack {
                        if let route = selected, accounts.viewingFolder != nil {
                            destination(route)
                        } else {
                            DetailPlaceholder(icon: "tray.full", text: "在左边选一项，看 SSD 上的备份")
                        }
                    }
                    .id(selected)
                }
                .navigationSplitViewStyle(.balanced)
                .background(Theme.bg.ignoresSafeArea())
            } else {
                NavigationStack(path: $path) {
                    sidebar
                        .navigationDestination(for: DataRoute.self) { destination($0) }
                }
            }
        }
        .tint(Theme.orange)
        .onAppear { loadSummary() }
        .onChange(of: accounts.viewingFolder) { _, folder in
            path = NavigationPath()
            if folder == nil { selected = nil }
            loadSummary()
        }
        .sheet(isPresented: $showSetup) { AccountSetupView(startCreating: accounts.accounts.isEmpty) }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(spacing: 12) {
                header
                content
            }
            .padding(.bottom, 24)
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    private func destination(_ route: DataRoute) -> some View {
        if let root = accounts.viewingFolder {
            switch route {
            case .contacts: ContactsBrowser(root: root)
            case .calendar: EventsBrowser(root: root)
            case .reminders: RemindersBrowser(root: root)
            case .notes: NotesBrowser(root: root)
            case .files: FilesBrowser(folder: FileFolder(url: FilesBrowser.root(root), title: String(localized: "文件")))
            case .vault: VaultView(account: root)
            }
        }
    }

    /// A phone pushes the page; a wide screen shows it in the right-hand column.
    @ViewBuilder
    private func routeLink(_ route: DataRoute) -> some View {
        if hSize == .regular {
            Button { selected = route } label: { routeRow(route) }
                .buttonStyle(.plain)
                .background(selected == route ? Theme.orangeTint : Color.clear)
        } else {
            NavigationLink(value: route) { routeRow(route) }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("资料").font(.system(size: 32, weight: .bold))
            HStack {
                if !accounts.accounts.isEmpty && drive.availableURL != nil { AccountMenu(showSetup: $showSetup) }
                Spacer()
                if drive.availableURL == nil { Text("SSD 没插上").font(.footnote).foregroundStyle(Theme.sub) }
                else if !accounts.accounts.isEmpty && accounts.viewingFolder == nil { Text("已锁上").font(.footnote).foregroundStyle(Theme.sub) }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    @ViewBuilder
    private var content: some View {
        if drive.availableURL == nil {
            DataEmpty(icon: "externaldrive", text: drive.hasChosenFolder ? "插上 SSD 就能看到备份的资料" : "先到「备份」选择 SSD 上的资料夹")
        } else if accounts.accounts.isEmpty {
            DataEmpty(icon: "person.crop.circle.badge.plus", text: "SSD 上还没有账号。新建一个，每个人的资料分开放。")
            Button("新建账号") { showSetup = true }.buttonStyle(PillButtonStyle()).padding(.horizontal, 40)
        } else if accounts.viewingFolder == nil, let account = accounts.viewing {
            LockView(account: account)
        } else {
            VStack(spacing: 0) {
                ForEach(DataRoute.allCases) { route in
                    routeLink(route)
                    if route != DataRoute.allCases.last { Divider().padding(.leading, 70) }
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 16)
            Text("在这里看 SSD 上的备份，不会改动手机。每一条都可以分享，或单独恢复回手机；手机上已经有的会跳过。")
                .font(.caption).foregroundStyle(Theme.sub)
                .padding(.horizontal, 24)
        }
    }

    private func routeRow(_ route: DataRoute) -> some View {
        HStack(spacing: 14) {
            Image(systemName: route.icon)
                .font(.system(size: 20))
                .foregroundStyle(Theme.orange)
                .frame(width: 40, height: 40)
                .background(Theme.orangeTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(route.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                Text(summary[route] ?? " ").font(.caption).foregroundStyle(Theme.sub).lineLimit(1)
            }
            Spacer()
            if hSize != .regular {
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Theme.sub)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func loadSummary() {
        guard let root = accounts.viewingFolder else { summary = [:]; return }
        var s: [DataRoute: String] = [:]
        for route in [DataRoute.contacts, .calendar, .reminders] {
            if let kind = route.kind, let latest = ExtrasImporter.files(kind, in: root).first {
                s[route] = String(localized: "最近备份：\(BackupPicker.label(latest))")
            } else {
                s[route] = String(localized: "还没有备份：到「备份」页的「一起备份」勾上")
            }
        }
        let notes = NotesBrowser.entries(in: root).count
        s[.notes] = notes > 0 ? String(localized: "\(notes) 条") : String(localized: "从「备忘录」分享笔记到 CopyCat SSD 就会存在这里")
        let folders = FilesBrowser.list(FilesBrowser.root(root)).filter { $0.isFolder && $0.url.lastPathComponent != FilesBackup.earlier }.count
        s[.files] = folders > 0 ? String(localized: "\(folders) 个资料夹") : String(localized: "还没有：到「备份」页的「一起备份」添加资料夹")
        s[.vault] = !Vault.shared.exists(root) ? String(localized: "密码和加密资料夹：设一个保险箱密码就能用")
            : Vault.shared.isUnlocked(root) ? String(localized: "已打开") : String(localized: "已锁上")
        summary = s
    }
}

enum DataRoute: String, Hashable, CaseIterable, Identifiable {
    case contacts, calendar, reminders, notes, files, vault
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .contacts: return "联系人"
        case .calendar: return "日历"
        case .reminders: return "提醒事项"
        case .notes: return "笔记"
        case .files: return "文件"
        case .vault: return "保险箱"
        }
    }
    var icon: String {
        switch self {
        case .contacts: return "person.crop.circle"
        case .calendar: return "calendar"
        case .reminders: return "checklist"
        case .notes: return "note.text"
        case .files: return "folder"
        case .vault: return "lock.shield"
        }
    }
    var kind: ExtrasImporter.Kind? {
        switch self {
        case .contacts: return .contacts
        case .calendar: return .calendar
        case .reminders: return .reminders
        case .notes, .files, .vault: return nil
        }
    }
}

struct DataEmpty: View {
    let icon: String
    let text: LocalizedStringKey
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(Theme.sub.opacity(0.6))
            Text(text).font(.subheadline).foregroundStyle(Theme.sub).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 100)
        .padding(.horizontal, 40)
    }
}

// MARK: - Shared pieces

/// Which backup file to look at (newest first); older ones are a tap away.
struct BackupPicker: View {
    let files: [URL]
    @Binding var selected: URL?

    var body: some View {
        if files.count > 1 {
            Menu {
                ForEach(files, id: \.self) { f in
                    Button { selected = f } label: {
                        if f == selected { Label(Self.label(f), systemImage: "checkmark") } else { Text(Self.label(f)) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("备份：\(Self.label(selected))")
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .font(.subheadline.weight(.medium))
            }
        } else if selected != nil {
            Text("备份：\(Self.label(selected))").font(.subheadline).foregroundStyle(Theme.sub)
        }
    }

    static func label(_ f: URL?) -> String {
        guard let f else { return "" }
        return ExtrasImporter.modified(f).formatted(date: .abbreviated, time: .shortened)
    }
}

/// Share + put-back buttons at the bottom of a detail page.
struct ItemActions: View {
    let restoreTitle: LocalizedStringKey
    let share: () -> Void
    let restore: () async -> Void
    @State private var working = false

    var body: some View {
        HStack(spacing: 12) {
            Button(action: share) { Label("分享", systemImage: "square.and.arrow.up") }
                .buttonStyle(PillButtonStyle(filled: false))
            Button {
                working = true
                Task { await restore(); working = false }
            } label: {
                if working { ProgressView().tint(.white) } else { Label(restoreTitle, systemImage: "arrow.uturn.backward") }
            }
            .buttonStyle(PillButtonStyle())
            .disabled(working)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.regularMaterial)
    }
}

struct ShareItems: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

enum ShareFiles {
    /// A private copy with a readable name, so the share sheet shows "Siti Aminah.vcf".
    static func temp(_ data: Data, name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(clean(name))
        try data.write(to: url)
        return url
    }

    static func clean(_ s: String) -> String {
        let t = s.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>\n\r")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return t.isEmpty || t.hasPrefix(".") ? "item" + t : String(t.prefix(80))
    }
}

/// What a single put-back did, in words.
func restoreMessage(_ n: ExtrasImporter.Count) -> String {
    if n.added > 0 { return String(localized: "✅ 已恢复到手机") }
    if n.readOnly > 0 { return String(localized: "这是生日、假期等订阅日历的事件，手机会自己同步回来") }
    return String(localized: "手机上已经有了，不用恢复")
}

/// "December 2026" / "2026年12月" in the app's language.
func appMonthTitle(_ d: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    f.setLocalizedDateFormatFromTemplate("yMMMM")
    return f.string(from: d)
}

func appDate(_ d: Date, time: Bool) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    f.setLocalizedDateFormatFromTemplate(time ? "yMMMdEEEjmm" : "yMMMdEEE")
    return f.string(from: d)
}

/// One labelled line in a detail page.
struct FieldRow: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(Theme.sub)
            Text(value).font(.body).foregroundStyle(Theme.ink).textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }
}
