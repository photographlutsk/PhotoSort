import SwiftUI
import AppKit

// MARK: - Сітка мініатюр

struct PhotoGridView: View {
    @EnvironmentObject var lib: Library
    private let spacing: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let size = CGFloat(lib.thumbSize)
            let cellWidth = size + 12
            let cols = max(1, Int((geo.size.width - 16 + spacing) / (cellWidth + spacing)))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cellWidth), spacing: spacing), count: cols),
                              spacing: spacing) {
                        ForEach(lib.visible) { item in
                            ThumbnailCell(item: item,
                                          size: size,
                                          isSelected: lib.selection.contains(item.id),
                                          isFocused: lib.focusID == item.id,
                                          onToggleTag: { lib.toggleTag(for: lib.contextTargets(item)) })
                                .id(item.id)
                                .onTapGesture { lib.click(item) }
                                .contextMenu { PhotoContextMenu(item: item) }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: lib.focusID) { id in
                    guard let id else { return }
                    proxy.scrollTo(id)
                }
                .onChange(of: lib.showPreview) { shown in
                    if !shown, let id = lib.focusID { proxy.scrollTo(id, anchor: .center) }
                }
                .onAppear { lib.columns = cols }
                .onChange(of: cols) { lib.columns = $0 }
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }
}

// MARK: - Комірка

struct ThumbnailCell: View {
    @ObservedObject var item: PhotoItem
    let size: CGFloat
    let isSelected: Bool
    let isFocused: Bool
    let onToggleTag: () -> Void
    @LocalState var image: NSImage? = nil

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: size, height: size)

            HStack(spacing: 5) {
                Button(action: onToggleTag) {
                    Image(systemName: item.ann.tagged ? "checkmark.square.fill" : "square")
                        .font(.system(size: 13))
                        .foregroundStyle(item.ann.tagged ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Позначити (T)")

                StarsView(rating: item.ann.rating, size: 9)
                Spacer(minLength: 0)
                Text(item.ext)
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3)
                        .fill(item.isRaw ? Color.orange.opacity(0.3) : Color.secondary.opacity(0.18)))
            }
            Text(item.name)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(6)
        .frame(width: size + 12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(item.ann.label == .none
                      ? Color(nsColor: .controlBackgroundColor)
                      : item.ann.label.color.opacity(0.38))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.accentColor.opacity(isSelected ? 0.18 : 0))
                .allowsHitTesting(false)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isFocused ? Color.accentColor : (isSelected ? Color.accentColor.opacity(0.55) : Color.clear),
                              lineWidth: isFocused ? 3 : 2)
        )
        .contentShape(Rectangle())
        .task(id: item.url) {
            if let cached = ThumbnailCache.shared.cached(item.url) {
                image = cached
                return
            }
            image = nil
            let loaded = await ThumbnailCache.shared.thumbnail(for: item.url)
            if !Task.isCancelled { image = loaded }
        }
    }
}

struct StarsView: View {
    let rating: Int
    var size: CGFloat = 10

    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= rating ? "star.fill" : "star")
                    .font(.system(size: size))
                    .foregroundStyle(i <= rating ? Color.orange : Color.secondary.opacity(0.35))
            }
        }
    }
}

/// Зірки, на які можна клікати (клік по поточній — скидає рейтинг)
struct StarsEditor: View {
    let rating: Int
    let onSet: (Int) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= rating ? "star.fill" : "star")
                    .font(.system(size: 16))
                    .foregroundStyle(i <= rating ? Color.orange : Color.secondary.opacity(0.5))
                    .onTapGesture { onSet(i == rating ? 0 : i) }
            }
        }
    }
}

struct LabelPickerRow: View {
    let current: ColorLabel
    let onSet: (ColorLabel) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(ColorLabel.allCases.filter { $0 != .none }) { l in
                Circle()
                    .fill(l.color)
                    .frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(current == l ? 0.9 : 0), lineWidth: 2))
                    .onTapGesture { onSet(l) }
                    .help(l.shortcut.isEmpty ? l.title : "\(l.title) (\(l.shortcut))")
            }
        }
    }
}

// MARK: - Контекстне меню

struct PhotoContextMenu: View {
    @EnvironmentObject var lib: Library
    let item: PhotoItem

    var body: some View {
        let targets = lib.contextTargets(item)
        Button(targets.count > 1 ? "Позначити / зняти (\(targets.count))" : "Позначити / зняти позначку") {
            lib.toggleTag(for: targets)
        }
        Menu("Рейтинг") {
            ForEach(0...5, id: \.self) { r in
                Button(r == 0 ? "Без рейтингу" : String(repeating: "★", count: r)) { lib.setRating(r, for: targets) }
            }
        }
        Menu("Кольорова мітка") {
            ForEach(ColorLabel.allCases) { l in
                Button(l.title) { lib.setLabel(l, for: targets) }
            }
        }
        Button("Метадані…") { lib.metadataTargets = targets }
        Divider()
        Button("Переглянути") {
            lib.focusID = item.id
            lib.showPreview = true
        }
        Button("Відкрити в іншій програмі") { lib.openExternally(targets) }
        Button("Показати у Finder") { lib.revealInFinder(targets) }
        Divider()
        Button("Перемістити у Кошик") { lib.trashTargets(targets) }
    }
}
