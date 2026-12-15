import Contacts
import SwiftUI

/// The contacts in one .vcf backup on the SSD.
struct ContactsBrowser: View {
    let root: URL
    @State private var files: [URL] = []
    @State private var selected: URL?
    @State private var cards: [VCard] = []
    @State private var loading = true
    @State private var query = ""
    @State private var toast: String?
    @State private var confirmAll = false
    @State private var working = false

    struct VCard: Identifiable, Hashable {
        let id: Int
        let contact: CNContact
        let name: String
        let subtitle: String
        let haystack: String
    }

    private var shown: [VCard] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return cards }
        let digits = q.filter(\.isNumber)
        return cards.filter { $0.haystack.localizedStandardContains(q) || (digits.count >= 3 && $0.haystack.contains(digits)) }
    }

    var body: some View {
        List {
            Section {
                BackupPicker(files: files, selected: $selected)
                if !cards.isEmpty {
                    Button { confirmAll = true } label: {
                        Label("全部恢复到手机通讯录（\(cards.count)）", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(working)
                }
            } footer: {
                if files.isEmpty && !loading { Text("SSD 上还没有联系人备份。先在「备份」页按「导出联系人」。") }
            }
            if loading && !files.isEmpty {
                HStack { ProgressView(); Text("正在读取 SSD…").foregroundStyle(Theme.sub) }
            }
            Section {
                ForEach(shown) { card in
                    NavigationLink(value: card) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(card.name).foregroundStyle(Theme.ink)
                            if !card.subtitle.isEmpty { Text(card.subtitle).font(.caption).foregroundStyle(Theme.sub) }
                        }
                    }
                }
            } header: {
                if !cards.isEmpty { Text("\(shown.count) 个联系人") }
            }
        }
        .navigationTitle(Text("联系人"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .searchable(text: $query, prompt: Text("搜索名字、电话、邮箱"))
        .navigationDestination(for: VCard.self) { ContactDetail(card: $0) }
        .toast($toast)
        .confirmationDialog("全部恢复到手机通讯录", isPresented: $confirmAll, titleVisibility: .visible) {
            Button("恢复 \(cards.count) 个联系人") { Task { await restoreAll() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("手机上已经有的会跳过，不会重复。")
        }
        .task {
            files = ExtrasImporter.files(.contacts, in: root)
            if selected == nil { selected = files.first }
            if files.isEmpty { loading = false }
        }
        .task(id: selected) { await load() }
    }

    private func load() async {
        guard let file = selected else { return }
        loading = true
        let parsed = await Task.detached(priority: .userInitiated) { () -> [VCard] in
            guard let list = try? CNContactVCardSerialization.contacts(with: Data(contentsOf: file)) else { return [] }
            return list.enumerated().map { i, c in
                let name = Self.displayName(c)
                let phones = c.isKeyAvailable(CNContactPhoneNumbersKey) ? c.phoneNumbers.map { $0.value.stringValue } : []
                let emails = c.isKeyAvailable(CNContactEmailAddressesKey) ? c.emailAddresses.map { $0.value as String } : []
                let org = c.isKeyAvailable(CNContactOrganizationNameKey) ? c.organizationName : ""
                let sub = phones.first ?? emails.first ?? org
                let hay = ([name, org] + phones + phones.map { $0.filter(\.isNumber) } + emails).joined(separator: " ")
                return VCard(id: i, contact: c, name: name, subtitle: sub == name ? "" : sub, haystack: hay)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }.value
        guard file == selected else { return }
        cards = parsed
        loading = false
    }

    private func restoreAll() async {
        working = true
        defer { working = false }
        do {
            let n = try await ExtrasImporter.addContacts(cards.map(\.contact))
            toast = String(localized: "✅ 新增 \(n.added) 个，跳过 \(n.skipped) 个（手机上已有）")
        } catch {
            toast = "❌ " + error.localizedDescription
        }
    }

    nonisolated static func displayName(_ c: CNContact) -> String {
        func get(_ key: String, _ v: @autoclosure () -> String) -> String { c.isKeyAvailable(key) ? v() : "" }
        // Same order as the Contacts app (given name first for Latin names, family first for Chinese).
        if c.areKeysAvailable([CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]),
           let name = CNContactFormatter.string(from: c, style: .fullName)?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            return name
        }
        let org = get(CNContactOrganizationNameKey, c.organizationName)
        if !org.isEmpty { return org }
        if c.isKeyAvailable(CNContactPhoneNumbersKey), let p = c.phoneNumbers.first { return p.value.stringValue }
        if c.isKeyAvailable(CNContactEmailAddressesKey), let e = c.emailAddresses.first { return e.value as String }
        return String(localized: "（没有名字）")
    }
}

struct ContactDetail: View {
    let card: ContactsBrowser.VCard
    @State private var share: ShareItems?
    @State private var toast: String?

    private var c: CNContact { card.contact }

    private func label(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return String(localized: "其他") }
        return CNLabeledValue<NSString>.localizedString(forLabel: raw)
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    avatar
                    Text(card.name).font(.title2.bold()).multilineTextAlignment(.center)
                    let org = c.isKeyAvailable(CNContactOrganizationNameKey) ? c.organizationName : ""
                    let job = c.isKeyAvailable(CNContactJobTitleKey) ? c.jobTitle : ""
                    let line = [job, org].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !line.isEmpty, line != card.name { Text(line).font(.subheadline).foregroundStyle(Theme.sub) }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            if c.isKeyAvailable(CNContactPhoneNumbersKey), !c.phoneNumbers.isEmpty {
                Section { ForEach(Array(c.phoneNumbers.enumerated()), id: \.offset) { _, p in FieldRow(label: label(p.label), value: p.value.stringValue) } }
            }
            if c.isKeyAvailable(CNContactEmailAddressesKey), !c.emailAddresses.isEmpty {
                Section { ForEach(Array(c.emailAddresses.enumerated()), id: \.offset) { _, e in FieldRow(label: label(e.label), value: e.value as String) } }
            }
            if c.isKeyAvailable(CNContactPostalAddressesKey), !c.postalAddresses.isEmpty {
                Section {
                    ForEach(Array(c.postalAddresses.enumerated()), id: \.offset) { _, a in
                        FieldRow(label: label(a.label), value: CNPostalAddressFormatter.string(from: a.value, style: .mailingAddress))
                    }
                }
            }
            if c.isKeyAvailable(CNContactUrlAddressesKey), !c.urlAddresses.isEmpty {
                Section { ForEach(Array(c.urlAddresses.enumerated()), id: \.offset) { _, u in FieldRow(label: label(u.label), value: u.value as String) } }
            }
            if c.isKeyAvailable(CNContactBirthdayKey), let b = c.birthday {
                Section { FieldRow(label: String(localized: "生日"), value: birthday(b)) }
            }
            if c.isKeyAvailable(CNContactNoteKey), !c.note.isEmpty {
                Section { FieldRow(label: String(localized: "备注"), value: c.note) }
            }
        }
        .navigationTitle(Text(card.name))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            ItemActions(restoreTitle: "恢复到手机", share: doShare) {
                do { toast = restoreMessage(try await ExtrasImporter.addContacts([c])) }
                catch { toast = "❌ " + error.localizedDescription }
            }
        }
        .sheet(item: $share) { ActivitySheet(items: $0.items).presentationDetents([.medium, .large]) }
        .toast($toast)
    }

    @ViewBuilder private var avatar: some View {
        if c.isKeyAvailable(CNContactImageDataKey), let d = c.imageData, let img = UIImage(data: d) {
            Image(uiImage: img).resizable().scaledToFill().frame(width: 84, height: 84).clipShape(Circle())
        } else {
            Text(String(card.name.prefix(1)))
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 84, height: 84)
                .background(Theme.gradient, in: Circle())
        }
    }

    private func birthday(_ b: DateComponents) -> String {
        var comps = b
        if comps.year == nil { comps.year = 2000 }
        guard let d = Calendar(identifier: .gregorian).date(from: comps) else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        f.setLocalizedDateFormatFromTemplate(b.year == nil ? "MMMd" : "yMMMd")
        return f.string(from: d)
    }

    private func doShare() {
        do {
            let data = try CNContactVCardSerialization.data(with: [c])
            share = ShareItems(items: [try ShareFiles.temp(data, name: card.name + ".vcf")])
        } catch {
            toast = "❌ " + error.localizedDescription
        }
    }
}
