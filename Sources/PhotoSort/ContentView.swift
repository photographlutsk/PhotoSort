import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var lib: Library
    @LocalState var keyMonitor = KeyMonitor(); @LocalState var dropTargeted = false
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if lib.showSidebar && !(lib.isFullscreen && lib.showPreview) { SidebarView().frame(width: 245); Divider() }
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
                if lib.showInfo && !(lib.isFullscreen && lib.showPreview) { Divider(); InfoPanel().frame(width: 290) }
            }
            if !(lib.isFullscreen && lib.showPreview) {
                Divider(); StatusBar()
            }
        }
        .toolbar { MainToolbar(lib: lib) }
        .toolbar(lib.isFullscreen && lib.showPreview ? .hidden : .visible)
        .tint(lib.theme.accent)
        .preferredColorScheme(lib.theme.colorScheme)
        .searchable(text: $lib.searchText, placement: .toolbar, prompt: tr("Ім'я, ключові слова, камера", "Name, keywords, camera"))
        .navigationTitle(lib.folderURL?.lastPathComponent ?? "PhotoSort")
        .navigationSubtitle(lib.folderURL.map { $0.deletingLastPathComponent().path } ?? "")
        .onAppear {
            ImageLoader.updateScreenScale()
            lib.theme.applySystemAppearance()
            AppLanguage.applySystemMenuLanguage(lib.language)
            let library = lib
            keyMonitor.start { [weak library] e in library?.handleKey(e) ?? false }
            keyMonitor.startMagnify { [weak library] delta in library?.handleMagnify(delta) ?? false }
            keyMonitor.startMouseMove { [weak library] e in library?.handleFullscreenMouseMove(e) }
            lib.restoreLastFolder()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in
            lib.handleWindowFullscreenChange(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            lib.handleWindowFullscreenChange(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in
            lib.handleWindowFullscreenChange(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            lib.handleWindowFullscreenChange(false)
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
        .sheet(isPresented: $lib.showAbout) { AboutView().environmentObject(lib) }
        .sheet(isPresented: Binding(get: { lib.metadataTargets != nil }, set: { if !$0 { lib.metadataTargets = nil } })) {
            if let t = lib.metadataTargets { MetadataEditorView(targets: t) }
        }
    }
}

struct MainToolbar: ToolbarContent {
    @ObservedObject var lib: Library
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { lib.showSidebar.toggle() } label: { Label(tr("Диски й папки", "Sidebar"), systemImage: "sidebar.left") }
            Button { lib.openFolderPanel() } label: { Label(tr("Відкрити папку", "Open Folder"), systemImage: "folder") }
            Button { lib.showIngest = true } label: { Label(tr("Імпорт з карти", "Import"), systemImage: "sdcard") }
        }
        ToolbarItem(placement: .principal) {
            Picker(tr("Режим", "Mode"), selection: Binding(get: { lib.showPreview ? .preview : lib.activeTab }, set: { lib.setTab($0) })) {
                ForEach(WorkTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.icon).tag(tab)
                }
            }
            .id(lib.language)
            .pickerStyle(.segmented)
            .frame(width: 280)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: Binding(get: { lib.includeSubfolders }, set: { lib.includeSubfolders = $0; lib.reload() })) { Label(tr("Підпапки", "Subfolders"), systemImage: "square.stack.3d.down.right") }
            Menu {
                Picker(tr("Сортувати за", "Sort By"), selection: $lib.sortKey) { ForEach(SortKey.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
                Divider()
                Picker(tr("Порядок", "Order"), selection: $lib.ascending) { Text(tr("За зростанням", "Ascending")).tag(true); Text(tr("За спаданням", "Descending")).tag(false) }.pickerStyle(.inline)
            } label: { Label(tr("Сортування", "Sort"), systemImage: "arrow.up.arrow.down") }
            .id(lib.language)
            Button { lib.toggleStarFilter() } label: {
                Image(systemName: lib.ratingOnlyActive ? "star.fill" : "star")
                    .foregroundStyle(lib.ratingOnlyActive ? Color.orange : Color.primary)
            }
            .help(lib.ratingOnlyActive ? tr("Показати всі файли", "Show all files") : tr("Тільки фото з зірочками (за рейтингом)", "Only rated photos"))
            .disabled(lib.folderURL == nil)
            Menu {
                Picker(tr("Тип медіа", "Media Type"), selection: $lib.mediaFilter) { ForEach(MediaFilter.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
                Picker(tr("Позначки", "Tags"), selection: $lib.tagFilter) { ForEach(TagFilter.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
                Picker(tr("Рейтинг", "Rating"), selection: $lib.minRating) { Text(tr("Будь-який", "Any")).tag(0); ForEach(1...5, id: \.self) { r in Text(String(repeating: "★", count: r) + (r < 5 ? tr(" і вище", "+") : "")).tag(r) } }.pickerStyle(.inline)
                Picker(tr("Мітка", "Label"), selection: $lib.labelFilter) { Text(tr("Будь-яка", "Any")).tag(ColorLabel?.none); ForEach(ColorLabel.allCases) { l in Text(l.title).tag(Optional(l)) } }.pickerStyle(.inline)
                Divider(); Button(tr("Скинути фільтри", "Reset Filters")) { lib.resetFilters() }
            } label: { Label(tr("Фільтр", "Filter"), systemImage: lib.filterActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") }
            .id(lib.language)
            HStack(spacing: 4) { Image(systemName: "photo").font(.system(size: 9)); Slider(value: $lib.thumbSize, in: 90...420).frame(width: 90); Image(systemName: "photo").font(.system(size: 14)) }.foregroundStyle(.secondary)

            Button { lib.toggleFullscreen() } label: {
                Label(tr("Повний екран", "Fullscreen"), systemImage: lib.isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .help(lib.isFullscreen ? tr("Вийти з повного екрана (F)", "Exit fullscreen (F)") : tr("Перегляд на повний екран (F)", "Fullscreen preview (F)"))
            .disabled(lib.visible.isEmpty)

            Menu {
                Button(lib.isSlideshowRunning ? tr("Зупинити слайдшоу (S)", "Stop Slideshow (S)") : tr("Запустити слайдшоу (S)", "Start Slideshow (S)")) { lib.toggleSlideshow() }
                Button(tr("Слайдшоу на весь екран", "Start Fullscreen Slideshow")) { lib.startSlideshow(fullscreen: true) }
                Divider()
                ForEach([2.0, 3.0, 5.0, 8.0, 10.0], id: \.self) { sec in
                    Button { lib.slideshowInterval = sec } label: {
                        let label = "\(Int(sec)) \(tr("с", "s"))"
                        Text(abs(lib.slideshowInterval - sec) < 0.1 ? "✓ \(label)" : label)
                    }
                }
                Divider()
                Button { lib.slideshowLoop.toggle() } label: {
                    Text(lib.slideshowLoop ? tr("✓ Повторювати по колу", "✓ Loop Slideshow") : tr("Повторювати по колу", "Loop Slideshow"))
                }
                Divider()
                Menu(tr("Перехід", "Transition")) {
                    ForEach(SlideshowTransition.allCases) { t in
                        Button { lib.slideshowTransition = t } label: {
                            Text(lib.slideshowTransition == t ? "✓ \(t.title)" : t.title)
                        }
                    }
                }
                Menu(tr("Час переходу", "Transition Duration")) {
                    ForEach([0.2, 0.4, 0.65, 1.0, 1.5, 2.0, 3.0], id: \.self) { d in
                        Button { lib.slideshowTransitionDuration = d } label: {
                            let label = "\(d.formatted(.number.precision(.fractionLength(0...2)))) \(tr("с", "s"))"
                            Text(abs(lib.slideshowTransitionDuration - d) < 0.05 ? "✓ \(label)" : label)
                        }
                    }
                }
            } label: {
                Label(tr("Слайдшоу", "Slideshow"), systemImage: lib.isSlideshowRunning ? "pause.circle.fill" : "play.circle")
            }
            .id(lib.language)
            .help(tr("Слайдшоу (S)", "Slideshow (S)"))
            .disabled(lib.visible.isEmpty)

            Menu {
                Button(tr("Повернути ліворуч 90° ([)", "Rotate Left 90° ([)")) { lib.rotate(by: -90) }.disabled(lib.targetItems.isEmpty)
                Button(tr("Повернути праворуч 90° (])", "Rotate Right 90° (])")) { lib.rotate(by: 90) }.disabled(lib.targetItems.isEmpty)
                Button(tr("Повернути на 180°", "Rotate 180°")) { lib.rotate(by: 180) }.disabled(lib.targetItems.isEmpty)
                Button(tr("Скинути поворот", "Reset Rotation")) { lib.resetRotation() }.disabled(lib.targetItems.isEmpty)
                Divider()
                Button(tr("Автоповорот вибраних (⌥R)", "Auto-Orient Selected (⌥R)")) { lib.autoOrient() }.disabled(lib.targetItems.isEmpty)
                Button(tr("Автоповорот усієї папки", "Auto-Orient Whole Folder")) { lib.autoOrient(allInFolder: true) }.disabled(lib.items.isEmpty)
                Divider()
                Toggle(tr("Автоаналіз при відкритті папки", "Auto-analyze on folder open"), isOn: $lib.autoOrientOnOpen)
            } label: {
                Label(tr("Поворот", "Rotate"), systemImage: "rotate.right")
            }
            .id(lib.language)
            .help(tr("Поворот і автоматичний аналіз орієнтації фото", "Rotate and auto-orient photos"))
            .disabled(lib.folderURL == nil)

            Menu {
                Button(tr("Вибрати всі позначені (\(lib.taggedCount))", "Select All Tagged (\(lib.taggedCount))")) { lib.selectTagged() }.disabled(lib.taggedCount == 0)
                Button(tr("Копіювати позначені в папку…", "Copy Tagged to Folder…")) { lib.transfer(taggedOnly: true, move: false) }.disabled(lib.taggedCount == 0)
                Button(tr("Перемістити позначені в папку…", "Move Tagged to Folder…")) { lib.transfer(taggedOnly: true, move: true) }.disabled(lib.taggedCount == 0)
                Button(tr("Нова папка з позначених…", "New Folder from Tagged…")) { lib.newFolderFromSelection(taggedOnly: true) }.disabled(lib.taggedCount == 0)
                Divider()
                Button(tr("Копіювати у буфер (⌘C)", "Copy to Clipboard (⌘C)")) { lib.copyToClipboard() }.disabled(lib.targetItems.isEmpty)
                Button(tr("Копіювати вибрані в папку…", "Copy Selected to Folder…")) { lib.transfer(taggedOnly: false, move: false) }.disabled(lib.targetItems.isEmpty)
                Button(tr("Перемістити вибрані в папку…", "Move Selected to Folder…")) { lib.transfer(taggedOnly: false, move: true) }.disabled(lib.targetItems.isEmpty)
                Button(tr("Нова папка з вибраних…", "New Folder from Selected…")) { lib.newFolderFromSelection(taggedOnly: false) }.disabled(lib.targetItems.isEmpty)
                Divider()
                Button(tr("Експорт…", "Export…")) { lib.showExport = true }
                Button(tr("Метадані…", "Metadata…")) { lib.metadataTargets = lib.targetItems }.disabled(lib.targetItems.isEmpty)
                Button(tr("Гарячі клавіші…", "Keyboard Shortcuts…")) { lib.showShortcuts = true }
                Divider()
                Button(tr("Вибрати всі (⌘A)", "Select All (⌘A)")) { lib.selectAll() }
                Button(tr("Інвертувати вибір", "Invert Selection")) { lib.invertSelection() }
                Button(tr("Зняти всі позначки (\(lib.taggedCount))", "Clear All Tags (\(lib.taggedCount))")) { lib.clearAllTags() }.disabled(lib.taggedCount == 0)
            } label: { Label(tr("Дії", "Actions"), systemImage: "ellipsis.circle") }
            .id(lib.language)
            .disabled(lib.folderURL == nil)

            Button { lib.showShortcuts = true } label: {
                Label(tr("Клавіатура", "Shortcuts"), systemImage: "keyboard")
            }
            .help(tr("Налаштування гарячих клавіш (⌘,)", "Customize keyboard shortcuts (⌘,)"))

            Menu {
                ForEach(AppTheme.allCases) { t in
                    Button { lib.theme = t } label: {
                        Text(lib.theme == t ? "✓ \(t.title)" : t.title)
                    }
                }
            } label: {
                Label(tr("Тема", "Theme"), systemImage: "paintpalette")
            }
            .id(lib.language)
            .help(tr("Вибір теми оформлення", "Choose theme"))

            Menu {
                ForEach(AppLanguage.allCases) { lang in
                    Button { lib.language = lang } label: {
                        Text(lib.language == lang ? "✓ \(lang.title)" : lang.title)
                    }
                }
            } label: {
                Label(lib.language.shortCode, systemImage: "globe")
            }
            .id(lib.language)
            .help(tr("Мова інтерфейсу (Українська / English)", "Interface language (Ukrainian / English)"))

            Button { lib.showSharePopover.toggle() } label: {
                Label(tr("Поділитися", "Share"), systemImage: "paperplane")
            }
            .disabled(lib.folderURL == nil)
            .popover(isPresented: $lib.showSharePopover, arrowEdge: .bottom) {
                SharePopoverView(isPresented: $lib.showSharePopover)
                    .environmentObject(lib)
            }
            .help(tr("Поділитися через AirDrop, Повідомлення, Пошту…", "Share via AirDrop, Messages, Mail…"))

            Button { lib.showInfo.toggle() } label: { Label(tr("Інформація", "Inspector"), systemImage: "sidebar.right") }
        }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.stack").font(.system(size: 64, weight: .light)).foregroundStyle(.secondary)
            Text("PhotoSort").font(.largeTitle.weight(.semibold))
            Text(tr("Оберіть диск чи папку зліва або перетягніть папку у це вікно", "Choose a drive or folder on the left, or drag a folder into this window")).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button { lib.openFolderPanel() } label: { Label(tr("Відкрити папку", "Open Folder"), systemImage: "folder") }.controlSize(.large).buttonStyle(.borderedProminent)
                Button { lib.showIngest = true } label: { Label(tr("Імпорт з карти пам'яті", "Import from Memory Card"), systemImage: "sdcard") }.controlSize(.large)
            }
            Text(tr("Автор програми: \(AppLanguage.authorUK)", "Author: \(AppLanguage.authorEN)"))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, 8)
        }.padding(40).frame(maxWidth: .infinity, maxHeight: .infinity).background(lib.theme.gridBackground)
    }
}

struct AboutView: View {
    @EnvironmentObject var lib: Library
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 12) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon).resizable().frame(width: 72, height: 72)
            } else {
                Image(systemName: "photo.stack").font(.system(size: 56)).foregroundStyle(lib.theme.accent)
            }
            Text("PhotoSort").font(.title2.bold())
            Text(tr("Версія 1.2.0", "Version 1.2.0")).font(.callout).foregroundStyle(.secondary)
            Divider().padding(.vertical, 2)
            Text(tr("Автор програми: \(AppLanguage.authorUK)", "Author: \(AppLanguage.authorEN)"))
                .font(.body.weight(.semibold))
            Text("© 2026 \(AppLanguage.author)")
                .font(.caption).foregroundStyle(.secondary)
            Button(tr("Закрити", "Close")) { dismiss() }
                .keyboardShortcut(.defaultAction)
                .padding(.top, 6)
        }
        .padding(24)
        .frame(width: 340)
    }
}

struct EmptyStateView: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: lib.accessError != nil ? "lock.shield" : "photo.on.rectangle.angled").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary)
            if let err = lib.accessError {
                Text(tr("Немає доступу до папки", "No Access to Folder")).font(.title3); Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                Button(tr("Відкрити налаштування доступу", "Open Privacy Settings")) { lib.openPrivacySettings() }.buttonStyle(.borderedProminent)
            } else {
                Text(lib.items.isEmpty ? tr("У папці немає фото чи відео", "No photos or videos in this folder") : tr("Жоден файл не відповідає фільтру", "No files match the current filter")).font(.title3)
                if !lib.items.isEmpty { Button(tr("Скинути фільтри", "Reset Filters")) { lib.resetFilters() } }
                else if !lib.includeSubfolders { Button(tr("Шукати в підпапках", "Search Subfolders")) { lib.includeSubfolders = true; lib.reload() } }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(lib.theme.gridBackground)
    }
}

struct StatusBar: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        HStack(spacing: 10) {
            if lib.folderURL != nil {
                Text(tr("Файлів: \(lib.visible.count)", "Files: \(lib.visible.count)") + (lib.visible.count != lib.items.count ? tr(" з \(lib.items.count)", " of \(lib.items.count)") : ""))
                if lib.videoCount > 0 {
                    Text(tr("Відео: \(lib.videoCount)", "Videos: \(lib.videoCount)"))
                }
                Text(tr("Вибрано: \(lib.selection.count)", "Selected: \(lib.selection.count)"))
                if lib.taggedCount > 0 {
                    Divider().frame(height: 14)
                    Button { lib.selectTagged() } label: { Label(tr("Вибрати позначені (\(lib.taggedCount))", "Select Tagged (\(lib.taggedCount))"), systemImage: "checkmark.square.fill") }.buttonStyle(.borderedProminent).controlSize(.small).fixedSize()
                    Button(tr("Копіювати в…", "Copy to…")) { lib.transfer(taggedOnly: true, move: false) }.controlSize(.small).fixedSize()
                    Button(tr("Перемістити в…", "Move to…")) { lib.transfer(taggedOnly: true, move: true) }.controlSize(.small).fixedSize()
                    Button(tr("Нова папка…", "New Folder…")) { lib.newFolderFromSelection(taggedOnly: true) }.controlSize(.small).fixedSize()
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
