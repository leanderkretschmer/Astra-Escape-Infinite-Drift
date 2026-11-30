import AstraCore
import SceneKit
import UIKit
import simd

/// Außenansicht von Station Astra-7 für den Spacewalk: achteckiger Hauptkorridor (gleiche
/// Maße wie innen), Modul-Anbauten passend zu `ModuleRoom`, Solarflügel, Antenne und EVA-Luke oben.
///
/// Statische Teile werden direkt in Weltkoordinaten hinzugefügt und per `flattenedClone()`
/// zusammengefasst (verschachtelte Gruppen verrutschten dabei).
@MainActor
final class StationExteriorBuilder {
    /// Kategorie für Kamera-Kollision mit der Hülle.
    static let hullCategory = 1 << 5
    /// Achteck-Hülle: Mittelachse auf Höhe der Korridormitte.
    static let hullCenterY: Float = 1.9
    static let hullRadius: Float = 4.6
    static let hullHalfLength: Float = 12.4
    /// EVA-Luke oben auf der Hülle (über der inneren Wartungsluke).
    static let hatchPosition = SIMD3<Float>(0, hullCenterY + 4.25, 5.6)

    let layout: StationLayout
    private let staticRoot = SCNNode()
    let dynamicRoot = SCNNode()
    /// Kollisionsboxen (Achsen-parallel) für Module und Solarflügel.
    private(set) var boxes: [(min: SIMD3<Float>, max: SIMD3<Float>)] = []

    private lazy var hullWhite: SCNMaterial = {
        let m = pbr(color: UIColor(white: 0.82, alpha: 1), roughness: 0.55, metal: 0.25)
        m.diffuse.contents = Self.hullTexture
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(4, 3, 1)
        return m
    }()
    private lazy var trimDark = pbr(color: UIColor(red: 0.16, green: 0.19, blue: 0.21, alpha: 1), roughness: 0.4, metal: 0.7)
    private lazy var orange = pbr(color: UIColor(red: 0.85, green: 0.38, blue: 0.1, alpha: 1), roughness: 0.35, metal: 0.4)
    private lazy var gold = pbr(color: UIColor(red: 0.85, green: 0.65, blue: 0.3, alpha: 1), roughness: 0.3, metal: 0.9)
    private lazy var yellowRail = pbr(color: UIColor(red: 0.95, green: 0.65, blue: 0.2, alpha: 1), roughness: 0.3, metal: 0.6)

    init(layout: StationLayout) {
        self.layout = layout
    }

    func build() -> SCNNode {
        let root = SCNNode()
        buildHull()
        buildModules()
        buildSolarArrays()
        buildDetails()
        buildEVAChamber()
        let flat = staticRoot.flattenedClone()
        flat.enumerateHierarchy { node, _ in node.categoryBitMask = Self.hullCategory | 1 }
        root.addChildNode(flat)
        root.addChildNode(dynamicRoot)
        return root
    }

    // MARK: Hülle

    private func buildHull() {
        let y = Self.hullCenterY
        let hull = SCNCylinder(radius: CGFloat(Self.hullRadius), height: CGFloat(Self.hullHalfLength * 2))
        hull.radialSegmentCount = 8
        let node = add(hull, material: hullWhite, at: [0, y, 0])
        node.eulerAngles = SCNVector3(Float.pi / 2, Float.pi / 8, 0)

        // Verstärkungsringe alle 4 m (wie die Rippen innen)
        for z in stride(from: Float(-10), through: 10, by: 4) {
            let ring = SCNTube(innerRadius: CGFloat(Self.hullRadius - 0.05), outerRadius: CGFloat(Self.hullRadius + 0.12), height: 0.35)
            ring.radialSegmentCount = 8
            add(ring, material: trimDark, at: [0, y, z]).eulerAngles = SCNVector3(Float.pi / 2, Float.pi / 8, 0)
        }
        // Stirnseite Luftschleuse (−Z): Andockring
        let cap = SCNCylinder(radius: CGFloat(Self.hullRadius - 0.4), height: 0.5)
        cap.radialSegmentCount = 8
        add(cap, material: trimDark, at: [0, y, -Self.hullHalfLength - 0.2]).eulerAngles = SCNVector3(Float.pi / 2, Float.pi / 8, 0)
        let dock = SCNTube(innerRadius: 1.2, outerRadius: 1.7, height: 0.8)
        dock.radialSegmentCount = 32
        add(dock, material: orange, at: [0, 1.65, -Self.hullHalfLength - 0.6]).eulerAngles.x = .pi / 2
        // Heck (+Z): Panorama-Kuppel
        let back = SCNCylinder(radius: CGFloat(Self.hullRadius - 0.4), height: 0.4)
        back.radialSegmentCount = 8
        add(back, material: trimDark, at: [0, y, Self.hullHalfLength + 0.15]).eulerAngles = SCNVector3(Float.pi / 2, Float.pi / 8, 0)
        let dome = SCNSphere(radius: 2.2)
        dome.segmentCount = 24
        let glass = pbr(color: UIColor(red: 0.25, green: 0.45, blue: 0.6, alpha: 1), roughness: 0.05, metal: 0.9)
        glass.emission.contents = UIColor(red: 0.12, green: 0.1, blue: 0.06, alpha: 1)
        add(dome, material: glass, at: [0, 2.0, Self.hullHalfLength + 0.2]).scale = SCNVector3(1, 0.6, 0.45)

        // Fensterreihe (beleuchtete Bullaugen)
        let windowMat = emissive(UIColor(red: 1, green: 0.85, blue: 0.6, alpha: 1))
        for z in stride(from: Float(-9), through: 9, by: 2) {
            for side: Float in [-1, 1] where !(abs(z - 9.3) < 1.2 && side > 0) {
                let w = SCNCylinder(radius: 0.18, height: 0.1)
                w.radialSegmentCount = 12
                let angle = side * Float.pi / 4
                let p = SIMD3<Float>(sin(angle) * 4.27, y + cos(angle) * 4.27, z)
                add(w, material: windowMat, at: p).eulerAngles = SCNVector3(0, 0, -angle)
            }
        }
    }

    // MARK: Module (Anbauten an den Seiten)

    private func buildModules() {
        for room in ModuleRoom.all {
            let state = layout.state(room.id)
            let s = room.side
            let center = SIMD3<Float>(room.centerX + s * 0.15, 1.45, room.roomCenterZ)
            let size = SIMD3<Float>(5.3, 3.3, room.roomLength + 0.4)
            switch state {
            case .built:
                add(SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: 0.35),
                    material: hullWhite, at: center)
                // Akzentband in Modulfarbe + Fenster
                add(SCNBox(width: CGFloat(size.x + 0.04), height: 0.25, length: CGFloat(size.z + 0.04), chamferRadius: 0.1),
                    material: room.id == .reactor ? emissive(UIColor(red: 0.4, green: 0.85, blue: 1, alpha: 1)) : orange,
                    at: center + [0, 0.9, 0])
                for i in 0..<Int(room.roomLength / 1.5) {
                    let z = room.roomZ.lowerBound + 0.75 + Float(i) * 1.5
                    add(SCNBox(width: 0.06, height: 0.5, length: 0.7, chamferRadius: 0.08),
                        material: emissive(UIColor(red: 1, green: 0.85, blue: 0.6, alpha: 1)),
                        at: [s * (center.x * s + size.x / 2 + 0.01), 1.6, z])
                }
                if room.id == .observatory {
                    let dome = SCNSphere(radius: 1.5)
                    dome.segmentCount = 20
                    let glass = pbr(color: UIColor(red: 0.3, green: 0.5, blue: 0.7, alpha: 1), roughness: 0.05, metal: 0.9)
                    add(dome, material: glass, at: center + [0, 1.6, 0]).scale = SCNVector3(1, 0.55, 1)
                }
                if room.id == .hydroponics {
                    add(SCNBox(width: CGFloat(size.x - 1), height: 0.1, length: CGFloat(size.z - 1), chamferRadius: 0.05),
                        material: emissive(UIColor(red: 0.85, green: 0.45, blue: 1, alpha: 1)), at: center + [0, size.y / 2 + 0.02, 0])
                }
                if room.id == .hangar {
                    let ring = SCNTube(innerRadius: 0.75, outerRadius: 1.05, height: 0.3)
                    ring.radialSegmentCount = 24
                    add(ring, material: orange, at: [s * 9.55, 1.25, room.consoleZ]).eulerAngles.z = .pi / 2
                }
                boxes.append((center - size / 2, center + size / 2))
            case .locked, .constructing:
                // Leeres Baugerüst – zeigt, wo das Modul hinkommt
                let beam = state == .constructing ? yellowRail : trimDark
                let half = size / 2
                for dx: Float in [-1, 1] {
                    for dy: Float in [-1, 1] {
                        add(SCNBox(width: 0.12, height: 0.12, length: CGFloat(size.z), chamferRadius: 0), material: beam,
                            at: center + [dx * half.x, dy * half.y, 0])
                    }
                }
                for dz: Float in [-1, 0, 1] {
                    for dy: Float in [-1, 1] {
                        add(SCNBox(width: CGFloat(size.x), height: 0.1, length: 0.1, chamferRadius: 0), material: beam,
                            at: center + [0, dy * half.y, dz * half.z])
                    }
                    for dx: Float in [-1, 1] {
                        add(SCNBox(width: 0.1, height: CGFloat(size.y), length: 0.1, chamferRadius: 0), material: beam,
                            at: center + [dx * half.x, 0, dz * half.z])
                    }
                }
                if state == .constructing {
                    add(SCNBox(width: CGFloat(size.x * 0.6), height: CGFloat(size.y * 0.7), length: CGFloat(size.z * 0.5), chamferRadius: 0.2),
                        material: hullWhite, at: center + [-s * 0.8, -0.3, 0])
                }
            }
        }
    }

    // MARK: Solarflügel (oben, quer zur Station)

    private func buildSolarArrays() {
        let y = Self.hullCenterY + 4.9
        let z: Float = -3
        add(SCNCylinder(radius: 0.25, height: 0.9), material: trimDark, at: [0, y - 0.45, z])
        let truss = SCNBox(width: 30, height: 0.3, length: 0.3, chamferRadius: 0)
        add(truss, material: trimDark, at: [0, y, z])
        let panelMat = SCNMaterial()
        panelMat.lightingModel = .physicallyBased
        panelMat.diffuse.contents = Self.solarTexture
        panelMat.metalness.contents = 0.7
        panelMat.roughness.contents = 0.3
        panelMat.isDoubleSided = true
        for side: Float in [-1, 1] {
            for (i, x) in [Float(5.5), 10.5].enumerated() {
                let center = SIMD3<Float>(side * x, y, z)
                add(SCNBox(width: 4.6, height: 0.05, length: 3.2, chamferRadius: 0), material: panelMat, at: center)
                add(SCNBox(width: 4.7, height: 0.08, length: 0.08, chamferRadius: 0), material: gold, at: center + [0, 0, 1.62])
                add(SCNBox(width: 4.7, height: 0.08, length: 0.08, chamferRadius: 0), material: gold, at: center + [0, 0, -1.62])
                boxes.append((center - [2.35, 0.3, 1.65], center + [2.35, 0.3, 1.65]))
                _ = i
            }
        }
        boxes.append((SIMD3(-15, y - 0.3, z - 0.3), SIMD3(15, y + 0.3, z + 0.3)))
    }

    // MARK: Antenne, EVA-Luke, Haltegriffe

    private func buildDetails() {
        let top = Self.hullCenterY + 4.25
        // Antennenschüssel
        add(SCNCylinder(radius: 0.08, height: 1.6), material: trimDark, at: [0, top + 0.8, -9])
        let dish = SCNCone(topRadius: 1.1, bottomRadius: 0.1, height: 0.5)
        dish.radialSegmentCount = 24
        add(dish, material: pbr(color: UIColor(white: 0.9, alpha: 1), roughness: 0.4, metal: 0.3), at: [0, top + 1.7, -9])
            .eulerAngles = SCNVector3(0.5, 0, 0.3)

        // EVA-Luke
        let hatch = Self.hatchPosition
        let ring = SCNTube(innerRadius: 0.55, outerRadius: 0.8, height: 0.25)
        ring.radialSegmentCount = 24
        add(ring, material: orange, at: hatch + [0, 0.1, 0])
        let lid = SCNCylinder(radius: 0.55, height: 0.1)
        lid.radialSegmentCount = 24
        add(lid, material: trimDark, at: hatch + [0, 0.05, 0])
        let anchor = SCNCylinder(radius: 0.1, height: 0.5)
        add(anchor, material: yellowRail, at: hatch + [0.9, 0.25, 0])

        // Haltegriffe entlang der Oberseite
        for z in stride(from: Float(-8), through: 10, by: 3) {
            add(SCNBox(width: 0.06, height: 0.06, length: 1.0, chamferRadius: 0.02), material: yellowRail, at: [0.9, top + 0.12, z])
        }
    }

    // MARK: EVA-Schleuse (gleiche Weltkoordinaten wie innen, Außentür nach −X)

    private func buildEVAChamber() {
        let zr = EVAAirlock.chamberZ
        let z = EVAAirlock.doorZ
        let half = EVAAirlock.doorHalfWidth
        let doorH = EVAAirlock.doorHeight
        let x0: Float = -4.1, x1 = EVAAirlock.outerX - 0.1
        let center = SIMD3<Float>((x0 + x1) / 2, (EVAAirlock.height + 0.1) / 2 - 0.05, (zr.lowerBound + zr.upperBound) / 2)
        let size = SIMD3<Float>(x0 - x1, EVAAirlock.height + 0.3, zr.upperBound - zr.lowerBound + 0.3)
        // Kammerblock ohne Vorderseite: Decke, Boden, Seiten, Rückseite zur Hülle
        add(SCNBox(width: CGFloat(size.x), height: 0.15, length: CGFloat(size.z), chamferRadius: 0.05), material: hullWhite,
            at: center + [0, size.y / 2, 0])
        add(SCNBox(width: CGFloat(size.x), height: 0.15, length: CGFloat(size.z), chamferRadius: 0.05), material: hullWhite,
            at: center - [0, size.y / 2, 0])
        for dz: Float in [-1, 1] {
            add(SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: 0.15, chamferRadius: 0.05), material: hullWhite,
                at: center + [0, 0, dz * size.z / 2])
        }
        // Stirnseite mit Türöffnung
        let faceX = x1
        for piece in [(zr.lowerBound - 0.15)...(z - half), (z + half)...(zr.upperBound + 0.15)] {
            add(SCNBox(width: 0.15, height: CGFloat(size.y), length: CGFloat(piece.upperBound - piece.lowerBound), chamferRadius: 0.03),
                material: hullWhite, at: [faceX, center.y, (piece.lowerBound + piece.upperBound) / 2])
        }
        let lintelH = center.y + size.y / 2 - doorH
        add(SCNBox(width: 0.15, height: CGFloat(lintelH), length: CGFloat(half * 2), chamferRadius: 0.02), material: hullWhite,
            at: [faceX, doorH + lintelH / 2, z])
        // Orangefarbener Türrahmen + Warnlampe
        for dz: Float in [-1, 1] {
            add(SCNBox(width: 0.22, height: CGFloat(doorH), length: 0.12, chamferRadius: 0.02), material: orange,
                at: [faceX - 0.03, doorH / 2, z + dz * (half + 0.06)])
        }
        add(SCNBox(width: 0.22, height: 0.14, length: CGFloat(half * 2 + 0.24), chamferRadius: 0.02), material: orange,
            at: [faceX - 0.03, doorH + 0.07, z])
        add(SCNBox(width: 0.08, height: 0.08, length: 0.5, chamferRadius: 0.02),
            material: emissive(UIColor(red: 1, green: 0.25, blue: 0.15, alpha: 1)), at: [faceX - 0.1, doorH + 0.25, z])
        // Dunkles Kammerinneres mit rotem Notlicht
        add(SCNBox(width: 0.05, height: CGFloat(doorH), length: CGFloat(half * 2), chamferRadius: 0),
            material: emissive(UIColor(red: 0.16, green: 0.03, blue: 0.03, alpha: 1)), at: [x0 - 0.3, doorH / 2, z])
        // Haltegriff neben der Tür (Leinenanker)
        add(SCNCylinder(radius: 0.05, height: 0.9), material: yellowRail, at: [faceX - 0.12, 1.3, z + half + 0.35])
        boxes.append((center - size / 2, center + size / 2))
    }

    // MARK: Helfer

    @discardableResult
    private func add(_ geometry: SCNGeometry, material: SCNMaterial, at position: SIMD3<Float>) -> SCNNode {
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.simdPosition = position
        staticRoot.addChildNode(node)
        return node
    }

    private func pbr(color: UIColor, roughness: CGFloat, metal: CGFloat) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.roughness.contents = roughness
        material.metalness.contents = metal
        return material
    }

    private func emissive(_ color: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = color
        material.emission.contents = color
        return material
    }

    /// Helle Hüllenplatten mit Fugen und Nieten.
    static let hullTexture: UIImage = {
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        var rng = SplitMix64(seed: 41)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor(white: 0.78, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            for py in 0..<2 {
                for px in 0..<2 {
                    let r = CGRect(x: CGFloat(px) * 128, y: CGFloat(py) * 128, width: 128, height: 128).insetBy(dx: 2, dy: 2)
                    let shade = CGFloat.random(in: 0.9...1.05, using: &rng)
                    UIColor(white: 0.8 * shade, alpha: 1).setFill()
                    cg.fill(r)
                    UIColor(white: 0, alpha: 0.12).setStroke()
                    cg.setLineWidth(2)
                    cg.stroke(r.insetBy(dx: 8, dy: 8))
                }
            }
            UIColor(white: 0.35, alpha: 1).setFill()
            for i in 0..<16 {
                cg.fillEllipse(in: CGRect(x: CGFloat(i % 4) * 64 + 6, y: CGFloat(i / 4) * 64 + 6, width: 4, height: 4))
            }
        }
    }()

    /// Blaue Solarzellen im Raster.
    static let solarTexture: UIImage = {
        let size = CGSize(width: 256, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor(red: 0.05, green: 0.1, blue: 0.25, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            for y in 0..<8 {
                for x in 0..<8 {
                    let r = CGRect(x: CGFloat(x) * 32 + 1.5, y: CGFloat(y) * 32 + 1.5, width: 29, height: 29)
                    UIColor(red: 0.1, green: 0.2, blue: 0.45 + CGFloat((x + y) % 3) * 0.03, alpha: 1).setFill()
                    cg.fill(r)
                }
            }
        }
    }()
}
