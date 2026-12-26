import Foundation
import ImageIO

/// Читання / запис XMP-sidecar файлів (IMG_0001.CR3 → IMG_0001.xmp).
/// Формат сумісний з Adobe Lightroom, Bridge, Capture One та Photo Mechanic:
///   xmp:Rating, xmp:Label, photomechanic:Tagged, dc:description, dc:subject, dc:creator, dc:rights
enum XMPStore {
    static let pmNamespace = "http://ns.camerabits.com/photomechanic/1.0/" as CFString
    static let pmPrefix = "photomechanic" as CFString

    /// Послідовна черга, щоб записи в один файл не перетиналися
    static let writeQueue = DispatchQueue(label: "xmp.write", qos: .utility)

    static func sidecarURL(for url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("xmp")
    }

    // MARK: Читання

    static func read(for url: URL) -> PhotoAnnotations {
        let side = sidecarURL(for: url)
        if let data = try? Data(contentsOf: side),
           let meta = CGImageMetadataCreateFromXMPData(data as CFData) {
            return parse(meta)
        }
        if !SupportedFormats.isVideo(url),
           let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let meta = CGImageSourceCopyMetadataAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), nil) {
            return parse(meta)
        }
        return PhotoAnnotations()
    }

    private static func parse(_ meta: CGImageMetadata) -> PhotoAnnotations {
        var a = PhotoAnnotations()
        if let r = string(meta, "xmp:Rating"), let v = Double(r) {
            a.rating = max(0, min(5, Int(v)))
        }
        a.label = ColorLabel(xmpValue: string(meta, "xmp:Label"))
        if let t = string(meta, "photomechanic:Tagged") {
            a.tagged = ["true", "1", "yes"].contains(t.lowercased())
        }
        if let rot = string(meta, "photomechanic:Rotation"), let deg = Int(rot) {
            a.rotation = PhotoAnnotations.normalizeRotation(deg)
        }
        a.caption = string(meta, "dc:description") ?? ""
        a.keywords = array(meta, "dc:subject")
        a.creator = array(meta, "dc:creator").joined(separator: ", ")
        a.copyright = string(meta, "dc:rights") ?? ""
        return a
    }

    private static func string(_ meta: CGImageMetadata, _ path: String) -> String? {
        guard let s = CGImageMetadataCopyStringValueWithPath(meta, nil, path as CFString) as String? else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func array(_ meta: CGImageMetadata, _ path: String) -> [String] {
        guard let tag = CGImageMetadataCopyTagWithPath(meta, nil, path as CFString),
              let value = CGImageMetadataTagCopyValue(tag) else { return [] }
        if let s = value as? String { return [s] }
        guard let arr = value as? [AnyObject] else { return [] }
        return arr.compactMap { el -> String? in
            if let s = el as? String { return s }
            if CFGetTypeID(el) == CGImageMetadataTagGetTypeID() {
                let t = unsafeBitCast(el, to: CGImageMetadataTag.self)
                return CGImageMetadataTagCopyValue(t) as? String
            }
            return nil
        }
    }

    // MARK: Запис

    static func writeAsync(_ a: PhotoAnnotations, for url: URL, onError: (@Sendable (Error) -> Void)? = nil) {
        writeQueue.async {
            do { try write(a, for: url) } catch { onError?(error) }
        }
    }

    static func write(_ a: PhotoAnnotations, for url: URL) throws {
        let side = sidecarURL(for: url)
        let exists = FileManager.default.fileExists(atPath: side.path)
        if !exists && a.isEmpty { return }

        var meta: CGMutableImageMetadata = CGImageMetadataCreateMutable()
        if exists, let data = try? Data(contentsOf: side),
           let existing = CGImageMetadataCreateFromXMPData(data as CFData),
           let copy = CGImageMetadataCreateMutableCopy(existing) {
            meta = copy
        }
        CGImageMetadataRegisterNamespaceForPrefix(meta, pmNamespace, pmPrefix, nil)

        let xmpNS = kCGImageMetadataNamespaceXMPBasic
        let xmpP = kCGImageMetadataPrefixXMPBasic
        let dcNS = kCGImageMetadataNamespaceDublinCore
        let dcP = kCGImageMetadataPrefixDublinCore

        put(meta, xmpNS, xmpP, "Rating", .string, a.rating > 0 ? "\(a.rating)" as CFString : nil)
        put(meta, xmpNS, xmpP, "Label", .string, a.label == .none ? nil : a.label.rawValue as CFString)
        put(meta, pmNamespace, pmPrefix, "Tagged", .string, a.tagged ? "True" as CFString : nil)
        let normRot = PhotoAnnotations.normalizeRotation(a.rotation)
        put(meta, pmNamespace, pmPrefix, "Rotation", .string, normRot != 0 ? "\(normRot)" as CFString : nil)

        let caption = a.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        put(meta, dcNS, dcP, "description", .alternateText,
            caption.isEmpty ? nil : ["x-default": caption] as CFDictionary)

        let kws = a.keywords.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        put(meta, dcNS, dcP, "subject", .arrayUnordered, kws.isEmpty ? nil : kws as CFArray)

        let creators = a.creator.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        put(meta, dcNS, dcP, "creator", .arrayOrdered, creators.isEmpty ? nil : creators as CFArray)

        let rights = a.copyright.trimmingCharacters(in: .whitespacesAndNewlines)
        put(meta, dcNS, dcP, "rights", .alternateText,
            rights.isEmpty ? nil : ["x-default": rights] as CFDictionary)

        guard let data = CGImageMetadataCreateXMPData(meta, nil) else {
            throw NSError(domain: "PhotoSort", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: tr("Не вдалося створити XMP", "Failed to create XMP")])
        }
        try (data as Data).write(to: side, options: .atomic)
    }

    private static func put(_ meta: CGMutableImageMetadata, _ ns: CFString, _ prefix: CFString,
                            _ name: String, _ type: CGImageMetadataType, _ value: CFTypeRef?) {
        let path = "\(prefix as String):\(name)" as CFString
        CGImageMetadataRemoveTagWithPath(meta, nil, path)
        guard let value,
              let tag = CGImageMetadataTagCreate(ns, prefix, name as CFString, type, value) else { return }
        CGImageMetadataSetTagWithPath(meta, nil, path, tag)
    }
}
