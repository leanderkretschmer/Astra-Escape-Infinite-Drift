import SceneKit
import UIKit
import simd
import AstraCore

/// Erzeugt alle Escape-Modelle prozedural (keine Asset-Dateien nötig) und cached sie.
/// Geometrien werden zwischen Klonen geteilt ⇒ wenig Speicher, schnelles Pooling.
@MainActor
final class MeshLibrary {
    private var prototypes: [String: SCNNode] = [:]

    func makeNode(for kind: ObstacleKind, variant: Int) -> SCNNode {
        let key = "\(kind.rawValue)#\(variant)"
        if let prototype = prototypes[key] {
            return prototype.clone()
        }
        let prototype: SCNNode
        switch kind {
        case .asteroidSmall: prototype = Self.asteroid(seed: UInt64(variant) + 1, large: false)
        case .asteroidLarge: prototype = Self.asteroid(seed: UInt64(variant) + 101, large: true)
        case .debris: prototype = Self.debris(variant: variant)
        case .wreck: prototype = Self.wreck(variant: variant)
        }
        prototypes[key] = prototype
        return prototype.clone()
    }

    func makeNode(for kind: CollectibleKind) -> SCNNode {
        let key: String
        switch kind {
        case .credit: key = "credit"
        case .scrap: key = "scrap"
        case .powerUp(let p): key = "power-\(p.rawValue)"
        }
        if let prototype = prototypes[key] {
            return prototype.clone()
        }
        let prototype: SCNNode
        switch kind {
        case .credit: prototype = Self.credit()
        case .scrap: prototype = Self.scrap()
        case .powerUp(let p): prototype = Self.powerUp(p)
        }
        prototypes[key] = prototype
        return prototype.clone()
    }

    // MARK: - Asteroiden: verformte Icosphere mit Flat-Shading (Low-Poly-Look)

    static func asteroid(seed: UInt64, large: Bool) -> SCNNode {
        var rng = SplitMix64(seed: seed &* 7919)
        var (vertices, faces) = icosphere(subdivisions: 2)

        // Beulen und Krater als Summe gerichteter Verformungen
        let bumps: [(SIMD3<Float>, Float, Float)] = (0..<9).map { i in
            let dir = simd_normalize(SIMD3<Float>(
                Float.random(in: -1...1, using: &rng),
                Float.random(in: -1...1, using: &rng),
                Float.random(in: -1...1, using: &rng)
            ) + 0.0001)
            let crater = i % 3 == 0
            let amplitude = crater ? -Float.random(in: 0.12...0.22, using: &rng) : Float.random(in: 0.06...0.18, using: &rng)
            let sharpness = Float.random(in: 3...9, using: &rng)
            return (dir, amplitude, sharpness)
        }
        let squash = SIMD3<Float>(
            Float.random(in: 0.85...1.1, using: &rng),
            Float.random(in: 0.75...1.0, using: &rng),
            Float.random(in: 0.85...1.15, using: &rng)
        )
        for i in vertices.indices {
            let v = vertices[i]
            var r: Float = 1
            for (dir, amplitude, sharpness) in bumps {
                r += amplitude * pow(max(0, simd_dot(v, dir)), sharpness)
            }
            r += Float.random(in: -0.035...0.035, using: &rng)
            vertices[i] = v * r * squash
        }

        let geometry = flatShadedGeometry(vertices: vertices, faces: faces)
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        let tone = Float.random(in: 0.28...0.42, using: &rng)
        material.diffuse.contents = large
            ? UIColor(red: CGFloat(tone + 0.08), green: CGFloat(tone), blue: CGFloat(tone - 0.05), alpha: 1)
            : UIColor(red: CGFloat(tone), green: CGFloat(tone), blue: CGFloat(tone + 0.03), alpha: 1)
        material.roughness.contents = 0.92
        material.metalness.contents = 0.05
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    static func icosphere(subdivisions: Int) -> ([SIMD3<Float>], [SIMD3<Int>]) {
        let t: Float = (1 + sqrt(5)) / 2
        var vertices: [SIMD3<Float>] = [
            [-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0],
            [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t],
            [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1],
        ].map { simd_normalize($0) }
        var faces: [SIMD3<Int>] = [
            [0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11],
            [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
            [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
            [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
        ]
        for _ in 0..<subdivisions {
            var cache: [Int: Int] = [:]
            func midpoint(_ a: Int, _ b: Int) -> Int {
                let key = min(a, b) << 16 | max(a, b)
                if let index = cache[key] { return index }
                vertices.append(simd_normalize((vertices[a] + vertices[b]) * 0.5))
                cache[key] = vertices.count - 1
                return vertices.count - 1
            }
            faces = faces.flatMap { f -> [SIMD3<Int>] in
                let a = midpoint(f.x, f.y), b = midpoint(f.y, f.z), c = midpoint(f.z, f.x)
                return [[f.x, a, c], [f.y, b, a], [f.z, c, b], [a, b, c]]
            }
        }
        return (vertices, faces)
    }

    static func flatShadedGeometry(vertices: [SIMD3<Float>], faces: [SIMD3<Int>]) -> SCNGeometry {
        var positions: [SCNVector3] = []
        var normals: [SCNVector3] = []
        positions.reserveCapacity(faces.count * 3)
        normals.reserveCapacity(faces.count * 3)
        for f in faces {
            let a = vertices[f.x], b = vertices[f.y], c = vertices[f.z]
            let n = simd_normalize(simd_cross(b - a, c - a))
            for p in [a, b, c] {
                positions.append(SCNVector3(p))
                normals.append(SCNVector3(n))
            }
        }
        let indices = (0..<Int32(positions.count)).map { $0 }
        return SCNGeometry(
            sources: [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
    }

    // MARK: - Trümmer

    static func hullMaterial(_ color: UIColor = UIColor(white: 0.55, alpha: 1), metal: CGFloat = 0.7) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.metalness.contents = metal
        material.roughness.contents = 0.45
        return material
    }

    static func emissive(_ color: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = color
        material.emission.contents = color
        return material
    }

    static func debris(variant: Int) -> SCNNode {
        let root = SCNNode()
        let panelColors = [UIColor(white: 0.6, alpha: 1), UIColor(red: 0.55, green: 0.5, blue: 0.42, alpha: 1)]
        let plate = SCNBox(width: 1.3, height: 0.12, length: 0.9, chamferRadius: 0.02)
        plate.materials = [hullMaterial(panelColors[variant % 2])]
        root.addChildNode(SCNNode(geometry: plate))

        switch variant % 4 {
        case 0:
            let strut = SCNCylinder(radius: 0.07, height: 1.4)
            strut.materials = [hullMaterial(UIColor(white: 0.35, alpha: 1))]
            let node = SCNNode(geometry: strut)
            node.eulerAngles = SCNVector3(0, 0, Float.pi / 2.6)
            node.position = SCNVector3(0.1, 0.15, 0.2)
            root.addChildNode(node)
        case 1:
            let box = SCNBox(width: 0.45, height: 0.4, length: 0.45, chamferRadius: 0.03)
            box.materials = [hullMaterial(UIColor(red: 0.8, green: 0.6, blue: 0.2, alpha: 1), metal: 0.4)]
            let node = SCNNode(geometry: box)
            node.position = SCNVector3(-0.3, 0.25, 0)
            root.addChildNode(node)
        case 2:
            let panel = SCNBox(width: 0.9, height: 0.04, length: 0.6, chamferRadius: 0)
            let solar = hullMaterial(UIColor(red: 0.1, green: 0.18, blue: 0.4, alpha: 1), metal: 0.9)
            solar.roughness.contents = 0.2
            panel.materials = [solar]
            let node = SCNNode(geometry: panel)
            node.position = SCNVector3(0.5, 0.2, -0.1)
            node.eulerAngles = SCNVector3(0.4, 0.3, 0.6)
            root.addChildNode(node)
        default:
            let pipe = SCNTube(innerRadius: 0.15, outerRadius: 0.2, height: 1.1)
            pipe.materials = [hullMaterial(UIColor(white: 0.45, alpha: 1))]
            let node = SCNNode(geometry: pipe)
            node.eulerAngles = SCNVector3(Float.pi / 2, 0, 0.3)
            node.position = SCNVector3(0, 0.2, 0)
            root.addChildNode(node)
        }
        return root
    }

    // MARK: - Wrack (Länge 6 m entlang Z, Kollision siehe ObstacleSpawner)

    static func wreck(variant: Int) -> SCNNode {
        let root = SCNNode()
        let hullColor = variant == 0
            ? UIColor(white: 0.62, alpha: 1)
            : UIColor(red: 0.55, green: 0.58, blue: 0.62, alpha: 1)

        let hull = SCNCylinder(radius: 0.95, height: 4.6)
        hull.radialSegmentCount = 10
        hull.materials = [hullMaterial(hullColor)]
        let hullNode = SCNNode(geometry: hull)
        hullNode.eulerAngles.x = .pi / 2
        root.addChildNode(hullNode)

        // Cockpit-Spitze Richtung Spieler (+Z)
        let nose = SCNCone(topRadius: 0.25, bottomRadius: 0.95, height: 1.3)
        nose.radialSegmentCount = 10
        nose.materials = [hullMaterial(hullColor)]
        let noseNode = SCNNode(geometry: nose)
        noseNode.eulerAngles.x = .pi / 2
        noseNode.position.z = 2.95
        root.addChildNode(noseNode)

        let window = SCNBox(width: 0.7, height: 0.18, length: 0.3, chamferRadius: 0.05)
        window.materials = [emissive(UIColor(red: 0.2, green: 0.5, blue: 0.7, alpha: 1))]
        let windowNode = SCNNode(geometry: window)
        windowNode.position = SCNVector3(0, 0.62, 2.55)
        windowNode.eulerAngles.x = -0.45
        root.addChildNode(windowNode)

        // Abgerissener Flügel
        let wing = SCNBox(width: 2.4, height: 0.12, length: 1.6, chamferRadius: 0.02)
        wing.materials = [hullMaterial(hullColor.withAlphaComponent(1))]
        let wingNode = SCNNode(geometry: wing)
        wingNode.position = SCNVector3(variant == 0 ? 1.7 : -1.7, -0.2, -0.6)
        wingNode.eulerAngles.z = variant == 0 ? -0.25 : 0.25
        root.addChildNode(wingNode)

        // Glühende Bruchkante am Heck
        let breach = SCNTorus(ringRadius: 0.8, pipeRadius: 0.12)
        breach.materials = [emissive(UIColor(red: 1.0, green: 0.42, blue: 0.12, alpha: 1))]
        let breachNode = SCNNode(geometry: breach)
        breachNode.eulerAngles.x = .pi / 2
        breachNode.position.z = -2.3
        root.addChildNode(breachNode)

        // Blinkendes Positionslicht
        let beacon = SCNSphere(radius: 0.12)
        beacon.materials = [emissive(.red)]
        let beaconNode = SCNNode(geometry: beacon)
        beaconNode.position = SCNVector3(0, 0.98, 0.5)
        beaconNode.runAction(.repeatForever(.sequence([
            .fadeOpacity(to: 0.1, duration: 0.5),
            .fadeOpacity(to: 1, duration: 0.1),
        ])))
        root.addChildNode(beaconNode)
        return root
    }

    // MARK: - Sammelobjekte

    static func credit() -> SCNNode {
        let coin = SCNCylinder(radius: 0.32, height: 0.07)
        coin.radialSegmentCount = 12
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = UIColor(red: 1.0, green: 0.78, blue: 0.28, alpha: 1)
        material.emission.contents = UIColor(red: 0.55, green: 0.38, blue: 0.05, alpha: 1)
        material.metalness.contents = 1.0
        material.roughness.contents = 0.25
        coin.materials = [material]
        let node = SCNNode(geometry: coin)
        node.eulerAngles.x = .pi / 2
        let pivot = SCNNode()
        pivot.addChildNode(node)
        pivot.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 1.6)))
        return pivot
    }

    static func scrap() -> SCNNode {
        let gear = SCNTorus(ringRadius: 0.28, pipeRadius: 0.09)
        gear.ringSegmentCount = 8
        gear.pipeSegmentCount = 4
        gear.materials = [hullMaterial(UIColor(red: 0.85, green: 0.55, blue: 0.38, alpha: 1), metal: 0.9)]
        let node = SCNNode(geometry: gear)
        node.runAction(.repeatForever(.rotateBy(x: .pi, y: .pi * 2, z: 0, duration: 2.2)))
        return node
    }

    static func powerUp(_ kind: PowerUpKind) -> SCNNode {
        let color = UIColor(Theme.color(for: kind))
        let core = SCNSphere(radius: 0.32)
        core.segmentCount = 16
        core.materials = [emissive(color)]
        let root = SCNNode(geometry: core)

        let ring = SCNTorus(ringRadius: 0.6, pipeRadius: 0.04)
        ring.materials = [emissive(color.withAlphaComponent(0.8))]
        let ringNode = SCNNode(geometry: ring)
        ringNode.eulerAngles.x = .pi / 2
        root.addChildNode(ringNode)
        ringNode.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: .pi, duration: 2)))

        root.runAction(.repeatForever(.sequence([
            .scale(to: 1.15, duration: 0.5),
            .scale(to: 1.0, duration: 0.5),
        ])))
        return root
    }
}

extension SCNVector3 {
    init(_ v: SIMD3<Float>) {
        self.init(v.x, v.y, v.z)
    }
}
