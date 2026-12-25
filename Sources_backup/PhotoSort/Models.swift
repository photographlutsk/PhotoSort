import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Підтримувані формати

enum SupportedFormats {
    /// RAW-формати основних виробників камер
    static let raw: Set<String> = [
        "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf",
        "rw2", "raw", "pef", "ptx", "srw", "x3f", "erf", "mef", "mos", "mrw", "3fr",
        "fff", "iiq", "rwl", "dcr", "kdc", "dcs", "k25", "gpr", "cap", "eip"
    ]

    /// Звичайні растрові формати
    static let regular: Set<String> = [
        "jpg", "jpeg", "jpe", "jfif", "png", "gif", "bmp", "tif", "tiff", "heic", "heif",
        "hif", "avif", "webp", "jp2", "j2k", "jpf", "jpx", "psd", "tga", "ico", "icns",
        "exr", "hdr", "pbm", "pgm", "ppm", "pnm", "astc", "ktx", "dds", "jxl"
    ]

    static func isImage(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty || ext == "xmp" { return false }
        if raw.contains(ext) || regular.contains(ext) { return true }
        if let type = UTType(filenameExtension: ext) {
            return type.conforms(to: .image)
        }
        return false
    }

    static func isRaw(_ url: URL) -> Bool { raw.contains(url.pathExtension.lowercased()) }
}

// MARK: - Кольорові мітки (як Color Class у Photo Mechanic / Label у Lightroom)

enum ColorLabel: String, CaseIterable, Identifiable, Codable {
    case none = ""
    case red = "Red"
    case yellow = "Yellow"
    case green = "Green"
    case blue = "Blue"
    case purple = "Purple"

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
        case .none: return ""
        case .red: return "6"
        case .yellow: return "7"
        case .green: return "8"
        case .blue: return "9"
        case .purple: return ""
        }
    }

    var order: Int { ColorLabel.allCases.firstIndex(of: self) ?? 0 }

    init(xmpValue: String?) {
        guard let v = xmpValue?.trimmingCharacters(in: .whitespaces).lowercased(), !v.isEmpty else {
            self = .none
            return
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

// MARK: - Сортування та фільтри

enum SortKey: String, CaseIterable, Identifiable {
    case captureDate, name, modDate, fileSize, rating, label, type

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

// MARK: - Метадані

struct PhotoMeta: Equatable, Sendable {
    var width: Int?
    var height: Int?
    var captureDate: Date?
    var make: String?
    var model: String?
    var lens: String?
    var iso: Int?
    var fNumber: Double?
    var exposure: Double?
    var focalLength: Double?
    var exposureBias: Double?

    var camera: String? {
        let parts = [make, model].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        // Часто модель вже містить виробника ("Canon EOS R5")
        if parts.count == 2, parts[1].lowercased().hasPrefix(parts[0].lowercased().components(separatedBy: " ").first ?? "") {
            return parts[1]
        }
        return parts.joined(separator: " ")
    }

    var dimensions: String? {
        guard let w = width, let h = height else { return nil }
        let mp = Double(w * h) / 1_000_000
        return "\(w) × \(h) (\(String(format: "%.1f", mp)) Мп)"
    }

    var shutterText: String? {
        guard let e = exposure, e > 0 else { return nil }
        if e >= 1 { return String(format: e == e.rounded() ? "%.0f c" : "%.1f c", e) }
        return "1/\(Int((1 / e).rounded())) c"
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

/// Те, що користувач змінює: рейтинг, мітка, позначка, IPTC-поля.
/// Зберігається в XMP-файлі поруч із фото (sidecar), сумісному з Lightroom / Bridge / Photo Mechanic.
struct PhotoAnnotations: Equatable, Sendable {
    var rating: Int = 0
    var label: ColorLabel = .none
    var tagged: Bool = false
    var caption: String = ""
    var keywords: [String] = []
    var creator: String = ""
    var copyright: String = ""

    var isEmpty: Bool { self == PhotoAnnotations() }
}

struct FileEntry: Sendable {
    let url: URL
    let size: Int64
    let modDate: Date
}

// MARK: - Фото

final class PhotoItem: ObservableObject, Identifiable, Hashable {
    let url: URL
    var id: URL { url }
    let name: String
    let ext: String
    let fileSize: Int64
    let modDate: Date
    let isRaw: Bool

    @Published var meta: PhotoMeta?
    @Published var ann = PhotoAnnotations()

    init(entry: FileEntry) {
        url = entry.url
        name = entry.url.lastPathComponent
        ext = entry.url.pathExtension.uppercased()
        fileSize = entry.size
        modDate = entry.modDate
        isRaw = SupportedFormats.isRaw(entry.url)
    }

    var sortDate: Date { meta?.captureDate ?? modDate }
    var baseName: String { url.deletingPathExtension().lastPathComponent }

    static func == (lhs: PhotoItem, rhs: PhotoItem) -> Bool { lhs.url == rhs.url }
    func hash(into hasher: inout Hasher) { hasher.combine(url) }
}

// MARK: - Форматування

enum Fmt {
    static let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }()

    static let bytes: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    static func size(_ b: Int64) -> String { bytes.string(fromByteCount: b) }
}
