import SceneKit
import UIKit
import simd
import AstraCore

/// Erzeugt alle Escape-Modelle prozedural (Geometrie im Code, Oberflächen aus KI-generierten
/// Texturen mit prozeduralem Fallback) und cached sie.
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

    private var warningShells: [String: SCNNode] = [:]

    /// Leuchtende Warn-Hülle für ein Hindernis: gleiche Geometrie (flache Kopie, teilt die
    /// Vertexdaten), aber additives oranges Fresnel-Material. Wird vom Renderer als Kind-Knoten
    /// eingeblendet, wenn das Hindernis auf Kollisionskurs ist.
    func makeWarningShell(for kind: ObstacleKind, variant: Int) -> SCNNode {
        let key = "\(kind.rawValue)#\(variant)"
        if let shell = warningShells[key] {
            return shell.clone()
        }
        let source = prototypes[key] ?? {
            _ = makeNode(for: kind, variant: variant)
            return prototypes[key]!
        }()
        let shell = source.clone()
        let material = Self.warningMaterial
        shell.enumerateHierarchy { node, _ in
            node.removeAllActions()
            node.particleSystems?.forEach { node.removeParticleSystem($0) }
            if let geometry = node.geometry?.copy() as? SCNGeometry {
                geometry.materials = [material]
                node.geometry = geometry
            }
        }
        shell.simdScale = SIMD3(repeating: 1.06)
        shell.renderingOrder = 10
        warningShells[key] = shell
        return shell.clone()
    }

    static let warningMaterial: SCNMaterial = {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor(red: 1.0, green: 0.42, blue: 0.12, alpha: 1)
        material.blendMode = .add
        material.writesToDepthBuffer = false
        material.isDoubleSided = false
        material.shaderModifiers = [
            .fragment: """
            float rim = 1.0 - abs(dot(normalize(_surface.normal), normalize(_surface.view)));
            _output.color.rgb *= (0.18 + pow(rim, 2.2) * 1.9);
            """,
        ]
        return material
    }()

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

        let geometry = flatShadedGeometry(vertices: vertices, faces: faces, uvScale: 0.55)
        // Tönung pro Variante: große Brocken warm-bräunlich, kleine kühl-violett
        let tone = CGFloat(Float.random(in: 0.0...1.0, using: &rng))
        let tint = large
            ? UIColor(red: 1.0, green: 0.86 + tone * 0.06, blue: 0.74 + tone * 0.06, alpha: 1)
            : UIColor(red: 0.86 + tone * 0.06, green: 0.84 + tone * 0.04, blue: 0.98, alpha: 1)
        geometry.materials = [rockMaterial(tint: tint)]
        return SCNNode(geometry: geometry)
    }

    /// Gestein: KI-Albedo + abgeleitete Normal-Map, Box-Projektion über die Flächen-UVs.
    /// Ein kräftiger, kühler Randschein hält die Silhouette vor dem Nebel lesbar.
    static func rockMaterial(tint: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        if let albedo = Textures.rockAlbedo {
            material.diffuse.contents = albedo
            material.multiply.contents = tint
            material.normal.contents = Textures.rockNormal
            material.normal.intensity = 0.8
        } else {
            material.diffuse.contents = UIColor(white: 0.38, alpha: 1)
            material.multiply.contents = tint
        }
        for property in [material.diffuse, material.normal] {
            property.wrapS = .repeat
            property.wrapT = .repeat
            property.mipFilter = .linear
        }
        material.roughness.contents = 0.9
        material.metalness.contents = 0.04
        material.shaderModifiers = [.fragment: rimShader]
        return material
    }

    /// Gemeinsamer Randschein für Hindernisse (gleicher Quelltext ⇒ ein Shader-Programm).
    static let rimShader = """
    float rim = 1.0 - saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
    _output.color.rgb += float3(0.55, 0.45, 1.0) * pow(rim, 3.0) * 0.35;
    """

    /// Geladene Texturen (einmalig, geteilt). Fehlt eine Datei, bleibt der Eintrag nil.
    enum Textures {
        static let rockAlbedo = BundledTexture.image("asteroid_albedo")
        static let rockNormal = BundledTexture.image("asteroid_normal")
        static let hullAlbedo = BundledTexture.image("hull_albedo")
        static let hullNormal = BundledTexture.image("hull_normal")
        static let coinFace = BundledTexture.image("coin_face")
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

    /// Flat-Shading-Geometrie. Mit `uvScale` erhält jede Fläche Box-Projektions-UVs
    /// (Projektion entlang der dominanten Normalenachse) plus passende Tangenten, damit
    /// Albedo- und Normal-Map ohne Verzerrung auf der Low-Poly-Form liegen. Die harten
    /// Flächenkanten kaschieren die Projektionswechsel.
    static func flatShadedGeometry(vertices: [SIMD3<Float>], faces: [SIMD3<Int>], uvScale: Float? = nil) -> SCNGeometry {
        var positions: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var uvs: [SIMD2<Float>] = []
        var tangents: [SIMD3<Float>] = []
        positions.reserveCapacity(faces.count * 3)
        normals.reserveCapacity(faces.count * 3)
        for f in faces {
            let a = vertices[f.x], b = vertices[f.y], c = vertices[f.z]
            let n = simd_normalize(simd_cross(b - a, c - a))
            // Projektionsebene wählen: U/V-Achsen orthogonal zur dominanten Normalenachse
            let an = abs(n)
            let uAxis: SIMD3<Float>, vAxis: SIMD3<Float>
            if an.x >= an.y && an.x >= an.z {
                uAxis = [0, 0, n.x > 0 ? -1 : 1]; vAxis = [0, 1, 0]
            } else if an.y >= an.z {
                uAxis = [1, 0, 0]; vAxis = [0, 0, n.y > 0 ? -1 : 1]
            } else {
                uAxis = [n.z > 0 ? 1 : -1, 0, 0]; vAxis = [0, 1, 0]
            }
            // Tangente in die Flächenebene projizieren (Normal-Map-Basis)
            let tangent = simd_normalize(uAxis - n * simd_dot(uAxis, n))
            for p in [a, b, c] {
                positions.append(SCNVector3(p))
                normals.append(SCNVector3(n))
                if let uvScale {
                    uvs.append(SIMD2(simd_dot(p, uAxis), -simd_dot(p, vAxis)) * uvScale)
                    tangents.append(tangent)
                }
            }
        }
        let indices = (0..<Int32(positions.count)).map { $0 }
        var sources = [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals)]
        if uvScale != nil {
            sources.append(floatSource(uvs.flatMap { [$0.x, $0.y] }, semantic: .texcoord, components: 2))
            sources.append(floatSource(tangents.flatMap { [$0.x, $0.y, $0.z] }, semantic: .tangent, components: 3))
        }
        return SCNGeometry(
            sources: sources,
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
    }

    /// Geometriequelle aus dicht gepackten Float-Komponenten.
    private static func floatSource(_ values: [Float], semantic: SCNGeometrySource.Semantic, components: Int) -> SCNGeometrySource {
        SCNGeometrySource(
            data: values.withUnsafeBufferPointer { Data(buffer: $0) },
            semantic: semantic, vectorCount: values.count / components, usesFloatComponents: true,
            componentsPerVector: components, bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0, dataStride: MemoryLayout<Float>.size * components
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

    /// Raumschiff-Rumpf mit KI-Paneeltextur (kachelbar) und Normal-Map, eingefärbt per `multiply`.
    /// `tiles` = Wiederholungen der Textur über die UV-Fläche der Geometrie.
    static func panelMaterial(_ tint: UIColor = .white, metal: CGFloat = 0.55, tiles: (Float, Float) = (1, 1)) -> SCNMaterial {
        let material = hullMaterial(tint, metal: metal)
        guard let albedo = Textures.hullAlbedo else { return material }
        material.diffuse.contents = albedo
        material.multiply.contents = tint
        material.normal.contents = Textures.hullNormal
        material.normal.intensity = 0.7
        for property in [material.diffuse, material.normal] {
            property.contentsTransform = SCNMatrix4MakeScale(tiles.0, tiles.1, 1)
            property.wrapS = .repeat
            property.wrapT = .repeat
            property.mipFilter = .linear
        }
        material.roughness.contents = 0.5
        material.shaderModifiers = [.fragment: rimShader]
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
        let panelColors = [UIColor(white: 0.9, alpha: 1), UIColor(red: 0.95, green: 0.82, blue: 0.72, alpha: 1)]
        let plate = SCNBox(width: 1.3, height: 0.12, length: 0.9, chamferRadius: 0.02)
        plate.materials = [panelMaterial(panelColors[variant % 2], metal: 0.45)]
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
            box.materials = [panelMaterial(UIColor(red: 1.0, green: 0.62, blue: 0.25, alpha: 1), metal: 0.3)]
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
            pipe.materials = [panelMaterial(UIColor(white: 0.7, alpha: 1), tiles: (2, 1))]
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
            ? UIColor(white: 0.92, alpha: 1)
            : UIColor(red: 0.82, green: 0.86, blue: 0.95, alpha: 1)

        let hull = SCNCylinder(radius: 0.95, height: 4.6)
        hull.radialSegmentCount = 10
        hull.materials = [panelMaterial(hullColor, metal: 0.5, tiles: (3, 2.5))]
        let hullNode = SCNNode(geometry: hull)
        hullNode.eulerAngles.x = .pi / 2
        root.addChildNode(hullNode)

        // Cockpit-Spitze Richtung Spieler (+Z)
        let nose = SCNCone(topRadius: 0.25, bottomRadius: 0.95, height: 1.3)
        nose.radialSegmentCount = 10
        nose.materials = [panelMaterial(hullColor, metal: 0.5, tiles: (3, 1))]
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
        wing.materials = [panelMaterial(hullColor, metal: 0.5, tiles: (2, 1.4))]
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
        coin.radialSegmentCount = 24
        let gold = UIColor(red: 1.0, green: 0.78, blue: 0.28, alpha: 1)
        // Rand: poliertes Gold
        let rim = SCNMaterial()
        rim.lightingModel = .physicallyBased
        rim.diffuse.contents = gold
        rim.emission.contents = UIColor(red: 0.55, green: 0.38, blue: 0.05, alpha: 1)
        rim.metalness.contents = 1.0
        rim.roughness.contents = 0.25
        // Prägung: KI-generiertes Münzbild auf beiden Deckflächen, leicht selbstleuchtend
        let face = SCNMaterial()
        face.lightingModel = .physicallyBased
        face.diffuse.contents = Textures.coinFace ?? gold
        face.emission.contents = Textures.coinFace ?? rim.emission.contents
        face.emission.intensity = 0.55
        face.diffuse.mipFilter = .linear
        face.metalness.contents = 0.85
        face.roughness.contents = 0.3
        coin.materials = [rim, face, face]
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
        gear.materials = [panelMaterial(UIColor(red: 1.0, green: 0.62, blue: 0.42, alpha: 1), metal: 0.9, tiles: (3, 1))]
        let node = SCNNode(geometry: gear)
        node.runAction(.repeatForever(.rotateBy(x: .pi, y: .pi * 2, z: 0, duration: 2.2)))
        return node
    }

    static func powerUp(_ kind: PowerUpKind) -> SCNNode {
        let color = UIColor(Theme.color(for: kind))
        // Gläserner Hologramm-Kern: innen fast transparent, Fresnel-Rand in Effektfarbe
        let core = SCNSphere(radius: 0.34)
        core.segmentCount = 24
        let glass = SCNMaterial()
        glass.lightingModel = .constant
        glass.diffuse.contents = color
        glass.blendMode = .add
        glass.writesToDepthBuffer = false
        glass.shaderModifiers = [
            .fragment: """
            float facing = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
            float edge = pow(1.0 - facing, 2.0);
            _output.color = float4(_output.color.rgb * (0.12 + edge * 1.4), 0.0);
            """,
        ]
        core.materials = [glass]
        let root = SCNNode(geometry: core)

        // Symbol als Hologramm-Billboard (SF Symbol, additiv, mit Scanlines)
        let icon = SCNPlane(width: 0.5, height: 0.5)
        let iconMaterial = SCNMaterial()
        iconMaterial.lightingModel = .constant
        iconMaterial.diffuse.contents = hologramIcon(Theme.symbol(for: kind), color: color)
        iconMaterial.blendMode = .add
        iconMaterial.writesToDepthBuffer = false
        iconMaterial.isDoubleSided = true
        icon.materials = [iconMaterial]
        let iconNode = SCNNode(geometry: icon)
        iconNode.constraints = [SCNBillboardConstraint()]
        iconNode.renderingOrder = 10
        root.addChildNode(iconNode)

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

extension MeshLibrary {
    /// Rendert ein SF Symbol als leuchtendes Hologramm-Icon (Glow + Scanlines).
    static func hologramIcon(_ symbol: String, color: UIColor) -> UIImage {
        let size: CGFloat = 128
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { ctx in
            let cg = ctx.cgContext
            UIColor.black.setFill()
            cg.fill(CGRect(x: 0, y: 0, width: size, height: size))
            let config = UIImage.SymbolConfiguration(pointSize: 64, weight: .bold)
            guard let glyph = UIImage(systemName: symbol, withConfiguration: config)?
                .withTintColor(color.withAlphaComponent(1), renderingMode: .alwaysOriginal) else { return }
            let rect = CGRect(x: (size - glyph.size.width) / 2, y: (size - glyph.size.height) / 2,
                              width: glyph.size.width, height: glyph.size.height)
            // Weicher Schein, dann das scharfe Symbol mit hellem Kern
            cg.setShadow(offset: .zero, blur: 14, color: color.cgColor)
            glyph.draw(in: rect, blendMode: .normal, alpha: 0.9)
            cg.setShadow(offset: .zero, blur: 0, color: nil)
            glyph.withTintColor(.white, renderingMode: .alwaysOriginal).draw(in: rect.insetBy(dx: 4, dy: 4),
                                                                             blendMode: .screen, alpha: 0.55)
            // Scanlines: jede dritte Zeile abdunkeln
            UIColor(white: 0, alpha: 0.45).setFill()
            for y in stride(from: CGFloat(0), to: size, by: 3) {
                cg.fill(CGRect(x: 0, y: y, width: size, height: 1))
            }
        }
    }
}

extension SCNVector3 {
    init(_ v: SIMD3<Float>) {
        self.init(v.x, v.y, v.z)
    }
}
