import SceneKit
import SwiftUI
import AstraCore

/// HUD-Daten, gedrosselt aktualisiert (≈15 Hz), damit SwiftUI nicht mit 120 Hz neu rendert.
@MainActor
@Observable
final class EscapeHUD {
    struct ActivePowerUp: Identifiable, Equatable {
        let kind: PowerUpKind
        let fraction: Double
        var id: PowerUpKind { kind }
    }

    enum Phase: Equatable {
        case countdown(Int)
        case running
        case paused
        /// Nach dem Crash: Angebot zum Weiterfliegen (Werbung oder Schrott), läuft ab.
        case reviveOffer(secondsLeft: Int)
        case gameOver(RunStats, newHighscore: Bool)
    }

    /// Credits des Runs wurden per Werbung verdoppelt.
    var creditsDoubled = false
    /// Läuft gerade eine Werbung? (Buttons sperren)
    var isAdInProgress = false
    /// Schrottkosten für das Weiterfliegen ohne Werbung.
    var reviveScrapCost = 0
    var canAffordScrapRevive = false

    var phase: Phase = .countdown(3)
    var score = 0
    var distance = 0
    var credits = 0
    var scrap = 0
    var speed = 0
    var multiplier = 1
    var activePowerUps: [ActivePowerUp] = []
}

/// Verbindet Simulation (Logik), Renderer (SceneKit) und Eingabe (SwiftUI-Gesten).
@MainActor
final class EscapeGameController {
    let hud = EscapeHUD()
    let renderer = EscapeRenderer()
    private(set) var simulation: EscapeSimulation

    /// Wird von der Steuerungs-Ebene gesetzt.
    var input: SteeringInput = .none

    private let loadout: RunLoadout
    private var loop: FrameLoop?
    private var countdown: Float = 3
    private var hudTimer: Float = 0
    private var gameOverDelay: Float = 0
    private var reviveTimer: Float = 0
    private let onFinish: (RunStats) -> Bool
    private let ads: AdsManager
    private let upgrades: UpgradeManager

    /// Sekunden, die das Weiterfliegen-Angebot stehen bleibt.
    static let reviveOfferSeconds: Float = 6
    /// Wiederbelebungen pro Run (die erste per Werbung oder Schrott).
    static let maxRevives = 1

    init(loadout: RunLoadout, ads: AdsManager, upgrades: UpgradeManager, onFinish: @escaping (RunStats) -> Bool) {
        self.loadout = loadout
        self.ads = ads
        self.upgrades = upgrades
        self.onFinish = onFinish
        simulation = EscapeSimulation(loadout: loadout)
        loop = FrameLoop { [weak self] dt in self?.frame(dt) }
        renderer.sync(simulation, deltaTime: 0)
    }

    var playerPosition: SIMD2<Float> { simulation.movement.state.position }
    var planeHalfExtents: SIMD2<Float> { simulation.movement.tuning.planeHalfExtents }

    func start() {
        loop?.start()
        Haptics.countdownTick()
    }
    func stop() { loop?.stop() }

    func pause() {
        guard hud.phase == .running || isCountingDown else { return }
        hud.phase = .paused
    }

    func resume() {
        guard hud.phase == .paused else { return }
        countdown = 3
        hud.phase = .countdown(3)
        input = .none
    }

    private var isCountingDown: Bool {
        if case .countdown = hud.phase { return true }
        return false
    }

    private func frame(_ dt: Float) {
        switch hud.phase {
        case .paused:
            return
        case .countdown:
            countdown -= dt
            let shown = Int(ceil(countdown))
            if countdown <= 0 {
                hud.phase = .running
                Haptics.countdownGo()
            } else if hud.phase != .countdown(shown) {
                hud.phase = .countdown(shown)
                Haptics.countdownTick()
            }
            renderer.sync(simulation, deltaTime: dt)
            return
        case .reviveOffer:
            // Countdown läuft nicht weiter, solange die Werbung spielt
            guard !hud.isAdInProgress else { return }
            reviveTimer -= dt
            let shown = max(0, Int(ceil(reviveTimer)))
            if reviveTimer <= 0 {
                finishRun()
            } else if hud.phase != .reviveOffer(secondsLeft: shown) {
                hud.phase = .reviveOffer(secondsLeft: shown)
            }
            return
        case .gameOver:
            // Szene läuft weiter (Explosion, Trümmer), Simulation steht.
            return
        case .running:
            break
        }

        var input = self.input
        #if DEBUG
        // `-AstraAutopilot YES`: folgt dem sicheren Korridor (Kamera-/Balancing-Tests ohne Touch)
        if UserDefaults.standard.bool(forKey: "AstraAutopilot") {
            let lookAhead = -simulation.movement.state.forwardSpeed * 0.12
            input = .target(simulation.spawner.corridorCenter(atZ: lookAhead))
        }
        #endif
        let events = simulation.step(deltaTime: dt, input: input)
        renderer.sync(simulation, deltaTime: dt)
        if !events.isEmpty {
            renderer.play(events, playerPosition: simulation.movement.state.position3D)
        }

        hudTimer -= dt
        if hudTimer <= 0 || !events.isEmpty {
            hudTimer = 1.0 / 15.0
            publishHUD()
        }

        if simulation.isGameOver {
            gameOverDelay += dt
            if gameOverDelay > 0.9 {
                gameOverDelay = 0
                publishHUD()
                if simulation.revivesUsed < Self.maxRevives {
                    offerRevive()
                } else {
                    finishRun()
                }
            }
        }
    }

    // MARK: - Weiterfliegen

    private func offerRevive() {
        reviveTimer = Self.reviveOfferSeconds
        // Schrott-Preis wächst mit der Distanz (lange Runs sind wertvoller)
        hud.reviveScrapCost = 3 + Int(simulation.stats.distance / 2_500)
        hud.canAffordScrapRevive = upgrades.wallet.scrap >= hud.reviveScrapCost
        hud.phase = .reviveOffer(secondsLeft: Int(Self.reviveOfferSeconds))
    }

    /// „Weiterfliegen“ per Belohnungs-Werbung.
    func reviveWithAd() {
        guard case .reviveOffer = hud.phase, !hud.isAdInProgress else { return }
        hud.isAdInProgress = true
        Task {
            let rewarded = await ads.showRewarded(.revive)
            hud.isAdInProgress = false
            if rewarded { revive() }
        }
    }

    /// „Weiterfliegen“ gegen Schrott.
    func reviveWithScrap() {
        guard case .reviveOffer = hud.phase,
              upgrades.spend(Price(scrap: hud.reviveScrapCost)) else { return }
        revive()
    }

    /// Angebot ausschlagen.
    func declineRevive() {
        guard case .reviveOffer = hud.phase else { return }
        finishRun()
    }

    private func revive() {
        simulation.revive()
        renderer.playerRevived(at: simulation.movement.state.position3D)
        input = .none
        countdown = 3
        hud.phase = .countdown(3)
        Haptics.countdownTick()
    }

    private func finishRun() {
        let stats = simulation.stats
        let isNewHighscore = onFinish(stats)
        publishHUD()
        hud.phase = .gameOver(stats, newHighscore: isNewHighscore)
    }

    // MARK: - Game Over

    /// Credits des Runs per Werbung verdoppeln (einmal).
    func doubleCreditsWithAd() {
        guard case .gameOver(let stats, _) = hud.phase, !hud.creditsDoubled,
              !hud.isAdInProgress, stats.credits > 0 else { return }
        hud.isAdInProgress = true
        Task {
            let rewarded = await ads.showRewarded(.doubleRunCredits)
            hud.isAdInProgress = false
            if rewarded {
                upgrades.deposit(credits: stats.credits)
                hud.creditsDoubled = true
                Haptics.purchase()
            }
        }
    }

    /// Run verlassen (Neustart/Hub). Zeigt gelegentlich eine Vollbild-Werbung davor.
    func leave(then action: @escaping @MainActor () -> Void) {
        guard !hud.isAdInProgress else { return }
        hud.isAdInProgress = true
        Task {
            await ads.runFinished()
            hud.isAdInProgress = false
            action()
        }
    }

    private func publishHUD() {
        let stats = simulation.stats
        hud.score = stats.score
        hud.distance = Int(stats.distance)
        hud.credits = stats.credits
        hud.scrap = stats.scrap
        hud.speed = Int(simulation.movement.state.forwardSpeed * 3.6)
        hud.multiplier = simulation.multiplier
        hud.activePowerUps = PowerUpKind.allCases.compactMap { kind in
            guard let remaining = simulation.powerUps.remaining[kind], remaining > 0 else { return nil }
            let total = kind.baseDuration * loadout.powerUpDurationMultiplier
            return .init(kind: kind, fraction: Double(min(1, remaining / max(total, 0.01))))
        }
    }
}
