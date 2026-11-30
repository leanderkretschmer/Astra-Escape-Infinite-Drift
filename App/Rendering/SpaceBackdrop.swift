import SceneKit
import UIKit
import AstraCore

/// Lädt KI-generierte Texturen (JPEG) aus dem App-Bundle. Die Dateien liegen unter
/// `App/Rendering/Textures` bzw. `App/Hub/Textures` und landen über den synchronisierten
/// App-Ordner flach im Bundle. Fehlt eine Datei, liefert `image` nil ⇒ Aufrufer nutzen
/// ihren prozeduralen Fallback.
enum BundledTexture {
    static func image(_ name: String) -> UIImage? {
        guard let path = Bundle.main.path(forResource: name, ofType: "jpg") else { return nil }
        return UIImage(contentsOfFile: path)
    }
}

/// Himmel, Zielplanet und Partikel-Sprites für den Escape-Run (und die Stationsfenster).
@MainActor
enum SpaceBackdrop {
    private static func render(_ size: CGFloat, _ draw: (CGContext, CGFloat) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { ctx in
            draw(ctx.cgContext, size)
        }
    }

    // MARK: - Partikel-Sprites

    /// Weicher Leuchtpunkt: heißer Kern + breiter Halo (Thruster, Staub, Pickups).
    static let glowDot: UIImage = render(64) { cg, s in
        let center = CGPoint(x: s / 2, y: s / 2)
        let colors = [
            UIColor.white.cgColor,
            UIColor(white: 1, alpha: 0.85).cgColor,
            UIColor(white: 1, alpha: 0.28).cgColor,
            UIColor(white: 1, alpha: 0.08).cgColor,
            UIColor(white: 1, alpha: 0).cgColor,
        ] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                  locations: [0, 0.12, 0.35, 0.65, 1])!
        cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                              endCenter: center, endRadius: s / 2, options: [])
    }

    /// Funke: kleiner heißer Kern mit schmalem Lichtschweif in Längsrichtung. Zusammen mit
    /// `stretchFactor` entstehen feine Glutspäne statt großer Sterne.
    static let spark: UIImage = render(64) { cg, s in
        let c = s / 2
        let glow = [UIColor.white.cgColor, UIColor(white: 1, alpha: 0.35).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glow, locations: [0, 0.3, 1])!
        cg.drawRadialGradient(gradient, startCenter: CGPoint(x: c, y: c), startRadius: 0,
                              endCenter: CGPoint(x: c, y: c), endRadius: s * 0.2, options: [])
        // Dünner, ausgeblendeter Strahl (senkrecht – Partikel strecken entlang der Bewegung)
        let beam = [UIColor(white: 1, alpha: 0).cgColor, UIColor(white: 1, alpha: 0.7).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray
        let beamGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: beam, locations: [0, 0.5, 1])!
        cg.saveGState()
        cg.clip(to: CGRect(x: c - 1.5, y: 0, width: 3, height: s))
        cg.drawLinearGradient(beamGradient, start: CGPoint(x: c, y: 0), end: CGPoint(x: c, y: s), options: [])
        cg.restoreGState()
    }

    /// Rauchwolke: weiche, unregelmäßige Wolke aus überlagerten Kreisen (deterministisch).
    static let smoke: UIImage = render(128) { cg, s in
        var rng = SplitMix64(seed: 404)
        for _ in 0..<26 {
            let r = CGFloat.random(in: s * 0.1...s * 0.26, using: &rng)
            let angle = CGFloat.random(in: 0...(2 * .pi), using: &rng)
            let dist = CGFloat.random(in: 0...s * 0.2, using: &rng)
            let center = CGPoint(x: s / 2 + cos(angle) * dist, y: s / 2 + sin(angle) * dist)
            let alpha = CGFloat.random(in: 0.05...0.14, using: &rng)
            let colors = [UIColor(white: 1, alpha: alpha).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: r, options: [])
        }
    }

    // MARK: - Himmel

    /// Nebel-Sternenhimmel als 2:1-Panorama (equirectangular, KI-generiert, nahtlos überblendet).
    /// Name und Typ bleiben aus Kompatibilitätsgründen `starfield: UIImage`.
    static let starfield: UIImage = BundledTexture.image("space_sky") ?? proceduralStarfield

    /// Fallback, falls die Panorama-Datei fehlt.
    private static var proceduralStarfield: UIImage {
        let size = CGSize(width: 2048, height: 1024)
        var rng = SplitMix64(seed: 2026)
        return UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            UIColor(red: 0.02, green: 0.015, blue: 0.05, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            let nebulae: [(UIColor, CGPoint, CGFloat)] = [
                (UIColor(red: 0.45, green: 0.15, blue: 0.6, alpha: 0.3), CGPoint(x: 1100, y: 480), 460),
                (UIColor(red: 0.05, green: 0.4, blue: 0.5, alpha: 0.25), CGPoint(x: 1400, y: 560), 380),
                (UIColor(red: 0.7, green: 0.25, blue: 0.4, alpha: 0.15), CGPoint(x: 400, y: 460), 320),
            ]
            for (color, center, radius) in nebulae {
                let colors = [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray
                let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
                cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                      endCenter: center, endRadius: radius, options: [])
            }
            for _ in 0..<2_600 {
                let x = CGFloat.random(in: 0..<size.width, using: &rng)
                let y = CGFloat.random(in: 0..<size.height, using: &rng)
                let bright = CGFloat.random(in: 0...1, using: &rng)
                let r = bright > 0.97 ? 1.6 : (bright > 0.8 ? 1.0 : 0.6)
                UIColor(red: 0.85, green: 0.85, blue: 1, alpha: 0.35 + bright * 0.65).setFill()
                cg.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
            }
        }
    }

    // MARK: - Zielplanet

    /// Zielplanet am Horizont – wächst langsam mit der Distanz (Fortschrittsgefühl).
    /// Aufbau: texturierte Kugel (dreht sich langsam) + additive Atmosphärenhülle.
    static func targetPlanet() -> SCNNode {
        let root = SCNNode()

        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 64
        let material = SCNMaterial()
        material.lightingModel = .lambert
        if let map = BundledTexture.image("space_planet") {
            material.diffuse.contents = map
            material.diffuse.mipFilter = .linear
        } else {
            material.diffuse.contents = UIColor(red: 0.25, green: 0.6, blue: 0.7, alpha: 1)
        }
        // Nachtseite nicht ganz schwarz, damit der Planet vor dem dunklen Himmel lesbar bleibt
        material.emission.contents = material.diffuse.contents
        material.emission.intensity = 0.16
        material.shaderModifiers = [
            .fragment: """
            float rim = 1.0 - saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
            _output.color.rgb += float3(0.55, 0.45, 1.0) * pow(rim, 3.0) * 0.35;
            """,
        ]
        sphere.materials = [material]
        let body = SCNNode(geometry: sphere)
        body.eulerAngles = SCNVector3(0.35, 0, 0.25)
        body.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 240)))
        root.addChildNode(body)

        // Atmosphäre: Billboard-Halo hinter dem Planeten (vorgerendertes Ringbild, additiv).
        // Billiger und weicher als eine Shader-Hülle; der Planet verdeckt die Innenfläche.
        let halo = SCNPlane(width: 2.7, height: 2.7)
        let air = SCNMaterial()
        air.lightingModel = .constant
        air.diffuse.contents = atmosphereHalo
        air.blendMode = .add
        air.writesToDepthBuffer = false
        halo.materials = [air]
        let haloNode = SCNNode(geometry: halo)
        haloNode.constraints = [SCNBillboardConstraint()]
        haloNode.renderingOrder = -1
        root.addChildNode(haloNode)
        return root
    }

    /// Atmosphärenring: Innenrand am Planetenrand (r = 1 / 2.7 der Bildbreite), türkis
    /// innen, violett-magenta nach außen auslaufend.
    static let atmosphereHalo: UIImage = render(256) { cg, s in
        let center = CGPoint(x: s / 2, y: s / 2)
        let planetR = s / 2.7
        let colors = [
            UIColor(red: 0.3, green: 0.75, blue: 1.0, alpha: 0).cgColor,
            UIColor(red: 0.3, green: 0.75, blue: 1.0, alpha: 0.35).cgColor,
            UIColor(red: 0.55, green: 0.85, blue: 1.0, alpha: 0.95).cgColor,
            UIColor(red: 0.75, green: 0.4, blue: 1.0, alpha: 0.45).cgColor,
            UIColor(red: 0.9, green: 0.3, blue: 0.8, alpha: 0.12).cgColor,
            UIColor(red: 0.9, green: 0.3, blue: 0.8, alpha: 0).cgColor,
        ] as CFArray
        let r = s / 2
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                  locations: [0, (planetR * 0.9) / r, planetR / r, (planetR * 1.08) / r, (planetR * 1.2) / r, 1])!
        UIColor.black.setFill()
        cg.fill(CGRect(x: 0, y: 0, width: s, height: s))
        cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: r, options: [])
    }

    // MARK: - Partikelsysteme

    /// Geschwindigkeits-Streifen, die am Spieler vorbeiziehen.
    static func speedDust() -> SCNParticleSystem {
        let system = SCNParticleSystem()
        system.particleImage = glowDot
        system.birthRate = 260
        system.particleLifeSpan = 3
        system.emitterShape = SCNBox(width: 46, height: 60, length: 1, chamferRadius: 0)
        system.birthLocation = .volume
        system.emittingDirection = SCNVector3(0, 0, 1)
        system.spreadingAngle = 0
        system.particleVelocity = 40
        system.particleSize = 0.06
        system.particleSizeVariation = 0.03
        system.stretchFactor = 0.06
        system.particleColor = UIColor(red: 0.8, green: 0.8, blue: 1, alpha: 0.65)
        system.particleColorVariation = SCNVector4(0.12, 0.2, 0, 0)
        system.blendMode = .additive
        system.isLightingEnabled = false
        return system
    }

    /// Farbverlauf über die Lebensdauer: weißglühend → Effektfarbe → ausgeblendet.
    private static func colorRamp(_ color: UIColor) -> SCNParticlePropertyController {
        let animation = CAKeyframeAnimation()
        animation.values = [
            UIColor.white,
            color,
            color.withAlphaComponent(0.6),
            color.withAlphaComponent(0),
        ]
        animation.keyTimes = [0, 0.15, 0.6, 1]
        return SCNParticlePropertyController(animation: animation)
    }

    private static func sizeRamp(_ values: [CGFloat]) -> SCNParticlePropertyController {
        let animation = CAKeyframeAnimation()
        animation.values = values
        return SCNParticlePropertyController(animation: animation)
    }

    /// Funkenregen (Pickups, Treffer, Absturz). Signatur unverändert für bestehende Aufrufer.
    static func burst(color: UIColor, count: CGFloat = 120, speed: CGFloat = 8) -> SCNParticleSystem {
        let system = SCNParticleSystem()
        system.particleImage = spark
        system.birthRate = count
        system.emissionDuration = 0.05
        system.loops = false
        system.particleLifeSpan = 0.75
        system.particleLifeSpanVariation = 0.35
        system.particleVelocity = speed
        system.particleVelocityVariation = speed * 0.55
        system.spreadingAngle = 180
        system.particleSize = 0.12
        system.particleSizeVariation = 0.06
        system.stretchFactor = 0.05
        system.dampingFactor = 0.8
        system.particleColor = color
        system.blendMode = .additive
        system.isLightingEnabled = false
        system.propertyControllers = [
            .color: colorRamp(color),
            .size: sizeRamp([1.0, 0.7, 0.2]),
        ]
        return system
    }

    /// Mehrschichtige Explosion: kurzer Lichtblitz, Funken und nachglühender Rauch.
    /// Optional für Aufrufer, die mehrere Systeme an einen Knoten hängen möchten.
    static func explosionLayers(color: UIColor, scale: CGFloat = 1) -> [SCNParticleSystem] {
        let flash = SCNParticleSystem()
        flash.particleImage = glowDot
        flash.birthRate = 6
        flash.emissionDuration = 0.02
        flash.loops = false
        flash.particleLifeSpan = 0.25
        flash.particleSize = 1.6 * scale
        flash.particleColor = color
        flash.blendMode = .additive
        flash.isLightingEnabled = false
        flash.propertyControllers = [.color: colorRamp(color), .size: sizeRamp([0.6, 1.4, 1.8])]

        let sparks = burst(color: color, count: 160 * scale, speed: 10 * scale)

        let smoke = SCNParticleSystem()
        smoke.particleImage = Self.smoke
        smoke.birthRate = 30 * scale
        smoke.emissionDuration = 0.08
        smoke.loops = false
        smoke.particleLifeSpan = 1.4
        smoke.particleLifeSpanVariation = 0.4
        smoke.particleVelocity = 1.6 * scale
        smoke.particleVelocityVariation = 1.0
        smoke.spreadingAngle = 180
        smoke.particleSize = 0.7 * scale
        smoke.particleAngleVariation = 180
        smoke.particleAngularVelocityVariation = 60
        smoke.particleColor = UIColor(red: 0.45, green: 0.35, blue: 0.55, alpha: 0.55)
        smoke.blendMode = .alpha
        smoke.isLightingEnabled = false
        let fade = CAKeyframeAnimation()
        fade.values = [0.0, 0.8, 0.0]
        fade.keyTimes = [0, 0.15, 1]
        smoke.propertyControllers = [.opacity: SCNParticlePropertyController(animation: fade),
                                     .size: sizeRamp([0.5, 1.4, 2.2])]
        return [flash, sparks, smoke]
    }
}
