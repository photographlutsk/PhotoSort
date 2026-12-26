import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case uk
    case en

    var id: String { rawValue }

    var title: String {
        switch self {
        case .uk: return "Українська"
        case .en: return "English"
        }
    }

    var shortCode: String {
        switch self {
        case .uk: return "UA"
        case .en: return "EN"
        }
    }

    var localeIdentifier: String {
        switch self {
        case .uk: return "uk_UA"
        case .en: return "en_US"
        }
    }

    static var current: AppLanguage = {
        if let saved = UserDefaults.standard.string(forKey: "appLanguage"),
           let lang = AppLanguage(rawValue: saved) {
            return lang
        }
        if let first = Locale.preferredLanguages.first?.lowercased(),
           first.hasPrefix("uk") {
            return .uk
        }
        return .en
    }()
}

@inline(__always)
func tr(_ uk: String, _ en: String) -> String {
    AppLanguage.current == .uk ? uk : en
}
