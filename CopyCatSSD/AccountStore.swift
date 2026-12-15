import CommonCrypto
import Foundation
import LocalAuthentication
import Security

/// One person on the SSD. Their files live in `Accounts/<folder>/`, as plain
/// files (the password locks the app, not the files — a computer can still open them).
struct Account: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var folder: String
    var salt: String    // base64
    var hash: String    // base64, PBKDF2-SHA256
    var created: Date
}

/// Accounts are stored ON the SSD (`.ssd-backup/accounts.json`), so any phone
/// that plugs the drive in sees the same people. What is per-phone (kept in the
/// app): which account is "this phone's", and which accounts may use Face ID here.
@MainActor
final class AccountStore: ObservableObject {
    @Published private(set) var accounts: [Account] = []
    @Published private(set) var myID: String?
    @Published private(set) var viewingID: String?
    @Published private(set) var unlocked: Set<String> = []
    @Published private(set) var legacyItems = 0
    private(set) var root: URL?

    private let myKey = "myAccount"
    private let faceKey = "faceIDAccounts"

    var me: Account? { accounts.first { $0.id == myID } }
    var viewing: Account? { accounts.first { $0.id == viewingID } }
    var myFolder: URL? { me.flatMap(folderURL) }
    /// The album's folder — only once that account is unlocked.
    var viewingFolder: URL? {
        guard let v = viewing, unlocked.contains(v.id) else { return nil }
        return folderURL(v)
    }

    func folderURL(_ a: Account) -> URL? {
        root?.appendingPathComponent("Accounts", isDirectory: true).appendingPathComponent(a.folder, isDirectory: true)
    }

    static func listFile(_ root: URL) -> URL {
        root.appendingPathComponent(".ssd-backup", isDirectory: true).appendingPathComponent("accounts.json")
    }

    // MARK: Load

    func load(root: URL?) {
        if root != self.root { unlocked.removeAll() }
        self.root = root
        guard let root else {
            accounts = []
            myID = nil
            viewingID = nil
            legacyItems = 0
            return
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        accounts = (try? dec.decode([Account].self, from: Data(contentsOf: Self.listFile(root)))) ?? []
        let mine = UserDefaults.standard.string(forKey: myKey)
        myID = accounts.contains { $0.id == mine } ? mine : nil
        if viewingID == nil || !accounts.contains(where: { $0.id == viewingID }) {
            viewingID = myID ?? accounts.first?.id
        }
        legacyItems = accounts.isEmpty ? Self.countLegacy(root) : 0
        SharedInbox.setAccount(folder: me?.folder, name: me?.name)
    }

    /// Backups made before accounts existed sit in <root>/Photos.
    static func countLegacy(_ root: URL) -> Int {
        let photos = root.appendingPathComponent("Photos", isDirectory: true)
        guard let e = FileManager.default.enumerator(at: photos, includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles]) else { return 0 }
        var n = 0
        for case let url as URL in e where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            n += 1
        }
        return n
    }

    private func save() throws {
        guard let root else { throw SimpleError("SSD 没插上") }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let file = Self.listFile(root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try enc.encode(accounts).write(to: file)
    }

    // MARK: Create / sign in

    @discardableResult
    func create(name rawName: String, password: String, thisPhone: Bool) throws -> Account {
        guard let root else { throw SimpleError("SSD 没插上") }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw SimpleError("请输入名字") }
        guard password.count >= 4 else { throw SimpleError("密码至少 4 个字") }
        guard !accounts.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
            throw SimpleError("「\(name)」已经有了，换个名字或直接登入")
        }
        var folder = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        if folder.hasPrefix(".") { folder = "_" + folder }
        let base = folder
        var n = 2
        let accountsDir = root.appendingPathComponent("Accounts", isDirectory: true)
        while FileManager.default.fileExists(atPath: accountsDir.appendingPathComponent(folder).path) {
            folder = "\(base) \(n)"
            n += 1
        }

        let salt = Self.randomBytes(16)
        let account = Account(id: UUID().uuidString, name: name, folder: folder,
                              salt: salt.base64EncodedString(),
                              hash: Self.derive(password, salt: salt).base64EncodedString(),
                              created: Date())
        let dir = accountsDir.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if accounts.isEmpty { try adoptLegacy(root: root, into: dir) }

        accounts.append(account)
        try save()
        unlocked.insert(account.id)
        viewingID = account.id
        if thisPhone {
            setMine(account.id)
            setFaceID(account.id, true)
        }
        legacyItems = 0
        return account
    }

    /// Moves the pre-account backup (Photos, Contacts, Calendar, its record) into
    /// the first account. A move on the same drive: nothing is copied or deleted.
    private func adoptLegacy(root: URL, into dir: URL) throws {
        let fm = FileManager.default
        for name in ["Photos", "Contacts", "Calendar"] {
            let src = root.appendingPathComponent(name, isDirectory: true)
            if fm.fileExists(atPath: src.path) {
                try fm.moveItem(at: src, to: dir.appendingPathComponent(name, isDirectory: true))
            }
        }
        let oldRecord = root.appendingPathComponent(".ssd-backup/done.tsv")
        if fm.fileExists(atPath: oldRecord.path) {
            let recordDir = dir.appendingPathComponent(".ssd-backup", isDirectory: true)
            try fm.createDirectory(at: recordDir, withIntermediateDirectories: true)
            try fm.moveItem(at: oldRecord, to: recordDir.appendingPathComponent("done.tsv"))
        }
    }

    func check(_ id: String, password: String) -> Bool {
        guard !password.isEmpty, let a = accounts.first(where: { $0.id == id }),
              let salt = Data(base64Encoded: a.salt),
              let stored = Data(base64Encoded: a.hash) else { return false }
        return Self.constantTimeEqual(Self.derive(password, salt: salt), stored)
    }

    /// Password unlock. `rememberFace`: let this phone's Face ID open it next time.
    func unlock(_ id: String, password: String, rememberFace: Bool) -> Bool {
        guard check(id, password: password) else { return false }
        unlocked.insert(id)
        if rememberFace { setFaceID(id, true) }
        return true
    }

    func setMine(_ id: String) {
        myID = id
        UserDefaults.standard.set(id, forKey: myKey)
        SharedInbox.setAccount(folder: me?.folder, name: me?.name)
    }

    func view(_ id: String) { viewingID = id }

    func lockAll() { unlocked.removeAll() }

    // MARK: Face ID

    @Published private(set) var biometryAvailable = false
    private(set) var biometryName = String(localized: "脸部解锁")

    /// Checked once at launch and whenever the app comes back (user may enrol meanwhile).
    func refreshBiometry() {
        let ctx = LAContext()
        biometryAvailable = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .touchID: biometryName = String(localized: "指纹解锁")
        case .opticID: biometryName = "Optic ID"
        default: biometryName = String(localized: "脸部解锁")
        }
    }

    func faceIDEnabled(_ id: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: faceKey) ?? []).contains(id)
    }

    func setFaceID(_ id: String, _ on: Bool) {
        var set = Set(UserDefaults.standard.stringArray(forKey: faceKey) ?? [])
        if on { set.insert(id) } else { set.remove(id) }
        UserDefaults.standard.set(Array(set), forKey: faceKey)
        objectWillChange.send()
    }

    /// nil = opened. Otherwise a short reason to show (empty = user chose password / cancelled).
    func unlockWithFace(_ id: String) async -> String? {
        guard faceIDEnabled(id), let a = accounts.first(where: { $0.id == id }) else { return "" }
        let ctx = LAContext()
        ctx.localizedFallbackTitle = String(localized: "输入密码")
        do {
            if try await ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                            localizedReason: String(localized: "打开 \(a.name) 的相簿")) {
                unlocked.insert(id)
                return nil
            }
            return ""
        } catch let e as LAError {
            switch e.code {
            case .userCancel, .userFallback, .appCancel, .systemCancel: return ""
            case .biometryLockout: return String(localized: "\(biometryName)已被锁定，请输入密码")
            case .biometryNotEnrolled: return String(localized: "这台手机还没设定\(biometryName)")
            case .biometryNotAvailable: return String(localized: "\(biometryName)用不了（设定 › 面容 ID 里允许 CopyCat SSD）")
            default: return String(localized: "\(biometryName)没认出来，请再试或输入密码")
            }
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Crypto helpers

    static func randomBytes(_ n: Int) -> Data {
        var d = Data(count: n)
        _ = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }
        return d
    }

    static func derive(_ password: String, salt: Data) -> Data {
        let pw = Array(password.utf8)
        var out = Data(count: 32)
        out.withUnsafeMutableBytes { o in
            salt.withUnsafeBytes { s in
                pw.withUnsafeBufferPointer { p in
                    p.baseAddress!.withMemoryRebound(to: CChar.self, capacity: pw.count) { cp in
                        _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), cp, pw.count,
                                                 s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 120_000,
                                                 o.bindMemory(to: UInt8.self).baseAddress, 32)
                    }
                }
            }
        }
        return out
    }

    static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }
}
