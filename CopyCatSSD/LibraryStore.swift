import AVFoundation
import Foundation
import ImageIO
import UIKit

/// One thing in the album: a photo (maybe with its Live Photo video) or a video,
/// read straight from the files on the SSD. The SSD is the source of truth:
/// deleting a photo on the phone never touches anything here.
struct LibItem: Identifiable, Hashable {
    enum Tag { case edited, adjusted, copy }

    let id: String          // path relative to the backup folder
    let url: URL
    let isVideo: Bool
    let liveURL: URL?       // the .MOV half of a Live Photo
    let tag: Tag?
    let date: Date          // file date = when the photo was taken (set at backup)
    let size: Int64

    var name: String { url.lastPathComponent }
}

struct MonthGroup: Identifiable {
    let id: String          // "2026/12"
    let title: String       // "2026 年 12 月"
    var items: [LibItem]
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var groups: [MonthGroup] = []
    @Published private(set) var loading = false
    @Published private(set) var total = 0
    private(set) var root: URL?

    func reload(root: URL?) async {
        self.root = root
        guard let root else {
            groups = []
            total = 0
            return
        }
        loading = true
        let result = await Task.detached(priority: .userInitiated) { LibraryStore.scan(root) }.value
        groups = result
        total = result.reduce(0) { $0 + $1.items.count }
        loading = false
    }

    static let imageExts: Set<String> = ["heic", "heif", "jpg", "jpeg", "png", "dng", "gif", "tif", "tiff", "webp", "raw"]
    static let videoExts: Set<String> = ["mov", "mp4", "m4v", "hevc", "3gp"]

    nonisolated static func scan(_ root: URL) -> [MonthGroup] {
        let photos = root.appendingPathComponent("Photos", isDirectory: true)
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: photos, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return []
        }
        struct Entry { let url: URL; let date: Date; let size: Int64 }
        var byDir: [String: [Entry]] = [:]
        for case let url as URL in walker {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            let dir = url.deletingLastPathComponent().path
            byDir[dir, default: []].append(Entry(url: url, date: v.contentModificationDate ?? .distantPast, size: Int64(v.fileSize ?? 0)))
        }

        let rootPath = root.standardizedFileURL.path + "/"
        let photosPath = photos.standardizedFileURL.path + "/"
        var groups: [String: MonthGroup] = [:]

        for (dir, entries) in byDir {
            // Pair Live Photos: IMG_1.HEIC + IMG_1.MOV (or IMG_1_edited + IMG_1_edited_live).
            var imageBases: [String: Entry] = [:]
            for e in entries where imageExts.contains(e.url.pathExtension.lowercased()) {
                imageBases[e.url.deletingPathExtension().lastPathComponent.lowercased()] = e
            }
            var liveFor: [String: URL] = [:]   // image base -> mov
            var pairedMovs = Set<String>()
            for e in entries where videoExts.contains(e.url.pathExtension.lowercased()) {
                var base = e.url.deletingPathExtension().lastPathComponent.lowercased()
                if imageBases[base] == nil, base.hasSuffix("_live") { base = String(base.dropLast(5)) }
                if imageBases[base] != nil, liveFor[base] == nil {
                    liveFor[base] = e.url
                    pairedMovs.insert(e.url.path)
                }
            }

            let full = URL(fileURLWithPath: dir).standardizedFileURL.path + "/"
            let monthKey = full.hasPrefix(photosPath) ? String(full.dropFirst(photosPath.count).dropLast()) : "其他"
            let parts = monthKey.split(separator: "/")
            let title = parts.count == 2 ? monthTitle(Int(parts[0]) ?? 0, Int(parts[1]) ?? 0) : (monthKey == "其他" ? String(localized: "其他") : monthKey)

            for e in entries {
                let ext = e.url.pathExtension.lowercased()
                let isImage = imageExts.contains(ext)
                let isVideo = videoExts.contains(ext)
                guard isImage || isVideo, !pairedMovs.contains(e.url.path) else { continue }
                let base = e.url.deletingPathExtension().lastPathComponent.lowercased()
                let tag: LibItem.Tag? = base.contains("_adj") ? .adjusted
                    : base.contains("_copy") ? .copy
                    : base.contains("_edited") ? .edited : nil
                let path = e.url.standardizedFileURL.path
                let rel = path.hasPrefix(rootPath) ? String(path.dropFirst(rootPath.count)) : e.url.lastPathComponent
                let item = LibItem(id: rel, url: e.url, isVideo: isVideo, liveURL: isImage ? liveFor[base] : nil,
                                   tag: tag, date: e.date, size: e.size)
                groups[monthKey, default: MonthGroup(id: monthKey, title: title, items: [])].items.append(item)
            }
        }

        return groups.values
            .map { g in MonthGroup(id: g.id, title: g.title, items: g.items.sorted { $0.date == $1.date ? $0.id > $1.id : $0.date > $1.date }) }
            .sorted { $0.id > $1.id }
    }
}

// MARK: - Thumbnails

final class Thumbs: @unchecked Sendable {
    static let shared = Thumbs()
    private let cache = NSCache<NSString, UIImage>()

    init() { cache.countLimit = 600 }

    func image(for item: LibItem, maxPixel: CGFloat) async -> UIImage? {
        // Full path and size: another account, or a new file under an old name, is another picture.
        let key = "\(item.url.path)#\(item.size)#\(Int(maxPixel))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let img: UIImage?
        if item.isVideo {
            img = await Self.videoFrame(item.url, maxPixel: maxPixel)
        } else {
            img = await Task.detached(priority: .utility) { Self.decode(item.url, maxPixel: maxPixel) }.value
        }
        if let img { cache.setObject(img, forKey: key) }
        return img
    }

    /// Fast downsampled decode (never loads a 48 MP photo at full size).
    static func decode(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func videoFrame(_ url: URL, maxPixel: CGFloat) async -> UIImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        guard let cg = try? await gen.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)).image else { return nil }
        return UIImage(cgImage: cg)
    }

    static func duration(_ url: URL) async -> String? {
        guard let d = try? await AVURLAsset(url: url).load(.duration) else { return nil }
        let s = Int(d.seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// "2026年12月" in Chinese, "December 2026" in English — in the app's own language.
private func monthTitle(_ year: Int, _ month: Int) -> String {
    let lang = Bundle.main.preferredLocalizations.first ?? "en"
    let f = DateFormatter()
    f.locale = Locale(identifier: lang)
    f.setLocalizedDateFormatFromTemplate("yMMMM")
    guard let d = Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: 1)) else { return "\(year)-\(month)" }
    return f.string(from: d)
}
