import SceneKit
import UIKit
import simd
import AstraCore

/// Spiegelt den Zustand der `EscapeSimulation` in den SceneKit-Szenengraphen.
/// Kennt keine Spielregeln – nur Darstellung, Node-Pooling und Effekte.
@MainActor
final class EscapeRenderer {
    let scene = SCNScene()
    let cameraNode = SCNNode()

    private let library = MeshLibrary()
    private let worldRoot = SCNNode()
    private let player = AstronautFactory.make()
    private lazy var playerAnimator = AstronautAnimator(rig: player, mode: .flight)
    private let planet = SpaceBackdrop.targetPlanet()
    private let dustNode = SCNNode()
    private let dust = SpaceBackdrop.speedDust()
    private let airlock = SCNNode()

    private var obstacleNodes: [Int: SCNNode] = [:]
    /// Warn-Hülle je Hindernis-Knoten (bleibt beim Pooling am Knoten hängen).
    private var warningShells: [ObjectIdentifier: SCNNode] = [:]
    /// Ab dieser Entfernung (m) vor dem Spieler werden Hindernisse auf Kollisionskurs markiert.
    private let warningRange: Float = 75
    private var collectibleNodes: [Int: SCNNode] = [:]
    private var obstaclePool: [String: [SCNNode]] = [:]
    private var collectiblePool: [String: [SCNNode]] = [:]
    private var cameraShake: Float = 0
    /// Vertikaler Bildwinkel (vertikal, damit das Hochformat nicht extrem weitwinklig wird).
    private var fov: CGFloat = 60
    /// Geglättete Kamera-Grundposition (ohne Shake).
    private var cameraBase = SIMD3<Float>(0, 4.2, 7.5)

    /// Vogelperspektive: Kamera schräg über und hinter dem Spieler. Der Astronaut sitzt im
    /// unteren Bilddrittel, der Großteil des Bildes zeigt den Weg voraus.
    private let cameraDistance: Float = 7.5
    private let cameraHeight: Float = 4.2
    /// Blickpunkt so weit voraus.
    private let lookAheadZ: Float = -14
    /// Grundneigung des Körpers: kopfüber nach vorn (Superheldenflug), leicht angehoben.
    private let flightPitch: Float = -1.38
    /// Knoten, an denen die Jetpack-Flammen hängen (für die Ausstoßrichtung).
    private var thrusterEmitters: [(SCNNode, SCNParticleSystem)] = []

    /// Ab hier werden neue Objekte eingeblendet (verdeckt das Auftauchen am Spawn-Horizont).
    private let fadeStartZ: Float = -168
    private let fadeEndZ: Float = -125

    init() {
        scene.background.contents = SpaceBackdrop.starfield
        // Himmel gedämpft: Hindernisse sollen sich klar vom bunten Nebel abheben
        scene.background.intensity = 0.42
        scene.rootNode.addChildNode(worldRoot)

        let camera = SCNCamera()
        camera.projectionDirection = .vertical
        camera.fieldOfView = fov
        camera.zNear = 0.1
        camera.zFar = 700
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.bloomIntensity = 0.9
        camera.bloomThreshold = 0.75
        camera.bloomBlurRadius = 10
        camera.vignettingIntensity = 0.4
        camera.vignettingPower = 0.6
        cameraNode.camera = camera
        cameraNode.simdPosition = cameraBase
        scene.rootNode.addChildNode(cameraNode)

        addLights()

        scene.rootNode.addChildNode(player.root)
        player.root.enumerateHierarchy { node, _ in
            for system in node.particleSystems ?? [] where self.player.thrusters.contains(where: { $0 === system }) {
                self.thrusterEmitters.append((node, system))
            }
        }

        planet.position = SCNVector3(30, 60, -520)
        planet.scale = SCNVector3(40, 40, 40)
        scene.rootNode.addChildNode(planet)

        dustNode.position = SCNVector3(0, 0, -110)
        dustNode.addParticleSystem(dust)
        scene.rootNode.addChildNode(dustNode)

        buildAirlock()
    }

    private func addLights() {
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 1_400
        sun.light?.color = UIColor(red: 1, green: 0.95, blue: 0.88, alpha: 1)
        sun.eulerAngles = SCNVector3(-0.7, 0.6, 0)
        scene.rootNode.addChildNode(sun)

        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 350
        fill.light?.color = UIColor(red: 0.35, green: 0.5, blue: 1, alpha: 1)
        fill.eulerAngles = SCNVector3(0.5, -2.4, 0)
        scene.rootNode.addChildNode(fill)

        // Kantenlicht von vorn-oben: zeichnet die Umrisse der anfliegenden Brocken nach
        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .directional
        rim.light?.intensity = 900
        rim.light?.color = UIColor(red: 0.6, green: 0.85, blue: 1, alpha: 1)
        rim.simdLook(at: SIMD3(0.3, -0.4, 1), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(rim)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 180
        // Leicht violett – passt zum Nebelhimmel
        ambient.light?.color = UIColor(red: 0.38, green: 0.3, blue: 0.55, alpha: 1)
        scene.rootNode.addChildNode(ambient)
    }

    /// Luftschleusen-Tunnel, durch den sich der Spieler zu Beginn abstößt.
    private func buildAirlock() {
        let frame = MeshLibrary.hullMaterial(UIColor(white: 0.5, alpha: 1))
        for i in 0..<6 {
            let ring = SCNTube(innerRadius: 3.2, outerRadius: 3.6, height: 0.6)
            ring.radialSegmentCount = 8
            ring.materials = [frame]
            let node = SCNNode(geometry: ring)
            node.eulerAngles.x = .pi / 2
            node.position.z = 4 - Float(i) * 3.5
            airlock.addChildNode(node)

            let light = SCNBox(width: 0.5, height: 0.12, length: 0.12, chamferRadius: 0)
            light.materials = [MeshLibrary.emissive(i == 5
                ? UIColor(red: 0.3, green: 1, blue: 0.5, alpha: 1)
                : UIColor(red: 1, green: 0.55, blue: 0.1, alpha: 1))]
            let lightNode = SCNNode(geometry: light)
            lightNode.position = SCNVector3(0, 3.3, node.position.z)
            airlock.addChildNode(lightNode)
        }
        worldRoot.addChildNode(airlock)
    }

    // MARK: - Pro-Frame-Synchronisation

    func sync(_ simulation: EscapeSimulation, deltaTime dt: Float) {
        let state = simulation.movement.state

        // Spieler
        player.root.simdPosition = state.position3D
        // Kopfüber nach vorn: erst nach vorn kippen, dann um die Flugachse rollen
        let pitch = simd_quatf(angle: flightPitch + state.pitch * 0.9, axis: [1, 0, 0])
        let roll = simd_quatf(angle: state.bank * 1.1, axis: [0, 0, 1])
        player.body.simdOrientation = roll * pitch
        player.shield.isHidden = !simulation.powerUps.isActive(.shield) && simulation.invulnerability <= 0
        let boosting = simulation.powerUps.isActive(.boost)
        for flame in player.thrusters {
            flame.birthRate = boosting ? 320 : 140
            flame.particleVelocity = boosting ? 7 : 3
        }
        // Flammen immer nach hinten (Welt +Z, leicht nach oben) ausstoßen – unabhängig von der Körperlage
        for (node, system) in thrusterEmitters {
            let local = node.simdConvertVector(simd_normalize(SIMD3<Float>(0, 0.12, 1)), from: nil)
            system.emittingDirection = SCNVector3(local)
        }
        let lateralMax = max(simulation.movement.lateralMaxSpeed, 0.01)
        playerAnimator.updateFlight(deltaTime: dt, lateral: state.velocity / lateralMax, boost: boosting)

        // Kamera (Vogelperspektive): seitlich eng am Spieler (85 %), vertikal leicht gedämpft (80 %),
        // framerate-unabhängig leicht geglättet – kein Springen, Spieler bleibt im unteren Drittel.
        let follow = SIMD3<Float>(
            state.position.x * 0.85,
            state.position.y * 0.8 + cameraHeight,
            cameraDistance
        )
        let k: Float = dt == 0 ? 1 : 1 - exp(-14 * dt)
        cameraBase = simd_mix(cameraBase, follow, SIMD3(repeating: k))
        var cameraPos = cameraBase
        cameraShake = max(0, cameraShake - dt * 2.5)
        if cameraShake > 0 {
            cameraPos += SIMD3(Float.random(in: -1...1), Float.random(in: -1...1), 0) * cameraShake * 0.2
        }
        cameraNode.simdPosition = cameraPos
        // Up-Vektor explizit setzen: `simdLook(at:)` übernimmt sonst den aktuellen Up-Vektor
        // des Knotens, wodurch sich das Mitrollen Frame für Frame aufaddiert hätte.
        cameraNode.simdLook(
            at: SIMD3(cameraBase.x, cameraBase.y - cameraHeight - 1.0, lookAheadZ),
            up: SIMD3(0, 1, 0),
            localFront: SIMD3(0, 0, -1)
        )
        // Dezentes Mitrollen in Kurven
        cameraNode.simdOrientation = cameraNode.simdOrientation * simd_quatf(angle: state.bank * 0.06, axis: [0, 0, 1])
        let targetFov: CGFloat = boosting ? 70 : 60 + CGFloat(min(state.forwardSpeed / 90, 1)) * 5
        fov += (targetFov - fov) * CGFloat(1 - exp(-3 * dt))
        cameraNode.camera?.fieldOfView = fov

        // Hintergrund-Elemente
        dust.particleVelocity = CGFloat(state.forwardSpeed * 1.6)
        dustNode.simdPosition = SIMD3(cameraPos.x, cameraPos.y, -110)
        let planetScale = 40 + Float(min(state.distance / 400, 160))
        planet.simdScale = SIMD3(repeating: planetScale)
        planet.simdPosition = SIMD3(30 + cameraPos.x * 0.9, 60 + cameraPos.y * 0.9, -520)

        // Luftschleuse fliegt mit der Welt nach hinten weg
        if airlock.parent != nil {
            airlock.position.z = Float(state.distance)
            if state.distance > 40 { airlock.removeFromParentNode() }
        }

        syncObstacles(simulation.spawner.obstacles, player: state.position)
        syncCollectibles(simulation.spawner.collectibles)
    }

    /// Nach einer Wiederbelebung: Astronaut wieder einblenden, Schild-Blitz.
    func playerRevived(at position: SIMD3<Float>) {
        player.body.isHidden = false
        burst(at: position, color: UIColor(Theme.color(for: .shield)), count: 200, speed: 10)
        cameraShake = 0.3
    }

    private func fadeOpacity(z: Float) -> CGFloat {
        CGFloat(simd_clamp((z - fadeStartZ) / (fadeEndZ - fadeStartZ), 0, 1))
    }

    private func syncObstacles(_ obstacles: [Obstacle], player: SIMD2<Float>) {
        var alive = Set<Int>()
        alive.reserveCapacity(obstacles.count)
        for obstacle in obstacles where !obstacle.isDestroyed {
            alive.insert(obstacle.id)
            let node: SCNNode
            if let existing = obstacleNodes[obstacle.id] {
                node = existing
            } else {
                node = acquireObstacle(obstacle)
                obstacleNodes[obstacle.id] = node
            }
            node.simdPosition = obstacle.position
            node.simdEulerAngles = obstacle.rotation
            let opacity = fadeOpacity(z: obstacle.position.z)
            if node.opacity != opacity { node.opacity = opacity }
            updateWarning(for: obstacle, node: node, player: player)
        }
        for (id, node) in obstacleNodes where !alive.contains(id) {
            obstacleNodes[id] = nil
            release(node, into: &obstaclePool)
        }
    }

    private func syncCollectibles(_ collectibles: [Collectible]) {
        var alive = Set<Int>()
        for item in collectibles where !item.isCollected {
            alive.insert(item.id)
            let node: SCNNode
            if let existing = collectibleNodes[item.id] {
                node = existing
            } else {
                node = acquireCollectible(item.kind)
                collectibleNodes[item.id] = node
            }
            node.simdPosition = item.position
            let opacity = fadeOpacity(z: item.position.z)
            if node.opacity != opacity { node.opacity = opacity }
        }
        for (id, node) in collectibleNodes where !alive.contains(id) {
            collectibleNodes[id] = nil
            release(node, into: &collectiblePool)
        }
    }

    // MARK: - Pooling

    /// Markiert Hindernisse, die die aktuelle Spielerposition treffen würden: orange Leuchtkante,
    /// heller je näher. Seitlich vorbeiziehende Brocken bleiben unauffällig.
    private func updateWarning(for obstacle: Obstacle, node: SCNNode, player: SIMD2<Float>) {
        guard let shell = warningShells[ObjectIdentifier(node)] else { return }
        let z = obstacle.position.z
        var intensity: Float = 0
        if z < -1, z > -warningRange {
            // Geringster Abstand eines Colliders zur Spielerposition (seitlich), minus Radien
            let gap = obstacle.colliders.map { collider -> Float in
                let center = obstacle.position + collider.offset
                return simd_distance(SIMD2(center.x, center.y), player) - collider.radius - EscapeSimulation.playerRadius
            }.min() ?? .infinity
            if gap < 0.8 {
                let proximity = 1 - (-z / warningRange)          // 0 fern … 1 nah
                let overlap = simd_clamp((0.8 - gap) / 1.2, 0, 1) // wie sicher der Treffer ist
                intensity = (0.35 + 0.65 * proximity) * (0.5 + 0.5 * overlap)
            }
        }
        let opacity = CGFloat(intensity)
        if shell.isHidden != (intensity <= 0.01) { shell.isHidden = intensity <= 0.01 }
        if abs(shell.opacity - opacity) > 0.02 { shell.opacity = opacity }
    }

    private func acquireObstacle(_ obstacle: Obstacle) -> SCNNode {
        let key = "\(obstacle.kind.rawValue)#\(obstacle.variant)"
        let node = obstaclePool[key]?.popLast() ?? {
            let fresh = library.makeNode(for: obstacle.kind, variant: obstacle.variant)
            let shell = library.makeWarningShell(for: obstacle.kind, variant: obstacle.variant)
            shell.isHidden = true
            fresh.addChildNode(shell)
            warningShells[ObjectIdentifier(fresh)] = shell
            return fresh
        }()
        node.name = key
        node.simdScale = SIMD3(repeating: obstacle.scale)
        node.isHidden = false
        if node.parent == nil { worldRoot.addChildNode(node) }
        return node
    }

    private func acquireCollectible(_ kind: CollectibleKind) -> SCNNode {
        let key: String
        switch kind {
        case .credit: key = "credit"
        case .scrap: key = "scrap"
        case .powerUp(let p): key = "power-\(p.rawValue)"
        }
        let node = collectiblePool[key]?.popLast() ?? library.makeNode(for: kind)
        node.name = key
        node.isHidden = false
        if node.parent == nil { worldRoot.addChildNode(node) }
        return node
    }

    private func release(_ node: SCNNode, into pool: inout [String: [SCNNode]]) {
        node.isHidden = true
        pool[node.name ?? "", default: []].append(node)
    }

    // MARK: - Effekte

    func play(_ events: [SimulationEvent], playerPosition: SIMD3<Float>) {
        for event in events {
            switch event {
            case .collected(.credit):
                Haptics.pickup()
            case .collected(.scrap):
                burst(at: playerPosition, color: UIColor(Theme.scrap), count: 40, speed: 3)
                Haptics.scrapPickup()
            case .collected(.powerUp):
                break
            case .powerUpActivated(let kind):
                burst(at: playerPosition, color: UIColor(Theme.color(for: kind)), count: 90, speed: 5)
                Haptics.powerUp()
                if kind == .boost { Haptics.boost() }
            case .shieldAbsorbedHit:
                burst(at: playerPosition, color: UIColor(Theme.color(for: .shield)), count: 160, speed: 9)
                cameraShake = 0.8
                Haptics.shieldHit()
            case .obstacleSmashed:
                explosion(at: playerPosition + SIMD3(0, 0, -1), color: UIColor(red: 1, green: 0.6, blue: 0.3, alpha: 1), scale: 0.7)
                cameraShake = max(cameraShake, 0.4)
                Haptics.impact()
            case .empBlast:
                empWave(at: playerPosition)
                cameraShake = max(cameraShake, 0.5)
                Haptics.emp()
            case .crashed:
                explosion(at: playerPosition, color: UIColor(red: 1, green: 0.45, blue: 0.15, alpha: 1), scale: 1.3)
                player.body.isHidden = true
                player.shield.isHidden = true
                cameraShake = 1.4
                Haptics.crash()
            case .powerUpExpired:
                break
            }
        }
    }

    /// Mehrschichtige Explosion (Blitz, Funken, Rauch) aus `SpaceBackdrop.explosionLayers`.
    private func explosion(at position: SIMD3<Float>, color: UIColor, scale: CGFloat) {
        let node = SCNNode()
        node.simdPosition = position
        for system in SpaceBackdrop.explosionLayers(color: color, scale: scale) {
            node.addParticleSystem(system)
        }
        scene.rootNode.addChildNode(node)
        node.runAction(.sequence([.wait(duration: 2.5), .removeFromParentNode()]))
    }

    private func burst(at position: SIMD3<Float>, color: UIColor, count: CGFloat, speed: CGFloat) {
        let node = SCNNode()
        node.simdPosition = position
        node.addParticleSystem(SpaceBackdrop.burst(color: color, count: count, speed: speed))
        scene.rootNode.addChildNode(node)
        node.runAction(.sequence([.wait(duration: 1.5), .removeFromParentNode()]))
    }

    private func empWave(at position: SIMD3<Float>) {
        let ring = SCNTorus(ringRadius: 1, pipeRadius: 0.05)
        ring.materials = [MeshLibrary.emissive(UIColor(Theme.color(for: .emp)))]
        let node = SCNNode(geometry: ring)
        node.simdPosition = position
        node.eulerAngles.x = .pi / 2
        scene.rootNode.addChildNode(node)
        node.runAction(.sequence([
            .group([.scale(to: 30, duration: 0.6), .fadeOut(duration: 0.6)]),
            .removeFromParentNode(),
        ]))
    }
}
