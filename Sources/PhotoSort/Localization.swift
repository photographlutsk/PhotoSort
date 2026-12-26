import AppKit
import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case uk
    case en

    var id: String { rawValue }

    static let authorUK = "Володимир Яковлєв"
    static let authorEN = "Volodymyr Yakovliev"
    static var author: String { tr(authorUK, authorEN) }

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

    static func applySystemMenuLanguage(_ lang: AppLanguage) {
        UserDefaults.standard.set([lang.rawValue], forKey: "AppleLanguages")
        DispatchQueue.main.async {
            guard let menu = NSApp.mainMenu else { return }
            let pairs: [(String, String)] = [
                ("Файл", "File"),
                ("Редагування", "Edit"),
                ("Перегляд", "View"),
                ("Фото", "Photo"),
                ("Вікно", "Window"),
                ("Довідка", "Help"),
                ("Про PhotoSort", "About PhotoSort"),
                ("Сховати PhotoSort", "Hide PhotoSort"),
                ("Сховати інші", "Hide Others"),
                ("Показати всі", "Show All"),
                ("Вийти з PhotoSort", "Quit PhotoSort"),
                ("Закрити", "Close"),
                ("Згорнути", "Minimize"),
                ("Масштаб", "Zoom"),
                ("Усі вікна наперед", "Bring All to Front"),
                ("Увійти в повноекранний режим", "Enter Full Screen"),
                ("Вийти з повноекранного режиму", "Exit Full Screen"),
                ("Скасувати", "Undo"),
                ("Повторити", "Redo"),
                ("Вирізати", "Cut"),
                ("Копіювати", "Copy"),
                ("Вставити", "Paste"),
                ("Видалити", "Delete"),
                ("Вибрати все", "Select All"),
                ("Пошук", "Find"),
            ]
            translateMenuRecursive(menu, pairs: pairs, toEnglish: lang == .en)
        }
    }

    private static func translateMenuRecursive(_ menu: NSMenu, pairs: [(String, String)], toEnglish: Bool) {
        for item in menu.items {
            let t = item.title
            for (uk, en) in pairs {
                if toEnglish && t == uk {
                    item.title = en
                    break
                } else if !toEnglish && t == en {
                    item.title = uk
                    break
                }
            }
            if let sub = item.submenu {
                let st = sub.title
                for (uk, en) in pairs {
                    if toEnglish && st == uk {
                        sub.title = en
                        break
                    } else if !toEnglish && st == en {
                        sub.title = uk
                        break
                    }
                }
                translateMenuRecursive(sub, pairs: pairs, toEnglish: toEnglish)
            }
        }
    }
}

@inline(__always)
func tr(_ uk: String, _ en: String) -> String {
    AppLanguage.current == .uk ? uk : en
}
