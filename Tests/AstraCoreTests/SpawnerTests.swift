import Testing
import simd
@testable import AstraCore

@Suite("ObstacleSpawner & EscapeSimulation")
struct SpawnerTests {
    @Test func sameSeedProducesSameField() {
        func run(seed: UInt64) -> [SIMD3<Float>] {
            let spawner = ObstacleSpawner(seed: seed, planeHalfExtents: SIMD2(4, 5), playerLateralSpeed: 11)
            for _ in 0..<600 {
                spawner.update(deltaTime: 1.0 / 60.0, forwardSpeed: 30, distance: 500)
            }
            return spawner.obstacles.map(\.position)
        }
        #expect(run(seed: 42) == run(seed: 42))
        #expect(run(seed: 42) != run(seed: 7))
        #expect(!run(seed: 42).isEmpty)
    }

    @Test func difficultyIncreasesWithDistance() {
        let curve = DifficultyCurve()
        let early = curve.snapshot(atDistance: 0)
        let late = curve.snapshot(atDistance: 20_000)
        #expect(late.waveSpacing < early.waveSpacing)
        #expect(late.obstaclesPerWave.upperBound > early.obstaclesPerWave.upperBound)
        #expect(late.safeGapRadius < early.safeGapRadius)
    }

    @Test func obstaclesNeverBlockCorridorAtSpawn() {
        let spawner = ObstacleSpawner(seed: 99, planeHalfExtents: SIMD2(4, 5), playerLateralSpeed: 11)
        let curve = DifficultyCurve()
        var distance: Double = 0
        for _ in 0..<(60 * 60) {
            let dt: Float = 1.0 / 60.0
            distance += Double(60 * dt)
            spawner.update(deltaTime: dt, forwardSpeed: 60, distance: distance)
            let gap = curve.snapshot(atDistance: distance).safeGapRadius
            for obstacle in spawner.obstacles where obstacle.drift == .zero {
                for collider in obstacle.colliders {
                    let p = obstacle.position + collider.offset
                    let center = spawner.corridorCenter(atZ: p.z)
                    // Kleine Toleranz: die Lücke schrumpft während das Hindernis unterwegs ist
                    #expect(simd_distance(SIMD2(p.x, p.y), center) >= collider.radius + gap * 0.9)
                }
            }
        }
    }

    /// Fairness-Test: Ein Autopilot, der dem Korridor folgt, überlebt
    /// 4 Minuten bis weit in die Maximalschwierigkeit – ganz ohne Power-ups.
    @Test(arguments: [1, 2, 3, 4, 5] as [UInt64])
    func autopilotFollowingCorridorSurvives(seed: UInt64) {
        var config = SpawnerConfig()
        config.powerUpsEnabled = false
        let simulation = EscapeSimulation(seed: seed, spawnerConfig: config)
        let dt: Float = 1.0 / 60.0
        for _ in 0..<(60 * 240) {
            let lookAhead = -simulation.movement.state.forwardSpeed * 0.12
            let target = simulation.spawner.corridorCenter(atZ: lookAhead)
            simulation.step(deltaTime: dt, input: .target(target))
            if simulation.isGameOver { break }
        }
        #expect(!simulation.isGameOver, "Absturz nach \(Int(simulation.stats.distance)) m")
        #expect(simulation.stats.distance > 10_000)
        #expect(simulation.stats.credits > 0)
    }

    @Test func idlePlayerEventuallyCrashes() {
        var config = SpawnerConfig()
        config.powerUpsEnabled = false
        let simulation = EscapeSimulation(seed: 3, spawnerConfig: config)
        for _ in 0..<(60 * 600) where !simulation.isGameOver {
            simulation.step(deltaTime: 1.0 / 60.0, input: .none)
        }
        #expect(simulation.isGameOver)
    }

    @Test func shieldAbsorbsOneHit() {
        var loadout = RunLoadout()
        loadout.startsWithShield = true
        loadout.powerUpDurationMultiplier = 100
        var config = SpawnerConfig()
        config.powerUpsEnabled = false
        let simulation = EscapeSimulation(loadout: loadout, seed: 3, spawnerConfig: config)
        var absorbed = false
        for _ in 0..<(60 * 600) where !simulation.isGameOver {
            let events = simulation.step(deltaTime: 1.0 / 60.0, input: .none)
            if events.contains(.shieldAbsorbedHit) { absorbed = true }
        }
        #expect(absorbed)
        #expect(simulation.isGameOver)
    }
}
