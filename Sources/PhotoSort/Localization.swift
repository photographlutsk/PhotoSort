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
        SystemMenuLocalizer.shared.apply(language: lang)
    }
}

final class SystemMenuLocalizer {
    static let shared = SystemMenuLocalizer()

    private var installedObservers = false
    private var isApplying = false
    private var pendingWork = false
    private var targetLanguage: AppLanguage = AppLanguage.current

    private static let pairs: [(String, String)] = [
        ("Файл", "File"),
        ("Редагування", "Edit"),
        ("Перегляд", "View"),
        ("Фото", "Photo"),
        ("Вікно", "Window"),
        ("Довідка", "Help"),
        ("Про PhotoSort", "About PhotoSort"),
        ("Налаштування…", "Settings…"),
        ("Параметри…", "Preferences…"),
        ("Служби", "Services"),
        ("Сховати PhotoSort", "Hide PhotoSort"),
        ("Сховати інші", "Hide Others"),
        ("Показати всі", "Show All"),
        ("Вийти з PhotoSort", "Quit PhotoSort"),
        ("Закрити", "Close"),
        ("Закрити вікно", "Close Window"),
        ("Закрити все", "Close All"),
        ("Згорнути", "Minimize"),
        ("Згорнути все", "Minimize All"),
        ("Масштаб", "Zoom"),
        ("Заповнити", "Fill"),
        ("Центрувати", "Center"),
        ("Перемістити й змінити розмір", "Move & Resize"),
        ("Повний екран", "Full Screen"),
        ("Усі вікна наперед", "Bring All to Front"),
        ("Упорядкувати на передньому плані", "Arrange in Front"),
        ("Показати всі вкладки", "Show All Tabs"),
        ("Показати панель вкладок", "Show Tab Bar"),
        ("Сховати панель вкладок", "Hide Tab Bar"),
        ("Показати панель інструментів", "Show Toolbar"),
        ("Сховати панель інструментів", "Hide Toolbar"),
        ("Налаштувати панель інструментів…", "Customize Toolbar…"),
        ("Показати бічну панель", "Show Sidebar"),
        ("Сховати бічну панель", "Hide Sidebar"),
        ("Увійти в повноекранний режим", "Enter Full Screen"),
        ("Вийти з повноекранного режиму", "Exit Full Screen"),
        ("Скасувати", "Undo"),
        ("Повторити", "Redo"),
        ("Вирізати", "Cut"),
        ("Копіювати", "Copy"),
        ("Вставити", "Paste"),
        ("Вставити з узгодженням стилю", "Paste and Match Style"),
        ("Вставити й узгодити стиль", "Paste and Match Style"),
        ("Видалити", "Delete"),
        ("Вибрати все", "Select All"),
        ("Пошук", "Find"),
        ("Знайти…", "Find…"),
        ("Знайти й замінити…", "Find and Replace…"),
        ("Знайти далі", "Find Next"),
        ("Знайти назад", "Find Previous"),
        ("Використовувати виділене для пошуку", "Use Selection for Find"),
        ("Перейти до виділеного", "Jump to Selection"),
        ("Правопис і граматика", "Spelling and Grammar"),
        ("Показати правопис і граматику", "Show Spelling and Grammar"),
        ("Перевірити документ зараз", "Check Document Now"),
        ("Заміни", "Substitutions"),
        ("Показати заміни", "Show Substitutions"),
        ("Перетворення", "Transformations"),
        ("Усі великі", "Make Upper Case"),
        ("Усі малі", "Make Lower Case"),
        ("Перші великі", "Capitalize"),
        ("Мовлення", "Speech"),
        ("Почати читання", "Start Speaking"),
        ("Зупинити читання", "Stop Speaking"),
        ("Автозаповнення", "AutoFill"),
        ("Контакт…", "Contact…"),
        ("Паролі…", "Passwords…"),
        ("Кредитна картка…", "Credit Card…"),
        ("Почати диктування…", "Start Dictation…"),
        ("Емодзі та символи", "Emoji & Symbols"),
        ("Довідка PhotoSort", "PhotoSort Help"),
    ]

    private static let normalizedPairs: [(uk: String, en: String, normUK: String, normEN: String)] = {
        pairs.map { uk, en in
            (uk, en, normalize(uk), normalize(en))
        }
    }()

    private static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "...", with: "…")
    }

    private func installObserversIfNeeded() {
        guard !installedObservers else { return }
        installedObservers = true
        let nc = NotificationCenter.default
        let names: [Notification.Name] = [
            NSApplication.didFinishLaunchingNotification,
            NSApplication.didBecomeActiveNotification,
            NSMenu.didBeginTrackingNotification,
            NSMenu.didAddItemNotification,
        ]
        for name in names {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleApply()
            }
        }
    }

    func apply(language: AppLanguage) {
        targetLanguage = language
        installObserversIfNeeded()
        applyNow()
        for delay in [0.05, 0.25, 0.75] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.applyNow()
            }
        }
    }

    private func scheduleApply() {
        guard !isApplying, !pendingWork else { return }
        pendingWork = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingWork = false
            self.applyNow()
        }
    }

    private func applyNow() {
        guard !isApplying else { return }
        guard let menu = NSApp.mainMenu else { return }
        isApplying = true
        defer { isApplying = false }
        translateMenuRecursive(menu, toEnglish: targetLanguage == .en)
    }

    private func translateTitle(_ title: String, toEnglish: Bool) -> String {
        let norm = Self.normalize(title)
        guard !norm.isEmpty else { return title }
        for entry in Self.normalizedPairs {
            if toEnglish && norm == entry.normUK {
                return entry.en
            } else if !toEnglish && norm == entry.normEN {
                return entry.uk
            }
        }
        return title
    }

    private func translateMenuRecursive(_ menu: NSMenu, toEnglish: Bool) {
        let translatedMenuTitle = translateTitle(menu.title, toEnglish: toEnglish)
        if translatedMenuTitle != menu.title {
            menu.title = translatedMenuTitle
        }
        for item in menu.items {
            let newItemTitle = translateTitle(item.title, toEnglish: toEnglish)
            if newItemTitle != item.title {
                item.title = newItemTitle
            }
            if let sub = item.submenu {
                let newSubTitle = translateTitle(sub.title, toEnglish: toEnglish)
                if newSubTitle != sub.title {
                    sub.title = newSubTitle
                }
                translateMenuRecursive(sub, toEnglish: toEnglish)
            }
        }
    }
}

@inline(__always)
func tr(_ uk: String, _ en: String) -> String {
    AppLanguage.current == .uk ? uk : en
}
