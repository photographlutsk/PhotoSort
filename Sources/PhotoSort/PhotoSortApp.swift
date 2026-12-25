import SwiftUI
import AppKit

@main
struct PhotoSortApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var lib = Library()
    var body: some Scene {
        Window("PhotoSort", id: "main") { ContentView().environmentObject(lib).frame(minWidth: 960, minHeight: 620) }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Гарячі клавіші…") { lib.showShortcuts = true }.keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button("Відкрити папку…") { lib.openFolderPanel() }.keyboardShortcut("o")
                Button("Нова папка…") { if let f = lib.folderURL { lib.promptNewFolder(inside: f) } }.disabled(lib.folderURL == nil)
                Button("Імпорт з карти пам'яті…") { lib.showIngest = true }.keyboardShortcut("i", modifiers: [.command, .shift])
                Divider()
                Button("Оновити папку") { lib.reload() }.keyboardShortcut("r").disabled(lib.folderURL == nil)
            }
            CommandMenu("Фото") {
                Menu("Рейтинг") { ForEach(0...5, id: \.self) { r in Button(r == 0 ? "Без рейтингу (0)" : String(repeating: "★", count: r) + " (\(r))") { lib.setRating(r) } } }
                Menu("Кольорова мітка") { ForEach(ColorLabel.allCases) { l in Button(l.shortcut.isEmpty ? l.title : "\(l.title) (\(l.shortcut))") { lib.setLabel(l) } } }
                Menu("Поворот") {
                    Button("Повернути ліворуч 90° ([)") { lib.rotate(by: -90) }
                    Button("Повернути праворуч 90° (])") { lib.rotate(by: 90) }
                    Button("Повернути на 180°") { lib.rotate(by: 180) }
                    Divider()
                    Button("Автоповорот вибраних (⌥R)") { lib.autoOrient() }
                    Button("Автоповорот усієї папки") { lib.autoOrient(allInFolder: true) }
                    Button("Скинути поворот") { lib.resetRotation() }
                }
                Button("Позначити / зняти позначку (T)") { lib.toggleTag() }
                Divider()
                Button("Вибрати всі позначені (\(lib.taggedCount))") { lib.selectTagged() }.disabled(lib.taggedCount == 0)
                Button("Інвертувати вибір") { lib.invertSelection() }
                Button("Зняти вибір") { lib.selectNone() }.keyboardShortcut("d")
                Button("Зняти всі позначки") { lib.clearAllTags() }.disabled(lib.taggedCount == 0)
                Divider()
                Button("Копіювати у буфер (⌘C)") { lib.copyToClipboard() }.disabled(lib.targetItems.isEmpty)
                Button("Вставити в поточну папку (⌘V)") { if let f = lib.folderURL { lib.pasteFromClipboard(into: f, move: false) } }
                Button("Копіювати позначені в папку…") { lib.transfer(taggedOnly: true, move: false) }.disabled(lib.taggedCount == 0)
                Button("Перемістити позначені в папку…") { lib.transfer(taggedOnly: true, move: true) }.disabled(lib.taggedCount == 0)
                Button("Нова папка з позначених…") { lib.newFolderFromSelection(taggedOnly: true, move: false) }.disabled(lib.taggedCount == 0)
                Button("Експорт…") { lib.showExport = true }.keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                Button("Метадані…") { lib.metadataTargets = lib.targetItems }.keyboardShortcut("m", modifiers: [.command, .option])
                Button("Показати у Finder") { lib.revealInFinder() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Відкрити в іншій програмі") { lib.openExternally() }
                Button("Перемістити у Кошик (⌘⌫)") { lib.trashTargets() }
            }
            CommandGroup(after: .sidebar) {
                Button(lib.showSidebar ? "Сховати диски й папки" : "Показати диски й папки") { lib.showSidebar.toggle() }.keyboardShortcut("s", modifiers: [.command, .control])
                Button(lib.showInfo ? "Сховати панель інформації" : "Показати панель інформації") { lib.showInfo.toggle() }
                Button("Збільшити") { lib.zoomIn() }.keyboardShortcut("=")
                Button("Зменшити") { lib.zoomOut() }.keyboardShortcut("-")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true) }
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
    private func stopKey() { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
    private func stopMagnify() { if let m = magnifyMonitor { NSEvent.removeMonitor(m); magnifyMonitor = nil } }
    func stop() { stopKey(); stopMagnify() }
    deinit { stop() }
}
