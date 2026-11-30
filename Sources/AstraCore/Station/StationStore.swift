import Foundation

/// Laufender Ausbau eines Moduls (es gibt einen Bautrupp – immer nur ein Auftrag gleichzeitig).
public struct ConstructionJob: Codable, Sendable, Equatable {
    public var module: StationModuleID
    public var targetLevel: Int
    public var finishesAt: Date
}

/// Lager einer passiven Produktion: bereits gutgeschriebene Menge + Zeitpunkt der letzten Abrechnung.
struct ProductionBank: Codable, Sendable, Equatable {
    var stored: Double
    var lastAccrual: Date
}

/// Tageszähler (Minispiele, Spacewalks, Werbe-Beschleunigungen …). Wird beim Tageswechsel geleert.
struct DailyLedger: Codable, Sendable, Equatable {
    var day = ""
    var counters: [String: Int] = [:]

    subscript(_ key: DailyCounter) -> Int {
        get { counters[key.rawValue] ?? 0 }
        set { counters[key.rawValue] = newValue }
    }
}

enum DailyCounter: String {
    case reactorCalibration = "minigame.reactorCalibration"
    case sensorScan = "minigame.sensorScan"
    case spacewalk
    case extraSpacewalk
    case adSpeedup
    case scrapBought = "workshop.buy"
    case scrapSold = "workshop.sell"

    static func minigame(_ game: MinigameID) -> DailyCounter {
        switch game {
        case .reactorCalibration: .reactorCalibration
        case .sensorScan: .sensorScan
        }
    }
}

/// Spielstand der Station – bewusst getrennt vom `SaveGame` des `UpgradeManager`.
public struct StationSave: Codable, Sendable, Equatable {
    public var version = 1
    var levels: [String: Int] = [:]
    var construction: ConstructionJob?
    var banks: [String: ProductionBank] = [:]
    var ledger = DailyLedger()
    var missions: [StationMission] = []
    /// Anzahl gestarteter Spacewalks insgesamt (für Seeds).
    var spacewalkCounter = 0
    /// Stationsnotfälle (optional, damit ältere Spielstände weiter dekodieren).
    var incidents: IncidentState?

    public init() {}
}

public protocol StationStore {
    func load() -> StationSave?
    func save(_ save: StationSave)
}

/// Persistenz in UserDefaults unter eigenem Schlüssel.
public final class UserDefaultsStationStore: StationStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "astra.station.v1") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> StationSave? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(StationSave.self, from: data)
    }

    public func save(_ save: StationSave) {
        guard let data = try? JSONEncoder().encode(save) else { return }
        defaults.set(data, forKey: key)
    }
}

/// Für Tests und Previews.
public final class InMemoryStationStore: StationStore {
    public private(set) var saved: StationSave?

    public init(initial: StationSave? = nil) {
        saved = initial
    }

    public func load() -> StationSave? { saved }
    public func save(_ save: StationSave) { saved = save }
}
