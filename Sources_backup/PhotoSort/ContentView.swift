import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var lib: Library
    @LocalState var keyMonitor = KeyMonitor()
    @LocalState var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ZStack {
                    if lib.folderURL == nil {
                        WelcomeView()
                    } else if lib.visible.isEmpty && lib.loadingText == nil {
                        EmptyStateView()
                    } else {
                        PhotoGridView()
                    }
                    if lib.showPreview, lib.focusedItem != nil {
                        PreviewView()
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.12), value: lib.showPreview)
                .overlay {
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                            .padding(8)
                    }
                }

                if lib.showInfo {
                    Divider()
                    InfoPanel()
                        .frame(width: 290)
                }
            }
            Divider()
            StatusBar()
        }
        .toolbar { MainToolbar(lib: lib) }
        .searchable(text: $lib.searchText, placement: .toolbar, prompt: "Ім'я, ключові слова, камера")
        .navigationTitle(lib.folderURL?.lastPathComponent ?? "PhotoSort")
        .navigationSubtitle(lib.folderURL.map { $0.deletingLastPathComponent().path } ?? "")
        .onAppear {
            let library = lib
            keyMonitor.start { [weak library] event in library?.handleKey(event) ?? false }
            lib.restoreLastFolder()
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            let library = lib
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                var isDir: ObjCBool = false
                _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
                let folder = isDir.boolValue ? url : url.deletingLastPathComponent()
                DispatchQueue.main.async {
                    library.open(folder: folder)
                }
            }
            return true
        }
        .sheet(isPresented: $lib.showIngest) { IngestView() }
        .sheet(isPresented: $lib.showExport) { ExportView() }
        .sheet(isPresented: Binding(get: { lib.metadataTargets != nil },
                                    set: { if !$0 { lib.metadataTargets = nil } })) {
            if let t = lib.metadataTargets { MetadataEditorView(targets: t) }
        }
    }
}

// MARK: - Панель інструментів

struct MainToolbar: ToolbarContent {
    @ObservedObject var lib: Library

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { lib.openFolderPanel() } label: {
                Label("Відкрити папку", systemImage: "folder")
            }
            .help("Відкрити папку (⌘O)")
            Button { lib.showIngest = true } label: {
                Label("Імпорт з карти", systemImage: "sdcard")
            }
            .help("Імпорт з карти пам'яті (⇧⌘I)")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: Binding(get: { lib.includeSubfolders },
                                 set: { lib.includeSubfolders = $0; lib.reload() })) {
                Label("Підпапки", systemImage: "square.stack.3d.down.right")
            }
            .help("Показувати фото з підпапок")

            Menu {
                Picker("Сортувати за", selection: $lib.sortKey) {
                    ForEach(SortKey.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Picker("Порядок", selection: $lib.ascending) {
                    Text("За зростанням").tag(true)
                    Text("За спаданням").tag(false)
                }
                .pickerStyle(.inline)
            } label: {
                Label("Сортування", systemImage: "arrow.up.arrow.down")
            }
            .help("Сортування")

            Menu {
                Picker("Позначки", selection: $lib.tagFilter) {
                    ForEach(TagFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                Picker("Рейтинг", selection: $lib.minRating) {
                    Text("Будь-який").tag(0)
                    ForEach(1...5, id: \.self) { r in
                        Text(String(repeating: "★", count: r) + (r < 5 ? " і вище" : "")).tag(r)
                    }
                }
                .pickerStyle(.inline)
                Picker("Мітка", selection: $lib.labelFilter) {
                    Text("Будь-яка").tag(ColorLabel?.none)
                    ForEach(ColorLabel.allCases) { l in
                        Text(l.title).tag(Optional(l))
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Button("Скинути фільтри") { lib.resetFilters() }
            } label: {
                Label("Фільтр", systemImage: lib.filterActive
                      ? "line.3.horizontal.decrease.circle.fill"
                      : "line.3.horizontal.decrease.circle")
            }
            .help("Фільтр за позначками, рейтингом, міткою")

            HStack(spacing: 4) {
                Image(systemName: "photo").font(.system(size: 9))
                Slider(value: $lib.thumbSize, in: 90...420)
                    .frame(width: 110)
                Image(systemName: "photo").font(.system(size: 14))
            }
            .foregroundStyle(.secondary)
            .help("Розмір мініатюр")

            Menu {
                Button("Копіювати позначені в папку…") { lib.transfer(taggedOnly: true, move: false) }
                Button("Перемістити позначені в папку…") { lib.transfer(taggedOnly: true, move: true) }
                Button("Копіювати вибрані в папку…") { lib.transfer(taggedOnly: false, move: false) }
                Divider()
                Button("Експорт (JPEG / HEIC / PNG / TIFF)…") { lib.showExport = true }
                Button("Метадані: підпис, ключові слова…") { lib.metadataTargets = lib.targetItems }
                Divider()
                Button("Вибрати всі (⌘A)") { lib.selectAll() }
                Button("Вибрати позначені") { lib.selectTagged() }
                Button("Інвертувати вибір") { lib.invertSelection() }
                Button("Зняти всі позначки") { lib.clearAllTags() }
            } label: {
                Label("Дії", systemImage: "ellipsis.circle")
            }
            .disabled(lib.folderURL == nil)

            Button { lib.showInfo.toggle() } label: {
                Label("Інформація", systemImage: "sidebar.right")
            }
            .help("Панель інформації (I)")
        }
    }
}

// MARK: - Порожні стани

struct WelcomeView: View {
    @EnvironmentObject var lib: Library

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.stack")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(.secondary)
            Text("PhotoSort")
                .font(.largeTitle.weight(.semibold))
            Text("Відкрийте папку з фото або перетягніть її у це вікно")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button { lib.openFolderPanel() } label: {
                    Label("Відкрити папку", systemImage: "folder")
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                Button { lib.showIngest = true } label: {
                    Label("Імпорт з карти пам'яті", systemImage: "sdcard")
                }
                .controlSize(.large)
            }
            ShortcutsHelp()
                .padding(.top, 16)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EmptyStateView: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text(lib.items.isEmpty ? "У папці немає фотографій" : "Жодне фото не відповідає фільтру")
                .font(.title3)
            if !lib.items.isEmpty {
                Button("Скинути фільтри") { lib.resetFilters() }
            } else if !lib.includeSubfolders {
                Button("Шукати в підпапках") { lib.includeSubfolders = true; lib.reload() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ShortcutsHelp: View {
    private let rows: [(String, String)] = [
        ("← → ↑ ↓", "навігація"),
        ("Пробіл / Return", "великий перегляд"),
        ("0 – 5", "рейтинг (зірки)"),
        ("6 7 8 9", "мітка: червона, жовта, зелена, синя"),
        ("T", "позначити / зняти позначку"),
        ("Z", "100% у перегляді (перевірка різкості)"),
        ("I", "панель інформації"),
        ("⌘⌫", "у Кошик"),
        ("⇧ + стрілки, ⌘-клік", "вибір кількох фото")
    ]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
            ForEach(rows.indices, id: \.self) { i in
                let row = rows[i]
                GridRow {
                    Text(row.0)
                        .font(.system(.callout, design: .monospaced).weight(.medium))
                        .gridColumnAlignment(.trailing)
                    Text(row.1).foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

// MARK: - Рядок стану

struct StatusBar: View {
    @EnvironmentObject var lib: Library

    var body: some View {
        HStack(spacing: 14) {
            if lib.folderURL != nil {
                Text("Фото: \(lib.visible.count)" + (lib.visible.count != lib.items.count ? " з \(lib.items.count)" : ""))
                Text("Вибрано: \(lib.selection.count)")
                Label("\(lib.taggedCount)", systemImage: "checkmark.square.fill")
                    .help("Позначено")
            }
            Spacer()
            if let msg = lib.statusMessage {
                Text(msg).foregroundStyle(.primary)
            }
            if let text = lib.loadingText {
                ProgressView().controlSize(.small)
                Text(text)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }
}
