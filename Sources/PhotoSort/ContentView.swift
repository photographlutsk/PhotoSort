import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var lib: Library
    @LocalState var keyMonitor = KeyMonitor(); @LocalState var dropTargeted = false
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if lib.showSidebar { SidebarView().frame(width: 245); Divider() }
                ZStack {
                    lib.theme.gridBackground.ignoresSafeArea()
                    if lib.folderURL == nil { WelcomeView() }
                    else if lib.visible.isEmpty && lib.loadingText == nil { EmptyStateView() }
                    else { PhotoGridView() }
                    if lib.activeTab == .convert {
                        ExportView(isEmbedded: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(lib.theme.gridBackground)
                    }
                    if lib.showPreview, lib.focusedItem != nil { PreviewView().transition(.opacity) }
                }
                .animation(.easeOut(duration: 0.12), value: lib.showPreview)
                .overlay { if dropTargeted { RoundedRectangle(cornerRadius: 12).strokeBorder(lib.theme.accent, style: StrokeStyle(lineWidth: 3, dash: [8])).padding(8) } }
                if lib.showInfo { Divider(); InfoPanel().frame(width: 290) }
            }
            Divider(); StatusBar()
        }
        .toolbar { MainToolbar(lib: lib) }
        .tint(lib.theme.accent)
        .preferredColorScheme(lib.theme.colorScheme)
        .searchable(text: $lib.searchText, placement: .toolbar, prompt: "Ім'я, ключові слова, камера")
        .navigationTitle(lib.folderURL?.lastPathComponent ?? "PhotoSort")
        .navigationSubtitle(lib.folderURL.map { $0.deletingLastPathComponent().path } ?? "")
        .onAppear {
            ImageLoader.updateScreenScale()
            lib.theme.applySystemAppearance()
            let library = lib
            keyMonitor.start { [weak library] e in library?.handleKey(e) ?? false }
            keyMonitor.startMagnify { [weak library] delta in library?.handleMagnify(delta) ?? false }
            lib.restoreLastFolder()
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            guard let p = providers.first else { return false }; let library = lib
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let u: URL? = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) } ?? (item as? URL) ?? (item as? NSURL).map { $0 as URL }
                guard let url = u else { return }
                var isDir: ObjCBool = false; _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
                let folder = isDir.boolValue ? url : url.deletingLastPathComponent()
                DispatchQueue.main.async { library.open(folder: folder) }
            }
            return true
        }
        .sheet(isPresented: $lib.showIngest) { IngestView() }
        .sheet(isPresented: $lib.showExport) { ExportView(isEmbedded: false) }
        .sheet(isPresented: $lib.showShortcuts) { ShortcutsSettingsView(shortcuts: lib.shortcuts) }
        .sheet(isPresented: Binding(get: { lib.metadataTargets != nil }, set: { if !$0 { lib.metadataTargets = nil } })) {
            if let t = lib.metadataTargets { MetadataEditorView(targets: t) }
        }
    }
}

struct MainToolbar: ToolbarContent {
    @ObservedObject var lib: Library
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { lib.showSidebar.toggle() } label: { Label("Диски й папки", systemImage: "sidebar.left") }
            Button { lib.openFolderPanel() } label: { Label("Відкрити папку", systemImage: "folder") }
            Button { lib.showIngest = true } label: { Label("Імпорт з карти", systemImage: "sdcard") }
        }
        ToolbarItem(placement: .principal) {
            Picker("Режим", selection: Binding(get: { lib.showPreview ? .preview : lib.activeTab }, set: { lib.setTab($0) })) {
                ForEach(WorkTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.icon).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 280)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: Binding(get: { lib.includeSubfolders }, set: { lib.includeSubfolders = $0; lib.reload() })) { Label("Підпапки", systemImage: "square.stack.3d.down.right") }
            Menu {
                Picker("Сортувати за", selection: $lib.sortKey) { ForEach(SortKey.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
                Divider()
                Picker("Порядок", selection: $lib.ascending) { Text("За зростанням").tag(true); Text("За спаданням").tag(false) }.pickerStyle(.inline)
            } label: { Label("Сортування", systemImage: "arrow.up.arrow.down") }
            Button { lib.toggleStarFilter() } label: {
                Image(systemName: lib.ratingOnlyActive ? "star.fill" : "star")
                    .foregroundStyle(lib.ratingOnlyActive ? Color.orange : Color.primary)
            }
            .help(lib.ratingOnlyActive ? "Показати всі файли" : "Тільки фото з зірочками (за рейтингом)")
            .disabled(lib.folderURL == nil)
            Menu {
                Picker("Тип медіа", selection: $lib.mediaFilter) { ForEach(MediaFilter.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
                Picker("Позначки", selection: $lib.tagFilter) { ForEach(TagFilter.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
                Picker("Рейтинг", selection: $lib.minRating) { Text("Будь-який").tag(0); ForEach(1...5, id: \.self) { r in Text(String(repeating: "★", count: r) + (r < 5 ? " і вище" : "")).tag(r) } }.pickerStyle(.inline)
                Picker("Мітка", selection: $lib.labelFilter) { Text("Будь-яка").tag(ColorLabel?.none); ForEach(ColorLabel.allCases) { l in Text(l.title).tag(Optional(l)) } }.pickerStyle(.inline)
                Divider(); Button("Скинути фільтри") { lib.resetFilters() }
            } label: { Label("Фільтр", systemImage: lib.filterActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") }
            HStack(spacing: 4) { Image(systemName: "photo").font(.system(size: 9)); Slider(value: $lib.thumbSize, in: 90...420).frame(width: 90); Image(systemName: "photo").font(.system(size: 14)) }.foregroundStyle(.secondary)

            Menu {
                Button("Повернути ліворуч 90° ([)") { lib.rotate(by: -90) }.disabled(lib.targetItems.isEmpty)
                Button("Повернути праворуч 90° (])") { lib.rotate(by: 90) }.disabled(lib.targetItems.isEmpty)
                Button("Повернути на 180°") { lib.rotate(by: 180) }.disabled(lib.targetItems.isEmpty)
                Button("Скинути поворот") { lib.resetRotation() }.disabled(lib.targetItems.isEmpty)
                Divider()
                Button("Автоповорот вибраних (⌥R)") { lib.autoOrient() }.disabled(lib.targetItems.isEmpty)
                Button("Автоповорот усієї папки") { lib.autoOrient(allInFolder: true) }.disabled(lib.items.isEmpty)
                Divider()
                Toggle("Автоаналіз при відкритті папки", isOn: $lib.autoOrientOnOpen)
            } label: {
                Label("Поворот", systemImage: "rotate.right")
            }
            .help("Поворот і автоматичний аналіз орієнтації фото")
            .disabled(lib.folderURL == nil)

            Menu {
                Button("Вибрати всі позначені (\(lib.taggedCount))") { lib.selectTagged() }.disabled(lib.taggedCount == 0)
                Button("Копіювати позначені в папку…") { lib.transfer(taggedOnly: true, move: false) }.disabled(lib.taggedCount == 0)
                Button("Перемістити позначені в папку…") { lib.transfer(taggedOnly: true, move: true) }.disabled(lib.taggedCount == 0)
                Button("Нова папка з позначених…") { lib.newFolderFromSelection(taggedOnly: true, move: false) }.disabled(lib.taggedCount == 0)
                Divider()
                Button("Копіювати у буфер (⌘C)") { lib.copyToClipboard() }.disabled(lib.targetItems.isEmpty)
                Button("Копіювати вибрані в папку…") { lib.transfer(taggedOnly: false, move: false) }.disabled(lib.targetItems.isEmpty)
                Button("Перемістити вибрані в папку…") { lib.transfer(taggedOnly: false, move: true) }.disabled(lib.targetItems.isEmpty)
                Button("Нова папка з вибраних…") { lib.newFolderFromSelection(taggedOnly: false, move: false) }.disabled(lib.targetItems.isEmpty)
                Divider()
                Button("Експорт…") { lib.showExport = true }
                Button("Метадані…") { lib.metadataTargets = lib.targetItems }.disabled(lib.targetItems.isEmpty)
                Divider()
                Button("Вибрати всі (⌘A)") { lib.selectAll() }
                Button("Інвертувати вибір") { lib.invertSelection() }
                Button("Зняти всі позначки (\(lib.taggedCount))") { lib.clearAllTags() }.disabled(lib.taggedCount == 0)
            } label: { Label("Дії", systemImage: "ellipsis.circle") }.disabled(lib.folderURL == nil)

            Menu {
                ForEach(AppTheme.allCases) { t in
                    Button { lib.theme = t } label: {
                        Text(lib.theme == t ? "✓ \(t.title)" : t.title)
                    }
                }
            } label: {
                Label("Тема", systemImage: "paintpalette")
            }
            .help("Вибір теми оформлення")

            Button { lib.showSharePopover.toggle() } label: {
                Label("Поділитися", systemImage: "paperplane")
            }
            .disabled(lib.folderURL == nil)
            .popover(isPresented: $lib.showSharePopover, arrowEdge: .bottom) {
                SharePopoverView(isPresented: $lib.showSharePopover)
                    .environmentObject(lib)
            }
            .help("Поділитися через AirDrop, Повідомлення, Пошту…")

            Button { lib.showInfo.toggle() } label: { Label("Інформація", systemImage: "sidebar.right") }
        }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.stack").font(.system(size: 64, weight: .light)).foregroundStyle(.secondary)
            Text("PhotoSort").font(.largeTitle.weight(.semibold))
            Text("Оберіть диск чи папку зліва або перетягніть папку у це вікно").foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button { lib.openFolderPanel() } label: { Label("Відкрити папку", systemImage: "folder") }.controlSize(.large).buttonStyle(.borderedProminent)
                Button { lib.showIngest = true } label: { Label("Імпорт з карти пам'яті", systemImage: "sdcard") }.controlSize(.large)
            }
        }.padding(40).frame(maxWidth: .infinity, maxHeight: .infinity).background(lib.theme.gridBackground)
    }
}

struct EmptyStateView: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: lib.accessError != nil ? "lock.shield" : "photo.on.rectangle.angled").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary)
            if let err = lib.accessError {
                Text("Немає доступу до папки").font(.title3); Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                Button("Відкрити налаштування доступу") { lib.openPrivacySettings() }.buttonStyle(.borderedProminent)
            } else {
                Text(lib.items.isEmpty ? "У папці немає фото чи відео" : "Жоден файл не відповідає фільтру").font(.title3)
                if !lib.items.isEmpty { Button("Скинути фільтри") { lib.resetFilters() } }
                else if !lib.includeSubfolders { Button("Шукати в підпапках") { lib.includeSubfolders = true; lib.reload() } }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(lib.theme.gridBackground)
    }
}

struct StatusBar: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        HStack(spacing: 10) {
            if lib.folderURL != nil {
                Text("Файлів: \(lib.visible.count)" + (lib.visible.count != lib.items.count ? " з \(lib.items.count)" : ""))
                if lib.videoCount > 0 {
                    Text("Відео: \(lib.videoCount)")
                }
                Text("Вибрано: \(lib.selection.count)")
                if lib.taggedCount > 0 {
                    Divider().frame(height: 14)
                    Button { lib.selectTagged() } label: { Label("Вибрати позначені (\(lib.taggedCount))", systemImage: "checkmark.square.fill") }.buttonStyle(.borderedProminent).controlSize(.small).fixedSize()
                    Button("Копіювати в…") { lib.transfer(taggedOnly: true, move: false) }.controlSize(.small).fixedSize()
                    Button("Перемістити в…") { lib.transfer(taggedOnly: true, move: true) }.controlSize(.small).fixedSize()
                    Button("Нова папка…") { lib.newFolderFromSelection(taggedOnly: true, move: false) }.controlSize(.small).fixedSize()
                }
            }
            Spacer(minLength: 8)
            if let msg = lib.statusMessage { Text(msg).foregroundStyle(.primary).lineLimit(1).truncationMode(.tail) }
            if let frac = lib.progressFraction {
                HStack(spacing: 8) {
                    ProgressView(value: min(max(frac, 0), 1))
                        .progressViewStyle(.linear)
                        .frame(width: 150)
                    Text("\(Int((min(max(frac, 0), 1) * 100).rounded()))%")
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.primary)
                    if let text = lib.loadingText {
                        Text(text).lineLimit(1).truncationMode(.tail)
                    }
                }
            } else if let text = lib.loadingText {
                ProgressView().controlSize(.small)
                Text(text).lineLimit(1)
            }
        }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 5).background(lib.theme.sidebarBackground)
    }
}
