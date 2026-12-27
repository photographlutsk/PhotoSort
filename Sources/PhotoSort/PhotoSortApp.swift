import SwiftUI
import AppKit

@main
struct PhotoSortApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var lib = Library()
    var body: some Scene {
        Window("PhotoSort", id: "main") { ContentView().environmentObject(lib).frame(minWidth: 960, minHeight: 620) }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(tr("Про PhotoSort", "About PhotoSort")) { lib.showAbout = true }
            }
            CommandGroup(replacing: .appSettings) {
                Button(tr("Гарячі клавіші…", "Keyboard Shortcuts…")) { lib.showShortcuts = true }.keyboardShortcut(",", modifiers: .command)
                Menu(tr("Мова / Language", "Language")) {
                    ForEach(AppLanguage.allCases) { lang in
                        Button { lib.language = lang } label: {
                            Text(lib.language == lang ? "✓ \(lang.title)" : lang.title)
                        }
                    }
                }
            }
            CommandGroup(replacing: .newItem) {
                Button(tr("Відкрити папку…", "Open Folder…")) { lib.openFolderPanel() }.keyboardShortcut("o")
                Button(tr("Нова папка…", "New Folder…")) { if let f = lib.folderURL { lib.promptNewFolder(inside: f) } }.disabled(lib.folderURL == nil)
                Button(tr("Імпорт з карти пам'яті…", "Import from Memory Card…")) { lib.showIngest = true }.keyboardShortcut("i", modifiers: [.command, .shift])
                Divider()
                Button(tr("Оновити папку", "Reload Folder")) { lib.reload() }.keyboardShortcut("r").disabled(lib.folderURL == nil)
            }
            CommandMenu(tr("Фото", "Photo")) {
                Menu(tr("Рейтинг", "Rating")) { ForEach(0...5, id: \.self) { r in Button(r == 0 ? tr("Без рейтингу (0)", "No Rating (0)") : String(repeating: "★", count: r) + " (\(r))") { lib.setRating(r) } } }
                Menu(tr("Кольорова мітка", "Color Label")) { ForEach(ColorLabel.allCases) { l in Button(l.shortcut.isEmpty ? l.title : "\(l.title) (\(l.shortcut))") { lib.setLabel(l) } } }
                Menu(tr("Поворот", "Rotate")) {
                    Button(tr("Повернути ліворуч 90° ([)", "Rotate Left 90° ([)")) { lib.rotate(by: -90) }
                    Button(tr("Повернути праворуч 90° (])", "Rotate Right 90° (])")) { lib.rotate(by: 90) }
                    Button(tr("Повернути на 180°", "Rotate 180°")) { lib.rotate(by: 180) }
                    Divider()
                    Button(tr("Автоповорот вибраних (⌥R)", "Auto-Orient Selected (⌥R)")) { lib.autoOrient() }
                    Button(tr("Автоповорот усієї папки", "Auto-Orient Whole Folder")) { lib.autoOrient(allInFolder: true) }
                    Button(tr("Скинути поворот", "Reset Rotation")) { lib.resetRotation() }
                }
                Button(tr("Позначити / зняти позначку (T)", "Tag / Untag (T)")) { lib.toggleTag() }
                Divider()
                Button(lib.isFullscreen ? tr("Вийти з повного екрана (F)", "Exit Fullscreen (F)") : tr("Перегляд на повний екран (F)", "Fullscreen Preview (F)")) { lib.toggleFullscreen() }.disabled(lib.visible.isEmpty)
                Button(lib.isSlideshowRunning ? tr("Зупинити слайдшоу (S)", "Stop Slideshow (S)") : tr("Запустити слайдшоу (S)", "Start Slideshow (S)")) { lib.toggleSlideshow() }.disabled(lib.visible.isEmpty)
                Menu(tr("Інтервал слайдшоу", "Slideshow Interval")) {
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
                }
                Divider()
                Button(tr("Вибрати всі позначені (\(lib.taggedCount))", "Select All Tagged (\(lib.taggedCount))")) { lib.selectTagged() }.disabled(lib.taggedCount == 0)
                Button(tr("Інвертувати вибір", "Invert Selection")) { lib.invertSelection() }
                Button(tr("Зняти вибір", "Deselect All")) { lib.selectNone() }.keyboardShortcut("d")
                Button(tr("Зняти всі позначки", "Clear All Tags")) { lib.clearAllTags() }.disabled(lib.taggedCount == 0)
                Divider()
                Button(tr("Копіювати у буфер (⌘C)", "Copy to Clipboard (⌘C)")) { lib.copyToClipboard() }.disabled(lib.targetItems.isEmpty)
                Button(tr("Вставити в поточну папку (⌘V)", "Paste into Current Folder (⌘V)")) { if let f = lib.folderURL { lib.pasteFromClipboard(into: f, move: false) } }
                Button(tr("Копіювати позначені в папку…", "Copy Tagged to Folder…")) { lib.transfer(taggedOnly: true, move: false) }.disabled(lib.taggedCount == 0)
                Button(tr("Перемістити позначені в папку…", "Move Tagged to Folder…")) { lib.transfer(taggedOnly: true, move: true) }.disabled(lib.taggedCount == 0)
                Button(tr("Нова папка з позначених…", "New Folder from Tagged…")) { lib.newFolderFromSelection(taggedOnly: true) }.disabled(lib.taggedCount == 0)
                Button(tr("Експорт…", "Export…")) { lib.showExport = true }.keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                Button(tr("Метадані…", "Metadata…")) { lib.metadataTargets = lib.targetItems }.keyboardShortcut("m", modifiers: [.command, .option])
                Button(tr("Показати у Finder", "Reveal in Finder")) { lib.revealInFinder() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button(tr("Відкрити в іншій програмі", "Open in Default App")) { lib.openExternally() }
                Button(tr("Перемістити у Кошик (⌘⌫)", "Move to Trash (⌘⌫)")) { lib.trashTargets() }
            }
            CommandGroup(after: .sidebar) {
                Button(lib.showSidebar ? tr("Сховати диски й папки", "Hide Sidebar") : tr("Показати диски й папки", "Show Sidebar")) { lib.showSidebar.toggle() }.keyboardShortcut("s", modifiers: [.command, .control])
                Button(lib.showInfo ? tr("Сховати панель інформації", "Hide Info Panel") : tr("Показати панель інформації", "Show Info Panel")) { lib.showInfo.toggle() }
                Button(tr("Збільшити", "Zoom In")) { lib.zoomIn() }.keyboardShortcut("=")
                Button(tr("Зменшити", "Zoom Out")) { lib.zoomOut() }.keyboardShortcut("-")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        AppLanguage.applySystemMenuLanguage(AppLanguage.current)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidResignActive(_ notification: Notification) { PreviewCache.shared.clear() }
    func applicationWillTerminate(_ notification: Notification) {
        ThumbnailCache.shared.clear()
        PreviewCache.shared.clear()
        URLCache.shared.removeAllCachedResponses()
    }
}

final class KeyMonitor {
    private var monitor: Any?
    private var magnifyMonitor: Any?
    private var mouseMoveMonitor: Any?
    func start(_ handler: @escaping (NSEvent) -> Bool) {
        stopKey()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let w = event.window { if w.sheetParent != nil || w.attachedSheet != nil || w.firstResponder is NSText { return event } }
            if NSApp.modalWindow != nil { return event }
            return handler(event) ? nil : event
        }
    }
    func startMagnify(_ handler: @escaping (CGFloat) -> Bool) {
        stopMagnify()
        magnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { event in
            if let w = event.window { if w.sheetParent != nil || w.attachedSheet != nil { return event } }
            if NSApp.modalWindow != nil { return event }
            return handler(event.magnification) ? nil : event
        }
    }
    func startMouseMove(_ handler: @escaping (NSEvent) -> Void) {
        stopMouseMove()
        mouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in
            handler(event)
            return event
        }
    }
    private func stopKey() { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
    private func stopMagnify() { if let m = magnifyMonitor { NSEvent.removeMonitor(m); magnifyMonitor = nil } }
    private func stopMouseMove() { if let m = mouseMoveMonitor { NSEvent.removeMonitor(m); mouseMoveMonitor = nil } }
    func stop() { stopKey(); stopMagnify(); stopMouseMove() }
    deinit { stop() }
}
