import SceneKit
import UIKit

/// Astronaut mit Jetpack aus Primitiven. Wird im Hub und im Escape-Modus genutzt.
/// Blickrichtung des Modells: -Z (vom Betrachter weg), Jetpack auf dem Rücken (+Z).
///
/// Hierarchie: `root` → `body` (Bank/Pitch, Hub-Höhe) → `pose` (Idle-Animation) → Teile.
/// Arme und Beine hängen an Gelenk-Knoten (Schulter/Ellbogen, Hüfte/Knie), deren
/// Drehpunkt im Gelenk liegt – so lassen sie sich direkt per `eulerAngles` animieren.
@MainActor
enum AstronautFactory {
    struct Rig {
        let root: SCNNode
        /// Wird für Rollen/Nicken im Escape-Modus gedreht.
        let body: SCNNode
        let thrusters: [SCNParticleSystem]
        let shield: SCNNode

        /// Unterknoten von `body`, trägt das ganze Modell. Für Idle-Animationen gedacht,
        /// damit `body`-Transformationen unberührt bleiben.
        let pose: SCNNode
        let torso: SCNNode
        /// Helm-Gruppe, Drehpunkt im Hals.
        let head: SCNNode
        let jetpack: SCNNode
        /// Schultergelenke (Drehpunkt in der Schulter).
        let leftArm: SCNNode
        let rightArm: SCNNode
        /// Ellbogengelenke (Kinder der Schultergelenke).
        let leftElbow: SCNNode
        let rightElbow: SCNNode
        /// Hüftgelenke (Drehpunkt in der Hüfte).
        let leftLeg: SCNNode
        let rightLeg: SCNNode
        /// Kniegelenke (Kinder der Hüftgelenke).
        let leftKnee: SCNNode
        let rightKnee: SCNNode
        /// Schwaches Spotlight der Helmlampen (nach vorn, -Z). Kann per `isHidden` abgeschaltet werden.
        let helmetLight: SCNNode

        /// Subtiles Atmen/Schweben für den Hub. Läuft nur auf Unterknoten (`pose`, `torso`, `head`,
        /// Armen), stört also weder `body.position` noch `body.eulerAngles`.
        func startIdleAnimation() {
            stopIdleAnimation()
            let period: TimeInterval = 3.2

            let bobUp = SCNAction.moveBy(x: 0, y: 0.018, z: 0, duration: period / 2)
            bobUp.timingMode = .easeInEaseOut
            pose.runAction(.repeatForever(.sequence([bobUp, bobUp.reversed()])), forKey: idleKey)

            let inhale = SCNAction.scale(to: 1.025, duration: period / 2)
            inhale.timingMode = .easeInEaseOut
            let exhale = SCNAction.scale(to: 1.0, duration: period / 2)
            exhale.timingMode = .easeInEaseOut
            torso.runAction(.repeatForever(.sequence([inhale, exhale])), forKey: idleKey)

            let nod = SCNAction.rotateBy(x: 0.04, y: 0, z: 0, duration: period / 2)
            nod.timingMode = .easeInEaseOut
            head.runAction(.repeatForever(.sequence([nod, nod.reversed()])), forKey: idleKey)

            for (arm, side) in [(leftArm, Float(-1)), (rightArm, Float(1))] {
                let sway = SCNAction.rotateBy(x: 0, y: 0, z: CGFloat(0.05 * side), duration: period / 2)
                sway.timingMode = .easeInEaseOut
                arm.runAction(.repeatForever(.sequence([sway, sway.reversed()])), forKey: idleKey)
            }
        }

        func stopIdleAnimation() {
            for node in [pose, torso, head, leftArm, rightArm] {
                node.removeAction(forKey: idleKey)
            }
        }

        private var idleKey: String { "astronaut.idle" }
    }

    // MARK: - Aufbau

    static func make() -> Rig {
        typealias P = AstronautParts
        let root = SCNNode()
        root.name = "astronaut"
        let body = SCNNode()
        body.name = "body"
        root.addChildNode(body)
        let pose = SCNNode()
        pose.name = "pose"
        body.addChildNode(pose)

        // MARK: Torso
        let torso = SCNNode()
        torso.name = "torso"
        pose.addChildNode(torso)

        // Oberkörper (hartes Schalenteil), leicht abgeflacht
        P.add(P.capsule(0.25, 0.6, P.suit), to: torso, at: SCNVector3(0, 0.13, 0), scale: SCNVector3(1.08, 1, 0.82))
        // Bauch (weicher Stoff) und Becken
        P.add(P.cylinder(0.2, 0.22, [P.fabric]), to: torso, at: SCNVector3(0, -0.19, 0), scale: SCNVector3(1, 1, 0.85))
        P.add(P.box(0.36, 0.17, 0.28, chamfer: 0.07, P.suit), to: torso, at: SCNVector3(0, -0.34, 0))
        // Brustplatte
        P.add(P.box(0.4, 0.27, 0.07, chamfer: 0.035, P.suit), to: torso,
              at: SCNVector3(0, 0.2, -0.175), euler: SCNVector3(-0.12, 0, 0))
        // Brust-Bedienpanel (Rückseite der Box zeigt nach -Z, also nach vorn)
        let panel = SCNBox(width: 0.2, height: 0.12, length: 0.04, chamferRadius: 0.008)
        panel.materials = [P.gunmetal, P.gunmetal, P.chestPanel, P.gunmetal, P.gunmetal, P.gunmetal]
        P.add(panel, to: torso, at: SCNVector3(0, 0.06, -0.225), euler: SCNVector3(-0.05, 0, 0))
        // Gürtel mit Schnalle
        P.add(P.torus(0.215, 0.035, P.gunmetal), to: torso, at: SCNVector3(0, -0.11, 0), scale: SCNVector3(1, 0.9, 0.86))
        P.add(P.box(0.09, 0.06, 0.03, chamfer: 0.01, P.chrome), to: torso, at: SCNVector3(0, -0.11, -0.2))
        // Halsdichtung / Helmring
        P.add(P.torus(0.155, 0.035, P.chrome), to: torso, at: SCNVector3(0, 0.44, 0))
        P.add(P.torus(0.175, 0.018, P.accent), to: torso, at: SCNVector3(0, 0.41, 0))

        // MARK: Helm
        let head = SCNNode()
        head.name = "head"
        head.position = SCNVector3(0, 0.45, 0)
        torso.addChildNode(head)
        let helmetCenter = SCNVector3(0, 0.16, 0)
        P.add(P.sphere(0.2, P.suit, segments: 28), to: head, at: helmetCenter)
        P.add(P.sphere(0.17, P.visor, segments: 32), to: head,
              at: SCNVector3(0, 0.15, -0.058), scale: SCNVector3(1.07, 0.84, 0.92), name: "visor")
        // Mittelkamm in Orange
        P.add(P.box(0.045, 0.035, 0.3, chamfer: 0.015, P.accent), to: head,
              at: SCNVector3(0, 0.35, 0.02), euler: SCNVector3(0.1, 0, 0))
        // Seitliche Module mit Helmlampen
        for side: Float in [-1, 1] {
            P.add(P.cylinder(0.065, 0.06, [P.gunmetal, P.chrome, P.chrome]), to: head,
                  at: SCNVector3(0.19 * side, 0.15, 0.02), euler: SCNVector3(0, 0, Float.pi / 2))
            P.add(P.box(0.055, 0.05, 0.1, chamfer: 0.012, P.gunmetal), to: head,
                  at: SCNVector3(0.175 * side, 0.235, -0.09), euler: SCNVector3(0, -0.25 * side, 0))
            P.add(P.box(0.038, 0.032, 0.01, chamfer: 0.004, P.lampGlow), to: head,
                  at: SCNVector3(0.188 * side, 0.235, -0.141), euler: SCNVector3(0, -0.25 * side, 0))
        }
        // Antenne am linken Modul mit Positionslicht
        P.add(P.cylinder(0.007, 0.26, [P.chrome]), to: head,
              at: SCNVector3(-0.23, 0.29, 0.06), euler: SCNVector3(0.35, 0, 0.18))
        let beacon = P.add(P.sphere(0.014, P.beacon, segments: 8), to: head, at: SCNVector3(-0.253, 0.412, 0.106))
        beacon.runAction(.repeatForever(.sequence([
            .fadeOpacity(to: 1, duration: 0.05), .wait(duration: 0.15),
            .fadeOpacity(to: 0.15, duration: 0.2), .wait(duration: 1.4),
        ])))

        let lamp = SCNLight()
        lamp.type = .spot
        lamp.color = P.warmLight
        lamp.intensity = 180
        lamp.spotInnerAngle = 18
        lamp.spotOuterAngle = 50
        lamp.attenuationStartDistance = 1
        lamp.attenuationEndDistance = 9
        lamp.castsShadow = false
        let helmetLight = SCNNode()
        helmetLight.name = "helmetLight"
        helmetLight.light = lamp
        helmetLight.position = SCNVector3(0, 0.235, -0.15)
        helmetLight.eulerAngles.x = -0.12   // Spotlight zeigt entlang -Z, leicht nach unten
        head.addChildNode(helmetLight)

        // MARK: Arme
        func makeArm(side: Float) -> (shoulder: SCNNode, elbow: SCNNode) {
            P.add(P.sphere(0.105, P.suit), to: torso,
                  at: SCNVector3(0.27 * side, 0.32, 0), scale: SCNVector3(1.05, 0.85, 1))
            let shoulder = SCNNode()
            shoulder.name = side < 0 ? "leftArm" : "rightArm"
            shoulder.position = SCNVector3(0.3 * side, 0.29, 0)
            shoulder.eulerAngles = SCNVector3(0.08, 0, 0.28 * side)
            torso.addChildNode(shoulder)
            P.add(P.capsule(0.074, 0.34, P.suit), to: shoulder, at: SCNVector3(0, -0.15, 0))
            P.add(P.cylinder(0.077, 0.045, [P.accent]), to: shoulder, at: SCNVector3(0, -0.07, 0))

            let elbow = SCNNode()
            elbow.name = side < 0 ? "leftElbow" : "rightElbow"
            elbow.position = SCNVector3(0, -0.3, 0)
            elbow.eulerAngles.x = 0.45
            shoulder.addChildNode(elbow)
            P.add(P.sphere(0.068, P.fabric, segments: 12), to: elbow)
            P.add(P.capsule(0.066, 0.28, P.suit), to: elbow, at: SCNVector3(0, -0.13, 0))
            P.add(P.cylinder(0.074, 0.055, [P.accent]), to: elbow, at: SCNVector3(0, -0.255, 0))
            P.add(P.sphere(0.058, P.gloves, segments: 12), to: elbow,
                  at: SCNVector3(0, -0.325, -0.008), scale: SCNVector3(0.82, 1.15, 1))
            return (shoulder, elbow)
        }
        let (leftArm, leftElbow) = makeArm(side: -1)
        let (rightArm, rightElbow) = makeArm(side: 1)
        // Missions-Aufnäher auf der linken Schulter
        let patchPlane = SCNPlane(width: 0.1, height: 0.1)
        patchPlane.materials = [P.patch]
        P.add(patchPlane, to: torso, at: SCNVector3(-0.37, 0.3, 0), euler: SCNVector3(0, -Float.pi / 2, 0.45))

        // MARK: Beine
        func makeLeg(side: Float) -> (hip: SCNNode, knee: SCNNode) {
            let hip = SCNNode()
            hip.name = side < 0 ? "leftLeg" : "rightLeg"
            hip.position = SCNVector3(0.115 * side, -0.34, 0)
            hip.eulerAngles = SCNVector3(0.12, 0, 0.03 * side)
            torso.addChildNode(hip)
            P.add(P.capsule(0.095, 0.38, P.suit), to: hip, at: SCNVector3(0, -0.15, 0))

            let knee = SCNNode()
            knee.name = side < 0 ? "leftKnee" : "rightKnee"
            knee.position = SCNVector3(0, -0.32, 0)
            knee.eulerAngles.x = -0.28
            hip.addChildNode(knee)
            P.add(P.sphere(0.082, P.fabric, segments: 12), to: knee)
            P.add(P.box(0.13, 0.12, 0.05, chamfer: 0.022, P.accent), to: knee,
                  at: SCNVector3(0, 0.01, -0.075), euler: SCNVector3(-0.15, 0, 0))
            P.add(P.capsule(0.082, 0.3, P.suit), to: knee, at: SCNVector3(0, -0.13, 0))
            // Stiefel mit Sohle
            P.add(P.box(0.15, 0.13, 0.25, chamfer: 0.05, P.suit), to: knee, at: SCNVector3(0, -0.27, -0.035))
            P.add(P.box(0.16, 0.04, 0.27, chamfer: 0.015, P.gunmetal), to: knee, at: SCNVector3(0, -0.335, -0.035))
            return (hip, knee)
        }
        let (leftLeg, leftKnee) = makeLeg(side: -1)
        let (rightLeg, rightKnee) = makeLeg(side: 1)

        // MARK: Jetpack
        let jetpack = SCNNode()
        jetpack.name = "jetpack"
        jetpack.position = SCNVector3(0, 0.1, 0.27)
        torso.addChildNode(jetpack)

        let housing = SCNBox(width: 0.4, height: 0.5, length: 0.2, chamferRadius: 0.045)
        housing.chamferSegmentCount = 3
        housing.materials = [P.packPanel, P.gunmetal, P.gunmetal, P.gunmetal, P.suit, P.gunmetal]
        P.add(housing, to: jetpack)
        // Tanks seitlich
        for side: Float in [-1, 1] {
            P.add(P.cylinder(0.068, 0.46, [P.tank, P.chrome, P.chrome]), to: jetpack,
                  at: SCNVector3(0.235 * side, 0.0, 0.0))
        }
        // Düsenblock
        P.add(P.box(0.36, 0.1, 0.17, chamfer: 0.03, P.gunmetal), to: jetpack, at: SCNVector3(0, -0.28, 0))

        var thrusters: [SCNParticleSystem] = []
        for side: Float in [-1, 1] {
            let nozzle = SCNNode()
            nozzle.position = SCNVector3(0.12 * side, -0.38, 0.02)
            jetpack.addChildNode(nozzle)
            let cone = SCNCone(topRadius: 0.045, bottomRadius: 0.072, height: 0.12)
            cone.radialSegmentCount = 18
            cone.materials = [P.chrome]
            P.add(cone, to: nozzle)
            P.add(P.torus(0.064, 0.011, P.nozzleGlow), to: nozzle, at: SCNVector3(0, -0.058, 0))
            P.add(P.cylinder(0.058, 0.004, [P.nozzleGlow]), to: nozzle, at: SCNVector3(0, -0.055, 0))

            let flame = thrusterFlame()
            let emitter = SCNNode()
            emitter.position = SCNVector3(0, -0.07, 0)
            emitter.addParticleSystem(flame)
            nozzle.addChildNode(emitter)
            thrusters.append(flame)
        }
        // Status-Leuchte oben am Rucksack
        P.add(P.box(0.05, 0.02, 0.05, chamfer: 0.008, P.beacon), to: jetpack, at: SCNVector3(0.13, 0.255, 0.04))

        // Versorgungsschläuche vom Rucksack zum Helmring (eine Geometrie)
        let hoses = P.ribbedHoses([
            (SIMD3(-0.12, 0.33, 0.24), SIMD3(-0.15, 0.52, 0.27), SIMD3(-0.16, 0.5, 0.12), SIMD3(-0.11, 0.43, 0.1)),
            (SIMD3(0.12, 0.33, 0.24), SIMD3(0.15, 0.52, 0.27), SIMD3(0.16, 0.5, 0.12), SIMD3(0.11, 0.43, 0.1)),
        ], radius: 0.022)
        P.add(hoses, to: torso)

        // MARK: Schild-Blase (Fresnel-Effekt über Shader-Modifier)
        let shieldSphere = SCNSphere(radius: 0.95)
        shieldSphere.segmentCount = 24
        let shieldMaterial = SCNMaterial()
        shieldMaterial.lightingModel = .constant
        shieldMaterial.diffuse.contents = UIColor(red: 0.35, green: 0.85, blue: 1, alpha: 1)
        shieldMaterial.blendMode = .add
        shieldMaterial.writesToDepthBuffer = false
        shieldMaterial.shaderModifiers = [
            .fragment: """
            float rim = 1.0 - abs(dot(normalize(_surface.normal), normalize(_surface.view)));
            _output.color.rgb *= pow(rim, 2.2) * 1.4;
            """,
        ]
        shieldSphere.materials = [shieldMaterial]
        let shield = SCNNode(geometry: shieldSphere)
        shield.isHidden = true
        shield.position.y = 0.05
        root.addChildNode(shield)

        return Rig(
            root: root, body: body, thrusters: thrusters, shield: shield,
            pose: pose, torso: torso, head: head, jetpack: jetpack,
            leftArm: leftArm, rightArm: rightArm, leftElbow: leftElbow, rightElbow: rightElbow,
            leftLeg: leftLeg, rightLeg: rightLeg, leftKnee: leftKnee, rightKnee: rightKnee,
            helmetLight: helmetLight
        )
    }

    static func thrusterFlame() -> SCNParticleSystem {
        let system = SCNParticleSystem()
        system.particleImage = SpaceBackdrop.glowDot
        system.birthRate = 140
        system.particleLifeSpan = 0.18
        system.particleLifeSpanVariation = 0.05
        system.particleSize = 0.12
        system.particleSizeVariation = 0.04
        system.particleVelocity = 3.0
        system.emittingDirection = SCNVector3(0, -0.3, 1)
        system.spreadingAngle = 8
        system.particleColor = UIColor(red: 1.0, green: 0.6, blue: 0.25, alpha: 1)
        system.blendMode = .additive
        system.isAffectedByGravity = false
        system.isLightingEnabled = false
        let fade = SCNParticlePropertyController(animation: {
            let animation = CAKeyframeAnimation()
            animation.values = [1.0, 0.0]
            return animation
        }())
        system.propertyControllers = [.opacity: fade]
        return system
    }
}
