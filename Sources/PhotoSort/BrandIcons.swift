import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum ShareSendMode: String, CaseIterable, Identifiable {
    case photoJPEG
    case documentOriginal

    var id: String { rawValue }
    var title: String {
        switch self {
        case .photoJPEG: return tr("Фото (JPEG)", "Photo (JPEG)")
        case .documentOriginal: return tr("Документ (RAW)", "Document (RAW)")
        }
    }
}

private enum BrandIconCache {
    static let shared = NSCache<NSString, NSImage>()
}

extension SocialTarget {
    var displaySubtitle: String { tr("AirDrop, Повідомлення, Пошта…", "AirDrop, Messages, Mail…") }

    func brandIcon(size: CGFloat = 20) -> NSImage {
        let key = "\(rawValue)_\(Int(size))" as NSString
        if let cached = BrandIconCache.shared.object(forKey: key) { return cached }
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let r = rect.insetBy(dx: 0.5, dy: 0.5)
            let circle = CGPath(ellipseIn: r, transform: nil)
            ctx.setFillColor(NSColor(red: 0.20, green: 0.54, blue: 0.96, alpha: 1).cgColor)
            ctx.addPath(circle)
            ctx.fillPath()
            if let share = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil) {
                let s = r.width * 0.52
                let pr = CGRect(x: r.midX - s / 2, y: r.midY - s / 2 + r.height * 0.03, width: s, height: s)
                let cfg = NSImage.SymbolConfiguration(pointSize: s, weight: .bold).applying(.init(paletteColors: [.white]))
                share.withSymbolConfiguration(cfg)?.draw(in: pr)
            }
            return true
        }
        img.isTemplate = false
        BrandIconCache.shared.setObject(img, forKey: key)
        return img
    }

    func smartShare(items: [PhotoItem], mode: ShareSendMode, lib: Library) {
        guard !items.isEmpty else { lib.flash(tr("Немає файлів для надсилання", "No files to share")); return }
        let needsConvert = mode == .photoJPEG && items.contains { (!$0.isVideo && $0.isRaw) || (!$0.isVideo && $0.ann.rotation != 0) }
        let jobs = items.map { ($0.url, $0.isRaw, $0.isVideo, $0.ann) }

        if needsConvert {
            lib.loadingText = tr("Підготовка JPEG…", "Preparing JPEG…")
        }

        Task { @MainActor in
            let preparedURLs: [URL]
            if needsConvert {
                preparedURLs = await Task.detached(priority: .userInitiated) {
                    ShareHelper.prepareShareURLs(jobs: jobs)
                }.value
                lib.loadingText = nil
            } else {
                preparedURLs = jobs.map(\.0)
            }
            guard !preparedURLs.isEmpty else { lib.flash(tr("Не вдалося підготувати файли", "Failed to prepare files")); return }
            self.deliver(preparedURLs: preparedURLs)
        }
    }

    @MainActor
    private func deliver(preparedURLs: [URL]) {
        if let win = NSApp.keyWindow, let view = win.contentView {
            let picker = NSSharingServicePicker(items: preparedURLs)
            let mouseLoc = win.mouseLocationOutsideOfEventStream
            let pt = view.convert(mouseLoc, from: nil)
            let rect = view.bounds.contains(pt)
                ? NSRect(x: pt.x - 2, y: pt.y - 2, width: 4, height: 4)
                : NSRect(x: view.bounds.midX - 10, y: view.bounds.midY - 10, width: 20, height: 20)
            picker.show(relativeTo: rect, of: view, preferredEdge: .minY)
        }
    }
}

enum ShareHelper {
    static func prepareShareURLs(jobs: [(URL, Bool, Bool, PhotoAnnotations)]) -> [URL] {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("PhotoSortShare", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        // Очищаємо старі тимчасові файли (> 1 години)
        if let old = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let cutoff = Date().addingTimeInterval(-3600)
            for u in old {
                if let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, d < cutoff {
                    try? fm.removeItem(at: u)
                }
            }
        }

        var result: [URL] = []
        for (url, isRaw, isVideo, ann) in jobs {
            if isVideo || (!isRaw && ann.rotation == 0) {
                result.append(url)
                continue
            }
            guard let rawCG = ImageLoader.cgImage(url: url, maxPixel: 2400, preferEmbedded: false) ?? ImageLoader.fullImage(url: url) else {
                result.append(url)
                continue
            }
            let cg = ann.rotation != 0 ? AutoOrient.rotate(rawCG, clockwiseDegrees: ann.rotation) : rawCG
            let outURL = FileOps.uniqueURL(in: dir, fileName: url.deletingPathExtension().lastPathComponent + ".jpg")
            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
                result.append(url)
                continue
            }
            let props: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: 0.90,
                kCGImagePropertyOrientation: 1
            ]
            CGImageDestinationAddImage(dest, cg, props as CFDictionary)
            if CGImageDestinationFinalize(dest) {
                result.append(outURL)
            } else {
                result.append(url)
            }
        }
        return result
    }
}

struct SharePopoverView: View {
    @EnvironmentObject var lib: Library
    @Binding var isPresented: Bool
    @LocalState var useTagged = false
    @LocalState var sendMode: ShareSendMode = .photoJPEG

    private var activeItems: [PhotoItem] {
        (useTagged && lib.taggedCount > 0) ? lib.taggedItems : lib.targetItems
    }
    private var hasRaw: Bool {
        activeItems.contains { $0.isRaw }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Поділитися", "Share")).font(.headline)

            if lib.taggedCount > 0 {
                Picker("", selection: $useTagged) {
                    Text(tr("Вибрані (\(lib.targetItems.count))", "Selected (\(lib.targetItems.count))")).tag(false)
                    Text(tr("Позначені (\(lib.taggedCount))", "Tagged (\(lib.taggedCount))")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } else {
                Text(tr("Вибрано файлів: \(activeItems.count)", "Selected files: \(activeItems.count)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if hasRaw {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("ФОРМАТ ДЛЯ RAW", "RAW FORMAT")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Picker("", selection: $sendMode) {
                        ForEach(ShareSendMode.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(sendMode == .photoJPEG
                         ? tr("RAW автоматично конвертується у JPEG перед надсиланням.", "RAW is automatically converted to JPEG before sharing.")
                         : tr("Оригінал RAW передається без стиснення як документ.", "Original RAW is shared uncompressed as a document."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            VStack(spacing: 4) {
                ForEach(SocialTarget.allCases) { target in
                    Button {
                        let items = activeItems
                        let mode = sendMode
                        isPresented = false
                        target.smartShare(items: items, mode: mode, lib: lib)
                    } label: {
                        HStack(spacing: 10) {
                            Image(nsImage: target.brandIcon(size: 24))
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(target == .system ? tr("Обрати отримувача / AirDrop…", "Choose Recipient / AirDrop…") : target.title)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(target.displaySubtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(activeItems.isEmpty)
                }
            }
        }
        .padding(14)
        .frame(width: 290)
        .onAppear {
            if lib.targetItems.isEmpty && lib.taggedCount > 0 { useTagged = true }
        }
    }
}

struct SocialShareRow: View {
    @EnvironmentObject var lib: Library
    let items: [PhotoItem]

    var body: some View {
        HStack(spacing: 8) {
            Button {
                SocialTarget.system.smartShare(items: items, mode: .photoJPEG, lib: lib)
            } label: {
                Label(tr("Поділитися / AirDrop…", "Share / AirDrop…"), systemImage: "square.and.arrow.up")
            }
            .controlSize(.small)
            .help(tr("Надіслати через AirDrop, Повідомлення, Пошту… (RAW автоматично → JPEG)", "Share via AirDrop, Messages, Mail… (RAW auto → JPEG)"))
        }
    }
}

extension EditorFinder {
    static func installedVideoPlayers() -> [ExternalEditor] {
        let fm = FileManager.default
        let list: [(String, String)] = [
            ("IINA", "/Applications/IINA.app"),
            ("VLC", "/Applications/VLC.app"),
            ("QuickTime Player", "/System/Applications/QuickTime Player.app")
        ]
        return list.compactMap { name, path in
            fm.fileExists(atPath: path) ? ExternalEditor(id: path, name: name, url: URL(fileURLWithPath: path)) : nil
        }
    }
}
