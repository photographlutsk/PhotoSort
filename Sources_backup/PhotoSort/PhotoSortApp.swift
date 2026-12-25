import SwiftUI
import AppKit

@main
struct PhotoSortApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var lib = Library()

    var body: some Scene {
        Window("PhotoSort", id: "main") {
            ContentView()
                .environmentObject(lib)
                .frame(minWidth: 960, minHeight: 620)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Відкрити папку…") { lib.openFolderPanel() }
                    .keyboardShortcut("o")
                Button("Імпорт з карти пам'яті…") { lib.showIngest = true }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Divider()
                Button("Оновити папку") { lib.reload() }
                    .keyboardShortcut("r")
                    .disabled(lib.folderURL == nil)
            }
            CommandMenu("Фото") {
                Menu("Рейтинг") {
                    ForEach(0...5, id: \.self) { r in
                        Button(r == 0 ? "Без рейтингу    (0)" : String(repeating: "★", count: r) + "    (\(r))") {
                            lib.setRating(r)
                        }
                    }
                }
                Menu("Кольорова мітка") {
                    ForEach(ColorLabel.allCases) { l in
                        Button(l.shortcut.isEmpty ? l.title : "\(l.title)    (\(l.shortcut))") { lib.setLabel(l) }
                    }
                }
                Button("Позначити / зняти позначку    (T)") { lib.toggleTag() }
                Divider()
                Button("Метадані (підпис, ключові слова)…") { lib.metadataTargets = lib.targetItems }
                    .keyboardShortcut("m", modifiers: [.command, .option])
                Divider()
                Button("Вибрати позначені") { lib.selectTagged() }
                Button("Інвертувати вибір") { lib.invertSelection() }
                Button("Зняти вибір") { lib.selectNone() }
                    .keyboardShortcut("d")
                Button("Зняти всі позначки") { lib.clearAllTags() }
                Divider()
                Button("Копіювати позначені в папку…") { lib.transfer(taggedOnly: true, move: false) }
                Button("Перемістити позначені в папку…") { lib.transfer(taggedOnly: true, move: true) }
                Button("Експорт…") { lib.showExport = true }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                Button("Показати у Finder") { lib.revealInFinder() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Відкрити в іншій програмі") { lib.openExternally() }
                Button("Перемістити у Кошик    (⌘⌫)") { lib.trashTargets() }
            }
            CommandGroup(after: .sidebar) {
                Button(lib.showInfo ? "Сховати панель інформації" : "Показати панель інформації") { lib.showInfo.toggle() }
                Button("Збільшити мініатюри") { lib.thumbSize = min(420, lib.thumbSize + 30) }
                    .keyboardShortcut("=")
                Button("Зменшити мініатюри") { lib.thumbSize = max(90, lib.thumbSize - 30) }
                    .keyboardShortcut("-")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// Перехоплення клавіш для швидкого відбору (рейтинги, мітки, навігація стрілками)
final class KeyMonitor {
    private var monitor: Any?

    func start(_ handler: @escaping (NSEvent) -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Не заважаємо введенню тексту та діалогам
            if let window = event.window {
                if window.sheetParent != nil || window.attachedSheet != nil { return event }
                if window.firstResponder is NSText { return event }
            }
            if NSApp.modalWindow != nil { return event }
            return handler(event) ? nil : event
        }
    }

    func stop() {
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }

    deinit { stop() }
}
