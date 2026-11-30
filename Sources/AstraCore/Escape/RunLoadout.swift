import Foundation

/// Alle Werte, die Upgrades in einen Escape-Run einbringen.
/// Wird vom `UpgradeManager` berechnet und beim Start eines Runs eingefroren.
public struct RunLoadout: Sendable, Equatable {
    // Anzug / Jetpack
    public var forwardSpeedMultiplier: Float = 1
    public var lateralSpeedMultiplier: Float = 1
    public var maneuverabilityMultiplier: Float = 1
    public var powerUpDurationMultiplier: Float = 1
    /// 0 = kein Magnet.
    public var magnetRadius: Float = 0
    public var startsWithShield = false

    // Station
    public var powerUpChanceMultiplier: Float = 1
    public var scrapChanceMultiplier: Float = 1
    /// Katapult-Start aus der Luftschleuse: Meter mit Boost zu Beginn.
    public var launchBoostDistance: Float = 0

    public init() {}
}
