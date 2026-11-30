import SceneKit
import UIKit
import AstraCore

/// Prozedural erzeugte Texturen: Sternenhimmel (equirectangular) und Partikel-Sprites.
@MainActor
enum SpaceBackdrop {
    static let glowDot: UIImage = {
        let size = CGSize(width: 32, height: 32)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            let center = CGPoint(x: 16, y: 16)
            context.cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                                 endCenter: center, endRadius: 16, options: [])
        }
    }()

    static let starfield: UIImage = {
        let size = CGSize(width: 2048, height: 1024)
        var rng = SplitMix64(seed: 2026)
        return UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            UIColor(red: 0.01, green: 0.015, blue: 0.04, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            // Nebelschleier
            let nebulae: [(UIColor, CGPoint, CGFloat)] = [
                (UIColor(red: 0.35, green: 0.12, blue: 0.5, alpha: 0.22), CGPoint(x: 1100, y: 420), 420),
                (UIColor(red: 0.05, green: 0.3, blue: 0.5, alpha: 0.2), CGPoint(x: 1350, y: 560), 360),
                (UIColor(red: 0.5, green: 0.18, blue: 0.12, alpha: 0.12), CGPoint(x: 400, y: 380), 300),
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
                let tint = CGFloat.random(in: 0.75...1, using: &rng)
                UIColor(red: tint, green: tint, blue: 1, alpha: 0.35 + bright * 0.65).setFill()
                cg.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
            }
        }
    }()

    /// Zielplanet am Horizont – wächst langsam mit der Distanz (Fortschrittsgefühl).
    static func targetPlanet() -> SCNNode {
        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 48
        let material = SCNMaterial()
        material.lightingModel = .lambert
        material.diffuse.contents = UIColor(red: 0.25, green: 0.55, blue: 0.75, alpha: 1)
        material.emission.contents = UIColor(red: 0.02, green: 0.06, blue: 0.1, alpha: 1)
        material.shaderModifiers = [
            .fragment: """
            float rim = 1.0 - abs(dot(normalize(_surface.normal), normalize(_surface.view)));
            _output.color.rgb += float3(0.3, 0.65, 1.0) * pow(rim, 3.0) * 0.9;
            """,
        ]
        sphere.materials = [material]
        return SCNNode(geometry: sphere)
    }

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
        system.particleSize = 0.05
        system.particleSizeVariation = 0.03
        system.stretchFactor = 0.06
        system.particleColor = UIColor(red: 0.75, green: 0.85, blue: 1, alpha: 0.7)
        system.blendMode = .additive
        system.isLightingEnabled = false
        return system
    }

    static func burst(color: UIColor, count: CGFloat = 120, speed: CGFloat = 8) -> SCNParticleSystem {
        let system = SCNParticleSystem()
        system.particleImage = glowDot
        system.birthRate = count
        system.emissionDuration = 0.05
        system.loops = false
        system.particleLifeSpan = 0.7
        system.particleLifeSpanVariation = 0.3
        system.particleVelocity = speed
        system.particleVelocityVariation = speed * 0.5
        system.spreadingAngle = 180
        system.particleSize = 0.18
        system.particleColor = color
        system.blendMode = .additive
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
