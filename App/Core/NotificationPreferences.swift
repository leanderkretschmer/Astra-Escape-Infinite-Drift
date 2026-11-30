import SwiftUI
import UserNotifications

/// Benachrichtigungs-Einstellungen. Gilt für Hinweise im Spiel (Banner) UND für lokale
/// Push-Benachrichtigungen, wenn die App im Hintergrund ist.
///
/// Andere Systeme (Stationsereignisse, Produktion, Bau, Missionen) fragen vor dem Senden
/// `NotificationPreferences.shared.allows(_:)` ab.
@MainActor
@Observable
final class NotificationPreferences {
    static let shared = NotificationPreferences()

    enum Category: String, CaseIterable, Identifiable {
        /// Notfälle in der Station: Fehler im System, Kabelbrand, Bauteil defekt, Asteroideneinschlag
        case stationEvents
        /// Produktionslager (Hydroponik/Recycler) ist voll
        case productionFull
        /// Ein Modul ist fertig gebaut
        case constructionDone
        /// Neue tägliche Missionen / Minispiele wieder verfügbar
        case dailyMissions

        var id: String { rawValue }

        var title: String {
            switch self {
            case .stationEvents: "Stationsnotfälle"
            case .productionFull: "Lager voll"
            case .constructionDone: "Bau abgeschlossen"
            case .dailyMissions: "Neue Missionen"
            }
        }

        var detail: String {
            switch self {
            case .stationEvents: "Defekte, Kabelschäden, Asteroideneinschläge"
            case .productionFull: "Garten oder Recycler muss geleert werden"
            case .constructionDone: "Ein Modul ist fertig"
            case .dailyMissions: "Täglich neue Aufgaben"
            }
        }

        var symbol: String {
            switch self {
            case .stationEvents: "exclamationmark.triangle.fill"
            case .productionFull: "leaf.fill"
            case .constructionDone: "hammer.fill"
            case .dailyMissions: "checklist"
            }
        }
    }

    /// Hinweise im Spiel (Banner oben).
    var inGameBanners: Bool { didSet { save() } }
    /// Push-Benachrichtigungen, wenn die App nicht offen ist (benötigt System-Erlaubnis).
    var pushEnabled: Bool { didSet { save() } }
    private(set) var categories: Set<Category>
    /// System-Erlaubnis für Push (wird bei `refreshAuthorization()` aktualisiert).
    private(set) var authorization: UNAuthorizationStatus = .notDetermined

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        inGameBanners = defaults.object(forKey: "astra.notify.banners") as? Bool ?? true
        pushEnabled = defaults.object(forKey: "astra.notify.push") as? Bool ?? false
        if let stored = defaults.array(forKey: "astra.notify.categories") as? [String] {
            categories = Set(stored.compactMap(Category.init(rawValue:)))
        } else {
            categories = Set(Category.allCases)
        }
    }

    func isEnabled(_ category: Category) -> Bool { categories.contains(category) }

    func setEnabled(_ category: Category, _ enabled: Bool) {
        if enabled { categories.insert(category) } else { categories.remove(category) }
        save()
    }

    /// Darf ein Hinweis dieser Kategorie gezeigt werden? `push` = Hintergrund-Benachrichtigung.
    func allows(_ category: Category, push: Bool = false) -> Bool {
        guard categories.contains(category) else { return false }
        if push {
            return pushEnabled && (authorization == .authorized || authorization == .provisional)
        }
        return inGameBanners
    }

    /// Push einschalten: fragt bei Bedarf die System-Erlaubnis an.
    func enablePush() async {
        let center = UNUserNotificationCenter.current()
        if authorization == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        await refreshAuthorization()
        pushEnabled = authorization == .authorized || authorization == .provisional
    }

    func refreshAuthorization() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorization = settings.authorizationStatus
    }

    private func save() {
        defaults.set(inGameBanners, forKey: "astra.notify.banners")
        defaults.set(pushEnabled, forKey: "astra.notify.push")
        defaults.set(categories.map(\.rawValue).sorted(), forKey: "astra.notify.categories")
    }
}
