import SwiftUI
import AppKit

enum ShortcutAction: String, CaseIterable, Identifiable {
    case toggleTag, selectTagged, clearTags
    case rotateLeft, rotateRight, autoOrient
    case zoomIn, zoomOut, zoom100
    case toggleInfo, toggleSidebar, nextTheme
    case quickShare, copyTagged, moveTagged, newFolder
    case tabGrid, tabPreview, tabConvert

    var id: String { rawValue }
    var title: String {
        switch self {
        case .toggleTag: return "Позначити / зняти позначку"
        case .selectTagged: return "Вибрати всі позначені"
        case .clearTags: return "Зняти всі позначки"
        case .rotateLeft: return "Повернути ліворуч 90°"
        case .rotateRight: return "Повернути праворуч 90°"
        case .autoOrient: return "Автоповорот (аналіз)"
        case .zoomIn: return "Збільшити"
        case .zoomOut: return "Зменшити"
        case .zoom100: return "100% / Вмістити"
        case .toggleInfo: return "Панель інформації"
        case .toggleSidebar: return "Диски й папки"
        case .nextTheme: return "Наступна тема"
        case .quickShare: return "Надіслати / Поділитися"
        case .copyTagged: return "Копіювати позначені в папку…"
        case .moveTagged: return "Перемістити позначені в папку…"
        case .newFolder: return "Нова папка…"
        case .tabGrid: return "Вкладка: Сітка"
        case .tabPreview: return "Вкладка: Перегляд"
        case .tabConvert: return "Вкладка: Конвертер"
        }
    }

    var defaultCombo: KeyCombo {
        let cmd = NSEvent.ModifierFlags.command.rawValue
        let shf = NSEvent.ModifierFlags.shift.rawValue
        let opt = NSEvent.ModifierFlags.option.rawValue
        let ctl = NSEvent.ModifierFlags.control.rawValue
        switch self {
        case .toggleTag: return KeyCombo(keyCode: 17, modifiers: 0, label: "T")
        case .selectTagged: return KeyCombo(keyCode: 17, modifiers: cmd | shf, label: "⇧⌘T")
        case .clearTags: return KeyCombo(keyCode: 17, modifiers: cmd | opt, label: "⌥⌘T")
        case .rotateLeft: return KeyCombo(keyCode: 33, modifiers: 0, label: "[")
        case .rotateRight: return KeyCombo(keyCode: 30, modifiers: 0, label: "]")
        case .autoOrient: return KeyCombo(keyCode: 15, modifiers: opt, label: "⌥R")
        case .zoomIn: return KeyCombo(keyCode: 24, modifiers: 0, label: "=")
        case .zoomOut: return KeyCombo(keyCode: 27, modifiers: 0, label: "-")
        case .zoom100: return KeyCombo(keyCode: 6, modifiers: 0, label: "Z")
        case .toggleInfo: return KeyCombo(keyCode: 34, modifiers: 0, label: "I")
        case .toggleSidebar: return KeyCombo(keyCode: 1, modifiers: cmd | ctl, label: "⌃⌘S")
        case .nextTheme: return KeyCombo(keyCode: 17, modifiers: cmd | ctl, label: "⌃⌘T")
        case .quickShare: return KeyCombo(keyCode: 1, modifiers: cmd | shf, label: "⇧⌘S")
        case .copyTagged: return KeyCombo(keyCode: 8, modifiers: cmd | shf, label: "⇧⌘C")
        case .moveTagged: return KeyCombo(keyCode: 46, modifiers: cmd | shf, label: "⇧⌘M")
        case .newFolder: return KeyCombo(keyCode: 45, modifiers: cmd | shf, label: "⇧⌘N")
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
        let key = keyName(for: e)
        return KeyCombo(keyCode: e.keyCode, modifiers: m.rawValue, label: s + key)
    }

    private static func keyName(for e: NSEvent) -> String {
        switch e.keyCode {
        case 49: return "Space"
        case 36, 76: return "↩"
        case 51: return "⌫"
        case 123: return "←"; case 124: return "→"; case 125: return "↓"; case 126: return "↑"
        default:
            let ch = (e.charactersIgnoringModifiers ?? "").uppercased()
            return ch.isEmpty ? "#\(e.keyCode)" : ch
        }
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

    func set(_ combo: KeyCombo, for action: ShortcutAction) {
        custom[action.rawValue] = combo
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
            if c.keyCode == e.keyCode && c.modifiers == mods { return action }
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

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Гарячі клавіші").font(.title3.bold())
                Spacer()
                Button("Скинути за замовчуванням") { shortcuts.resetAll() }
            }.padding(16)
            Divider()
            List(ShortcutAction.allCases) { action in
                HStack {
                    Text(action.title)
                    Spacer()
                    Button {
                        startRecording(action)
                    } label: {
                        Text(recording == action ? "Натисніть клавішу…" : shortcuts.combo(for: action).label)
                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                            .frame(minWidth: 96)
                    }
                    .buttonStyle(.bordered)
                    .tint(recording == action ? .accentColor : nil)
                }
            }
            Divider()
            HStack {
                Text("Клікніть по клавіші та натисніть нову комбінацію (Esc — скасувати).")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Готово") { stopRecording(); dismiss() }.keyboardShortcut(.defaultAction)
            }.padding(14)
        }
        .frame(width: 500, height: 560)
        .onDisappear(perform: stopRecording)
    }

    private func startRecording(_ action: ShortcutAction) {
        stopRecording()
        recording = action
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stopRecording(); return nil }
            shortcuts.set(KeyCombo.from(e), for: action)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        recording = nil
    }
}
