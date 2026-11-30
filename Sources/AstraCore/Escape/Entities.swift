import Foundation
import simd

public enum ObstacleKind: String, Sendable, CaseIterable, Hashable {
    case asteroidSmall
    case asteroidLarge
    case debris
    case wreck

    /// Anzahl prozedural erzeugter Mesh-Varianten pro Typ (siehe App/Rendering/MeshLibrary).
    public var variantCount: Int {
        switch self {
        case .asteroidSmall, .asteroidLarge: 6
        case .debris: 4
        case .wreck: 2
        }
    }
}

public struct CollisionSphere: Sendable, Equatable {
    /// Offset relativ zur Obstacle-Position (bereits skaliert).
    public var offset: SIMD3<Float>
    public var radius: Float
}

public struct Obstacle: Identifiable, Sendable, Equatable {
    public let id: Int
    public let kind: ObstacleKind
    public let variant: Int
    public let scale: Float
    public var position: SIMD3<Float>
    /// Euler-Winkel (rad) – rein visuell.
    public var rotation: SIMD3<Float>
    public let spin: SIMD3<Float>
    /// Seitliche Drift in m/s (spätere Schwierigkeitsstufen).
    public let drift: SIMD2<Float>
    public let colliders: [CollisionSphere]
    public let boundingRadius: Float
    public var isDestroyed = false
}

public enum PowerUpKind: String, Sendable, CaseIterable, Hashable, Codable {
    case shield
    case multiplier
    case emp
    case boost

    /// Basisdauer in Sekunden (EMP wirkt sofort).
    public var baseDuration: Float {
        switch self {
        case .shield: 12
        case .multiplier: 10
        case .emp: 0
        case .boost: 4
        }
    }
}

public enum CollectibleKind: Sendable, Hashable {
    case credit
    case scrap
    case powerUp(PowerUpKind)
}

public struct Collectible: Identifiable, Sendable, Equatable {
    public let id: Int
    public let kind: CollectibleKind
    public var position: SIMD3<Float>
    public var isCollected = false
}
