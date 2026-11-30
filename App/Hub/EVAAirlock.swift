import AstraCore
import SceneKit
import UIKit
import simd

/// EVA-Schleuse: kleine Kammer hinter der linken Korridorwand im Crew-Bereich, mit Innentür
/// (zum Korridor) und Außentür (ins All). Innen- und Außenansicht nutzen dieselben Weltkoordinaten,
/// dadurch passen Hub-Sequenz und Spacewalk-Start nahtlos zusammen.
///
///     Korridor (x −4)  │ Innentür │  Kammer  │ Außentür │ (x −6,45)  All
///                      z 10,3 … 11,5   (Kammer z 9,7 … 12,1)
enum EVAAirlock {
    static let doorZ: Float = 10.9
    static let doorHalfWidth: Float = 0.6
    static let innerX: Float = -4.0
    static let outerX: Float = -6.45
    static let chamberZ: ClosedRange<Float> = 9.7...12.1
    static let height: Float = ModuleRoom.height
    static let doorHeight: Float = ModuleRoom.doorHeight

    static var gap: ClosedRange<Float> { (doorZ - doorHalfWidth)...(doorZ + doorHalfWidth) }
    /// Standpunkt im Korridor vor der Innentür (Konsole).
    static let corridorPoint = SIMD3<Float>(-2.75, 0, doorZ)
    /// Mitte der Kammer (Boden).
    static let chamberPoint = SIMD3<Float>(-5.25, 0, doorZ)
    /// Punkt im All direkt vor der Außentür (Körpermitte des Astronauten).
    static let exitPoint = SIMD3<Float>(-7.2, 1.25, doorZ)
    /// Blickrichtung (Heading) zur Außentür bzw. zurück in den Korridor.
    static let headingOut: Float = .pi / 2
    static let headingIn: Float = -.pi / 2

    /// Begehbare Bereiche für den Spieler-Mittelpunkt (Türöffnung + Kammer).
    static func walkable(radius r: Float) -> [NavRect] {
        [
            NavRect(x: (innerX - r - 0.3)...(-2.9), z: (gap.lowerBound + r)...(gap.upperBound - r)),
            NavRect(x: (outerX + 0.1 + r)...(innerX - r), z: (chamberZ.lowerBound + r)...(chamberZ.upperBound - r)),
        ]
    }
}

/// Bewegliche Teile der Schleuse (Türen, Warnlicht, Nebel), gesteuert von der Hub-Sequenz.
@MainActor
final class EVAAirlockRig {
    let root = SCNNode()
    private var innerDoors: [SCNNode] = []
    private var outerDoors: [SCNNode] = []
    private let beacon = SCNNode()
    private let beaconLight = SCNLight()
    private let chamberLight = SCNLight()
    private let statusMaterial = SCNMaterial()
    private let fog = SCNParticleSystem()
    private let vent = SCNParticleSystem()
    private let ventNode = SCNNode()

    private(set) var innerOpen: Float = 1
    private(set) var outerOpen: Float = 0

    init(builder: StationBuilder) {
        let z = EVAAirlock.doorZ
        let half = EVAAirlock.doorHalfWidth
        let h = EVAAirlock.doorHeight

        // Türhälften (gleiten seitlich in die Wand)
        func doorHalf(x: Float, material: SCNMaterial, stripe: SCNMaterial) -> SCNNode {
            let node = SCNNode(geometry: SCNBox(width: 0.07, height: CGFloat(h), length: CGFloat(half) + 0.02, chamferRadius: 0.01))
            node.geometry?.materials = [material]
            let band = SCNNode(geometry: SCNBox(width: 0.08, height: 0.22, length: CGFloat(half) + 0.03, chamferRadius: 0))
            band.geometry?.materials = [stripe]
            band.simdPosition = [0, -0.1, 0]
            node.addChildNode(band)
            node.simdPosition = [x, h / 2, z]
            root.addChildNode(node)
            return node
        }
        let hazard = builder.hazardMaterial.copy() as! SCNMaterial
        builder.tile(hazard, u: 2, v: 0.4)
        innerDoors = [doorHalf(x: EVAAirlock.innerX - 0.06, material: builder.darkMetal, stripe: hazard),
                      doorHalf(x: EVAAirlock.innerX - 0.06, material: builder.darkMetal, stripe: hazard)]
        outerDoors = [doorHalf(x: EVAAirlock.outerX + 0.06, material: builder.orange, stripe: hazard),
                      doorHalf(x: EVAAirlock.outerX + 0.06, material: builder.orange, stripe: hazard)]

        // Drehendes Warnlicht an der Decke
        let housing = SCNNode(geometry: SCNCylinder(radius: 0.08, height: 0.1))
        let red = UIColor(red: 1, green: 0.18, blue: 0.1, alpha: 1)
        housing.geometry?.materials = [builder.emissive(red)]
        // In der Ecke über der Außentür (nicht im Bild der Kameras)
        housing.simdPosition = [EVAAirlock.outerX + 0.25, EVAAirlock.height - 0.1, EVAAirlock.chamberZ.lowerBound + 0.3]
        root.addChildNode(housing)
        beaconLight.type = .spot
        beaconLight.color = red
        beaconLight.intensity = 0
        beaconLight.spotInnerAngle = 20
        beaconLight.spotOuterAngle = 55
        beaconLight.attenuationStartDistance = 0.3
        beaconLight.attenuationEndDistance = 4
        let lamp = SCNNode()
        lamp.light = beaconLight
        lamp.simdEulerAngles = [-0.35, 0, 0]
        beacon.addChildNode(lamp)
        beacon.simdPosition = housing.simdPosition
        root.addChildNode(beacon)

        // Grundlicht der Kammer
        chamberLight.type = .omni
        chamberLight.color = UIColor(red: 0.85, green: 0.92, blue: 1, alpha: 1)
        chamberLight.intensity = 140
        chamberLight.attenuationStartDistance = 0.4
        chamberLight.attenuationEndDistance = 3.2
        let fill = SCNNode()
        fill.light = chamberLight
        fill.simdPosition = [EVAAirlock.chamberPoint.x, 2.3, z]
        root.addChildNode(fill)

        // Statuslampen über beiden Türen
        statusMaterial.lightingModel = .constant
        for x in [EVAAirlock.innerX - 0.12, EVAAirlock.outerX + 0.12] {
            let lampBar = SCNNode(geometry: SCNBox(width: 0.03, height: 0.035, length: CGFloat(half), chamferRadius: 0.01))
            lampBar.geometry?.materials = [statusMaterial]
            lampBar.simdPosition = [x, h + 0.1, z]
            root.addChildNode(lampBar)
        }

        // Nebel in der Kammer (sichtbar beim Druckausgleich)
        fog.particleImage = Self.puff
        fog.birthRate = 0
        fog.particleLifeSpan = 1.4
        fog.particleLifeSpanVariation = 0.4
        fog.particleSize = 0.55
        fog.particleSizeVariation = 0.25
        fog.particleColor = UIColor(white: 0.92, alpha: 0.32)
        fog.blendMode = .alpha
        fog.emitterShape = SCNBox(width: 2.0, height: 2.0, length: 1.9, chamferRadius: 0)
        fog.birthLocation = .volume
        fog.particleVelocity = 0.2
        fog.particleVelocityVariation = 0.2
        fog.spreadingAngle = 180
        fog.isLightingEnabled = false
        fog.particleAngularVelocity = 30
        fog.particleAngularVelocityVariation = 40
        let sizeAnimation = CABasicAnimation()
        sizeAnimation.fromValue = 0.6
        sizeAnimation.toValue = 1.6
        fog.propertyControllers = [.size: SCNParticlePropertyController(animation: sizeAnimation)]
        let fogNode = SCNNode()
        fogNode.simdPosition = [EVAAirlock.chamberPoint.x, 1.2, z]
        fogNode.addParticleSystem(fog)
        root.addChildNode(fogNode)

        // Ausströmende Luft an der Außentür
        vent.particleImage = Self.puff
        vent.birthRate = 0
        vent.particleLifeSpan = 0.9
        vent.particleSize = 0.25
        vent.particleSizeVariation = 0.15
        vent.particleColor = UIColor(white: 1, alpha: 0.5)
        vent.emitterShape = SCNBox(width: 0.1, height: 2.0, length: 1.1, chamferRadius: 0)
        vent.birthLocation = .volume
        vent.emittingDirection = SCNVector3(-1, 0, 0)
        vent.spreadingAngle = 25
        vent.particleVelocity = 6
        vent.particleVelocityVariation = 2
        vent.isLightingEnabled = false
        ventNode.simdPosition = [EVAAirlock.outerX + 0.4, 1.2, z]
        ventNode.addParticleSystem(vent)
        root.addChildNode(ventNode)

        reset(innerOpen: 1, outerOpen: 0)
    }

    /// Ausgangszustand (Innentür offen, Außentür zu, kein Alarm).
    func reset(innerOpen: Float, outerOpen: Float) {
        setInnerDoor(innerOpen)
        setOuterDoor(outerOpen)
        setAlarm(0, time: 0)
        setFog(0)
        setVent(0)
    }

    /// 0 = geschlossen, 1 = offen (Hälften gleiten in die Seitenwände).
    func setInnerDoor(_ open: Float) {
        innerOpen = open
        place(innerDoors, open: open)
    }

    func setOuterDoor(_ open: Float) {
        outerOpen = open
        place(outerDoors, open: open)
    }

    private func place(_ doors: [SCNNode], open: Float) {
        let half = EVAAirlock.doorHalfWidth
        let slide = simd_clamp(open, 0, 1) * (half + 0.02)
        doors[0].simdPosition.z = EVAAirlock.doorZ - half / 2 - slide
        doors[1].simdPosition.z = EVAAirlock.doorZ + half / 2 + slide
    }

    /// Warnlicht 0…1; dreht sich mit der Zeit.
    func setAlarm(_ level: Float, time: Float) {
        beaconLight.intensity = CGFloat(level * 650)
        beacon.simdEulerAngles = [0, time * 7, 0]
        chamberLight.intensity = CGFloat(140 - 100 * level)
        let red = UIColor(red: 1, green: 0.2, blue: 0.12, alpha: 1)
        let green = UIColor(red: 0.3, green: 1, blue: 0.45, alpha: 1)
        let color = level > 0.01 ? (sin(time * 10) > 0 ? red : red.withAlphaComponent(0.35)) : green
        statusMaterial.diffuse.contents = color
        statusMaterial.emission.contents = color
    }

    /// Nebel in der Kammer (Partikel pro Sekunde, 0…1).
    func setFog(_ amount: Float, drift: SIMD3<Float> = .zero) {
        fog.birthRate = CGFloat(amount * 45)
        fog.acceleration = SCNVector3(drift)
    }

    /// Luftstrom durch die offene Außentür.
    func setVent(_ amount: Float) {
        vent.birthRate = CGFloat(amount * 220)
    }

    /// Weicher Rauch-Puff als Partikelbild.
    static let puff: UIImage = {
        let size = CGSize(width: 64, height: 64)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            context.cgContext.drawRadialGradient(gradient, startCenter: CGPoint(x: 32, y: 32), startRadius: 0,
                                                 endCenter: CGPoint(x: 32, y: 32), endRadius: 32, options: [])
        }
    }()
}

extension StationBuilder {
    /// Statische Kammer (direkt in Weltkoordinaten) + bewegliche Teile in `airlockRig`.
    func buildEVAAirlock() -> EVAAirlockRig {
        let z = EVAAirlock.doorZ
        let zr = EVAAirlock.chamberZ
        let length = zr.upperBound - zr.lowerBound
        let midZ = (zr.lowerBound + zr.upperBound) / 2
        let x0 = EVAAirlock.innerX, x1 = EVAAirlock.outerX
        let width = x0 - x1
        let midX = (x0 + x1) / 2
        let h = EVAAirlock.height
        let doorH = EVAAirlock.doorHeight
        let half = EVAAirlock.doorHalfWidth

        // Boden, Decke, Seitenwände
        let floorMat = floorMaterial.copy() as! SCNMaterial
        tile(floorMat, u: 1.2, v: 1.2)
        add(SCNBox(width: CGFloat(width + 0.1), height: 0.1, length: CGFloat(length), chamferRadius: 0), material: floorMat,
            at: [midX, -0.05, midZ])
        // Dunkles Industriemetall: die Kammer wirkt eng und das Warnlicht kommt zur Geltung
        let ceilingMat = darkMetal.copy() as! SCNMaterial
        tile(ceilingMat, u: 1.2, v: 1.2)
        add(SCNBox(width: CGFloat(width + 0.1), height: 0.1, length: CGFloat(length), chamferRadius: 0), material: ceilingMat,
            at: [midX, h + 0.05, midZ])
        for wallZ in [zr.lowerBound - 0.05, zr.upperBound + 0.05] {
            let mat = darkMetal.copy() as! SCNMaterial
            tile(mat, u: 1.2, v: 1.4)
            add(SCNBox(width: CGFloat(width + 0.1), height: CGFloat(h), length: 0.1, chamferRadius: 0), material: mat,
                at: [midX, h / 2, wallZ])
        }
        // Außenwand mit Türöffnung
        for piece in [zr.lowerBound...(z - half), (z + half)...zr.upperBound] {
            let mat = darkMetal.copy() as! SCNMaterial
            tile(mat, u: 0.5, v: 1.4)
            add(SCNBox(width: 0.1, height: CGFloat(h), length: CGFloat(piece.upperBound - piece.lowerBound), chamferRadius: 0),
                material: mat, at: [x1 - 0.05, h / 2, (piece.lowerBound + piece.upperBound) / 2])
        }
        add(SCNBox(width: 0.1, height: CGFloat(h - doorH), length: CGFloat(half * 2), chamferRadius: 0), material: darkMetal,
            at: [x1 - 0.05, (h + doorH) / 2, z])
        // Orangefarbener Rahmen um die Außentür
        for dz: Float in [-1, 1] {
            add(SCNBox(width: 0.16, height: CGFloat(doorH), length: 0.1, chamferRadius: 0.02), material: orange,
                at: [x1 + 0.03, doorH / 2, z + dz * (half + 0.05)])
        }
        add(SCNBox(width: 0.16, height: 0.12, length: CGFloat(half * 2 + 0.2), chamferRadius: 0.02), material: orange,
            at: [x1 + 0.03, doorH + 0.06, z])

        // Warnstreifen, Haltegriffe, Lüftungsgitter, Anzughalter
        let hazard = hazardMaterial.copy() as! SCNMaterial
        tile(hazard, u: 3, v: 1)
        add(SCNBox(width: 0.35, height: 0.012, length: CGFloat(half * 2 + 0.2), chamferRadius: 0), material: hazard,
            at: [x1 + 0.3, 0.006, z])
        add(SCNBox(width: 0.3, height: 0.012, length: CGFloat(half * 2 + 0.2), chamferRadius: 0), material: hazard,
            at: [x0 - 0.25, 0.006, z])
        for wallZ in [zr.lowerBound + 0.06, zr.upperBound - 0.06] {
            let rail = SCNCylinder(radius: 0.03, height: CGFloat(width - 0.5))
            add(rail, material: yellowRail, at: [midX, 1.15, wallZ]).eulerAngles.z = .pi / 2
            for i in 0..<3 {
                add(SCNBox(width: 0.5, height: 0.04, length: 0.03, chamferRadius: 0), material: trimDark,
                    at: [midX, 2.1 + Float(i) * 0.12, wallZ])
            }
        }
        // Statuspaneel neben der Innentür (Korridorseite)
        add(SCNBox(width: 0.08, height: 0.55, length: 0.4, chamferRadius: 0.02), material: trimDark,
            at: [-3.93, 1.35, z - half - 0.42])
        add(SCNBox(width: 0.02, height: 0.45, length: 0.32, chamferRadius: 0),
            material: screen(2, UIColor(red: 1, green: 0.6, blue: 0.2, alpha: 1)), at: [-3.88, 1.35, z - half - 0.42])
        // Bodenmarkierung „EVA“ vor der Tür im Korridor
        let border = hazardMaterial.copy() as! SCNMaterial
        tile(border, u: 4, v: 1)
        add(SCNBox(width: 0.3, height: 0.012, length: CGFloat(half * 2 + 0.4), chamferRadius: 0), material: border,
            at: [-3.25, 0.006, z])

        // Sterne hinter der Außentür (sichtbar, sobald sie aufgeht)
        let stars = SCNPlane(width: 3.2, height: 3.2)
        let starMat = SCNMaterial()
        starMat.lightingModel = .constant
        starMat.diffuse.contents = SpaceBackdrop.starfield
        starMat.diffuse.contentsTransform = SCNMatrix4MakeScale(0.3, 0.3, 1)
        stars.materials = [starMat]
        let starNode = SCNNode(geometry: stars)
        starNode.simdPosition = [x1 - 0.9, 1.3, z]
        starNode.simdEulerAngles = [0, .pi / 2, 0]
        dynamicRoot.addChildNode(starNode)

        let rig = EVAAirlockRig(builder: self)
        dynamicRoot.addChildNode(rig.root)
        return rig
    }
}
