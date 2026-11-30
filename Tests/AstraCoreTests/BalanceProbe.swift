import Testing
import simd
@testable import AstraCore

/// Simulierter „menschlicher“ Spieler: reagiert mit Verzögerung, zielt ungenau.
/// Dient zum Austarieren von Schwierigkeit und Einkommen (Werte werden geloggt).
struct HumanBot {
    var reactionDelay: Float
    var aimNoise: Float
    var rng: SplitMix64
    private var history: [(t: Float, target: SIMD2<Float>)] = []
    private var time: Float = 0
    private var noise = SIMD2<Float>.zero

    init(reactionDelay: Float, aimNoise: Float, seed: UInt64) {
        self.reactionDelay = reactionDelay
        self.aimNoise = aimNoise
        self.rng = SplitMix64(seed: seed)
    }

    mutating func input(for simulation: EscapeSimulation, dt: Float) -> SteeringInput {
        time += dt
        let lookAhead = -simulation.movement.state.forwardSpeed * 0.35
        history.append((time, simulation.spawner.corridorCenter(atZ: lookAhead)))
        while history.count > 1, history[1].t <= time - reactionDelay { history.removeFirst() }
        if Float.random(in: 0..<1, using: &rng) < dt * 2 {
            noise = SIMD2(Float.random(in: -1...1, using: &rng), Float.random(in: -1...1, using: &rng)) * aimNoise
        }
        return .target(history[0].target + noise)
    }
}

/// Manuelle Balance-Sonde (dauert einige Minuten). Zum Ausführen `.disabled` entfernen und
/// `swift test --filter BalanceProbe` starten. Zielwerte (Stand 2026-11): Anfänger ≈ 60–120 s
/// und ≈ 100–150 Credits pro Run.
@Suite("BalanceProbe", .disabled("Manuelle Balance-Sonde")) struct BalanceProbe {
    static func runBot(seed: UInt64, delay: Float, noise: Float, loadout: RunLoadout = .init()) -> (seconds: Double, stats: RunStats) {
        let simulation = EscapeSimulation(loadout: loadout, seed: seed)
        var bot = HumanBot(reactionDelay: delay, aimNoise: noise, seed: seed &+ 99)
        let dt: Float = 1.0 / 60.0
        for _ in 0..<(60 * 60 * 15) where !simulation.isGameOver {
            simulation.step(deltaTime: dt, input: bot.input(for: simulation, dt: dt))
        }
        return (simulation.stats.duration, simulation.stats)
    }

    @Test func probe() {
        for (label, delay, noise) in [("Anfänger", Float(0.32), Float(0.55)), ("Geübt", Float(0.22), Float(0.35)), ("Profi", Float(0.15), Float(0.2))] {
            var results = (1...24).map { Self.runBot(seed: UInt64($0), delay: delay, noise: noise) }
            results.sort { $0.seconds < $1.seconds }
            let median = results[results.count / 2]
            let avgCredits = results.map(\.stats.credits).reduce(0, +) / results.count
            let avgScrap = Double(results.map(\.stats.scrap).reduce(0, +)) / Double(results.count)
            print("BALANCE \(label): median \(Int(median.seconds)) s, \(Int(median.stats.distance)) m | min \(Int(results.first!.seconds)) s max \(Int(results.last!.seconds)) s | Ø Credits \(avgCredits) | Ø Schrott \(String(format: "%.1f", avgScrap))")
        }
    }
}
