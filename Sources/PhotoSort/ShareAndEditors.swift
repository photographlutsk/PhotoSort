import AppKit
import SwiftUI

enum SocialTarget: String, CaseIterable, Identifiable {
    case system
    var id: String { rawValue }

    var title: String { "Поділитися / AirDrop…" }
    var icon: String { "square.and.arrow.up" }

    func installedAppURL() -> URL? { nil }

    func share(_ urls: [URL], flash: (String) -> Void) {
        guard !urls.isEmpty else { flash("Немає файлів для надсилання"); return }
        if let win = NSApp.keyWindow, let view = win.contentView {
            let picker = NSSharingServicePicker(items: urls)
            let rect = NSRect(x: view.bounds.midX - 10, y: view.bounds.midY - 10, width: 20, height: 20)
            picker.show(relativeTo: rect, of: view, preferredEdge: .minY)
        }
    }
}

struct ExternalEditor: Identifiable {
    let id: String
    let name: String
    let url: URL
}

enum EditorFinder {
    private static let candidates: [(String, [String])] = [
        ("Adobe Photoshop", ["Adobe Photoshop 2026/Adobe Photoshop 2026.app", "Adobe Photoshop 2025/Adobe Photoshop 2025.app", "Adobe Photoshop 2024/Adobe Photoshop 2024.app", "Adobe Photoshop/Adobe Photoshop.app"]),
        ("Lightroom Classic", ["Adobe Lightroom Classic/Adobe Lightroom Classic.app"]),
        ("Adobe Lightroom", ["Adobe Lightroom/Adobe Lightroom.app"]),
        ("Capture One", ["Capture One.app", "Capture One 23.app"]),
        ("Luminar Neo", ["Luminar Neo.app"]),
        ("Affinity Photo 2", ["Affinity Photo 2.app", "Affinity Photo.app"]),
        ("Pixelmator Pro", ["Pixelmator Pro.app"]),
        ("GIMP", ["GIMP.app", "GIMP-2.10.app"]),
        ("Darktable", ["darktable.app"]),
        ("Оглядач (Preview)", ["/System/Applications/Preview.app"]),
        ("Фото (Photos)", ["/System/Applications/Photos.app"])
    ]

    static func installed() -> [ExternalEditor] {
        let fm = FileManager.default
        var found: [ExternalEditor] = []
        for (title, paths) in candidates {
            for p in paths {
                let full = p.hasPrefix("/") ? p : "/Applications/" + p
                if fm.fileExists(atPath: full) {
                    found.append(ExternalEditor(id: full, name: title, url: URL(fileURLWithPath: full)))
                    break
                }
            }
        }
        return found
    }

    static func open(_ urls: [URL], in editor: ExternalEditor) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.open(urls, withApplicationAt: editor.url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
    }

    static func chooseAndOpen(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.canChooseFiles = true; p.canChooseDirectories = false; p.allowsMultipleSelection = false
        p.prompt = "Відкрити"
        if p.runModal() == .OK, let app = p.url {
            NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        }
    }
}
