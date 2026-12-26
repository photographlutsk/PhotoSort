import SwiftUI
import AppKit

enum AppTheme: String, CaseIterable, Identifiable {
    case graphite, slate, light, warm, midnight
    var id: String { rawValue }

    var title: String {
        switch self {
        case .graphite: return tr("Графіт", "Graphite")
        case .slate: return tr("Сіра студія", "Slate Studio")
        case .light: return tr("Світла", "Light")
        case .warm: return tr("Теплий камінь", "Warm Stone")
        case .midnight: return tr("Холодний сланець", "Midnight Slate")
        }
    }

    var colorScheme: ColorScheme { self == .light ? .light : .dark }

    var nsAppearance: NSAppearance? {
        NSAppearance(named: self == .light ? .aqua : .darkAqua)
    }

    func applySystemAppearance() {
        let app = nsAppearance
        DispatchQueue.main.async {
            NSApp.appearance = app
            for w in NSApp.windows { w.appearance = app }
        }
    }

    var sidebarBackground: Color {
        switch self {
        case .graphite: return Color(red: 0.13, green: 0.14, blue: 0.16)
        case .slate: return Color(red: 0.20, green: 0.22, blue: 0.25)
        case .light: return Color(red: 0.92, green: 0.93, blue: 0.95)
        case .warm: return Color(red: 0.19, green: 0.16, blue: 0.14)
        case .midnight: return Color(red: 0.10, green: 0.14, blue: 0.21)
        }
    }

    var gridBackground: Color {
        switch self {
        case .graphite: return Color(red: 0.09, green: 0.10, blue: 0.11)
        case .slate: return Color(red: 0.15, green: 0.17, blue: 0.20)
        case .light: return Color(red: 0.96, green: 0.97, blue: 0.98)
        case .warm: return Color(red: 0.14, green: 0.12, blue: 0.10)
        case .midnight: return Color(red: 0.06, green: 0.09, blue: 0.15)
        }
    }

    var cardBackground: Color {
        switch self {
        case .graphite: return Color(red: 0.16, green: 0.17, blue: 0.19)
        case .slate: return Color(red: 0.23, green: 0.25, blue: 0.29)
        case .light: return Color.white
        case .warm: return Color(red: 0.22, green: 0.19, blue: 0.16)
        case .midnight: return Color(red: 0.13, green: 0.17, blue: 0.26)
        }
    }

    var accent: Color {
        switch self {
        case .graphite: return Color(red: 0.24, green: 0.55, blue: 0.96)
        case .slate: return Color(red: 0.36, green: 0.64, blue: 0.98)
        case .light: return Color(red: 0.16, green: 0.48, blue: 0.92)
        case .warm: return Color(red: 0.88, green: 0.58, blue: 0.28)
        case .midnight: return Color(red: 0.34, green: 0.68, blue: 1.00)
        }
    }

    var folderIconColor: Color {
        self == .light ? Color(red: 0.80, green: 0.54, blue: 0.14) : Color(red: 0.90, green: 0.70, blue: 0.30)
    }
}

enum FolderTagColor: String, CaseIterable, Identifiable {
    case none, red, orange, yellow, green, blue, teal, gray
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return tr("Без кольору", "No Color")
        case .red: return tr("Червона", "Red")
        case .orange: return tr("Помаранчева", "Orange")
        case .yellow: return tr("Жовта", "Yellow")
        case .green: return tr("Зелена", "Green")
        case .blue: return tr("Блакитна", "Blue")
        case .teal: return tr("Бірюзова", "Teal")
        case .gray: return tr("Сіра", "Gray")
        }
    }
    var color: Color {
        switch self {
        case .none: return .clear
        case .red: return Color(red: 0.86, green: 0.36, blue: 0.36)
        case .orange: return Color(red: 0.90, green: 0.56, blue: 0.26)
        case .yellow: return Color(red: 0.88, green: 0.74, blue: 0.24)
        case .green: return Color(red: 0.34, green: 0.74, blue: 0.46)
        case .blue: return Color(red: 0.32, green: 0.62, blue: 0.92)
        case .teal: return Color(red: 0.26, green: 0.70, blue: 0.72)
        case .gray: return Color(red: 0.58, green: 0.60, blue: 0.64)
        }
    }
}
