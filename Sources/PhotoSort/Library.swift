enum SlideshowTransition: String, CaseIterable, Identifiable {
    case fade, slide, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fade: return tr("Плавне згасання", "Smooth Crossfade")
        case .slide: return tr("Плавний зсув", "Smooth Slide")
        case .none: return tr("Без ефекту", "None")
        }
    }
}

enum WorkTab: String, CaseIterable, Identifiable {
    case grid, preview, convert
    var id: String { rawValue }
    var title: String {
        switch self {
        case .grid: return tr("Сітка", "Grid")
        case .preview: return tr("Перегляд", "Preview")
        case .convert: return tr("Конвертер", "Convert")
        }
    }
    var icon: String {
        switch self {
        case .grid: return "square.grid.2x2"
        case .preview: return "photo"
        case .convert: return "arrow.triangle.2.circlepath"
        }
    }
}

import SwiftUI
import AppKit
import UniformTypeIdentifiers

final class ZoomDisplayState: ObservableObject {
    @Published var scale: Double = 1.0
    @Published var zoomed: Bool = false
}

final class Library: ObservableObject {
    @Published var folderURL: URL?
    @Published private(set) var items: [PhotoItem] = []
    @Published private(set) var visible: [PhotoItem] = []
    @Published var includeSubfolders = false
    @Published var accessError: String? = nil

    @Published var sortKey: SortKey = .captureDate {
        didSet {
            guard !suppressRefresh else { return }
            if sortKey == .rating {
                suppressRefresh = true
                ascending = false
                suppressRefresh = false
            }
            refresh()
        }
    }
    @Published var ascending = true { didSet { if !suppressRefresh { refresh() } } }
    @Published var tagFilter: TagFilter = .all { didSet { if !suppressRefresh { refresh() } } }
    @Published var mediaFilter: MediaFilter = .all { didSet { if !suppressRefresh { refresh() } } }
    @Published var minRating = 0 {
        didSet {
            guard !suppressRefresh else { return }
            if minRating > 0 {
                suppressRefresh = true
                exactRating = nil
                sortKey = .rating
                ascending = false
                suppressRefresh = false
            } else if exactRating == nil && sortKey == .rating {
                suppressRefresh = true
                sortKey = .captureDate
                ascending = true
                suppressRefresh = false
            }
            refresh()
        }
    }
    @Published var exactRating: Int? = nil {
        didSet {
            guard !suppressRefresh else { return }
            if exactRating != nil {
                suppressRefresh = true
                minRating = 0
                sortKey = .rating
                ascending = false
                suppressRefresh = false
            } else if minRating == 0 && sortKey == .rating {
                suppressRefresh = true
                sortKey = .captureDate
                ascending = true
                suppressRefresh = false
            }
            refresh()
        }
    }
    @Published var labelFilter: ColorLabel? = nil { didSet { if !suppressRefresh { refresh() } } }
    @Published var searchText = "" { didSet { if !suppressRefresh { refresh() } } }

    @Published var selection: Set<URL> = []
    @Published var focusID: URL?
    private var anchorID: URL?

    @Published var thumbSize: Double = UserDefaults.standard.object(forKey: "thumbSize") as? Double ?? 170 {
        didSet { UserDefaults.standard.set(thumbSize, forKey: "thumbSize") }
    }
    @Published var showSidebar = true
    @Published var showPreview = false {
        didSet {
            if !showPreview {
                stopSlideshow()
                zoomed = false
                zoomScale = 1.0
                if activeTab == .preview { activeTab = .grid }
            }
        }
    }
    @Published var isFullscreen = false
    @Published var fullscreenHUDVisible = false
    @Published var isSlideshowRunning = false
    @Published var slideshowInterval: Double = UserDefaults.standard.object(forKey: "slideshowInterval") as? Double ?? 3.0 {
        didSet {
            let clamped = max(1.0, min(60.0, slideshowInterval))
            if clamped != slideshowInterval { slideshowInterval = clamped; return }
            UserDefaults.standard.set(slideshowInterval, forKey: "slideshowInterval")
            if isSlideshowRunning { restartSlideshowTimer() }
        }
    }
    @Published var slideshowLoop: Bool = UserDefaults.standard.object(forKey: "slideshowLoop") as? Bool ?? true {
        didSet { UserDefaults.standard.set(slideshowLoop, forKey: "slideshowLoop") }
    }
    @Published var slideshowTransition: SlideshowTransition = SlideshowTransition(rawValue: UserDefaults.standard.string(forKey: "slideshowTransition") ?? "") ?? .fade {
        didSet { UserDefaults.standard.set(slideshowTransition.rawValue, forKey: "slideshowTransition") }
    }
    @Published var slideshowTransitionDuration: Double = UserDefaults.standard.object(forKey: "slideshowTransitionDuration") as? Double ?? 0.65 {
        didSet {
            let clamped = max(0.15, min(3.0, slideshowTransitionDuration))
            if clamped != slideshowTransitionDuration { slideshowTransitionDuration = clamped; return }
            UserDefaults.standard.set(slideshowTransitionDuration, forKey: "slideshowTransitionDuration")
        }
    }
    @Published var language: AppLanguage = AppLanguage.current {
        willSet {
            AppLanguage.current = newValue
        }
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "appLanguage")
            AppLanguage.applySystemMenuLanguage(language)
            objectWillChange.send()
        }
    }
    @Published var showAbout = false
    @Published var zoomed = false {
        didSet {
            if zoomDisplay.zoomed != zoomed { zoomDisplay.zoomed = zoomed }
        }
    }
    let zoomDisplay = ZoomDisplayState()
    var zoomScale: Double = 1.0 {
        didSet {
            if abs(zoomDisplay.scale - zoomScale) > 0.004 { zoomDisplay.scale = zoomScale }
        }
    }
    @Published var zoomCommandVersion: Int = 0
    @Published var activeTab: WorkTab = WorkTab(rawValue: UserDefaults.standard.string(forKey: "lastTab") ?? "") ?? .grid {
        didSet { UserDefaults.standard.set(activeTab.rawValue, forKey: "lastTab") }
    }
    @Published var showInfo = true

    @Published var theme: AppTheme = AppTheme(rawValue: UserDefaults.standard.string(forKey: "appTheme") ?? "") ?? .graphite {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: "appTheme")
            theme.applySystemAppearance()
        }
    }
    @Published var folderColors: [String: String] = UserDefaults.standard.dictionary(forKey: "folderColors") as? [String: String] ?? [:]

    @Published var autoOrientOnOpen: Bool = UserDefaults.standard.bool(forKey: "autoOrientOnOpen") {
        didSet { UserDefaults.standard.set(autoOrientOnOpen, forKey: "autoOrientOnOpen") }
    }

    @Published var showIngest = false
    @Published var showExport = false
    @Published var showShortcuts = false
    @Published var showSharePopover = false
    let shortcuts = ShortcutsStore()
    @Published var metadataTargets: [PhotoItem]? = nil
    @Published var loadingText: String?
    @Published var progressFraction: Double? = nil
    @Published var statusMessage: String?
    @Published var busy = false

    @Published var folderTreeVersion = 0
    @Published var expandFolderURL: URL? = nil
    @Published var refreshToken = 0

    var draggedURLs: [URL] = []
    var columns = 1
    private var loadTask: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?
    private var slideshowTask: Task<Void, Never>?
    private var fullscreenHUDTask: Task<Void, Never>?
    private var isHoveringFullscreenHUD = false
    private var savedPanelsBeforeFullscreen: (sidebar: Bool, info: Bool)? = nil
    private var dirtyAnnotations = Set<URL>()
    private var suppressRefresh = false

    init() {
        theme.applySystemAppearance()
        AppLanguage.applySystemMenuLanguage(language)
    }

    func folderColor(for url: URL) -> FolderTagColor {
        FolderTagColor(rawValue: folderColors[url.standardizedFileURL.path] ?? "") ?? .none
    }
    func setFolderColor(_ color: FolderTagColor, for url: URL) {
        let k = url.standardizedFileURL.path
        if color == .none { folderColors.removeValue(forKey: k) } else { folderColors[k] = color.rawValue }
        UserDefaults.standard.set(folderColors, forKey: "folderColors")
    }

    var ratingOnlyActive: Bool { minRating > 0 || exactRating != nil || sortKey == .rating }
    var filterActive: Bool { tagFilter != .all || mediaFilter != .all || minRating > 0 || exactRating != nil || labelFilter != nil || sortKey == .rating }
    var taggedItems: [PhotoItem] { items.filter { $0.ann.tagged } }
    var taggedCount: Int { items.reduce(0) { $0 + ($1.ann.tagged ? 1 : 0) } }
    var ratedItems: [PhotoItem] { items.filter { $0.ann.rating > 0 } }
    var ratedCount: Int { items.reduce(0) { $0 + ($1.ann.rating > 0 ? 1 : 0) } }
    func ratedCount(exact r: Int) -> Int { items.reduce(0) { $0 + ($1.ann.rating == r ? 1 : 0) } }
    var videoCount: Int { items.reduce(0) { $0 + ($1.isVideo ? 1 : 0) } }
    var focusedItem: PhotoItem? { focusID.flatMap { id in visible.first { $0.id == id } } }
    var focusedIndex: Int? { focusID.flatMap { id in visible.firstIndex { $0.id == id } } }
    var targetItems: [PhotoItem] {
        if showPreview, let f = focusedItem { return [f] }
        if !selection.isEmpty { return visible.filter { selection.contains($0.id) } }
        if let f = focusedItem { return [f] }
        return []
    }
    func contextTargets(_ item: PhotoItem) -> [PhotoItem] {
        selection.contains(item.id) ? visible.filter { selection.contains($0.id) } : [item]
    }

    func openFolderPanel() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.prompt = tr("Відкрити", "Open"); p.message = tr("Виберіть папку з фотографіями або відео", "Select a folder with photos or videos")
        if p.runModal() == .OK, let u = p.url { open(folder: u) }
    }
    func reload() {
        ThumbnailCache.shared.clear(); PreviewCache.shared.clear()
        refreshToken += 1; folderTreeVersion += 1
        if let f = folderURL { open(folder: f) }
    }
    func restoreLastFolder() {
        guard folderURL == nil, let path = UserDefaults.standard.string(forKey: "lastFolder") else { return }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue { open(folder: URL(fileURLWithPath: path)) }
    }

    func open(folder: URL) {
        stopSlideshow()
        loadTask?.cancel(); ThumbnailCache.shared.clear(); PreviewCache.shared.clear()
        folderURL = folder; accessError = nil; dirtyAnnotations.removeAll()
        UserDefaults.standard.set(folder.path, forKey: "lastFolder")
        NSDocumentController.shared.noteNewRecentDocumentURL(folder)
        items = []; visible = []; selection = []; focusID = nil; anchorID = nil; showPreview = false
        loadingText = tr("Сканування папки…", "Scanning folder…")
        let recursive = includeSubfolders
        loadTask = Task { @MainActor [weak self] in
            let res: Result<[FileEntry], Error> = await Task.detached(priority: .userInitiated) { Result { try Library.scan(folder: folder, recursive: recursive) } }.value
            guard let self, !Task.isCancelled else { return }
            switch res {
            case .failure(let err):
                self.loadingText = nil; self.accessError = err.localizedDescription; self.flash(tr("Немає доступу до папки", "No access to folder"))
            case .success(let entries):
                let newItems = entries.map(PhotoItem.init(entry:))
                self.items = newItems; self.refresh()
                if let first = self.visible.first?.id { self.focusID = first; self.selection = [first]; self.anchorID = first }
                if self.activeTab == .preview { self.showPreview = self.focusedItem != nil }
                if newItems.isEmpty { self.loadingText = nil; self.flash(tr("У цій папці немає фото чи відео", "No photos or videos in this folder")); return }
                await self.loadMetadata(for: newItems)
                if !Task.isCancelled && self.autoOrientOnOpen {
                    let candidates = self.items.filter { !$0.isVideo && $0.ann.rotation == 0 }
                    if !candidates.isEmpty {
                        self.autoOrient(targets: candidates, silentIfNone: true)
                    }
                }
            }
        }
    }

    static func scan(folder: URL, recursive: Bool) throws -> [FileEntry] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let fm = FileManager.default; var urls: [URL] = []
        if recursive {
            _ = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            if let en = fm.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                while let u = en.nextObject() as? URL { urls.append(u) }
            }
        } else { urls = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) }
        var result: [FileEntry] = []; result.reserveCapacity(urls.count); let ks = Set(keys)
        for u in urls where SupportedFormats.isMedia(u) {
            guard let v = try? u.resourceValues(forKeys: ks), v.isRegularFile == true else { continue }
            result.append(FileEntry(url: u, size: Int64(v.fileSize ?? 0), modDate: v.contentModificationDate ?? .distantPast))
        }
        return result
    }

    @MainActor private func loadMetadata(for list: [PhotoItem]) async {
        let urls = list.map(\.url), total = urls.count, batch = 96; var start = 0
        while start < total {
            if Task.isCancelled { return }
            let end = min(start + batch, total); let slice = Array(urls[start..<end])
            let results = await Task.detached(priority: .utility) { () -> [(PhotoMeta, PhotoAnnotations)] in
                var out = [(PhotoMeta, PhotoAnnotations)](repeating: (PhotoMeta(), PhotoAnnotations()), count: slice.count)
                out.withUnsafeMutableBufferPointer { buf in let b = buf; DispatchQueue.concurrentPerform(iterations: slice.count) { j in b[j] = (MetadataReader.read(url: slice[j]), XMPStore.read(for: slice[j])) } }
                return out
            }.value
            if Task.isCancelled { return }
            for (k, r) in results.enumerated() {
                let item = list[start + k]; item.meta = r.0
                if !dirtyAnnotations.contains(item.url) { item.ann = r.1 }
            }
            start = end; loadingText = tr("Читання метаданих: \(start) з \(total)", "Reading metadata: \(start) of \(total)")
        }
        loadingText = nil; let kf = focusID, ks = selection; refresh()
        let ids = Set(visible.map(\.id)); selection = ks.intersection(ids)
        if let kf, ids.contains(kf) { focusID = kf }
    }

    func refresh() {
        let oldIdx = focusedIndex ?? 0; let q = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        var list = items.filter { item in
            switch mediaFilter {
            case .photos: if item.isVideo { return false }
            case .videos: if !item.isVideo { return false }
            case .all: break
            }
            switch tagFilter { case .tagged: if !item.ann.tagged { return false }; case .untagged: if item.ann.tagged { return false }; case .all: break }
            if let er = exactRating { if item.ann.rating != er { return false } }
            else {
                if sortKey == .rating && item.ann.rating == 0 { return false }
                if item.ann.rating < minRating { return false }
            }
            if let lf = labelFilter, item.ann.label != lf { return false }
            if !q.isEmpty {
                let hay = [item.name, item.ann.caption, item.ann.keywords.joined(separator: " "), item.meta?.camera ?? "", item.meta?.lens ?? "", item.meta?.videoCodec ?? ""].joined(separator: " ").lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
        list.sort(by: less); visible = list
        let ids = Set(list.map(\.id)); let pruned = selection.intersection(ids)
        if pruned != selection { selection = pruned }
        if let f = focusID, !ids.contains(f) {
            if list.isEmpty { focusID = nil }
            else { let id = list[min(oldIdx, list.count - 1)].id; focusID = id; selection = [id]; anchorID = id }
        }
    }

    private func less(_ a: PhotoItem, _ b: PhotoItem) -> Bool {
        let r: ComparisonResult
        switch sortKey {
        case .name: r = a.name.localizedStandardCompare(b.name)
        case .captureDate: r = cmp(a.sortDate, b.sortDate)
        case .modDate: r = cmp(a.modDate, b.modDate)
        case .fileSize: r = cmp(a.fileSize, b.fileSize)
        case .rating: r = cmp(a.ann.rating, b.ann.rating)
        case .label: r = cmp(a.ann.label.order, b.ann.label.order)
        case .type: r = a.ext.compare(b.ext)
        case .taggedFirst:
            if a.ann.tagged != b.ann.tagged { return ascending ? (a.ann.tagged && !b.ann.tagged) : (!a.ann.tagged && b.ann.tagged) }
            r = cmp(a.sortDate, b.sortDate)
        }
        if r == .orderedSame { let n = a.name.localizedStandardCompare(b.name); return ascending ? n == .orderedAscending : n == .orderedDescending }
        return ascending ? r == .orderedAscending : r == .orderedDescending
    }
    private func cmp<T: Comparable>(_ x: T, _ y: T) -> ComparisonResult { x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame) }
    func resetFilters() {
        suppressRefresh = true
        tagFilter = .all; mediaFilter = .all; minRating = 0; exactRating = nil; labelFilter = nil; searchText = ""
        if sortKey == .rating { sortKey = .captureDate; ascending = true }
        suppressRefresh = false
        refresh()
    }
    func toggleStarFilter() {
        suppressRefresh = true
        if ratingOnlyActive {
            minRating = 0; exactRating = nil
            if sortKey == .rating { sortKey = .captureDate; ascending = true }
        } else {
            exactRating = nil; minRating = 1; sortKey = .rating; ascending = false
        }
        suppressRefresh = false
        refresh()
    }
    func showOnlyRating(_ exact: Int? = nil) {
        suppressRefresh = true
        if let exact {
            if exactRating == exact {
                exactRating = nil; minRating = 0
                if sortKey == .rating { sortKey = .captureDate; ascending = true }
            } else {
                exactRating = exact; minRating = 0; sortKey = .rating; ascending = false
            }
        } else {
            if minRating == 1 && exactRating == nil && sortKey == .rating {
                minRating = 0; sortKey = .captureDate; ascending = true
            } else {
                exactRating = nil; minRating = 1; sortKey = .rating; ascending = false
            }
        }
        suppressRefresh = false
        refresh()
    }
    func selectByRating(_ exact: Int? = nil) {
        suppressRefresh = true
        if let exact {
            exactRating = exact; minRating = 0; sortKey = .rating; ascending = false
        } else {
            exactRating = nil; minRating = 1; sortKey = .rating; ascending = false
        }
        suppressRefresh = false
        refresh()
        let ids = Set(visible.map(\.id))
        selection = ids
        if let first = visible.first?.id { focusID = first; anchorID = first }
        showPreview = false
        if visible.isEmpty {
            flash(exact.map { tr("Немає файлів із рейтингом \($0)★", "No files rated \($0)★") } ?? tr("Немає файлів із зірочками", "No rated files"))
        } else {
            flash(exact.map { tr("Показано й вибрано \(visible.count) файлів (\($0)★)", "Showing & selected \(visible.count) files (\($0)★)") } ?? tr("Показано й вибрано за рейтингом: \(visible.count)", "Showing & selected by rating: \(visible.count)"))
        }
    }

    func click(_ item: PhotoItem) {
        let flags = NSEvent.modifierFlags
        if NSApp.currentEvent?.clickCount ?? 1 >= 2 { focusID = item.id; selection = [item.id]; anchorID = item.id; activeTab = .preview; showPreview = true; return }
        if flags.contains(.command) { if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }; focusID = item.id; anchorID = item.id }
        else if flags.contains(.shift), let anchor = anchorID { selectRange(from: anchor, to: item.id); focusID = item.id }
        else { selection = [item.id]; focusID = item.id; anchorID = item.id }
    }
    private func selectRange(from a: URL, to b: URL) {
        guard let i = visible.firstIndex(where: { $0.id == a }), let j = visible.firstIndex(where: { $0.id == b }) else { return }
        selection = Set(visible[min(i, j)...max(i, j)].map(\.id))
    }
    func moveFocus(by delta: Int, extend: Bool = false) {
        guard !visible.isEmpty else { return }
        let idx = focusedIndex.map { max(0, min(visible.count - 1, $0 + delta)) } ?? 0
        let id = visible[idx].id; focusID = id
        if extend { let a = anchorID ?? id; anchorID = a; selectRange(from: a, to: id) } else { selection = [id]; anchorID = id }
        if showPreview { PreviewCache.shared.prefetch([idx + 1, idx - 1, idx + 2].filter { visible.indices.contains($0) }.map { visible[$0].url }) }
    }

    func zoomIn() {
        if showPreview {
            if focusedItem?.isVideo == true { return }
            let base = max(1.0, zoomScale)
            zoomScale = min(8.0, (base * 1.35 * 100).rounded() / 100)
            zoomed = zoomScale > 1.01
            zoomCommandVersion += 1
        } else {
            thumbSize = min(420, thumbSize + 30)
        }
    }
    func zoomOut() {
        if showPreview {
            if focusedItem?.isVideo == true { return }
            let next = (zoomScale / 1.35 * 100).rounded() / 100
            if next <= 1.05 {
                zoomed = false
                zoomScale = 1.0
            } else {
                zoomScale = next
                zoomed = true
            }
            zoomCommandVersion += 1
        } else {
            thumbSize = max(90, thumbSize - 30)
        }
    }
    func zoomReset() {
        zoomed = false
        zoomScale = 1.0
        zoomCommandVersion += 1
    }
    func toggleZoom() {
        guard showPreview, focusedItem?.isVideo != true else { return }
        if zoomed { zoomReset() }
        else { zoomScale = 2.5; zoomed = true; zoomCommandVersion += 1 }
    }
    func syncZoomFromScrollView(_ magnification: Double) {
        let clamped = max(1.0, min(8.0, magnification))
        let isZ = clamped > 1.01
        if abs(zoomScale - clamped) > 0.005 { zoomScale = clamped }
        if zoomed != isZ { zoomed = isZ }
    }

    func handleMagnify(_ delta: CGFloat) -> Bool {
        guard delta != 0, folderURL != nil, activeTab != .convert else { return false }
        if showPreview {
            return false
        }
        let factor = max(0.7, min(1.4, 1.0 + Double(delta) * 1.1))
        thumbSize = min(420, max(90, thumbSize * factor))
        return true
    }

    // MARK: Повноекранний перегляд та слайдшоу

    func toggleFullscreen() {
        if isFullscreen { exitFullscreen() } else { enterFullscreen() }
    }

    func enterFullscreen() {
        guard !visible.isEmpty || showPreview else { return }
        if !showPreview {
            if focusID == nil, let first = visible.first?.id { focusID = first; selection = [first]; anchorID = first }
            setTab(.preview)
        }
        guard focusedItem != nil else { return }
        if savedPanelsBeforeFullscreen == nil {
            savedPanelsBeforeFullscreen = (showSidebar, showInfo)
        }
        fullscreenHUDTask?.cancel()
        isHoveringFullscreenHUD = false
        showSidebar = false
        showInfo = false
        fullscreenHUDVisible = false
        isFullscreen = true
        if let win = NSApp.keyWindow ?? NSApp.mainWindow {
            win.toolbar?.isVisible = false
            if !win.styleMask.contains(.fullScreen) {
                win.toggleFullScreen(nil)
            }
        }
    }

    func exitFullscreen() {
        stopSlideshow()
        fullscreenHUDTask?.cancel()
        isHoveringFullscreenHUD = false
        isFullscreen = false
        fullscreenHUDVisible = false
        let win = NSApp.keyWindow ?? NSApp.mainWindow
        win?.toolbar?.isVisible = true
        if let win, win.styleMask.contains(.fullScreen) {
            win.toggleFullScreen(nil)
        }
        if let saved = savedPanelsBeforeFullscreen {
            showSidebar = saved.sidebar
            showInfo = saved.info
            savedPanelsBeforeFullscreen = nil
        }
        DispatchQueue.main.async {
            for w in NSApp.windows { w.toolbar?.isVisible = true }
        }
    }

    func revealFullscreenHUD(temporary: Bool = true) {
        guard isFullscreen, showPreview else { return }
        if !fullscreenHUDVisible { fullscreenHUDVisible = true }
        fullscreenHUDTask?.cancel()
        if temporary && !isHoveringFullscreenHUD {
            fullscreenHUDTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let self, !Task.isCancelled, self.isFullscreen, !self.isHoveringFullscreenHUD else { return }
                self.fullscreenHUDVisible = false
            }
        }
    }

    func setFullscreenHUDHovering(_ hovering: Bool) {
        isHoveringFullscreenHUD = hovering
        if hovering {
            fullscreenHUDTask?.cancel()
            if isFullscreen && !fullscreenHUDVisible { fullscreenHUDVisible = true }
        } else if isFullscreen {
            revealFullscreenHUD(temporary: true)
        }
    }

    func handleFullscreenMouseMove(_ event: NSEvent) {
        guard isFullscreen, showPreview, let win = event.window else { return }
        let h = win.frame.height
        let y = event.locationInWindow.y
        if y >= h - 90 || y <= 110 {
            revealFullscreenHUD(temporary: true)
        }
    }

    func handleWindowFullscreenChange(_ isNowFull: Bool) {
        if isNowFull {
            if !isFullscreen {
                if savedPanelsBeforeFullscreen == nil {
                    savedPanelsBeforeFullscreen = (showSidebar, showInfo)
                }
                isFullscreen = true
                fullscreenHUDVisible = false
                if showPreview {
                    showSidebar = false
                    showInfo = false
                    if let win = NSApp.keyWindow ?? NSApp.mainWindow {
                        win.toolbar?.isVisible = false
                    }
                }
            }
        } else {
            fullscreenHUDTask?.cancel()
            isHoveringFullscreenHUD = false
            if isFullscreen {
                stopSlideshow()
                isFullscreen = false
                fullscreenHUDVisible = false
                if let saved = savedPanelsBeforeFullscreen {
                    showSidebar = saved.sidebar
                    showInfo = saved.info
                    savedPanelsBeforeFullscreen = nil
                }
            }
            DispatchQueue.main.async {
                for w in NSApp.windows { w.toolbar?.isVisible = true }
            }
        }
    }

    func startSlideshow(fullscreen: Bool = false) {
        guard !visible.isEmpty else {
            flash(tr("Немає фото для слайдшоу", "No photos for slideshow"))
            return
        }
        if focusID == nil, let first = visible.first?.id {
            focusID = first; selection = [first]; anchorID = first
        }
        if fullscreen {
            enterFullscreen()
        } else if !showPreview {
            setTab(.preview)
        }
        isSlideshowRunning = true
        restartSlideshowTimer()
        let sec = Int(slideshowInterval.rounded())
        flash(tr("Слайдшоу запущено (\(sec) с)", "Slideshow started (\(sec)s)"))
    }

    func stopSlideshow(silent: Bool = true) {
        slideshowTask?.cancel()
        slideshowTask = nil
        if isSlideshowRunning {
            isSlideshowRunning = false
            if !silent {
                flash(tr("Слайдшоу зупинено", "Slideshow stopped"))
            }
        }
    }

    func toggleSlideshow() {
        if isSlideshowRunning {
            stopSlideshow(silent: false)
        } else {
            startSlideshow(fullscreen: false)
        }
    }

    private func restartSlideshowTimer() {
        slideshowTask?.cancel()
        let interval = max(1.0, slideshowInterval)
        slideshowTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let ns = UInt64(interval * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
                guard let self, !Task.isCancelled, self.isSlideshowRunning else { return }
                self.advanceSlideshow(step: 1)
            }
        }
    }

    func advanceSlideshow(step: Int = 1) {
        guard !visible.isEmpty else { stopSlideshow(); return }
        let cur = focusedIndex ?? 0
        var next = cur + step
        if next >= visible.count {
            if slideshowLoop {
                next = 0
            } else {
                stopSlideshow()
                flash(tr("Слайдшоу завершено", "Slideshow finished"))
                return
            }
        } else if next < 0 {
            next = slideshowLoop ? visible.count - 1 : 0
        }
        let id = visible[next].id
        focusID = id
        selection = [id]
        anchorID = id
        let prefetchIdx = [next + 1, next + 2, next - 1].filter { visible.indices.contains($0) }.map { visible[$0].url }
        PreviewCache.shared.prefetch(prefetchIdx)
    }

    func setTab(_ tab: WorkTab) {
        activeTab = tab
        if tab == .preview {
            if focusID == nil, let first = visible.first?.id { focusID = first; selection = [first] }
            showPreview = focusedItem != nil
        } else {
            if isFullscreen { exitFullscreen() }
            showPreview = false
        }
    }

    func jump(toStart: Bool) { guard !visible.isEmpty else { return }; moveFocus(by: toStart ? -visible.count : visible.count) }
    func selectAll() { selection = Set(visible.map(\.id)) }
    func selectNone() { selection = []; focusID = nil; anchorID = nil }
    func invertSelection() { selection = Set(visible.map(\.id)).subtracting(selection) }
    func selectTagged() {
        let all = taggedItems; guard !all.isEmpty else { flash(tr("Немає позначених файлів (клавіша T)", "No tagged files (press T)")); return }
        if visible.filter({ $0.ann.tagged }).count < all.count { resetFilters() }
        let ids = Set(all.map(\.id)); selection = ids
        if let first = visible.first(where: { ids.contains($0.id) })?.id { focusID = first; anchorID = first }
        showPreview = false; flash(tr("Вибрано позначених: \(all.count)", "Selected tagged: \(all.count)"))
    }

    func modify(_ targets: [PhotoItem], _ change: (inout PhotoAnnotations) -> Void) {
        guard !targets.isEmpty else { return }
        var queued = Set<String>()
        for item in targets {
            var a = item.ann; change(&a); guard a != item.ann else { continue }
            item.ann = a; dirtyAnnotations.insert(item.url)
            guard queued.insert(XMPStore.sidecarURL(for: item.url).path).inserted else { continue }
            let name = item.name
            XMPStore.writeAsync(a, for: item.url) { [weak self] e in DispatchQueue.main.async { self?.flash(tr("XMP помилка (\(name)): \(e.localizedDescription)", "XMP error (\(name)): \(e.localizedDescription)")) } }
        }
        if filterActive || sortKey == .rating || sortKey == .label || sortKey == .taggedFirst { refresh() } else { objectWillChange.send() }
    }
    func setRating(_ r: Int, for targets: [PhotoItem]? = nil) { let t = targets ?? targetItems; modify(t) { $0.rating = r }; if t.count > 1 { flash(tr("Рейтинг \(r) для \(t.count) файлів", "Rated \(r) for \(t.count) files")) } }
    func setLabel(_ l: ColorLabel, for targets: [PhotoItem]? = nil) { let t = targets ?? targetItems; let same = !t.isEmpty && t.allSatisfy { $0.ann.label == l }; modify(t) { $0.label = same ? .none : l } }
    func toggleTag(for targets: [PhotoItem]? = nil) { let t = targets ?? targetItems; let all = !t.isEmpty && t.allSatisfy { $0.ann.tagged }; modify(t) { $0.tagged = !all } }
    func clearAllTags() { let list = taggedItems; guard !list.isEmpty else { return }; modify(list) { $0.tagged = false }; flash(tr("Усі позначки знято (\(list.count))", "All tags cleared (\(list.count))")) }

    // MARK: Поворот та автоповорот фото

    func rotate(by deltaDegrees: Int, for targets: [PhotoItem]? = nil) {
        let photos = (targets ?? targetItems).filter { !$0.isVideo }
        guard !photos.isEmpty else { flash(tr("Оберіть фото для повороту", "Select a photo to rotate")); return }
        modify(photos) { a in
            a.rotation = PhotoAnnotations.normalizeRotation(a.rotation + deltaDegrees)
        }
        if photos.count == 1 {
            flash(tr("Поворот: \(photos[0].ann.rotation)°", "Rotation: \(photos[0].ann.rotation)°"))
        } else {
            flash(tr("Повернуто фото: \(photos.count)", "Rotated photos: \(photos.count)"))
        }
    }

    func resetRotation(for targets: [PhotoItem]? = nil) {
        let photos = (targets ?? targetItems).filter { !$0.isVideo }
        guard !photos.isEmpty else { return }
        modify(photos) { $0.rotation = 0 }
        flash(tr("Поворот скинуто", "Rotation reset"))
    }

    func autoOrient(targets: [PhotoItem]? = nil, allInFolder: Bool = false, silentIfNone: Bool = false) {
        guard !busy else { flash(tr("Зачекайте завершення попередньої операції", "Wait for the previous operation to finish")); return }
        let source = allInFolder ? items : (targets ?? targetItems)
        let photos = source.filter { !$0.isVideo }
        guard !photos.isEmpty else { if !silentIfNone { flash(tr("Немає фото для автоповороту", "No photos to auto-orient")) }; return }

        busy = true
        let total = photos.count
        progressFraction = 0
        loadingText = tr("Автоповорот: 0% (0 з \(total))", "Auto-orient: 0% (0 of \(total))")
        let urls = photos.map(\.url)

        Task { @MainActor [weak self] in
            let detected: [Int] = await Task.detached(priority: .userInitiated) {
                var results = [Int](repeating: 0, count: urls.count)
                let lock = NSLock()
                var done = 0
                DispatchQueue.concurrentPerform(iterations: urls.count) { i in
                    let angle = AutoOrient.detectRotation(for: urls[i])
                    lock.lock()
                    results[i] = angle
                    done += 1
                    let current = done
                    lock.unlock()
                    if current % 2 == 0 || current == urls.count {
                        let frac = Double(current) / Double(max(1, total))
                        let pct = Int((frac * 100).rounded())
                        DispatchQueue.main.async { [weak self] in
                            if let self, self.busy {
                                self.progressFraction = frac
                                self.loadingText = tr("Автоповорот: \(pct)% (\(current) з \(total))", "Auto-orient: \(pct)% (\(current) of \(total))")
                            }
                        }
                    }
                }
                return results
            }.value

            guard let self else { return }
            self.busy = false
            self.loadingText = nil
            self.progressFraction = nil

            var changed = 0
            for (i, item) in photos.enumerated() {
                let angle = detected[i]
                if angle != item.ann.rotation {
                    self.modify([item]) { $0.rotation = angle }
                    changed += 1
                }
            }
            if changed > 0 {
                self.flash(tr("Автоповорот: виправлено \(changed) з \(total) фото", "Auto-orient: fixed \(changed) of \(total) photos"))
            } else if !silentIfNone {
                self.flash(tr("Усі \(total) фото вже правильно орієнтовані", "All \(total) photos are already oriented correctly"))
            }
        }
    }

    var hasClipboardFiles: Bool {
        guard let u = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else { return false }
        return !u.isEmpty
    }
    func copyToClipboard(_ targets: [PhotoItem]? = nil) {
        let list = targets ?? targetItems; guard !list.isEmpty else { flash(tr("Нічого не вибрано", "Nothing selected")); return }
        let pb = NSPasteboard.general; pb.clearContents(); pb.writeObjects(list.map { $0.url as NSURL })
        flash(tr("Скопійовано у буфер: \(list.count). Натисніть ⌘V у потрібній папці", "Copied to clipboard: \(list.count). Press ⌘V in destination folder"))
    }
    func pasteFromClipboard(into dest: URL, move: Bool = false) {
        guard let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { flash(tr("У буфері обміну немає файлів", "No files on clipboard")); return }
        transfer(urls: urls, to: dest, move: move)
    }

    private static let digitKeys: [UInt16: Int] = [29:0,18:1,19:2,20:3,21:4,23:5,22:6,26:7,28:8,25:9,82:0,83:1,84:2,85:3,86:4,87:5,88:6,89:7,91:8,92:9]
    func handleKey(_ e: NSEvent) -> Bool {
        if let action = shortcuts.match(e) {
            switch action {
            case .nextPhoto:
                if folderURL != nil {
                    moveFocus(by: 1, extend: false)
                    if isSlideshowRunning { restartSlideshowTimer() }
                    return true
                }
            case .prevPhoto:
                if folderURL != nil {
                    moveFocus(by: -1, extend: false)
                    if isSlideshowRunning { restartSlideshowTimer() }
                    return true
                }
            case .togglePreview:
                if folderURL != nil {
                    if isSlideshowRunning { toggleSlideshow(); return true }
                    if showPreview && focusedItem?.isVideo == true { return false }
                    if focusedItem != nil {
                        if showPreview { setTab(.grid) } else { setTab(.preview) }
                    }
                    return true
                }
            case .toggleTag: if folderURL != nil { toggleTag(); return true }
            case .selectTagged: if folderURL != nil { selectTagged(); return true }
            case .clearTags: if folderURL != nil { clearAllTags(); return true }
            case .rotateLeft: if folderURL != nil { rotate(by: -90); return true }
            case .rotateRight: if folderURL != nil { rotate(by: 90); return true }
            case .autoOrient: if folderURL != nil { autoOrient(); return true }
            case .zoomIn: zoomIn(); return true
            case .zoomOut: zoomOut(); return true
            case .zoom100: if showPreview && focusedItem?.isVideo != true { toggleZoom(); return true }
            case .zoomReset: if showPreview && focusedItem?.isVideo != true { zoomReset(); return true }
            case .toggleFullscreen: if folderURL != nil { toggleFullscreen(); return true }
            case .toggleSlideshow: if folderURL != nil { toggleSlideshow(); return true }
            case .startFullscreenSlideshow: if folderURL != nil { startSlideshow(fullscreen: true); return true }
            case .toggleFullscreenHUD:
                if isFullscreen && showPreview {
                    if fullscreenHUDVisible { fullscreenHUDTask?.cancel(); fullscreenHUDVisible = false }
                    else { revealFullscreenHUD(temporary: false) }
                    return true
                }
            case .toggleInfo: showInfo.toggle(); return true
            case .toggleSidebar: showSidebar.toggle(); return true
            case .nextTheme: nextTheme(); return true
            case .openFolder: openFolderPanel(); return true
            case .openIngest: showIngest = true; return true
            case .openExport: if folderURL != nil { showExport = true; return true }
            case .openMetadata: if !targetItems.isEmpty { metadataTargets = targetItems; return true }
            case .quickShare: if folderURL != nil { quickShare(); return true }
            case .copyTagged: if folderURL != nil { transfer(taggedOnly: true, move: false); return true }
            case .moveTagged: if folderURL != nil { transfer(taggedOnly: true, move: true); return true }
            case .newFolder: if let f = folderURL { promptNewFolder(inside: f); return true }
            case .revealInFinder: if !targetItems.isEmpty { revealInFinder(); return true }
            case .moveToTrash: if !targetItems.isEmpty { trashTargets(); return true }
            case .tabGrid: setTab(.grid); return true
            case .tabPreview: setTab(.preview); return true
            case .tabConvert: setTab(.convert); return true
            }
        }

        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command), shift = flags.contains(.shift), opt = flags.contains(.option), ctrl = flags.contains(.control)
        if cmd && opt && !ctrl && !shift && e.keyCode == 9 { if let f = folderURL { pasteFromClipboard(into: f, move: true); return true }; return false }
        guard folderURL != nil else { return false }
        let other = ctrl || opt
        switch e.keyCode {
        case 123:
            moveFocus(by: -1, extend: shift && !showPreview)
            if isSlideshowRunning { restartSlideshowTimer() }
            return true
        case 124:
            moveFocus(by: 1, extend: shift && !showPreview)
            if isSlideshowRunning { restartSlideshowTimer() }
            return true
        case 125:
            moveFocus(by: showPreview ? 1 : columns, extend: shift && !showPreview)
            if isSlideshowRunning { restartSlideshowTimer() }
            return true
        case 126:
            moveFocus(by: showPreview ? -1 : -columns, extend: shift && !showPreview)
            if isSlideshowRunning { restartSlideshowTimer() }
            return true
        case 115: jump(toStart: true); return true
        case 119: jump(toStart: false); return true
        case 49:
            if cmd || other { return false }
            if isSlideshowRunning { toggleSlideshow(); return true }
            if showPreview && focusedItem?.isVideo == true { return false }
            if focusedItem != nil {
                if showPreview { setTab(.grid) } else { setTab(.preview) }
            }
            return true
        case 36, 76:
            if cmd || other { return false }
            if focusedItem != nil {
                if showPreview { setTab(.grid) } else { setTab(.preview) }
            }
            return true
        case 53:
            if isSlideshowRunning { stopSlideshow(silent: false); return true }
            if isFullscreen { exitFullscreen(); return true }
            if zoomed { zoomReset(); return true }
            if showPreview { setTab(.grid); return true }
            return false
        case 51, 117: if cmd { trashTargets(); return true }; return false
        default: break
        }
        if cmd && !other && !shift {
            if e.keyCode == 0 { selectAll(); return true }
            if e.keyCode == 8 { copyToClipboard(); return true }
            if e.keyCode == 9 { if let f = folderURL { pasteFromClipboard(into: f, move: false); return true }; return false }
            if e.keyCode == 17 { toggleTag(); return true }
            return false
        }
        if cmd || other { return false }
        if let d = Library.digitKeys[e.keyCode] {
            switch d { case 0...5: setRating(d); case 6: setLabel(.red); case 7: setLabel(.yellow); case 8: setLabel(.green); case 9: setLabel(.blue); default: break }
            return true
        }
        if e.keyCode == 69 { zoomIn(); return true }
        if e.keyCode == 78 { zoomOut(); return true }
        return false
    }

    func revealInFinder(_ targets: [PhotoItem]? = nil) { NSWorkspace.shared.activateFileViewerSelecting((targets ?? targetItems).map(\.url)) }
    func openExternally(_ targets: [PhotoItem]? = nil) { for t in targets ?? targetItems { NSWorkspace.shared.open(t.url) } }
    func openPrivacySettings() { if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") { NSWorkspace.shared.open(u) } }

    func promptNewFolder(inside parent: URL, offerTransferFrom targets: [PhotoItem]? = nil) {
        let alert = NSAlert(); let count = targets?.count ?? 0
        alert.messageText = count > 0 ? tr("Нова папка для \(count) файлів", "New Folder for \(count) Files") : tr("Нова папка", "New Folder")
        alert.informativeText = tr("Буде створено в: \(parent.path)", "Will be created in: \(parent.path)")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        input.placeholderString = tr("Наприклад: Відібрані", "Example: Selected"); input.stringValue = count > 0 ? tr("Відібрані", "Selected") : ""
        alert.accessoryView = input; alert.window.initialFirstResponder = input
        if let targets, !targets.isEmpty {
            alert.addButton(withTitle: tr("Створити й копіювати (\(targets.count))", "Create & Copy (\(targets.count))"))
            alert.addButton(withTitle: tr("Створити й перемістити (\(targets.count))", "Create & Move (\(targets.count))"))
            alert.addButton(withTitle: tr("Тільки створити", "Create Only")); alert.addButton(withTitle: tr("Скасувати", "Cancel"))
        } else { alert.addButton(withTitle: tr("Створити", "Create")); alert.addButton(withTitle: tr("Скасувати", "Cancel")) }
        alert.layout(); let resp = alert.runModal()
        if let targets, !targets.isEmpty {
            if resp.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1 { return }
        } else if resp != .alertFirstButtonReturn { return }
        let raw = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "\0", with: "")
        guard !raw.isEmpty, raw != ".", raw != ".." else { flash(tr("Некоректна назва папки", "Invalid folder name")); return }
        let newURL = parent.appendingPathComponent(raw, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: newURL, withIntermediateDirectories: true)
            expandFolderURL = parent; folderTreeVersion += 1
            if let targets, !targets.isEmpty {
                if resp == .alertFirstButtonReturn { transfer(urls: targets.map(\.url), to: newURL, move: false) }
                else if resp == .alertSecondButtonReturn { transfer(urls: targets.map(\.url), to: newURL, move: true) }
                else { flash(tr("Створено папку «\(raw)»", "Created folder “\(raw)”")) }
            } else { flash(tr("Створено папку «\(raw)»", "Created folder “\(raw)”")) }
        } catch { flash(tr("Не вдалося створити папку: \(error.localizedDescription)", "Could not create folder: \(error.localizedDescription)")) }
    }
    func newFolderFromSelection(taggedOnly: Bool) {
        let list = taggedOnly ? taggedItems : targetItems
        guard !list.isEmpty else { flash(taggedOnly ? tr("Немає позначених файлів (клавіша T)", "No tagged files (press T)") : tr("Нічого не вибрано", "Nothing selected")); return }
        guard let parent = folderURL ?? list.first?.url.deletingLastPathComponent() else { return }
        promptNewFolder(inside: parent, offerTransferFrom: list)
    }

    func trashTargets(_ targets: [PhotoItem]? = nil) {
        let t = targets ?? targetItems; guard !t.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = t.count == 1 ? tr("Перемістити «\(t[0].name)» у Кошик?", "Move “\(t[0].name)” to Trash?") : tr("Перемістити \(t.count) файлів у Кошик?", "Move \(t.count) files to Trash?")
        alert.addButton(withTitle: tr("У Кошик", "Move to Trash")); alert.addButton(withTitle: tr("Скасувати", "Cancel")); alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let fm = FileManager.default; var ok: [PhotoItem] = []; var failed = 0
        for item in t {
            do { try fm.trashItem(at: item.url, resultingItemURL: nil); ThumbnailCache.shared.remove(item.url); PreviewCache.shared.remove(item.url); ok.append(item) }
            catch { failed += 1 }
        }
        let remIDs = Set(ok.map(\.id))
        let bases = Set(items.filter { !remIDs.contains($0.id) }.map { $0.url.deletingPathExtension().path })
        for item in ok {
            let side = XMPStore.sidecarURL(for: item.url)
            if fm.fileExists(atPath: side.path), !bases.contains(item.url.deletingPathExtension().path) { try? fm.trashItem(at: side, resultingItemURL: nil) }
        }
        let oldIdx = focusedIndex ?? 0; items = items.filter { !remIDs.contains($0.id) }; refresh()
        if !visible.isEmpty { let id = visible[min(oldIdx, visible.count - 1)].id; focusID = id; selection = [id]; anchorID = id } else { showPreview = false }
        flash(failed == 0 ? tr("Переміщено у Кошик: \(ok.count)", "Moved to Trash: \(ok.count)") : tr("У Кошик: \(ok.count), помилок: \(failed)", "Trashed: \(ok.count), failed: \(failed)"))
    }

    func transfer(taggedOnly: Bool, move: Bool) {
        let list = taggedOnly ? taggedItems : targetItems
        guard !list.isEmpty else { flash(taggedOnly ? tr("Немає позначених файлів (клавіша T)", "No tagged files (press T)") : tr("Нічого не вибрано", "Nothing selected")); return }
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = move ? tr("Перемістити сюди", "Move Here") : tr("Копіювати сюди", "Copy Here")
        p.message = move ? tr("Перемістити \(list.count) файлів в папку:", "Move \(list.count) files to folder:") : tr("Копіювати \(list.count) файлів в папку:", "Copy \(list.count) files to folder:")
        guard p.runModal() == .OK, let dest = p.url else { return }
        transfer(urls: list.map(\.url), to: dest, move: move)
    }

    func transferRated(move: Bool) {
        let list = ratedItems
        guard !list.isEmpty else { flash(tr("Немає файлів із рейтингом (зірочками)", "No rated files")); return }
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = move ? tr("Перемістити сюди", "Move Here") : tr("Копіювати сюди", "Copy Here")
        p.message = move ? tr("Перемістити \(list.count) файлів із рейтингом в папку:", "Move \(list.count) rated files to folder:") : tr("Копіювати \(list.count) файлів із рейтингом в папку:", "Copy \(list.count) rated files to folder:")
        guard p.runModal() == .OK, let dest = p.url else { return }
        transfer(urls: list.map(\.url), to: dest, move: move)
    }

    private enum ConflictChoice { case replace, duplicate, rename(String), skip, cancel }

    private func resolveTransferPlan(urls: [URL], to dest: URL, move: Bool) -> (plan: [TransferPlanItem], skipped: Int)? {
        let fm = FileManager.default
        let destStd = dest.standardizedFileURL
        var plan: [TransferPlanItem] = []
        var skipped = 0
        var applyAll: ConflictChoice? = nil
        var reservedTargets = Set<String>()

        func nextUniqueURL(for fileName: String) -> URL {
            let base = (fileName as NSString).deletingPathExtension
            let ext = (fileName as NSString).pathExtension
            var candidate = dest.appendingPathComponent(fileName)
            var n = 1
            while fm.fileExists(atPath: candidate.path) || reservedTargets.contains(candidate.standardizedFileURL.path) {
                candidate = dest.appendingPathComponent(ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)")
                n += 1
            }
            return candidate
        }

        let conflictCount = urls.reduce(0) { acc, src in
            let srcStd = src.standardizedFileURL
            if move && srcStd.deletingLastPathComponent() == destStd { return acc }
            return acc + (fm.fileExists(atPath: dest.appendingPathComponent(src.lastPathComponent).path) ? 1 : 0)
        }
        var remainingConflicts = conflictCount

        for src in urls {
            let srcStd = src.standardizedFileURL
            if move && srcStd.deletingLastPathComponent() == destStd { skipped += 1; continue }
            let plainTarget = dest.appendingPathComponent(src.lastPathComponent)
            let exists = fm.fileExists(atPath: plainTarget.path) || reservedTargets.contains(plainTarget.standardizedFileURL.path)
            if !exists {
                reservedTargets.insert(plainTarget.standardizedFileURL.path)
                plan.append(TransferPlanItem(src: srcStd, target: plainTarget, replaceExisting: false))
                continue
            }

            remainingConflicts = max(0, remainingConflicts - 1)
            let choice: ConflictChoice
            if let fixed = applyAll {
                choice = fixed
            } else {
                let suggested = nextUniqueURL(for: src.lastPathComponent).lastPathComponent
                let alert = NSAlert()
                alert.messageText = tr("Файл «\(src.lastPathComponent)» уже існує", "File “\(src.lastPathComponent)” already exists")
                alert.informativeText = remainingConflicts > 0
                    ? tr("У папці «\(dest.lastPathComponent)» вже є файл з таким ім'ям (ще конфліктів: \(remainingConflicts)). Оберіть дію:", "Folder “\(dest.lastPathComponent)” already contains a file with this name (\(remainingConflicts) more conflicts). Choose an action:")
                    : tr("У папці «\(dest.lastPathComponent)» вже є файл з таким ім'ям. Оберіть дію:", "Folder “\(dest.lastPathComponent)” already contains a file with this name. Choose an action:")
                alert.alertStyle = .warning

                let box = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: remainingConflicts > 0 ? 54 : 26))
                let nameField = NSTextField(frame: NSRect(x: 0, y: remainingConflicts > 0 ? 28 : 0, width: 340, height: 24))
                nameField.stringValue = suggested
                nameField.placeholderString = tr("Нове ім'я для перейменування", "New name for rename")
                box.addSubview(nameField)

                var allCheck: NSButton? = nil
                if remainingConflicts > 0 {
                    let cb = NSButton(checkboxWithTitle: tr("Застосувати до всіх конфліктів (\(remainingConflicts + 1))", "Apply to all conflicts (\(remainingConflicts + 1))"), target: nil, action: nil)
                    cb.frame = NSRect(x: 0, y: 0, width: 340, height: 22)
                    cb.state = .off
                    box.addSubview(cb)
                    allCheck = cb
                }
                alert.accessoryView = box
                alert.addButton(withTitle: tr("Замінити", "Replace"))
                alert.addButton(withTitle: tr("Копіювати дубль", "Keep Both"))
                alert.addButton(withTitle: tr("Перейменувати", "Rename"))
                alert.addButton(withTitle: tr("Пропустити", "Skip"))
                alert.addButton(withTitle: tr("Скасувати", "Cancel"))
                alert.layout()
                let resp = alert.runModal()
                let useForAll = (allCheck?.state == .on)
                let baseRaw = NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                switch resp.rawValue {
                case baseRaw:
                    choice = .replace
                    if useForAll { applyAll = .replace }
                case baseRaw + 1:
                    choice = .duplicate
                    if useForAll { applyAll = .duplicate }
                case baseRaw + 2:
                    let cleaned = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
                    choice = .rename(cleaned.isEmpty ? suggested : cleaned)
                    if useForAll { applyAll = .duplicate }
                case baseRaw + 3:
                    choice = .skip
                    if useForAll { applyAll = .skip }
                default:
                    return nil
                }
            }

            switch choice {
            case .replace:
                reservedTargets.insert(plainTarget.standardizedFileURL.path)
                plan.append(TransferPlanItem(src: srcStd, target: plainTarget, replaceExisting: true))
            case .duplicate:
                let uniq = nextUniqueURL(for: src.lastPathComponent)
                reservedTargets.insert(uniq.standardizedFileURL.path)
                plan.append(TransferPlanItem(src: srcStd, target: uniq, replaceExisting: false))
            case .rename(let newName):
                let renamed = nextUniqueURL(for: newName)
                reservedTargets.insert(renamed.standardizedFileURL.path)
                plan.append(TransferPlanItem(src: srcStd, target: renamed, replaceExisting: false))
            case .skip:
                skipped += 1
            case .cancel:
                return nil
            }
        }
        return (plan, skipped)
    }

    func transfer(urls: [URL], to dest: URL, move: Bool) {
        guard !urls.isEmpty else { return }
        guard !busy else { flash(tr("Зачекайте завершення попередньої операції", "Wait for the previous operation to finish")); return }
        guard let resolved = resolveTransferPlan(urls: urls, to: dest, move: move) else {
            flash(tr("Операцію скасовано", "Operation cancelled"))
            return
        }
        let plan = resolved.plan
        let preSkipped = resolved.skipped
        if plan.isEmpty {
            flash(preSkipped > 0 ? tr("Пропущено: \(preSkipped)", "Skipped: \(preSkipped)") : tr("Немає файлів для передачі", "No files to transfer"))
            return
        }

        busy = true
        let total = plan.count
        let verb = move ? tr("Переміщення", "Moving") : tr("Копіювання", "Copying")
        progressFraction = 0
        loadingText = "\(verb): 0% (0 / \(total))"
        let cur = folderURL?.standardizedFileURL, destStd = dest.standardizedFileURL, rec = includeSubfolders

        Task { @MainActor [weak self] in
            let res = await Task.detached(priority: .userInitiated) { () -> TransferResult in
                FileOps.transferPlan(plan, to: dest, move: move) { done, tot in
                    let frac = Double(done) / Double(max(1, tot))
                    let pct = Int((frac * 100).rounded())
                    DispatchQueue.main.async { [weak self] in
                        if let self, self.busy {
                            self.progressFraction = frac
                            self.loadingText = "\(verb): \(pct)% (\(done) / \(tot))"
                        }
                    }
                }
            }.value
            guard let self else { return }
            self.busy = false
            self.loadingText = nil
            self.progressFraction = nil
            self.folderTreeVersion += 1
            if move {
                let moved = Set(plan.map { $0.src.standardizedFileURL.path })
                for item in plan { ThumbnailCache.shared.remove(item.src); PreviewCache.shared.remove(item.src) }
                self.items = self.items.filter { !moved.contains($0.url.standardizedFileURL.path) || FileManager.default.fileExists(atPath: $0.url.path) }
                self.refresh()
            }
            if let cur, destStd == cur || (rec && destStd.path.hasPrefix(cur.path + "/")) { self.open(folder: cur) }
            let totalSkipped = res.skipped + preSkipped
            var parts = ["\(move ? tr("Переміщено", "Moved") : tr("Скопійовано", "Copied")): \(res.succeeded)"]
            if totalSkipped > 0 { parts.append(tr("пропущено: \(totalSkipped)", "skipped: \(totalSkipped)")) }
            if res.failed > 0 { parts.append(tr("помилок: \(res.failed)", "failed: \(res.failed)")) }
            parts.append("→ \(dest.lastPathComponent)")
            self.flash(parts.joined(separator: ", "))
        }
    }

    func runExport(_ list: [PhotoItem], to dest: URL, maxPixel: Int?, quality: Double, format: ExportFormat) {
        guard !busy else { flash(tr("Зачекайте завершення попередньої операції", "Wait for the previous operation to finish")); return }
        let photos = list.filter { !$0.isVideo }
        guard !photos.isEmpty else { flash(tr("Немає фото для конвертації (відео не конвертується)", "No photos to convert (videos are skipped)")); return }
        let jobs = photos.map { ($0.url, $0.ann) }
        let total = jobs.count
        busy = true
        progressFraction = 0
        loadingText = tr("Експорт: 0% (0 з \(total))", "Export: 0% (0 of \(total))")
        Task { @MainActor [weak self] in
            let ok = await Task.detached(priority: .userInitiated) { () -> Int in
                FileOps.export(jobs, to: dest, maxPixel: maxPixel, quality: quality, format: format) { done in
                    let frac = Double(done) / Double(max(1, total))
                    let pct = Int((frac * 100).rounded())
                    DispatchQueue.main.async { [weak self] in
                        if let self, self.busy {
                            self.progressFraction = frac
                            self.loadingText = tr("Експорт: \(pct)% (\(done) з \(total))", "Export: \(pct)% (\(done) of \(total))")
                        }
                    }
                }
            }.value
            guard let self else { return }
            self.busy = false
            self.loadingText = nil
            self.progressFraction = nil
            self.flash(tr("Експортовано: \(ok) з \(total)", "Exported: \(ok) of \(total)"))
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        }
    }

    func applyMetadata(_ targets: [PhotoItem], caption: String?, keywords: [String]?, addKeywords: Bool, creator: String?, copyright: String?) {
        modify(targets) { a in
            if let caption { a.caption = caption }
            if let keywords {
                if addKeywords { var set = a.keywords; for k in keywords where !set.contains(k) { set.append(k) }; a.keywords = set }
                else { a.keywords = keywords }
            }
            if let creator { a.creator = creator }
            if let copyright { a.copyright = copyright }
        }
        flash(tr("Метадані збережено для \(targets.count) файлів", "Metadata saved for \(targets.count) files"))
    }

    func flash(_ text: String) {
        statusMessage = text; statusTask?.cancel()
        statusTask = Task { @MainActor [weak self] in try? await Task.sleep(nanoseconds: 4_500_000_000); if !Task.isCancelled { self?.statusMessage = nil } }
    }
}

extension Library {
    func nextTheme() {
        let all = AppTheme.allCases
        if let i = all.firstIndex(of: theme) { theme = all[(i + 1) % all.count] }
        flash(tr("Тема: \(theme.title)", "Theme: \(theme.title)"))
    }
    func quickShare() {
        showSharePopover = true
    }
}
