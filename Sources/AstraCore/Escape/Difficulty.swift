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
    /// Anteil der Wellen mit Credit-Spur (sinkt mit der Schwierigkeit – Tempo gleicht es aus).
    public var creditTrailChance: Float
}

/// Progressive Schwierigkeit als Funktion der geflogenen Distanz.
///
/// `level = 1 - 0.5^(distance / halfDistance)` – schnell spürbarer Anstieg am Anfang,
/// danach asymptotische Annäherung an das Maximum. Der Geschwindigkeits-Anstieg
/// (siehe `PlaneMovementController`) läuft separat weiter, sodass der Run nie
/// komplett „einfriert“.
public struct DifficultyCurve: Sendable, Equatable {
    public var halfDistance: Double

    public init(halfDistance: Double = 1_300) {
        self.halfDistance = halfDistance
    }

    public func level(atDistance distance: Double) -> Float {
        Float(1 - pow(0.5, max(distance, 0) / halfDistance))
    }

    public func snapshot(atDistance distance: Double) -> DifficultySnapshot {
        let t = level(atDistance: distance)
        let minCount = Int(lerp(4, 9, t).rounded())
        let maxCount = Int(lerp(8, 18, t).rounded())
        return DifficultySnapshot(
            level: t,
            waveSpacing: lerp(30, 13, t),
            obstaclesPerWave: minCount...max(minCount, maxCount),
            safeGapRadius: lerp(2.2, 1.1, t),
            largeAsteroidChance: lerp(0.2, 0.4, t),
            driftChance: lerp(0.05, 0.55, t),
            maxDriftSpeed: lerp(0.5, 3.5, t),
            wreckChance: lerp(0.05, 0.15, t),
            debrisWallChance: t < 0.1 ? 0 : lerp(0.08, 0.25, t),
            ringChance: lerp(0.06, 0.1, t),
            creditTrailChance: lerp(0.5, 0.22, t)
        )
    }
}
