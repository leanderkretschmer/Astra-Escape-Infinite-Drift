import Foundation

/// Laufende Power-up-Timer eines Runs.
public struct PowerUpState: Sendable, Equatable {
    public private(set) var remaining: [PowerUpKind: Float] = [:]

    public init() {}

    public func isActive(_ kind: PowerUpKind) -> Bool {
        (remaining[kind] ?? 0) > 0
    }

    /// Erneutes Einsammeln verlängert nicht additiv, sondern setzt auf die volle Dauer.
    public mutating func activate(_ kind: PowerUpKind, durationMultiplier: Float, duration: Float? = nil) {
        let value = (duration ?? kind.baseDuration) * durationMultiplier
        guard value > 0 else { return }
        remaining[kind] = max(remaining[kind] ?? 0, value)
    }

    public mutating func consume(_ kind: PowerUpKind) {
        remaining[kind] = nil
    }

    /// Zählt alle Timer herunter und liefert die gerade abgelaufenen Power-ups.
    public mutating func tick(_ deltaTime: Float) -> [PowerUpKind] {
        var expired: [PowerUpKind] = []
        for (kind, value) in remaining {
            let next = value - deltaTime
            if next <= 0 {
                remaining[kind] = nil
                expired.append(kind)
            } else {
                remaining[kind] = next
            }
        }
        return expired
    }
}
