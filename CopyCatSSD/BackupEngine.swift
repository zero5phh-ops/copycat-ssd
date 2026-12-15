import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers

// MARK: - Manifest

/// Which photos are already on the drive. Stored ON the drive (not in the app),
/// so a reinstall, a second iPhone or a new phone all see the same record.
/// Append-only text file: one line per finished asset, so an interrupted run
/// loses at most the asset that was in flight.
struct Manifest {
    static let folderName = ".ssd-backup"
    let file: URL
    private(set) var done: Set<String> = []

    init(root: URL, create: Bool) throws {
        let dir = root.appendingPathComponent(Manifest.folderName, isDirectory: true)
        if create {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        file = dir.appendingPathComponent("done.tsv")
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            for line in text.split(whereSeparator: \.isNewline) {
                if let id = line.split(separator: "\t", maxSplits: 1).first, !id.isEmpty {
                    done.insert(String(id))
                }
            }
        }
    }

    mutating func record(_ id: String, files: [String]) throws {
        let line = id + "\t" + files.joined(separator: "|") + "\n"
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        let fh = try FileHandle(forWritingTo: file)
        defer { try? fh.close() }
        try fh.seekToEnd()
        try fh.write(contentsOf: Data(line.utf8))
        done.insert(id)
    }
}

// MARK: - Helpers shared with PhotoKit callback queues

final class ByteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64 = 0
    func add(_ n: Int) { lock.lock(); value += Int64(n); lock.unlock() }
    func reset() { lock.lock(); value = 0; lock.unlock() }
    var total: Int64 { lock.lock(); defer { lock.unlock() }; return value }
}

/// Receives chunks from PhotoKit (on its own queue) and writes them straight to
/// the file, so a 4K video never has to fit in memory.
final class WriteSink: @unchecked Sendable {
    let handle: FileHandle
    let counter: ByteCounter
    var requestID: PHAssetResourceDataRequestID = PHInvalidAssetResourceDataRequestID
    private(set) var error: Error?

    init(handle: FileHandle, counter: ByteCounter) {
        self.handle = handle
        self.counter = counter
    }

    func write(_ data: Data) {
        guard error == nil else { return }
        do {
            try handle.write(contentsOf: data)
            counter.add(data.count)
        } catch {
            self.error = error
            PHAssetResourceManager.default().cancelDataRequest(requestID)
        }
    }
}

final class BackgroundTaskBox: @unchecked Sendable {
    var id: UIBackgroundTaskIdentifier = .invalid
}

enum BackupStop: LocalizedError {
    case driveGone, diskFull
    var errorDescription: String? {
        switch self {
        case .driveGone: return String(localized: "SSD 断开了，已停止。插回去再按「开始备份」，会从断开的地方接着做。")
        case .diskFull: return String(localized: "SSD 空间不够，已停止。")
        }
    }
}

// MARK: - Engine

@MainActor
final class BackupEngine: ObservableObject {
    enum Phase: Equatable { case idle, scanning, running, stopping }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var photoAuth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var libraryCount: Int?
    @Published private(set) var backedUpCount: Int?
    @Published private(set) var sessionTotal = 0
    @Published private(set) var sessionDone = 0
    @Published private(set) var sessionFailed = 0
    @Published private(set) var currentName = ""
    @Published private(set) var bytesThisRun: Int64 = 0
    @Published private(set) var bytesPerSecond: Double = 0
    @Published private(set) var message: String?
    @Published private(set) var errors: [String] = []

    var pendingCount: Int? {
        guard let libraryCount, let backedUpCount else { return nil }
        return max(0, libraryCount - backedUpCount)
    }

    private var runTask: Task<Void, Never>?
    private let counter = ByteCounter()
    private var ticker: Timer?
    private var lastBytes: Int64 = 0

    var canUseLibrary: Bool { photoAuth == .authorized || photoAuth == .limited }

    func requestPhotoAccess() async {
        photoAuth = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Counts for the summary line, without writing anything to the drive.
    func refreshCounts(root: URL?) {
        guard phase == .idle else { return }
        photoAuth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard canUseLibrary else { libraryCount = nil; backedUpCount = nil; return }
        let assets = Self.fetchAllAssets()
        libraryCount = assets.count
        guard let root, let manifest = try? Manifest(root: root, create: false) else {
            backedUpCount = root == nil ? nil : 0
            return
        }
        var done = 0
        assets.enumerateObjects { asset, _, _ in
            if manifest.done.contains(asset.localIdentifier) { done += 1 }
        }
        backedUpCount = done
    }

    func start(root: URL) {
        guard runTask == nil else { return }
        runTask = Task {
            await run(root: root)
            runTask = nil
        }
    }

    func stop() {
        guard phase == .running || phase == .scanning else { return }
        phase = .stopping
        runTask?.cancel()
    }

    // MARK: Run

    private func run(root: URL) async {
        errors = []
        message = nil
        phase = .scanning
        UIApplication.shared.isIdleTimerDisabled = true
        let bg = BackgroundTaskBox()
        bg.id = UIApplication.shared.beginBackgroundTask(withName: "ssd-backup") {
            UIApplication.shared.endBackgroundTask(bg.id)
            bg.id = .invalid
        }
        defer {
            UIApplication.shared.isIdleTimerDisabled = false
            if bg.id != .invalid { UIApplication.shared.endBackgroundTask(bg.id) }
            stopTicker()
            phase = .idle
            currentName = ""
        }

        var manifest: Manifest
        do {
            manifest = try Manifest(root: root, create: true)
        } catch {
            message = String(localized: "没法在 SSD 上写入：\(error.localizedDescription)")
            return
        }

        let assets = Self.fetchAllAssets()
        var todo: [PHAsset] = []
        todo.reserveCapacity(assets.count)
        assets.enumerateObjects { asset, _, _ in
            if !manifest.done.contains(asset.localIdentifier) { todo.append(asset) }
        }
        libraryCount = assets.count
        backedUpCount = assets.count - todo.count
        sessionTotal = todo.count
        sessionDone = 0
        sessionFailed = 0
        counter.reset()
        lastBytes = 0
        bytesThisRun = 0
        bytesPerSecond = 0

        if todo.isEmpty {
            message = String(localized: "全部都已经备份过了 ✅")
            return
        }

        startTicker()
        phase = .running
        let photosRoot = root.appendingPathComponent("Photos", isDirectory: true)

        for asset in todo {
            if Task.isCancelled { break }
            do {
                let files = try await backup(asset, into: photosRoot, root: root)
                try manifest.record(asset.localIdentifier, files: files)
                sessionDone += 1
                backedUpCount = (backedUpCount ?? 0) + 1
            } catch is CancellationError {
                break
            } catch {
                if !FileManager.default.fileExists(atPath: root.path) {
                    message = BackupStop.driveGone.localizedDescription
                    return
                }
                if Self.isDiskFull(error) {
                    message = BackupStop.diskFull.localizedDescription
                    return
                }
                sessionFailed += 1
                let name = currentName.isEmpty ? asset.localIdentifier : currentName
                errors.append("\(name)：\(error.localizedDescription)")
                if errors.count > 200 { errors.removeFirst() }
            }
        }

        bytesThisRun = counter.total
        if Task.isCancelled {
            message = String(localized: "已停止（本次完成 \(sessionDone) 项）。下次按「开始备份」会接着做。")
        } else if sessionFailed == 0 {
            message = String(localized: "完成 ✅ 本次备份 \(sessionDone) 项")
        } else {
            message = String(localized: "完成，但有 \(sessionFailed) 项失败（见下方）。再按一次「开始备份」会重试失败的。")
        }
    }

    /// Writes every original file of one photo/video into Photos/YYYY/MM/.
    /// Returns the paths (relative to the backup folder) that now hold it.
    private func backup(_ asset: PHAsset, into photosRoot: URL, root: URL) async throws -> [String] {
        let resources = PHAssetResource.assetResources(for: asset)
        let wanted: [PHAssetResourceType] = [
            .photo, .video, .audio, .alternatePhoto,
            .pairedVideo, .fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo,
        ]
        let list = resources.filter { wanted.contains($0.type) }
        guard !list.isEmpty else { return [] }

        let primary = resources.first { [.photo, .video, .audio].contains($0.type) } ?? list[0]
        currentName = primary.originalFilename
        let baseName = (Self.clean(primary.originalFilename) as NSString).deletingPathExtension

        let date = asset.creationDate ?? asset.modificationDate ?? Date()
        let parts = Calendar.current.dateComponents([.year, .month], from: date)
        let dir = photosRoot
            .appendingPathComponent(String(format: "%04d", parts.year ?? 0), isDirectory: true)
            .appendingPathComponent(String(format: "%02d", parts.month ?? 0), isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var written: [String] = []
        for resource in list {
            try Task.checkCancellation()
            var target = dir.appendingPathComponent(Self.fileName(for: resource, base: baseName))
            if FileManager.default.fileExists(atPath: target.path) {
                // Same name already there: if it is the same size it is this very file
                // (e.g. after a reinstall), so do not copy it twice.
                if let expected = Self.knownSize(resource), Self.fileSize(target) == expected {
                    written.append(Self.relative(target, to: root))
                    continue
                }
                target = Self.uniqueURL(target)
            }
            try await export(resource, to: target)
            // File date = when the photo was taken, so computers sort it right
            // and a restore puts it back on the right day.
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: target.path)
            written.append(Self.relative(target, to: root))
        }
        return written
    }

    private func export(_ resource: PHAssetResource, to target: URL) async throws {
        let part = target.deletingLastPathComponent()
            .appendingPathComponent("." + target.lastPathComponent + ".part")
        try? FileManager.default.removeItem(at: part)
        guard FileManager.default.createFile(atPath: part.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: part)
        let sink = WriteSink(handle: handle, counter: counter)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true // fetch the original from iCloud if needed

        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    sink.requestID = PHAssetResourceManager.default().requestData(
                        for: resource,
                        options: options,
                        dataReceivedHandler: { data in sink.write(data) },
                        completionHandler: { error in
                            if let e = sink.error { cont.resume(throwing: e) }
                            else if let error { cont.resume(throwing: error) }
                            else { cont.resume() }
                        }
                    )
                }
            } onCancel: {
                PHAssetResourceManager.default().cancelDataRequest(sink.requestID)
            }
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: part)
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
        try FileManager.default.moveItem(at: part, to: target)
    }

    // MARK: Speed ticker

    private func startTicker() {
        stopTicker()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        let now = counter.total
        let delta = Double(now - lastBytes)
        lastBytes = now
        bytesThisRun = now
        bytesPerSecond = bytesPerSecond == 0 ? delta : bytesPerSecond * 0.7 + delta * 0.3
    }

    // MARK: Static helpers

    static func fetchAllAssets() -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        options.includeAllBurstAssets = true
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        return PHAsset.fetchAssets(with: options)
    }

    static func fileName(for resource: PHAssetResource, base: String) -> String {
        let original = clean(resource.originalFilename)
        var ext = (original as NSString).pathExtension
        if ext.isEmpty {
            ext = UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension ?? "dat"
        }
        switch resource.type {
        case .fullSizePhoto, .fullSizeVideo:
            return "\(base)_edited.\(ext)"
        case .fullSizePairedVideo:
            return "\(base)_edited_live.\(ext)"
        case .pairedVideo:
            return "\(base).\(ext)" // IMG_1234.HEIC + IMG_1234.MOV, like a Mac import
        default:
            return original.isEmpty ? "\(base).\(ext)" : original
        }
    }

    static func clean(_ name: String) -> String {
        name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
    }

    /// PhotoKit knows the file size before downloading, but only through an
    /// undocumented property; ask politely and fall back to "unknown".
    static func knownSize(_ resource: PHAssetResource) -> Int64? {
        guard resource.responds(to: Selector(("fileSize"))) else { return nil }
        return (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value
    }

    static func fileSize(_ url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return (attrs[.size] as? NSNumber)?.int64Value
    }

    static func uniqueURL(_ url: URL) -> URL {
        let dir = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        var n = 2
        while true {
            let candidate = dir.appendingPathComponent(ext.isEmpty ? "\(base)_\(n)" : "\(base)_\(n).\(ext)")
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }

    static func relative(_ url: URL, to root: URL) -> String {
        let full = url.standardizedFileURL.path
        let prefix = root.standardizedFileURL.path + "/"
        return full.hasPrefix(prefix) ? String(full.dropFirst(prefix.count)) : url.lastPathComponent
    }

    static func isDiskFull(_ error: Error) -> Bool {
        var e: NSError? = error as NSError
        while let cur = e {
            if cur.domain == NSCocoaErrorDomain && cur.code == NSFileWriteOutOfSpaceError { return true }
            if cur.domain == NSPOSIXErrorDomain && cur.code == Int(ENOSPC) { return true }
            e = cur.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}
