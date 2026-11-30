import Foundation
import simd

public struct SpawnerConfig: Sendable, Equatable {
    /// Hier (z = -spawnDistance) entstehen neue Wellen vor dem Spieler.
    public var spawnDistance: Float = 170
    /// Hinter dem Spieler (z > despawnZ) wird recycelt.
    public var despawnZ: Float = 12
    /// Freie Strecke direkt nach dem Abstoßen von der Luftschleuse.
    public var initialClearDistance: Float = 25
    /// Hindernisse auch etwas außerhalb der Flugebene, damit Ränder kein sicherer Hafen sind.
    public var fieldOverscan: Float = 1.5
    /// Anteil der seitlichen Maximalgeschwindigkeit, den der Korridor dem Spieler abverlangt.
    /// < 1 lässt Reserve für Reaktionszeit und Trägheit.
    public var corridorReachFactor: Float = 0.55
    /// Korridor bleibt so weit vom Rand der Ebene entfernt.
    public var corridorEdgeInset: Float = 0.6
    public var placementAttempts = 10
    /// Hindernisse werden bis zu diesem Anteil des Wellenabstands Richtung Spieler versetzt.
    public var maxZJitterFraction: Float = 0.35
    /// Credits pro Spur. Spuren erscheinen zeitbasiert (≈ alle `creditTrailSeconds` Sekunden),
    /// damit das Einkommen bei hohem Tempo nicht explodiert.
    public var creditsPerTrail = 3
    public var creditTrailSeconds: ClosedRange<Float> = 2.0...3.4
    /// Power-ups erscheinen streckenbasiert (nicht pro Welle), damit sie bei hohem Tempo nicht überhandnehmen.
    /// Das Sensor-Array verkürzt den Abstand.
    public var powerUpsEnabled = true
    public var powerUpInterval: ClosedRange<Float> = 900...1_600
    /// Schrott ebenfalls streckenbasiert; die Bergungsbucht verkürzt den Abstand.
    public var scrapInterval: ClosedRange<Float> = 2_400...4_200
    /// Harte Obergrenze für aktive Hindernisse (Performance-Budget).
    public var maxActiveObstacles = 220

    public init() {}
}

/// Prozeduraler Spawner für Asteroiden, Trümmer und Wracks.
///
/// **Fairness-Garantie:** Pro Welle wird ein Korridor-Wegpunkt gewählt, der vom vorherigen
/// mit `corridorReachFactor × lateralMaxSpeed` erreichbar ist. Kein Hindernis-Collider darf
/// den Korridor (Radius `safeGapRadius`, linear interpoliert zwischen den Wegpunkten)
/// schneiden – auch nicht, wenn es seitlich driftet. Es existiert also immer ein fliegbarer Weg.
///
/// Die Welt bewegt sich auf den Spieler zu (+Z); der Spieler bleibt bei z = 0.
public final class ObstacleSpawner {
    public struct Waypoint: Sendable, Equatable {
        public var z: Float
        public var center: SIMD2<Float>
    }

    public enum WavePattern: Sendable, Equatable, CaseIterable {
        case scatter, ring, debrisWall, wreck
    }

    public let config: SpawnerConfig
    public let difficulty: DifficultyCurve
    public let planeHalfExtents: SIMD2<Float>

    public private(set) var obstacles: [Obstacle] = []
    public private(set) var collectibles: [Collectible] = []
    /// Korridor-Wegpunkte, ältester (spielernächster) zuerst.
    public private(set) var corridor: [Waypoint]
    public private(set) var wavesSpawned = 0
    public private(set) var lastPattern: WavePattern?

    private let playerLateralSpeed: Float
    private let loadout: RunLoadout
    private var rng: SplitMix64
    private var nextID = 0
    private var distanceToNextWave: Float
    private var distanceToNextPowerUp: Float = 0
    private var distanceToNextScrap: Float = 0
    private var distanceToNextTrail: Float = 0

    public init(
        seed: UInt64,
        planeHalfExtents: SIMD2<Float>,
        playerLateralSpeed: Float,
        loadout: RunLoadout = .init(),
        config: SpawnerConfig = .init(),
        difficulty: DifficultyCurve = .init()
    ) {
        self.rng = SplitMix64(seed: seed)
        self.planeHalfExtents = planeHalfExtents
        self.playerLateralSpeed = playerLateralSpeed
        self.loadout = loadout
        self.config = config
        self.difficulty = difficulty
        self.corridor = [Waypoint(z: 0, center: .zero)]
        self.distanceToNextWave = config.initialClearDistance
        self.distanceToNextPowerUp = Float.random(in: config.powerUpInterval, using: &rng) / max(loadout.powerUpChanceMultiplier, 0.1)
        self.distanceToNextScrap = Float.random(in: config.scrapInterval, using: &rng) / max(loadout.scrapChanceMultiplier, 0.1)
    }

    // MARK: - Update

    public func update(deltaTime dt: Float, forwardSpeed: Float, distance: Double) {
        let dz = forwardSpeed * dt

        // 1) Welt bewegen
        for i in obstacles.indices {
            obstacles[i].position.z += dz
            obstacles[i].position.x += obstacles[i].drift.x * dt
            obstacles[i].position.y += obstacles[i].drift.y * dt
            obstacles[i].rotation += obstacles[i].spin * dt
        }
        for i in collectibles.indices {
            collectibles[i].position.z += dz
        }
        for i in corridor.indices {
            corridor[i].z += dz
        }

        // 2) Recyceln
        let despawnZ = config.despawnZ
        obstacles.removeAll { $0.isDestroyed || $0.position.z - $0.boundingRadius > despawnZ }
        collectibles.removeAll { $0.isCollected || $0.position.z > despawnZ }
        while corridor.count > 2, corridor[1].z > despawnZ {
            corridor.removeFirst()
        }

        // 3) Neue Wellen – distanzbasiert, damit die Dichte unabhängig von der Framerate ist
        distanceToNextWave -= dz
        distanceToNextPowerUp -= dz
        distanceToNextScrap -= dz
        distanceToNextTrail -= dz
        while distanceToNextWave <= 0 {
            let snapshot = difficulty.snapshot(atDistance: distance)
            let overshoot = -distanceToNextWave
            spawnWave(atZ: -config.spawnDistance + overshoot, snapshot: snapshot, forwardSpeed: forwardSpeed)
            distanceToNextWave += snapshot.waveSpacing
        }
    }

    /// Korridor-Mittelpunkt bei gegebenem z (linear interpoliert).
    /// Wird auch von Tutorials/Autopilot/Sensor-Upgrade genutzt.
    public func corridorCenter(atZ z: Float) -> SIMD2<Float> {
        guard let first = corridor.first, let last = corridor.last else { return .zero }
        if z >= first.z { return first.center }
        if z <= last.z { return last.center }
        for i in 0..<(corridor.count - 1) {
            let a = corridor[i], b = corridor[i + 1]
            if z <= a.z, z >= b.z {
                let span = a.z - b.z
                let t = span > 0 ? (a.z - z) / span : 0
                return simd_mix(a.center, b.center, SIMD2(repeating: t))
            }
        }
        return last.center
    }

    // MARK: - Mutationen durch die Simulation

    public func markCollected(id: Int) {
        if let index = collectibles.firstIndex(where: { $0.id == id }) {
            collectibles[index].isCollected = true
        }
    }

    public func destroyObstacle(id: Int) {
        if let index = obstacles.firstIndex(where: { $0.id == id }) {
            obstacles[index].isDestroyed = true
        }
    }

    /// EMP: zerstört alle Hindernisse im angegebenen Z-Bereich, liefert die Anzahl.
    @discardableResult
    public func destroyObstacles(inZRange range: ClosedRange<Float>) -> Int {
        var count = 0
        for i in obstacles.indices where !obstacles[i].isDestroyed && range.contains(obstacles[i].position.z) {
            obstacles[i].isDestroyed = true
            count += 1
        }
        return count
    }

    /// Credit-Magnet: zieht Credits/Schrott im Radius zum Spieler.
    public func attractCollectibles(to target: SIMD3<Float>, radius: Float, speed: Float, deltaTime dt: Float) {
        guard radius > 0 else { return }
        for i in collectibles.indices {
            guard !collectibles[i].isCollected else { continue }
            switch collectibles[i].kind {
            case .credit, .scrap: break
            case .powerUp: continue
            }
            let delta = target - collectibles[i].position
            let distance = simd_length(delta)
            guard distance < radius, distance > 0.001 else { continue }
            let step = min(speed * dt, distance)
            collectibles[i].position += delta / distance * step
        }
    }

    // MARK: - Wellen

    private struct WaveContext {
        var z: Float
        var segmentLength: Float
        var gapRadius: Float
        /// Seitliche Erreichbarkeit pro Meter Vorwärtsflug.
        var reachPerMeter: Float
        /// Konservative (langsamste) Vorwärtsgeschwindigkeit für Drift-Vorhersagen.
        var minForwardSpeed: Float
    }

    private func spawnWave(atZ waveZ: Float, snapshot s: DifficultySnapshot, forwardSpeed: Float) {
        wavesSpawned += 1
        let speed = max(forwardSpeed, 1)
        let previous = corridor[corridor.count - 1]
        let segmentLength = max(previous.z - waveZ, 1)
        let reachPerMeter = playerLateralSpeed * config.corridorReachFactor / speed

        // 1) Neuer, garantiert erreichbarer Korridor-Wegpunkt
        let maxShift = reachPerMeter * min(segmentLength, s.waveSpacing)
        let shift = rng.unitVector2() * Float.random(in: 0...maxShift, using: &rng)
        let inset = simd_max(planeHalfExtents - config.corridorEdgeInset, .zero)
        let center = simd_clamp(previous.center + shift, -inset, inset)
        corridor.append(Waypoint(z: waveZ, center: center))

        let ctx = WaveContext(
            z: waveZ,
            segmentLength: segmentLength,
            gapRadius: s.safeGapRadius,
            reachPerMeter: reachPerMeter,
            // Boost kann die Geschwindigkeit um 60 % erhöhen; danach wird es wieder langsamer.
            minForwardSpeed: speed / 1.6
        )

        // 2) Muster wählen
        let pattern = choosePattern(s)
        lastPattern = pattern
        let count = Int.random(in: s.obstaclesPerWave, using: &rng)
        if obstacles.count < config.maxActiveObstacles {
            switch pattern {
            case .scatter:
                spawnScatter(ctx, count: count, snapshot: s)
            case .ring:
                spawnRing(ctx, around: center)
                spawnScatter(ctx, count: count / 2, snapshot: s)
            case .debrisWall:
                spawnDebrisWall(ctx)
            case .wreck:
                if !spawnWreck(ctx) {
                    spawnScatter(ctx, count: count, snapshot: s)
                }
            }
        }

        // 3) Belohnungen entlang des sicheren Pfads
        spawnCollectibles(from: previous, to: corridor[corridor.count - 1], ctx: ctx, snapshot: s, speed: speed)
    }

    private func choosePattern(_ s: DifficultySnapshot) -> WavePattern {
        var roll = Float.random(in: 0..<1, using: &rng)
        if roll < s.wreckChance { return .wreck }
        roll -= s.wreckChance
        if roll < s.debrisWallChance { return .debrisWall }
        roll -= s.debrisWallChance
        if roll < s.ringChance { return .ring }
        return .scatter
    }

    private func spawnScatter(_ ctx: WaveContext, count: Int, snapshot s: DifficultySnapshot) {
        let field = planeHalfExtents + config.fieldOverscan
        for _ in 0..<count {
            let large = rng.chance(s.largeAsteroidChance)
            let kind: ObstacleKind = large ? .asteroidLarge : .asteroidSmall
            let scale = large
                ? Float.random(in: 1.6...2.6, using: &rng)
                : Float.random(in: 0.5...1.1, using: &rng)
            var drift = SIMD2<Float>.zero
            if rng.chance(s.driftChance) {
                drift = rng.unitVector2() * Float.random(in: 0.3...max(0.31, s.maxDriftSpeed), using: &rng)
            }
            let maxJitter = ctx.segmentLength * config.maxZJitterFraction
            for _ in 0..<config.placementAttempts {
                let position = SIMD3<Float>(
                    Float.random(in: -field.x...field.x, using: &rng),
                    Float.random(in: -field.y...field.y, using: &rng),
                    ctx.z + Float.random(in: 0...maxJitter, using: &rng)
                )
                let obstacle = makeObstacle(kind: kind, position: position, scale: scale, drift: drift)
                if isClear(obstacle, ctx) {
                    obstacles.append(obstacle)
                    break
                }
            }
        }
    }

    /// Asteroidenring um den Korridor – ein „Tor“, das den Weg sichtbar macht.
    private func spawnRing(_ ctx: WaveContext, around center: SIMD2<Float>) {
        let pieces = 10
        let phase = Float.random(in: 0..<(2 * .pi), using: &rng)
        for i in 0..<pieces {
            let scale = Float.random(in: 0.6...0.9, using: &rng)
            let colliderRadius = scale * Self.asteroidColliderFactor
            let angle = phase + Float(i) / Float(pieces) * 2 * .pi
            let radius = ctx.gapRadius + colliderRadius + 0.3
            let xy = center + SIMD2(cos(angle), sin(angle)) * radius
            let obstacle = makeObstacle(
                kind: .asteroidSmall,
                position: SIMD3(xy.x, xy.y, ctx.z),
                scale: scale,
                drift: .zero
            )
            if isClear(obstacle, ctx) {
                obstacles.append(obstacle)
            }
        }
    }

    /// Trümmerwand über die ganze Ebene – nur der Korridor bleibt offen.
    private func spawnDebrisWall(_ ctx: WaveContext) {
        let cell: Float = 2.0
        let field = planeHalfExtents + config.fieldOverscan * 0.5
        var x = -field.x
        while x <= field.x {
            var y = -field.y
            while y <= field.y {
                if rng.chance(0.7) {
                    let jitter = SIMD2<Float>(
                        Float.random(in: -0.4...0.4, using: &rng),
                        Float.random(in: -0.4...0.4, using: &rng)
                    )
                    let obstacle = makeObstacle(
                        kind: .debris,
                        position: SIMD3(x + jitter.x, y + jitter.y, ctx.z + Float.random(in: 0...1.5, using: &rng)),
                        scale: Float.random(in: 0.8...1.2, using: &rng),
                        drift: .zero
                    )
                    if isClear(obstacle, ctx) {
                        obstacles.append(obstacle)
                    }
                }
                y += cell
            }
            x += cell
        }
    }

    /// Halb zerstörtes Raumschiff. Liegt längs der Flugrichtung zwischen zwei Wellen.
    private func spawnWreck(_ ctx: WaveContext) -> Bool {
        let length = Self.wreckLength
        let scale = min(Float.random(in: 1.0...1.8, using: &rng), ctx.segmentLength * 0.85 / length)
        guard scale >= 0.6 else { return false }
        let field = planeHalfExtents
        for _ in 0..<config.placementAttempts {
            let position = SIMD3<Float>(
                Float.random(in: -field.x...field.x, using: &rng),
                Float.random(in: -field.y...field.y, using: &rng),
                // Heck auf der Wellenebene, Bug Richtung Spieler
                ctx.z + length * scale * 0.5
            )
            let wreck = makeObstacle(kind: .wreck, position: position, scale: scale, drift: .zero)
            if isClear(wreck, ctx) {
                obstacles.append(wreck)
                // Ein paar Trümmer rund um das Wrack
                for _ in 0..<3 {
                    let offset = rng.unitVector2() * Float.random(in: 2.5...4.5, using: &rng) * scale
                    let debris = makeObstacle(
                        kind: .debris,
                        position: SIMD3(position.x + offset.x, position.y + offset.y,
                                        position.z + Float.random(in: -2...2, using: &rng) * scale),
                        scale: Float.random(in: 0.6...1.0, using: &rng),
                        drift: rng.unitVector2() * 0.4
                    )
                    if isClear(debris, ctx) {
                        obstacles.append(debris)
                    }
                }
                return true
            }
        }
        return false
    }

    private func spawnCollectibles(from previous: Waypoint, to next: Waypoint, ctx: WaveContext, snapshot s: DifficultySnapshot, speed: Float) {
        let trailLength = min(previous.z - next.z, s.waveSpacing)

        // Credit-Spur entlang des sicheren Pfads – zeitbasiert (Abstand wächst mit dem Tempo)
        if distanceToNextTrail <= 0 {
            distanceToNextTrail = Float.random(in: config.creditTrailSeconds, using: &rng) * speed
            let n = max(config.creditsPerTrail, 0)
            for i in 0..<n {
                let f = (Float(i) + 0.5) / Float(n)
                let z = next.z + trailLength * f
                let center = corridorCenter(atZ: z)
                appendCollectible(.credit, at: SIMD3(center.x, center.y, z))
            }
        }

        // Power-up genau im Korridor-Tor, streckenbasiert
        if config.powerUpsEnabled, distanceToNextPowerUp <= 0 {
            appendCollectible(.powerUp(randomPowerUp()), at: SIMD3(next.center.x, next.center.y, next.z))
            distanceToNextPowerUp = Float.random(in: config.powerUpInterval, using: &rng)
                / max(loadout.powerUpChanceMultiplier, 0.1)
        }

        // Schrott: Risiko/Belohnung – am Rand des Korridors, streckenbasiert
        if distanceToNextScrap <= 0 {
            let xy = next.center + rng.unitVector2() * ctx.gapRadius * 0.85
            appendCollectible(.scrap, at: SIMD3(xy.x, xy.y, next.z + trailLength * 0.5))
            distanceToNextScrap = Float.random(in: config.scrapInterval, using: &rng)
                / max(loadout.scrapChanceMultiplier, 0.1)
        }
    }

    private func randomPowerUp() -> PowerUpKind {
        let roll = Float.random(in: 0..<1, using: &rng)
        switch roll {
        case ..<0.35: return .shield
        case ..<0.65: return .multiplier
        case ..<0.85: return .boost
        default: return .emp
        }
    }

    // MARK: - Fabrik & Fairness-Prüfung

    static let asteroidColliderFactor: Float = 0.85
    static let wreckLength: Float = 6

    private func makeObstacle(kind: ObstacleKind, position: SIMD3<Float>, scale: Float, drift: SIMD2<Float>) -> Obstacle {
        nextID += 1
        let colliders: [CollisionSphere]
        let bounding: Float
        let spin: SIMD3<Float>
        switch kind {
        case .asteroidSmall, .asteroidLarge:
            // Collider etwas kleiner als das Mesh – verzeihendes Spielgefühl
            colliders = [CollisionSphere(offset: .zero, radius: scale * Self.asteroidColliderFactor)]
            bounding = scale * 1.25
            spin = randomSpin(maxSpeed: 1.2)
        case .debris:
            colliders = [CollisionSphere(offset: .zero, radius: scale * 0.7)]
            bounding = scale * 1.0
            spin = randomSpin(maxSpeed: 2.0)
        case .wreck:
            let half = Self.wreckLength * 0.5 - 0.75
            colliders = stride(from: -half, through: half, by: 1.5).map {
                CollisionSphere(offset: SIMD3(0, 0, $0 * scale), radius: 1.0 * scale)
            }
            bounding = (Self.wreckLength * 0.5 + 0.5) * scale
            spin = SIMD3(0, 0, Float.random(in: -0.08...0.08, using: &rng))
        }
        return Obstacle(
            id: nextID,
            kind: kind,
            variant: Int.random(in: 0..<kind.variantCount, using: &rng),
            scale: scale,
            position: position,
            rotation: SIMD3(
                Float.random(in: 0..<(2 * .pi), using: &rng),
                Float.random(in: 0..<(2 * .pi), using: &rng),
                Float.random(in: 0..<(2 * .pi), using: &rng)
            ) * (kind == .wreck ? SIMD3(0, 0, 1) : SIMD3(1, 1, 1)),
            spin: spin,
            drift: drift,
            colliders: colliders,
            boundingRadius: bounding
        )
    }

    private func randomSpin(maxSpeed: Float) -> SIMD3<Float> {
        SIMD3(
            Float.random(in: -maxSpeed...maxSpeed, using: &rng),
            Float.random(in: -maxSpeed...maxSpeed, using: &rng),
            Float.random(in: -maxSpeed...maxSpeed, using: &rng)
        )
    }

    /// Prüft alle Collider entlang ihrer Drift-Bahn gegen den Korridor.
    private func isClear(_ obstacle: Obstacle, _ ctx: WaveContext) -> Bool {
        let newestZ = corridor[corridor.count - 1].z
        for collider in obstacle.colliders {
            let p = obstacle.position + collider.offset
            // Zeit, bis das Hindernis den Spieler (z = 0) erreicht → maximale Drift-Strecke
            let arrival = max(0, -p.z) / ctx.minForwardSpeed
            // Gesamte Driftbahn (Strecke) gegen den Korridor prüfen – nicht nur Stichproben,
            // sonst kann die Bahn zwischen zwei Prüfpunkten durch den Korridor schneiden.
            let start = SIMD2(p.x, p.y)
            let end = start + obstacle.drift * arrival
            for dz in [-collider.radius, 0, collider.radius] {
                let sampleZ = p.z + dz
                let center = corridorCenter(atZ: sampleZ)
                // Hinter dem neuesten Wegpunkt ist der Korridor noch unbekannt → Reserve
                let slack = max(0, newestZ - sampleZ) * ctx.reachPerMeter
                if distanceFromSegment(center, start, end) < ctx.gapRadius + collider.radius + slack {
                    return false
                }
            }
        }
        return true
    }

    private func distanceFromSegment(_ point: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let ab = b - a
        let lengthSquared = simd_length_squared(ab)
        guard lengthSquared > 1e-6 else { return simd_distance(point, a) }
        let t = simd_clamp(simd_dot(point - a, ab) / lengthSquared, 0, 1)
        return simd_distance(point, a + ab * t)
    }

    private func appendCollectible(_ kind: CollectibleKind, at position: SIMD3<Float>) {
        nextID += 1
        collectibles.append(Collectible(id: nextID, kind: kind, position: position))
    }
}
