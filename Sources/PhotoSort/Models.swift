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
        case .all: return tr("Фото й відео", "Photos & Videos")
        case .photos: return tr("Тільки фото", "Photos Only")
        case .videos: return tr("Тільки відео", "Videos Only")
        }
    }
}

enum ColorLabel: String, CaseIterable, Identifiable, Codable {
    case none = "", red = "Red", yellow = "Yellow", green = "Green", blue = "Blue", purple = "Purple"
    var id: String { rawValue.isEmpty ? "none" : rawValue }
    var title: String {
        switch self {
        case .none: return tr("Без мітки", "No Label")
        case .red: return tr("Червона", "Red")
        case .yellow: return tr("Жовта", "Yellow")
        case .green: return tr("Зелена", "Green")
        case .blue: return tr("Синя", "Blue")
        case .purple: return tr("Фіолетова", "Purple")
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
        case .captureDate: return tr("Дата зйомки", "Capture Date")
        case .name: return tr("Ім'я файлу", "File Name")
        case .modDate: return tr("Дата зміни", "Date Modified")
        case .fileSize: return tr("Розмір файлу", "File Size")
        case .rating: return tr("Рейтинг", "Rating")
        case .label: return tr("Кольорова мітка", "Color Label")
        case .type: return tr("Тип файлу", "File Type")
        case .taggedFirst: return tr("Позначені спершу", "Tagged First")
        }
    }
}

enum TagFilter: String, CaseIterable, Identifiable {
    case all, tagged, untagged
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return tr("Усі", "All")
        case .tagged: return tr("Тільки позначені", "Tagged Only")
        case .untagged: return tr("Тільки непозначені", "Untagged Only")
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
        return "\(w) × \(h) (\(String(format: "%.1f", Double(w * h) / 1_000_000)) \(tr("Мп", "MP")))"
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
        let unit = tr("с", "s")
        if e >= 1 { return String(format: e == e.rounded() ? "%.0f \(unit)" : "%.1f \(unit)", e) }
        return "1/\(max(1, Int((1 / e).rounded()))) \(unit)"
    }
    var exposureLine: String {
        var parts: [String] = []
        if let s = shutterText { parts.append(s) }
        if let f = fNumber { parts.append(String(format: "f/%.1f", f)) }
        if let iso { parts.append("ISO \(iso)") }
        if let fl = focalLength { parts.append(String(format: "%.0f \(tr("мм", "mm"))", fl)) }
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
    static func == (lhs: PhotoItem, rhs: PhotoItem) -> Bool { lhs.url == rhs.url }
    func hash(into hasher: inout Hasher) { hasher.combine(url) }
}

enum Fmt {
    private static let dateUK: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "uk_UA"); f.dateStyle = .medium; f.timeStyle = .medium; return f
    }()
    private static let dateEN: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US"); f.dateStyle = .medium; f.timeStyle = .medium; return f
    }()
    static func formatDate(_ d: Date) -> String {
        (AppLanguage.current == .uk ? dateUK : dateEN).string(from: d)
    }
    static func size(_ b: Int64) -> String {
        let val = Double(max(0, b))
        let isUK = AppLanguage.current == .uk
        let units = isUK ? ["Б", "КБ", "МБ", "ГБ", "ТБ"] : ["B", "KB", "MB", "GB", "TB"]
        if val < 1024 {
            return "\(Int(val)) \(units[0])"
        }
        var num = val / 1024.0
        var idx = 1
        while num >= 1024.0 && idx < units.count - 1 {
            num /= 1024.0
            idx += 1
        }
        let fmt = idx >= 3 ? String(format: "%.2f", num) : String(format: "%.1f", num)
        let localized = isUK ? fmt.replacingOccurrences(of: ".", with: ",") : fmt
        return "\(localized) \(units[idx])"
    }
}
