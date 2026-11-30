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
    }

    private(set) var screen: Screen = .hub
    var isShopOpen = false
    var controlScheme: ControlScheme {
        didSet { UserDefaults.standard.set(controlScheme.rawValue, forKey: "astra.controls") }
    }

    /// Steuer-Empfindlichkeit im Escape-Run (1 = Standard).
    var steeringSensitivity: Float {
        didSet { UserDefaults.standard.set(steeringSensitivity, forKey: "astra.sensitivity") }
    }

    let upgrades: UpgradeManager
    /// Werbung (Rewarded/Interstitial). Entwicklung: Mock mit Overlay; produktiv: AdMob.
    let ads = AdsManager()

    init(upgrades: UpgradeManager) {
        self.upgrades = upgrades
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
        upgrades.record(run: stats)
    }

    func returnToHub() {
        screen = .hub
    }
}
