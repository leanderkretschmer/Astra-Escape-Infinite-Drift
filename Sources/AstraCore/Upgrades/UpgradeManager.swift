import Foundation
import Observation

public enum PurchaseResult: Sendable, Equatable {
    case purchased(newLevel: Int)
    case maxLevelReached
    case insufficientFunds(missing: Price)
}

/// Werte der Station, die außerhalb des Escape-Runs wirken (Hub / Spacewalk).
public struct StationStats: Sendable, Equatable {
    public var repairSpeedMultiplier: Float
    public var tetherRange: Float
    public var scrapFindMultiplier: Float
}

/// Verwaltet Währung, Upgrade-Stufen, Highscore und Persistenz.
/// Einzige Quelle der Wahrheit für die Shop-UI und für das Loadout eines Runs.
@MainActor
@Observable
public final class UpgradeManager {
    public private(set) var wallet: Wallet
    public private(set) var highscore: Int
    public private(set) var bestDistance: Double
    /// Cheat aktiv: Käufe kosten nichts, Brieftasche bleibt voll.
    public private(set) var hasInfiniteFunds: Bool

    /// Anzeige-/Startwerte der Brieftasche bei aktivem Cheat.
    public static let cheatWallet = Wallet(credits: 9_999_999, scrap: 99_999)
    private var levels: [UpgradeID: Int]

    @ObservationIgnored private let store: any ProgressStore

    public init(store: any ProgressStore) {
        self.store = store
        let save = store.load() ?? SaveGame()
        wallet = save.wallet
        highscore = save.highscore
        bestDistance = save.bestDistance
        hasInfiniteFunds = save.infiniteFunds ?? false
        var parsed: [UpgradeID: Int] = [:]
        for (key, value) in save.levels {
            guard let id = UpgradeID(rawValue: key) else { continue }
            parsed[id] = min(max(value, 0), UpgradeCatalog.definition(id).maxLevel)
        }
        levels = parsed
    }

    // MARK: Abfragen

    public func level(of id: UpgradeID) -> Int {
        levels[id] ?? 0
    }

    public func isMaxed(_ id: UpgradeID) -> Bool {
        level(of: id) >= UpgradeCatalog.definition(id).maxLevel
    }

    /// Preis der nächsten Stufe, `nil` wenn bereits maximal.
    public func nextPrice(for id: UpgradeID) -> Price? {
        guard !isMaxed(id) else { return nil }
        return UpgradeCatalog.definition(id).price(forLevel: level(of: id) + 1)
    }

    public func canPurchase(_ id: UpgradeID) -> Bool {
        guard let price = nextPrice(for: id) else { return false }
        return hasInfiniteFunds || wallet.canAfford(price)
    }

    // MARK: Aktionen

    @discardableResult
    public func purchase(_ id: UpgradeID) -> PurchaseResult {
        guard let price = nextPrice(for: id) else { return .maxLevelReached }
        guard hasInfiniteFunds || wallet.canAfford(price) else {
            return .insufficientFunds(missing: wallet.missing(for: price))
        }
        if !hasInfiniteFunds {
            wallet.credits -= price.credits
            wallet.scrap -= price.scrap
        }
        let newLevel = level(of: id) + 1
        levels[id] = newLevel
        persist()
        return .purchased(newLevel: newLevel)
    }

    /// Bucht die Ausbeute eines Runs. Liefert `true` bei neuem Highscore.
    @discardableResult
    public func record(run: RunStats) -> Bool {
        wallet.credits += run.credits
        wallet.scrap += run.scrap
        bestDistance = max(bestDistance, run.distance)
        let isNewHighscore = run.score > highscore
        if isNewHighscore { highscore = run.score }
        persist()
        return isNewHighscore
    }

    /// Für Spacewalk-Belohnungen, Debug-Menü etc.
    public func deposit(credits: Int = 0, scrap: Int = 0) {
        wallet.credits += max(credits, 0)
        wallet.scrap += max(scrap, 0)
        persist()
    }

    // MARK: Cheat

    /// Aktiviert „unendlich Geld“ und setzt alle Upgrades auf die Höchststufe.
    public func activateCheat() {
        hasInfiniteFunds = true
        wallet = Self.cheatWallet
        for definition in UpgradeCatalog.all {
            levels[definition.id] = definition.maxLevel
        }
        persist()
    }

    /// Schaltet „unendlich Geld“ wieder aus (Freischaltungen bleiben).
    public func deactivateCheat() {
        hasInfiniteFunds = false
        persist()
    }

    /// Schaltet die nächste Stufe ohne Bezahlung frei (Belohnungs-Werbung „Upgrade per Werbung“).
    @discardableResult
    public func grantNextLevel(_ id: UpgradeID) -> Bool {
        guard !isMaxed(id) else { return false }
        levels[id] = level(of: id) + 1
        persist()
        return true
    }

    /// Bezahlt einen Preis aus der gemeinsamen Brieftasche (z. B. Stationsmodule, Minispiele).
    /// Liefert `false` und ändert nichts, wenn das Guthaben nicht reicht.
    @discardableResult
    public func spend(_ price: Price) -> Bool {
        if hasInfiniteFunds { return true }
        guard wallet.canAfford(price) else { return false }
        wallet.credits -= price.credits
        wallet.scrap -= price.scrap
        persist()
        return true
    }

    // MARK: Abgeleitete Werte

    private func effect(_ id: UpgradeID) -> Float {
        UpgradeCatalog.definition(id).effect(atLevel: level(of: id))
    }

    public var loadout: RunLoadout {
        var loadout = RunLoadout()
        loadout.forwardSpeedMultiplier = 1 + effect(.thrusterOutput)
        loadout.lateralSpeedMultiplier = 1 + effect(.maneuverJets)
        loadout.maneuverabilityMultiplier = 1 + effect(.maneuverJets) * 1.25
        loadout.powerUpDurationMultiplier = 1 + effect(.powerCells)
        loadout.magnetRadius = effect(.creditMagnet)
        loadout.startsWithShield = effect(.shieldEmitter) > 0
        loadout.powerUpChanceMultiplier = 1 + effect(.sensorArray)
        loadout.scrapChanceMultiplier = 1 + effect(.salvageBay)
        loadout.launchBoostDistance = effect(.airlockCatapult)
        return loadout
    }

    public var stationStats: StationStats {
        StationStats(
            repairSpeedMultiplier: 1 + effect(.repairTools),
            tetherRange: 25 + Float(level(of: .airlockCatapult)) * 5,
            scrapFindMultiplier: 1 + effect(.salvageBay)
        )
    }

    private func persist() {
        var save = SaveGame()
        save.wallet = wallet
        save.highscore = highscore
        save.bestDistance = bestDistance
        save.infiniteFunds = hasInfiniteFunds ? true : nil
        save.levels = Dictionary(uniqueKeysWithValues: levels.map { ($0.key.rawValue, $0.value) })
        store.save(save)
    }
}
