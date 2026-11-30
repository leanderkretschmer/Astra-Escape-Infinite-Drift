import Foundation
import Observation

public enum BuildResult: Sendable, Equatable {
    case started(finishesAt: Date)
    case maxLevelReached
    /// Der Bautrupp arbeitet bereits an einem anderen Auftrag.
    case constructionBusy
    case insufficientFunds(missing: Price)
}

/// Ereignisse, die Missionsfortschritt erzeugen.
public enum StationEvent: Sendable, Equatable {
    case harvest
    case minigame(MinigameID)
    case spacewalk
    case repairs(Int)
    case mined(Int)
    case recycled(Int)
    /// Ein Escape-Run ist beendet (Distanz in Metern, gesammelte Credits).
    case escapeRun(distance: Int, credits: Int)
}

/// Verwaltet die ausbaubare Station: Modul-Stufen, Bauaufträge, passive Produktion,
/// Werkstatt-Handel, Minispiel- und Spacewalk-Tageslimits sowie tägliche Missionen.
///
/// Bezahlt wird ausschließlich über die gemeinsame Brieftasche des `UpgradeManager`
/// (`spend`/`deposit`); der eigene Zustand liegt in einem separaten `StationStore`.
/// Alle zeitabhängigen Berechnungen laufen über die injizierte `clock` (testbar).
@MainActor
@Observable
public final class StationManager {
    public private(set) var levels: [StationModuleID: Int] = [:]
    public private(set) var construction: ConstructionJob?
    /// Alle Missionen des Tages (aktiv sind die ersten `missionSlots`).
    public private(set) var missions: [StationMission] = []
    /// Plan des laufenden Spacewalks (zwischen `beginSpacewalk` und `finishSpacewalk`).
    public private(set) var activeSpacewalk: SpacewalkPlan?
    /// Zeitpunkt des letzten `refresh()` – Views mit Produktion/Countdown hängen daran.
    public private(set) var now: Date

    /// Notfälle (Planer-Zustand inkl. offener Notfälle).
    public private(set) var incidentState = IncidentState(seed: 0)
    /// Offene Notfälle, älteste zuerst.
    public var incidents: [StationIncident] { incidentState.open }
    /// Erzeugt der Planer neue Notfälle? (Produktiv an, in Tests nur bei Bedarf.)
    @ObservationIgnored public var incidentsEnabled = false {
        didSet { if incidentsEnabled != oldValue { refresh() } }
    }
    @ObservationIgnored public var incidentRules = IncidentRules.standard

    private var banks: [StationModuleID: ProductionBank] = [:]
    private var ledger = DailyLedger()
    private var spacewalkCounter = 0

    @ObservationIgnored public let upgrades: UpgradeManager
    @ObservationIgnored private let store: any StationStore
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let calendar: Calendar

    public init(upgrades: UpgradeManager, store: any StationStore,
                clock: @escaping () -> Date = Date.init, calendar: Calendar = .current) {
        self.upgrades = upgrades
        self.store = store
        self.clock = clock
        self.calendar = calendar
        now = clock()
        let save = store.load() ?? StationSave()
        for (key, value) in save.levels {
            guard let id = StationModuleID(rawValue: key) else { continue }
            levels[id] = min(max(value, 0), StationCatalog.definition(id).maxLevel)
        }
        for (key, value) in save.banks {
            guard let id = StationModuleID(rawValue: key) else { continue }
            banks[id] = value
        }
        construction = save.construction
        ledger = save.ledger
        missions = save.missions
        spacewalkCounter = save.spacewalkCounter
        incidentState = save.incidents ?? IncidentState(seed: UInt64(max(0, clock().timeIntervalSince1970)))
        refresh()
    }

    // MARK: - Zeit

    /// Schließt fällige Bauaufträge ab und setzt Tageszähler/Missionen beim Tageswechsel zurück.
    public func refresh() {
        let current = clock()
        now = current
        var changed = false
        if let job = construction, job.finishesAt <= current {
            settleAllBanks(at: job.finishesAt)
            levels[job.module] = job.targetLevel
            if banks[job.module] == nil, StationCatalog.production(job.module, level: job.targetLevel) != nil {
                banks[job.module] = ProductionBank(stored: 0, lastAccrual: job.finishesAt)
            }
            construction = nil
            changed = true
        }
        let day = Self.dayKey(current, calendar: calendar)
        if ledger.day != day {
            ledger = DailyLedger(day: day)
            missions = MissionGenerator.generate(daySeed: Self.daySeed(current, calendar: calendar), built: builtModules)
            changed = true
        }
        if incidentsEnabled, advanceIncidents(to: current) { changed = true }
        if changed { persist() }
    }

    // MARK: - Notfälle

    /// Plant/erzeugt fällige Notfälle. Produktion wird vor jedem neuen Notfall abgerechnet,
    /// damit der Abzug erst ab dem Einschlag gilt.
    private func advanceIncidents(to date: Date) -> Bool {
        var copy = incidentState
        let previousNext = copy.nextAt
        let created = IncidentPlanner.advance(&copy, now: date, built: builtModules, rules: incidentRules)
        guard !created.isEmpty || copy.nextAt != previousNext else { return false }
        for incident in created {
            settleAllBanks(at: incident.startedAt)
            incidentState.open.append(incident)
        }
        incidentState.serial = copy.serial
        incidentState.nextAt = copy.nextAt
        return true
    }

    public func incident(_ id: Int) -> StationIncident? { incidentState.open.first { $0.id == id } }

    /// Behebt einen Notfall und bucht die kleine Belohnung.
    @discardableResult
    public func resolveIncident(_ id: Int) -> Price? {
        guard let reward = removeIncident(id) else { return nil }
        upgrades.deposit(credits: reward.credits, scrap: reward.scrap)
        persist()
        return reward
    }

    /// Entfernt den Notfall (Produktion bis jetzt mit Abzug abgerechnet) und liefert die Belohnung.
    private func removeIncident(_ id: Int) -> Price? {
        guard let index = incidentState.open.firstIndex(where: { $0.id == id }) else { return nil }
        settleAllBanks(at: clock())
        let incident = incidentState.open.remove(at: index)
        return IncidentRules.reward(incident.kind)
    }

    /// Die nächsten geplanten Notfälle (für lokale Benachrichtigungen).
    public func incidentForecast(limit: Int = 3) -> [StationIncident] {
        guard incidentsEnabled else { return [] }
        return IncidentPlanner.forecast(incidentState, built: builtModules, limit: limit, rules: incidentRules)
    }

    /// Debug/UI-Tests: löst sofort einen Notfall der Art aus.
    @discardableResult
    public func triggerIncident(_ kind: IncidentKind, site: IncidentSite? = nil) -> StationIncident? {
        refresh()
        settleAllBanks(at: clock())
        guard let incident = IncidentPlanner.trigger(kind, in: &incidentState, now: clock(), built: builtModules,
                                                     site: site) else { return nil }
        persist()
        return incident
    }

    // MARK: - Zeitpunkte für Benachrichtigungen

    /// Wann das Lager des Moduls voll ist (`nil` = keine Produktion oder schon voll).
    public func storageFullDate(_ id: StationModuleID) -> Date? {
        guard let spec = production(of: id), spec.perHour > 0, banks[id] != nil else { return nil }
        let current = clock()
        let missing = spec.capacity - pending(id, at: current)
        guard missing > 0.0001 else { return nil }
        return current.addingTimeInterval(missing / spec.perHour * 3600)
    }

    /// Beginn des nächsten Tages (neue Missionen, Minispiele, Spacewalks).
    public var nextDayStart: Date {
        let start = calendar.startOfDay(for: clock())
        return calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func daySeed(_ date: Date, calendar: Calendar) -> UInt64 {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return UInt64(max(0, (c.year ?? 0) * 10_000 + (c.month ?? 0) * 100 + (c.day ?? 0)))
    }

    // MARK: - Module & Ausbau

    public func level(of id: StationModuleID) -> Int { levels[id] ?? 0 }
    public func isBuilt(_ id: StationModuleID) -> Bool { level(of: id) > 0 }
    public var builtModules: Set<StationModuleID> { Set(levels.filter { $0.value > 0 }.keys) }

    public func isMaxed(_ id: StationModuleID) -> Bool {
        level(of: id) >= StationCatalog.definition(id).maxLevel
    }

    public func isUnderConstruction(_ id: StationModuleID) -> Bool { construction?.module == id }

    /// Preis der nächsten Stufe, `nil` wenn maximal ausgebaut.
    public func nextPrice(for id: StationModuleID) -> Price? {
        guard !isMaxed(id) else { return nil }
        return StationCatalog.definition(id).price(forLevel: level(of: id) + 1)
    }

    public func nextBuildDuration(for id: StationModuleID) -> TimeInterval? {
        guard !isMaxed(id) else { return nil }
        return StationCatalog.definition(id).buildDuration(forLevel: level(of: id) + 1)
    }

    public func canBuild(_ id: StationModuleID) -> Bool {
        guard construction == nil, let price = nextPrice(for: id) else { return false }
        return upgrades.wallet.canAfford(price)
    }

    /// Bezahlt die nächste Stufe und startet den Bau.
    @discardableResult
    public func build(_ id: StationModuleID) -> BuildResult {
        refresh()
        guard let price = nextPrice(for: id), let duration = nextBuildDuration(for: id) else { return .maxLevelReached }
        guard construction == nil else { return .constructionBusy }
        guard upgrades.spend(price) else {
            return .insufficientFunds(missing: upgrades.wallet.missing(for: price))
        }
        let job = ConstructionJob(module: id, targetLevel: level(of: id) + 1, finishesAt: now.addingTimeInterval(duration))
        construction = job
        persist()
        return .started(finishesAt: job.finishesAt)
    }

    public func remainingConstructionTime() -> TimeInterval {
        guard let job = construction else { return 0 }
        return max(0, job.finishesAt.timeIntervalSince(clock()))
    }

    // MARK: - Werbe-Beschleunigungen (Platzierung `.moduleSpeedup`)

    public var adSpeedupsRemaining: Int { max(0, StationCatalog.dailyAdSpeedups - ledger[.adSpeedup]) }

    /// Nach erfolgreicher Werbung: Bauzeit um 30 min bzw. die Hälfte verkürzen.
    @discardableResult
    public func speedUpConstruction() -> Bool {
        refresh()
        guard var job = construction, adSpeedupsRemaining > 0 else { return false }
        let remaining = max(0, job.finishesAt.timeIntervalSince(now))
        let reduced = max(0, remaining - max(StationCatalog.adConstructionSpeedup, remaining / 2))
        job.finishesAt = now.addingTimeInterval(reduced)
        construction = job
        ledger[.adSpeedup] += 1
        persist()
        refresh()
        return true
    }

    /// Nach erfolgreicher Werbung: schreibt sofort 2 Std. Produktion gut (bis zur Lagergrenze).
    @discardableResult
    public func boostProduction(_ id: StationModuleID) -> Bool {
        refresh()
        guard adSpeedupsRemaining > 0, let spec = production(of: id), banks[id] != nil else { return false }
        settle(id, at: now)
        banks[id]!.stored = min(spec.capacity, banks[id]!.stored + spec.perHour * StationCatalog.adProductionBoostHours)
        ledger[.adSpeedup] += 1
        persist()
        return true
    }

    // MARK: - Produktion

    /// Wirksame Produktion (inkl. Reaktor-Bonus).
    public func production(of id: StationModuleID) -> ProductionSpec? {
        guard let base = StationCatalog.production(id, level: level(of: id)) else { return nil }
        // Kapazität bleibt bei Notfällen gleich (capHours bezieht sich auf die Grundproduktion)
        let boosted = base.perHour * StationCatalog.reactorBoost(level: level(of: .reactor))
        let factor = IncidentRules.productionFactor(for: id, open: incidentState.open)
        guard factor < 1 else { return ProductionSpec(resource: base.resource, perHour: boosted, capHours: base.capHours) }
        return ProductionSpec(resource: base.resource, perHour: boosted * factor, capHours: base.capHours / factor)
    }

    /// Bisher angesammelte, noch nicht eingesammelte Menge.
    public func pending(_ id: StationModuleID, at date: Date? = nil) -> Double {
        guard let spec = production(of: id), let bank = banks[id] else { return 0 }
        let at = date ?? clock()
        let hours = max(0, at.timeIntervalSince(bank.lastAccrual)) / 3600
        return min(spec.capacity, bank.stored + spec.perHour * hours)
    }

    /// Füllstand des Lagers 0…1.
    public func storageFill(_ id: StationModuleID, at date: Date? = nil) -> Double {
        guard let spec = production(of: id), spec.capacity > 0 else { return 0 }
        return pending(id, at: date) / spec.capacity
    }

    /// Gibt es etwas Lohnendes einzusammeln (≥ 10 Credits bzw. ≥ 1 Schrott)?
    public func hasCollectable(_ id: StationModuleID, at date: Date? = nil) -> Bool {
        guard let spec = production(of: id) else { return false }
        return pending(id, at: date) >= (spec.resource == .credits ? 10 : 1)
    }

    public var hasAnyCollectable: Bool {
        StationModuleID.allCases.contains { hasCollectable($0) }
    }

    /// Sammelt die ganzzahlige Produktion ein und bucht sie in die Brieftasche.
    @discardableResult
    public func collect(_ id: StationModuleID) -> Price {
        refresh()
        guard let spec = production(of: id), banks[id] != nil else { return Price() }
        let total = pending(id, at: now)
        let amount = Int(total.rounded(.down))
        guard amount > 0 else { return Price() }
        banks[id] = ProductionBank(stored: total - Double(amount), lastAccrual: max(now, banks[id]!.lastAccrual))
        let price = spec.resource == .credits ? Price(credits: amount) : Price(scrap: amount)
        upgrades.deposit(credits: price.credits, scrap: price.scrap)
        record(.harvest)
        persist()
        return price
    }

    private func settle(_ id: StationModuleID, at date: Date) {
        guard let bank = banks[id] else { return }
        let value = pending(id, at: date)
        banks[id] = ProductionBank(stored: value, lastAccrual: max(date, bank.lastAccrual))
    }

    private func settleAllBanks(at date: Date) {
        for id in banks.keys { settle(id, at: date) }
    }

    // MARK: - Werkstatt

    public var scrapSaleRemainingToday: Int { max(0, StationCatalog.dailyScrapSaleLimit - ledger[.scrapSold]) }
    public var scrapPurchaseRemainingToday: Int {
        max(0, StationCatalog.dailyScrapPurchaseLimit(workshopLevel: level(of: .workshop)) - ledger[.scrapBought])
    }

    /// Verkauft Schrott gegen Credits. Liefert die erhaltenen Credits (0 = nicht möglich).
    @discardableResult
    public func sellScrap(_ amount: Int) -> Int {
        refresh()
        guard isBuilt(.workshop), amount > 0, amount <= scrapSaleRemainingToday,
              upgrades.spend(Price(scrap: amount)) else { return 0 }
        let credits = amount * StationCatalog.creditsPerScrapSold(workshopLevel: level(of: .workshop))
        upgrades.deposit(credits: credits)
        ledger[.scrapSold] += amount
        record(.recycled(amount))
        persist()
        return credits
    }

    /// Kauft Schrott gegen Credits (tägliches Limit, damit Schrott als Bau-Engpass erhalten bleibt).
    @discardableResult
    public func buyScrap(_ amount: Int) -> Bool {
        refresh()
        let cost = amount * StationCatalog.creditsPerScrapBought(workshopLevel: level(of: .workshop))
        guard isBuilt(.workshop), amount > 0, amount <= scrapPurchaseRemainingToday,
              upgrades.spend(Price(credits: cost)) else { return false }
        upgrades.deposit(scrap: amount)
        ledger[.scrapBought] += amount
        record(.recycled(amount))
        persist()
        return true
    }

    // MARK: - Minispiele

    public func isMinigameUnlocked(_ game: MinigameID) -> Bool {
        switch game {
        case .reactorCalibration: true
        case .sensorScan: isBuilt(.observatory)
        }
    }

    public func dailyPlays(_ game: MinigameID) -> Int {
        StationCatalog.dailyPlays(game, reactorLevel: level(of: .reactor), observatoryLevel: level(of: .observatory))
    }

    public func playsRemaining(_ game: MinigameID) -> Int {
        max(0, dailyPlays(game) - ledger[.minigame(game)])
    }

    public var hasFreeMinigame: Bool {
        MinigameID.allCases.contains { isMinigameUnlocked($0) && playsRemaining($0) > 0 }
    }

    /// Verbraucht einen Tagesversuch. `false`, wenn keiner mehr frei ist.
    @discardableResult
    public func startMinigame(_ game: MinigameID) -> Bool {
        refresh()
        guard isMinigameUnlocked(game), playsRemaining(game) > 0 else { return false }
        ledger[.minigame(game)] += 1
        persist()
        return true
    }

    public func minigameReward(_ game: MinigameID, quality: Double) -> Price {
        StationCatalog.minigameReward(game, quality: quality, reactorLevel: level(of: .reactor),
                                      observatoryLevel: level(of: .observatory))
    }

    /// Bucht die Belohnung eines beendeten Spiels.
    @discardableResult
    public func completeMinigame(_ game: MinigameID, quality: Double) -> Price {
        let reward = minigameReward(game, quality: quality)
        upgrades.deposit(credits: reward.credits, scrap: reward.scrap)
        record(.minigame(game))
        persist()
        return reward
    }

    /// Zusätzliche Gutschrift, z. B. nach „Belohnung verdoppeln“ per Werbung.
    public func grantBonus(_ price: Price) {
        upgrades.deposit(credits: price.credits, scrap: price.scrap)
    }

    // MARK: - Spacewalk

    public var dailySpacewalks: Int { StationCatalog.dailySpacewalks(hangarLevel: level(of: .hangar)) }

    public var spacewalksRemaining: Int {
        max(0, dailySpacewalks + ledger[.extraSpacewalk] - ledger[.spacewalk])
    }

    public var spacewalkOxygen: TimeInterval { StationCatalog.spacewalkOxygen(hangarLevel: level(of: .hangar)) }

    /// Ein Zusatz-Ausflug pro Tag per Werbung.
    public var canGrantExtraSpacewalk: Bool { ledger[.extraSpacewalk] < 1 }

    @discardableResult
    public func grantExtraSpacewalk() -> Bool {
        refresh()
        guard canGrantExtraSpacewalk else { return false }
        ledger[.extraSpacewalk] += 1
        persist()
        return true
    }

    /// Startet einen Spacewalk (verbraucht einen Tagesausflug) und liefert seinen Plan.
    public func beginSpacewalk() -> SpacewalkPlan? {
        refresh()
        guard spacewalksRemaining > 0 else { return nil }
        ledger[.spacewalk] += 1
        spacewalkCounter += 1
        let seed = Self.daySeed(now, calendar: calendar) &* 1_000 &+ UInt64(spacewalkCounter)
        let plan = SpacewalkRules.plan(seed: seed, oxygen: spacewalkOxygen, stats: upgrades.stationStats,
                                       hangarLevel: level(of: .hangar))
        activeSpacewalk = plan
        persist()
        return plan
    }

    /// Notfall-Einsatz zum Hüllenbruch: kostet keinen Tagesausflug (Reparatur muss immer möglich sein).
    public func beginIncidentSpacewalk(_ incidentID: Int) -> SpacewalkPlan? {
        refresh()
        guard let incident = incident(incidentID), incident.kind == .hullBreach else { return nil }
        spacewalkCounter += 1
        let seed = Self.daySeed(now, calendar: calendar) &* 1_000 &+ UInt64(spacewalkCounter)
        let base = SpacewalkRules.plan(seed: seed, oxygen: spacewalkOxygen, stats: upgrades.stationStats,
                                       hangarLevel: level(of: .hangar))
        var plan = SpacewalkPlan(seed: base.seed, damageCount: 1, asteroidYields: Array(base.asteroidYields.prefix(2)),
                                 oxygen: base.oxygen, tetherRange: base.tetherRange,
                                 repairSpeedMultiplier: base.repairSpeedMultiplier, scrapMultiplier: base.scrapMultiplier)
        plan.incidentID = incident.id
        plan.breachSite = incident.site
        activeSpacewalk = plan
        persist()
        return plan
    }

    /// Beendet den Spacewalk und bucht die Ausbeute. `breachRepaired`: Einschlagstelle des
    /// Notfall-Einsatzes geflickt → Notfall gilt als behoben (Belohnung zusätzlich).
    @discardableResult
    public func finishSpacewalk(repairs: Int, ore: Int, asteroidsMined: Int, breachRepaired: Bool = false) -> Price {
        guard let plan = activeSpacewalk else { return Price() }
        activeSpacewalk = nil
        var reward = SpacewalkRules.reward(repairs: repairs, ore: ore, scrapMultiplier: plan.scrapMultiplier)
        if breachRepaired, let id = plan.incidentID, let bonus = removeIncident(id) {
            reward.credits += bonus.credits
            reward.scrap += bonus.scrap
        }
        upgrades.deposit(credits: reward.credits, scrap: reward.scrap)
        record(.spacewalk)
        if repairs > 0 { record(.repairs(repairs)) }
        if asteroidsMined > 0 { record(.mined(asteroidsMined)) }
        persist()
        return reward
    }

    // MARK: - Missionen

    public var missionSlots: Int { StationCatalog.missionSlots(observatoryLevel: level(of: .observatory)) }
    public var activeMissions: [StationMission] { Array(missions.prefix(missionSlots)) }

    public func reward(for mission: StationMission) -> Price {
        let multiplier = StationCatalog.missionRewardMultiplier(observatoryLevel: level(of: .observatory))
        return Price(credits: Int((Double(mission.reward.credits) * multiplier).rounded()), scrap: mission.reward.scrap)
    }

    public var hasClaimableMission: Bool { activeMissions.contains { $0.isComplete && !$0.isClaimed } }

    @discardableResult
    public func claimMission(_ id: Int) -> Price? {
        guard let index = missions.firstIndex(where: { $0.id == id }), index < missionSlots,
              missions[index].isComplete, !missions[index].isClaimed else { return nil }
        missions[index].isClaimed = true
        let price = reward(for: missions[index])
        upgrades.deposit(credits: price.credits, scrap: price.scrap)
        persist()
        return price
    }

    /// Ereignis aus Hub/Spacewalk/Minispielen (z. B. vom Escape-Run künftig erweiterbar).
    public func record(_ event: StationEvent) {
        for i in missions.indices where !missions[i].isClaimed {
            let amount: Int
            switch (missions[i].kind, event) {
            case (.harvest, .harvest): amount = 1
            case (.reactorCalibration, .minigame(.reactorCalibration)): amount = 1
            case (.sensorScan, .minigame(.sensorScan)): amount = 1
            case (.spacewalk, .spacewalk): amount = 1
            case (.repairs, .repairs(let n)): amount = n
            case (.mining, .mined(let n)): amount = n
            case (.recycle, .recycled(let n)): amount = n
            case (.escapeRuns, .escapeRun): amount = 1
            case (.escapeCredits, .escapeRun(_, let credits)): amount = credits
            case (.escapeDistance, .escapeRun(let distance, _)):
                // Bestwert eines einzelnen Runs, nicht summiert
                missions[i].progress = min(missions[i].target, max(missions[i].progress, distance))
                amount = 0
            default: amount = 0
            }
            if amount > 0 { missions[i].progress = min(missions[i].target, missions[i].progress + amount) }
        }
        persist()
    }

    // MARK: - Debug

    /// Nur für Tests/Entwicklung: Missionen direkt setzen.
    func debugReplaceMissions(_ newMissions: [StationMission]) {
        missions = newMissions
    }

    /// Nur für Entwicklung/Screenshots: alle Module sofort auf `level` setzen.
    public func debugSetAllModules(level: Int) {
        for definition in StationCatalog.all {
            let target = min(level, definition.maxLevel)
            levels[definition.id] = target
            if StationCatalog.production(definition.id, level: target) != nil, banks[definition.id] == nil {
                banks[definition.id] = ProductionBank(stored: 0, lastAccrual: clock().addingTimeInterval(-3 * 3600))
            }
        }
        construction = nil
        missions = MissionGenerator.generate(daySeed: Self.daySeed(clock(), calendar: calendar), built: builtModules)
        persist()
    }

    // MARK: - Persistenz

    private func persist() {
        var save = StationSave()
        save.levels = Dictionary(uniqueKeysWithValues: levels.map { ($0.key.rawValue, $0.value) })
        save.construction = construction
        save.banks = Dictionary(uniqueKeysWithValues: banks.map { ($0.key.rawValue, $0.value) })
        save.ledger = ledger
        save.missions = missions
        save.spacewalkCounter = spacewalkCounter
        save.incidents = incidentState
        store.save(save)
    }
}
