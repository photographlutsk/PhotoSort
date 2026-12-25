import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Головна модель: відкрита папка, список фото, сортування, фільтри, вибір, дії.
/// Використовується тільки з головного потоку; важка робота виконується у фоні.
final class Library: ObservableObject {
    // Папка та фото
    @Published var folderURL: URL?
    @Published private(set) var items: [PhotoItem] = []
    @Published private(set) var visible: [PhotoItem] = []
    @Published var includeSubfolders = false

    // Сортування та фільтри
    @Published var sortKey: SortKey = .captureDate { didSet { refresh() } }
    @Published var ascending = true { didSet { refresh() } }
    @Published var tagFilter: TagFilter = .all { didSet { refresh() } }
    @Published var minRating = 0 { didSet { refresh() } }
    @Published var labelFilter: ColorLabel? = nil { didSet { refresh() } }
    @Published var searchText = "" { didSet { refresh() } }

    // Вибір
    @Published var selection: Set<URL> = []
    @Published var focusID: URL?
    private var anchorID: URL?

    // Інтерфейс
    @Published var thumbSize: Double = UserDefaults.standard.object(forKey: "thumbSize") as? Double ?? 170 {
        didSet { UserDefaults.standard.set(thumbSize, forKey: "thumbSize") }
    }
    @Published var showPreview = false { didSet { if !showPreview { zoomed = false } } }
    @Published var zoomed = false
    @Published var showInfo = true
    @Published var showIngest = false
    @Published var showExport = false
    @Published var metadataTargets: [PhotoItem]? = nil
    @Published var loadingText: String?
    @Published var statusMessage: String?
    @Published var busy = false

    var columns = 1
    private var loadTask: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?

    var filterActive: Bool { tagFilter != .all || minRating > 0 || labelFilter != nil }
    var taggedCount: Int { items.reduce(0) { $0 + ($1.ann.tagged ? 1 : 0) } }

    var focusedItem: PhotoItem? {
        guard let f = focusID else { return nil }
        return visible.first { $0.id == f }
    }

    var focusedIndex: Int? {
        guard let f = focusID else { return nil }
        return visible.firstIndex { $0.id == f }
    }

    /// На що діють команди: у режимі перегляду — на поточне фото, інакше на виділені
    var targetItems: [PhotoItem] {
        if showPreview, let f = focusedItem { return [f] }
        if !selection.isEmpty { return visible.filter { selection.contains($0.id) } }
        if let f = focusedItem { return [f] }
        return []
    }

    func contextTargets(_ item: PhotoItem) -> [PhotoItem] {
        if selection.contains(item.id) { return visible.filter { selection.contains($0.id) } }
        return [item]
    }

    // MARK: - Відкриття папки

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Відкрити"
        panel.message = "Виберіть папку з фотографіями"
        if panel.runModal() == .OK, let url = panel.url {
            open(folder: url)
        }
    }

    func reload() {
        if let f = folderURL { open(folder: f) }
    }

    func restoreLastFolder() {
        guard folderURL == nil, let path = UserDefaults.standard.string(forKey: "lastFolder") else { return }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
            open(folder: URL(fileURLWithPath: path))
        }
    }

    func open(folder: URL) {
        loadTask?.cancel()
        folderURL = folder
        UserDefaults.standard.set(folder.path, forKey: "lastFolder")
        NSDocumentController.shared.noteNewRecentDocumentURL(folder)
        items = []
        visible = []
        selection = []
        focusID = nil
        anchorID = nil
        showPreview = false
        loadingText = "Сканування папки…"

        let recursive = includeSubfolders
        loadTask = Task { @MainActor [weak self] in
            let entries = await Task.detached(priority: .userInitiated) {
                Library.scan(folder: folder, recursive: recursive)
            }.value
            guard let self, !Task.isCancelled else { return }
            let newItems = entries.map(PhotoItem.init(entry:))
            self.items = newItems
            self.refresh()
            if let first = self.visible.first?.id {
                self.focusID = first
                self.selection = [first]
                self.anchorID = first
            }
            if newItems.isEmpty {
                self.loadingText = nil
                self.flash("У цій папці немає фотографій")
                return
            }
            await self.loadMetadata(for: newItems)
        }
    }

    static func scan(folder: URL, recursive: Bool) -> [FileEntry] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let fm = FileManager.default
        var urls: [URL] = []
        if recursive {
            if let en = fm.enumerator(at: folder, includingPropertiesForKeys: keys,
                                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                while let u = en.nextObject() as? URL { urls.append(u) }
            }
        } else {
            urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                 options: [.skipsHiddenFiles])) ?? []
        }
        var result: [FileEntry] = []
        result.reserveCapacity(urls.count)
        for u in urls where SupportedFormats.isImage(u) {
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            result.append(FileEntry(url: u, size: Int64(v.fileSize ?? 0),
                                    modDate: v.contentModificationDate ?? .distantPast))
        }
        return result
    }

    @MainActor
    private func loadMetadata(for list: [PhotoItem]) async {
        let urls = list.map(\.url)
        let total = urls.count
        let batch = 96
        var start = 0
        while start < total {
            if Task.isCancelled { return }
            let end = min(start + batch, total)
            let slice = Array(urls[start..<end])
            let results = await Task.detached(priority: .utility) { () -> [(PhotoMeta, PhotoAnnotations)] in
                var out = [(PhotoMeta, PhotoAnnotations)](repeating: (PhotoMeta(), PhotoAnnotations()), count: slice.count)
                out.withUnsafeMutableBufferPointer { buf in
                    let b = buf
                    DispatchQueue.concurrentPerform(iterations: slice.count) { j in
                        b[j] = (MetadataReader.read(url: slice[j]), XMPStore.read(for: slice[j]))
                    }
                }
                return out
            }.value
            if Task.isCancelled { return }
            for (k, r) in results.enumerated() {
                let item = list[start + k]
                item.meta = r.0
                item.ann = r.1
            }
            start = end
            loadingText = "Читання метаданих: \(start) з \(total)"
        }
        loadingText = nil
        let keepFocus = focusID
        refresh()
        if let keepFocus, visible.contains(where: { $0.id == keepFocus }) { focusID = keepFocus }
    }

    // MARK: - Фільтр і сортування

    func refresh() {
        let oldIndex = focusedIndex ?? 0
        let q = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        var list = items.filter { item in
            switch tagFilter {
            case .tagged: if !item.ann.tagged { return false }
            case .untagged: if item.ann.tagged { return false }
            case .all: break
            }
            if item.ann.rating < minRating { return false }
            if let lf = labelFilter, item.ann.label != lf { return false }
            if !q.isEmpty {
                let hay = [item.name, item.ann.caption, item.ann.keywords.joined(separator: " "),
                           item.meta?.camera ?? "", item.meta?.lens ?? ""].joined(separator: " ").lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
        list.sort(by: less)
        visible = list

        let ids = Set(list.map(\.id))
        let pruned = selection.intersection(ids)
        if pruned != selection { selection = pruned }
        if let f = focusID, !ids.contains(f) {
            // Фото зникло через фільтр — переходимо на наступне на тому ж місці (зручно при відборі)
            if list.isEmpty {
                focusID = nil
            } else {
                let id = list[min(oldIndex, list.count - 1)].id
                focusID = id
                selection = [id]
                anchorID = id
            }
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
        }
        if r == .orderedSame {
            let n = a.name.localizedStandardCompare(b.name)
            return ascending ? n == .orderedAscending : n == .orderedDescending
        }
        return ascending ? r == .orderedAscending : r == .orderedDescending
    }

    private func cmp<T: Comparable>(_ x: T, _ y: T) -> ComparisonResult {
        x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame)
    }

    func resetFilters() {
        tagFilter = .all
        minRating = 0
        labelFilter = nil
        searchText = ""
    }

    // MARK: - Вибір і навігація

    func click(_ item: PhotoItem) {
        let flags = NSEvent.modifierFlags
        if NSApp.currentEvent?.clickCount ?? 1 >= 2 {
            focusID = item.id
            selection = [item.id]
            anchorID = item.id
            showPreview = true
            return
        }
        if flags.contains(.command) {
            if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
            focusID = item.id
            anchorID = item.id
        } else if flags.contains(.shift), let anchor = anchorID {
            selectRange(from: anchor, to: item.id)
            focusID = item.id
        } else {
            selection = [item.id]
            focusID = item.id
            anchorID = item.id
        }
    }

    private func selectRange(from a: URL, to b: URL) {
        guard let i = visible.firstIndex(where: { $0.id == a }),
              let j = visible.firstIndex(where: { $0.id == b }) else { return }
        selection = Set(visible[min(i, j)...max(i, j)].map(\.id))
    }

    func moveFocus(by delta: Int, extend: Bool = false) {
        guard !visible.isEmpty else { return }
        let newIdx: Int
        if let cur = focusedIndex {
            newIdx = max(0, min(visible.count - 1, cur + delta))
        } else {
            newIdx = 0
        }
        let id = visible[newIdx].id
        focusID = id
        if extend, let anchor = anchorID {
            selectRange(from: anchor, to: id)
        } else {
            selection = [id]
            anchorID = id
        }
        if showPreview {
            let neighbours = [newIdx + 1, newIdx - 1, newIdx + 2]
                .filter { visible.indices.contains($0) }
                .map { visible[$0].url }
            PreviewCache.shared.prefetch(neighbours)
        }
    }

    func jump(toStart: Bool) {
        guard !visible.isEmpty else { return }
        moveFocus(by: toStart ? -visible.count : visible.count)
    }

    func selectAll() { selection = Set(visible.map(\.id)) }
    func selectNone() { selection = [] }
    func selectTagged() { selection = Set(visible.filter { $0.ann.tagged }.map(\.id)) }
    func invertSelection() { selection = Set(visible.map(\.id)).subtracting(selection) }

    // MARK: - Рейтинг, мітки, позначки

    func modify(_ targets: [PhotoItem], _ change: (inout PhotoAnnotations) -> Void) {
        guard !targets.isEmpty else { return }
        for item in targets {
            var a = item.ann
            change(&a)
            guard a != item.ann else { continue }
            item.ann = a
            let lib = self
            let name = item.name
            XMPStore.writeAsync(a, for: item.url) { error in
                DispatchQueue.main.async {
                    lib.flash("Не вдалося зберегти XMP для \(name): \(error.localizedDescription)")
                }
            }
        }
        // Оновлюємо список, лише якщо зміна впливає на фільтр або порядок
        if filterActive || sortKey == .rating || sortKey == .label {
            refresh()
        } else {
            objectWillChange.send()
        }
    }

    func setRating(_ r: Int, for targets: [PhotoItem]? = nil) {
        let t = targets ?? targetItems
        modify(t) { $0.rating = r }
        if t.count > 1 { flash("Рейтинг \(r) для \(t.count) фото") }
    }

    func setLabel(_ l: ColorLabel, for targets: [PhotoItem]? = nil) {
        let t = targets ?? targetItems
        let allSame = !t.isEmpty && t.allSatisfy { $0.ann.label == l }
        let newLabel: ColorLabel = allSame ? .none : l
        modify(t) { $0.label = newLabel }
    }

    func toggleTag(for targets: [PhotoItem]? = nil) {
        let t = targets ?? targetItems
        let allTagged = !t.isEmpty && t.allSatisfy { $0.ann.tagged }
        modify(t) { $0.tagged = !allTagged }
    }

    func clearAllTags() {
        modify(items.filter { $0.ann.tagged }) { $0.tagged = false }
        flash("Усі позначки знято")
    }

    // MARK: - Клавіатура (як у Photo Mechanic)

    /// Коди клавіш фізичні, тому працює і з українською розкладкою
    private static let digitKeys: [UInt16: Int] = [
        29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
        82: 0, 83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9
    ]

    func handleKey(_ e: NSEvent) -> Bool {
        guard folderURL != nil else { return false }
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        let shift = flags.contains(.shift)
        let other = flags.contains(.control) || flags.contains(.option)

        switch e.keyCode {
        case 123: moveFocus(by: -1, extend: shift && !showPreview); return true           // ←
        case 124: moveFocus(by: 1, extend: shift && !showPreview); return true            // →
        case 125: moveFocus(by: showPreview ? 1 : columns, extend: shift && !showPreview); return true  // ↓
        case 126: moveFocus(by: showPreview ? -1 : -columns, extend: shift && !showPreview); return true // ↑
        case 115: jump(toStart: true); return true   // Home
        case 119: jump(toStart: false); return true  // End
        case 49, 36, 76:                             // Пробіл, Return, Enter
            if cmd || other { return false }
            if focusedItem != nil { showPreview.toggle() }
            return true
        case 53:                                     // Esc
            if zoomed { zoomed = false; return true }
            if showPreview { showPreview = false; return true }
            return false
        case 51, 117:                                // Delete
            if cmd { trashTargets(); return true }
            return false
        default: break
        }

        if cmd && !other && !shift {
            switch e.keyCode {
            case 0: selectAll(); return true          // ⌘A
            case 17: toggleTag(); return true         // ⌘T
            default: return false
            }
        }
        if cmd || other { return false }

        if let d = Library.digitKeys[e.keyCode] {
            switch d {
            case 0...5: setRating(d)
            case 6: setLabel(.red)
            case 7: setLabel(.yellow)
            case 8: setLabel(.green)
            case 9: setLabel(.blue)
            default: break
            }
            return true
        }

        switch e.keyCode {
        case 17:                                     // T — позначити
            toggleTag(); return true
        case 6:                                      // Z — 100%
            if showPreview { zoomed.toggle(); return true }
            return false
        case 34:                                     // I — панель інформації
            showInfo.toggle(); return true
        default:
            return false
        }
    }

    // MARK: - Файлові операції

    func revealInFinder(_ targets: [PhotoItem]? = nil) {
        NSWorkspace.shared.activateFileViewerSelecting((targets ?? targetItems).map(\.url))
    }

    func openExternally(_ targets: [PhotoItem]? = nil) {
        for t in targets ?? targetItems { NSWorkspace.shared.open(t.url) }
    }

    func trashTargets(_ targets: [PhotoItem]? = nil) {
        let t = targets ?? targetItems
        guard !t.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = t.count == 1 ? "Перемістити «\(t[0].name)» у Кошик?" : "Перемістити \(t.count) фото у Кошик?"
        alert.informativeText = "XMP-файли з рейтингами теж будуть переміщені."
        alert.addButton(withTitle: "У Кошик")
        alert.addButton(withTitle: "Скасувати")
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let fm = FileManager.default
        let removedIDs = Set(t.map(\.id))
        let remaining = items.filter { !removedIDs.contains($0.id) }
        let remainingBases = Set(remaining.map { $0.url.deletingPathExtension().path })
        var failed = 0
        for item in t {
            do {
                try fm.trashItem(at: item.url, resultingItemURL: nil)
                ThumbnailCache.shared.remove(item.url)
                let side = XMPStore.sidecarURL(for: item.url)
                if fm.fileExists(atPath: side.path),
                   !remainingBases.contains(item.url.deletingPathExtension().path) {
                    try? fm.trashItem(at: side, resultingItemURL: nil)
                }
            } catch {
                failed += 1
            }
        }
        let oldIndex = focusedIndex ?? 0
        items = items.filter { item in
            !removedIDs.contains(item.id) || fm.fileExists(atPath: item.url.path)
        }
        refresh()
        if !visible.isEmpty {
            let id = visible[min(oldIndex, visible.count - 1)].id
            focusID = id
            selection = [id]
            anchorID = id
        } else {
            showPreview = false
        }
        flash(failed == 0 ? "Переміщено у Кошик: \(t.count)" : "Не вдалося видалити: \(failed)")
    }

    /// Копіювання / переміщення позначених або виділених фото в іншу папку
    func transfer(taggedOnly: Bool, move: Bool) {
        let list = taggedOnly ? items.filter { $0.ann.tagged } : targetItems
        guard !list.isEmpty else {
            flash(taggedOnly ? "Немає позначених фото (клавіша T)" : "Нічого не вибрано")
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = move ? "Перемістити сюди" : "Копіювати сюди"
        panel.message = "\(move ? "Перемістити" : "Копіювати") \(list.count) фото в папку:"
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let urls = list.map(\.url)
        busy = true
        loadingText = move ? "Переміщення…" : "Копіювання…"
        Task { @MainActor [weak self] in
            let (ok, failed) = await Task.detached(priority: .userInitiated) {
                FileOps.transfer(urls, to: dest, move: move)
            }.value
            guard let self else { return }
            self.busy = false
            self.loadingText = nil
            if move {
                let moved = Set(urls)
                self.items = self.items.filter { !moved.contains($0.url) || FileManager.default.fileExists(atPath: $0.url.path) }
                self.refresh()
            }
            self.flash("\(move ? "Переміщено" : "Скопійовано"): \(ok)" + (failed > 0 ? ", помилок: \(failed)" : ""))
        }
    }

    func runExport(_ list: [PhotoItem], to dest: URL, maxPixel: Int?, quality: Double, format: ExportFormat) {
        let jobs = list.map { ($0.url, $0.ann) }
        busy = true
        loadingText = "Експорт 0 з \(jobs.count)…"
        let lib = self
        let total = jobs.count
        Task { @MainActor in
            let ok = await Task.detached(priority: .userInitiated) { () -> Int in
                FileOps.export(jobs, to: dest, maxPixel: maxPixel, quality: quality, format: format) { done in
                    DispatchQueue.main.async { lib.loadingText = "Експорт \(done) з \(total)…" }
                }
            }.value
            lib.busy = false
            lib.loadingText = nil
            lib.flash("Експортовано: \(ok) з \(total)")
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        }
    }

    // MARK: - Метадані (IPTC)

    func applyMetadata(_ targets: [PhotoItem], caption: String?, keywords: [String]?, addKeywords: Bool,
                       creator: String?, copyright: String?) {
        modify(targets) { a in
            if let caption { a.caption = caption }
            if let keywords {
                if addKeywords {
                    var set = a.keywords
                    for k in keywords where !set.contains(k) { set.append(k) }
                    a.keywords = set
                } else {
                    a.keywords = keywords
                }
            }
            if let creator { a.creator = creator }
            if let copyright { a.copyright = copyright }
        }
        flash("Метадані збережено для \(targets.count) фото")
    }

    // MARK: - Повідомлення

    func flash(_ text: String) {
        statusMessage = text
        statusTask?.cancel()
        statusTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { self?.statusMessage = nil }
        }
    }
}
