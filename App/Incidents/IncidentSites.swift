import AstraCore
import SceneKit
import UIKit
import simd

/// Lage eines Notfall-Ortes in der Station (Hub) bzw. an der Außenhülle (Spacewalk).
struct IncidentLocation {
    /// Standpunkt auf dem Boden (Hinlaufen/Reparieren).
    let stand: SIMD3<Float>
    /// Defekte Stelle (Monitor, Paneel), zu der die Figur blickt; dort sitzt der Effekt.
    let focus: SIMD3<Float>
    /// Normale der Wand/des Geräts an `focus` (zeigt in den Raum).
    let normal: SIMD3<Float>
}

@MainActor
extension IncidentSite {
    /// Ort in der Station. Hüllenbrüche werden an der EVA-Schleuse „bearbeitet“.
    var hubLocation: IncidentLocation {
        switch self {
        case .commandMonitor:
            IncidentLocation(stand: [-1.6, 0, -5.1], focus: [-3.86, 1.75, -5.1], normal: [1, 0, 0])
        case .serverRack:
            IncidentLocation(stand: [2.45, 0, -8.7], focus: [3.17, 1.3, -8.7], normal: [-1, 0, 0])
        case .radioRack:
            IncidentLocation(stand: [-2.55, 0, 9.0], focus: [-3.27, 1.4, 9.0], normal: [1, 0, 0])
        case .cargoPanel:
            IncidentLocation(stand: [2.5, 0, -2.0], focus: [3.9, 1.2, -2.0], normal: [-1, 0, 0])
        case .crewPanel:
            IncidentLocation(stand: [2.5, 0, 6.0], focus: [3.9, 1.2, 6.0], normal: [-1, 0, 0])
        case .airlockPanel:
            IncidentLocation(stand: [2.0, 0, -10.35], focus: [2.35, 1.5, -11.52], normal: [0, 0, 1])
        case .hydroponicsPanel, .workshopTerminal, .hangarPanel, .reactorConsole, .observatoryTerminal:
            moduleLocation
        case .hullDorsal, .hullPortForward, .hullStarboardAft, .hullPortAft:
            IncidentLocation(stand: EVAAirlock.corridorPoint, focus: [-4.2, 1.4, EVAAirlock.doorZ], normal: [1, 0, 0])
        }
    }

    private var moduleLocation: IncidentLocation {
        let room = ModuleRoom.room(requiredModule ?? .hydroponics)
        let focus = room.focusPoint
        let towards = simd_normalize(SIMD3(room.consolePoint.x - focus.x, 0, room.consolePoint.z - focus.z) + 0.0001)
        return IncidentLocation(stand: room.consolePoint, focus: focus, normal: towards)
    }

    /// Einschlagstelle an der Hülle: Punkt auf der Achteckfläche + Flächennormale.
    var hullPoint: (position: SIMD3<Float>, normal: SIMD3<Float>) {
        let (angle, z): (Float, Float) = switch self {
        case .hullDorsal: (0, 7)
        case .hullPortForward: (-.pi / 4, -7)
        case .hullStarboardAft: (.pi / 4, 9)
        case .hullPortAft: (-.pi / 2, -2)
        default: (0, 0)
        }
        let normal = SIMD3<Float>(sin(angle), cos(angle), 0)
        return (SIMD3(0, StationExteriorBuilder.hullCenterY, z) + normal * 4.27, normal)
    }
}

extension IncidentKind {
    var symbol: String {
        switch self {
        case .systemFault: "exclamationmark.triangle.fill"
        case .wiring: "bolt.horizontal.fill"
        case .component: "cpu.fill"
        case .hullBreach: "burst.fill"
        }
    }

    /// Text auf dem Reparieren-Knopf im Hub.
    var prompt: String {
        switch self {
        case .systemFault: "Systemfehler beheben"
        case .wiring: "Paneel öffnen"
        case .component: "Bauteil tauschen"
        case .hullBreach: "Notfall-Spacewalk"
        }
    }
}

/// Auffällige 3D-Effekte an einem Notfall-Ort im Hub: pulsierendes Warnlicht, Funken
/// (Kabel/Bauteil), flackerndes Fehlerbild (Systemfehler), offenes Paneel.
@MainActor
enum IncidentEffects {
    static func make(for incident: StationIncident) -> SCNNode {
        let root = SCNNode()
        let location = incident.site.hubLocation
        let red = UIColor(red: 1, green: 0.22, blue: 0.12, alpha: 1)

        // Pulsierendes Warnlicht (kleine Reichweite – mobil günstig)
        let light = SCNLight()
        light.type = .omni
        light.color = red
        light.intensity = 60
        light.attenuationStartDistance = 0.2
        light.attenuationEndDistance = 2.6
        let pulse = CABasicAnimation(keyPath: "intensity")
        pulse.fromValue = 60
        pulse.toValue = 420
        pulse.duration = 0.5
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        light.addAnimation(SCNAnimation(caAnimation: pulse), forKey: "pulse")
        let lightNode = SCNNode()
        lightNode.light = light
        lightNode.simdPosition = location.focus + location.normal * 0.6 + SIMD3(0, 0.5, 0)
        root.addChildNode(lightNode)

        switch incident.kind {
        case .systemFault:
            // Flackerndes Fehlerbild über dem Monitor
            let plane = SCNPlane(width: 0.85, height: 0.5)
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = glitchImage
            material.emission.contents = glitchImage
            material.isDoubleSided = true
            plane.materials = [material]
            let screen = SCNNode(geometry: plane)
            screen.simdPosition = location.focus + location.normal * 0.03
            screen.simdOrientation = simd_quatf(from: SIMD3(0, 0, 1), to: location.normal)
            screen.runAction(.repeatForever(.sequence([
                .fadeOpacity(to: 0.15, duration: 0.05), .fadeOpacity(to: 1, duration: 0.05), .wait(duration: 0.25),
                .fadeOpacity(to: 0.4, duration: 0.04), .fadeOpacity(to: 1, duration: 0.04), .wait(duration: 0.6),
            ])))
            root.addChildNode(screen)
        case .wiring, .component:
            // Offenes Wandpaneel mit Funkenflug
            let cover = SCNNode(geometry: SCNBox(width: 0.6, height: 0.7, length: 0.03, chamferRadius: 0.01))
            let coverMat = SCNMaterial()
            coverMat.lightingModel = .physicallyBased
            coverMat.diffuse.contents = UIColor(white: 0.12, alpha: 1)
            coverMat.metalness.contents = 0.6
            cover.geometry?.materials = [coverMat]
            cover.simdPosition = location.focus + location.normal * 0.04
            cover.simdOrientation = simd_quatf(from: SIMD3(0, 0, 1), to: location.normal)
            root.addChildNode(cover)
            if incident.kind == .wiring {
                for (i, color) in [UIColor.red, .yellow, .cyan].enumerated() {
                    let wire = SCNNode(geometry: SCNCylinder(radius: 0.018, height: 0.55))
                    let mat = SCNMaterial()
                    mat.lightingModel = .constant
                    mat.diffuse.contents = color
                    wire.geometry?.materials = [mat]
                    let side = simd_normalize(simd_cross(location.normal, SIMD3(0, 1, 0)) + 0.0001)
                    wire.simdPosition = location.focus + location.normal * 0.14 + side * (Float(i) - 1) * 0.12 - SIMD3(0, 0.35, 0)
                    wire.simdEulerAngles = [0.3 * Float(i - 1), 0, 0.25]
                    root.addChildNode(wire)
                }
            }
            let sparks = SpaceBackdrop.burst(color: UIColor(red: 1, green: 0.75, blue: 0.3, alpha: 1), count: 50, speed: 2.4)
            sparks.loops = true
            sparks.emissionDuration = 0.08
            sparks.idleDuration = incident.kind == .wiring ? 0.5 : 1.1
            sparks.idleDurationVariation = 0.5
            sparks.isAffectedByGravity = true
            sparks.acceleration = SCNVector3(0, -6, 0)
            sparks.spreadingAngle = 50
            sparks.emittingDirection = SCNVector3(location.normal)
            sparks.particleSize = 0.035
            let sparkNode = SCNNode()
            sparkNode.simdPosition = location.focus + location.normal * 0.1
            sparkNode.addParticleSystem(sparks)
            root.addChildNode(sparkNode)
        case .hullBreach:
            // Rotes Drehlicht an der EVA-Schleuse
            let beacon = SCNNode(geometry: SCNCylinder(radius: 0.1, height: 0.1))
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = red
            mat.emission.contents = red
            beacon.geometry?.materials = [mat]
            beacon.simdPosition = [-3.85, EVAAirlock.doorHeight + 0.35, EVAAirlock.doorZ]
            beacon.runAction(.repeatForever(.sequence([.fadeOpacity(to: 0.2, duration: 0.3), .fadeOpacity(to: 1, duration: 0.3)])))
            root.addChildNode(beacon)
        }
        return root
    }

    /// Rotes „Bluescreen“-Fehlerbild.
    static let glitchImage: UIImage = {
        let size = CGSize(width: 256, height: 150)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        var rng = SplitMix64(seed: 77)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor(red: 0.35, green: 0.02, blue: 0.02, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            for row in 0..<12 {
                let width = CGFloat.random(in: 40...200, using: &rng)
                UIColor(red: 1, green: CGFloat.random(in: 0.2...0.6, using: &rng), blue: 0.2, alpha: 0.85).setFill()
                cg.fill(CGRect(x: 14, y: 12 + CGFloat(row) * 10.5, width: width, height: 4))
            }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 26, weight: .heavy),
                .foregroundColor: UIColor.white,
            ]
            ("ERROR 0x7F" as NSString).draw(at: CGPoint(x: 40, y: 56), withAttributes: attributes)
        }
    }()
}
