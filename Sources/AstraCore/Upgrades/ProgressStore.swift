import Foundation

public struct Wallet: Sendable, Equatable, Codable {
    public var credits: Int
    public var scrap: Int

    public init(credits: Int = 0, scrap: Int = 0) {
        self.credits = credits
        self.scrap = scrap
    }

    public func canAfford(_ price: Price) -> Bool {
        credits >= price.credits && scrap >= price.scrap
    }

    public func missing(for price: Price) -> Price {
        Price(credits: max(0, price.credits - credits), scrap: max(0, price.scrap - scrap))
    }
}

/// Versionierter Spielstand. Upgrade-Stufen als `[String: Int]`, damit
/// entfernte/umbenannte Upgrades alte Spielstände nicht unlesbar machen.
public struct SaveGame: Sendable, Equatable, Codable {
    public var version = 1
    public var wallet = Wallet()
    public var levels: [String: Int] = [:]
    public var highscore = 0
    public var bestDistance: Double = 0
    /// Cheat „unendlich Geld“ (optional, damit alte Spielstände lesbar bleiben).
    public var infiniteFunds: Bool?

    public init() {}
}

public protocol ProgressStore {
    func load() -> SaveGame?
    func save(_ game: SaveGame)
}

/// Einfache Persistenz in UserDefaults (JSON). Für Cloud-Sync später durch
/// eine CloudKit-/iCloud-KVS-Implementierung desselben Protokolls ersetzbar.
public final class UserDefaultsProgressStore: ProgressStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "astra.savegame.v1") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> SaveGame? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(SaveGame.self, from: data)
    }

    public func save(_ game: SaveGame) {
        guard let data = try? JSONEncoder().encode(game) else { return }
        defaults.set(data, forKey: key)
    }
}

/// Für Tests und SwiftUI-Previews.
public final class InMemoryProgressStore: ProgressStore {
    public private(set) var saved: SaveGame?

    public init(initial: SaveGame? = nil) {
        saved = initial
    }

    public func load() -> SaveGame? { saved }
    public func save(_ game: SaveGame) { saved = game }
}
