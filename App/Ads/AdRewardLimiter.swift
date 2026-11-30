import Foundation

/// Tageslimits für Belohnungs-Werbung. Begrenzte Angebote halten Werbung wertvoll
/// (kein unendlicher Geldhahn) und geben einen Grund, am nächsten Tag wiederzukommen.
/// Zählt pro Platzierung und Kalendertag (lokale Zeitzone), gespeichert in UserDefaults.
@MainActor
enum AdRewardLimiter {
    /// Maximal so oft pro Tag; Platzierungen ohne Eintrag sind unbegrenzt
    /// (z. B. `revive`, das ohnehin einmal pro Run begrenzt ist).
    static let dailyLimits: [RewardedPlacement: Int] = [
        .adUpgrade: 2,
        .coinTopUp: 5,
        .doubleRunCredits: 8,
        .spacewalkBonus: 3,
        .dailyBonus: 1,
        .moduleSpeedup: 4,
    ]

    /// Upgrade per Werbung nur für die ersten Stufen (frühes Erfolgserlebnis, später kaufen).
    static let adUpgradeMaxLevel = 3

    /// Credit-Zuschuss: fester Sockel plus Anteil des Preises, nie mehr als der Fehlbetrag.
    static func topUpAmount(missing: Int, price: Int) -> Int {
        min(missing, 60 + price / 10)
    }

    static func remaining(_ placement: RewardedPlacement, defaults: UserDefaults = .standard) -> Int {
        guard let limit = dailyLimits[placement] else { return .max }
        return max(0, limit - used(placement, defaults: defaults))
    }

    static func canUse(_ placement: RewardedPlacement) -> Bool {
        remaining(placement) > 0
    }

    static func record(_ placement: RewardedPlacement, defaults: UserDefaults = .standard) {
        defaults.set(used(placement, defaults: defaults) + 1, forKey: key(placement))
    }

    private static func used(_ placement: RewardedPlacement, defaults: UserDefaults) -> Int {
        defaults.integer(forKey: key(placement))
    }

    private static func key(_ placement: RewardedPlacement) -> String {
        let day = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return "astra.ads.\(placement.rawValue).\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
    }
}
