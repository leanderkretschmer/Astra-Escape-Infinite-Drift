import Foundation

/// Ausbaubare Module der Raumstation. Reihenfolge = empfohlene Bau-Reihenfolge (aufsteigender Preis).
public enum StationModuleID: String, CaseIterable, Codable, Sendable, Identifiable, Hashable {
    /// Hydroponik-Garten: erzeugt passiv Credits.
    case hydroponics
    /// Hangar / EVA-Schleuse: mehr Spacewalks pro Tag, mehr Sauerstoff, mehr Schrott draußen.
    case hangar
    /// Werkstatt / Recycler: wandelt Schrott ↔ Credits, erzeugt passiv etwas Schrott.
    case workshop
    /// Fusionsreaktor: Kalibrierungs-Minispiel, verstärkt die gesamte Produktion.
    case reactor
    /// Observatorium: Sensor-Scan-Minispiel und zusätzliche tägliche Missionen.
    case observatory

    public var id: String { rawValue }
}

/// Was ein Modul passiv produziert.
public enum StationResource: String, Sendable, Codable {
    case credits
    case scrap
}

/// Passive Produktion: Rate pro Stunde und Lagergrenze in Stunden (danach stoppt sie,
/// tägliches Zurückkommen lohnt sich).
public struct ProductionSpec: Sendable, Equatable {
    public let resource: StationResource
    public let perHour: Double
    public let capHours: Double

    public var capacity: Double { perHour * capHours }
}

public struct StationModuleDefinition: Identifiable, Sendable, Hashable {
    public let id: StationModuleID
    public let title: String
    public let summary: String
    /// SF-Symbol-Name für die UI.
    public let symbol: String
    public let maxLevel: Int
    /// Preis der Stufe 1 (Freischalten).
    public let baseCredits: Int
    public let creditGrowth: Double
    public let baseScrap: Int
    /// Bauzeit pro Zielstufe in Minuten (Stufe n dauert n × Wert).
    public let buildMinutesPerLevel: Double

    /// Preis, um auf `level` auszubauen (Stufe 1 = Freischalten).
    public func price(forLevel level: Int) -> Price {
        let level = max(level, 1)
        let credits = Double(baseCredits) * pow(creditGrowth, Double(level - 1))
        let scrap = Double(baseScrap) * (1 + 0.6 * Double(level - 1))
        return Price(credits: Int((credits / 50).rounded()) * 50, scrap: Int(scrap.rounded()))
    }

    public func buildDuration(forLevel level: Int) -> TimeInterval {
        buildMinutesPerLevel * 60 * Double(max(level, 1))
    }
}

/// Datengetriebene Modul-Definitionen und Stufen-Effekte. Balancing passiert ausschließlich hier.
///
/// Wirtschafts-Rahmen: ein Escape-Run bringt ca. 60–250 Credits und 0–5 Schrott,
/// Anzug-Upgrades kosten ab ~300 Credits. Module sind Langzeitziele.
public enum StationCatalog {
    public static let all: [StationModuleDefinition] = [
        StationModuleDefinition(
            id: .hydroponics, title: "Hydroponik-Garten",
            summary: "Algen und Kräuter für die Crew – der Überschuss wird verkauft. Erzeugt passiv Credits.",
            symbol: "leaf.fill", maxLevel: 5,
            baseCredits: 2_000, creditGrowth: 1.6, baseScrap: 10, buildMinutesPerLevel: 10
        ),
        StationModuleDefinition(
            id: .hangar, title: "Hangar & EVA-Schleuse",
            summary: "Mehr Spacewalks pro Tag, größere Sauerstoffreserve und bessere Bergungsausrüstung.",
            symbol: "figure.walk.motion", maxLevel: 4,
            baseCredits: 3_500, creditGrowth: 1.6, baseScrap: 20, buildMinutesPerLevel: 15
        ),
        StationModuleDefinition(
            id: .workshop, title: "Werkstatt & Recycler",
            summary: "Wandelt Schrott in Credits und umgekehrt. Der Recycler gewinnt passiv Schrott.",
            symbol: "hammer.fill", maxLevel: 4,
            baseCredits: 5_000, creditGrowth: 1.6, baseScrap: 30, buildMinutesPerLevel: 20
        ),
        StationModuleDefinition(
            id: .reactor, title: "Fusionsreaktor",
            summary: "Tägliche Kalibrierung bringt Credits. Jede Stufe verstärkt die gesamte Stationsproduktion.",
            symbol: "atom", maxLevel: 4,
            baseCredits: 8_000, creditGrowth: 1.55, baseScrap: 50, buildMinutesPerLevel: 30
        ),
        StationModuleDefinition(
            id: .observatory, title: "Observatorium",
            summary: "Sensor-Scans nach Rohstoffen und zusätzliche tägliche Missionen mit höherer Belohnung.",
            symbol: "scope", maxLevel: 3,
            baseCredits: 14_000, creditGrowth: 1.5, baseScrap: 90, buildMinutesPerLevel: 45
        ),
    ]

    private static let byID: [StationModuleID: StationModuleDefinition] =
        Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func definition(_ id: StationModuleID) -> StationModuleDefinition {
        guard let definition = byID[id] else { preconditionFailure("Modul \(id) fehlt im Katalog") }
        return definition
    }

    // MARK: Produktion

    /// Basis-Produktion (ohne Reaktor-Bonus) eines Moduls auf einer Stufe.
    public static func production(_ id: StationModuleID, level: Int) -> ProductionSpec? {
        guard level > 0 else { return nil }
        switch id {
        case .hydroponics:
            let rates: [Double] = [20, 28, 36, 46, 58]
            let caps: [Double] = [8, 9, 10, 11, 12]
            let i = min(level, rates.count) - 1
            return ProductionSpec(resource: .credits, perHour: rates[i], capHours: caps[i])
        case .workshop:
            let rates: [Double] = [0.3, 0.4, 0.55, 0.7]
            let caps: [Double] = [8, 9, 10, 12]
            let i = min(level, rates.count) - 1
            return ProductionSpec(resource: .scrap, perHour: rates[i], capHours: caps[i])
        default:
            return nil
        }
    }

    /// Produktions-Multiplikator durch den Reaktor (+8 % pro Stufe).
    public static func reactorBoost(level: Int) -> Double { 1 + 0.08 * Double(max(level, 0)) }

    // MARK: Werkstatt

    /// Credits pro verkauftem Schrott-Teil.
    public static func creditsPerScrapSold(workshopLevel: Int) -> Int {
        [0, 10, 13, 16, 20][min(max(workshopLevel, 0), 4)]
    }

    /// Credits pro gekauftem Schrott-Teil.
    public static func creditsPerScrapBought(workshopLevel: Int) -> Int {
        [0, 60, 50, 42, 35][min(max(workshopLevel, 0), 4)]
    }

    public static func dailyScrapPurchaseLimit(workshopLevel: Int) -> Int { 5 * max(workshopLevel, 0) }
    public static let dailyScrapSaleLimit = 30

    // MARK: Minispiele

    /// Tägliche Spiele: Notreaktor (Stufe 0) 1×, danach 1 + Stufe. Sensor-Scan braucht das Observatorium.
    public static func dailyPlays(_ game: MinigameID, reactorLevel: Int, observatoryLevel: Int) -> Int {
        switch game {
        case .reactorCalibration: 1 + max(reactorLevel, 0)
        case .sensorScan: max(observatoryLevel, 0)
        }
    }

    /// Belohnung eines Minispiels. `quality` 0…1 (Anteil der Treffer).
    public static func minigameReward(_ game: MinigameID, quality: Double, reactorLevel: Int, observatoryLevel: Int) -> Price {
        let q = min(max(quality, 0), 1)
        switch game {
        case .reactorCalibration:
            let base = 20 + 15 * Double(reactorLevel)
            let credits = Int((base * (0.3 + 0.7 * q)).rounded())
            let scrap = q >= 0.99 && reactorLevel >= 2 ? 1 : 0
            return Price(credits: credits, scrap: scrap)
        case .sensorScan:
            let credits = Int(((15 + 10 * Double(observatoryLevel)) * q).rounded())
            let scrap = Int((Double(1 + observatoryLevel) * q).rounded())
            return Price(credits: credits, scrap: scrap)
        }
    }

    // MARK: Hangar / Spacewalk

    public static func dailySpacewalks(hangarLevel: Int) -> Int { 2 + max(hangarLevel, 0) }
    public static func spacewalkOxygen(hangarLevel: Int) -> TimeInterval { 90 + 20 * Double(max(hangarLevel, 0)) }
    public static func spacewalkScrapBonus(hangarLevel: Int) -> Float { 1 + 0.1 * Float(max(hangarLevel, 0)) }

    // MARK: Observatorium / Missionen

    public static func missionSlots(observatoryLevel: Int) -> Int { min(2 + max(observatoryLevel, 0), 5) }
    public static func missionRewardMultiplier(observatoryLevel: Int) -> Double { 1 + 0.2 * Double(max(observatoryLevel, 0)) }

    // MARK: Werbung

    /// Wie viele Stunden Produktion eine Beschleunigung per Werbung sofort gutschreibt.
    public static let adProductionBoostHours: Double = 2
    /// Um so viel verkürzt eine Werbung die Bauzeit (mindestens; alternativ die Hälfte der Restzeit).
    public static let adConstructionSpeedup: TimeInterval = 30 * 60
    public static let dailyAdSpeedups = 4

    /// Kurze Stufen-Beschreibung für die UI.
    public static func perks(_ id: StationModuleID, level: Int) -> [String] {
        guard level > 0 else { return [] }
        switch id {
        case .hydroponics:
            let p = production(id, level: level)!
            return ["\(Int(p.perHour)) Credits/Std.", "Lager \(Int(p.capHours)) Std."]
        case .workshop:
            let p = production(id, level: level)!
            return [
                "Recycler \(String(format: "%.1f", p.perHour).replacingOccurrences(of: ".", with: ",")) Schrott/Std.",
                "Verkauf \(creditsPerScrapSold(workshopLevel: level)) Cr/Teil",
                "Ankauf \(creditsPerScrapBought(workshopLevel: level)) Cr/Teil (max. \(dailyScrapPurchaseLimit(workshopLevel: level))/Tag)",
            ]
        case .reactor:
            return ["Produktion +\(level * 8) %", "\(1 + level) Kalibrierungen/Tag"]
        case .observatory:
            return ["\(missionSlots(observatoryLevel: level)) Missionen/Tag", "\(level) Sensor-Scans/Tag",
                    "Missionsbelohnung +\(level * 20) %"]
        case .hangar:
            return ["\(dailySpacewalks(hangarLevel: level)) Spacewalks/Tag",
                    "Sauerstoff \(Int(spacewalkOxygen(hangarLevel: level))) s",
                    "Schrott draußen +\(level * 10) %"]
        }
    }
}

/// Kurze Minispiele in den Modulen.
public enum MinigameID: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Reaktor-Kalibrierung: Balken im grünen Bereich stoppen.
    case reactorCalibration
    /// Sensor-Scan: Asteroiden-Echos auf dem Radar antippen.
    case sensorScan

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .reactorCalibration: "Reaktor-Kalibrierung"
        case .sensorScan: "Sensor-Scan"
        }
    }

    public var symbol: String {
        switch self {
        case .reactorCalibration: "atom"
        case .sensorScan: "dot.radiowaves.left.and.right"
        }
    }

    /// Modul, in dem das Spiel steht.
    public var module: StationModuleID {
        switch self {
        case .reactorCalibration: .reactor
        case .sensorScan: .observatory
        }
    }
}
