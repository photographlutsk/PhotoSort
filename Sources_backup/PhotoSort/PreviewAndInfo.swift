import SwiftUI
import AppKit

// MARK: - Великий перегляд

struct PreviewView: View {
    @EnvironmentObject var lib: Library
    @LocalState var image: NSImage? = nil
    @LocalState var shownURL: URL? = nil
    @LocalState var fullImage: NSImage? = nil
    @LocalState var loadingFull = false

    var body: some View {
        ZStack {
            Color(white: 0.08)

            if lib.zoomed {
                if let full = fullImage {
                    ScrollViewReader { proxy in
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: full)
                                .frame(width: full.size.width, height: full.size.height)
                                .id("zoomed")
                        }
                        .onAppear { proxy.scrollTo("zoomed", anchor: .center) }
                    }
                } else {
                    imageFit
                    ProgressView("100%…").controlSize(.large).tint(.white)
                }
            } else {
                imageFit
            }

            if let item = lib.focusedItem {
                VStack {
                    HStack {
                        Spacer()
                        Button { lib.showPreview = false } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .buttonStyle(.plain)
                        .help("Закрити (Esc)")
                    }
                    .padding(14)
                    Spacer()
                    PreviewHUD(item: item,
                               index: (lib.focusedIndex ?? 0) + 1,
                               total: lib.visible.count,
                               zoomed: lib.zoomed)
                        .padding(.bottom, 14)
                }
            }
        }
        .task(id: lib.focusID) {
            guard let url = lib.focusedItem?.url else { return }
            fullImage = nil
            if let cached = PreviewCache.shared.cached(url) {
                image = cached
                shownURL = url
            } else {
                // поки вантажиться — показуємо мініатюру
                if let thumb = ThumbnailCache.shared.cached(url) { image = thumb; shownURL = url }
                let loaded = await PreviewCache.shared.image(for: url)
                if !Task.isCancelled, lib.focusID == url {
                    image = loaded
                    shownURL = url
                }
            }
            if lib.zoomed { await loadFull(url) }
        }
        .onChange(of: lib.zoomed) { z in
            guard z, let url = lib.focusedItem?.url else { return }
            Task { await loadFull(url) }
        }
    }

    @ViewBuilder
    private var imageFit: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 92)
                .onTapGesture(count: 2) { lib.zoomed.toggle() }
        } else {
            ProgressView().controlSize(.large).tint(.white)
        }
    }

    private func loadFull(_ url: URL) async {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let cg = await Task.detached(priority: .userInitiated) { ImageLoader.fullImage(url: url) }.value
        guard lib.focusID == url, lib.zoomed, let cg else { return }
        fullImage = ImageLoader.nsImage(cg, scale: scale)
    }
}

struct PreviewHUD: View {
    @EnvironmentObject var lib: Library
    @ObservedObject var item: PhotoItem
    let index: Int
    let total: Int
    let zoomed: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 14) {
                Button { lib.toggleTag(for: [item]) } label: {
                    Image(systemName: item.ann.tagged ? "checkmark.square.fill" : "square")
                        .font(.system(size: 18))
                        .foregroundStyle(item.ann.tagged ? Color.accentColor : Color.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                StarsEditor(rating: item.ann.rating) { lib.setRating($0, for: [item]) }
                LabelPickerRow(current: item.ann.label) { lib.setLabel($0, for: [item]) }
                Text(item.name).font(.headline)
                Text("\(index) / \(total)").foregroundStyle(.white.opacity(0.6))
                if zoomed { Text("100%").font(.caption.bold()).padding(3).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 4)) }
            }
            if let meta = item.meta {
                let line = [meta.camera, meta.lens, meta.exposureLine.isEmpty ? nil : meta.exposureLine]
                    .compactMap { $0 }
                    .joined(separator: "   |   ")
                if !line.isEmpty {
                    Text(line).font(.callout).foregroundStyle(.white.opacity(0.75))
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial.opacity(0.9), in: RoundedRectangle(cornerRadius: 12))
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Панель інформації

struct InfoPanel: View {
    @EnvironmentObject var lib: Library

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if lib.selection.count > 1 && !lib.showPreview {
                    MultiSelectionInfo(count: lib.selection.count)
                } else if let item = lib.focusedItem {
                    ItemInfo(item: item)
                } else {
                    Text("Немає вибраного фото")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 40)
                }
            }
            .padding(14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct MultiSelectionInfo: View {
    @EnvironmentObject var lib: Library
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Вибрано фото: \(count)").font(.headline)
            Text("Рейтинг для всіх").font(.caption).foregroundStyle(.secondary)
            StarsEditor(rating: 0) { lib.setRating($0) }
            Text("Мітка для всіх").font(.caption).foregroundStyle(.secondary)
            LabelPickerRow(current: .none) { lib.setLabel($0) }
            Button("Позначити / зняти позначку (T)") { lib.toggleTag() }
            Button("Метадані для всіх…") { lib.metadataTargets = lib.targetItems }
            Button("Копіювати вибрані…") { lib.transfer(taggedOnly: false, move: false) }
        }
    }
}

struct ItemInfo: View {
    @EnvironmentObject var lib: Library
    @ObservedObject var item: PhotoItem

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item.name)
                .font(.headline)
                .textSelection(.enabled)

            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Toggle("Позначено", isOn: Binding(get: { item.ann.tagged },
                                                          set: { _ in lib.toggleTag(for: [item]) }))
                        Spacer()
                    }
                    StarsEditor(rating: item.ann.rating) { lib.setRating($0, for: [item]) }
                    HStack {
                        LabelPickerRow(current: item.ann.label) { lib.setLabel($0, for: [item]) }
                        if item.ann.label != .none {
                            Text(item.ann.label.title).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            section("Файл") {
                row("Тип", item.ext + (item.isRaw ? " (RAW)" : ""))
                row("Розмір", Fmt.size(item.fileSize))
                row("Розміри", item.meta?.dimensions)
                row("Змінено", Fmt.date.string(from: item.modDate))
                row("Папка", item.url.deletingLastPathComponent().lastPathComponent)
            }

            if let m = item.meta {
                section("Зйомка") {
                    row("Дата", m.captureDate.map { Fmt.date.string(from: $0) })
                    row("Камера", m.camera)
                    row("Об'єктив", m.lens)
                    row("Витримка", m.shutterText)
                    row("Діафрагма", m.fNumber.map { String(format: "f/%.1f", $0) })
                    row("ISO", m.iso.map { "\($0)" })
                    row("Фокусна", m.focalLength.map { String(format: "%.0f мм", $0) })
                    row("Експокорекція", m.exposureBias.flatMap { $0 == 0 ? nil : String(format: "%+.1f EV", $0) })
                }
            }

            section("Опис (IPTC)") {
                row("Підпис", item.ann.caption.isEmpty ? nil : item.ann.caption)
                row("Ключові слова", item.ann.keywords.isEmpty ? nil : item.ann.keywords.joined(separator: ", "))
                row("Автор", item.ann.creator.isEmpty ? nil : item.ann.creator)
                row("Копірайт", item.ann.copyright.isEmpty ? nil : item.ann.copyright)
                Button("Редагувати…") { lib.metadataTargets = [item] }
                    .padding(.top, 4)
            }

            HStack {
                Button("У Finder") { lib.revealInFinder([item]) }
                Button("Відкрити в…") { lib.openExternally([item]) }
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    @ViewBuilder
    private func row(_ key: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(key)
                    .foregroundStyle(.secondary)
                    .frame(width: 96, alignment: .leading)
                Text(value)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.callout)
        }
    }
}
