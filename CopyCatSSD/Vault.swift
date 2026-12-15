import CommonCrypto
import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The vault: `<account>/Vault/` on the SSD, locked with its own password (not the account's).
/// Everything inside is AES-256-GCM encrypted — file names too — so the SSD on its own shows
/// only `vault.json`, `index.ccv` and `blobs/<random>.ccv`. Forgetting the password means
/// nobody can open it; there is no back door.
///
/// - vault.json: salt + PBKDF2 rounds + the random master key, wrapped with the password key.
/// - index.ccv:  encrypted JSON list of entries (path, size, date, blob id).
/// - blobs/*.ccv: "CCV1" + chunks of [UInt32 length][nonce|ciphertext|tag], 1 MiB plaintext each;
///   the chunk number and a last-chunk flag are bound in as associated data.
@MainActor
final class Vault: ObservableObject {
    struct Entry: Codable, Identifiable, Hashable {
        var id: String            // blob name
        var path: String          // "Passwords/…csv", "Files/Downloads/x.pdf", "_Earlier versions/…"
        var size: Int64
        var modified: Date
        var added: Date
    }

    private struct Header: Codable {
        var v = 1
        var id: String
        var salt: String
        var rounds: Int
        var wrapped: String       // master key sealed with the password key (AES-GCM combined)
        var created: Date
    }

    static let shared = Vault()
    static let earlier = "_Earlier versions"

    /// Unlocked vaults by account folder path. Cleared when the app leaves the screen.
    @Published private(set) var keys: [String: SymmetricKey] = [:]
    @Published private(set) var entries: [String: [Entry]] = [:]

    static func dir(_ account: URL) -> URL { account.appendingPathComponent("Vault", isDirectory: true) }
    private static func headerURL(_ account: URL) -> URL { dir(account).appendingPathComponent("vault.json") }
    private static func indexURL(_ account: URL) -> URL { dir(account).appendingPathComponent("index.ccv") }
    nonisolated static func blobURL(_ account: URL, _ id: String) -> URL {
        account.appendingPathComponent("Vault/blobs", isDirectory: true).appendingPathComponent(id + ".ccv")
    }

    func exists(_ account: URL) -> Bool { FileManager.default.fileExists(atPath: Self.headerURL(account).path) }
    func isUnlocked(_ account: URL) -> Bool { keys[account.path] != nil }
    func key(_ account: URL) -> SymmetricKey? { keys[account.path] }
    func list(_ account: URL) -> [Entry] { entries[account.path] ?? [] }

    func lockAll() {
        keys.removeAll()
        entries.removeAll()
        VaultTemp.clean()
    }

    /// Locked by hand: don't pop Face ID right back up.
    @Published var lockedByHand = false

    func lock(_ account: URL) {
        lockedByHand = true
        keys[account.path] = nil
        entries[account.path] = nil
        VaultTemp.clean()
    }

    // MARK: Create / unlock

    static let minLength = 6

    func create(_ account: URL, password: String) throws {
        guard !exists(account) else { throw SimpleError("这个账号已经有保险箱了") }
        guard password.count >= Self.minLength else { throw SimpleError("保险箱密码至少 6 个字") }
        let master = SymmetricKey(size: .bits256)
        let salt = AccountStore.randomBytes(16)
        let rounds = 300_000
        let kek = Self.derive(password, salt: salt, rounds: rounds)
        let wrapped = try AES.GCM.seal(master.withUnsafeBytes { Data($0) }, using: kek).combined!
        let header = Header(id: UUID().uuidString, salt: salt.base64EncodedString(), rounds: rounds,
                            wrapped: wrapped.base64EncodedString(), created: Date())
        let fm = FileManager.default
        try fm.createDirectory(at: Self.dir(account).appendingPathComponent("blobs", isDirectory: true), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(header).write(to: Self.headerURL(account), options: .atomic)
        try writeReadme(account)
        keys[account.path] = master
        entries[account.path] = []
        try saveIndex(account)
    }

    private func writeReadme(_ account: URL) throws {
        let text = """
        CopyCat SSD vault — 保险箱

        Everything in this folder is encrypted (AES-256-GCM) with the vault password.
        Open it with CopyCat SSD → Data → Vault. Without the password nobody can read it.
        这个资料夹里的东西都用保险箱密码加密了，只能用 CopyCat SSD →「资料」→「保险箱」打开。
        """
        try text.write(to: Self.dir(account).appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
    }

    private func header(_ account: URL) throws -> Header {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(Header.self, from: Data(contentsOf: Self.headerURL(account)))
    }

    /// Password unlock. Returns false for a wrong password.
    func unlock(_ account: URL, password: String) async throws -> Bool {
        let h = try header(account)
        guard let salt = Data(base64Encoded: h.salt), let wrapped = Data(base64Encoded: h.wrapped) else {
            throw SimpleError("保险箱的 vault.json 坏了")
        }
        let master: SymmetricKey? = await Task.detached(priority: .userInitiated) {
            let kek = Self.derive(password, salt: salt, rounds: h.rounds)
            guard let box = try? AES.GCM.SealedBox(combined: wrapped),
                  let raw = try? AES.GCM.open(box, using: kek) else { return nil }
            return SymmetricKey(data: raw)
        }.value
        guard let master else { return false }
        try open(account, master: master)
        return true
    }

    private func open(_ account: URL, master: SymmetricKey) throws {
        let url = Self.indexURL(account)
        var list: [Entry] = []
        if FileManager.default.fileExists(atPath: url.path) {
            let data = try Self.decryptSmall(Data(contentsOf: url), key: master)
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            list = try dec.decode([Entry].self, from: data)
        }
        keys[account.path] = master
        entries[account.path] = list
        lockedByHand = false
    }

    // MARK: Face ID (the master key kept in this phone's keychain, behind Face ID)

    private func keychainAccount(_ account: URL) -> String? { (try? header(account))?.id }

    func faceEnabled(_ account: URL) -> Bool {
        guard let id = keychainAccount(account) else { return false }
        return UserDefaults.standard.bool(forKey: "vaultFace.\(id)")
    }

    /// Needs the vault unlocked (the key is copied into the keychain).
    func setFace(_ account: URL, _ on: Bool) throws {
        guard let id = keychainAccount(account) else { return }
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: "CopyCatSSD.vault",
                                   kSecAttrAccount as String: id]
        SecItemDelete(base as CFDictionary)
        UserDefaults.standard.set(false, forKey: "vaultFace.\(id)")
        objectWillChange.send()
        guard on, let master = keys[account.path] else { return }
        var err: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                           .biometryCurrentSet, &err) else {
            throw SimpleError("这台手机没设定密码或面容 ID")
        }
        var add = base
        add[kSecAttrAccessControl as String] = access
        add[kSecValueData as String] = master.withUnsafeBytes { Data($0) }
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw SimpleError("没能存进钥匙串（\(status)）") }
        UserDefaults.standard.set(true, forKey: "vaultFace.\(id)")
    }

    /// nil = opened; "" = cancelled / not set up; otherwise a message.
    func unlockWithFace(_ account: URL) async -> String? {
        guard faceEnabled(account), let id = keychainAccount(account) else { return "" }
        let ctx = LAContext()
        ctx.localizedReason = String(localized: "打开保险箱")
        ctx.localizedFallbackTitle = String(localized: "输入密码")
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: "CopyCatSSD.vault",
                                    kSecAttrAccount as String: id,
                                    kSecReturnData as String: true,
                                    kSecUseAuthenticationContext as String: ctx]
        let result: (OSStatus, Data?) = await Task.detached {
            var out: CFTypeRef?
            let s = SecItemCopyMatching(query as CFDictionary, &out)
            return (s, out as? Data)
        }.value
        switch result.0 {
        case errSecSuccess:
            guard let raw = result.1 else { return "" }
            do { try open(account, master: SymmetricKey(data: raw)); return nil }
            catch { return error.localizedDescription }
        case errSecUserCanceled, errSecAuthFailed: return ""
        case errSecItemNotFound:
            UserDefaults.standard.set(false, forKey: "vaultFace.\(id)")
            return String(localized: "面容 ID 改过了，请输入保险箱密码")
        default: return String(localized: "面容 ID 没打开（\(result.0)），请输入密码")
        }
    }

    // MARK: Index

    func saveIndex(_ account: URL) throws {
        guard let key = keys[account.path] else { throw SimpleError("保险箱锁着") }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let sealed = try Self.encryptSmall(enc.encode(list(account)), key: key)
        let url = Self.indexURL(account)
        let fm = FileManager.default
        // Keep the previous index next to it (the app never deletes on the SSD).
        let prev = Self.dir(account).appendingPathComponent("index.prev.ccv")
        if fm.fileExists(atPath: url.path), let old = try? Data(contentsOf: url) {
            try? old.write(to: prev, options: .atomic)
        }
        try sealed.write(to: url, options: .atomic)
    }

    /// The newest entry at this path.
    func entry(_ account: URL, path: String) -> Entry? {
        list(account).last { $0.path == path }
    }

    /// Records a blob that was just written. An entry already at that path moves to
    /// "_Earlier versions/<path> (date)" — kept, never removed.
    func record(_ account: URL, _ new: Entry, save: Bool = true) throws {
        var list = entries[account.path] ?? []
        if let i = list.lastIndex(where: { $0.path == new.path }) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HHmm"
            let p = list[i].path as NSString
            let ext = p.pathExtension
            let stem = (p.deletingPathExtension as NSString)
            list[i].path = Self.earlier + "/" + (stem as String) + " (\(f.string(from: list[i].modified)))" + (ext.isEmpty ? "" : ".\(ext)")
        }
        list.append(new)
        entries[account.path] = list
        if save { try saveIndex(account) }
    }

    /// Encrypts a whole small item (passwords CSV) as a new entry.
    func put(_ account: URL, data: Data, path: String, modified: Date = Date()) throws {
        guard let key = keys[account.path] else { throw SimpleError("保险箱锁着") }
        let id = UUID().uuidString
        let url = Self.blobURL(account, id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encryptStream(from: InputStream(data: data), to: url, key: key)
        try record(account, Entry(id: id, path: path, size: Int64(data.count), modified: modified, added: Date()))
    }

    func read(_ account: URL, _ e: Entry) throws -> Data {
        guard let key = keys[account.path] else { throw SimpleError("保险箱锁着") }
        let tmp = try VaultTemp.file(name: "read-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Self.decryptFile(Self.blobURL(account, e.id), to: tmp, key: key)
        return try Data(contentsOf: tmp)
    }

    /// Decrypted copy in the app's private temp folder, for Quick Look / sharing.
    /// Wiped when the vault locks or the app leaves the screen.
    func openCopy(_ account: URL, _ e: Entry) async throws -> URL {
        guard let key = keys[account.path] else { throw SimpleError("保险箱锁着") }
        let out = try VaultTemp.file(name: (e.path as NSString).lastPathComponent)
        let blob = Self.blobURL(account, e.id)
        try await Task.detached(priority: .userInitiated) { try Self.decryptFile(blob, to: out, key: key) }.value
        return out
    }

    // MARK: Crypto (no main thread)

    nonisolated static func derive(_ password: String, salt: Data, rounds: Int) -> SymmetricKey {
        let pw = Array(password.utf8)
        var out = Data(count: 32)
        out.withUnsafeMutableBytes { o in
            salt.withUnsafeBytes { s in
                pw.withUnsafeBufferPointer { p in
                    p.baseAddress!.withMemoryRebound(to: CChar.self, capacity: max(pw.count, 1)) { cp in
                        _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), cp, pw.count,
                                                 s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds),
                                                 o.bindMemory(to: UInt8.self).baseAddress, 32)
                    }
                }
            }
        }
        return SymmetricKey(data: out)
    }

    private static let magic = Data("CCV1".utf8)
    nonisolated static let chunk = 1 << 20

    nonisolated static func encryptSmall(_ data: Data, key: SymmetricKey) throws -> Data {
        magic + (try AES.GCM.seal(data, using: key, authenticating: magic).combined!)
    }

    nonisolated static func decryptSmall(_ data: Data, key: SymmetricKey) throws -> Data {
        guard data.prefix(4) == magic else { throw SimpleError("保险箱里的档案坏了") }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: data.dropFirst(4)), using: key, authenticating: magic)
    }

    private nonisolated static func aad(_ n: UInt64, last: Bool) -> Data {
        var be = n.bigEndian
        return Data(bytes: &be, count: 8) + Data([last ? 1 : 0])
    }

    /// Streams `input` into an encrypted blob (written to a temp name first, then moved into place).
    nonisolated static func encryptStream(from input: InputStream, to url: URL, key: SymmetricKey) throws {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".writing-\(UUID().uuidString)")
        guard let out = OutputStream(url: tmp, append: false) else { throw SimpleError("写不进 SSD") }
        input.open(); out.open()
        defer { input.close(); out.close() }
        func write(_ d: Data) throws {
            try d.withUnsafeBytes { p in
                var off = 0
                while off < d.count {
                    let n = out.write(p.bindMemory(to: UInt8.self).baseAddress! + off, maxLength: d.count - off)
                    if n <= 0 { throw out.streamError ?? SimpleError("写不进 SSD") }
                    off += n
                }
            }
        }
        func readChunk() throws -> Data {
            var buf = [UInt8](repeating: 0, count: chunk)
            var got = 0
            while got < chunk {
                let n = input.read(&buf[got], maxLength: chunk - got)
                if n < 0 { throw input.streamError ?? SimpleError("读不到原档") }
                if n == 0 { break }
                got += n
            }
            return Data(buf[0..<got])
        }
        try write(magic)
        var index: UInt64 = 0
        var current = try readChunk()
        while true {
            let next = current.count == chunk ? try readChunk() : Data()
            let last = next.isEmpty
            let sealed = try AES.GCM.seal(current, using: key, authenticating: aad(index, last: last)).combined!
            var len = UInt32(sealed.count).bigEndian
            try write(Data(bytes: &len, count: 4))
            try write(sealed)
            if last { break }
            current = next
            index += 1
        }
        out.close()
        try FileManager.default.moveItem(at: tmp, to: url)
        try? FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: url.path)
    }

    nonisolated static func decryptFile(_ blob: URL, to out: URL, key: SymmetricKey) throws {
        let h = try FileHandle(forReadingFrom: blob)
        defer { try? h.close() }
        guard try h.read(upToCount: 4) == magic else { throw SimpleError("保险箱里的档案坏了") }
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let w = try FileHandle(forWritingTo: out)
        defer { try? w.close() }
        var index: UInt64 = 0
        var sawLast = false
        while let lenData = try h.read(upToCount: 4), lenData.count == 4 {
            let len = lenData.reduce(0) { ($0 << 8) | Int($1) }
            guard let sealed = try h.read(upToCount: len), sealed.count == len else { throw SimpleError("保险箱里的档案不完整") }
            let box = try AES.GCM.SealedBox(combined: sealed)
            if let plain = try? AES.GCM.open(box, using: key, authenticating: aad(index, last: false)) {
                try w.write(contentsOf: plain)
            } else {
                try w.write(contentsOf: AES.GCM.open(box, using: key, authenticating: aad(index, last: true)))
                sawLast = true
                break
            }
            index += 1
        }
        guard sawLast else { throw SimpleError("保险箱里的档案不完整") }
    }
}

/// Decrypted copies live only here, and only while the vault is open.
enum VaultTemp {
    static var dir: URL { FileManager.default.temporaryDirectory.appendingPathComponent("vault-open", isDirectory: true) }

    static func file(name: String) throws -> URL {
        let d = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        return d.appendingPathComponent(ShareFiles.clean(name))
    }

    static func clean() { try? FileManager.default.removeItem(at: dir) }
}
