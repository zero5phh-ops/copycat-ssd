import Foundation

/// What the "Share → CopyCat SSD" extension needs to know, kept in the app group:
/// the SSD bookmark and which account is this phone's. The extension writes notes
/// straight to the SSD when it can, otherwise into `Inbox/<account>/Notes/` here;
/// `flush` moves those onto the SSD when it is plugged in.
enum SharedInbox {
    static let group = "group.com.lonnypang.ssdbackup"
    static var defaults: UserDefaults? { UserDefaults(suiteName: group) }
    static var inbox: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    static func setDrive(bookmark: Data?) { defaults?.set(bookmark, forKey: "driveBookmark") }

    static func setAccount(folder: String?, name: String?) {
        defaults?.set(folder, forKey: "myFolder")
        defaults?.set(name, forKey: "myName")
    }

    /// Moves everything waiting in the inbox onto the drive. Returns how many notes / chats moved.
    /// Only the inbox copy (inside the app) is removed, and only after the move succeeded.
    private static let flushLock = NSLock()

    @discardableResult
    static func flush(root: URL, myFolder: String?) -> Int {
        guard flushLock.try() else { return 0 }   // a big move is already running
        defer { flushLock.unlock() }
        let fm = FileManager.default
        guard let inbox, let owners = try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles]) else { return 0 }
        var moved = 0
        for owner in owners {
            // "_" = shared before this phone had an account.
            let folder = owner.lastPathComponent == "_" ? myFolder : owner.lastPathComponent
            var base = root
            if let folder { base = base.appendingPathComponent("Accounts").appendingPathComponent(folder) }
            for kind in (try? fm.contentsOfDirectory(at: owner, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
                let destDir = base.appendingPathComponent(kind.lastPathComponent, isDirectory: true)
                guard (try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)) != nil else { continue }
                for item in (try? fm.contentsOfDirectory(at: kind, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
                    if item.pathExtension == "part" { continue }
                    // A big export waits here as its .zip: copy it like a file; the WhatsApp tab unpacks it.
                    if ChatApp(rawValue: kind.lastPathComponent) != nil, item.pathExtension.lowercased() != "zip" {
                        // A chat folder: update the same chat on the SSD instead of making "<name> 2".
                        let dest = destDir.appendingPathComponent(item.lastPathComponent, isDirectory: true)
                        if (try? WhatsAppArchive.merge(item, into: dest)) != nil {
                            try? fm.removeItem(at: item)   // the inbox copy inside the app, never the SSD
                            moved += 1
                        }
                        continue
                    }
                    let dest = unique(destDir.appendingPathComponent(item.lastPathComponent))
                    let part = dest.appendingPathExtension("part")
                    do {
                        try fm.copyItem(at: item, to: part)
                        try fm.moveItem(at: part, to: dest)
                        try fm.removeItem(at: item)   // the inbox copy inside the app, never the SSD
                        moved += 1
                    } catch {
                        try? fm.removeItem(at: part)
                    }
                }
            }
        }
        return moved
    }

    static var pending: Int {
        let fm = FileManager.default
        guard let inbox, let e = fm.enumerator(at: inbox, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return 0 }
        // owner/kind/item → depth 3
        var n = 0
        for case let url as URL in e where e.level == 3 && url.pathExtension != "part" { n += 1; e.skipDescendants() }
        return n
    }

    private static func unique(_ url: URL) -> URL {
        var candidate = url
        var n = 2
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent()
                .appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}
