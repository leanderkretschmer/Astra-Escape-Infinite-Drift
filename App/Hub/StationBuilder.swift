import AstraCore
import SceneKit
import UIKit
import simd

/// Achsenparalleles Rechteck auf dem Boden (X/Z) für die Spieler-Kollision.
struct FloorRect {
    var minX: Float, maxX: Float, minZ: Float, maxZ: Float

    init(x: ClosedRange<Float>, z: ClosedRange<Float>) {
        minX = x.lowerBound; maxX = x.upperBound
        minZ = z.lowerBound; maxZ = z.upperBound
    }

    var navRect: NavRect { NavRect(x: minX...maxX, z: minZ...maxZ) }
}

/// Baut das Innere von Station Astra-7: ein kantiger Korridor-Modul (achteckiger Querschnitt)
/// mit Rippen, Kommandobereich, Holotisch, Frachtzone, Crew-Koje und der orangen Luftschleuse.
///
/// Koordinaten: X = links/rechts (±4 m), Z = Längsachse (−12 = Luftschleuse, +12 = Crew-Bereich).
/// Seitentüren führen in die Modul-Anbauräume (`ModuleRoom`, bis ±9 m), siehe `StationBuilder+Modules`.
///
/// Statische Geometrie landet in `staticRoot` und wird per `flattenedClone()` zu wenigen
/// Draw Calls zusammengefasst; animierte Teile und Lichter liegen in `dynamicRoot`.
@MainActor
final class StationBuilder {
    static let halfWidth: Float = 4
    static let halfLength: Float = 12
    static let height: Float = 3.8
    /// Kategorie für Kamera-Kollisions-Raycasts.
    static let collisionCategory = 1 << 3

    /// Bit für Lichter, die nur in den Modulräumen wirken (plus Bit 0 für den Astronauten).
    static let roomLightCategory = 1 << 4

    let layout: StationLayout
    let dynamicRoot = SCNNode()
    /// Ziel von `add(...)` – wird für die Modulräume kurzzeitig umgehängt (eigene flattenedClones).
    var staticRoot = SCNNode()
    var colliders: [FloorRect] = []
    /// Begehbare Bereiche für den Spieler-Mittelpunkt (Korridor + offene Türen + ausgebaute Räume).
    private(set) var walkable: [NavRect] = []
    let alarmLight = SCNLight()

    init(layout: StationLayout = .empty) {
        self.layout = layout
    }

    // MARK: Materialien

    lazy var wallMaterial = pbr(texture: StationTextures.wall, normal: StationTextures.wallNormal, roughness: 0.5, metal: 0.15)
    lazy var floorMaterial = pbr(texture: StationTextures.floor, normal: StationTextures.floorNormal, roughness: 0.55, metal: 0.55)
    lazy var darkMetal = pbr(texture: StationTextures.darkMetal, normal: StationTextures.darkMetalNormal, roughness: 0.45, metal: 0.8)
    lazy var ribMaterial = pbr(color: UIColor(red: 0.86, green: 0.87, blue: 0.86, alpha: 1), roughness: 0.4, metal: 0.2)
    lazy var trimDark = pbr(color: UIColor(red: 0.16, green: 0.19, blue: 0.21, alpha: 1), roughness: 0.4, metal: 0.7)
    lazy var orange = pbr(color: UIColor(red: 0.85, green: 0.38, blue: 0.1, alpha: 1), roughness: 0.35, metal: 0.4)
    lazy var crateMaterial = pbr(texture: StationTextures.crate, normal: StationTextures.crateNormal, roughness: 0.5, metal: 0.2)
    lazy var hazardMaterial = pbr(texture: StationTextures.hazard, roughness: 0.6, metal: 0.1)
    lazy var yellowRail = pbr(color: UIColor(red: 0.95, green: 0.65, blue: 0.2, alpha: 1), roughness: 0.3, metal: 0.6)
    lazy var fabric = pbr(color: UIColor(red: 0.78, green: 0.78, blue: 0.75, alpha: 1), roughness: 0.95, metal: 0)
    lazy var cyanLight = emissive(UIColor(red: 0.45, green: 0.9, blue: 1, alpha: 1))
    lazy var warmLight = emissive(UIColor(red: 1, green: 0.95, blue: 0.85, alpha: 1))

    func build() -> SCNNode {
        let root = SCNNode()
        buildShell()
        buildCeiling()
        buildAirlock()
        buildCommandArea()
        buildHolotable()
        buildCargoArea()
        buildMaintenanceHatch()
        buildCrewQuarters()
        buildLights()

        let flat = staticRoot.flattenedClone()
        flat.enumerateHierarchy { node, _ in node.categoryBitMask = Self.collisionCategory }
        root.addChildNode(flat)

        // Modulräume: je ein eigener flacher Knoten, damit die Raumlichter nur dort wirken
        let r = HubSceneController.playerRadius
        walkable = [NavRect(x: -(Self.halfWidth - 0.45 - r)...(Self.halfWidth - 0.45 - r),
                            z: -(Self.halfLength - r - 0.1)...(Self.halfLength - r - 0.1))]
        for room in ModuleRoom.all {
            let roomStatic = SCNNode()
            staticRoot = roomStatic
            buildModuleDoor(room, state: layout.state(room.id))
            if case .built(let level) = layout.state(room.id) {
                buildModuleRoom(room, level: level)
                walkable += room.walkable(radius: r)
            }
            let roomFlat = roomStatic.flattenedClone()
            roomFlat.enumerateHierarchy { node, _ in
                node.categoryBitMask = Self.collisionCategory | Self.roomLightCategory
            }
            root.addChildNode(roomFlat)
        }
        root.addChildNode(dynamicRoot)
        return root
    }

    // MARK: - Hülle

    /// Querschnitt der rechten Seite (links wird gespiegelt): Boden → Fase → Wand → Fase → Decke.
    private let profile: [SIMD2<Float>] = [[3.6, 0], [4.0, 0.4], [4.0, 2.9], [3.1, 3.8]]

    private func buildShell() {
        let length = Self.halfLength * 2

        let floor = SCNBox(width: 8, height: 0.1, length: CGFloat(length), chamferRadius: 0)
        let floorMat = floorMaterial.copy() as! SCNMaterial
        tile(floorMat, u: 4, v: 12)
        floor.materials = [floorMat]
        add(floor, at: [0, -0.05, 0])

        // Mittlerer Laufsteg mit dezenter Leuchtkante
        for x: Float in [-1.05, 1.05] {
            add(SCNBox(width: 0.05, height: 0.012, length: CGFloat(length - 1), chamferRadius: 0),
                material: emissive(UIColor(red: 0.3, green: 0.75, blue: 0.95, alpha: 0.6)), at: [x, 0.006, 0])
        }

        for side: Float in [-1, 1] {
            // Untere Fase und senkrechte Wand haben Öffnungen für die Modultüren
            let gaps = ModuleRoom.doorGaps(side: side)
            let pieces = Self.split(-Self.halfLength...Self.halfLength, removing: gaps)
            for i in 0..<(profile.count - 1) {
                let a = profile[i] * SIMD2(side, 1), b = profile[i + 1] * SIMD2(side, 1)
                for piece in i < 2 ? pieces : [-Self.halfLength...Self.halfLength] {
                    let pieceLength = piece.upperBound - piece.lowerBound
                    let material = wallMaterial.copy() as! SCNMaterial
                    tile(material, u: Float(simd_distance(a, b)) / 2, v: pieceLength / 2)
                    segment(from: a, to: b, z: piece, thickness: 0.08, material: material)
                }
            }
            // Sturz über den Türen
            for gap in gaps {
                let material = wallMaterial.copy() as! SCNMaterial
                tile(material, u: 0.5, v: 1)
                segment(from: [side * 4, ModuleRoom.doorHeight], to: [side * 4, 2.9], z: gap, thickness: 0.08, material: material)
            }
            // Sockelleiste
            for piece in pieces {
                let pieceLength = piece.upperBound - piece.lowerBound
                add(SCNBox(width: 0.12, height: 0.18, length: CGFloat(pieceLength), chamferRadius: 0.02),
                    material: trimDark, at: [side * 3.68, 0.09, (piece.lowerBound + piece.upperBound) / 2])
            }
        }

        let ceiling = SCNBox(width: 6.3, height: 0.1, length: CGFloat(length), chamferRadius: 0)
        let ceilingMat = wallMaterial.copy() as! SCNMaterial
        tile(ceilingMat, u: 3, v: 12)
        ceiling.materials = [ceilingMat]
        add(ceiling, at: [0, Self.height + 0.05, 0])

        // Stirnwände
        for z: Float in [-Self.halfLength, Self.halfLength] {
            let wall = SCNBox(width: 8.2, height: CGFloat(Self.height), length: 0.2, chamferRadius: 0)
            let mat = wallMaterial.copy() as! SCNMaterial
            tile(mat, u: 4, v: 2)
            wall.materials = [mat]
            add(wall, at: [0, Self.height / 2, z + (z < 0 ? -0.1 : 0.1)])
        }

        // Tragende Rippen alle 4 m (prägen den Korridor-Look der Referenzen)
        for z in stride(from: Float(-10), through: 10, by: 4) {
            for side: Float in [-1, 1] {
                for i in 0..<(profile.count - 1) {
                    let inset: Float = 0.12
                    var a = profile[i], b = profile[i + 1]
                    a.x -= inset; b.x -= inset
                    segment(from: a * SIMD2(side, 1), to: b * SIMD2(side, 1), z: (z - 0.18)...(z + 0.18),
                            thickness: 0.22, material: ribMaterial)
                }
                // Rippen-Leuchtstreifen
                add(SCNBox(width: 0.04, height: 1.6, length: 0.06, chamferRadius: 0),
                    material: cyanLight, at: [side * 3.76, 1.7, z])
            }
            add(SCNBox(width: 6.2, height: 0.22, length: 0.36, chamferRadius: 0.02), material: ribMaterial,
                at: [0, Self.height - 0.11, z])
        }

        // Rohrleitungen entlang der oberen Fasen
        for side: Float in [-1, 1] {
            for (k, color) in [(0, darkMetal), (1, orange)] {
                let pipe = SCNCylinder(radius: 0.07, height: CGFloat(length))
                pipe.radialSegmentCount = 10
                let node = add(pipe, material: color, at: [side * (3.55 - Float(k) * 0.22), 3.05 + Float(k) * 0.22, 0])
                node.eulerAngles.x = .pi / 2
            }
        }
    }

    private func buildCeiling() {
        // Zentraler Lüftungskanal mit runden Deckenleuchten (wie in den Referenzen)
        add(SCNBox(width: 1.8, height: 0.32, length: 22, chamferRadius: 0.05), material: ribMaterial,
            at: [0, Self.height - 0.16, 0])
        for z in stride(from: Float(-8), through: 8, by: 4) {
            let lamp = SCNCylinder(radius: 0.28, height: 0.05)
            lamp.radialSegmentCount = 20
            add(lamp, material: warmLight, at: [0, Self.height - 0.34, z])
            let rim = SCNTube(innerRadius: 0.28, outerRadius: 0.36, height: 0.08)
            rim.radialSegmentCount = 20
            add(rim, material: trimDark, at: [0, Self.height - 0.34, z])
            for side: Float in [-1, 1] {
                let side1 = SCNBox(width: 0.5, height: 0.04, length: 0.22, chamferRadius: 0.02)
                add(side1, material: warmLight, at: [side * 2.4, Self.height - 0.03, z + 2])
            }
        }
    }

    // MARK: - Luftschleuse (Escape-Start)

    private func buildAirlock() {
        let z = -Self.halfLength + 0.12
        let center = SIMD3<Float>(0, 1.65, z)

        // Rahmenblock um das Tor
        add(SCNBox(width: 3.8, height: 3.6, length: 0.4, chamferRadius: 0.1), material: darkMetal,
            at: [0, 1.8, z + 0.05])

        let ring = SCNTube(innerRadius: 1.2, outerRadius: 1.55, height: 0.5)
        ring.radialSegmentCount = 40
        let ringNode = add(ring, material: orange, at: center + [0, 0, 0.3])
        ringNode.eulerAngles.x = .pi / 2

        let innerRing = SCNTube(innerRadius: 0.95, outerRadius: 1.2, height: 0.3)
        innerRing.radialSegmentCount = 40
        let innerNode = add(innerRing, material: trimDark, at: center + [0, 0, 0.25])
        innerNode.eulerAngles.x = .pi / 2

        let door = SCNCylinder(radius: 0.95, height: 0.08)
        door.radialSegmentCount = 40
        let doorNode = add(door, material: wallMaterial, at: center + [0, 0, 0.2])
        doorNode.eulerAngles.x = .pi / 2

        // Bullauge im Tor
        let porthole = SCNCylinder(radius: 0.28, height: 0.1)
        porthole.radialSegmentCount = 24
        let portholeMat = SCNMaterial()
        portholeMat.lightingModel = .constant
        portholeMat.diffuse.contents = SpaceBackdrop.starfield
        portholeMat.diffuse.contentsTransform = SCNMatrix4MakeScale(0.15, 0.3, 1)
        let portholeNode = add(porthole, material: portholeMat, at: center + [0, 0.35, 0.22])
        portholeNode.eulerAngles.x = .pi / 2

        // Verriegelungsbolzen
        for i in 0..<8 {
            let angle = Float(i) / 8 * 2 * .pi
            add(SCNBox(width: 0.12, height: 0.3, length: 0.1, chamferRadius: 0.02), material: trimDark,
                at: center + [cos(angle) * 1.05, sin(angle) * 1.05, 0.28])
        }

        // Warnstreifen am Boden, Seitenpaneele mit Statusanzeige
        let hazard = hazardMaterial.copy() as! SCNMaterial
        tile(hazard, u: 6, v: 1)
        add(SCNBox(width: 3.2, height: 0.012, length: 0.35, chamferRadius: 0), material: hazard, at: [0, 0.006, z + 1.1])
        for side: Float in [-1, 1] {
            add(SCNBox(width: 0.5, height: 0.8, length: 0.06, chamferRadius: 0.02),
                material: screen(1, UIColor(red: 1, green: 0.6, blue: 0.2, alpha: 1)), at: [side * 2.35, 1.5, z + 0.3])
            // Feuerlöscher / Druckflaschen wie in Referenz 4
            let tank = SCNCapsule(capRadius: 0.13, height: 0.75)
            add(tank, material: side < 0
                ? pbr(color: UIColor(red: 0.75, green: 0.1, blue: 0.08, alpha: 1), roughness: 0.35, metal: 0.3)
                : yellowRail, at: [side * 3.35, 0.6, z + 0.6])
        }
        colliders.append(FloorRect(x: -4...4, z: -12...(-11.3)))
        colliders.append(FloorRect(x: -3.6...(-3.0), z: -11.6...(-10.9)))
        colliders.append(FloorRect(x: 3.0...3.6, z: -11.6...(-10.9)))

        // Statuslampe über dem Tor (blinkt)
        let beacon = SCNNode(geometry: SCNSphere(radius: 0.09))
        beacon.geometry?.materials = [emissive(UIColor(red: 0.3, green: 1, blue: 0.45, alpha: 1))]
        beacon.simdPosition = center + [0, 1.75, 0.35]
        beacon.runAction(.repeatForever(.sequence([.fadeOpacity(to: 0.2, duration: 0.6), .fadeOpacity(to: 1, duration: 0.6)])))
        dynamicRoot.addChildNode(beacon)
    }

    // MARK: - Kommandobereich (linke Wand) + Serverschränke (rechte Wand)

    private func buildCommandArea() {
        // Konsolenpult entlang der linken Wand
        // (endet bei z −6,9, davor liegt die Tür zum Observatorium)
        add(SCNBox(width: 0.85, height: 0.82, length: 3.6, chamferRadius: 0.04), material: ribMaterial,
            at: [-3.45, 0.41, -5.1])
        add(SCNBox(width: 0.95, height: 0.06, length: 3.7, chamferRadius: 0.02), material: trimDark,
            at: [-3.42, 0.85, -5.1])
        let tints: [UIColor] = [UIColor(red: 0.4, green: 0.85, blue: 1, alpha: 1), UIColor(red: 1, green: 0.6, blue: 0.2, alpha: 1)]
        for i in 0..<3 {
            let z = -6.3 + Float(i) * 1.2
            // Schräges Pultdisplay
            let deck = add(SCNBox(width: 0.5, height: 0.03, length: 1.0, chamferRadius: 0.01),
                           material: screen(i, tints[i % 2]), at: [-3.3, 0.95, z])
            deck.eulerAngles.z = -0.5
            // Wandmonitor
            add(SCNBox(width: 0.06, height: 0.62, length: 1.0, chamferRadius: 0.02), material: trimDark,
                at: [-3.92, 1.75, z])
            let monitor = add(SCNBox(width: 0.02, height: 0.54, length: 0.92, chamferRadius: 0),
                              material: screen(i + 1, tints[(i + 1) % 2]), at: [-3.88, 1.75, z])
            monitor.eulerAngles.z = 0
        }
        colliders.append(FloorRect(x: -4...(-2.95), z: -6.95...(-3.2)))

        // Pilotensessel
        buildChair(at: [-2.45, 0, -6.2])
        buildChair(at: [-2.45, 0, -4.4])
        colliders.append(FloorRect(x: -2.8...(-2.1), z: -6.55...(-4.05)))

        // Serverschränke rechts mit blinkenden LEDs
        for i in 0..<3 {
            let z = -9.6 + Float(i) * 0.9
            add(SCNBox(width: 0.7, height: 2.3, length: 0.85, chamferRadius: 0.03), material: darkMetal,
                at: [3.55, 1.15, z])
            add(SCNBox(width: 0.02, height: 1.6, length: 0.6, chamferRadius: 0),
                material: screen(3, UIColor(red: 0.3, green: 0.9, blue: 0.6, alpha: 1)), at: [3.19, 1.3, z])
            let leds = SCNNode(geometry: SCNBox(width: 0.02, height: 0.04, length: 0.5, chamferRadius: 0))
            leds.geometry?.materials = [emissive(i == 1 ? UIColor(red: 1, green: 0.3, blue: 0.2, alpha: 1)
                                                         : UIColor(red: 0.3, green: 1, blue: 0.5, alpha: 1))]
            leds.position = SCNVector3(3.18, 2.15, z)
            leds.runAction(.repeatForever(.sequence([
                .fadeOpacity(to: 0.15, duration: 0.25 + Double(i) * 0.17),
                .fadeOpacity(to: 1, duration: 0.1),
                .wait(duration: 0.4 + Double(i) * 0.3),
            ])))
            dynamicRoot.addChildNode(leds)
        }
        colliders.append(FloorRect(x: 3.15...4, z: -10.1...(-7.3)))
    }

    /// Pilotensessel mit Blick zum Pult (−X). Teile direkt in Weltkoordinaten,
    /// da verschachtelte Gruppen beim `flattenedClone()` verrutschten.
    private func buildChair(at p: SIMD3<Float>) {
        add(SCNCylinder(radius: 0.3, height: 0.05), material: trimDark, at: p + [0, 0.03, 0])
        add(SCNCylinder(radius: 0.05, height: 0.45), material: trimDark, at: p + [0, 0.25, 0])
        add(SCNBox(width: 0.55, height: 0.12, length: 0.55, chamferRadius: 0.05), material: fabric, at: p + [0, 0.5, 0])
        add(SCNBox(width: 0.1, height: 0.75, length: 0.55, chamferRadius: 0.05), material: fabric, at: p + [0.27, 0.9, 0])
        add(SCNBox(width: 0.12, height: 0.08, length: 0.6, chamferRadius: 0.02), material: orange, at: p + [0.27, 1.28, 0])
        for side: Float in [-1, 1] {
            add(SCNBox(width: 0.4, height: 0.05, length: 0.06, chamferRadius: 0.02), material: trimDark, at: p + [0.02, 0.72, side * 0.3])
        }
    }

    // MARK: - Holotisch (Upgrade-Terminal)

    static let holotablePosition = SIMD3<Float>(0, 0, -4.8)

    private func buildHolotable() {
        let p = Self.holotablePosition
        add(SCNBox(width: 2.0, height: 0.8, length: 1.3, chamferRadius: 0.06), material: darkMetal, at: p + [0, 0.4, 0])
        add(SCNBox(width: 2.1, height: 0.08, length: 1.4, chamferRadius: 0.03), material: trimDark, at: p + [0, 0.84, 0])
        let green = UIColor(red: 0.35, green: 1, blue: 0.45, alpha: 1)
        add(SCNBox(width: 1.9, height: 0.02, length: 1.2, chamferRadius: 0), material: screen(0, green), at: p + [0, 0.89, 0])
        // Leuchtkanten
        for side: Float in [-1, 1] {
            add(SCNBox(width: 2.12, height: 0.03, length: 0.03, chamferRadius: 0), material: emissive(green),
                at: p + [0, 0.86, side * 0.71])
        }
        colliders.append(FloorRect(x: -1.15...1.15, z: (p.z - 0.8)...(p.z + 0.8)))

        // Hologramm: kleines Fluchtschiff, rotierend, additive Wireframe-Optik
        let holo = SCNNode()
        holo.position = SCNVector3(p.x, 1.45, p.z)
        let solid = emissive(green.withAlphaComponent(0.25))
        solid.blendMode = .add
        solid.writesToDepthBuffer = false
        let lines = emissive(green)
        lines.fillMode = .lines
        lines.blendMode = .add
        func part(_ geometry: SCNGeometry, _ position: SCNVector3, _ euler: SCNVector3 = SCNVector3Zero) {
            for material in [solid, lines] {
                let g = geometry.copy() as! SCNGeometry
                g.materials = [material]
                let node = SCNNode(geometry: g)
                node.position = position
                node.eulerAngles = euler
                holo.addChildNode(node)
            }
        }
        part(SCNBox(width: 0.22, height: 0.14, length: 0.85, chamferRadius: 0.04), SCNVector3(0, 0, 0))
        part(SCNCone(topRadius: 0.0, bottomRadius: 0.11, height: 0.3), SCNVector3(0, 0, -0.57), SCNVector3(-Float.pi / 2, 0, 0))
        part(SCNBox(width: 0.95, height: 0.03, length: 0.32, chamferRadius: 0.01), SCNVector3(0, -0.02, 0.15))
        for side: Float in [-1, 1] {
            part(SCNCylinder(radius: 0.06, height: 0.3), SCNVector3(side * 0.18, 0, 0.42), SCNVector3(Float.pi / 2, 0, 0))
        }
        holo.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 9)))
        holo.runAction(.repeatForever(.sequence([.moveBy(x: 0, y: 0.06, z: 0, duration: 1.5), .moveBy(x: 0, y: -0.06, z: 0, duration: 1.5)])))
        dynamicRoot.addChildNode(holo)

        // Lichtkegel des Projektors
        let cone = SCNCone(topRadius: 0.45, bottomRadius: 0.05, height: 0.5)
        let beam = emissive(green.withAlphaComponent(0.05))
        beam.blendMode = .add
        beam.writesToDepthBuffer = false
        beam.isDoubleSided = true
        cone.materials = [beam]
        let beamNode = SCNNode(geometry: cone)
        beamNode.position = SCNVector3(p.x, 1.15, p.z)
        dynamicRoot.addChildNode(beamNode)
    }

    // MARK: - Frachtzone: gelbe Kisten links, Regal rechts

    private func buildCargoArea() {
        let crates: [(SIMD3<Float>, SIMD3<Float>, Float)] = [
            ([-3.2, 0.36, -1.2], [1.1, 0.72, 0.9], 0),
            ([-3.25, 0.36, -0.2], [1.0, 0.72, 0.9], 0.04),
            ([-3.2, 1.0, -0.7], [0.9, 0.56, 0.8], -0.08),
            ([-3.15, 0.3, 1.1], [1.2, 0.6, 1.3], 0.02),
            ([-2.45, 0.25, 2.3], [0.7, 0.5, 0.6], 0.3),
            ([-3.3, 0.36, 2.45], [0.9, 0.72, 1.1], 0),
        ]
        for (position, size, yaw) in crates {
            let node = add(SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: 0.04),
                           material: crateMaterial, at: position)
            node.eulerAngles.y = yaw
            // dunkle Griffleiste
            add(SCNBox(width: CGFloat(size.x) + 0.02, height: 0.06, length: CGFloat(size.z) + 0.02, chamferRadius: 0.02),
                material: trimDark, at: position + [0, size.y * 0.15, 0]).eulerAngles.y = yaw
        }
        colliders.append(FloorRect(x: -4...(-2.6), z: -1.7...3.05))
        colliders.append(FloorRect(x: -2.85...(-2.05), z: 1.95...2.65))

        // Werkzeugwand über den Kisten
        add(SCNBox(width: 0.05, height: 1.0, length: 2.4, chamferRadius: 0), material: darkMetal, at: [-3.95, 2.0, 1.0])
        var rng = SystemRandomNumberGenerator()
        for i in 0..<9 {
            let z = 0.0 + Float(i % 5) * 0.45
            let y: Float = i < 5 ? 2.25 : 1.75
            add(SCNBox(width: 0.06, height: CGFloat(Float.random(in: 0.15...0.35, using: &rng)), length: 0.08, chamferRadius: 0.01),
                material: i % 3 == 0 ? orange : trimDark, at: [-3.9, y, z])
        }

        // Regal rechts (offene Metallstreben, Kisten und Kanister)
        let shelfZ: ClosedRange<Float> = -0.6...2.6
        for z in [shelfZ.lowerBound, (shelfZ.lowerBound + shelfZ.upperBound) / 2, shelfZ.upperBound] {
            for x: Float in [3.0, 3.75] {
                add(SCNBox(width: 0.06, height: 2.0, length: 0.06, chamferRadius: 0), material: trimDark, at: [x, 1.0, z])
            }
        }
        for y: Float in [0.3, 1.0, 1.7] {
            add(SCNBox(width: 0.85, height: 0.04, length: CGFloat(shelfZ.upperBound - shelfZ.lowerBound + 0.1), chamferRadius: 0),
                material: darkMetal, at: [3.38, y, 1.4])
            var z = shelfZ.lowerBound + 0.35
            while z < shelfZ.upperBound - 0.3 {
                let kind = Int.random(in: 0..<3, using: &rng)
                switch kind {
                case 0:
                    let h = Float.random(in: 0.25...0.4, using: &rng)
                    add(SCNBox(width: 0.6, height: CGFloat(h), length: 0.5, chamferRadius: 0.03),
                        material: Bool.random(using: &rng) ? crateMaterial : ribMaterial, at: [3.38, y + 0.02 + h / 2, z])
                    z += 0.62
                case 1:
                    let can = SCNCylinder(radius: 0.12, height: 0.42)
                    add(can, material: Bool.random(using: &rng) ? yellowRail : orange, at: [3.3, y + 0.23, z])
                    z += 0.32
                default:
                    add(SCNBox(width: 0.55, height: 0.2, length: 0.35, chamferRadius: 0.06),
                        material: pbr(color: UIColor(white: 0.55, alpha: 1), roughness: 0.3, metal: 0.8), at: [3.38, y + 0.12, z])
                    z += 0.45
                }
            }
        }
        colliders.append(FloorRect(x: 2.9...4, z: (shelfZ.lowerBound - 0.1)...(shelfZ.upperBound + 0.1)))

        // Kabel auf dem Boden
        for (x, color) in [(Float(-2.4), orange), (Float(2.75), trimDark)] {
            let cable = SCNCylinder(radius: 0.03, height: 7)
            add(cable, material: color, at: [x, 0.03, 4.5]).eulerAngles = SCNVector3(Float.pi / 2, 0.04, 0)
        }
    }

    // MARK: - Wartungsluke (Spacewalk)

    static let hatchPosition = SIMD3<Float>(0, 0, 5.6)

    private func buildMaintenanceHatch() {
        let p = Self.hatchPosition
        let border = hazardMaterial.copy() as! SCNMaterial
        tile(border, u: 5, v: 5)
        add(SCNBox(width: 1.9, height: 0.016, length: 1.6, chamferRadius: 0.1), material: border, at: p + [0, 0.008, 0])
        add(SCNBox(width: 1.6, height: 0.03, length: 1.3, chamferRadius: 0.12),
            material: pbr(texture: StationTextures.hatch, normal: StationTextures.hatchNormal, roughness: 0.6, metal: 0.2), at: p + [0, 0.015, 0])
        // Geländer (wie im Referenzbild)
        for z: Float in [-0.5, 0.5] {
            let post = SCNCylinder(radius: 0.035, height: 1.1)
            add(post, material: yellowRail, at: p + [0.95, 0.55, z])
        }
        let top = SCNCylinder(radius: 0.035, height: 1.0)
        add(top, material: yellowRail, at: p + [0.95, 1.1, 0]).eulerAngles.x = .pi / 2
        let mid = SCNCylinder(radius: 0.025, height: 1.0)
        add(mid, material: yellowRail, at: p + [0.95, 0.6, 0]).eulerAngles.x = .pi / 2
        // Bedienpaneel am Geländer
        add(SCNBox(width: 0.08, height: 0.5, length: 0.3, chamferRadius: 0.02),
            material: screen(2, UIColor(red: 1, green: 0.6, blue: 0.2, alpha: 1)), at: p + [0.95, 0.85, 0])
        colliders.append(FloorRect(x: 0.85...1.05, z: (p.z - 0.55)...(p.z + 0.55)))
    }

    // MARK: - Crew-Bereich: Koje rechts, Funk-Rack + Schaden links, Panoramafenster hinten

    private func buildCrewQuarters() {
        // Koje (Nische in der rechten Wand)
        let bunkZ: Float = 10.2
        add(SCNBox(width: 1.0, height: 0.5, length: 2.2, chamferRadius: 0.04), material: ribMaterial, at: [3.45, 0.25, bunkZ])
        add(SCNBox(width: 0.9, height: 0.16, length: 2.05, chamferRadius: 0.06), material: fabric, at: [3.45, 0.58, bunkZ])
        let blanket = add(SCNBox(width: 0.95, height: 0.08, length: 1.3, chamferRadius: 0.04),
                          material: pbr(color: UIColor(red: 0.55, green: 0.58, blue: 0.6, alpha: 1), roughness: 1, metal: 0),
                          at: [3.4, 0.69, bunkZ + 0.25])
        blanket.eulerAngles = SCNVector3(0.03, 0.06, 0.05)
        add(SCNBox(width: 0.6, height: 0.12, length: 0.35, chamferRadius: 0.05), material: fabric, at: [3.5, 0.72, bunkZ - 0.75])
        add(SCNBox(width: 1.0, height: 0.08, length: 2.2, chamferRadius: 0.02), material: trimDark, at: [3.45, 2.1, bunkZ])
        add(SCNBox(width: 0.9, height: 0.3, length: 2.1, chamferRadius: 0.03), material: ribMaterial, at: [3.45, 2.3, bunkZ])
        // Leselicht
        add(SCNBox(width: 0.04, height: 0.04, length: 1.6, chamferRadius: 0), material: warmLight, at: [3.0, 2.04, bunkZ])
        // Fenster über der Koje
        let window = SCNBox(width: 0.04, height: 0.7, length: 1.5, chamferRadius: 0.1)
        let windowMat = SCNMaterial()
        windowMat.lightingModel = .constant
        windowMat.diffuse.contents = SpaceBackdrop.starfield
        windowMat.diffuse.contentsTransform = SCNMatrix4MakeScale(0.25, 0.2, 1)
        add(window, material: windowMat, at: [3.95, 1.35, bunkZ])
        add(SCNBox(width: 0.08, height: 0.85, length: 1.65, chamferRadius: 0.12), material: trimDark, at: [3.98, 1.35, bunkZ])
        colliders.append(FloorRect(x: 2.9...4, z: (bunkZ - 1.15)...(bunkZ + 1.15)))

        // Funk-Rack links (Referenz: Rack mit Geräten und kleinen Monitoren)
        let rackZ: Float = 9.0
        add(SCNBox(width: 0.6, height: 2.1, length: 1.1, chamferRadius: 0.03), material: darkMetal, at: [-3.6, 1.05, rackZ])
        for (i, y) in [Float(0.5), 0.95, 1.4, 1.8].enumerated() {
            add(SCNBox(width: 0.04, height: 0.32, length: 0.95, chamferRadius: 0.01),
                material: pbr(color: UIColor(white: 0.62, alpha: 1), roughness: 0.4, metal: 0.6), at: [-3.29, y, rackZ])
            add(SCNBox(width: 0.02, height: 0.18, length: 0.3, chamferRadius: 0),
                material: screen(i, i % 2 == 0 ? UIColor(red: 0.4, green: 0.9, blue: 1, alpha: 1) : UIColor(red: 1, green: 0.5, blue: 0.2, alpha: 1)),
                at: [-3.26, y, rackZ - 0.2])
        }
        colliders.append(FloorRect(x: -4...(-3.25), z: (rackZ - 0.6)...(rackZ + 0.6)))

        // Beschädigtes Wandpaneel: herausgerissene Platte, hängende Kabel
        let broken = add(SCNBox(width: 0.05, height: 0.9, length: 1.1, chamferRadius: 0), material: wallMaterial, at: [-3.5, 0.5, 6.6])
        broken.eulerAngles = SCNVector3(0.2, 0, -0.9)
        add(SCNBox(width: 0.03, height: 1.0, length: 1.2, chamferRadius: 0),
            material: pbr(color: UIColor(white: 0.05, alpha: 1), roughness: 0.9, metal: 0), at: [-3.97, 2.0, 6.8])
        for (i, color) in [orange, trimDark, yellowRail].enumerated() {
            let cable = SCNCylinder(radius: 0.02, height: 1.1)
            add(cable, material: color, at: [-3.9, 1.85, 6.5 + Float(i) * 0.2]).eulerAngles = SCNVector3(0.2 * Float(i - 1), 0, 0.15)
        }

        // Panoramafenster in der Rückwand
        let pano = SCNBox(width: 3.4, height: 1.3, length: 0.05, chamferRadius: 0.15)
        let panoMat = SCNMaterial()
        panoMat.lightingModel = .constant
        panoMat.diffuse.contents = SpaceBackdrop.starfield
        panoMat.diffuse.contentsTransform = SCNMatrix4MakeScale(0.45, 0.35, 1)
        add(pano, material: panoMat, at: [0, 2.0, Self.halfLength - 0.02])
        add(SCNBox(width: 3.7, height: 1.6, length: 0.1, chamferRadius: 0.2), material: trimDark, at: [0, 2.0, Self.halfLength + 0.02])

        // Funkenflug am Schaden
        let sparks = SpaceBackdrop.burst(color: UIColor(red: 1, green: 0.75, blue: 0.3, alpha: 1), count: 60, speed: 3)
        sparks.loops = true
        sparks.emissionDuration = 0.08
        sparks.idleDuration = 1.6
        sparks.idleDurationVariation = 1.2
        sparks.isAffectedByGravity = true
        sparks.acceleration = SCNVector3(0, -6, 0)
        sparks.spreadingAngle = 50
        sparks.emittingDirection = SCNVector3(1, -0.5, 0)
        sparks.particleSize = 0.04
        let sparkNode = SCNNode()
        sparkNode.position = SCNVector3(-3.85, 2.3, 6.8)
        sparkNode.addParticleSystem(sparks)
        dynamicRoot.addChildNode(sparkNode)
    }

    // MARK: - Licht

    private func buildLights() {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 120
        ambient.light?.color = UIColor(red: 0.55, green: 0.62, blue: 0.72, alpha: 1)
        dynamicRoot.addChildNode(ambient)

        for (i, z) in [Float(-7), -1.5, 5].enumerated() {
            let spot = SCNNode()
            let light = SCNLight()
            light.type = .spot
            light.intensity = 800
            light.spotInnerAngle = 35
            light.spotOuterAngle = 95
            light.attenuationStartDistance = 2
            light.attenuationEndDistance = 9
            light.color = UIColor(red: 0.95, green: 0.97, blue: 1, alpha: 1)
            if i == 1 {
                light.castsShadow = true
                light.shadowMapSize = CGSize(width: 1024, height: 1024)
                light.shadowRadius = 4
                light.shadowSampleCount = 8
                light.shadowColor = UIColor(white: 0, alpha: 0.55)
            }
            spot.light = light
            spot.position = SCNVector3(0, Self.height - 0.4, z)
            spot.eulerAngles.x = -.pi / 2
            dynamicRoot.addChildNode(spot)
        }

        func omni(_ color: UIColor, _ intensity: CGFloat, _ position: SCNVector3, range: CGFloat) {
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = .omni
            node.light?.color = color
            node.light?.intensity = intensity
            node.light?.attenuationStartDistance = 0.5
            node.light?.attenuationEndDistance = range
            node.position = position
            dynamicRoot.addChildNode(node)
        }
        omni(UIColor(red: 1, green: 0.55, blue: 0.2, alpha: 1), 500, SCNVector3(0, 2.2, -10.6), range: 5)
        omni(UIColor(red: 0.35, green: 1, blue: 0.5, alpha: 1), 110, SCNVector3(0, 1.3, Self.holotablePosition.z), range: 2.4)
        omni(UIColor(red: 0.4, green: 0.8, blue: 1, alpha: 1), 220, SCNVector3(-2.8, 1.8, -5.6), range: 4)
        omni(UIColor(red: 1, green: 0.85, blue: 0.65, alpha: 1), 200, SCNVector3(2.8, 1.6, 10.2), range: 3.5)

        alarmLight.type = .omni
        alarmLight.color = UIColor(red: 1, green: 0.15, blue: 0.1, alpha: 1)
        alarmLight.attenuationStartDistance = 0.5
        alarmLight.attenuationEndDistance = 4.5
        let alarm = SCNNode()
        alarm.light = alarmLight
        alarm.position = SCNVector3(-3.2, 3.0, 7)
        dynamicRoot.addChildNode(alarm)
        // Sichtbare Warnleuchte
        let beacon = SCNNode(geometry: SCNCylinder(radius: 0.12, height: 0.12))
        beacon.geometry?.materials = [emissive(UIColor(red: 1, green: 0.2, blue: 0.1, alpha: 1))]
        beacon.position = SCNVector3(-3.45, 3.1, 7)
        beacon.eulerAngles.z = .pi / 4
        beacon.runAction(.repeatForever(.sequence([.fadeOpacity(to: 0.25, duration: 0.7), .fadeOpacity(to: 1, duration: 0.7)])))
        dynamicRoot.addChildNode(beacon)
    }

    // MARK: - Helfer

    /// Zerlegt `range` in Teilstücke ohne die (sortierten) Lücken.
    static func split(_ range: ClosedRange<Float>, removing gaps: [ClosedRange<Float>]) -> [ClosedRange<Float>] {
        var pieces: [ClosedRange<Float>] = []
        var start = range.lowerBound
        for gap in gaps where gap.upperBound > start && gap.lowerBound < range.upperBound {
            if gap.lowerBound > start { pieces.append(start...gap.lowerBound) }
            start = max(start, gap.upperBound)
        }
        if start < range.upperBound { pieces.append(start...range.upperBound) }
        return pieces
    }

    @discardableResult
    func add(_ geometry: SCNGeometry, material: SCNMaterial? = nil, at position: SIMD3<Float>) -> SCNNode {
        if let material { geometry.materials = [material] }
        let node = SCNNode(geometry: geometry)
        node.simdPosition = position
        staticRoot.addChildNode(node)
        return node
    }

    /// Plattenstück entlang Z, dessen Querschnitt von `a` nach `b` (X/Y) verläuft.
    func segment(from a: SIMD2<Float>, to b: SIMD2<Float>, z: ClosedRange<Float>, thickness: Float, material: SCNMaterial) {
        let length = simd_distance(a, b)
        let box = SCNBox(width: CGFloat(length), height: CGFloat(thickness), length: CGFloat(z.upperBound - z.lowerBound), chamferRadius: 0)
        let mid = (a + b) / 2
        let node = add(box, material: material, at: [mid.x, mid.y, (z.lowerBound + z.upperBound) / 2])
        node.eulerAngles.z = atan2(b.y - a.y, b.x - a.x)
    }

    func screen(_ variant: Int, _ tint: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = StationTextures.screen(variant: variant, tint: tint)
        material.emission.contents = StationTextures.screen(variant: variant, tint: tint)
        return material
    }

    func tile(_ material: SCNMaterial, u: Float, v: Float) {
        for property in [material.diffuse, material.roughness, material.normal] {
            property.contentsTransform = SCNMatrix4MakeScale(max(u, 0.5), max(v, 0.5), 1)
            property.wrapS = .repeat
            property.wrapT = .repeat
        }
    }

    func pbr(texture: UIImage? = nil, normal: UIImage? = nil, color: UIColor = .white, roughness: CGFloat, metal: CGFloat) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = texture ?? color
        material.diffuse.wrapS = .repeat
        material.diffuse.wrapT = .repeat
        // Mipmaps: verhindert Flimmern der detailreichen Texturen in der Ferne
        material.diffuse.mipFilter = .linear
        if let normal {
            material.normal.contents = normal
            material.normal.intensity = 0.7
            material.normal.wrapS = .repeat
            material.normal.wrapT = .repeat
            material.normal.mipFilter = .linear
        }
        material.roughness.contents = roughness
        material.metalness.contents = metal
        return material
    }

    func emissive(_ color: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = color
        material.emission.contents = color
        return material
    }
}
