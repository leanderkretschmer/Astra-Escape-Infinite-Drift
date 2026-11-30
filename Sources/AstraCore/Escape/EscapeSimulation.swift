import Foundation
import simd

public enum SimulationEvent: Sendable, Equatable {
    case collected(CollectibleKind)
    case powerUpActivated(PowerUpKind)
    case powerUpExpired(PowerUpKind)
    case shieldAbsorbedHit
    case obstacleSmashed(id: Int)
    case empBlast(destroyed: Int)
    case crashed
}

public struct RunStats: Sendable, Equatable, Codable {
    public var distance: Double = 0
    public var score: Int = 0
    public var credits: Int = 0
    public var scrap: Int = 0
    public var duration: Double = 0

    public init() {}
}

/// Ein kompletter Escape-Run als reine Logik:
/// Bewegung + Spawner + Kollision + Power-ups + Score.
///
/// Der Renderer ruft pro Frame `step` auf und liest anschließend `movement.state`,
/// `spawner.obstacles` und `spawner.collectibles` aus.
public final class EscapeSimulation {
    public static let playerRadius: Float = 0.55
    public static let pickupRadius: Float = 0.9
    public static let boostSpeedMultiplier: Float = 1.6
    /// EMP räumt alle Hindernisse bis zu dieser Distanz vor dem Spieler ab.
    public static let empRange: Float = 80
    public static let invulnerabilityAfterShieldHit: Float = 1.2

    public let movement: PlaneMovementController
    public let spawner: ObstacleSpawner
    public let loadout: RunLoadout

    public private(set) var powerUps = PowerUpState()
    public private(set) var stats = RunStats()
    public private(set) var isGameOver = false
    public private(set) var invulnerability: Float = 0
    /// Wie oft in diesem Run wiederbelebt wurde (Werbung/Schrott).
    public private(set) var revivesUsed = 0

    /// Schutzzeit nach einer Wiederbelebung.
    public static let reviveInvulnerability: Float = 3

    private var scoreAccumulator: Double = 0

    public init(
        loadout: RunLoadout = .init(),
        seed: UInt64 = .random(in: 0...UInt64.max),
        tuning: MovementTuning = .init(),
        spawnerConfig: SpawnerConfig = .init(),
        difficulty: DifficultyCurve = .init()
    ) {
        self.loadout = loadout
        self.movement = PlaneMovementController(tuning: tuning, loadout: loadout)
        self.spawner = ObstacleSpawner(
            seed: seed,
            planeHalfExtents: tuning.planeHalfExtents,
            playerLateralSpeed: movement.lateralMaxSpeed,
            loadout: loadout,
            config: spawnerConfig,
            difficulty: difficulty
        )
        if loadout.startsWithShield {
            powerUps.activate(.shield, durationMultiplier: loadout.powerUpDurationMultiplier)
        }
        if loadout.launchBoostDistance > 0 {
            // Katapult-Start aus der Luftschleuse
            let boostedSpeed = movement.baseForwardSpeed * Self.boostSpeedMultiplier
            powerUps.activate(.boost, durationMultiplier: 1, duration: loadout.launchBoostDistance / boostedSpeed)
        }
    }

    /// Setzt einen abgestürzten Run fort: räumt die Hindernisse direkt vor dem Spieler ab
    /// und gewährt kurze Unverwundbarkeit. Distanz, Score und Ausbeute bleiben erhalten.
    public func revive() {
        guard isGameOver else { return }
        isGameOver = false
        revivesUsed += 1
        invulnerability = Self.reviveInvulnerability
        spawner.destroyObstacles(inZRange: -60...(Self.playerRadius + 6))
    }

    public var multiplier: Int {
        powerUps.isActive(.multiplier) ? 2 : 1
    }

    @discardableResult
    public func step(deltaTime: Float, input: SteeringInput) -> [SimulationEvent] {
        guard !isGameOver else { return [] }
        let dt = min(max(deltaTime, 0), 1.0 / 20.0)
        guard dt > 0 else { return [] }
        var events: [SimulationEvent] = []

        for kind in powerUps.tick(dt) {
            events.append(.powerUpExpired(kind))
        }
        invulnerability = max(0, invulnerability - dt)

        movement.speedMultiplier = powerUps.isActive(.boost) ? Self.boostSpeedMultiplier : 1
        movement.update(deltaTime: dt, input: input)
        let player = movement.state
        spawner.update(deltaTime: dt, forwardSpeed: player.forwardSpeed, distance: player.distance)

        if loadout.magnetRadius > 0 {
            spawner.attractCollectibles(
                to: player.position3D,
                radius: loadout.magnetRadius,
                speed: 18,
                deltaTime: dt
            )
        }

        collectPickups(player: player.position3D, events: &events)
        resolveCollisions(player: player.position3D, events: &events)

        stats.duration += Double(dt)
        stats.distance = player.distance
        scoreAccumulator += Double(player.forwardSpeed * dt) * Double(multiplier)
        stats.score = Int(scoreAccumulator)
        return events
    }

    // MARK: - Pickups

    private func collectPickups(player: SIMD3<Float>, events: inout [SimulationEvent]) {
        let reach = Self.pickupRadius + Self.playerRadius
        for item in spawner.collectibles where !item.isCollected {
            guard abs(item.position.z) < reach,
                  simd_distance_squared(item.position, player) < reach * reach else { continue }
            spawner.markCollected(id: item.id)
            events.append(.collected(item.kind))
            switch item.kind {
            case .credit:
                stats.credits += multiplier
            case .scrap:
                stats.scrap += 1
            case .powerUp(let kind):
                activate(kind, events: &events)
            }
        }
    }

    private func activate(_ kind: PowerUpKind, events: inout [SimulationEvent]) {
        events.append(.powerUpActivated(kind))
        if kind == .emp {
            let destroyed = spawner.destroyObstacles(inZRange: -Self.empRange...Self.playerRadius + 2)
            events.append(.empBlast(destroyed: destroyed))
        } else {
            powerUps.activate(kind, durationMultiplier: loadout.powerUpDurationMultiplier)
        }
    }

    // MARK: - Kollision (Kugel gegen Kugel, mit Z-Broadphase)

    private func resolveCollisions(player: SIMD3<Float>, events: inout [SimulationEvent]) {
        for obstacle in spawner.obstacles where !obstacle.isDestroyed {
            guard abs(obstacle.position.z) < obstacle.boundingRadius + Self.playerRadius else { continue }
            let hit = obstacle.colliders.contains { collider in
                let reach = collider.radius + Self.playerRadius
                return simd_distance_squared(obstacle.position + collider.offset, player) < reach * reach
            }
            guard hit else { continue }

            if powerUps.isActive(.boost) {
                spawner.destroyObstacle(id: obstacle.id)
                events.append(.obstacleSmashed(id: obstacle.id))
            } else if invulnerability > 0 {
                continue
            } else if powerUps.isActive(.shield) {
                powerUps.consume(.shield)
                invulnerability = Self.invulnerabilityAfterShieldHit
                spawner.destroyObstacle(id: obstacle.id)
                events.append(.shieldAbsorbedHit)
            } else {
                isGameOver = true
                events.append(.crashed)
                return
            }
        }
    }
}
