import Foundation

/// Alle Spawner-Parameter für einen bestimmten Moment des Runs.
public struct DifficultySnapshot: Sendable, Equatable {
    /// Normierte Schwierigkeit 0 (Start) … 1 (Maximum).
    public var level: Float
    /// Abstand zwischen zwei Hindernis-Wellen in Metern (kleiner = dichter).
    public var waveSpacing: Float
    /// Anzahl der Hindernisse pro Streuwelle.
    public var obstaclesPerWave: ClosedRange<Int>
    /// Radius des garantiert freien Durchflug-Korridors.
    public var safeGapRadius: Float
    public var largeAsteroidChance: Float
    public var driftChance: Float
    public var maxDriftSpeed: Float
    public var wreckChance: Float
    public var debrisWallChance: Float
    public var ringChance: Float
}

/// Progressive Schwierigkeit als Funktion der geflogenen Distanz.
///
/// `level = 1 - 0.5^(distance / halfDistance)` – schnell spürbarer Anstieg am Anfang,
/// danach asymptotische Annäherung an das Maximum. Der Geschwindigkeits-Anstieg
/// (siehe `PlaneMovementController`) läuft separat weiter, sodass der Run nie
/// komplett „einfriert“.
public struct DifficultyCurve: Sendable, Equatable {
    public var halfDistance: Double

    public init(halfDistance: Double = 2_500) {
        self.halfDistance = halfDistance
    }

    public func level(atDistance distance: Double) -> Float {
        Float(1 - pow(0.5, max(distance, 0) / halfDistance))
    }

    public func snapshot(atDistance distance: Double) -> DifficultySnapshot {
        let t = level(atDistance: distance)
        let minCount = Int(lerp(3, 7, t).rounded())
        let maxCount = Int(lerp(6, 15, t).rounded())
        return DifficultySnapshot(
            level: t,
            waveSpacing: lerp(36, 17, t),
            obstaclesPerWave: minCount...max(minCount, maxCount),
            safeGapRadius: lerp(3.0, 1.7, t),
            largeAsteroidChance: lerp(0.15, 0.35, t),
            driftChance: lerp(0.0, 0.45, t),
            maxDriftSpeed: lerp(0.3, 3.0, t),
            wreckChance: lerp(0.04, 0.16, t),
            debrisWallChance: t < 0.15 ? 0 : lerp(0.05, 0.22, t),
            ringChance: lerp(0.06, 0.12, t)
        )
    }
}
