import Foundation

/// Art einer täglichen Mission. Fortschritt kommt aus Ereignissen des `StationManager`.
public enum MissionKind: String, CaseIterable, Codable, Sendable {
    /// Produktion (Garten/Recycler) einsammeln.
    case harvest
    case reactorCalibration
    case sensorScan
    case spacewalk
    /// Hüllenschäden reparieren.
    case repairs
    /// Asteroiden abbauen.
    case mining
    /// Schrott in der Werkstatt umsetzen (Kauf oder Verkauf, in Teilen).
    case recycle
    /// Escape-Runs fliegen.
    case escapeRuns
    /// In EINEM Run eine Mindestdistanz (Meter) erreichen.
    case escapeDistance
    /// In Escape-Runs Credits sammeln (summiert).
    case escapeCredits

    /// Modul, das gebaut sein muss, damit die Mission angeboten wird.
    var requiredModule: StationModuleID? {
        switch self {
        case .sensorScan: .observatory
        case .recycle: .workshop
        default: nil
        }
    }

    public var symbol: String {
        switch self {
        case .harvest: "leaf.fill"
        case .reactorCalibration: "atom"
        case .sensorScan: "dot.radiowaves.left.and.right"
        case .spacewalk: "figure.walk.motion"
        case .repairs: "wrench.and.screwdriver.fill"
        case .mining: "circle.hexagongrid"
        case .recycle: "arrow.3.trianglepath"
        case .escapeRuns: "airplane.departure"
        case .escapeDistance: "ruler"
        case .escapeCredits: "circle.hexagongrid.fill"
        }
    }
}

public struct StationMission: Codable, Sendable, Equatable, Identifiable {
    public let id: Int
    public let kind: MissionKind
    public let target: Int
    public var progress: Int
    /// Grundbelohnung (ohne Observatoriums-Bonus).
    public let reward: Price
    public var isClaimed: Bool

    public var isComplete: Bool { progress >= target }

    public var title: String {
        switch kind {
        case .harvest: "Produktion einsammeln"
        case .reactorCalibration: "Reaktor kalibrieren"
        case .sensorScan: "Sensor-Scan durchführen"
        case .spacewalk: target == 1 ? "Einen Spacewalk absolvieren" : "\(target) Spacewalks absolvieren"
        case .repairs: "\(target) Hüllenschäden reparieren"
        case .mining: "\(target) Asteroiden abbauen"
        case .recycle: "\(target) Schrott in der Werkstatt umsetzen"
        case .escapeRuns: "\(target) Escape-Runs fliegen"
        case .escapeDistance: "In einem Run \(target.formatted()) m schaffen"
        case .escapeCredits: "\(target) Credits in Runs sammeln"
        }
    }
}

enum MissionGenerator {
    /// Erzeugt deterministisch bis zu `count` Missionen für einen Tag.
    static func generate(daySeed: UInt64, built: Set<StationModuleID>, count: Int = 5) -> [StationMission] {
        var rng = SplitMix64(seed: daySeed &* 0x2545_F491_4F6C_DD1D)
        let hasProduction = built.contains(.hydroponics) || built.contains(.workshop)
        var pool = MissionKind.allCases.filter { kind in
            if kind == .harvest { return hasProduction }
            guard let module = kind.requiredModule else { return true }
            return built.contains(module)
        }
        pool.shuffle(using: &rng)
        return pool.prefix(count).enumerated().map { index, kind in
            let target: Int
            let credits: Int
            var scrap = 0
            switch kind {
            case .harvest: target = 1; credits = 40
            case .reactorCalibration: target = 1; credits = 50
            case .sensorScan: target = 1; credits = 60; scrap = 1
            case .spacewalk: target = 1; credits = 60; scrap = 1
            case .repairs: target = Int.random(in: 3...5, using: &rng); credits = 70; scrap = 2
            case .mining: target = Int.random(in: 2...4, using: &rng); credits = 70; scrap = 2
            case .recycle: target = Int.random(in: 5...10, using: &rng); credits = 50; scrap = 1
            case .escapeRuns: target = Int.random(in: 3...5, using: &rng); credits = 60
            case .escapeDistance: target = Int.random(in: 4...8, using: &rng) * 500; credits = 80; scrap = 1
            case .escapeCredits: target = Int.random(in: 10...20, using: &rng) * 10; credits = 70
            }
            return StationMission(id: index, kind: kind, target: target, progress: 0,
                                  reward: Price(credits: credits, scrap: scrap), isClaimed: false)
        }
    }
}

// MARK: - Spacewalk

/// Ablauf eines Spacewalks (vom `StationManager` beim Start erzeugt, deterministisch per Seed).
public struct SpacewalkPlan: Sendable, Equatable, Codable {
    public let seed: UInt64
    public let damageCount: Int
    /// Erz-Ausbeute je Asteroid (Einheiten).
    public let asteroidYields: [Int]
    public let oxygen: TimeInterval
    public let tetherRange: Float
    public let repairSpeedMultiplier: Float
    /// Schrott-Multiplikator (Bergungsbucht × Hangar).
    public let scrapMultiplier: Float
    /// Notfall-Einsatz: ID des Hüllenbruchs, der repariert werden muss (sonst freiwilliger Ausflug).
    public var incidentID: Int? = nil
    /// Einschlagstelle des Notfalls.
    public var breachSite: IncidentSite? = nil
}

public enum SpacewalkRules {
    public static let scrapPerRepair = 2
    public static let creditsPerRepair = 8
    public static let creditsPerOre = 2
    /// Sekunden Halten für eine Reparatur bei Multiplikator 1.
    public static let repairSeconds: Float = 2.6
    /// Sekunden Halten zum Abbau eines Asteroiden.
    public static let miningSeconds: Float = 3.2

    static func plan(seed: UInt64, oxygen: TimeInterval, stats: StationStats, hangarLevel: Int) -> SpacewalkPlan {
        var rng = SplitMix64(seed: seed)
        let damage = Int.random(in: 4...5, using: &rng)
        let asteroids = Int.random(in: 3...4, using: &rng)
        return SpacewalkPlan(
            seed: seed,
            damageCount: damage,
            asteroidYields: (0..<asteroids).map { _ in Int.random(in: 2...4, using: &rng) },
            oxygen: oxygen,
            tetherRange: stats.tetherRange,
            repairSpeedMultiplier: stats.repairSpeedMultiplier,
            scrapMultiplier: stats.scrapFindMultiplier * StationCatalog.spacewalkScrapBonus(hangarLevel: hangarLevel)
        )
    }

    /// Belohnung: hauptsächlich Schrott (ca. 5–30), wenige Credits.
    public static func reward(repairs: Int, ore: Int, scrapMultiplier: Float) -> Price {
        let rawScrap = Float(max(repairs, 0) * scrapPerRepair + max(ore, 0))
        return Price(
            credits: max(repairs, 0) * creditsPerRepair + max(ore, 0) * creditsPerOre,
            scrap: Int((rawScrap * max(scrapMultiplier, 1)).rounded())
        )
    }
}
