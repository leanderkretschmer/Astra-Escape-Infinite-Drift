import Foundation
import Testing
@testable import AstraCore

@Suite("Stationsnotfälle – Planer")
struct IncidentPlannerTests {
    private let start = Date(timeIntervalSince1970: 1_795_852_800)
    private let all = Set(StationModuleID.allCases)

    @Test("Erster Aufruf plant nur, danach entstehen Notfälle im Abstand 15–45 Min.")
    func schedulesWithinInterval() {
        var state = IncidentState(seed: 42)
        #expect(IncidentPlanner.advance(&state, now: start, built: all).isEmpty)
        let first = try! #require(state.nextAt)
        let delay = first.timeIntervalSince(start)
        #expect(IncidentRules.standard.firstDelay.contains(delay))

        // Genau zum geplanten Zeitpunkt entsteht der erste Notfall
        let created = IncidentPlanner.advance(&state, now: first, built: all)
        #expect(created.count == 1)
        #expect(created[0].startedAt == first)
        let gap = state.nextAt!.timeIntervalSince(first)
        #expect(IncidentRules.standard.interval.contains(gap))
    }

    @Test("Deterministisch: gleicher Seed, gleiche Notfälle")
    func deterministic() {
        func run() -> [StationIncident] {
            var state = IncidentState(seed: 7)
            var all: [StationIncident] = []
            var t = start
            IncidentPlanner.advance(&state, now: t, built: self.all)
            for _ in 0..<40 {
                t = t.addingTimeInterval(10 * 60)
                all += IncidentPlanner.advance(&state, now: t, built: self.all)
                state.open.removeAll() // sofort behoben
            }
            return all
        }
        let a = run(), b = run()
        #expect(a == b)
        #expect(a.count >= 5)
        #expect(Set(a.map(\.kind)).count >= 3, "Arten sollten gemischt sein: \(a.map(\.kind))")
    }

    @Test("Offline-Zeit wird nachgeholt, aber gedeckelt; maximal drei offen")
    func catchUpIsCapped() {
        var state = IncidentState(seed: 3)
        IncidentPlanner.advance(&state, now: start, built: all)
        let created = IncidentPlanner.advance(&state, now: start.addingTimeInterval(24 * 3600), built: all)
        #expect(created.count == IncidentRules.standard.maxCatchUp)
        // Nächster Termin liegt in der Zukunft (keine Lawine beim nächsten Aufruf)
        #expect(state.nextAt! > start.addingTimeInterval(24 * 3600))
        // Weiterlaufen lassen: nie mehr als 3 offen
        var t = start.addingTimeInterval(24 * 3600)
        for _ in 0..<50 {
            t = t.addingTimeInterval(3600)
            IncidentPlanner.advance(&state, now: t, built: all)
            #expect(state.open.count <= IncidentRules.standard.maxOpen)
        }
        #expect(state.open.count == IncidentRules.standard.maxOpen)
    }

    @Test("Orte sind eindeutig, Modulräume nur wenn gebaut, höchstens ein Hüllenbruch")
    func sitesRespectRules() {
        var state = IncidentState(seed: 11)
        var t = start
        IncidentPlanner.advance(&state, now: t, built: [])
        for _ in 0..<300 {
            t = t.addingTimeInterval(3600)
            IncidentPlanner.advance(&state, now: t, built: [])
            #expect(Set(state.open.map(\.site)).count == state.open.count)
            #expect(state.open.allSatisfy { $0.site.requiredModule == nil })
            #expect(state.open.filter { $0.kind == .hullBreach }.count <= 1)
            #expect(state.open.allSatisfy { $0.site.kinds.contains($0.kind) })
            if state.open.count == 3 { state.open.removeFirst() }
        }
    }

    @Test("Vorhersage entspricht dem späteren Verlauf")
    func forecastMatches() {
        var state = IncidentState(seed: 99)
        IncidentPlanner.advance(&state, now: start, built: all)
        let forecast = IncidentPlanner.forecast(state, built: all, limit: 3)
        #expect(forecast.count == 3)
        var actual: [StationIncident] = []
        for incident in forecast {
            actual += IncidentPlanner.advance(&state, now: incident.startedAt, built: all)
        }
        #expect(actual == forecast)
    }

    @Test("Auslösen per Debug erzwingt die Art")
    func triggerForcesKind() {
        var state = IncidentState(seed: 1)
        for kind in IncidentKind.allCases {
            let incident = IncidentPlanner.trigger(kind, in: &state, now: start, built: [])
            #expect(incident?.kind == kind, "\(kind): \(String(describing: incident)) offen: \(state.open)")
        }
        #expect(IncidentPlanner.trigger(.hullBreach, in: &state, now: start, built: []) == nil,
                "zweiter Hüllenbruch gleichzeitig ist nicht erlaubt")
    }

    @Test("Produktionsabzug: Modulraum halbiert, Korridor −15 %, Hüllenbruch −25 %, min. 40 %")
    func productionFactor() {
        let room = StationIncident(id: 1, kind: .wiring, site: .hydroponicsPanel, startedAt: start)
        let corridor = StationIncident(id: 2, kind: .systemFault, site: .commandMonitor, startedAt: start)
        let breach = StationIncident(id: 3, kind: .hullBreach, site: .hullDorsal, startedAt: start)
        #expect(IncidentRules.productionFactor(for: .hydroponics, open: [room]) == 0.5)
        #expect(IncidentRules.productionFactor(for: .workshop, open: [room]) == 1)
        #expect(abs(IncidentRules.productionFactor(for: .workshop, open: [corridor]) - 0.85) < 1e-9)
        #expect(IncidentRules.productionFactor(for: .workshop, open: [breach]) == 0.75)
        #expect(IncidentRules.productionFactor(for: .hydroponics, open: [room, corridor, breach]) == 0.4)
    }
}

@MainActor
@Suite("Stationsnotfälle – StationManager")
struct StationIncidentManagerTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private static let start = Date(timeIntervalSince1970: 1_795_852_800 + 8 * 3600)

    private func make() -> (StationManager, UpgradeManager, TestClock, InMemoryStationStore) {
        var save = SaveGame()
        save.wallet = Wallet(credits: 100_000, scrap: 1_000)
        let upgrades = UpgradeManager(store: InMemoryProgressStore(initial: save))
        let clock = TestClock(Self.start)
        let store = InMemoryStationStore()
        let manager = StationManager(upgrades: upgrades, store: store, clock: { clock.now }, calendar: Self.calendar)
        return (manager, upgrades, clock, store)
    }

    @Test("Ohne Freischaltung entstehen keine Notfälle (bestehende Tests bleiben stabil)")
    func disabledByDefault() {
        let (manager, _, clock, _) = make()
        clock.advance(hours: 10)
        manager.refresh()
        #expect(manager.incidents.isEmpty)
    }

    @Test("Notfälle entstehen in Echtzeit, werden gespeichert und wiederhergestellt")
    func spawnsAndPersists() {
        let (manager, upgrades, clock, store) = make()
        manager.incidentsEnabled = true
        #expect(manager.incidents.isEmpty)
        clock.advance(hours: 0.2) // > erster Abstand (max. 8 Min.)
        manager.refresh()
        #expect(manager.incidents.count == 1)

        let restored = StationManager(upgrades: upgrades, store: store, clock: { clock.now }, calendar: Self.calendar)
        #expect(restored.incidents == manager.incidents)
    }

    @Test("Beheben bucht die Belohnung und entfernt den Notfall")
    func resolveGrantsReward() throws {
        let (manager, upgrades, _, _) = make()
        let incident = try #require(manager.triggerIncident(.wiring))
        let before = upgrades.wallet
        let reward = try #require(manager.resolveIncident(incident.id))
        #expect(reward == IncidentRules.reward(.wiring))
        #expect(upgrades.wallet.credits == before.credits + reward.credits)
        #expect(upgrades.wallet.scrap == before.scrap + reward.scrap)
        #expect(manager.incidents.isEmpty)
        #expect(manager.resolveIncident(incident.id) == nil, "doppelt beheben geht nicht")
    }

    @Test("Offener Notfall bremst die Produktion erst ab Eintritt")
    func penaltyAppliesFromStart() throws {
        let (manager, _, clock, _) = make()
        manager.debugSetAllModules(level: 1)
        // Lager leeren
        manager.collect(.hydroponics)
        let base = try #require(manager.production(of: .hydroponics)).perHour
        let start = manager.pending(.hydroponics)
        clock.advance(hours: 1)
        let afterHour = manager.pending(.hydroponics) - start
        #expect(abs(afterHour - base) < 0.01)
        // Hüllenbruch → −25 % überall
        _ = try #require(manager.triggerIncident(.hullBreach))
        clock.advance(hours: 1)
        let afterTwo = manager.pending(.hydroponics) - start
        #expect(abs(afterTwo - (base + base * 0.75)) < 0.01, "\(afterTwo) vs. \(base * 1.75)")
    }

    @Test("Hüllenbruch: Notfall-Spacewalk kostet keinen Tagesausflug und behebt den Notfall")
    func breachSpacewalkResolves() throws {
        let (manager, upgrades, _, _) = make()
        let incident = try #require(manager.triggerIncident(.hullBreach))
        let remaining = manager.spacewalksRemaining
        let plan = try #require(manager.beginIncidentSpacewalk(incident.id))
        #expect(plan.incidentID == incident.id)
        #expect(plan.breachSite == incident.site)
        #expect(manager.spacewalksRemaining == remaining)
        let before = upgrades.wallet.credits
        let reward = manager.finishSpacewalk(repairs: 1, ore: 0, asteroidsMined: 0, breachRepaired: true)
        #expect(manager.incidents.isEmpty)
        #expect(reward.credits >= IncidentRules.reward(.hullBreach).credits)
        #expect(upgrades.wallet.credits == before + reward.credits)
    }

    @Test("Abbruch ohne Reparatur lässt den Hüllenbruch offen")
    func breachStaysOpenWithoutRepair() throws {
        let (manager, _, _, _) = make()
        let incident = try #require(manager.triggerIncident(.hullBreach))
        _ = try #require(manager.beginIncidentSpacewalk(incident.id))
        manager.finishSpacewalk(repairs: 0, ore: 0, asteroidsMined: 0, breachRepaired: false)
        #expect(manager.incidents.map(\.id) == [incident.id])
    }

    @Test("Zeitpunkte für Benachrichtigungen: Lager voll, nächster Tag, Vorhersage")
    func notificationDates() throws {
        let (manager, _, clock, _) = make()
        manager.debugSetAllModules(level: 1)
        manager.collect(.hydroponics)
        let full = try #require(manager.storageFullDate(.hydroponics))
        #expect(full > clock.now)
        #expect(manager.nextDayStart == Self.calendar.date(byAdding: .day, value: 1, to: Self.calendar.startOfDay(for: clock.now)))
        #expect(manager.incidentForecast().isEmpty)
        manager.incidentsEnabled = true
        #expect(manager.incidentForecast(limit: 2).count == 2)
    }
}
