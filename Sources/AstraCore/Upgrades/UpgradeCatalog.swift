import Foundation

public enum UpgradeCategory: String, Sendable, CaseIterable, Codable, Identifiable {
    case suit
    case station

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .suit: "Anzug & Jetpack"
        case .station: "Station"
        }
    }
}

public enum UpgradeID: String, Sendable, CaseIterable, Codable, Hashable {
    // Anzug / Jetpack
    case thrusterOutput
    case maneuverJets
    case powerCells
    case creditMagnet
    case shieldEmitter
    // Station
    case repairTools
    case airlockCatapult
    case sensorArray
    case salvageBay
}

public enum EffectUnit: Sendable, Hashable {
    case percent
    case meters
    case toggle
}

public struct Price: Sendable, Hashable, Codable {
    public var credits: Int
    public var scrap: Int

    public init(credits: Int = 0, scrap: Int = 0) {
        self.credits = credits
        self.scrap = scrap
    }
}

public struct UpgradeDefinition: Identifiable, Sendable, Hashable {
    public let id: UpgradeID
    public let category: UpgradeCategory
    public let title: String
    public let summary: String
    /// SF-Symbol-Name für die UI.
    public let symbol: String
    public let maxLevel: Int
    public let baseCreditCost: Int
    public let creditCostGrowth: Double
    public let scrapCostPerLevel: Int
    /// Effekt = 0 auf Stufe 0, sonst `effectBase + effectPerLevel × level`.
    public let effectBase: Float
    public let effectPerLevel: Float
    public let unit: EffectUnit

    /// Preis, um von `level - 1` auf `level` aufzurüsten.
    public func price(forLevel level: Int) -> Price {
        let raw = Double(baseCreditCost) * pow(creditCostGrowth, Double(max(level - 1, 0)))
        return Price(
            credits: Int((raw / 10).rounded()) * 10,
            scrap: scrapCostPerLevel * level
        )
    }

    public func effect(atLevel level: Int) -> Float {
        level <= 0 ? 0 : effectBase + effectPerLevel * Float(min(level, maxLevel))
    }

    public func formattedEffect(atLevel level: Int) -> String {
        let value = effect(atLevel: level)
        switch unit {
        case .percent:
            return "+\(Int((value * 100).rounded())) %"
        case .meters:
            return value == 0 ? "–" : String(format: "%.1f m", value).replacingOccurrences(of: ".0 m", with: " m")
        case .toggle:
            return value > 0 ? "Aktiv" : "Inaktiv"
        }
    }
}

/// Zentrale, datengetriebene Liste aller Upgrades.
/// Balancing passiert ausschließlich hier.
public enum UpgradeCatalog {
    public static let all: [UpgradeDefinition] = [
        // MARK: Anzug & Jetpack
        UpgradeDefinition(
            id: .thrusterOutput, category: .suit,
            title: "Schubdüsen",
            summary: "Höhere Basis-Geschwindigkeit – mehr Distanz, mehr Punkte.",
            symbol: "flame.fill",
            maxLevel: 10, baseCreditCost: 300, creditCostGrowth: 1.42, scrapCostPerLevel: 1,
            effectBase: 0, effectPerLevel: 0.04, unit: .percent
        ),
        UpgradeDefinition(
            id: .maneuverJets, category: .suit,
            title: "Manövrierdüsen",
            summary: "Schnelleres, direkteres Ausweichen auf der 2D-Ebene.",
            symbol: "arrow.up.and.down.and.arrow.left.and.right",
            maxLevel: 10, baseCreditCost: 250, creditCostGrowth: 1.42, scrapCostPerLevel: 1,
            effectBase: 0, effectPerLevel: 0.05, unit: .percent
        ),
        UpgradeDefinition(
            id: .powerCells, category: .suit,
            title: "Energiezellen",
            summary: "Power-ups (Schild, Multiplikator, Boost) halten länger.",
            symbol: "battery.100.bolt",
            maxLevel: 8, baseCreditCost: 400, creditCostGrowth: 1.5, scrapCostPerLevel: 2,
            effectBase: 0, effectPerLevel: 0.12, unit: .percent
        ),
        UpgradeDefinition(
            id: .creditMagnet, category: .suit,
            title: "Credit-Magnet",
            summary: "Zieht Credits und Schrott im Umkreis automatisch an.",
            symbol: "smallcircle.filled.circle",
            maxLevel: 6, baseCreditCost: 650, creditCostGrowth: 1.6, scrapCostPerLevel: 3,
            effectBase: 0.5, effectPerLevel: 0.5, unit: .meters
        ),
        UpgradeDefinition(
            id: .shieldEmitter, category: .suit,
            title: "Start-Schild",
            summary: "Jeder Run beginnt mit einem aktiven Schild.",
            symbol: "shield.lefthalf.filled",
            maxLevel: 1, baseCreditCost: 4_000, creditCostGrowth: 1, scrapCostPerLevel: 60,
            effectBase: 0, effectPerLevel: 1, unit: .toggle
        ),

        // MARK: Station
        UpgradeDefinition(
            id: .repairTools, category: .station,
            title: "Reparatur-Werkzeug",
            summary: "Schnellere Hüllenreparatur beim Spacewalk.",
            symbol: "wrench.and.screwdriver.fill",
            maxLevel: 8, baseCreditCost: 350, creditCostGrowth: 1.5, scrapCostPerLevel: 4,
            effectBase: 0, effectPerLevel: 0.15, unit: .percent
        ),
        UpgradeDefinition(
            id: .airlockCatapult, category: .station,
            title: "Luftschleusen-Katapult",
            summary: "Startet jeden Run mit Boost und verlängert die Spacewalk-Leine.",
            symbol: "door.left.hand.open",
            maxLevel: 8, baseCreditCost: 500, creditCostGrowth: 1.55, scrapCostPerLevel: 3,
            effectBase: 0, effectPerLevel: 40, unit: .meters
        ),
        UpgradeDefinition(
            id: .sensorArray, category: .station,
            title: "Sensor-Array",
            summary: "Ortet mehr Power-ups im Asteroidenfeld.",
            symbol: "antenna.radiowaves.left.and.right",
            maxLevel: 8, baseCreditCost: 450, creditCostGrowth: 1.5, scrapCostPerLevel: 3,
            effectBase: 0, effectPerLevel: 0.10, unit: .percent
        ),
        UpgradeDefinition(
            id: .salvageBay, category: .station,
            title: "Bergungsbucht",
            summary: "Mehr Schrott-Teile im Escape-Run und beim Spacewalk.",
            symbol: "shippingbox.fill",
            maxLevel: 6, baseCreditCost: 500, creditCostGrowth: 1.6, scrapCostPerLevel: 2,
            effectBase: 0, effectPerLevel: 0.15, unit: .percent
        ),
    ]

    private static let byID: [UpgradeID: UpgradeDefinition] =
        Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    public static func definition(_ id: UpgradeID) -> UpgradeDefinition {
        guard let definition = byID[id] else {
            preconditionFailure("Upgrade \(id) fehlt im Katalog")
        }
        return definition
    }

    public static func definitions(in category: UpgradeCategory) -> [UpgradeDefinition] {
        all.filter { $0.category == category }
    }
}
