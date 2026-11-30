import SceneKit
import UIKit

/// Astronaut mit Jetpack aus Primitiven. Wird im Hub und im Escape-Modus genutzt.
/// Blickrichtung des Modells: -Z (vom Betrachter weg).
@MainActor
enum AstronautFactory {
    struct Rig {
        let root: SCNNode
        /// Wird für Rollen/Nicken im Escape-Modus gedreht.
        let body: SCNNode
        let thrusters: [SCNParticleSystem]
        let shield: SCNNode
    }

    static func make() -> Rig {
        let root = SCNNode()
        root.name = "astronaut"
        let body = SCNNode()
        root.addChildNode(body)

        let suit = MeshLibrary.hullMaterial(UIColor(white: 0.92, alpha: 1), metal: 0.05)
        suit.roughness.contents = 0.7
        let accent = MeshLibrary.hullMaterial(UIColor(red: 1.0, green: 0.48, blue: 0.15, alpha: 1), metal: 0.1)
        let dark = MeshLibrary.hullMaterial(UIColor(white: 0.2, alpha: 1), metal: 0.6)

        let torso = SCNCapsule(capRadius: 0.24, height: 0.75)
        torso.materials = [suit]
        let torsoNode = SCNNode(geometry: torso)
        body.addChildNode(torsoNode)

        let helmet = SCNSphere(radius: 0.21)
        helmet.materials = [suit]
        let helmetNode = SCNNode(geometry: helmet)
        helmetNode.position.y = 0.5
        body.addChildNode(helmetNode)

        let visorMaterial = SCNMaterial()
        visorMaterial.lightingModel = .physicallyBased
        visorMaterial.diffuse.contents = UIColor(red: 0.05, green: 0.08, blue: 0.12, alpha: 1)
        visorMaterial.metalness.contents = 1
        visorMaterial.roughness.contents = 0.05
        visorMaterial.emission.contents = UIColor(red: 0.1, green: 0.35, blue: 0.5, alpha: 1)
        let visor = SCNSphere(radius: 0.15)
        visor.materials = [visorMaterial]
        let visorNode = SCNNode(geometry: visor)
        visorNode.position = SCNVector3(0, 0.5, -0.1)
        visorNode.scale = SCNVector3(1.1, 0.75, 0.8)
        body.addChildNode(visorNode)

        // Jetpack auf dem Rücken (+Z, Richtung Kamera)
        let pack = SCNBox(width: 0.44, height: 0.52, length: 0.22, chamferRadius: 0.05)
        pack.materials = [dark]
        let packNode = SCNNode(geometry: pack)
        packNode.position = SCNVector3(0, 0.1, 0.25)
        body.addChildNode(packNode)

        var thrusters: [SCNParticleSystem] = []
        for side: Float in [-1, 1] {
            let nozzle = SCNCylinder(radius: 0.07, height: 0.16)
            nozzle.materials = [accent]
            let nozzleNode = SCNNode(geometry: nozzle)
            nozzleNode.position = SCNVector3(0.13 * side, -0.22, 0.3)
            body.addChildNode(nozzleNode)

            let flame = thrusterFlame()
            let emitter = SCNNode()
            emitter.position = SCNVector3(0, -0.08, 0)
            emitter.addParticleSystem(flame)
            nozzleNode.addChildNode(emitter)
            thrusters.append(flame)
        }

        // Arme und Beine leicht angewinkelt (Flugpose)
        for side: Float in [-1, 1] {
            let arm = SCNCapsule(capRadius: 0.075, height: 0.55)
            arm.materials = [suit]
            let armNode = SCNNode(geometry: arm)
            armNode.position = SCNVector3(0.32 * side, 0.08, 0)
            armNode.eulerAngles.z = 0.35 * side
            body.addChildNode(armNode)

            let leg = SCNCapsule(capRadius: 0.09, height: 0.6)
            leg.materials = [suit]
            let legNode = SCNNode(geometry: leg)
            legNode.position = SCNVector3(0.12 * side, -0.6, 0.08)
            legNode.eulerAngles.x = 0.25
            body.addChildNode(legNode)
        }

        let stripe = SCNBox(width: 0.5, height: 0.06, length: 0.5, chamferRadius: 0.02)
        stripe.materials = [accent]
        let stripeNode = SCNNode(geometry: stripe)
        stripeNode.position.y = 0.2
        body.addChildNode(stripeNode)

        // Schild-Blase (Fresnel-Effekt über Shader-Modifier)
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

        return Rig(root: root, body: body, thrusters: thrusters, shield: shield)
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
