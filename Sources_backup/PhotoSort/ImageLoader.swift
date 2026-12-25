import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Швидке декодування через ImageIO. Як і Photo Mechanic, для RAW і JPEG спершу
/// використовуємо вбудоване превʼю, тому мініатюри зʼявляються майже миттєво.
enum ImageLoader {
    static func cgImage(url: URL, maxPixel: Int, preferEmbedded: Bool = true) -> CGImage? {
        let srcOpts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(url as CFURL, srcOpts) else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(src)

        if preferEmbedded {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let img = CGImageSourceCreateThumbnailAtIndex(src, index, opts as CFDictionary),
               max(img.width, img.height) >= maxPixel / 2 {
                return img
            }
        }
        // Вбудоване превʼю відсутнє або занадто мале — декодуємо саме зображення
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let img = CGImageSourceCreateThumbnailAtIndex(src, index, opts as CFDictionary) {
            return img
        }
        return CGImageSourceCreateImageAtIndex(src, index, nil)
    }

    /// Повна роздільність (для перевірки різкості 100% та експорту)
    static func fullImage(url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(src)
        let props = CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [CFString: Any] ?? [:]
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        let maxSide = max(w, h)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide > 0 ? maxSide : 20000,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, index, opts as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(src, index, nil)
    }

    static func nsImage(_ cg: CGImage, scale: CGFloat = 1) -> NSImage {
        NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
    }

    static var previewMaxPixel: Int {
        let screen = NSScreen.main
        let scale = screen?.backingScaleFactor ?? 2
        let size = screen?.frame.size ?? CGSize(width: 1800, height: 1200)
        return min(4096, Int(max(size.width, size.height) * scale))
    }
}

// MARK: - Кеш мініатюр

final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()
    static let pixelSize = 480

    private let cache = NSCache<NSURL, NSImage>()
    private let queue: OperationQueue

    init() {
        cache.countLimit = 4000
        queue = OperationQueue()
        queue.name = "thumbnails"
        queue.maxConcurrentOperationCount = max(2, ProcessInfo.processInfo.activeProcessorCount - 1)
        queue.qualityOfService = .userInitiated
    }

    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    func thumbnail(for url: URL) async -> NSImage? {
        if let img = cached(url) { return img }
        return await withCheckedContinuation { (cont: CheckedContinuation<NSImage?, Never>) in
            queue.addOperation { [cache = self.cache] in
                if let img = cache.object(forKey: url as NSURL) {
                    cont.resume(returning: img)
                    return
                }
                var result: NSImage?
                autoreleasepool {
                    if let cg = ImageLoader.cgImage(url: url, maxPixel: ThumbnailCache.pixelSize) {
                        let img = ImageLoader.nsImage(cg)
                        cache.setObject(img, forKey: url as NSURL)
                        result = img
                    }
                }
                cont.resume(returning: result)
            }
        }
    }

    func remove(_ url: URL) { cache.removeObject(forKey: url as NSURL) }
}

// MARK: - Кеш великого перегляду

final class PreviewCache: @unchecked Sendable {
    static let shared = PreviewCache()

    private let cache = NSCache<NSURL, NSImage>()
    private let queue: OperationQueue

    init() {
        cache.countLimit = 12
        queue = OperationQueue()
        queue.name = "previews"
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
    }

    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    func image(for url: URL) async -> NSImage? {
        if let img = cached(url) { return img }
        let maxPixel = ImageLoader.previewMaxPixel
        return await withCheckedContinuation { (cont: CheckedContinuation<NSImage?, Never>) in
            queue.addOperation { [cache = self.cache] in
                if let img = cache.object(forKey: url as NSURL) {
                    cont.resume(returning: img)
                    return
                }
                var result: NSImage?
                autoreleasepool {
                    if let cg = ImageLoader.cgImage(url: url, maxPixel: maxPixel) {
                        let img = ImageLoader.nsImage(cg)
                        cache.setObject(img, forKey: url as NSURL)
                        result = img
                    }
                }
                cont.resume(returning: result)
            }
        }
    }

    func prefetch(_ urls: [URL]) {
        for url in urls where cached(url) == nil {
            Task.detached(priority: .utility) { _ = await self.image(for: url) }
        }
    }
}

// MARK: - EXIF

enum MetadataReader {
    private static let exifDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }()

    static func read(url: URL) -> PhotoMeta {
        var m = PhotoMeta()
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), nil) as? [CFString: Any]
        else { return m }

        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let aux = props[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]

        var w = props[kCGImagePropertyPixelWidth] as? Int
        var h = props[kCGImagePropertyPixelHeight] as? Int
        if let o = props[kCGImagePropertyOrientation] as? Int, (5...8).contains(o) {
            swap(&w, &h)
        }
        m.width = w
        m.height = h

        let dateString = (exif[kCGImagePropertyExifDateTimeOriginal] as? String)
            ?? (exif[kCGImagePropertyExifDateTimeDigitized] as? String)
            ?? (tiff[kCGImagePropertyTIFFDateTime] as? String)
        if let s = dateString {
            m.captureDate = exifDate.date(from: String(s.prefix(19)))
        }

        m.make = tiff[kCGImagePropertyTIFFMake] as? String
        m.model = tiff[kCGImagePropertyTIFFModel] as? String
        m.lens = (exif[kCGImagePropertyExifLensModel] as? String) ?? (aux[kCGImagePropertyExifAuxLensModel] as? String)
        m.iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first
        m.fNumber = exif[kCGImagePropertyExifFNumber] as? Double
        m.exposure = exif[kCGImagePropertyExifExposureTime] as? Double
        m.focalLength = exif[kCGImagePropertyExifFocalLength] as? Double
        m.exposureBias = exif[kCGImagePropertyExifExposureBiasValue] as? Double
        return m
    }
}
