import AppKit
import AVFoundation
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

enum ImageLoader {
    private static var _previewMaxPixel: Int = 3072
    private static let pixelLock = NSLock()
    static func updateScreenScale() {
        let s = NSScreen.main; let scale = s?.backingScaleFactor ?? 2
        let size = s?.frame.size ?? CGSize(width: 1800, height: 1200)
        let val = min(4096, max(1600, Int(max(size.width, size.height) * scale)))
        pixelLock.lock(); _previewMaxPixel = val; pixelLock.unlock()
    }
    static var previewMaxPixel: Int { pixelLock.lock(); defer { pixelLock.unlock() }; return _previewMaxPixel }

    static func cgImage(url: URL, maxPixel: Int, preferEmbedded: Bool = true) -> CGImage? {
        if SupportedFormats.isVideo(url) {
            return videoThumbnail(url: url, maxPixel: maxPixel)
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let idx = CGImageSourceGetPrimaryImageIndex(src)
        if preferEmbedded {
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true]
            if let img = CGImageSourceCreateThumbnailAtIndex(src, idx, opts as CFDictionary), max(img.width, img.height) >= maxPixel / 2 { return img }
        }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(src, idx, opts as CFDictionary) ?? CGImageSourceCreateImageAtIndex(src, idx, nil)
    }

    static func videoThumbnail(url: URL, maxPixel: Int) -> CGImage? {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        let dur = CMTimeGetSeconds(asset.duration)
        let seekSec: Double = (dur.isFinite && dur > 1.0) ? min(1.5, dur * 0.12) : 0.0
        let seekTime = CMTime(seconds: seekSec, preferredTimescale: 600)
        if let cg = try? gen.copyCGImage(at: seekTime, actualTime: nil) {
            return cg
        }
        if seekSec > 0, let cg = try? gen.copyCGImage(at: .zero, actualTime: nil) {
            return cg
        }
        // Fallback через QuickLook для форматів на кшталт MKV / AVI / WebM
        return quickLookThumbnail(url: url, maxPixel: maxPixel)
    }

    private static func quickLookThumbnail(url: URL, maxPixel: Int) -> CGImage? {
        let req = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: maxPixel, height: maxPixel),
            scale: 1.0,
            representationTypes: .thumbnail
        )
        let sem = DispatchSemaphore(value: 0)
        var out: CGImage?
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, _ in
            out = rep?.cgImage
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 2.5)
        return out
    }

    static func fullImage(url: URL) -> CGImage? {
        if SupportedFormats.isVideo(url) { return videoThumbnail(url: url, maxPixel: 1920) }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let idx = CGImageSourceGetPrimaryImageIndex(src)
        let props = CGImageSourceCopyPropertiesAtIndex(src, idx, nil) as? [CFString: Any] ?? [:]
        let maxSide = max(props[kCGImagePropertyPixelWidth] as? Int ?? 0, props[kCGImagePropertyPixelHeight] as? Int ?? 0)
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxSide > 0 ? maxSide : 20000, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(src, idx, opts as CFDictionary) ?? CGImageSourceCreateImageAtIndex(src, idx, nil)
    }

    static func nsImage(_ cg: CGImage, scale: CGFloat = 1) -> NSImage {
        NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
    }

    static func rotatedImage(_ img: NSImage, degrees: Int) -> NSImage {
        AutoOrient.rotate(img, clockwiseDegrees: degrees)
    }
}

final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache(); static let pixelSize = 480
    private let cache = NSCache<NSURL, NSImage>(); private let queue = OperationQueue()
    init() {
        cache.countLimit = 600; cache.totalCostLimit = 180 * 1024 * 1024
        queue.name = "thumbnails"; queue.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount - 1); queue.qualityOfService = .userInitiated
    }
    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }
    func thumbnail(for url: URL) async -> NSImage? {
        if let img = cached(url) { return img }
        return await withCheckedContinuation { cont in
            queue.addOperation { [cache = self.cache] in
                if let img = cache.object(forKey: url as NSURL) { cont.resume(returning: img); return }
                var result: NSImage?
                autoreleasepool {
                    if let cg = ImageLoader.cgImage(url: url, maxPixel: ThumbnailCache.pixelSize) {
                        let img = ImageLoader.nsImage(cg); cache.setObject(img, forKey: url as NSURL, cost: cg.bytesPerRow * cg.height); result = img
                    }
                }
                cont.resume(returning: result)
            }
        }
    }
    func remove(_ url: URL) { cache.removeObject(forKey: url as NSURL) }
    func clear() { queue.cancelAllOperations(); cache.removeAllObjects() }
}

final class PreviewCache: @unchecked Sendable {
    static let shared = PreviewCache()
    private let cache = NSCache<NSURL, NSImage>(); private let queue = OperationQueue()
    init() {
        cache.countLimit = 4; cache.totalCostLimit = 120 * 1024 * 1024
        queue.name = "previews"; queue.maxConcurrentOperationCount = 3; queue.qualityOfService = .userInitiated
    }
    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }
    func image(for url: URL) async -> NSImage? {
        if let img = cached(url) { return img }
        let maxPixel = ImageLoader.previewMaxPixel
        return await withCheckedContinuation { cont in
            queue.addOperation { [cache = self.cache] in
                if let img = cache.object(forKey: url as NSURL) { cont.resume(returning: img); return }
                var result: NSImage?
                autoreleasepool {
                    if let cg = ImageLoader.cgImage(url: url, maxPixel: maxPixel) {
                        let img = ImageLoader.nsImage(cg); cache.setObject(img, forKey: url as NSURL, cost: cg.bytesPerRow * cg.height); result = img
                    }
                }
                cont.resume(returning: result)
            }
        }
    }
    func prefetch(_ urls: [URL]) {
        for u in urls where !SupportedFormats.isVideo(u) && cached(u) == nil {
            Task.detached(priority: .utility) { _ = await self.image(for: u) }
        }
    }
    func remove(_ url: URL) { cache.removeObject(forKey: url as NSURL) }
    func clear() { queue.cancelAllOperations(); cache.removeAllObjects() }
}

enum MetadataReader {
    private static let exifLock = NSLock()
    private static let exifDate: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy:MM:dd HH:mm:ss"; return f
    }()
    private static func parseDate(_ s: String) -> Date? {
        let key = String(s.prefix(19)); exifLock.lock(); defer { exifLock.unlock() }; return exifDate.date(from: key)
    }

    static func read(url: URL) -> PhotoMeta {
        if SupportedFormats.isVideo(url) {
            return readVideo(url: url)
        }
        var m = PhotoMeta()
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), nil) as? [CFString: Any] else { return m }
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let aux = props[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        var w = props[kCGImagePropertyPixelWidth] as? Int; var h = props[kCGImagePropertyPixelHeight] as? Int
        if let o = props[kCGImagePropertyOrientation] as? Int, (5...8).contains(o) { swap(&w, &h) }
        m.width = w; m.height = h
        if let s = (exif[kCGImagePropertyExifDateTimeOriginal] as? String) ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String) ?? (tiff[kCGImagePropertyTIFFDateTime] as? String) { m.captureDate = parseDate(s) }
        m.make = tiff[kCGImagePropertyTIFFMake] as? String; m.model = tiff[kCGImagePropertyTIFFModel] as? String
        m.lens = (exif[kCGImagePropertyExifLensModel] as? String) ?? (aux[kCGImagePropertyExifAuxLensModel] as? String)
        if let arr = exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber], let first = arr.first { m.iso = first.intValue }
        else if let v = exif[kCGImagePropertyExifISOSpeed] as? NSNumber { m.iso = v.intValue }
        m.fNumber = exif[kCGImagePropertyExifFNumber] as? Double
        m.exposure = exif[kCGImagePropertyExifExposureTime] as? Double
        m.focalLength = exif[kCGImagePropertyExifFocalLength] as? Double
        m.exposureBias = exif[kCGImagePropertyExifExposureBiasValue] as? Double
        return m
    }

    private static func readVideo(url: URL) -> PhotoMeta {
        var m = PhotoMeta()
        let asset = AVURLAsset(url: url)
        let dur = CMTimeGetSeconds(asset.duration)
        if dur.isFinite && dur > 0 { m.duration = dur }
        if let created = asset.creationDate?.dateValue { m.captureDate = created }
        if let track = asset.tracks(withMediaType: .video).first {
            let transformed = track.naturalSize.applying(track.preferredTransform)
            let w = Int(abs(transformed.width).rounded())
            let h = Int(abs(transformed.height).rounded())
            if w > 0 && h > 0 { m.width = w; m.height = h }
            if track.nominalFrameRate > 0 { m.frameRate = Double(track.nominalFrameRate) }
            if let desc = track.formatDescriptions.first {
                let cmDesc = desc as! CMFormatDescription
                let fourCC = CMFormatDescriptionGetMediaSubType(cmDesc)
                m.videoCodec = fourCCString(fourCC)
            }
        }
        return m
    }

    private static func fourCCString(_ code: FourCharCode) -> String {
        switch code {
        case kCMVideoCodecType_H264: return "H.264"
        case kCMVideoCodecType_HEVC: return "HEVC (H.265)"
        case kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes422HQ, kCMVideoCodecType_AppleProRes422LT, kCMVideoCodecType_AppleProRes422Proxy: return "Apple ProRes 422"
        case kCMVideoCodecType_AppleProRes4444: return "Apple ProRes 4444"
        default:
            let bytes: [UInt8] = [
                UInt8((code >> 24) & 0xFF),
                UInt8((code >> 16) & 0xFF),
                UInt8((code >> 8) & 0xFF),
                UInt8(code & 0xFF)
            ]
            return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
        }
    }
}
