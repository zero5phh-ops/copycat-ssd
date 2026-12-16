import AuthenticationServices
import SwiftUI

/// Passwords app → "Export Data to Another App" → CopyCat SSD (iOS 26 and later).
/// iOS opens the app with a one-time token; the data is fetched into memory and goes
/// straight into the encrypted vault; the SSD never holds an unencrypted copy.
@MainActor
final class PasswordTransfer: ObservableObject {
    static let shared = PasswordTransfer()
    /// Everything that was handed over, as Apple's format: passkeys, codes and Wi-Fi included.
    static let fullPath = "Passwords/Passwords.json"

    struct Pending: Identifiable {
        let id = UUID()
        var full: Data
        var csv: Data
        var counts: TransferCounts
    }

    @Published var pending: Pending?
    @Published var error: String?
    @Published var fetching = false

    @available(iOS 26.0, *)
    func receive(_ activity: NSUserActivity) {
        guard let token = activity.userInfo?[ASCredentialImportToken] as? UUID else {
            error = String(localized: "没有收到密码，请在「密码」App 再导出一次。")
            return
        }
        fetching = true
        Task {
            defer { fetching = false }
            do {
                let data = try await ASCredentialImportManager().importCredentials(token: token)
                pending = try Self.prepare(data)
            } catch {
                self.error = String(localized: "没有收到密码：\(error.localizedDescription)")
            }
        }
    }

    @available(iOS 26.0, *)
    static func prepare(_ data: ASExportedCredentialData) throws -> Pending {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let items = data.accounts.flatMap(\.items)
        var counts = TransferCounts()
        var rows: [[String]] = [["Title", "URL", "Username", "Password", "Notes", "OTPAuth"]]
        for item in items {
            var user = "", password = "", notes: [String] = [], otp = "", isLogin = false
            for c in item.credentials {
                switch c {
                case .basicAuthentication(let b):
                    user = b.userName?.value ?? ""
                    password = b.password?.value ?? ""
                    isLogin = true
                case .totp(let t):
                    counts.codes += 1
                    otp = Self.otpURL(t, title: item.title)
                    isLogin = true
                case .note(let n): notes.append(n.content.value)
                case .passkey: counts.passkeys += 1
                case .wifi: counts.wifi += 1
                default: counts.other += 1
                }
            }
            if isLogin {
                if !password.isEmpty { counts.passwords += 1 }
                rows.append([item.title, item.scope?.urls.first?.absoluteString ?? "", user, password,
                             notes.joined(separator: "\n"), otp])
            }
        }
        guard !items.isEmpty else { throw SimpleError("「密码」App 没有交出任何东西") }
        return Pending(full: try enc.encode(data), csv: PasswordCSV.write(rows), counts: counts)
    }

    @available(iOS 26.0, *)
    private static func otpURL(_ t: ASImportableCredential.TOTP, title: String) -> String {
        var c = URLComponents()
        c.scheme = "otpauth"
        c.host = "totp"
        let issuer = t.issuer ?? title
        c.path = "/" + issuer + (t.userName.map { ":" + $0 } ?? "")
        c.queryItems = [URLQueryItem(name: "secret", value: base32(t.secret)),
                        URLQueryItem(name: "issuer", value: issuer),
                        URLQueryItem(name: "algorithm", value: t.algorithm.rawValue.uppercased()),
                        URLQueryItem(name: "digits", value: String(t.digits)),
                        URLQueryItem(name: "period", value: String(t.period))]
        return c.string ?? ""
    }

    static func base32(_ data: Data) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var out = "", buffer = 0, bits = 0
        for byte in data {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                out.append(letters[(buffer >> (bits - 5)) & 31])
                bits -= 5
            }
            buffer &= (1 << bits) - 1
        }
        if bits > 0 { out.append(letters[(buffer << (5 - bits)) & 31]) }
        return out
    }

    /// Writes both copies into the open vault and reads them back before saying it worked.
    func save(_ p: Pending, to account: URL) throws {
        let vault = Vault.shared
        try vault.put(account, data: p.full, path: Self.fullPath)
        try vault.put(account, data: p.csv, path: PasswordsBrowser.path)
        guard let full = vault.entry(account, path: Self.fullPath), try vault.read(account, full) == p.full,
              let csv = vault.entry(account, path: PasswordsBrowser.path), try vault.read(account, csv) == p.csv else {
            throw SimpleError("存进 SSD 后读回来不一样，请再试一次")
        }
    }

    /// Wi-Fi networks and passkeys in the newest full copy (the CSV can't hold them).
    static func extras(_ data: Data) -> (wifi: [Login], passkeys: [String]) {
        guard #available(iOS 26.0, *) else { return ([], []) }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let all = try? dec.decode(ASExportedCredentialData.self, from: data) else { return ([], []) }
        var wifi: [Login] = [], keys: [String] = []
        for item in all.accounts.flatMap(\.items) {
            for c in item.credentials {
                if case .wifi(let w) = c {
                    wifi.append(Login(title: w.ssid?.value ?? item.title, url: "", username: "",
                                      password: w.passphrase?.value ?? "", notes: "", otp: ""))
                }
                if case .passkey(let k) = c { keys.append(k.relyingPartyIdentifier + " · " + k.userName) }
            }
        }
        return (wifi.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending },
                keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
    }
}

struct TransferCounts {
    var passwords = 0, passkeys = 0, codes = 0, wifi = 0, other = 0

    var text: String {
        var parts: [String] = []
        if passwords > 0 { parts.append(String(localized: "\(passwords) 个密码")) }
        if passkeys > 0 { parts.append(String(localized: "\(passkeys) 个通行密钥")) }
        if codes > 0 { parts.append(String(localized: "\(codes) 个验证码")) }
        if wifi > 0 { parts.append(String(localized: "\(wifi) 个 Wi-Fi")) }
        if other > 0 { parts.append(String(localized: "\(other) 个其他项目")) }
        return parts.joined(separator: String(localized: "、"))
    }
}

/// The sheet that takes over once the passwords arrive: plug in, open the vault, saved.
struct PasswordTransferSheet: View {
    let pending: PasswordTransfer.Pending
    @EnvironmentObject private var drive: DriveFolder
    @EnvironmentObject private var accounts: AccountStore
    @ObservedObject private var vault = Vault.shared
    @Environment(\.dismiss) private var dismiss
    @State private var saved = false
    @State private var error: String?
    @State private var confirmCancel = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 6) {
                    Text("收到 \(pending.counts.text)").font(.headline).multilineTextAlignment(.center)
                    if !saved { Text("还没存进 SSD").font(.footnote).foregroundStyle(Theme.sub) }
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(Theme.orangeTint)
                step.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.bg)
            .navigationTitle(Text("备份密码"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !saved { Button("取消") { confirmCancel = true } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saved { Button("完成") { dismiss() } }
                }
            }
            .alert(Text("不存了？"), isPresented: $confirmCancel) {
                Button("不存", role: .destructive) { dismiss() }
                Button("继续", role: .cancel) {}
            } message: { Text("要再备份，得在「密码」App 重新导出一次。") }
        }
        .tint(Theme.orange)
        .interactiveDismissDisabled(!saved)
        .onAppear { saveIfOpen() }
        .onChange(of: vault.keys.count) { _, _ in saveIfOpen() }
    }

    @ViewBuilder
    private var step: some View {
        if saved {
            note("checkmark.circle.fill", "已加密存进 SSD 的保险箱。到「资料」→「保险箱」就能看。")
        } else if let error {
            VStack(spacing: 16) {
                note("exclamationmark.triangle.fill", LocalizedStringKey(error))
                Button("再试一次") { self.error = nil; saveIfOpen() }.buttonStyle(PillButtonStyle()).padding(.horizontal, 40)
            }
        } else if drive.availableURL == nil {
            note("externaldrive", drive.hasChosenFolder ? "插上 SSD 就会继续。" : "先到「备份」选择 SSD 上的资料夹，再从「密码」App 导出一次。")
        } else if let account = accounts.myFolder {
            if !vault.exists(account) || !vault.isUnlocked(account) { VaultView(account: account) }
            else { ProgressView() }
        } else {
            note("person.crop.circle.badge.plus", "SSD 上还没有这台手机的账号。先到「备份」新建一个，再从「密码」App 导出一次。")
        }
    }

    private func note(_ icon: String, _ text: LocalizedStringKey) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 46)).foregroundStyle(Theme.orange)
            Text(text).multilineTextAlignment(.center).foregroundStyle(Theme.ink)
        }
        .padding(32)
    }

    private func saveIfOpen() {
        guard !saved, error == nil, drive.availableURL != nil,
              let account = accounts.myFolder, vault.isUnlocked(account) else { return }
        do { try PasswordTransfer.shared.save(pending, to: account); saved = true }
        catch { self.error = error.localizedDescription }
    }
}

extension View {
    /// Receives the hand-over from the Passwords app.
    func passwordTransfer() -> some View { modifier(PasswordTransferModifier()) }
}

private struct PasswordTransferModifier: ViewModifier {
    @ObservedObject private var transfer = PasswordTransfer.shared

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 26.0, *) {
                content.onContinueUserActivity(ASCredentialExchangeActivity) { transfer.receive($0) }
            } else { content }
        }
        .sheet(item: $transfer.pending) { PasswordTransferSheet(pending: $0) }
        .alert(Text("备份密码"), isPresented: Binding(get: { transfer.error != nil }, set: { if !$0 { transfer.error = nil } })) {
            Button("好") {}
        } message: { Text(transfer.error ?? "") }
    }
}
