import Foundation
import Darwin
import ImageIO
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Identifiable {
    case jpeg, heic, png, tiff, bmp, gif
    var id: String { rawValue }
    var title: String {
        switch self {
        case .jpeg: return "JPEG (.jpg)"
        case .heic: return "HEIC (.heic)"
        case .png: return "PNG (.png)"
        case .tiff: return "TIFF (.tif)"
        case .bmp: return "BMP (.bmp)"
        case .gif: return "GIF (.gif)"
        }
    }
    var type: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .png: return .png
        case .tiff: return .tiff
        case .bmp: return .bmp
        case .gif: return .gif
        }
    }
    var ext: String {
        switch self {
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .png: return "png"
        case .tiff: return "tif"
        case .bmp: return "bmp"
        case .gif: return "gif"
        }
    }
    var lossy: Bool { self == .jpeg || self == .heic }
}

struct IngestSettings: Sendable {
    var source: URL; var primary: URL; var backup: URL?
    var folderTemplate: String; var nameTemplate: String
    var startSequence: Int; var skipDuplicates: Bool; var onlyTypes: IngestTypes
    var creator: String; var copyright: String
}

enum IngestTypes: String, CaseIterable, Identifiable, Sendable {
    case all, rawOnly, nonRawOnly
    var id: String { rawValue }
    var title: String {
        switch self { case .all: return "Усі фото й відео"; case .rawOnly: return "Тільки RAW"; case .nonRawOnly: return "Тільки JPEG/HEIC/Відео" }
    }
}

struct IngestResult: Sendable { var copied = 0; var skipped = 0; var failed = 0; var backupFailed = 0; var firstFolder: URL? }
struct TransferResult: Sendable { var succeeded = 0; var skipped = 0; var failed = 0; var lastError: String? }

struct TransferPlanItem: Sendable {
    let src: URL
    let target: URL
    let replaceExisting: Bool
}

enum FileOps {
    static func uniqueURL(in dir: URL, fileName: String) -> URL {
        let fm = FileManager.default
        var url = dir.appendingPathComponent(fileName)
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var n = 1
        repeat {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)")
            n += 1
        } while fm.fileExists(atPath: url.path)
        return url
    }

    private static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let ka = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let kb = try? b.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        if let ka, let kb { return ka.isEqual(kb) }
        return false
    }

    private static func fastCopyOrMove(src: URL, target: URL, move: Bool, replaceExisting: Bool, onSameVolume: Bool) throws {
        let fm = FileManager.default
        if replaceExisting && fm.fileExists(atPath: target.path) {
            if move && onSameVolume {
                // Атомарний POSIX rename на одному томі (миттєво, замінює ціль)
                if Darwin.rename(src.path, target.path) == 0 { return }
            }
            try fm.removeItem(at: target)
        }
        if move {
            if onSameVolume {
                if Darwin.rename(src.path, target.path) == 0 { return }
            }
            // Між різними дисками: швидкий copyfile + видалення оригіналу
            if copyfile(src.path, target.path, nil, copyfile_flags_t(COPYFILE_ALL)) == 0 {
                try? fm.removeItem(at: src)
                return
            }
            try fm.moveItem(at: src, to: target)
        } else {
            if onSameVolume {
                // На APFS clonefile копіює будь-який RAW/відео миттєво (copy-on-write)
                if clonefile(src.path, target.path, 0) == 0 { return }
            }
            if copyfile(src.path, target.path, nil, copyfile_flags_t(COPYFILE_ALL)) == 0 { return }
            try fm.copyItem(at: src, to: target)
        }
    }

    static func transfer(_ urls: [URL], to dest: URL, move: Bool, progress: ((Int, Int) -> Void)? = nil) -> TransferResult {
        let destStd = dest.standardizedFileURL
        var plan: [TransferPlanItem] = []
        var skipped = 0
        for src in urls {
            let srcStd = src.standardizedFileURL
            if move && srcStd.deletingLastPathComponent() == destStd { skipped += 1; continue }
            let target = uniqueURL(in: dest, fileName: src.lastPathComponent)
            plan.append(TransferPlanItem(src: srcStd, target: target, replaceExisting: false))
        }
        var res = transferPlan(plan, to: dest, move: move, progress: progress)
        res.skipped += skipped
        return res
    }

    static func transferPlan(_ plan: [TransferPlanItem], to dest: URL, move: Bool, progress: ((Int, Int) -> Void)? = nil) -> TransferResult {
        let fm = FileManager.default
        var res = TransferResult()
        guard !plan.isEmpty else { return res }
        do { try fm.createDirectory(at: dest, withIntermediateDirectories: true) }
        catch { res.failed = plan.count; res.lastError = error.localizedDescription; return res }

        let total = plan.count
        let firstSameVol = plan.first.map { sameVolume($0.src.deletingLastPathComponent(), dest) } ?? false
        let movingSet = Set(plan.map { $0.src.standardizedFileURL.path })

        // Попередньо кешуємо сусідні файли для XMP sidecar один раз на папку (не на кожен файл!)
        var dirBaseCounts: [String: [String: Int]] = [:]
        if move {
            let uniqueDirs = Set(plan.map { $0.src.deletingLastPathComponent().standardizedFileURL })
            for d in uniqueDirs {
                if let files = try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    var counts: [String: Int] = [:]
                    for f in files where f.pathExtension.lowercased() != "xmp" {
                        if !movingSet.contains(f.standardizedFileURL.path) {
                            let base = f.deletingPathExtension().lastPathComponent
                            counts[base, default: 0] += 1
                        }
                    }
                    dirBaseCounts[d.path] = counts
                }
            }
        }

        let lock = NSLock()
        var succeeded = 0
        var failed = 0
        var done = 0
        var lastError: String? = nil

        // На одному томі rename/clonefile миттєві — достатньо 1 потоку; між дисками — 4 паралельних потоки
        let workers = (move && firstSameVol) ? 1 : min(4, max(1, total))
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = workers
        queue.qualityOfService = .userInitiated

        for item in plan {
            queue.addOperation {
                let srcStd = item.src.standardizedFileURL
                let onSameVol = sameVolume(srcStd.deletingLastPathComponent(), dest)
                var ok = false
                var errMsg: String? = nil
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: srcStd.path, isDirectory: &isDir), !isDir.boolValue {
                    do {
                        try fastCopyOrMove(src: srcStd, target: item.target, move: move, replaceExisting: item.replaceExisting, onSameVolume: onSameVol)
                        ok = true
                        let side = XMPStore.sidecarURL(for: srcStd)
                        if FileManager.default.fileExists(atPath: side.path) {
                            let sideTarget = XMPStore.sidecarURL(for: item.target)
                            if item.replaceExisting && FileManager.default.fileExists(atPath: sideTarget.path) {
                                try? FileManager.default.removeItem(at: sideTarget)
                            }
                            if !FileManager.default.fileExists(atPath: sideTarget.path) {
                                if move {
                                    let base = srcStd.deletingPathExtension().lastPathComponent
                                    let remainCount = dirBaseCounts[srcStd.deletingLastPathComponent().path]?[base] ?? 0
                                    if remainCount > 0 {
                                        try? fastCopyOrMove(src: side, target: sideTarget, move: false, replaceExisting: false, onSameVolume: onSameVol)
                                    } else {
                                        try? fastCopyOrMove(src: side, target: sideTarget, move: true, replaceExisting: false, onSameVolume: onSameVol)
                                    }
                                } else {
                                    try? fastCopyOrMove(src: side, target: sideTarget, move: false, replaceExisting: false, onSameVolume: onSameVol)
                                }
                            }
                        }
                    } catch {
                        errMsg = error.localizedDescription
                    }
                } else {
                    errMsg = "Не знайдено або папка: \(srcStd.lastPathComponent)"
                }

                lock.lock()
                if ok { succeeded += 1 } else { failed += 1; if let errMsg { lastError = errMsg } }
                done += 1
                let curDone = done
                lock.unlock()
                progress?(curDone, total)
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        res.succeeded = succeeded
        res.failed = failed
        res.lastError = lastError
        return res
    }

    static func export(_ jobs: [(URL, PhotoAnnotations)], to dest: URL, maxPixel: Int?, quality: Double, format: ExportFormat, progress: @escaping (Int) -> Void) -> Int {
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        guard !jobs.isEmpty else { return 0 }
        let lock = NSLock()
        var ok = 0
        var done = 0
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = min(6, max(2, ProcessInfo.processInfo.activeProcessorCount))
        queue.qualityOfService = .userInitiated
        for job in jobs {
            queue.addOperation {
                var success = false
                autoreleasepool {
                    success = exportOne(job.0, ann: job.1, to: dest, maxPixel: maxPixel, quality: quality, format: format)
                }
                lock.lock()
                if success { ok += 1 }
                done += 1
                let cur = done
                lock.unlock()
                progress(cur)
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        return ok
    }

    private static func exportOne(_ url: URL, ann: PhotoAnnotations, to dest: URL, maxPixel: Int?, quality: Double, format: ExportFormat) -> Bool {
        guard !SupportedFormats.isVideo(url) else { return false }
        guard let rawCG = maxPixel.flatMap({ ImageLoader.cgImage(url: url, maxPixel: $0, preferEmbedded: false) }) ?? ImageLoader.fullImage(url: url) else { return false }
        let cg = ann.rotation != 0 ? AutoOrient.rotate(rawCG, clockwiseDegrees: ann.rotation) : rawCG
        let target = uniqueURL(in: dest, fileName: url.deletingPathExtension().lastPathComponent + "." + format.ext)
        guard let destRef = CGImageDestinationCreateWithURL(target as CFURL, format.type.identifier as CFString, 1, nil) else { return false }
        var props: [CFString: Any] = [:]
        if format.lossy { props[kCGImageDestinationLossyCompressionQuality] = quality }
        if let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let p = CGImageSourceCopyPropertiesAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), nil) as? [CFString: Any] {
            for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] {
                if let v = p[key] { props[key] = v }
            }
            if let t = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                var safe: [CFString: Any] = [:]
                for k in [kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel, kCGImagePropertyTIFFSoftware, kCGImagePropertyTIFFDateTime, kCGImagePropertyTIFFArtist, kCGImagePropertyTIFFCopyright] {
                    if let v = t[k] { safe[k] = v }
                }
                safe[kCGImagePropertyTIFFOrientation] = 1
                props[kCGImagePropertyTIFFDictionary] = safe
            }
        }
        props[kCGImagePropertyOrientation] = 1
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

    static func render(_ template: String, date: Date, name: String, seq: Int, allowSlashes: Bool = true) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func p2(_ v: Int?) -> String { String(format: "%02d", v ?? 0) }
        var s = template
        for (k, v) in ["{yyyy}": String(format: "%04d", c.year ?? 0), "{yy}": p2((c.year ?? 0) % 100), "{MM}": p2(c.month), "{dd}": p2(c.day), "{HH}": p2(c.hour), "{mm}": p2(c.minute), "{ss}": p2(c.second), "{name}": name, "{seq}": String(format: "%04d", seq)] {
            s = s.replacingOccurrences(of: k, with: v)
        }
        s = s.replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "\0", with: "")
        if !allowSlashes { s = s.replacingOccurrences(of: "/", with: "-") }
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func ingest(_ s: IngestSettings, progress: @escaping (Int, Int) -> Void) -> IngestResult {
        let fm = FileManager.default
        var result = IngestResult()
        var files = (try? Library.scan(folder: s.source, recursive: true)) ?? []
        switch s.onlyTypes {
        case .rawOnly: files = files.filter { SupportedFormats.isRaw($0.url) }
        case .nonRawOnly: files = files.filter { !SupportedFormats.isRaw($0.url) }
        case .all: break
        }
        let dated: [(FileEntry, Date)] = files.map { ($0, MetadataReader.read(url: $0.url).captureDate ?? $0.modDate) }.sorted { $0.1 == $1.1 ? $0.0.url.lastPathComponent < $1.0.url.lastPathComponent : $0.1 < $1.1 }
        var seq = s.startSequence; var seqForBase: [String: Int] = [:]
        let destinations = [s.primary] + (s.backup.map { [$0] } ?? [])
        for (i, pair) in dated.enumerated() {
            let entry = pair.0, date = pair.1, src = entry.url
            let baseKey = src.deletingPathExtension().path
            let mySeq = seqForBase[baseKey] ?? { let v = seq; seqForBase[baseKey] = v; seq += 1; return v }()
            let origBase = src.deletingPathExtension().lastPathComponent
            let folderName = render(s.folderTemplate, date: date, name: origBase, seq: mySeq, allowSlashes: true)
            var newBase = render(s.nameTemplate, date: date, name: origBase, seq: mySeq, allowSlashes: false)
            if newBase.isEmpty { newBase = origBase }
            let fileName = newBase + "." + src.pathExtension
            var anyOK = false, primaryFail = false
            for (di, root) in destinations.enumerated() {
                let dir = folderName.isEmpty ? root : root.appendingPathComponent(folderName, isDirectory: true)
                do {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    if di == 0, result.firstFolder == nil { result.firstFolder = dir }
                    let plain = dir.appendingPathComponent(fileName)
                    if s.skipDuplicates, fm.fileExists(atPath: plain.path),
                       let attrs = try? fm.attributesOfItem(atPath: plain.path),
                       (attrs[.size] as? NSNumber)?.int64Value == entry.size {
                        if di == 0 { result.skipped += 1 }; continue
                    }
                    let target = uniqueURL(in: dir, fileName: fileName)
                    try fm.copyItem(at: src, to: target)
                    if di == 0 { anyOK = true }
                    let side = XMPStore.sidecarURL(for: src), sideTarget = XMPStore.sidecarURL(for: target)
                    if fm.fileExists(atPath: side.path), !fm.fileExists(atPath: sideTarget.path) { try? fm.copyItem(at: side, to: sideTarget) }
                    if !s.creator.isEmpty || !s.copyright.isEmpty {
                        var a = XMPStore.read(for: target)
                        if !s.creator.isEmpty { a.creator = s.creator }
                        if !s.copyright.isEmpty { a.copyright = s.copyright }
                        try? XMPStore.write(a, for: target)
                    }
                } catch { if di == 0 { primaryFail = true } else { result.backupFailed += 1 } }
            }
            if anyOK { result.copied += 1 }; if primaryFail { result.failed += 1 }
            progress(i + 1, dated.count)
        }
        return result
    }
}
