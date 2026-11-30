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
        case gameOver(RunStats, newHighscore: Bool)
    }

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
    private let onFinish: (RunStats) -> Bool

    init(loadout: RunLoadout, onFinish: @escaping (RunStats) -> Bool) {
        self.loadout = loadout
        self.onFinish = onFinish
        simulation = EscapeSimulation(loadout: loadout)
        loop = FrameLoop { [weak self] dt in self?.frame(dt) }
        renderer.sync(simulation, deltaTime: 0)
    }

    var playerPosition: SIMD2<Float> { simulation.movement.state.position }
    var planeHalfExtents: SIMD2<Float> { simulation.movement.tuning.planeHalfExtents }

    func start() { loop?.start() }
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
            } else if hud.phase != .countdown(shown) {
                hud.phase = .countdown(shown)
            }
            renderer.sync(simulation, deltaTime: dt)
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
                let stats = simulation.stats
                let isNewHighscore = onFinish(stats)
                publishHUD()
                hud.phase = .gameOver(stats, newHighscore: isNewHighscore)
            }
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
