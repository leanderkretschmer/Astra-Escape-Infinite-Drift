import Testing
@testable import AstraCore

@MainActor
@Suite("UpgradeManager")
struct UpgradeTests {
    private func manager(credits: Int, scrap: Int = 0) -> (UpgradeManager, InMemoryProgressStore) {
        var save = SaveGame()
        save.wallet = Wallet(credits: credits, scrap: scrap)
        let store = InMemoryProgressStore(initial: save)
        return (UpgradeManager(store: store), store)
    }

    @Test func purchaseDeductsAndPersists() {
        let (manager, store) = manager(credits: 1_000, scrap: 10)
        let price = manager.nextPrice(for: .thrusterOutput)!
        #expect(manager.purchase(.thrusterOutput) == .purchased(newLevel: 1))
        #expect(manager.wallet.credits == 1_000 - price.credits)
        #expect(manager.wallet.scrap == 10 - price.scrap)
        #expect(store.saved?.levels["thrusterOutput"] == 1)
        #expect(manager.loadout.forwardSpeedMultiplier > 1)
    }

    @Test func insufficientFundsReportsMissingAmount() {
        let (manager, _) = manager(credits: 50)
        let price = manager.nextPrice(for: .thrusterOutput)!
        #expect(manager.purchase(.thrusterOutput) == .insufficientFunds(missing: Price(credits: price.credits - 50, scrap: price.scrap)))
        #expect(manager.level(of: .thrusterOutput) == 0)
    }

    @Test func cannotExceedMaxLevel() {
        let (manager, _) = manager(credits: 100_000, scrap: 1_000)
        #expect(manager.purchase(.shieldEmitter) == .purchased(newLevel: 1))
        #expect(manager.purchase(.shieldEmitter) == .maxLevelReached)
        #expect(manager.nextPrice(for: .shieldEmitter) == nil)
        #expect(manager.loadout.startsWithShield)
    }

    @Test func pricesGrowPerLevel() {
        let definition = UpgradeCatalog.definition(.maneuverJets)
        #expect(definition.price(forLevel: 2).credits > definition.price(forLevel: 1).credits)
        #expect(definition.price(forLevel: 1).credits % 10 == 0)
    }

    @Test func recordingRunAddsCurrencyAndHighscore() {
        let (manager, store) = manager(credits: 0)
        var run = RunStats()
        run.score = 1_234
        run.credits = 42
        run.scrap = 3
        #expect(manager.record(run: run))
        #expect(!manager.record(run: run))
        #expect(manager.wallet == Wallet(credits: 84, scrap: 6))
        #expect(store.saved?.highscore == 1_234)
    }

    @Test func everyUpgradeIsInCatalog() {
        for id in UpgradeID.allCases {
            #expect(UpgradeCatalog.definition(id).id == id)
        }
    }

    @Test func grantNextLevelForAdReward() {
        let (manager, _) = manager(credits: 0)
        #expect(manager.grantNextLevel(.maneuverJets))
        #expect(manager.level(of: .maneuverJets) == 1)
        #expect(manager.wallet.credits == 0)
        #expect(manager.grantNextLevel(.shieldEmitter))
        #expect(!manager.grantNextLevel(.shieldEmitter))
    }

    @Test func spendUsesSharedWallet() {
        let (manager, _) = manager(credits: 500, scrap: 5)
        #expect(!manager.spend(Price(credits: 600)))
        #expect(manager.spend(Price(credits: 200, scrap: 5)))
        #expect(manager.wallet == Wallet(credits: 300, scrap: 0))
    }

    @Test func cheatGivesInfiniteFundsAndMaxLevels() {
        let (manager, store) = manager(credits: 0)
        manager.activateCheat()
        #expect(manager.hasInfiniteFunds)
        #expect(manager.wallet == UpgradeManager.cheatWallet)
        #expect(UpgradeID.allCases.allSatisfy { manager.isMaxed($0) })
        // Ausgeben kostet nichts
        #expect(manager.spend(Price(credits: 50_000_000, scrap: 1_000_000)))
        #expect(manager.wallet == UpgradeManager.cheatWallet)
        // Überlebt das Neuladen
        let reloaded = UpgradeManager(store: store)
        #expect(reloaded.hasInfiniteFunds)
        // Ausschalten: wieder normale Preise
        reloaded.deactivateCheat()
        #expect(!reloaded.spend(Price(credits: 50_000_000)))
    }
}
