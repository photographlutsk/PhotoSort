import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable {
    case jpeg, heic, png, tiff
    var id: String { rawValue }
    var title: String {
        switch self {
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .png: return "PNG"
        case .tiff: return "TIFF"
        }
    }
    var type: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .png: return .png
        case .tiff: return .tiff
        }
    }
    var ext: String {
        switch self {
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .png: return "png"
        case .tiff: return "tif"
        }
    }
    var lossy: Bool { self == .jpeg || self == .heic }
}

struct IngestSettings: Sendable {
    var source: URL
    var primary: URL
    var backup: URL?
    var folderTemplate: String      // напр. "{yyyy}-{MM}-{dd}"
    var nameTemplate: String        // напр. "{name}" або "{yyyy}{MM}{dd}_{seq}"
    var startSequence: Int
    var skipDuplicates: Bool
    var onlyTypes: IngestTypes
    var creator: String
    var copyright: String
}

enum IngestTypes: String, CaseIterable, Identifiable, Sendable {
    case all, rawOnly, nonRawOnly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Усі фото"
        case .rawOnly: return "Тільки RAW"
        case .nonRawOnly: return "Тільки JPEG/HEIC тощо"
        }
    }
}

struct IngestResult: Sendable {
    var copied = 0
    var skipped = 0
    var failed = 0
    var firstFolder: URL?
}

enum FileOps {
    // MARK: Унікальне ім'я

    static func uniqueURL(in dir: URL, fileName: String) -> URL {
        let fm = FileManager.default
        var url = dir.appendingPathComponent(fileName)
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var n = 1
        repeat {
            let name = ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)"
            url = dir.appendingPathComponent(name)
            n += 1
        } while fm.fileExists(atPath: url.path)
        return url
    }

    // MARK: Копіювання / переміщення

    static func transfer(_ urls: [URL], to dest: URL, move: Bool) -> (Int, Int) {
        let fm = FileManager.default
        var ok = 0, failed = 0
        var handledSidecars = Set<String>()
        for src in urls {
            let target = uniqueURL(in: dest, fileName: src.lastPathComponent)
            do {
                if move { try fm.moveItem(at: src, to: target) } else { try fm.copyItem(at: src, to: target) }
                ok += 1
                // XMP разом з фото
                let side = XMPStore.sidecarURL(for: src)
                if fm.fileExists(atPath: side.path), !handledSidecars.contains(side.path) {
                    handledSidecars.insert(side.path)
                    let sideTarget = XMPStore.sidecarURL(for: target)
                    if !fm.fileExists(atPath: sideTarget.path) {
                        // Якщо в списку ще є файл з тим самим іменем (RAW+JPEG) — копіюємо, а не переміщуємо
                        let sharedBase = urls.contains { $0 != src && $0.deletingPathExtension() == src.deletingPathExtension() }
                        if move && !sharedBase { try? fm.moveItem(at: side, to: sideTarget) }
                        else { try? fm.copyItem(at: side, to: sideTarget) }
                    }
                }
            } catch {
                failed += 1
            }
        }
        return (ok, failed)
    }

    // MARK: Експорт

    static func export(_ jobs: [(URL, PhotoAnnotations)], to dest: URL, maxPixel: Int?, quality: Double,
                       format: ExportFormat, progress: @escaping (Int) -> Void) -> Int {
        var ok = 0
        for (i, job) in jobs.enumerated() {
            autoreleasepool {
                if exportOne(job.0, ann: job.1, to: dest, maxPixel: maxPixel, quality: quality, format: format) {
                    ok += 1
                }
            }
            progress(i + 1)
        }
        return ok
    }

    private static func exportOne(_ url: URL, ann: PhotoAnnotations, to dest: URL, maxPixel: Int?,
                                  quality: Double, format: ExportFormat) -> Bool {
        let image: CGImage?
        if let maxPixel {
            image = ImageLoader.cgImage(url: url, maxPixel: maxPixel, preferEmbedded: false)
        } else {
            image = ImageLoader.fullImage(url: url)
        }
        guard let cg = image else { return false }

        let name = url.deletingPathExtension().lastPathComponent + "." + format.ext
        let target = uniqueURL(in: dest, fileName: name)
        guard let destRef = CGImageDestinationCreateWithURL(target as CFURL, format.type.identifier as CFString, 1, nil) else {
            return false
        }

        var props: [CFString: Any] = [:]
        if format.lossy { props[kCGImageDestinationLossyCompressionQuality] = quality }

        // Переносимо EXIF / GPS / IPTC з оригіналу (орієнтацію вже застосовано)
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let p = CGImageSourceCopyPropertiesAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), nil) as? [CFString: Any] {
            for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary] {
                if let v = p[key] { props[key] = v }
            }
            if var tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                props[kCGImagePropertyTIFFDictionary] = tiff
            }
            if let iptc = p[kCGImagePropertyIPTCDictionary] { props[kCGImagePropertyIPTCDictionary] = iptc }
        }
        props[kCGImagePropertyOrientation] = 1

        // Додаємо підпис, ключові слова, автора, копірайт, рейтинг
        var iptc = props[kCGImagePropertyIPTCDictionary] as? [CFString: Any] ?? [:]
        if !ann.caption.isEmpty { iptc[kCGImagePropertyIPTCCaptionAbstract] = ann.caption }
        if !ann.keywords.isEmpty { iptc[kCGImagePropertyIPTCKeywords] = ann.keywords }
        if !ann.creator.isEmpty { iptc[kCGImagePropertyIPTCByline] = [ann.creator] }
        if !ann.copyright.isEmpty { iptc[kCGImagePropertyIPTCCopyrightNotice] = ann.copyright }
        if ann.rating > 0 { iptc[kCGImagePropertyIPTCStarRating] = ann.rating }
        if !iptc.isEmpty { props[kCGImagePropertyIPTCDictionary] = iptc }

        CGImageDestinationAddImage(destRef, cg, props as CFDictionary)
        return CGImageDestinationFinalize(destRef)
    }

    // MARK: Імпорт з карти пам'яті

    static func render(_ template: String, date: Date, name: String, seq: Int) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func p2(_ v: Int?) -> String { String(format: "%02d", v ?? 0) }
        var s = template
        let map: [String: String] = [
            "{yyyy}": String(format: "%04d", c.year ?? 0),
            "{yy}": p2((c.year ?? 0) % 100),
            "{MM}": p2(c.month), "{dd}": p2(c.day),
            "{HH}": p2(c.hour), "{mm}": p2(c.minute), "{ss}": p2(c.second),
            "{name}": name,
            "{seq}": String(format: "%04d", seq)
        ]
        for (k, v) in map { s = s.replacingOccurrences(of: k, with: v) }
        // Прибираємо символи, недопустимі в іменах файлів
        s = s.replacingOccurrences(of: ":", with: "-")
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func ingest(_ s: IngestSettings, progress: @escaping (Int, Int) -> Void) -> IngestResult {
        let fm = FileManager.default
        var result = IngestResult()

        var files = Library.scan(folder: s.source, recursive: true)
        switch s.onlyTypes {
        case .rawOnly: files = files.filter { SupportedFormats.isRaw($0.url) }
        case .nonRawOnly: files = files.filter { !SupportedFormats.isRaw($0.url) }
        case .all: break
        }
        let dated: [(FileEntry, Date)] = files.map { ($0, MetadataReader.read(url: $0.url).captureDate ?? $0.modDate) }
            .sorted { $0.1 == $1.1 ? $0.0.url.lastPathComponent < $1.0.url.lastPathComponent : $0.1 < $1.1 }

        var seq = s.startSequence
        var seqForBase: [String: Int] = [:]   // RAW+JPEG з одним іменем отримують один номер
        let destinations = [s.primary] + (s.backup.map { [$0] } ?? [])

        for (i, pair) in dated.enumerated() {
            let entry = pair.0
            let date = pair.1
            let src = entry.url
            let baseKey = src.deletingPathExtension().path
            let mySeq: Int
            if let existing = seqForBase[baseKey] { mySeq = existing } else {
                mySeq = seq
                seqForBase[baseKey] = seq
                seq += 1
            }
            let originalBase = src.deletingPathExtension().lastPathComponent
            let folderName = render(s.folderTemplate, date: date, name: originalBase, seq: mySeq)
            var newBase = render(s.nameTemplate, date: date, name: originalBase, seq: mySeq)
            if newBase.isEmpty { newBase = originalBase }
            let fileName = newBase + "." + src.pathExtension

            var anyOK = false
            var anyFail = false
            for (di, root) in destinations.enumerated() {
                let dir = folderName.isEmpty ? root : root.appendingPathComponent(folderName, isDirectory: true)
                do {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    if di == 0, result.firstFolder == nil { result.firstFolder = dir }
                    let plain = dir.appendingPathComponent(fileName)
                    if s.skipDuplicates, fm.fileExists(atPath: plain.path),
                       let attrs = try? fm.attributesOfItem(atPath: plain.path),
                       (attrs[.size] as? NSNumber)?.int64Value == entry.size {
                        if di == 0 { result.skipped += 1 }
                        continue
                    }
                    let target = uniqueURL(in: dir, fileName: fileName)
                    try fm.copyItem(at: src, to: target)
                    anyOK = true

                    let side = XMPStore.sidecarURL(for: src)
                    let sideTarget = XMPStore.sidecarURL(for: target)
                    if fm.fileExists(atPath: side.path), !fm.fileExists(atPath: sideTarget.path) {
                        try? fm.copyItem(at: side, to: sideTarget)
                    }
                    if !s.creator.isEmpty || !s.copyright.isEmpty {
                        var a = XMPStore.read(for: target)
                        if !s.creator.isEmpty { a.creator = s.creator }
                        if !s.copyright.isEmpty { a.copyright = s.copyright }
                        try? XMPStore.write(a, for: target)
                    }
                } catch {
                    anyFail = true
                }
            }
            if anyOK { result.copied += 1 }
            if anyFail { result.failed += 1 }
            progress(i + 1, dated.count)
        }
        return result
    }
}
