import Foundation
import simd

/// Feintuning der Escape-Bewegung. Alle Werte in Metern bzw. Sekunden.
public struct MovementTuning: Sendable, Equatable {
    // Vorwärtsbewegung (Z)
    public var baseForwardSpeed: Float = 24
    public var maxForwardSpeed: Float = 92
    /// Nach dieser Distanz ist die Hälfte des Weges zur Maximalgeschwindigkeit erreicht.
    public var speedRampHalfDistance: Double = 1_800
    /// Zusätzlicher linearer Anstieg pro km, damit es nach dem Plateau weiter schneller wird.
    public var lateSpeedGainPerKm: Float = 1.2
    /// Wie schnell sich die Vorwärtsgeschwindigkeit an Boosts anpasst (1/s).
    public var forwardSmoothing: Float = 2.5

    // 2D-Ebene (X/Y)
    /// Halbe Breite/Höhe der Flugebene. Hochformat ⇒ etwas höher als breit.
    public var planeHalfExtents = SIMD2<Float>(4.0, 5.0)
    public var lateralMaxSpeed: Float = 11
    /// Reaktionsfreude der Steuerung (1/s). Höher = direkter, niedriger = „schwebender“.
    public var responsiveness: Float = 12
    /// Verstärkung im Ziel-Modus (Drag): Wunschgeschwindigkeit = Abstand × Gain.
    public var targetGain: Float = 11

    // Optik
    public var maxBank: Float = 0.65
    public var maxPitch: Float = 0.35

    public init() {}
}

/// Eingabe für einen Frame – unabhängig davon, ob sie von Joystick, Drag oder KI kommt.
public enum SteeringInput: Sendable, Equatable {
    case none
    /// Virtueller Joystick: Richtung, Länge 0…1 = Anteil der Maximalgeschwindigkeit.
    case direction(SIMD2<Float>)
    /// Drag/Swipe: absoluter Zielpunkt in Ebenen-Koordinaten.
    case target(SIMD2<Float>)
}

public struct PlayerState: Sendable, Equatable {
    public var position: SIMD2<Float> = .zero
    public var velocity: SIMD2<Float> = .zero
    public var forwardSpeed: Float = 0
    public var distance: Double = 0
    /// Rollwinkel (rad) für die Darstellung – aus der seitlichen Geschwindigkeit abgeleitet.
    public var bank: Float = 0
    /// Nickwinkel (rad) für die Darstellung.
    public var pitch: Float = 0

    /// Der Spieler sitzt immer auf z = 0; die Welt strömt ihm entgegen
    /// (vermeidet Float-Präzisionsprobleme bei sehr langen Runs).
    public var position3D: SIMD3<Float> { SIMD3(position.x, position.y, 0) }
}

/// 2D-Plane-Movement-Controller des Escape-Modus.
///
/// * X/Y: frei steuerbar innerhalb von `planeHalfExtents`, mit framerate-unabhängiger
///   exponentieller Beschleunigung (fühlt sich auf 60 Hz und 120 Hz gleich an).
/// * Z: automatische Vorwärtsbewegung, die mit der Distanz stetig schneller wird.
///
/// Die Klasse ist reine Logik (kein SceneKit), damit sie testbar und renderer-unabhängig bleibt.
public final class PlaneMovementController {
    public let tuning: MovementTuning
    public let loadout: RunLoadout
    public private(set) var state = PlayerState()

    /// Externer Multiplikator, z. B. durch das Boost-Power-up.
    public var speedMultiplier: Float = 1

    public init(tuning: MovementTuning = .init(), loadout: RunLoadout = .init()) {
        self.tuning = tuning
        self.loadout = loadout
        state.forwardSpeed = baseForwardSpeed
    }

    public var baseForwardSpeed: Float {
        tuning.baseForwardSpeed * loadout.forwardSpeedMultiplier
    }

    public var lateralMaxSpeed: Float {
        tuning.lateralMaxSpeed * loadout.lateralSpeedMultiplier
    }

    /// Ziel-Vorwärtsgeschwindigkeit ohne Power-ups bei gegebener Distanz.
    public func targetForwardSpeed(atDistance distance: Double) -> Float {
        let base = baseForwardSpeed
        let cap = max(tuning.maxForwardSpeed * loadout.forwardSpeedMultiplier, base)
        let ramp = Float(1 - pow(0.5, max(distance, 0) / tuning.speedRampHalfDistance))
        let tail = Float(distance / 1_000) * tuning.lateSpeedGainPerKm
        return base + (cap - base) * ramp + tail
    }

    public func reset() {
        state = PlayerState()
        state.forwardSpeed = baseForwardSpeed
        speedMultiplier = 1
    }

    public func update(deltaTime: Float, input: SteeringInput) {
        // Schutz vor Frame-Spikes (App kommt aus dem Hintergrund, Debugger etc.)
        let dt = min(max(deltaTime, 0), 1.0 / 20.0)
        guard dt > 0 else { return }

        let maxLateral = lateralMaxSpeed
        let half = tuning.planeHalfExtents

        // 1) Wunschgeschwindigkeit aus der Eingabe
        var desired: SIMD2<Float>
        switch input {
        case .none:
            desired = .zero
        case .direction(let direction):
            let length = simd_length(direction)
            desired = (length > 1 ? direction / length : direction) * maxLateral
        case .target(let target):
            let clamped = simd_clamp(target, -half, half)
            desired = (clamped - state.position) * tuning.targetGain
            let length = simd_length(desired)
            if length > maxLateral { desired *= maxLateral / length }
        }

        // 2) Trägheit: exponentielle Annäherung (framerate-unabhängig)
        let k = smoothingFactor(
            rate: tuning.responsiveness * loadout.maneuverabilityMultiplier,
            deltaTime: dt
        )
        state.velocity += (desired - state.velocity) * k

        // 3) Integration + harte Grenzen der Ebene (Geschwindigkeit nach außen wird gekappt)
        state.position += state.velocity * dt
        for axis in 0..<2 {
            if state.position[axis] > half[axis] {
                state.position[axis] = half[axis]
                state.velocity[axis] = min(state.velocity[axis], 0)
            } else if state.position[axis] < -half[axis] {
                state.position[axis] = -half[axis]
                state.velocity[axis] = max(state.velocity[axis], 0)
            }
        }

        // 4) Vorwärtsbewegung mit progressiver Geschwindigkeitssteigerung
        let target = targetForwardSpeed(atDistance: state.distance) * speedMultiplier
        state.forwardSpeed += (target - state.forwardSpeed)
            * smoothingFactor(rate: tuning.forwardSmoothing, deltaTime: dt)
        state.distance += Double(state.forwardSpeed * dt)

        // 5) Optik: Rollen/Nicken proportional zur Seitengeschwindigkeit
        state.bank = -(state.velocity.x / maxLateral) * tuning.maxBank
        state.pitch = (state.velocity.y / maxLateral) * tuning.maxPitch
    }
}
