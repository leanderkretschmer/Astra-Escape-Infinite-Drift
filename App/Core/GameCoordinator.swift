import SwiftUI
import AstraCore

enum ControlScheme: String, CaseIterable, Identifiable {
    /// Finger ziehen: Astronaut folgt der relativen Fingerbewegung (Standard, präzise).
    case drag
    /// Schwebender virtueller Joystick an der Stelle, wo der Daumen aufsetzt.
    case joystick

    var id: String { rawValue }
    var title: String { self == .drag ? "Ziehen" : "Joystick" }

    /// Faktor für die Steuer-Empfindlichkeit (1 = Standard).
    static let sensitivityRange: ClosedRange<Float> = 0.6...1.8
}

/// Oberste Zustandsmaschine des Spiels (UI-Flow):
///
///     Hub ──(Upgrade-Konsole)──▶ Shop (Sheet) ──▶ Hub
///      │
///      └─(Luftschleuse)──▶ Escape-Run ──(Crash)──▶ Game Over ──▶ Hub | neuer Run
@MainActor
@Observable
final class GameCoordinator {
    enum Screen: Equatable {
        case hub
        case escape(runID: UUID)
        /// Außeneinsatz an der Stationshülle (Plan liegt in `station.activeSpacewalk`).
        case spacewalk(runID: UUID)
    }

    private(set) var screen: Screen = .hub
    var isShopOpen = false
    /// Der Hub startet mit der Schleusen-Sequenz (Rückkehr vom Spacewalk). Wird vom Hub verbraucht.
    var hubEntersThroughAirlock = false
    var controlScheme: ControlScheme {
        didSet { UserDefaults.standard.set(controlScheme.rawValue, forKey: "astra.controls") }
    }

    /// Steuer-Empfindlichkeit im Escape-Run (1 = Standard).
    var steeringSensitivity: Float {
        didSet { UserDefaults.standard.set(steeringSensitivity, forKey: "astra.sensitivity") }
    }

    let upgrades: UpgradeManager
    /// Ausbaubare Station (Module, Minispiele, Spacewalks, Missionen).
    let station: StationManager
    /// Werbung (Rewarded/Interstitial). Entwicklung: Mock mit Overlay; produktiv: AdMob.
    let ads = AdsManager()

    init(upgrades: UpgradeManager) {
        self.upgrades = upgrades
        station = StationManager.live(upgrades: upgrades)
        controlScheme = ControlScheme(rawValue: UserDefaults.standard.string(forKey: "astra.controls") ?? "") ?? .drag
        let storedSensitivity = UserDefaults.standard.float(forKey: "astra.sensitivity")
        steeringSensitivity = storedSensitivity > 0 ? storedSensitivity : 1
    }

    static func live() -> GameCoordinator {
        GameCoordinator(upgrades: UpgradeManager(store: UserDefaultsProgressStore()))
    }

    func openShop() {
        isShopOpen = true
    }

    func startEscape() {
        Haptics.launch()
        isShopOpen = false
        screen = .escape(runID: UUID())
    }

    /// Bucht die Ausbeute und liefert, ob es ein neuer Highscore ist.
    func finishRun(_ stats: RunStats) -> Bool {
        station.record(.escapeRun(distance: Int(stats.distance), credits: stats.credits))
        return upgrades.record(run: stats)
    }

    /// Startet einen Spacewalk: freiwillig (verbraucht einen Tagesausflug) oder als
    /// Notfall-Einsatz zu einem Hüllenbruch (`incident`, immer möglich).
    @discardableResult
    func startSpacewalk(incident: Int? = nil) -> Bool {
        let plan = incident.map { station.beginIncidentSpacewalk($0) } ?? station.beginSpacewalk()
        guard plan != nil else { return false }
        isShopOpen = false
        screen = .spacewalk(runID: UUID())
        return true
    }

    func returnToHub() {
        returnToHub(throughAirlock: false)
    }

    func returnToHub(throughAirlock: Bool) {
        hubEntersThroughAirlock = throughAirlock
        screen = .hub
    }
}
