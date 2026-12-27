import SwiftUI
import AppKit

enum ShortcutCategory: String, CaseIterable, Identifiable {
    case navigation, viewZoom, fullscreenSlideshow, cullingRotation, filesTools, tabs

    var id: String { rawValue }
    var title: String {
        switch self {
        case .navigation: return tr("Навігація", "Navigation")
        case .viewZoom: return tr("Перегляд і масштаб", "View & Zoom")
        case .fullscreenSlideshow: return tr("Повний екран і слайдшоу", "Fullscreen & Slideshow")
        case .cullingRotation: return tr("Відбір і поворот", "Culling & Rotation")
        case .filesTools: return tr("Файли та інструменти", "Files & Tools")
        case .tabs: return tr("Вкладки", "Tabs")
        }
    }
}

enum ShortcutAction: String, CaseIterable, Identifiable {
    // Navigation
    case nextPhoto, prevPhoto, togglePreview
    // View & Zoom
    case zoomIn, zoomOut, zoom100, zoomReset, toggleInfo, toggleSidebar, nextTheme
    // Fullscreen & Slideshow
    case toggleFullscreen, toggleSlideshow, startFullscreenSlideshow, toggleFullscreenHUD
    // Culling & Rotation
    case toggleTag, selectTagged, clearTags, rotateLeft, rotateRight, autoOrient
    // Files & Tools
    case openFolder, openIngest, openExport, openMetadata, quickShare, copyTagged, moveTagged, newFolder, revealInFinder, moveToTrash
    // Tabs
    case tabGrid, tabPreview, tabConvert

    var id: String { rawValue }

    var category: ShortcutCategory {
        switch self {
        case .nextPhoto, .prevPhoto, .togglePreview:
            return .navigation
        case .zoomIn, .zoomOut, .zoom100, .zoomReset, .toggleInfo, .toggleSidebar, .nextTheme:
            return .viewZoom
        case .toggleFullscreen, .toggleSlideshow, .startFullscreenSlideshow, .toggleFullscreenHUD:
            return .fullscreenSlideshow
        case .toggleTag, .selectTagged, .clearTags, .rotateLeft, .rotateRight, .autoOrient:
            return .cullingRotation
        case .openFolder, .openIngest, .openExport, .openMetadata, .quickShare, .copyTagged, .moveTagged, .newFolder, .revealInFinder, .moveToTrash:
            return .filesTools
        case .tabGrid, .tabPreview, .tabConvert:
            return .tabs
        }
    }

    var title: String {
        switch self {
        case .nextPhoto: return tr("Наступне фото", "Next Photo")
        case .prevPhoto: return tr("Попереднє фото", "Previous Photo")
        case .togglePreview: return tr("Відкрити / закрити перегляд", "Open / Close Preview")
        case .zoomIn: return tr("Збільшити", "Zoom In")
        case .zoomOut: return tr("Зменшити", "Zoom Out")
        case .zoom100: return tr("Збільшити / Вмістити", "Zoom / Fit")
        case .zoomReset: return tr("Скинути масштаб (Вмістити)", "Reset Zoom (Fit)")
        case .toggleInfo: return tr("Панель інформації", "Toggle Info Panel")
        case .toggleSidebar: return tr("Диски й папки", "Toggle Sidebar")
        case .nextTheme: return tr("Наступна тема", "Next Theme")
        case .toggleFullscreen: return tr("Повний екран", "Toggle Fullscreen")
        case .toggleSlideshow: return tr("Слайдшоу (Старт / Пауза)", "Slideshow (Start / Pause)")
        case .startFullscreenSlideshow: return tr("Слайдшоу на весь екран", "Start Fullscreen Slideshow")
        case .toggleFullscreenHUD: return tr("Показати / сховати панель (HUD)", "Toggle Fullscreen HUD")
        case .toggleTag: return tr("Позначити / зняти позначку", "Tag / Untag")
        case .selectTagged: return tr("Вибрати всі позначені", "Select All Tagged")
        case .clearTags: return tr("Зняти всі позначки", "Clear All Tags")
        case .rotateLeft: return tr("Повернути ліворуч 90°", "Rotate Left 90°")
        case .rotateRight: return tr("Повернути праворуч 90°", "Rotate Right 90°")
        case .autoOrient: return tr("Автоповорот (аналіз)", "Auto-Orient (Analyze)")
        case .openFolder: return tr("Відкрити папку…", "Open Folder…")
        case .openIngest: return tr("Імпорт з карти пам'яті…", "Import from Memory Card…")
        case .openExport: return tr("Експорт / Конвертер…", "Export / Convert…")
        case .openMetadata: return tr("Метадані IPTC…", "IPTC Metadata…")
        case .quickShare: return tr("Надіслати / Поділитися", "Share")
        case .copyTagged: return tr("Копіювати позначені в папку…", "Copy Tagged to Folder…")
        case .moveTagged: return tr("Перемістити позначені в папку…", "Move Tagged to Folder…")
        case .newFolder: return tr("Нова папка…", "New Folder…")
        case .revealInFinder: return tr("Показати у Finder", "Reveal in Finder")
        case .moveToTrash: return tr("Перемістити у Кошик", "Move to Trash")
        case .tabGrid: return tr("Вкладка: Сітка", "Tab: Grid")
        case .tabPreview: return tr("Вкладка: Перегляд", "Tab: Preview")
        case .tabConvert: return tr("Вкладка: Конвертер", "Tab: Convert")
        }
    }

    var defaultCombo: KeyCombo {
        let cmd = NSEvent.ModifierFlags.command.rawValue
        let shf = NSEvent.ModifierFlags.shift.rawValue
        let opt = NSEvent.ModifierFlags.option.rawValue
        let ctl = NSEvent.ModifierFlags.control.rawValue
        switch self {
        case .nextPhoto: return KeyCombo(keyCode: 124, modifiers: 0, label: "→")
        case .prevPhoto: return KeyCombo(keyCode: 123, modifiers: 0, label: "←")
        case .togglePreview: return KeyCombo(keyCode: 49, modifiers: 0, label: "Space")
        case .zoomIn: return KeyCombo(keyCode: 24, modifiers: 0, label: "=")
        case .zoomOut: return KeyCombo(keyCode: 27, modifiers: 0, label: "-")
        case .zoom100: return KeyCombo(keyCode: 6, modifiers: 0, label: "Z")
        case .zoomReset: return KeyCombo(keyCode: 29, modifiers: cmd, label: "⌘0")
        case .toggleInfo: return KeyCombo(keyCode: 34, modifiers: 0, label: "I")
        case .toggleSidebar: return KeyCombo(keyCode: 1, modifiers: cmd | ctl, label: "⌃⌘S")
        case .nextTheme: return KeyCombo(keyCode: 17, modifiers: cmd | ctl, label: "⌃⌘T")
        case .toggleFullscreen: return KeyCombo(keyCode: 3, modifiers: 0, label: "F")
        case .toggleSlideshow: return KeyCombo(keyCode: 1, modifiers: 0, label: "S")
        case .startFullscreenSlideshow: return KeyCombo(keyCode: 1, modifiers: shf, label: "⇧S")
        case .toggleFullscreenHUD: return KeyCombo(keyCode: 4, modifiers: 0, label: "H")
        case .toggleTag: return KeyCombo(keyCode: 17, modifiers: 0, label: "T")
        case .selectTagged: return KeyCombo(keyCode: 17, modifiers: cmd | shf, label: "⇧⌘T")
        case .clearTags: return KeyCombo(keyCode: 17, modifiers: cmd | opt, label: "⌥⌘T")
        case .rotateLeft: return KeyCombo(keyCode: 33, modifiers: 0, label: "[")
        case .rotateRight: return KeyCombo(keyCode: 30, modifiers: 0, label: "]")
        case .autoOrient: return KeyCombo(keyCode: 15, modifiers: opt, label: "⌥R")
        case .openFolder: return KeyCombo(keyCode: 31, modifiers: cmd, label: "⌘O")
        case .openIngest: return KeyCombo(keyCode: 34, modifiers: cmd | shf, label: "⇧⌘I")
        case .openExport: return KeyCombo(keyCode: 14, modifiers: cmd | shf, label: "⇧⌘E")
        case .openMetadata: return KeyCombo(keyCode: 46, modifiers: cmd | opt, label: "⌥⌘M")
        case .quickShare: return KeyCombo(keyCode: 1, modifiers: cmd | shf, label: "⇧⌘S")
        case .copyTagged: return KeyCombo(keyCode: 8, modifiers: cmd | shf, label: "⇧⌘C")
        case .moveTagged: return KeyCombo(keyCode: 46, modifiers: cmd | shf, label: "⇧⌘M")
        case .newFolder: return KeyCombo(keyCode: 45, modifiers: cmd | shf, label: "⇧⌘N")
        case .revealInFinder: return KeyCombo(keyCode: 15, modifiers: cmd | shf, label: "⇧⌘R")
        case .moveToTrash: return KeyCombo(keyCode: 51, modifiers: cmd, label: "⌘⌫")
        case .tabGrid: return KeyCombo(keyCode: 18, modifiers: cmd, label: "⌘1")
        case .tabPreview: return KeyCombo(keyCode: 19, modifiers: cmd, label: "⌘2")
        case .tabConvert: return KeyCombo(keyCode: 20, modifiers: cmd, label: "⌘3")
        }
    }
}

struct KeyCombo: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt
    var label: String

    static let mask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    static func from(_ e: NSEvent) -> KeyCombo {
        let m = e.modifierFlags.intersection(mask)
        var s = ""
        if m.contains(.control) { s += "⌃" }
        if m.contains(.option) { s += "⌥" }
        if m.contains(.shift) { s += "⇧" }
        if m.contains(.command) { s += "⌘" }
        let key = keyName(for: e.keyCode, fallback: e.charactersIgnoringModifiers)
        return KeyCombo(keyCode: e.keyCode, modifiers: m.rawValue, label: s + key)
    }

    private static let ansiNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 48: "Tab", 49: "Space", 50: "`", 51: "⌫",
        69: "Num+", 76: "↩", 78: "Num-",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
        103: "F11", 109: "F10", 111: "F12", 115: "Home", 116: "PgUp",
        117: "⌦", 118: "F4", 119: "End", 120: "F2", 121: "PgDn", 122: "F1",
        123: "←", 124: "→", 125: "↓", 126: "↑"
    ]

    private static func keyName(for keyCode: UInt16, fallback: String?) -> String {
        if let mapped = ansiNames[keyCode] { return mapped }
        let ch = (fallback ?? "").uppercased()
        return ch.isEmpty ? "#\(keyCode)" : ch
    }
}

final class ShortcutsStore: ObservableObject {
    @Published private var custom: [String: KeyCombo] = [:]
    private let key = "customShortcuts"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: KeyCombo].self, from: data) {
            custom = decoded
        }
    }

    func combo(for action: ShortcutAction) -> KeyCombo {
        custom[action.rawValue] ?? action.defaultCombo
    }

    func label(for action: ShortcutAction) -> String {
        combo(for: action).label
    }

    func isCustomized(_ action: ShortcutAction) -> Bool {
        custom[action.rawValue] != nil
    }

    @discardableResult
    func set(_ combo: KeyCombo, for action: ShortcutAction) -> ShortcutAction? {
        var conflict: ShortcutAction? = nil
        for other in ShortcutAction.allCases where other != action {
            let existing = self.combo(for: other)
            if existing.keyCode == combo.keyCode && existing.modifiers == combo.modifiers {
                conflict = other
                // Unassign conflicting action so no two actions collide
                custom[other.rawValue] = KeyCombo(keyCode: UInt16.max, modifiers: 0, label: "—")
            }
        }
        custom[action.rawValue] = combo
        save()
        return conflict
    }

    func reset(_ action: ShortcutAction) {
        custom.removeValue(forKey: action.rawValue)
        save()
    }

    func resetAll() {
        custom.removeAll()
        save()
    }

    func match(_ e: NSEvent) -> ShortcutAction? {
        let mods = e.modifierFlags.intersection(KeyCombo.mask).rawValue
        for action in ShortcutAction.allCases {
            let c = combo(for: action)
            if c.keyCode != UInt16.max && c.keyCode == e.keyCode && c.modifiers == mods {
                return action
            }
        }
        return nil
    }

    private func save() {
        if let data = try? JSONEncoder().encode(custom) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

struct ShortcutsSettingsView: View {
    @ObservedObject var shortcuts: ShortcutsStore
    @Environment(\.dismiss) private var dismiss
    @LocalState var recording: ShortcutAction? = nil
    @LocalState var monitor: Any? = nil
    @LocalState var query = ""
    @LocalState var conflictNotice: String? = nil

    private func filteredActions(in cat: ShortcutCategory) -> [ShortcutAction] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return ShortcutAction.allCases.filter { action in
            guard action.category == cat else { return false }
            if q.isEmpty { return true }
            return action.title.lowercased().contains(q)
                || shortcuts.label(for: action).lowercased().contains(q)
                || cat.title.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(tr("Гарячі клавіші", "Keyboard Shortcuts")).font(.title3.bold())
                Spacer()
                TextField(tr("Пошук дії…", "Search action…"), text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                Button(tr("Скинути всі", "Reset All")) {
                    shortcuts.resetAll()
                    conflictNotice = nil
                }
            }
            .padding(16)

            if let notice = conflictNotice {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(notice).font(.caption).foregroundStyle(.primary)
                    Spacer()
                    Button { conflictNotice = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.14))
            }

            Divider()
            List {
                ForEach(ShortcutCategory.allCases) { cat in
                    let actions = filteredActions(in: cat)
                    if !actions.isEmpty {
                        Section(cat.title) {
                            ForEach(actions) { action in
                                HStack(spacing: 8) {
                                    Text(action.title)
                                    Spacer()
                                    if shortcuts.isCustomized(action) {
                                        Button {
                                            shortcuts.reset(action)
                                            conflictNotice = nil
                                        } label: {
                                            Image(systemName: "arrow.uturn.backward")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help(tr("Скинути до стандартної клавіші", "Reset to default"))
                                    }
                                    Button {
                                        startRecording(action)
                                    } label: {
                                        Text(recording == action ? tr("Натисніть…", "Press key…") : shortcuts.label(for: action))
                                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                                            .frame(minWidth: 96)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(recording == action ? .accentColor : nil)
                                }
                            }
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text(tr("Клікніть по клавіші й натисніть нову комбінацію (Esc — скасувати).", "Click a shortcut and press a new key combination (Esc to cancel)."))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Готово", "Done")) { stopRecording(); dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 580, height: 620)
        .onDisappear(perform: stopRecording)
    }

    private func startRecording(_ action: ShortcutAction) {
        stopRecording()
        recording = action
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stopRecording(); return nil }
            let combo = KeyCombo.from(e)
            let conflict = shortcuts.set(combo, for: action)
            if let conflict {
                conflictNotice = tr(
                    "«\(combo.label)» перепризначено з «\(conflict.title)» на «\(action.title)».",
                    "“\(combo.label)” was reassigned from “\(conflict.title)” to “\(action.title)”."
                )
            } else {
                conflictNotice = nil
            }
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        recording = nil
    }
}
