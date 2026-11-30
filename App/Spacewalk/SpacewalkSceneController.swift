import AstraCore
import SceneKit
import SwiftUI
import simd

/// Spacewalk (EVA): schwereloses Schweben an der Außenhülle, gesichert durch eine Halteleine.
/// Schäden reparieren und Asteroiden abbauen per Halten; der Sauerstoff begrenzt die Zeit.
///
/// Steuerung wie im Hub: Joystick bewegt relativ zur Kamera (inkl. Neigung – man schwebt dorthin,
/// wohin man schaut), Wischen dreht die Kamera. Physik: Trägheit mit leichter Dämpfung (Anzugdüsen).
@MainActor
@Observable
final class SpacewalkSceneController {
    enum TargetKind: Equatable {
        case damage
        case asteroid
    }

    /// Aktuelles Ziel in Reichweite.
    struct Target: Equatable {
        let kind: TargetKind
        let index: Int
        var progress: Float
    }

    enum EndReason: Equatable {
        case oxygen
        case manual
    }

    struct Outcome: Equatable {
        let reason: EndReason
        let repairs: Int
        let ore: Int
        let asteroidsMined: Int
    }

    // UI-Zustand (gedrosselt aktualisiert)
    private(set) var oxygenRemaining: TimeInterval
    private(set) var tetherFraction: Float = 0
    private(set) var repairs = 0
    private(set) var ore = 0
    private(set) var asteroidsMined = 0
    private(set) var target: Target?
    private(set) var outcome: Outcome?

    let plan: SpacewalkPlan
    var damageTotal: Int { damages.count }
    var asteroidTotal: Int { asteroids.count }

    // Eingaben
    @ObservationIgnored var moveInput: SIMD2<Float> = .zero
    @ObservationIgnored var isHolding = false
    @ObservationIgnored var yaw: Float = 0.6
    @ObservationIgnored var pitch: Float = -0.25

    @ObservationIgnored let scene = SCNScene()
    @ObservationIgnored let cameraNode = SCNNode()
    @ObservationIgnored private let avatar = AstronautFactory.make()
    @ObservationIgnored private var animator: AstronautAnimator?
    @ObservationIgnored private var loop: FrameLoop?
    @ObservationIgnored private var position: SIMD3<Float>
    @ObservationIgnored private var velocity: SIMD3<Float> = .zero
    @ObservationIgnored private var bodyYaw: Float = 0.6
    @ObservationIgnored private var boxes: [(min: SIMD3<Float>, max: SIMD3<Float>)] = []
    @ObservationIgnored private let anchor = StationExteriorBuilder.hatchPosition + SIMD3(0.9, 0.5, 0)
    @ObservationIgnored private var tetherSegments: [SCNNode] = []
    @ObservationIgnored private let tetherMaterial = SCNMaterial()
    @ObservationIgnored private var damages: [DamageSpot] = []
    @ObservationIgnored private var asteroids: [Asteroid] = []
    @ObservationIgnored private let toolSparks = SCNNode()
    @ObservationIgnored private var uiTimer: Float = 0
    @ObservationIgnored private var currentDistance: Float = 4.5
    @ObservationIgnored private var markers: [SCNNode] = []

    private struct DamageSpot {
        let position: SIMD3<Float>
        let normal: SIMD3<Float>
        let node: SCNNode
        let sparks: SCNNode
        let marker: SCNNode
        var progress: Float = 0
        var isRepaired = false
    }

    private struct Asteroid {
        let node: SCNNode
        let center: SIMD3<Float>
        let radius: Float
        let yield: Int
        let marker: SCNNode
        var progress: Float = 0
        var isMined = false
    }

    static let cameraDistance: Float = 4.5
    static let bodyRadius: Float = 0.55
    static let thrust: Float = 3.2
    static let maxSpeed: Float = 3.6
    static let repairReach: Float = 1.9
    static let miningReach: Float = 1.7

    init(plan: SpacewalkPlan, layout: StationLayout) {
        self.plan = plan
        oxygenRemaining = plan.oxygen
        position = StationExteriorBuilder.hatchPosition + SIMD3(0, 1.4, 0.6)

        let builder = StationExteriorBuilder(layout: layout)
        scene.rootNode.addChildNode(builder.build())
        boxes = builder.boxes
        scene.background.contents = SpaceBackdrop.starfield
        scene.lightingEnvironment.contents = SpaceBackdrop.starfield
        scene.lightingEnvironment.intensity = 0.6
        buildLights()
        buildPlanet()

        var rng = SplitMix64(seed: plan.seed)
        spawnDamage(count: plan.damageCount, rng: &rng)
        spawnAsteroids(yields: plan.asteroidYields, rng: &rng)

        scene.rootNode.addChildNode(avatar.root)
        avatar.shield.removeFromParentNode()
        for flame in avatar.thrusters { flame.birthRate = 0 }
        animator = AstronautAnimator(rig: avatar, mode: .flight)
        buildTether()
        buildToolSparks()

        let camera = SCNCamera()
        camera.fieldOfView = 70
        camera.projectionDirection = .horizontal
        camera.zNear = 0.05
        camera.zFar = 400
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.bloomIntensity = 0.7
        camera.bloomThreshold = 0.8
        camera.bloomBlurRadius = 10
        camera.vignettingIntensity = 0.5
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        #if DEBUG
        // `-AstraSpacewalkDemo`: direkt an die erste Schadstelle, Reparatur läuft (Screenshots)
        // `-AstraSpacewalkShortO2`: nur 6 s Sauerstoff (Ergebnis-Screen testen)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-AstraSpacewalkDemo"), let damage = damages.first {
            position = damage.position + damage.normal * 1.2 + SIMD3(0, 0, 0.6)
            yaw = 0.5
            pitch = -0.55
            isHolding = true
        }
        if arguments.contains("-AstraSpacewalkShortO2") { oxygenRemaining = 6 }
        #endif

        loop = FrameLoop { [weak self] dt in self?.frame(dt) }
        frame(0)
    }

    func start() { loop?.start() }
    func stop() { loop?.stop() }

    func look(yaw newYaw: Float, pitch newPitch: Float) {
        yaw = newYaw
        pitch = simd_clamp(newPitch, -1.3, 1.3)
    }

    /// Einsatz vorzeitig beenden (Rückkehr zur Luke).
    func endManually() {
        finish(.manual)
    }

    // MARK: - Aufbau

    private func buildLights() {
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 1600
        sun.light?.color = UIColor(red: 1, green: 0.96, blue: 0.9, alpha: 1)
        sun.simdPosition = [20, 30, 10]
        sun.simdLook(at: .zero, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        scene.rootNode.addChildNode(sun)

        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 140
        fill.light?.color = UIColor(red: 0.45, green: 0.55, blue: 0.75, alpha: 1)
        scene.rootNode.addChildNode(fill)
    }

    private func buildPlanet() {
        let planet = SpaceBackdrop.targetPlanet()
        planet.scale = SCNVector3(70, 70, 70)
        planet.simdPosition = [-90, -110, -160]
        scene.rootNode.addChildNode(planet)
    }

    private func spawnDamage(count: Int, rng: inout SplitMix64) {
        let crack = SCNMaterial()
        crack.lightingModel = .constant
        crack.diffuse.contents = UIColor(red: 1, green: 0.45, blue: 0.12, alpha: 1)
        crack.emission.contents = crack.diffuse.contents
        let scorch = SCNMaterial()
        scorch.lightingModel = .constant
        scorch.diffuse.contents = UIColor(white: 0.05, alpha: 0.9)

        // Schadstellen auf den Achteck-Flächen (oben, schräg, seitlich), über die Länge verteilt
        let faces: [Float] = [0, .pi / 4, -.pi / 4, .pi / 2, -.pi / 2]
        var used: [SIMD3<Float>] = []
        for i in 0..<count {
            var p = SIMD3<Float>.zero, normal = SIMD3<Float>(0, 1, 0)
            for _ in 0..<20 {
                let angle = faces[(i + Int.random(in: 0..<faces.count, using: &rng)) % faces.count]
                let z = Float.random(in: -10.5...11, using: &rng)
                normal = SIMD3(sin(angle), cos(angle), 0)
                p = SIMD3(0, StationExteriorBuilder.hullCenterY, z) + normal * 4.27
                // Nicht in Modulen/Paneelen, nicht zu nah an anderen Schäden
                let blocked = boxes.contains { box in all(p .>= box.min - 0.3) && all(p .<= box.max + 0.3) }
                if !blocked, !used.contains(where: { simd_distance($0, p) < 3 }) { break }
            }
            used.append(p)

            let node = SCNNode()
            node.simdPosition = p
            node.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: normal)
            let disc = SCNCylinder(radius: 0.45, height: 0.02)
            disc.radialSegmentCount = 16
            disc.materials = [scorch]
            node.addChildNode(SCNNode(geometry: disc))
            // Zickzack-Riss aus leuchtenden Stäben
            var a = SIMD2<Float>(-0.35, Float.random(in: -0.1...0.1, using: &rng))
            for _ in 0..<5 {
                let b = a + SIMD2(0.15, Float.random(in: -0.12...0.12, using: &rng))
                let length = simd_distance(a, b)
                let piece = SCNNode(geometry: SCNBox(width: CGFloat(length), height: 0.03, length: 0.035, chamferRadius: 0))
                piece.geometry?.materials = [crack]
                let mid = (a + b) / 2
                piece.simdPosition = [mid.x, 0.02, mid.y]
                piece.simdEulerAngles = [0, -atan2(b.y - a.y, b.x - a.x), 0]
                node.addChildNode(piece)
                a = b
            }
            scene.rootNode.addChildNode(node)

            let sparks = SpaceBackdrop.burst(color: UIColor(red: 1, green: 0.75, blue: 0.3, alpha: 1), count: 40, speed: 2.5)
            sparks.loops = true
            sparks.emissionDuration = 0.1
            sparks.idleDuration = 0.9
            sparks.idleDurationVariation = 0.8
            sparks.spreadingAngle = 40
            sparks.emittingDirection = SCNVector3(0, 1, 0)
            sparks.particleSize = 0.05
            let sparkNode = SCNNode()
            sparkNode.addParticleSystem(sparks)
            sparkNode.simdPosition = [0, 0.05, 0]
            node.addChildNode(sparkNode)

            let marker = makeMarker(symbol: "bolt.trianglebadge.exclamationmark.fill", tint: UIColor(red: 1, green: 0.45, blue: 0.2, alpha: 1))
            marker.simdPosition = p + normal * 1.1
            scene.rootNode.addChildNode(marker)

            damages.append(DamageSpot(position: p, normal: normal, node: node, sparks: sparkNode, marker: marker))
        }
    }

    private func spawnAsteroids(yields: [Int], rng: inout SplitMix64) {
        let oreMaterial = SCNMaterial()
        oreMaterial.lightingModel = .constant
        oreMaterial.diffuse.contents = UIColor(red: 0.95, green: 0.6, blue: 0.3, alpha: 1)
        oreMaterial.emission.contents = oreMaterial.diffuse.contents
        let reach = min(plan.tetherRange - 3, 20)
        for (i, yield) in yields.enumerated() {
            // Verteilt rund um die Luke, oberhalb/seitlich der Station, innerhalb der Leine
            let angle = Float(i) / Float(yields.count) * 2 * .pi + Float.random(in: -0.4...0.4, using: &rng)
            let distance = Float.random(in: 8...max(9, reach), using: &rng)
            let height = Float.random(in: 2...7, using: &rng)
            var center = anchor + SIMD3(cos(angle) * distance, height, sin(angle) * distance * 0.8)
            // Nicht in der Hülle
            center.y = max(center.y, StationExteriorBuilder.hullCenterY + 6.5)
            if simd_distance(center, anchor) > plan.tetherRange - 2 {
                center = anchor + simd_normalize(center - anchor) * (plan.tetherRange - 2)
            }
            let radius = Float.random(in: 0.8...1.3, using: &rng)
            let rock = MeshLibrary.asteroid(seed: plan.seed &+ UInt64(i) &* 31, large: false)
            rock.scale = SCNVector3(radius, radius, radius)
            rock.simdPosition = center
            // Erzadern
            for _ in 0..<(3 + yield) {
                let dir = simd_normalize(SIMD3<Float>(Float.random(in: -1...1, using: &rng), Float.random(in: -1...1, using: &rng),
                                                      Float.random(in: -1...1, using: &rng)) + 0.001)
                let crystal = SCNNode(geometry: SCNBox(width: 0.18, height: 0.18, length: 0.18, chamferRadius: 0.02))
                crystal.geometry?.materials = [oreMaterial]
                crystal.simdPosition = dir * 0.95
                crystal.simdOrientation = simd_quatf(angle: Float.random(in: 0...3, using: &rng), axis: dir)
                rock.addChildNode(crystal)
            }
            rock.runAction(.repeatForever(.rotateBy(x: CGFloat(Float.random(in: -0.3...0.3, using: &rng)), y: 0.4, z: 0.1, duration: 6)))
            scene.rootNode.addChildNode(rock)

            let marker = makeMarker(symbol: "circle.hexagongrid.fill", tint: UIColor(red: 1, green: 0.75, blue: 0.4, alpha: 1))
            marker.simdPosition = center + SIMD3(0, radius + 0.9, 0)
            scene.rootNode.addChildNode(marker)
            asteroids.append(Asteroid(node: rock, center: center, radius: radius, yield: yield, marker: marker))
        }
    }

    private func makeMarker(symbol: String, tint: UIColor) -> SCNNode {
        let plane = SCNPlane(width: 0.6, height: 0.6)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = HubGraphics.marker(symbol: symbol, tint: tint, badge: false)
        material.writesToDepthBuffer = false
        material.readsFromDepthBuffer = false
        material.isDoubleSided = true
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.constraints = [SCNBillboardConstraint()]
        node.renderingOrder = 20
        let bob = SCNAction.moveBy(x: 0, y: 0.12, z: 0, duration: 1.1)
        bob.timingMode = .easeInEaseOut
        node.runAction(.repeatForever(.sequence([bob, bob.reversed()])))
        markers.append(node)
        return node
    }

    private func buildTether() {
        tetherMaterial.lightingModel = .physicallyBased
        tetherMaterial.diffuse.contents = UIColor(red: 0.95, green: 0.65, blue: 0.2, alpha: 1)
        tetherMaterial.emission.contents = UIColor(red: 0.25, green: 0.12, blue: 0, alpha: 1)
        for _ in 0..<14 {
            let cylinder = SCNCylinder(radius: 0.025, height: 1)
            cylinder.radialSegmentCount = 6
            cylinder.materials = [tetherMaterial]
            let node = SCNNode(geometry: cylinder)
            scene.rootNode.addChildNode(node)
            tetherSegments.append(node)
        }
    }

    private func buildToolSparks() {
        let sparks = SpaceBackdrop.burst(color: UIColor(red: 0.6, green: 0.9, blue: 1, alpha: 1), count: 160, speed: 3)
        sparks.loops = true
        sparks.emissionDuration = 1
        sparks.particleSize = 0.05
        sparks.particleLifeSpan = 0.35
        toolSparks.addParticleSystem(sparks)
        toolSparks.isHidden = true
        scene.rootNode.addChildNode(toolSparks)
    }

    // MARK: - Update

    private func frame(_ dt: Float) {
        let dt = min(dt, 1.0 / 20.0)
        guard outcome == nil else { return }

        let forward = SIMD3<Float>(-sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
        let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
        let input = simd_length(moveInput) > 0.05 ? moveInput : .zero
        let thrustDirection = right * input.x + forward * input.y
        velocity += thrustDirection * Self.thrust * dt
        // Dämpfung: Anzugdüsen bremsen automatisch, stärker ohne Eingabe
        let damping: Float = simd_length(input) > 0 ? 0.5 : 1.4
        velocity *= exp(-damping * dt)
        if simd_length(velocity) > Self.maxSpeed { velocity = simd_normalize(velocity) * Self.maxSpeed }
        // Beim Arbeiten fast stillhalten
        if isHolding, target != nil { velocity *= exp(-4 * dt) }
        position += velocity * dt
        resolveCollisions()
        applyTether()

        // Astronaut: dreht sich in Blickrichtung, neigt sich in Bewegungsrichtung
        bodyYaw += angleDelta(bodyYaw, yaw) * (dt == 0 ? 1 : 1 - exp(-4 * dt))
        avatar.root.simdPosition = position
        avatar.root.simdOrientation = simd_quatf(angle: bodyYaw, axis: SIMD3(0, 1, 0))
        let localVelocity = SIMD2(simd_dot(velocity, right), simd_dot(velocity, SIMD3(-sin(yaw), 0, -cos(yaw)))) / Self.maxSpeed
        avatar.body.simdEulerAngles = SIMD3(-0.35 * localVelocity.y - 0.1, 0, -0.3 * localVelocity.x)
        animator?.updateFlight(deltaTime: dt, lateral: simd_clamp(localVelocity, SIMD2(repeating: -1), SIMD2(repeating: 1)), boost: false)

        updateTargets(dt)
        updateTetherVisual()
        updateCamera(dt)
        // Marker wachsen mit der Entfernung (bleiben auf dem Bildschirm etwa gleich groß)
        let camera = cameraNode.simdPosition
        for marker in markers where marker.parent != nil {
            let scale = simd_clamp(simd_distance(camera, marker.simdPosition) / 7, 1, 5)
            marker.simdScale = SIMD3(repeating: scale)
        }

        oxygenRemaining = max(0, oxygenRemaining - TimeInterval(dt))
        uiTimer += dt
        if uiTimer > 0.1 || dt == 0 {
            uiTimer = 0
            let fraction = simd_distance(position, anchor) / plan.tetherRange
            if abs(fraction - tetherFraction) > 0.01 { tetherFraction = fraction }
        }
        if oxygenRemaining <= 0 { finish(.oxygen) }
    }

    private func resolveCollisions() {
        let r = Self.bodyRadius
        // Achteck-Hülle als Zylinder
        let axis = SIMD2(position.x, position.y - StationExteriorBuilder.hullCenterY)
        let minRadius = StationExteriorBuilder.hullRadius - 0.25 + r
        if abs(position.z) < StationExteriorBuilder.hullHalfLength + 0.4, simd_length(axis) < minRadius {
            let n = simd_length(axis) > 0.001 ? simd_normalize(axis) : SIMD2(0, 1)
            let pushed = n * minRadius
            position.x = pushed.x
            position.y = pushed.y + StationExteriorBuilder.hullCenterY
            removeVelocity(along: SIMD3(n.x, n.y, 0))
        }
        // Module und Solarflügel
        for box in boxes {
            let closest = simd_clamp(position, box.min, box.max)
            let delta = position - closest
            let d = simd_length(delta)
            if d < r {
                let n: SIMD3<Float>
                if d > 0.0001 {
                    n = delta / d
                } else {
                    let center = (box.min + box.max) / 2
                    let offset = position - center
                    let half = (box.max - box.min) / 2
                    let rel = abs(offset) / max(half, SIMD3(repeating: 0.001))
                    n = rel.x > rel.y && rel.x > rel.z ? SIMD3(sign(offset.x), 0, 0)
                        : (rel.y > rel.z ? SIMD3(0, sign(offset.y), 0) : SIMD3(0, 0, sign(offset.z)))
                }
                position = closest + n * r
                removeVelocity(along: n)
            }
        }
        // Asteroiden
        for asteroid in asteroids where !asteroid.isMined {
            let delta = position - asteroid.center
            let d = simd_length(delta)
            let minD = asteroid.radius * 1.05 + r
            if d < minD, d > 0.001 {
                position = asteroid.center + delta / d * minD
                removeVelocity(along: delta / d)
            }
        }
    }

    private func removeVelocity(along normal: SIMD3<Float>) {
        let into = simd_dot(velocity, normal)
        if into < 0 { velocity -= normal * into * 1.2 }
    }

    private func applyTether() {
        let offset = position - anchor
        let distance = simd_length(offset)
        guard distance > plan.tetherRange else { return }
        let n = offset / distance
        position = anchor + n * plan.tetherRange
        let outward = simd_dot(velocity, n)
        if outward > 0 { velocity -= n * outward * 1.3 }
    }

    private func updateTargets(_ dt: Float) {
        // Nächstes erreichbares Ziel
        var best: (TargetKind, Int, Float)?
        for (i, damage) in damages.enumerated() where !damage.isRepaired {
            let d = simd_distance(position, damage.position)
            if d < Self.repairReach, d < (best?.2 ?? .infinity) { best = (.damage, i, d) }
        }
        for (i, asteroid) in asteroids.enumerated() where !asteroid.isMined {
            let d = simd_distance(position, asteroid.center) - asteroid.radius
            if d < Self.miningReach, d < (best?.2 ?? .infinity) { best = (.asteroid, i, d) }
        }

        guard let (kind, index, _) = best else {
            toolSparks.isHidden = true
            if target != nil { target = nil }
            return
        }

        var progress: Float
        let workPoint: SIMD3<Float>
        switch kind {
        case .damage:
            if isHolding {
                damages[index].progress += dt / (SpacewalkRules.repairSeconds / max(plan.repairSpeedMultiplier, 0.1))
            }
            progress = damages[index].progress
            workPoint = damages[index].position + damages[index].normal * 0.1
            if progress >= 1 { completeRepair(index) }
        case .asteroid:
            if isHolding { asteroids[index].progress += dt / SpacewalkRules.miningSeconds }
            progress = asteroids[index].progress
            let a = asteroids[index]
            workPoint = a.center + simd_normalize(position - a.center) * a.radius
            if progress >= 1 { completeMining(index) }
        }
        progress = min(progress, 1)
        toolSparks.isHidden = !isHolding
        toolSparks.simdPosition = workPoint
        let newTarget = Target(kind: kind, index: index, progress: (progress * 50).rounded() / 50)
        if newTarget != target { target = newTarget }
    }

    private func completeRepair(_ index: Int) {
        guard !damages[index].isRepaired else { return }
        damages[index].isRepaired = true
        let damage = damages[index]
        damage.sparks.removeFromParentNode()
        damage.marker.removeFromParentNode()
        damage.node.childNodes.forEach { $0.removeFromParentNode() }
        // Flicken-Platte
        let patch = SCNNode(geometry: SCNBox(width: 0.95, height: 0.05, length: 0.75, chamferRadius: 0.05))
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = UIColor(white: 0.55, alpha: 1)
        material.metalness.contents = 0.8
        material.roughness.contents = 0.35
        patch.geometry?.materials = [material]
        patch.simdPosition = [0, 0.03, 0]
        damage.node.addChildNode(patch)
        burst(at: damage.position + damage.normal * 0.2, color: UIColor(red: 0.4, green: 1, blue: 0.6, alpha: 1))
        repairs += 1
        Haptics.purchase()
    }

    private func completeMining(_ index: Int) {
        guard !asteroids[index].isMined else { return }
        asteroids[index].isMined = true
        let asteroid = asteroids[index]
        asteroid.marker.removeFromParentNode()
        asteroid.node.runAction(.sequence([.group([.scale(to: 0.01, duration: 0.35), .fadeOut(duration: 0.35)]), .removeFromParentNode()]))
        burst(at: asteroid.center, color: UIColor(red: 1, green: 0.7, blue: 0.35, alpha: 1))
        ore += asteroid.yield
        asteroidsMined += 1
        Haptics.purchase()
    }

    private func burst(at point: SIMD3<Float>, color: UIColor) {
        let node = SCNNode()
        node.simdPosition = point
        node.addParticleSystem(SpaceBackdrop.burst(color: color, count: 140, speed: 3))
        scene.rootNode.addChildNode(node)
        node.runAction(.sequence([.wait(duration: 1.5), .removeFromParentNode()]))
    }

    /// Leine als durchhängende Kurve (zieht sich gerade, je näher am Reichweitenende).
    private func updateTetherVisual() {
        let start = anchor
        let end = position + simd_act(avatar.root.simdOrientation, SIMD3<Float>(0, 0.1, 0.25))
        let distance = simd_distance(start, end)
        let tension = simd_clamp(distance / plan.tetherRange, 0, 1)
        let slack = (1 - tension * tension) * min(distance * 0.25, 3)
        let sag = SIMD3<Float>(0, -1, 0.3) * slack
        func point(_ t: Float) -> SIMD3<Float> {
            simd_mix(start, end, SIMD3(repeating: t)) + sag * (4 * t * (1 - t))
        }
        let count = tetherSegments.count
        for (i, node) in tetherSegments.enumerated() {
            let a = point(Float(i) / Float(count)), b = point(Float(i + 1) / Float(count))
            let length = simd_distance(a, b)
            node.simdPosition = (a + b) / 2
            node.simdScale = SIMD3(1, max(length, 0.001), 1)
            if length > 0.0001 {
                node.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: (b - a) / length)
            }
        }
        // Rot, wenn die Leine fast am Ende ist
        let warning = tension > 0.9
        tetherMaterial.diffuse.contents = warning ? UIColor(red: 1, green: 0.3, blue: 0.25, alpha: 1)
                                                  : UIColor(red: 0.95, green: 0.65, blue: 0.2, alpha: 1)
    }

    private func updateCamera(_ dt: Float) {
        let focus = position + SIMD3(0, 0.5, 0)
        let direction = SIMD3<Float>(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch))
        var target = Self.cameraDistance
        let hits = scene.rootNode.hitTestWithSegment(
            from: SCNVector3(focus), to: SCNVector3(focus + direction * (Self.cameraDistance + 0.3)),
            options: [
                SCNHitTestOption.categoryBitMask.rawValue: StationExteriorBuilder.hullCategory,
                SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue,
                SCNHitTestOption.backFaceCulling.rawValue: false,
            ]
        )
        if let hit = hits.first {
            target = max(0.8, simd_distance(focus, SIMD3(hit.worldCoordinates)) - 0.3)
        }
        if target < currentDistance || dt == 0 {
            currentDistance = target
        } else {
            currentDistance += (target - currentDistance) * (1 - exp(-3 * dt))
        }
        cameraNode.simdPosition = focus + direction * currentDistance
        cameraNode.simdLook(at: focus, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
    }

    private func finish(_ reason: EndReason) {
        guard outcome == nil else { return }
        toolSparks.isHidden = true
        target = nil
        outcome = Outcome(reason: reason, repairs: repairs, ore: ore, asteroidsMined: asteroidsMined)
    }

    private func angleDelta(_ from: Float, _ to: Float) -> Float {
        var delta = to - from
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        return delta
    }
}
