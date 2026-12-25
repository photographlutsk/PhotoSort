import SwiftUI
import AppKit

struct PhotoGridView: View {
    @EnvironmentObject var lib: Library; private let spacing: CGFloat = 8
    var body: some View {
        GeometryReader { geo in
            let size = CGFloat(lib.thumbSize); let cw = size + 12
            let cols = max(1, Int((geo.size.width - 16 + spacing) / (cw + spacing)))
            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { lib.selectNone() }
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(cw), spacing: spacing), count: cols), spacing: spacing) {
                            ForEach(lib.visible) { item in
                                ThumbnailCell(item: item, size: size, isSelected: lib.selection.contains(item.id), isFocused: lib.focusID == item.id, refreshToken: lib.refreshToken, onToggleTag: { lib.toggleTag(for: lib.contextTargets(item)) })
                                    .id(item.id).onTapGesture { lib.click(item) }
                                    .onDrag { let t = lib.contextTargets(item); lib.draggedURLs = t.map(\.url); return NSItemProvider(object: item.url as NSURL) }
                                    .contextMenu { PhotoContextMenu(item: item) }
                            }
                        }.padding(8)
                    }
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                }
                .onChange(of: lib.focusID) { id in if let id { proxy.scrollTo(id) } }
                .onChange(of: lib.showPreview) { s in if !s, let id = lib.focusID { proxy.scrollTo(id, anchor: .center) } }
                .onAppear { lib.columns = cols }.onChange(of: cols) { lib.columns = $0 }
            }
        }.background(lib.theme.gridBackground)
    }
}

struct ThumbnailCell: View {
    @EnvironmentObject var lib: Library
    @ObservedObject var item: PhotoItem; let size: CGFloat; let isSelected: Bool; let isFocused: Bool; let refreshToken: Int; let onToggleTag: () -> Void
    @LocalState var image: NSImage? = nil

    private var displayedImage: NSImage? {
        guard let image else { return nil }
        let rot = item.isVideo ? 0 : item.ann.rotation
        return rot == 0 ? image : ImageLoader.rotatedImage(image, degrees: rot)
    }

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                if let img = displayedImage {
                    Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                } else if item.isVideo {
                    Image(systemName: "film").font(.system(size: min(40, size * 0.28))).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }

                if item.isVideo {
                    VStack {
                        Spacer()
                        HStack {
                            HStack(spacing: 3) {
                                Image(systemName: "play.fill").font(.system(size: 8))
                                Text(item.meta?.durationText ?? "ВІДЕО").font(.system(size: 9, weight: .semibold, design: .monospaced))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            Spacer()
                        }
                        .padding(4)
                    }
                } else if item.ann.rotation != 0 {
                    VStack {
                        HStack {
                            Spacer()
                            HStack(spacing: 2) {
                                Image(systemName: "rotate.right").font(.system(size: 8, weight: .bold))
                                Text("\(item.ann.rotation)°").font(.system(size: 8, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1.5)
                            .background(lib.theme.accent.opacity(0.85), in: Capsule())
                        }
                        .padding(4)
                        Spacer()
                    }
                }
            }.frame(width: size, height: size)

            HStack(spacing: 5) {
                Button(action: onToggleTag) {
                    Image(systemName: item.ann.tagged ? "checkmark.square.fill" : "square")
                        .font(.system(size: 13))
                        .foregroundStyle(item.ann.tagged ? lib.theme.accent : Color.secondary)
                }.buttonStyle(.plain)
                StarsView(rating: item.ann.rating, size: 9); Spacer(minLength: 0)
                Text(item.ext).font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(
                        item.isVideo ? Color.indigo.opacity(0.35) : (item.isRaw ? Color.orange.opacity(0.3) : Color.secondary.opacity(0.18))
                    ))
            }
            Text(item.name).font(.caption).lineLimit(1).truncationMode(.middle)
        }.padding(6).frame(width: size + 12)
        .background(RoundedRectangle(cornerRadius: 8).fill(lib.theme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 8).fill(item.ann.label == .none ? .clear : item.ann.label.color.opacity(0.14)).allowsHitTesting(false))
        .overlay(alignment: .bottom) { if item.ann.label != .none { Capsule().fill(item.ann.label.color).frame(height: 3).padding(.horizontal, 10).padding(.bottom, 2) } }
        .overlay(RoundedRectangle(cornerRadius: 8).fill(lib.theme.accent.opacity(isSelected ? 0.18 : 0)).allowsHitTesting(false))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isFocused ? lib.theme.accent : (isSelected ? lib.theme.accent.opacity(0.55) : .clear), lineWidth: isFocused ? 3 : 2))
        .contentShape(Rectangle())
        .task(id: "\(item.url.path)#\(refreshToken)") {
            if let c = ThumbnailCache.shared.cached(item.url) { image = c; return }
            image = nil; let l = await ThumbnailCache.shared.thumbnail(for: item.url); if !Task.isCancelled { image = l }
        }
    }
}

struct StarsView: View {
    let rating: Int; var size: CGFloat = 10
    var body: some View { HStack(spacing: 1) { ForEach(1...5, id: \.self) { i in Image(systemName: i <= rating ? "star.fill" : "star").font(.system(size: size)).foregroundStyle(i <= rating ? Color.orange : Color.secondary.opacity(0.35)) } } }
}
struct StarsEditor: View {
    let rating: Int; let onSet: (Int) -> Void
    var body: some View { HStack(spacing: 3) { ForEach(1...5, id: \.self) { i in Image(systemName: i <= rating ? "star.fill" : "star").font(.system(size: 16)).foregroundStyle(i <= rating ? Color.orange : Color.secondary.opacity(0.5)).onTapGesture { onSet(i == rating ? 0 : i) } } } }
}
struct LabelPickerRow: View {
    let current: ColorLabel; let onSet: (ColorLabel) -> Void
    var body: some View { HStack(spacing: 6) { ForEach(ColorLabel.allCases.filter { $0 != .none }) { l in Circle().fill(l.color).frame(width: 18, height: 18).overlay(Circle().strokeBorder(Color.primary.opacity(current == l ? 0.9 : 0), lineWidth: 2)).onTapGesture { onSet(l) } } } }
}

struct PhotoContextMenu: View {
    @EnvironmentObject var lib: Library; let item: PhotoItem
    var body: some View {
        let targets = lib.contextTargets(item)
        let hasPhotos = targets.contains { !$0.isVideo }
        if lib.taggedCount > 0 {
            Button("Вибрати всі позначені (\(lib.taggedCount))") { lib.selectTagged() }
            Button("Копіювати позначені в папку… (\(lib.taggedCount))") { lib.transfer(taggedOnly: true, move: false) }
            Button("Перемістити позначені в папку… (\(lib.taggedCount))") { lib.transfer(taggedOnly: true, move: true) }
            Divider()
        }
        Menu("Вибрати за рейтингом") {
            Button("Усі з зірочками (\(lib.ratedCount))") { lib.selectByRating(nil) }
                .disabled(lib.ratedCount == 0)
            Divider()
            ForEach((1...5).reversed(), id: \.self) { r in
                let cnt = lib.ratedCount(exact: r)
                Button("\(String(repeating: "★", count: r)) (\(cnt))") { lib.selectByRating(r) }
                    .disabled(cnt == 0)
            }
            if lib.ratedCount > 0 {
                Divider()
                Button("Перемістити з рейтингом в папку… (\(lib.ratedCount))") { lib.transferRated(move: true) }
                Button("Копіювати з рейтингом в папку… (\(lib.ratedCount))") { lib.transferRated(move: false) }
            }
            if lib.ratingOnlyActive {
                Divider()
                Button("Показати всі файли") { lib.resetFilters() }
            }
        }
        Divider()
        Button(targets.count > 1 ? "Копіювати у буфер (\(targets.count))    ⌘C" : "Копіювати у буфер    ⌘C") { lib.copyToClipboard(targets) }
        Button("Копіювати вибрані в папку…") { lib.selection = Set(targets.map(\.id)); lib.transfer(taggedOnly: false, move: false) }
        Button("Перемістити вибрані в папку…") { lib.selection = Set(targets.map(\.id)); lib.transfer(taggedOnly: false, move: true) }
        Button("Нова папка з вибраних…") { lib.promptNewFolder(inside: lib.folderURL ?? item.url.deletingLastPathComponent(), offerTransferFrom: targets) }
        if hasPhotos {
            Button("Експортувати фото…    ⇧⌘E") { lib.selection = Set(targets.map(\.id)); lib.showExport = true }
        }
        Divider()
        if hasPhotos {
            Menu("Поворот") {
                Button("Повернути ліворуч 90°    [") { lib.rotate(by: -90, for: targets) }
                Button("Повернути праворуч 90°    ]") { lib.rotate(by: 90, for: targets) }
                Button("Повернути на 180°") { lib.rotate(by: 180, for: targets) }
                Divider()
                Button("Автоповорот (аналіз)    ⌥R") { lib.autoOrient(targets: targets) }
                Button("Скинути поворот (0°)") { lib.resetRotation(for: targets) }
            }
        }
        Button(targets.count > 1 ? "Позначити / зняти (\(targets.count))" : "Позначити / зняти позначку") { lib.toggleTag(for: targets) }
        Menu("Поставити рейтинг") { ForEach(0...5, id: \.self) { r in Button(r == 0 ? "Без рейтингу" : String(repeating: "★", count: r)) { lib.setRating(r, for: targets) } } }
        Menu("Кольорова мітка") { ForEach(ColorLabel.allCases) { l in Button(l.title) { lib.setLabel(l, for: targets) } } }
        Button("Метадані…") { lib.metadataTargets = targets }
        if lib.taggedCount > 0 { Button("Зняти всі позначки (\(lib.taggedCount))") { lib.clearAllTags() } }
        Divider()
        Menu("Надіслати") {
            ForEach(SocialTarget.allCases) { s in
                Button(s == .system ? "Обрати отримувача / AirDrop…" : "\(s.title) (як фото)") {
                    s.smartShare(items: targets, mode: .photoJPEG, lib: lib)
                }
            }
            if targets.contains(where: { $0.isRaw }) {
                Divider()
                Button("Поділитися / AirDrop (RAW оригінал)") {
                    SocialTarget.system.smartShare(items: targets, mode: .documentOriginal, lib: lib)
                }
            }
        }
        Menu("Відкрити в редакторі") {
            ForEach(EditorFinder.installed()) { ed in Button(ed.name) { EditorFinder.open(targets.map(\.url), in: ed) } }
            Divider()
            Button("Вибрати програму…") { EditorFinder.chooseAndOpen(targets.map(\.url)) }
        }
        Divider()
        Button(item.isVideo ? "Відтворити відео" : "Переглянути") { lib.focusID = item.id; lib.setTab(.preview) }
        Button("Відкрити в іншій програмі") { lib.openExternally(targets) }
        Button("Показати у Finder") { lib.revealInFinder(targets) }
        Divider()
        Button("Перемістити у Кошик") { lib.trashTargets(targets) }
    }
}
