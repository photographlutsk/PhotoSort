import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum SupportedFormats {
    static let raw: Set<String> = [
        "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf",
        "rw2", "raw", "pef", "ptx", "srw", "x3f", "erf", "mef", "mos", "mrw", "3fr",
        "fff", "iiq", "rwl", "dcr", "kdc", "dcs", "k25", "gpr", "cap", "eip"
    ]
    static let regular: Set<String> = [
        "jpg", "jpeg", "jpe", "jfif", "png", "gif", "bmp", "tif", "tiff", "heic", "heif",
        "hif", "avif", "webp", "jp2", "j2k", "jpf", "jpx", "psd", "tga", "ico", "icns",
        "exr", "hdr", "pbm", "pgm", "ppm", "pnm", "astc", "ktx", "dds", "jxl"
    ]
    static let video: Set<String> = [
        "mp4", "mov", "m4v", "avi", "mkv", "webm", "mts", "m2ts", "ts",
        "3gp", "3g2", "mpg", "mpeg", "wmv", "flv", "ogv", "vob", "mxf",
        "f4v", "divx", "hevc", "asf", "rmvb"
    ]

    static func isImage(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty || ext == "xmp" || video.contains(ext) { return false }
        if raw.contains(ext) || regular.contains(ext) { return true }
        return UTType(filenameExtension: ext)?.conforms(to: .image) ?? false
    }

    static func isVideo(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty || ext == "xmp" { return false }
        if video.contains(ext) { return true }
        return UTType(filenameExtension: ext)?.conforms(to: .movie) ?? false
    }

    static func isMedia(_ url: URL) -> Bool {
        isImage(url) || isVideo(url)
    }

    static func isRaw(_ url: URL) -> Bool { raw.contains(url.pathExtension.lowercased()) }
}

enum MediaFilter: String, CaseIterable, Identifiable {
    case all, photos, videos
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Фото й відео"
        case .photos: return "Тільки фото"
        case .videos: return "Тільки відео"
        }
    }
}

enum ColorLabel: String, CaseIterable, Identifiable, Codable {
    case none = "", red = "Red", yellow = "Yellow", green = "Green", blue = "Blue", purple = "Purple"
    var id: String { rawValue.isEmpty ? "none" : rawValue }
    var title: String {
        switch self {
        case .none: return "Без мітки"
        case .red: return "Червона"
        case .yellow: return "Жовта"
        case .green: return "Зелена"
        case .blue: return "Синя"
        case .purple: return "Фіолетова"
        }
    }
    var color: Color {
        switch self {
        case .none: return .clear
        case .red: return .red
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        }
    }
    var shortcut: String {
        switch self {
        case .red: return "6"
        case .yellow: return "7"
        case .green: return "8"
        case .blue: return "9"
        default: return ""
        }
    }
    var order: Int { ColorLabel.allCases.firstIndex(of: self) ?? 0 }
    init(xmpValue: String?) {
        guard let v = xmpValue?.trimmingCharacters(in: .whitespaces).lowercased(), !v.isEmpty else {
            self = .none; return
        }
        switch v {
        case "red", "червона": self = .red
        case "yellow", "жовта": self = .yellow
        case "green", "зелена": self = .green
        case "blue", "синя": self = .blue
        case "purple", "фіолетова": self = .purple
        default: self = .none
        }
    }
}

enum SortKey: String, CaseIterable, Identifiable {
    case captureDate, name, modDate, fileSize, rating, label, type, taggedFirst
    var id: String { rawValue }
    var title: String {
        switch self {
        case .captureDate: return "Дата зйомки"
        case .name: return "Ім'я файлу"
        case .modDate: return "Дата зміни"
        case .fileSize: return "Розмір файлу"
        case .rating: return "Рейтинг"
        case .label: return "Кольорова мітка"
        case .type: return "Тип файлу"
        case .taggedFirst: return "Позначені спершу"
        }
    }
}

enum TagFilter: String, CaseIterable, Identifiable {
    case all, tagged, untagged
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Усі"
        case .tagged: return "Тільки позначені"
        case .untagged: return "Тільки непозначені"
        }
    }
}

struct PhotoMeta: Equatable, Sendable {
    var width: Int?; var height: Int?; var captureDate: Date?
    var make: String?; var model: String?; var lens: String?
    var iso: Int?; var fNumber: Double?; var exposure: Double?
    var focalLength: Double?; var exposureBias: Double?
    var duration: Double?; var frameRate: Double?; var videoCodec: String?

    var camera: String? {
        let parts = [make, model].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        if parts.count == 2, let first = parts[0].lowercased().components(separatedBy: " ").first,
           !first.isEmpty, parts[1].lowercased().hasPrefix(first) { return parts[1] }
        return parts.joined(separator: " ")
    }
    var dimensions: String? {
        guard let w = width, let h = height, w > 0, h > 0 else { return nil }
        if duration != nil { return "\(w) × \(h)" }
        return "\(w) × \(h) (\(String(format: "%.1f", Double(w * h) / 1_000_000)) Мп)"
    }
    var durationText: String? {
        guard let d = duration, d.isFinite, d >= 0 else { return nil }
        let total = Int(d.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
    var shutterText: String? {
        guard let e = exposure, e > 0 else { return nil }
        if e >= 1 { return String(format: e == e.rounded() ? "%.0f c" : "%.1f c", e) }
        return "1/\(max(1, Int((1 / e).rounded()))) c"
    }
    var exposureLine: String {
        var parts: [String] = []
        if let s = shutterText { parts.append(s) }
        if let f = fNumber { parts.append(String(format: "f/%.1f", f)) }
        if let iso { parts.append("ISO \(iso)") }
        if let fl = focalLength { parts.append(String(format: "%.0f мм", fl)) }
        if let b = exposureBias, b != 0 { parts.append(String(format: "%+.1f EV", b)) }
        return parts.joined(separator: "  ·  ")
    }
}

struct PhotoAnnotations: Equatable, Sendable {
    var rating: Int = 0
    var label: ColorLabel = .none
    var tagged: Bool = false
    var rotation: Int = 0 // 0, 90, 180, 270 градусів за годинниковою стрілкою
    var caption: String = ""
    var keywords: [String] = []
    var creator: String = ""
    var copyright: String = ""
    var isEmpty: Bool { self == PhotoAnnotations() }

    static func normalizeRotation(_ deg: Int) -> Int {
        let r = ((deg % 360) + 360) % 360
        switch r {
        case 45..<135: return 90
        case 135..<225: return 180
        case 225..<315: return 270
        default: return 0
        }
    }
}

struct FileEntry: Sendable { let url: URL; let size: Int64; let modDate: Date }

final class PhotoItem: ObservableObject, Identifiable, Hashable {
    let url: URL; var id: URL { url }
    let name: String; let ext: String; let fileSize: Int64; let modDate: Date
    let isRaw: Bool
    let isVideo: Bool
    @Published var meta: PhotoMeta?; @Published var ann = PhotoAnnotations()
    init(entry: FileEntry) {
        url = entry.url; name = entry.url.lastPathComponent; ext = entry.url.pathExtension.uppercased()
        fileSize = entry.size; modDate = entry.modDate
        isRaw = SupportedFormats.isRaw(entry.url)
        isVideo = SupportedFormats.isVideo(entry.url)
    }
    var sortDate: Date { meta?.captureDate ?? modDate }
    var baseName: String { url.deletingPathExtension().lastPathComponent }
    static func == (lhs: PhotoItem, rhs: PhotoItem) -> Bool { lhs.url == rhs.url }
    func hash(into hasher: inout Hasher) { hasher.combine(url) }
}

enum Fmt {
    static let date: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "uk_UA"); f.dateStyle = .medium; f.timeStyle = .medium; return f
    }()
    static let bytes: ByteCountFormatter = { let f = ByteCountFormatter(); f.countStyle = .file; return f }()
    static func size(_ b: Int64) -> String { bytes.string(fromByteCount: b) }
}
