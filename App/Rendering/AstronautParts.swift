import SceneKit
import UIKit
import simd

/// Materialien, prozedurale Texturen und Geometrie-Helfer für den Astronauten.
/// Alle Materialien sind statisch und werden von allen Rig-Instanzen geteilt.
@MainActor
enum AstronautParts {
    // MARK: - Farben

    static let orange = UIColor(red: 1.0, green: 0.48, blue: 0.15, alpha: 1)
    static let warmLight = UIColor(red: 1.0, green: 0.93, blue: 0.78, alpha: 1)

    // MARK: - Materialien (geteilt)

    /// Steppnaht-/Gewebestruktur des Anzugs als Normal-Map (KI-generiert, kachelbar).
    static let fabricNormal: UIImage? = BundledTexture.image("suit_fabric_normal")

    /// Hängt die Stoff-Normal-Map mit `tiles` Wiederholungen an ein Material.
    private static func applyFabric(_ material: SCNMaterial, tiles: Float, intensity: CGFloat) {
        guard let fabricNormal else { return }
        material.normal.contents = fabricNormal
        material.normal.intensity = intensity
        material.normal.contentsTransform = SCNMatrix4MakeScale(tiles, tiles, 1)
        material.normal.wrapS = .repeat
        material.normal.wrapT = .repeat
        material.normal.mipFilter = .linear
    }

    /// Weißer Anzugstoff / Hartschalen: dezente Steppnähte, leicht warmer Glanz.
    static let suit: SCNMaterial = {
        let material = MeshLibrary.hullMaterial(UIColor(white: 0.95, alpha: 1), metal: 0.02)
        material.roughness.contents = 0.55
        applyFabric(material, tiles: 2, intensity: 0.45)
        return material
    }()

    /// Hellgrauer Stoff für Gelenke, Bauch, Ärmel: kräftigere Gewebestruktur.
    static let fabric: SCNMaterial = {
        let material = MeshLibrary.hullMaterial(UIColor(white: 0.76, alpha: 1), metal: 0)
        material.roughness.contents = 0.85
        applyFabric(material, tiles: 4, intensity: 0.9)
        return material
    }()

    static let accent: SCNMaterial = {
        let material = MeshLibrary.hullMaterial(orange, metal: 0.15)
        material.roughness.contents = 0.45
        return material
    }()

    /// Dunkles Metall: Jetpack-Gehäuse, Gürtel, Sohlen.
    static let gunmetal: SCNMaterial = {
        let material = MeshLibrary.hullMaterial(UIColor(white: 0.2, alpha: 1), metal: 0.55)
        material.roughness.contents = 0.42
        return material
    }()

    /// Helles, poliertes Metall: Helmring, Schnalle, Düsen.
    static let chrome: SCNMaterial = {
        let material = MeshLibrary.hullMaterial(UIColor(white: 0.66, alpha: 1), metal: 0.9)
        material.roughness.contents = 0.28
        return material
    }()

    static let gloves: SCNMaterial = {
        let material = MeshLibrary.hullMaterial(UIColor(white: 0.3, alpha: 1), metal: 0.05)
        material.roughness.contents = 0.8
        return material
    }()

    static let hose: SCNMaterial = {
        let material = MeshLibrary.hullMaterial(UIColor(white: 0.5, alpha: 1), metal: 0.35)
        material.roughness.contents = 0.55
        return material
    }()

    static let lampGlow = MeshLibrary.emissive(warmLight)
    static let nozzleGlow = MeshLibrary.emissive(UIColor(red: 1.0, green: 0.55, blue: 0.18, alpha: 1))
    static let beacon = MeshLibrary.emissive(UIColor(red: 1.0, green: 0.28, blue: 0.1, alpha: 1))

    /// Dunkel spiegelndes Visier: Blinn + Reflexions-Textur mit Fresnel-Abfall,
    /// zusätzlich ein leichter Rand-Glanz per Shader-Modifier.
    static let visor: SCNMaterial = {
        let material = SCNMaterial()
        material.lightingModel = .blinn
        material.diffuse.contents = UIColor(red: 0.03, green: 0.04, blue: 0.06, alpha: 1)
        material.specular.contents = UIColor(white: 1, alpha: 1)
        material.shininess = 90
        // Spiegelt den Nebelhimmel (gleiches Panorama wie der Escape-Hintergrund)
        material.reflective.contents = visorSky
        material.reflective.intensity = 1.0
        material.fresnelExponent = 1.4
        material.shaderModifiers = [
            .fragment: """
            float rim = 1.0 - saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
            _output.color.rgb += pow(rim, 3.0) * float3(1.0, 0.62, 0.3) * 0.35;
            """,
        ]
        return material
    }()

    static let chestPanel: SCNMaterial = texturedMaterial(chestPanelImage(lit: false), emission: chestPanelImage(lit: true))
    static let packPanel: SCNMaterial = texturedMaterial(packPanelImage(lit: false), emission: packPanelImage(lit: true))
    static let tank: SCNMaterial = {
        let material = texturedMaterial(tankImage, emission: nil)
        material.metalness.contents = 0.25
        material.roughness.contents = 0.35
        return material
    }()
    static let patch: SCNMaterial = texturedMaterial(patchImage, emission: nil)

    private static func texturedMaterial(_ image: UIImage, emission: UIImage?) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = image
        material.metalness.contents = 0.1
        material.roughness.contents = 0.55
        if let emission {
            material.emission.contents = emission
            material.emission.intensity = 1.6
        }
        return material
    }

    // MARK: - Prozedurale Texturen

    private static func render(_ size: CGSize, _ draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }
    }

    /// Visier-Spiegelbild: Nebelpanorama, aufgehellt und mit warmem Horizontglanz (Sonnenaufgang
    /// im Stil des App-Icons), damit die Reflexion auf dem kleinen Visier lesbar bleibt.
    /// Fallback ist der einfache Verlauf `visorReflection`.
    static let visorSky: UIImage = {
        guard let sky = BundledTexture.image("space_sky") else { return visorReflection }
        let size = CGSize(width: 512, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            sky.draw(in: CGRect(origin: .zero, size: size))
            let colors = [
                UIColor(white: 1, alpha: 0).cgColor,
                UIColor(red: 1.0, green: 0.55, blue: 0.35, alpha: 0.55).cgColor,
                UIColor(red: 1.0, green: 0.85, blue: 0.7, alpha: 0.8).cgColor,
                UIColor(red: 0.55, green: 0.2, blue: 0.5, alpha: 0.35).cgColor,
                UIColor(white: 0, alpha: 0).cgColor,
            ] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                      locations: [0.3, 0.46, 0.52, 0.6, 0.8])!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
    }()

    /// Spiegelbild der Umgebung im Visier: dunkler Himmel, heller Horizontstreifen, warmer Boden.
    static let visorReflection: UIImage = render(CGSize(width: 64, height: 128)) { ctx in
        let colors = [
            UIColor(red: 0.02, green: 0.03, blue: 0.08, alpha: 1).cgColor,
            UIColor(red: 0.12, green: 0.22, blue: 0.4, alpha: 1).cgColor,
            UIColor(red: 0.85, green: 0.9, blue: 1.0, alpha: 1).cgColor,
            UIColor(red: 0.5, green: 0.28, blue: 0.12, alpha: 1).cgColor,
            UIColor(red: 0.05, green: 0.03, blue: 0.02, alpha: 1).cgColor,
        ] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                  locations: [0, 0.4, 0.5, 0.56, 1])!
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 128), options: [])
    }

    /// Brust-Bedienpanel: dunkle Blende, kleiner Bildschirm, Taster und LEDs.
    private static func chestPanelImage(lit: Bool) -> UIImage {
        render(CGSize(width: 160, height: 96)) { ctx in
            ctx.setFillColor(UIColor(white: lit ? 0 : 0.17, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 96))
            if !lit {
                ctx.setStrokeColor(UIColor(white: 0.45, alpha: 1).cgColor)
                ctx.setLineWidth(3)
                ctx.stroke(CGRect(x: 3, y: 3, width: 154, height: 90))
            }
            // Bildschirm
            let screen = CGRect(x: 12, y: 14, width: 78, height: 44)
            ctx.setFillColor((lit ? UIColor(red: 0.0, green: 0.12, blue: 0.16, alpha: 1)
                                  : UIColor(red: 0.04, green: 0.1, blue: 0.13, alpha: 1)).cgColor)
            ctx.fill(screen)
            ctx.setStrokeColor(UIColor(red: 0.3, green: 0.9, blue: 1.0, alpha: 1).cgColor)
            ctx.setLineWidth(2)
            ctx.move(to: CGPoint(x: 16, y: 44))
            for i in 0...9 {
                let x = 16 + CGFloat(i) * 7.6
                let y = 36 + sin(CGFloat(i) * 1.3) * 10
                ctx.addLine(to: CGPoint(x: x, y: y))
            }
            ctx.strokePath()
            ctx.setFillColor(UIColor(red: 0.3, green: 0.9, blue: 1.0, alpha: 1).cgColor)
            for i in 0..<4 {
                ctx.fill(CGRect(x: 16 + CGFloat(i) * 9, y: 50, width: 6, height: 4))
            }
            // LED-Reihe
            let leds: [UIColor] = [
                UIColor(red: 0.3, green: 1.0, blue: 0.45, alpha: 1),
                UIColor(red: 0.3, green: 1.0, blue: 0.45, alpha: 1),
                UIColor(red: 1.0, green: 0.7, blue: 0.15, alpha: 1),
                UIColor(red: 1.0, green: 0.25, blue: 0.15, alpha: 1),
            ]
            for (i, color) in leds.enumerated() {
                let rect = CGRect(x: 102 + CGFloat(i % 2) * 24, y: 14 + CGFloat(i / 2) * 22, width: 14, height: 14)
                ctx.setFillColor(color.cgColor)
                ctx.fillEllipse(in: rect)
            }
            // Taster (nur unbeleuchtet sichtbar)
            if !lit {
                ctx.setFillColor(UIColor(white: 0.62, alpha: 1).cgColor)
                for i in 0..<5 {
                    ctx.fill(CGRect(x: 12 + CGFloat(i) * 16, y: 68, width: 11, height: 14))
                }
                ctx.setFillColor(orange.cgColor)
                ctx.fill(CGRect(x: 100, y: 64, width: 46, height: 20))
            }
        }
    }

    /// Rückwand des Jetpacks: Paneelfugen, Missionsstreifen, Lüftungsschlitze, Status-LEDs, Warnstreifen.
    private static func packPanelImage(lit: Bool) -> UIImage {
        render(CGSize(width: 256, height: 320)) { ctx in
            let size = CGSize(width: 256, height: 320)
            ctx.setFillColor(UIColor(white: lit ? 0 : 0.86, alpha: 1).cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))

            if !lit {
                // Missionsstreifen
                ctx.setFillColor(orange.cgColor)
                ctx.fill(CGRect(x: 0, y: 26, width: 256, height: 30))
                ctx.setFillColor(UIColor(white: 0.25, alpha: 1).cgColor)
                ctx.fill(CGRect(x: 0, y: 60, width: 256, height: 6))
                let label = NSAttributedString(string: "AX-7  DRIFT", attributes: [
                    .font: UIFont.systemFont(ofSize: 20, weight: .heavy),
                    .foregroundColor: UIColor.white,
                ])
                UIGraphicsPushContext(ctx)
                label.draw(at: CGPoint(x: 18, y: 28))
                UIGraphicsPopContext()

                // Paneelfugen
                ctx.setStrokeColor(UIColor(white: 0.5, alpha: 1).cgColor)
                ctx.setLineWidth(3)
                ctx.stroke(CGRect(x: 8, y: 80, width: 240, height: 140))
                ctx.move(to: CGPoint(x: 128, y: 80)); ctx.addLine(to: CGPoint(x: 128, y: 220))
                ctx.strokePath()

                // Lüftungsschlitze links
                ctx.setFillColor(UIColor(white: 0.22, alpha: 1).cgColor)
                for i in 0..<7 {
                    let path = UIBezierPath(roundedRect: CGRect(x: 24, y: 96 + CGFloat(i) * 17, width: 88, height: 8),
                                            cornerRadius: 4)
                    ctx.addPath(path.cgPath)
                }
                ctx.fillPath()

                // Display-Rahmen + LED-Fassungen rechts
                ctx.setFillColor(UIColor(white: 0.18, alpha: 1).cgColor)
                ctx.fill(CGRect(x: 144, y: 96, width: 92, height: 50))
                for i in 0..<4 {
                    ctx.fillEllipse(in: CGRect(x: 144 + CGFloat(i) * 24, y: 164, width: 18, height: 18))
                }
                ctx.setFillColor(UIColor(white: 0.62, alpha: 1).cgColor)
                ctx.fill(CGRect(x: 144, y: 194, width: 92, height: 12))

                // Warnstreifen unten
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 8, y: 240, width: 240, height: 40))
                ctx.setFillColor(UIColor(white: 0.15, alpha: 1).cgColor)
                ctx.fill(CGRect(x: 8, y: 240, width: 240, height: 40))
                ctx.setFillColor(orange.cgColor)
                var x: CGFloat = -40
                while x < 260 {
                    ctx.move(to: CGPoint(x: x, y: 280))
                    ctx.addLine(to: CGPoint(x: x + 40, y: 240))
                    ctx.addLine(to: CGPoint(x: x + 60, y: 240))
                    ctx.addLine(to: CGPoint(x: x + 20, y: 280))
                    ctx.closePath()
                    x += 40
                }
                ctx.fillPath()
                ctx.restoreGState()

                // Schrauben
                ctx.setFillColor(UIColor(white: 0.45, alpha: 1).cgColor)
                for p in [CGPoint(x: 14, y: 296), CGPoint(x: 236, y: 296), CGPoint(x: 14, y: 8), CGPoint(x: 236, y: 8)] {
                    ctx.fillEllipse(in: CGRect(x: p.x, y: p.y, width: 8, height: 8))
                }
            }

            // Leuchtende Elemente (in beiden Varianten, damit Diffuse und Emission übereinstimmen)
            ctx.setFillColor(UIColor(red: 0.3, green: 0.85, blue: 1.0, alpha: 1).cgColor)
            for i in 0..<5 {
                let h = CGFloat([22, 34, 16, 28, 38][i])
                ctx.fill(CGRect(x: 152 + CGFloat(i) * 16, y: 140 - h, width: 10, height: h))
            }
            let leds: [UIColor] = [
                UIColor(red: 0.3, green: 1.0, blue: 0.45, alpha: 1),
                UIColor(red: 0.3, green: 1.0, blue: 0.45, alpha: 1),
                UIColor(red: 1.0, green: 0.7, blue: 0.15, alpha: 1),
                UIColor(red: 0.3, green: 0.85, blue: 1.0, alpha: 1),
            ]
            for (i, color) in leds.enumerated() {
                ctx.setFillColor(color.cgColor)
                ctx.fillEllipse(in: CGRect(x: 147 + CGFloat(i) * 24, y: 167, width: 12, height: 12))
            }
        }
    }

    /// Drucktank: weiß mit orangem Band und Markierungen.
    static let tankImage: UIImage = render(CGSize(width: 64, height: 128)) { ctx in
        ctx.setFillColor(UIColor(white: 0.88, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 128))
        ctx.setFillColor(UIColor(white: 0.35, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 44, width: 64, height: 3))
        ctx.fill(CGRect(x: 0, y: 77, width: 64, height: 3))
        ctx.setFillColor(orange.cgColor)
        ctx.fill(CGRect(x: 0, y: 50, width: 64, height: 24))
        ctx.setFillColor(UIColor(white: 0.55, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 14))
        ctx.fill(CGRect(x: 0, y: 114, width: 64, height: 14))
    }

    /// Missions-Aufnäher: orange mit weißem Rand und stilisierter Flugbahn.
    static let patchImage: UIImage = render(CGSize(width: 64, height: 64)) { ctx in
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: 0, y: 0, width: 64, height: 64))
        ctx.setFillColor(orange.cgColor)
        ctx.fillEllipse(in: CGRect(x: 5, y: 5, width: 54, height: 54))
        ctx.setFillColor(UIColor(red: 0.08, green: 0.1, blue: 0.18, alpha: 1).cgColor)
        ctx.move(to: CGPoint(x: 32, y: 12))
        ctx.addLine(to: CGPoint(x: 50, y: 48))
        ctx.addLine(to: CGPoint(x: 32, y: 40))
        ctx.addLine(to: CGPoint(x: 14, y: 48))
        ctx.closePath()
        ctx.fillPath()
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: 29, y: 24, width: 6, height: 6))
    }

    // MARK: - Geometrie-Helfer (moderate Segmentzahlen)

    @discardableResult
    static func add(_ geometry: SCNGeometry, to parent: SCNNode, at position: SCNVector3 = SCNVector3Zero,
                    euler: SCNVector3 = SCNVector3Zero, scale: SCNVector3 = SCNVector3(1, 1, 1),
                    name: String? = nil) -> SCNNode {
        let node = SCNNode(geometry: geometry)
        node.position = position
        node.eulerAngles = euler
        node.scale = scale
        node.name = name
        parent.addChildNode(node)
        return node
    }

    static func capsule(_ radius: CGFloat, _ height: CGFloat, _ material: SCNMaterial) -> SCNCapsule {
        let capsule = SCNCapsule(capRadius: radius, height: height)
        capsule.radialSegmentCount = 18
        capsule.capSegmentCount = 8
        capsule.materials = [material]
        return capsule
    }

    static func sphere(_ radius: CGFloat, _ material: SCNMaterial, segments: Int = 16) -> SCNSphere {
        let sphere = SCNSphere(radius: radius)
        sphere.segmentCount = segments
        sphere.materials = [material]
        return sphere
    }

    static func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, chamfer: CGFloat, _ material: SCNMaterial) -> SCNBox {
        let box = SCNBox(width: w, height: h, length: l, chamferRadius: chamfer)
        box.chamferSegmentCount = chamfer > 0.02 ? 3 : 2
        box.materials = [material]
        return box
    }

    static func torus(_ ring: CGFloat, _ pipe: CGFloat, _ material: SCNMaterial) -> SCNTorus {
        let torus = SCNTorus(ringRadius: ring, pipeRadius: pipe)
        torus.ringSegmentCount = 28
        torus.pipeSegmentCount = 10
        torus.materials = [material]
        return torus
    }

    static func cylinder(_ radius: CGFloat, _ height: CGFloat, _ materials: [SCNMaterial]) -> SCNCylinder {
        let cylinder = SCNCylinder(radius: radius, height: height)
        cylinder.radialSegmentCount = 18
        cylinder.materials = materials
        return cylinder
    }

    /// Geriffelter Schlauch entlang kubischer Bézierkurven – alle Kurven in einer Geometrie (ein Draw Call).
    static func ribbedHoses(
        _ curves: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)],
        radius: Float, rings: Int = 26, sides: Int = 8
    ) -> SCNGeometry {
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var indices: [UInt16] = []

        for (p0, p1, p2, p3) in curves {
            let base = UInt16(vertices.count)
            func point(_ t: Float) -> SIMD3<Float> {
                let u = 1 - t
                return u * u * u * p0 + 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t * p3
            }
            func tangent(_ t: Float) -> SIMD3<Float> {
                let u = 1 - t
                return simd_normalize(3 * u * u * (p1 - p0) + 6 * u * t * (p2 - p1) + 3 * t * t * (p3 - p2))
            }
            // Parallel-Transport-Rahmen, damit sich der Schlauch nicht verdreht
            var t0 = tangent(0)
            var normal = simd_normalize(simd_cross(t0, abs(t0.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)))
            for ring in 0...rings {
                let t = Float(ring) / Float(rings)
                let tan = tangent(t)
                let axis = simd_cross(t0, tan)
                if simd_length(axis) > 1e-5 {
                    let angle = acos(max(-1, min(1, simd_dot(t0, tan))))
                    normal = simd_act(simd_quatf(angle: angle, axis: simd_normalize(axis)), normal)
                }
                t0 = tan
                let binormal = simd_cross(tan, normal)
                let center = point(t)
                let r = radius * (ring % 2 == 0 ? 1.0 : 0.8)
                for side in 0..<sides {
                    let a = Float(side) / Float(sides) * 2 * .pi
                    let dir = cos(a) * normal + sin(a) * binormal
                    let v = center + dir * r
                    vertices.append(SCNVector3(v.x, v.y, v.z))
                    normals.append(SCNVector3(dir.x, dir.y, dir.z))
                }
            }
            let s = UInt16(sides)
            for ring in 0..<UInt16(rings) {
                for side in 0..<s {
                    let a = base + ring * s + side
                    let b = base + ring * s + (side + 1) % s
                    let c = a + s
                    let d = b + s
                    indices.append(contentsOf: [a, c, b, b, c, d])
                }
            }
        }
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        geometry.materials = [hose]
        return geometry
    }
}
