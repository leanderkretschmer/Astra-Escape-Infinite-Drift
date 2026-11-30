import SceneKit
import simd

/// Prozedurale Animation des Astronauten über die Gelenkknoten des `AstronautFactory.Rig`.
///
/// * **Boden (Hub):** Stehen ↔ Gehen ↔ Joggen, stufenlos überblendet. Die Schrittphase hängt an der
///   *tatsächlich* zurückgelegten Strecke – die Füße rutschen nicht, und wer gegen eine Wand läuft,
///   tritt nicht auf der Stelle.
/// * **Flug (Escape):** Beine baumeln, Arme balancieren gegen die Lenkbewegung.
///
/// Alle Gelenkwinkel werden jedes Frame absolut gesetzt (Grundpose + Animation), daher dürfen auf
/// diesen Knoten keine SCNActions laufen (`stopIdleAnimation()` wird im Init aufgerufen).
@MainActor
final class AstronautAnimator {
    enum Mode {
        case ground
        case flight
    }

    private let rig: AstronautFactory.Rig
    private let mode: Mode
    /// Grundpose aus der Factory (Flugpose) – Basis für den Flugmodus.
    private let flightBase: [SCNNode: SIMD3<Float>]
    private let basePoseY: Float

    private var phase: Float = 0
    private var time: Float = 0
    /// Geglättete Anteile 0…1.
    private var walkWeight: Float = 0
    private var runWeight: Float = 0

    /// Strecke pro vollem Schrittzyklus (zwei Schritte) in Metern.
    private let strideLength: Float = 1.7
    /// Geschwindigkeit, ab der vollständig gejoggt wird (m/s).
    private let runSpeed: Float = 3.0

    init(rig: AstronautFactory.Rig, mode: Mode) {
        self.rig = rig
        self.mode = mode
        rig.stopIdleAnimation()
        var base: [SCNNode: SIMD3<Float>] = [:]
        for node in [rig.leftArm, rig.rightArm, rig.leftElbow, rig.rightElbow,
                     rig.leftLeg, rig.rightLeg, rig.leftKnee, rig.rightKnee, rig.head, rig.torso] {
            base[node] = node.simdEulerAngles
        }
        flightBase = base
        basePoseY = rig.pose.simdPosition.y
        rig.torso.simdScale = SIMD3(repeating: 1)
        update(deltaTime: 0, speed: 0)
    }

    // MARK: - Boden

    /// - Parameters:
    ///   - speed: tatsächliche horizontale Geschwindigkeit in m/s (nach Kollision).
    func update(deltaTime dt: Float, speed: Float) {
        guard mode == .ground else { return }
        time += dt
        let targetWalk = simd_smoothstep(0.15, 0.9, speed)
        let targetRun = simd_smoothstep(2.0, runSpeed, speed)
        let k = dt == 0 ? 1 : 1 - exp(-10 * dt)
        walkWeight += (targetWalk - walkWeight) * k
        runWeight += (targetRun - runWeight) * k
        phase = (phase + speed * dt / strideLength * 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi)

        let w = walkWeight
        let r = runWeight
        let breathe = sin(time * 2.0)

        // Beine: linkes Bein mit Phase φ, rechtes mit φ + π
        let hipSwing = w * (0.42 + 0.2 * r)
        for (hip, knee, offset) in [(rig.leftLeg, rig.leftKnee, Float(0)), (rig.rightLeg, rig.rightKnee, Float.pi)] {
            let p = phase + offset
            let side: Float = hip === rig.leftLeg ? -1 : 1
            hip.simdEulerAngles = SIMD3(hipSwing * sin(p), 0, 0.03 * side)
            // Knie beugt in der Schwungphase (Bein bewegt sich nach vorn), Standbein fast gestreckt
            let swing = max(0, cos(p))
            knee.simdEulerAngles = SIMD3(-(0.05 + w * (0.12 + (0.75 + 0.55 * r) * swing * swing)), 0, 0)
        }

        // Arme gegengleich zu den Beinen, beim Joggen stärker angewinkelt
        let armSwing = w * (0.38 + 0.25 * r)
        for (shoulder, elbow, offset) in [(rig.leftArm, rig.leftElbow, Float.pi), (rig.rightArm, rig.rightElbow, Float(0))] {
            let p = phase + offset
            let side: Float = shoulder === rig.leftArm ? -1 : 1
            let idleSway = (1 - w) * 0.03 * breathe
            shoulder.simdEulerAngles = SIMD3(armSwing * sin(p), 0, side * (0.12 + idleSway + 0.06 * r))
            let forward = max(0, sin(p))
            elbow.simdEulerAngles = SIMD3(0.18 + w * (0.15 + 0.25 * forward) + r * 0.75, 0, 0)
        }

        // Rumpf: leichtes Vorlehnen, zwei Auf-Ab-Bewegungen pro Zyklus, Atmen im Stand
        rig.torso.simdEulerAngles = SIMD3(-(0.04 * w + 0.1 * r), 0.06 * w * sin(phase), 0)
        rig.head.simdEulerAngles = SIMD3(0.03 * w + 0.06 * r + (1 - w) * 0.025 * sin(time * 0.9), 0, 0)
        let stepBob = w * (0.025 + 0.03 * r) * (abs(cos(phase)) - 0.6)
        let idleBob = (1 - w) * 0.008 * breathe
        rig.pose.simdPosition.y = basePoseY + stepBob + idleBob
    }

    // MARK: - Flug

    /// - Parameters:
    ///   - lateral: Seitengeschwindigkeit relativ zur Maximalgeschwindigkeit (−1…1, X/Y).
    ///   - boost: Boost aktiv (gestreckte, windschnittige Pose).
    func updateFlight(deltaTime dt: Float, lateral: SIMD2<Float>, boost: Bool) {
        guard mode == .flight else { return }
        time += dt
        let k = dt == 0 ? 1 : 1 - exp(-6 * dt)
        runWeight += ((boost ? 1 : 0) - runWeight) * k
        let streamline = runWeight
        let base = flightBase

        // Beine baumeln leicht gegenläufig, bei Boost gestreckt nach hinten
        for (hip, knee, offset) in [(rig.leftLeg, rig.leftKnee, Float(0)), (rig.rightLeg, rig.rightKnee, Float.pi)] {
            let kick = sin(time * 3.1 + offset) * 0.12 * (1 - streamline)
            hip.simdEulerAngles = (base[hip] ?? .zero) + SIMD3(kick - 0.15 * streamline - lateral.y * 0.15, 0, lateral.x * 0.12)
            knee.simdEulerAngles = (base[knee] ?? .zero) + SIMD3(-max(0, kick) * 0.8 + 0.2 * streamline, 0, 0)
        }
        // Arme balancieren: beim Lenken nach rechts geht der linke Arm nach außen und umgekehrt
        for (shoulder, elbow) in [(rig.leftArm, rig.leftElbow), (rig.rightArm, rig.rightElbow)] {
            let side: Float = shoulder === rig.leftArm ? -1 : 1
            let balance = -lateral.x * side * 0.35
            let sway = sin(time * 1.7 + side) * 0.04
            shoulder.simdEulerAngles = (base[shoulder] ?? .zero)
                + SIMD3(lateral.y * 0.25 - 0.3 * streamline, 0, side * (balance + sway) - side * 0.18 * streamline)
            elbow.simdEulerAngles = (base[elbow] ?? .zero) + SIMD3(-0.25 * streamline, 0, 0)
        }
        // Kopf in den Nacken, damit der Blick beim Kopfüber-Flug nach vorn geht
        rig.head.simdEulerAngles = (base[rig.head] ?? .zero) + SIMD3(0.75 - lateral.y * 0.12, -lateral.x * 0.2, 0)
        rig.pose.simdPosition.y = basePoseY + sin(time * 1.4) * 0.03
    }
}
