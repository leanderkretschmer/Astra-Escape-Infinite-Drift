import Foundation
import Testing
import simd
@testable import AstraCore

/// Steuerbare Uhr für zeitabhängige Tests.
@MainActor
final class TestClock {
    var now: Date
    init(_ now: Date) { self.now = now }
    func advance(hours: Double) { now = now.addingTimeInterval(hours * 3600) }
}

@MainActor
@Suite("StationManager")
struct StationTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 30.11.2026, 08:00 UTC
    private static let start = Date(timeIntervalSince1970: 1_795_852_800 + 8 * 3600)

    private func make(credits: Int = 100_000, scrap: Int = 1_000,
                      station: StationSave? = nil) -> (StationManager, UpgradeManager, TestClock, InMemoryStationStore) {
        var save = SaveGame()
        save.wallet = Wallet(credits: credits, scrap: scrap)
        let upgrades = UpgradeManager(store: InMemoryProgressStore(initial: save))
        let clock = TestClock(Self.start)
        let store = InMemoryStationStore(initial: station)
        let manager = StationManager(upgrades: upgrades, store: store, clock: { clock.now }, calendar: Self.calendar)
        return (manager, upgrades, clock, store)
    }

    /// Baut ein Modul und lässt die Bauzeit verstreichen.
    private func buildAndFinish(_ id: StationModuleID, _ manager: StationManager, _ clock: TestClock) {
        guard case .started(let finish) = manager.build(id) else {
            Issue.record("Bau von \(id) nicht gestartet"); return
        }
        clock.now = finish
        manager.refresh()
    }

    // MARK: Kauf

    @Test func buildChargesWalletAndCompletesAfterDuration() {
        let (manager, upgrades, clock, store) = make()
        let price = manager.nextPrice(for: .hydroponics)!
        #expect(price == Price(credits: 2_000, scrap: 10))
        #expect(manager.build(.hydroponics) == .started(finishesAt: clock.now.addingTimeInterval(600)))
        #expect(upgrades.wallet == Wallet(credits: 98_000, scrap: 990))
        #expect(manager.level(of: .hydroponics) == 0)
        #expect(manager.isUnderConstruction(.hydroponics))

        clock.advance(hours: 0.2)
        manager.refresh()
        #expect(manager.level(of: .hydroponics) == 1)
        #expect(manager.construction == nil)
        #expect(store.saved?.levels["hydroponics"] == 1)
    }

    @Test func insufficientFundsChangesNothing() {
        let (manager, upgrades, _, _) = make(credits: 1_500, scrap: 5)
        #expect(manager.build(.hydroponics) == .insufficientFunds(missing: Price(credits: 500, scrap: 5)))
        #expect(upgrades.wallet == Wallet(credits: 1_500, scrap: 5))
        #expect(manager.construction == nil)
    }

    @Test func onlyOneConstructionAtATime() {
        let (manager, _, _, _) = make()
        _ = manager.build(.hydroponics)
        #expect(manager.build(.hangar) == .constructionBusy)
    }

    @Test func pricesRiseAndModulesAreExpensive() {
        for definition in StationCatalog.all {
            let unlock = definition.price(forLevel: 1)
            #expect((2_000...20_000).contains(unlock.credits), "\(definition.id) Freischalten")
            #expect((10...150).contains(unlock.scrap), "\(definition.id) Schrott")
            for level in 2...definition.maxLevel {
                #expect(definition.price(forLevel: level).credits > definition.price(forLevel: level - 1).credits)
            }
        }
    }

    @Test func maxLevelStopsBuilding() {
        let (manager, _, clock, _) = make(credits: 10_000_000, scrap: 100_000)
        for _ in 0..<StationCatalog.definition(.observatory).maxLevel {
            buildAndFinish(.observatory, manager, clock)
        }
        #expect(manager.isMaxed(.observatory))
        #expect(manager.build(.observatory) == .maxLevelReached)
    }

    // MARK: Produktion & Deckel

    @Test func productionAccruesOverRealTime() {
        let (manager, upgrades, clock, _) = make()
        buildAndFinish(.hydroponics, manager, clock)
        let before = upgrades.wallet.credits
        clock.advance(hours: 2)
        #expect(abs(manager.pending(.hydroponics) - 40) < 0.001)
        #expect(manager.collect(.hydroponics) == Price(credits: 40))
        #expect(upgrades.wallet.credits == before + 40)
        #expect(manager.pending(.hydroponics) < 0.001)
    }

    @Test func productionIsCapped() {
        let (manager, _, clock, _) = make()
        buildAndFinish(.hydroponics, manager, clock)
        clock.advance(hours: 48)
        let spec = manager.production(of: .hydroponics)!
        #expect(spec.capacity == 160)
        #expect(manager.pending(.hydroponics) == 160)
        #expect(manager.storageFill(.hydroponics) == 1)
    }

    @Test func clockRollbackDoesNotCreateProduction() {
        let (manager, _, clock, _) = make()
        buildAndFinish(.hydroponics, manager, clock)
        clock.advance(hours: 1)
        _ = manager.collect(.hydroponics)
        clock.advance(hours: -5)
        #expect(manager.pending(.hydroponics) == 0)
    }

    @Test func reactorBoostsProduction() {
        let (manager, _, clock, _) = make(credits: 1_000_000, scrap: 10_000)
        buildAndFinish(.hydroponics, manager, clock)
        buildAndFinish(.reactor, manager, clock)
        #expect(abs(manager.production(of: .hydroponics)!.perHour - 20 * 1.08) < 0.0001)
    }

    @Test func upgradeKeepsAlreadyProducedAmount() {
        let (manager, _, clock, _) = make(credits: 1_000_000, scrap: 10_000)
        buildAndFinish(.hydroponics, manager, clock)
        clock.advance(hours: 3) // 60 Credits bei 20/h
        _ = manager.build(.hydroponics)
        clock.advance(hours: 1) // Bau dauert 20 min, danach 28/h
        manager.refresh()
        let expected = 20.0 * (3 + 20.0 / 60) + 28.0 * (40.0 / 60)
        #expect(abs(manager.pending(.hydroponics) - expected) < 0.01)
    }

    @Test func adBoostAddsTwoHoursWithinCap() {
        let (manager, _, clock, _) = make()
        buildAndFinish(.hydroponics, manager, clock)
        #expect(manager.boostProduction(.hydroponics))
        #expect(abs(manager.pending(.hydroponics) - 40) < 0.001)
    }

    @Test func speedUpShortensConstruction() {
        let (manager, _, clock, _) = make()
        _ = manager.build(.observatory) // 45 min
        #expect(manager.speedUpConstruction())
        #expect(abs(manager.remainingConstructionTime() - 15 * 60) < 1)
        #expect(manager.speedUpConstruction())
        #expect(manager.construction == nil)
        #expect(manager.level(of: .observatory) == 1)
        _ = clock
    }

    // MARK: Werkstatt

    @Test func workshopTradesWithinDailyLimits() {
        let (manager, upgrades, clock, _) = make(credits: 10_000, scrap: 100)
        #expect(manager.sellScrap(5) == 0) // noch nicht gebaut
        buildAndFinish(.workshop, manager, clock)
        let wallet = upgrades.wallet
        #expect(manager.sellScrap(4) == 40)
        #expect(upgrades.wallet == Wallet(credits: wallet.credits + 40, scrap: wallet.scrap - 4))
        #expect(manager.buyScrap(5))
        #expect(!manager.buyScrap(1)) // Limit 5/Tag auf Stufe 1
        clock.advance(hours: 24)
        manager.refresh()
        #expect(manager.scrapPurchaseRemainingToday == 5)
    }

    // MARK: Minispiele & Spacewalks

    @Test func minigamesHaveDailyLimit() {
        let (manager, upgrades, clock, _) = make()
        #expect(manager.playsRemaining(.reactorCalibration) == 1)
        #expect(!manager.isMinigameUnlocked(.sensorScan))
        #expect(manager.startMinigame(.reactorCalibration))
        #expect(!manager.startMinigame(.reactorCalibration))
        let before = upgrades.wallet.credits
        let reward = manager.completeMinigame(.reactorCalibration, quality: 1)
        #expect(reward.credits == 20)
        #expect(upgrades.wallet.credits == before + 20)
        clock.advance(hours: 24)
        manager.refresh()
        #expect(manager.playsRemaining(.reactorCalibration) == 1)
    }

    @Test func spacewalkLimitAndReward() {
        let (manager, upgrades, _, _) = make(credits: 0, scrap: 0)
        #expect(manager.spacewalksRemaining == 2)
        let plan = manager.beginSpacewalk()!
        #expect((4...5).contains(plan.damageCount))
        #expect(plan.tetherRange == 25)
        let reward = manager.finishSpacewalk(repairs: 4, ore: 9, asteroidsMined: 3)
        #expect(reward == Price(credits: 4 * 8 + 9 * 2, scrap: 17))
        #expect(upgrades.wallet == Wallet(credits: reward.credits, scrap: reward.scrap))
        _ = manager.beginSpacewalk()
        #expect(manager.beginSpacewalk() == nil)
        #expect(manager.grantExtraSpacewalk())
        #expect(!manager.grantExtraSpacewalk())
        #expect(manager.spacewalksRemaining == 1)
    }

    @Test func spacewalkRewardStaysInTargetRange() {
        // Volle Ausbeute ohne Multiplikator ≈ 5–30 Schrott
        let low = SpacewalkRules.reward(repairs: 2, ore: 2, scrapMultiplier: 1)
        let high = SpacewalkRules.reward(repairs: 5, ore: 16, scrapMultiplier: 1)
        #expect(low.scrap >= 5)
        #expect(high.scrap <= 30)
    }

    // MARK: Missionen

    @Test func missionsProgressAndClaim() {
        let (manager, upgrades, _, _) = make()
        #expect(manager.activeMissions.count == 2)
        guard let mission = manager.activeMissions.first else { return }
        #expect(manager.claimMission(mission.id) == nil)
        let event: StationEvent = switch mission.kind {
        case .harvest: .harvest
        case .reactorCalibration: .minigame(.reactorCalibration)
        case .sensorScan: .minigame(.sensorScan)
        case .spacewalk: .spacewalk
        case .repairs: .repairs(10)
        case .mining: .mined(10)
        case .recycle: .recycled(20)
        case .escapeRuns: .escapeRun(distance: 100, credits: 1)
        case .escapeDistance: .escapeRun(distance: 50_000, credits: 0)
        case .escapeCredits: .escapeRun(distance: 100, credits: 10_000)
        }
        for _ in 0..<mission.target { manager.record(event) }
        let before = upgrades.wallet
        let reward = manager.claimMission(mission.id)
        #expect(reward != nil)
        #expect(upgrades.wallet.credits == before.credits + (reward?.credits ?? 0))
        #expect(manager.claimMission(mission.id) == nil)
    }

    @Test func missionsAreDeterministicPerDay() {
        let a = MissionGenerator.generate(daySeed: 20261130, built: [])
        let b = MissionGenerator.generate(daySeed: 20261130, built: [])
        #expect(a == b)
        #expect(!a.contains { $0.kind == .sensorScan || $0.kind == .recycle || $0.kind == .harvest })
    }

    @Test func escapeMissionsCount() {
        // Über viele Tage tauchen alle drei Run-Missionen auf
        let kinds = Set((0..<60).flatMap { MissionGenerator.generate(daySeed: UInt64(20_261_100 + $0), built: []).map(\.kind) })
        #expect(kinds.isSuperset(of: [.escapeRuns, .escapeDistance, .escapeCredits]))
        // Distanz zählt nur als Bestwert eines Runs, Credits werden summiert
        var distance = StationMission(id: 0, kind: .escapeDistance, target: 3_000, progress: 0, reward: Price(credits: 1), isClaimed: false)
        var credits = StationMission(id: 1, kind: .escapeCredits, target: 150, progress: 0, reward: Price(credits: 1), isClaimed: false)
        let (manager, _, _, _) = make()
        manager.debugReplaceMissions([distance, credits])
        manager.record(.escapeRun(distance: 2_000, credits: 80))
        manager.record(.escapeRun(distance: 2_500, credits: 80))
        distance = manager.missions[0]; credits = manager.missions[1]
        #expect(distance.progress == 2_500)
        #expect(!distance.isComplete)
        #expect(credits.progress == 150)
        #expect(credits.isComplete)
    }

    @Test func stateSurvivesReload() {
        let (manager, _, clock, store) = make()
        buildAndFinish(.hydroponics, manager, clock)
        _ = manager.startMinigame(.reactorCalibration)
        let upgrades = UpgradeManager(store: InMemoryProgressStore())
        let reloaded = StationManager(upgrades: upgrades, store: store, clock: { clock.now }, calendar: Self.calendar)
        #expect(reloaded.level(of: .hydroponics) == 1)
        #expect(reloaded.playsRemaining(.reactorCalibration) == 0)
    }
}

@Suite("NavGrid")
struct NavGridTests {
    @Test func findsPathAroundObstacle() {
        let grid = NavGrid(walkable: [NavRect(x: -3...3, z: -10...10)],
                           blocked: [NavRect(x: -1...1, z: -1...1)], radius: 0.4)
        let path = grid.path(from: [0, -5], to: [0, 5])
        #expect(path != nil)
        #expect(path!.count >= 2)
        #expect(simd_distance(path!.last!, [0, 5]) < 0.01)
        var previous = SIMD2<Float>(0, -5)
        for point in path! {
            #expect(grid.lineOfSight(previous, point))
            previous = point
        }
    }

    @Test func goesThroughDoorIntoRoom() {
        let grid = NavGrid(walkable: [
            NavRect(x: -3...3, z: -10...10),
            NavRect(x: 2.5...5, z: -0.4...0.4),
            NavRect(x: 4.5...8, z: -3...3),
        ], blocked: [], radius: 0.4)
        let path = grid.path(from: [0, -8], to: [7, 2])
        #expect(path != nil)
        #expect(simd_distance(path!.last!, [7, 2]) < 0.01)
    }

    @Test func blockedTargetSnapsToNearestFreePoint() {
        let grid = NavGrid(walkable: [NavRect(x: -3...3, z: -3...3)],
                           blocked: [NavRect(x: -0.5...0.5, z: -0.5...0.5)], radius: 0.4)
        let snapped = grid.nearestWalkable([0, 0])
        #expect(snapped != nil)
        #expect(grid.isWalkable(snapped!))
    }
}
