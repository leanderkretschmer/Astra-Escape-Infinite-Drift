import Foundation
import simd

/// Schneller, deterministischer Zufallsgenerator (SplitMix64).
/// Gleicher Seed ⇒ gleiches Asteroidenfeld – nützlich für Tests,
/// Replays und z. B. eine „Daily Escape“-Challenge mit festem Seed.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension RandomNumberGenerator {
    /// `true` mit Wahrscheinlichkeit `probability` (0…1).
    mutating func chance(_ probability: Float) -> Bool {
        Float.random(in: 0..<1, using: &self) < probability
    }

    /// Gleichverteilter Einheitsvektor in der XY-Ebene.
    mutating func unitVector2() -> SIMD2<Float> {
        let angle = Float.random(in: 0..<(2 * .pi), using: &self)
        return SIMD2(cos(angle), sin(angle))
    }
}

@inline(__always)
func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float {
    a + (b - a) * t
}

/// Framerate-unabhängiger Glättungsfaktor für `value += (target - value) * k`.
@inline(__always)
func smoothingFactor(rate: Float, deltaTime: Float) -> Float {
    1 - exp(-rate * deltaTime)
}
