import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

/// Everything the album does to files. Nothing here ever deletes or overwrites
/// a file on the SSD: every edit or duplicate is a NEW file next to the original.
enum FileActions {

    // MARK: Duplicate

    /// IMG_1.HEIC (+ IMG_1.MOV) → IMG_1_copy.HEIC (+ IMG_1_copy.MOV), same folder.
    static func duplicate(_ item: LibItem) async throws {
        try await Task.detached(priority: .userInitiated) {
            let dir = item.url.deletingLastPathComponent()
            let base = item.url.deletingPathExtension().lastPathComponent
            let ext = item.url.pathExtension
            let liveExt = item.liveURL?.pathExtension
            var newBase = base + "_copy"
            var n = 2
            func taken(_ b: String) -> Bool {
                FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(b).\(ext)").path)
                    || (liveExt.map { FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(b).\($0)").path) } ?? false)
            }
            while taken(newBase) { newBase = "\(base)_copy\(n)"; n += 1 }
            let target = dir.appendingPathComponent("\(newBase).\(ext)")
            try FileManager.default.copyItem(at: item.url, to: target)
            keepDate(of: item.url, on: target)
            if let live = item.liveURL, let liveExt {
                let liveTarget = dir.appendingPathComponent("\(newBase).\(liveExt)")
                try FileManager.default.copyItem(at: live, to: liveTarget)
                keepDate(of: live, on: liveTarget)
            }
        }.value
    }

    static func keepDate(of source: URL, on target: URL) {
        if let d = (try? source.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
            try? FileManager.default.setAttributes([.modificationDate: d], ofItemAtPath: target.path)
        }
    }

    // MARK: Restore to the phone's Photos

    /// Puts photos/videos back into the Photos app, keeping the original file
    /// name and date — so the next backup recognises them and does not copy
    /// them to the SSD a second time.
    static func restore(_ items: [LibItem], progress: @escaping @MainActor (Int) -> Void) async throws -> Int {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw SimpleError("没有照片权限：设置 → CopyCat SSD → 照片 → 完全访问")
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        var done = 0
        for item in items {
            try Task.checkCancellation()
            // Photos reads the file itself, so hand it a private copy, not the SSD path.
            let (main, live, date) = try await Task.detached(priority: .userInitiated) { () -> (URL, URL?, Date?) in
                let main = tmp.appendingPathComponent(UUID().uuidString + "." + item.url.pathExtension)
                try FileManager.default.copyItem(at: item.url, to: main)
                var live: URL?
                if let l = item.liveURL {
                    let t = tmp.appendingPathComponent(UUID().uuidString + "." + l.pathExtension)
                    try FileManager.default.copyItem(at: l, to: t)
                    live = t
                }
                return (main, live, nil)
            }.value
            let embedded = item.isVideo ? await videoHasDate(main) : imageHasDate(main)
            let creation = embedded ? date : item.date

            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                let o = PHAssetResourceCreationOptions()
                o.originalFilename = item.name
                o.shouldMoveFile = true
                req.addResource(with: item.isVideo ? .video : .photo, fileURL: main, options: o)
                if let live, let liveName = item.liveURL?.lastPathComponent {
                    let lo = PHAssetResourceCreationOptions()
                    lo.originalFilename = liveName
                    lo.shouldMoveFile = true
                    req.addResource(with: .pairedVideo, fileURL: live, options: lo)
                }
                if let creation { req.creationDate = creation }
            }
            done += 1
            await progress(done)
        }
        return done
    }

    /// Photos takes the date from EXIF when it is there; only files without one
    /// (screenshots, some PNGs) get the file's date.
    static func imageHasDate(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return false }
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        return exif?[kCGImagePropertyExifDateTimeOriginal] != nil
    }

    static func videoHasDate(_ url: URL) async -> Bool {
        (try? await AVURLAsset(url: url).load(.creationDate)) != nil
    }

    // MARK: Share

    /// Copies to the app's temp folder first, so the receiving app gets a normal
    /// file and the SSD can be unplugged afterwards.
    static func shareCopies(_ items: [LibItem]) async throws -> [URL] {
        try await Task.detached(priority: .userInitiated) {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("share", isDirectory: true)
            try? FileManager.default.removeItem(at: tmp)
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            var out: [URL] = []
            for item in items {
                var target = tmp.appendingPathComponent(item.name)
                var n = 2
                while FileManager.default.fileExists(atPath: target.path) {
                    target = tmp.appendingPathComponent("\(item.url.deletingPathExtension().lastPathComponent)_\(n).\(item.url.pathExtension)")
                    n += 1
                }
                try FileManager.default.copyItem(at: item.url, to: target)
                out.append(target)
            }
            return out
        }.value
    }
}

// MARK: - Colour

struct Adjustments: Equatable {
    var brightness = 0.0   // -1...1
    var contrast = 0.0
    var saturation = 0.0
    var warmth = 0.0

    var isIdentity: Bool { self == Adjustments() }

    static let presets: [(String, Adjustments)] = [
        (String(localized: "原图"), Adjustments()),
        (String(localized: "鲜艳"), Adjustments(brightness: 0.05, contrast: 0.25, saturation: 0.45, warmth: 0)),
        (String(localized: "暖"), Adjustments(brightness: 0.05, contrast: 0.1, saturation: 0.1, warmth: 0.6)),
        (String(localized: "冷"), Adjustments(brightness: 0, contrast: 0.1, saturation: 0, warmth: -0.6)),
        (String(localized: "黑白"), Adjustments(brightness: 0, contrast: 0.25, saturation: -1, warmth: 0)),
    ]

    func apply(to input: CIImage) -> CIImage {
        var out = input
        let cc = CIFilter.colorControls()
        cc.inputImage = out
        cc.brightness = Float(brightness * 0.25)
        cc.contrast = Float(1 + contrast * 0.35)
        cc.saturation = Float(1 + saturation)
        out = cc.outputImage ?? out
        if warmth != 0 {
            let m = CIFilter.colorMatrix()
            m.inputImage = out
            let w = CGFloat(warmth) * 0.12
            m.rVector = CIVector(x: 1 + w, y: 0, z: 0, w: 0)
            m.gVector = CIVector(x: 0, y: 1 + w * 0.3, z: 0, w: 0)
            m.bVector = CIVector(x: 0, y: 0, z: 1 - w, w: 0)
            out = m.outputImage ?? out
        }
        return out.cropped(to: input.extent)
    }
}

enum ColorEditor {
    static let context = CIContext(options: [.cacheIntermediates: false])

    /// Full-resolution render of the adjusted photo, saved as a NEW .HEIC next to
    /// the original (IMG_1_adj.HEIC). EXIF (date, place, camera) is kept.
    static func saveAdjusted(_ item: LibItem, _ adj: Adjustments) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            guard let src = CGImageSourceCreateWithURL(item.url as CFURL, nil),
                  let input = CIImage(contentsOf: item.url, options: [.applyOrientationProperty: true]) else {
                throw SimpleError("读不了这张照片")
            }
            var meta = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]) ?? [:]
            meta[kCGImagePropertyOrientation] = 1
            if var tiff = meta[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                meta[kCGImagePropertyTIFFDictionary] = tiff
            }
            meta.removeValue(forKey: kCGImagePropertyPixelWidth)
            meta.removeValue(forKey: kCGImagePropertyPixelHeight)
            meta[kCGImageDestinationLossyCompressionQuality] = 0.92

            let output = adj.apply(to: input)
            let space = CGColorSpace(name: CGColorSpace.displayP3)!
            guard let cg = context.createCGImage(output, from: output.extent, format: .RGBA8, colorSpace: space) else {
                throw SimpleError("调色失败")
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".HEIC")
            guard let dest = CGImageDestinationCreateWithURL(tmp as CFURL, UTType.heic.identifier as CFString, 1, nil) else {
                throw SimpleError("没法写 HEIC")
            }
            CGImageDestinationAddImage(dest, cg, meta as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw SimpleError("没法写 HEIC") }
            defer { try? FileManager.default.removeItem(at: tmp) }

            let dir = item.url.deletingLastPathComponent()
            let base = item.url.deletingPathExtension().lastPathComponent
            var target = dir.appendingPathComponent("\(base)_adj.HEIC")
            var n = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = dir.appendingPathComponent("\(base)_adj\(n).HEIC")
                n += 1
            }
            try FileManager.default.copyItem(at: tmp, to: target)
            FileActions.keepDate(of: item.url, on: target)
            return target.lastPathComponent
        }.value
    }
}
