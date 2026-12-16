import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Data → Vault: set it up, unlock it, and look inside (passwords + encrypted folders).
struct VaultView: View {
    let account: URL
    @ObservedObject private var vault = Vault.shared

    var body: some View {
        Group {
            if !vault.exists(account) { VaultSetup(account: account) }
            else if !vault.isUnlocked(account) { VaultUnlock(account: account) }
            else { VaultHome(account: account) }
        }
        .navigationTitle(Text("保险箱"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

// MARK: - Set up

private struct VaultSetup: View {
    let account: URL
    @ObservedObject private var vault = Vault.shared
    @State private var pw = ""
    @State private var pw2 = ""
    @State private var understood = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Label("保险箱里的东西都会加密（AES-256）。SSD 被别人拿走，没有这个密码也打不开。", systemImage: "lock.shield")
                Label("可以放：从「密码」App 导出的密码，和你选择加密的资料夹。", systemImage: "key")
            }
            Section {
                SecureField("保险箱密码（至少 6 个字）", text: $pw).textContentType(.newPassword)
                SecureField("再输入一次", text: $pw2).textContentType(.newPassword)
            } footer: {
                Text("跟账号密码分开。建议用一个你记得住、别人猜不到的句子。")
            }
            Section {
                Toggle(isOn: $understood) {
                    Text("我明白：忘记这个密码，保险箱就永远打不开，连开发者也救不回来。").font(.subheadline)
                }
                .tint(Theme.orange)
            } footer: {
                if let error { Text(error).foregroundStyle(.red) }
            }
            Section {
                Button("建立保险箱") { create() }
                    .frame(maxWidth: .infinity)
                    .disabled(pw.count < Vault.minLength || pw != pw2 || !understood)
            }
        }
    }

    private func create() {
        do {
            try vault.create(account, password: pw)
            try? vault.setFace(account, true)
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Unlock

private struct VaultUnlock: View {
    let account: URL
    @ObservedObject private var vault = Vault.shared
    @State private var pw = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill").font(.system(size: 46)).foregroundStyle(Theme.orange).padding(.top, 60)
            Text("保险箱已锁上").font(.title3.bold())
            if vault.faceEnabled(account) {
                Button { Task { await face() } } label: { Label("用面容 ID 打开", systemImage: "faceid") }
                    .buttonStyle(PillButtonStyle()).padding(.horizontal, 40)
            }
            SecureField("保险箱密码", text: $pw)
                .textContentType(.password)
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 40)
                .onSubmit { Task { await unlock() } }
            Button { Task { await unlock() } } label: {
                if working { ProgressView() } else { Text("打开") }
            }
            .buttonStyle(PillButtonStyle(filled: false)).padding(.horizontal, 40)
            .disabled(pw.isEmpty || working)
            if let error { Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal, 40) }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(Theme.bg)
        .task { if vault.faceEnabled(account) && !vault.lockedByHand { await face() } }
    }

    private func face() async {
        if let msg = await vault.unlockWithFace(account), !msg.isEmpty { error = msg }
    }

    private func unlock() async {
        working = true
        defer { working = false }
        do {
            if try await vault.unlock(account, password: pw) { pw = "" } else { error = String(localized: "密码不对") }
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Inside

private struct VaultHome: View {
    let account: URL
    @ObservedObject private var vault = Vault.shared
    @State private var importing = false
    @State private var message: String?
    @State private var faceOn = false
    @State private var extras: (wifi: [Login], passkeys: [String]) = ([], [])

    private var list: [Vault.Entry] { vault.list(account) }
    private var passwordVersions: [Vault.Entry] { PasswordsBrowser.versions(list) }
    private var folders: [String] { VaultFolderView.children(of: "Files/", in: list).folders }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    PasswordsBrowser(account: account)
                } label: {
                    row("key.fill", String(localized: "密码"), passwordVersions.first.map { String(localized: "最近导入：\(appDate($0.added, time: true))") }
                        ?? String(localized: "还没有：从「密码」App 导出到 CopyCat SSD"))
                }
                if !extras.wifi.isEmpty {
                    NavigationLink { ExtrasList(title: "Wi-Fi", logins: extras.wifi) } label: { row("wifi", "Wi-Fi", "\(extras.wifi.count)") }
                }
                if !extras.passkeys.isEmpty {
                    NavigationLink { PasskeyList(names: extras.passkeys) } label: {
                        row("person.badge.key.fill", String(localized: "通行密钥"), "\(extras.passkeys.count)")
                    }
                }
                Button { importing = true } label: { Label("导入密码 CSV", systemImage: "square.and.arrow.down") }
            } header: { Text("密码") } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let message { Text(message).foregroundStyle(Theme.ink) }
                    if #available(iOS 26.0, *) {
                        Text("备份密码：打开「密码」App，按右上角 ⋯，选「导出到另一个 App」，再选 CopyCat SSD。密码会直接加密存进 SSD。密码改过之后要再导出一次。")
                        Text("也可以导入 Mac「密码」App 或其他密码管理器导出的 CSV。CSV 没加密，导入后记得删掉。")
                    } else {
                        Text("iPhone 不让别的 App 读「密码」App。请在 Mac 的「密码」App：文件 → 导出所有密码…，把 CSV 放到 iCloud 云盘或用隔空投送传到手机，再在这里导入。导入后它会加密存进 SSD；原来的 CSV 没加密，记得删掉。")
                    }
                }
            }
            Section {
                if folders.isEmpty {
                    Text("还没有：到「备份」→「一起备份」，在资料夹上按 🔒 就会加密备份到这里。").font(.subheadline).foregroundStyle(Theme.sub)
                }
                ForEach(folders, id: \.self) { name in
                    NavigationLink { VaultFolderView(account: account, prefix: "Files/\(name)/", title: name) } label: {
                        row("folder.fill.badge.person.crop", name, "")
                    }
                }
                if list.contains(where: { $0.path.hasPrefix(Vault.earlier + "/") }) {
                    NavigationLink { VaultFolderView(account: account, prefix: Vault.earlier + "/", title: String(localized: "旧版本")) } label: {
                        row("clock.arrow.circlepath", String(localized: "旧版本"), "")
                    }
                }
            } header: { Text("加密的资料夹") }
            Section {
                Toggle(isOn: $faceOn) { Label("用面容 ID 打开", systemImage: "faceid") }
                    .tint(Theme.orange)
                    .onChange(of: faceOn) { _, on in
                        if on != vault.faceEnabled(account) {
                            do { try vault.setFace(account, on) } catch { message = error.localizedDescription; faceOn = false }
                        }
                    }
                Button { vault.lock(account) } label: { Label("锁上保险箱", systemImage: "lock") }
            } footer: {
                Text("离开 App 会自动锁上。面容 ID 只在这台手机有效；换手机要输入保险箱密码。")
            }
        }
        .onAppear {
            faceOn = vault.faceEnabled(account)
            if let e = vault.entry(account, path: PasswordTransfer.fullPath), let data = try? vault.read(account, e) {
                extras = PasswordTransfer.extras(data)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText, .data]) { result in
            if case .success(let url) = result { importCSV(url) }
            if case .failure(let e) = result { message = e.localizedDescription }
        }
    }

    private func row(_ icon: String, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(Theme.orange).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Theme.ink)
                if !sub.isEmpty { Text(sub).font(.caption).foregroundStyle(Theme.sub).lineLimit(1) }
            }
        }
    }

    private func importCSV(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let logins = PasswordCSV.parse(data)
            guard let logins, !logins.isEmpty else {
                message = String(localized: "❌ 这个文件不是密码导出的 CSV（要有 Password 一栏）")
                return
            }
            if let latest = passwordVersions.first, let old = try? vault.read(account, latest), old == data {
                message = String(localized: "✅ \(logins.count) 个密码，跟上次一样，不用再存")
                return
            }
            try vault.put(account, data: data, path: PasswordsBrowser.path)
            message = String(localized: "✅ \(logins.count) 个密码已加密存进 SSD。原来的 CSV「\(url.lastPathComponent)」没加密，请到「文件」或 Mac 上删掉它。")
        } catch {
            message = "❌ " + error.localizedDescription
        }
    }
}

// MARK: - Encrypted folders

struct VaultFolderView: View {
    let account: URL
    let prefix: String
    let title: String
    @ObservedObject private var vault = Vault.shared
    @State private var preview: URL?
    @State private var share: ShareItems?
    @State private var busy: String?
    @State private var error: String?

    static func children(of prefix: String, in list: [Vault.Entry]) -> (folders: [String], files: [Vault.Entry]) {
        var folders = Set<String>()
        var latest: [String: Vault.Entry] = [:]
        for e in list where e.path.hasPrefix(prefix) {
            let rest = String(e.path.dropFirst(prefix.count))
            if let slash = rest.firstIndex(of: "/") { folders.insert(String(rest[..<slash])) }
            else { latest[e.path] = e }   // later entries win
        }
        return (folders.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
                latest.values.sorted { ($0.path as NSString).lastPathComponent.localizedStandardCompare(($1.path as NSString).lastPathComponent) == .orderedAscending })
    }

    var body: some View {
        let c = Self.children(of: prefix, in: vault.list(account))
        List {
            if let error { Text(error).foregroundStyle(.red) }
            ForEach(c.folders, id: \.self) { f in
                NavigationLink { VaultFolderView(account: account, prefix: prefix + f + "/", title: f) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "folder.fill").font(.system(size: 22)).foregroundStyle(Theme.orange).frame(width: 40)
                        Text(f).foregroundStyle(Theme.ink)
                    }
                }
            }
            ForEach(c.files) { e in
                Button { open(e, share: false) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "lock.doc").font(.system(size: 22)).foregroundStyle(Theme.orange).frame(width: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text((e.path as NSString).lastPathComponent).foregroundStyle(Theme.ink).lineLimit(2)
                            Text(formatBytes(e.size) + " · " + e.modified.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(Theme.sub)
                        }
                        Spacer()
                        if busy == e.id { ProgressView() }
                    }
                }
                .swipeActions {
                    Button { open(e, share: true) } label: { Label("分享", systemImage: "square.and.arrow.up") }.tint(Theme.orange)
                }
                .contextMenu {
                    Button { open(e, share: true) } label: { Label("分享（解密后）", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .navigationTitle(Text(title))
        .navigationBarTitleDisplayMode(.inline)
        .quickLookPreview($preview)
        .sheet(item: $share) { ActivitySheet(items: $0.items).presentationDetents([.medium, .large]) }
    }

    private func open(_ e: Vault.Entry, share asShare: Bool) {
        busy = e.id
        Task {
            defer { busy = nil }
            do {
                let url = try await vault.openCopy(account, e)
                if asShare { share = ShareItems(items: [url]) } else { preview = url }
            } catch { self.error = error.localizedDescription }
        }
    }
}

// MARK: - Passwords

struct Login: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var url: String
    var username: String
    var password: String
    var notes: String
    var otp: String

    var host: String { URL(string: url)?.host() ?? url }
    var name: String { !title.isEmpty ? title : !host.isEmpty ? host : username }
    var letter: String { ContactsBrowser.letter(name) }
}

/// Reads the CSV that Mac Passwords (Title,URL,Username,Password,Notes,OTPAuth),
/// Chrome (name,url,username,password,note) and most password managers export.
enum PasswordCSV {
    static func write(_ rows: [[String]]) -> Data {
        Data(rows.map { $0.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",") }
            .joined(separator: "\n").appending("\n").utf8)
    }

    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var it = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = nil
        func next() -> Unicode.Scalar? { if let p = pending { pending = nil; return p }; return it.next() }
        while let c = next() {
            if quoted {
                if c == "\"" {
                    if let n = it.next() {
                        if n == "\"" { field.unicodeScalars.append("\"") } else { quoted = false; pending = n }
                    } else { quoted = false }
                } else { field.unicodeScalars.append(c) }
            } else {
                switch c {
                case "\"": quoted = true
                case ",": row.append(field); field = ""
                case "\r": break
                case "\n": row.append(field); field = ""; rows.append(row); row = []
                default: field.unicodeScalars.append(c)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }

    /// nil = not a password export.
    static func parse(_ data: Data) -> [Login]? {
        guard var text = String(data: data, encoding: .utf8) else { return nil }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let all = rows(text)
        guard let head = all.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) else { return nil }
        func col(_ names: String...) -> Int? { head.firstIndex { names.contains($0) } }
        guard let pw = col("password") else { return nil }
        let title = col("title", "name"), url = col("url", "website", "login_uri"), user = col("username", "login_username", "user")
        let notes = col("notes", "note", "extra"), otp = col("otpauth", "otp", "totp")
        func get(_ r: [String], _ i: Int?) -> String { i.flatMap { $0 < r.count ? r[$0] : nil } ?? "" }
        return all.dropFirst().map { r in
            Login(title: get(r, title), url: get(r, url), username: get(r, user), password: get(r, pw), notes: get(r, notes), otp: get(r, otp))
        }
        .filter { !$0.password.isEmpty || !$0.username.isEmpty }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

struct PasswordsBrowser: View {
    let account: URL
    static let path = "Passwords/Passwords.csv"
    @ObservedObject private var vault = Vault.shared
    @State private var selected: Vault.Entry?
    @State private var logins: [Login] = []
    @State private var query = ""
    @State private var error: String?
    @State private var confirmExport = false
    @State private var share: ShareItems?

    /// Newest first: the current import, then earlier ones.
    static func versions(_ list: [Vault.Entry]) -> [Vault.Entry] {
        list.filter { $0.path == path || ($0.path.hasPrefix(Vault.earlier + "/Passwords/") && $0.path.hasSuffix(".csv")) }
            .sorted { $0.added > $1.added }
    }

    private var shown: [Login] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return logins }
        return logins.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.username.localizedCaseInsensitiveContains(q) || $0.url.localizedCaseInsensitiveContains(q) }
    }

    private var sections: [(letter: String, logins: [Login])] {
        Dictionary(grouping: shown, by: \.letter)
            .map { (letter: $0.key, logins: $0.value) }
            .sorted { LetterIndex.order($0.letter) < LetterIndex.order($1.letter) }
    }

    var body: some View {
        let versions = Self.versions(vault.list(account))
        let sections = sections
        ScrollViewReader { proxy in
        List {
            if versions.count > 1 {
                Picker(selection: $selected) {
                    ForEach(versions) { v in Text(appDate(v.added, time: true)).tag(Optional(v)) }
                } label: { Text("导入的版本") }
            }
            if let error { Text(error).foregroundStyle(.red) }
            if versions.isEmpty { Text("还没有导入密码。").foregroundStyle(Theme.sub) }
            ForEach(sections, id: \.letter) { section in
                Section(section.letter) {
                    ForEach(section.logins) { l in
                        NavigationLink { LoginDetail(login: l) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l.name).foregroundStyle(Theme.ink)
                                Text(l.username).font(.caption).foregroundStyle(Theme.sub)
                            }
                        }
                    }
                }
                .id(section.letter)
            }
        }
        .overlay(alignment: .trailing) {
            if sections.count > 1 {
                LetterIndex(letters: LetterIndex.all) { letter in
                    if let target = LetterIndex.nearest(letter, in: sections.map(\.letter)) { proxy.scrollTo(target, anchor: .top) }
                }
            }
        }
        }
        .navigationTitle(Text("密码（\(logins.count)）"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: Text("搜索网站或用户名"))
        .toolbar {
            if selected != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button { confirmExport = true } label: { Image(systemName: "square.and.arrow.up") }
                }
            }
        }
        .alert(Text("导出没加密的 CSV？"), isPresented: $confirmExport) {
            Button("导出") { export() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("要恢复到「密码」App：把 CSV 传到 Mac，在「密码」App 里 文件 → 导入密码…。这个 CSV 谁拿到都看得到所有密码，用完马上删掉。")
        }
        .sheet(item: $share, onDismiss: { VaultTemp.clean() }) { ActivitySheet(items: $0.items).presentationDetents([.medium, .large]) }
        .onAppear { if selected == nil { selected = versions.first } }
        .onChange(of: selected) { _, v in load(v) }
    }

    private func load(_ v: Vault.Entry?) {
        guard let v else { logins = []; return }
        do {
            logins = PasswordCSV.parse(try vault.read(account, v)) ?? []
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func export() {
        guard let v = selected else { return }
        Task {
            do {
                let url = try await vault.openCopy(account, v)
                share = ShareItems(items: [url])
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct LoginDetail: View {
    let login: Login
    @State private var reveal = false
    @State private var copied: String?

    var body: some View {
        List {
            if !login.url.isEmpty { FieldRow(label: String(localized: "网站"), value: login.url) }
            if !login.username.isEmpty {
                copyRow(String(localized: "用户名"), login.username, secret: false)
            }
            copyRow(String(localized: "密码"), login.password, secret: true)
            if !login.otp.isEmpty { FieldRow(label: String(localized: "验证码"), value: String(localized: "有（导出 CSV 恢复时会一起带回去）")) }
            if !login.notes.isEmpty { FieldRow(label: String(localized: "备注"), value: login.notes) }
            if let copied { Text(copied).font(.footnote).foregroundStyle(Theme.sub) }
        }
        .navigationTitle(Text(login.name))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func copyRow(_ label: String, _ value: String, secret: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.caption).foregroundStyle(Theme.sub)
                Text(secret && !reveal ? String(repeating: "•", count: min(max(value.count, 8), 16)) : value)
                    .font(secret ? .body.monospaced() : .body).foregroundStyle(Theme.ink)
            }
            Spacer()
            if secret {
                Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye") }.buttonStyle(.borderless)
            }
            Button {
                // Only on this phone (not Universal Clipboard), gone after a minute.
                UIPasteboard.general.setItems([[UTType.plainText.identifier: value]],
                                              options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
                copied = String(localized: "已复制「\(label)」，1 分钟后自动清除")
            } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless)
        }
    }
}

/// Wi-Fi networks from a direct hand-over.
private struct ExtrasList: View {
    let title: LocalizedStringKey
    let logins: [Login]
    @State private var query = ""

    private var shown: [Login] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? logins : logins.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        List(shown) { l in NavigationLink { LoginDetail(login: l) } label: { Text(l.name).foregroundStyle(Theme.ink) } }
            .searchable(text: $query)
            .navigationTitle(Text(title))
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PasskeyList: View {
    let names: [String]

    var body: some View {
        List {
            Section {
                ForEach(Array(names.enumerated()), id: \.offset) { Text($0.element).foregroundStyle(Theme.ink) }
            } footer: { Text("通行密钥已加密存着，但 CopyCat SSD 现在还不能把它们还原回「密码」App。") }
        }
        .navigationTitle(Text("通行密钥"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
