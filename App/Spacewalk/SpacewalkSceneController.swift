import AstraCore
import SceneKit
import SwiftUI
import simd

/// Spacewalk (EVA): schwereloses Schweben an der Außenhülle, gesichert durch eine Halteleine
/// an der EVA-Schleuse. Schadstellen reparieren und Asteroiden abbauen per Halten; der
/// Sauerstoff begrenzt die Zeit. Bei einem Notfall (Asteroideneinschlag) ist die konkrete
/// Einschlagstelle das Hauptziel.
///
/// Steuerung wie im Hub (Gleiten statt Joystick, Kamera fest hinter der Figur), sinnvoll auf
/// Schwerelosigkeit übertragen:
/// * Gleiten hoch/runter = vorwärts/rückwärts schweben (in Blickrichtung, waagerecht)
/// * Gleiten seitlich = um die Hochachse drehen
/// * Knöpfe „Auf“/„Ab“ (halten) = steigen/sinken
/// * Höhenassistent: Schwebt man auf das aktuelle Ziel zu, gleichen die Anzugdüsen die Höhe
///   automatisch an – so reicht meist ein Finger. Begründung: Zwei-Finger-Gesten sind auf dem
///   Handy unpräzise und verdecken das Bild; die Höhe ist die seltenste Korrektur.
///
/// Physik: Trägheit mit Dämpfung (Anzugdüsen), Kollision mit Hülle/Modulen/Asteroiden, Leine.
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
        /// Einschlagstelle des Notfalls?
        var isBreach = false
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
        let breachRepaired: Bool
    }

    /// Ablaufphase (Intro = aus der Schleuse gesogen, Rückkehr = in die Schleuse).
    enum Phase: String {
        case intro
        case active
        case finished
        case returning
    }

    // UI-Zustand (gedrosselt aktualisiert)
    private(set) var oxygenRemaining: TimeInterval
    private(set) var tetherFraction: Float = 0
    private(set) var repairs = 0
    private(set) var ore = 0
    private(set) var asteroidsMined = 0
    private(set) var target: Target?
    private(set) var outcome: Outcome?
    private(set) var phase: Phase = .intro
    /// Schwarzblende 0…1 (Übergänge Schleuse ↔ All).
    private(set) var fade: Double = 1
    /// Richtung zum Hauptziel relativ zur Blickrichtung (rad, rechts negativ) und Entfernung.
    private(set) var objectiveBearing: Float?
    private(set) var objectiveDistance: Float?
    private(set) var objectiveHeight: Float = 0
    private(set) var breachRepaired = false
    #if DEBUG
    /// Messpunkt für UI-Tests (gedrosselt).
    private(set) var debugState = ""
    #endif

    let plan: SpacewalkPlan
    var damageTotal: Int { damages.count }
    var asteroidTotal: Int { asteroids.count }
    var hasBreach: Bool { damages.contains { $0.isBreach } }

    // Eingaben
    /// Gleit-Eingabe: x = drehen (rechts positiv), y = vor (positiv) / zurück, je −1…1.
    @ObservationIgnored var moveInput: SIMD2<Float> = .zero
    /// Steigen (+1) / Sinken (−1) über die Höhen-Knöpfe.
    @ObservationIgnored var verticalInput: Float = 0
    @ObservationIgnored var isHolding = false

    @ObservationIgnored let scene = SCNScene()
    @ObservationIgnored let cameraNode = SCNNode()
    @ObservationIgnored private let avatar = AstronautFactory.make()
    @ObservationIgnored private var animator: AstronautAnimator?
    @ObservationIgnored private var loop: FrameLoop?
    @ObservationIgnored private var position: SIMD3<Float>
    @ObservationIgnored private var velocity: SIMD3<Float> = .zero
    /// Blickrichtung der Figur (wie im Hub: vorwärts = (−sin, 0, −cos)).
    @ObservationIgnored private var heading: Float = EVAAirlock.headingOut
    @ObservationIgnored private var cameraYaw: Float = EVAAirlock.headingOut
    @ObservationIgnored private var boxes: [(min: SIMD3<Float>, max: SIMD3<Float>)] = []
    @ObservationIgnored private let anchor = EVAAirlock.exitPoint + SIMD3(0.5, 0, 0)
    @ObservationIgnored private var tetherSegments: [SCNNode] = []
    @ObservationIgnored private let tetherMaterial = SCNMaterial()
    @ObservationIgnored private var damages: [DamageSpot] = []
    @ObservationIgnored private var asteroids: [Asteroid] = []
    @ObservationIgnored private let toolSparks = SCNNode()
    @ObservationIgnored private var uiTimer: Float = 0
    @ObservationIgnored private var currentDistance: Float = cameraDistance
    @ObservationIgnored private var markers: [SCNNode] = []
    @ObservationIgnored private var phaseTime: Float = 0
    @ObservationIgnored private var shake: Float = 0
    @ObservationIgnored private let doorVent = SCNNode()
    @ObservationIgnored private var returnStart: SIMD3<Float> = .zero
    @ObservationIgnored private var returnCamera: (position: SIMD3<Float>, look: SIMD3<Float>) = (.zero, .zero)
    @ObservationIgnored private var onReturned: (() -> Void)?

    private struct DamageSpot {
        let position: SIMD3<Float>
        let normal: SIMD3<Float>
        let node: SCNNode
        let effects: [SCNNode]
        let marker: SCNNode
        let isBreach: Bool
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

    static let cameraDistance: Float = 4.2
    static let cameraPitch: Float = -0.2
    static let bodyRadius: Float = 0.55
    static let thrust: Float = 4.2
    static let verticalThrust: Float = 3.2
    static let maxSpeed: Float = 3.6
    static let turnSpeed: Float = 2.2
    static let repairReach: Float = 2.0
    static let miningReach: Float = 1.8
    static let introDuration: Float = 1.6
    static let returnDuration: Float = 1.9
    /// Seitliche Kameraposition vor der Außentür (Intro/Rückkehr).
    static let doorCamera = SIMD3<Float>(-9.6, 2.7, EVAAirlock.doorZ + 3.6)

    init(plan: SpacewalkPlan, layout: StationLayout) {
        self.plan = plan
        oxygenRemaining = plan.oxygen
        position = SIMD3(EVAAirlock.outerX + 0.6, 1.25, EVAAirlock.doorZ)

        let builder = StationExteriorBuilder(layout: layout)
        scene.rootNode.addChildNode(builder.build())
        boxes = builder.boxes
        scene.background.contents = SpaceBackdrop.starfield
        scene.lightingEnvironment.contents = SpaceBackdrop.starfield
        scene.lightingEnvironment.intensity = 0.6
        buildLights()
        buildPlanet()

        var rng = SplitMix64(seed: plan.seed)
        if let site = plan.breachSite { spawnBreach(site) }
        spawnDamage(count: plan.damageCount, rng: &rng)
        spawnAsteroids(yields: plan.asteroidYields, rng: &rng)

        scene.rootNode.addChildNode(avatar.root)
        avatar.shield.removeFromParentNode()
        for flame in avatar.thrusters { flame.birthRate = 0 }
        animator = AstronautAnimator(rig: avatar, mode: .flight)
        buildTether()
        buildToolSparks()
        buildDoorVent()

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
        let arguments = ProcessInfo.processInfo.arguments
        // `-AstraSpacewalkDemo`: direkt an die erste Schadstelle, Reparatur läuft (Screenshots)
        if arguments.contains("-AstraSpacewalkDemo"), let damage = damages.first {
            phase = .active
            fade = 0
            position = damage.position + damage.normal * 1.2 + SIMD3(0, 0, 0.6)
            isHolding = true
        }
        // `-AstraSpacewalkShortO2`: nur 6 s Sauerstoff (Ergebnis-Screen testen)
        if arguments.contains("-AstraSpacewalkShortO2") { oxygenRemaining = 6 }
        #endif

        loop = FrameLoop { [weak self] dt in self?.frame(dt) }
        frame(0)
    }

    func start() {
        loop?.start()
        if phase == .intro, phaseTime == 0 {
            AudioManager.shared.play(.airlockHiss)
        }
    }

    func stop() { loop?.stop() }

    /// Einsatz vorzeitig beenden (Ergebnis anzeigen).
    func endManually() {
        finish(.manual)
    }

    /// Intro überspringen (Tippen).
    func skipIntro() {
        guard phase == .intro else { return }
        phaseTime = Self.introDuration
    }

    /// Zurück in die Schleuse fliegen (Kamerafahrt + Abblende), danach `completion`.
    func returnToAirlock(completion: @escaping () -> Void) {
        guard phase != .returning else { return }
        if outcome == nil { finish(.manual) }
        onReturned = completion
        returnStart = position
        returnCamera = (cameraNode.simdPosition, position + SIMD3(0, 0.5, 0))
        phase = .returning
        phaseTime = 0
        loop?.start()
        AudioManager.shared.play(.airlockDoorOpen)
    }

    /// Rückkehr sofort abschließen (Tippen).
    func skipReturn() {
        guard phase == .returning else { return }
        phaseTime = Self.returnDuration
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
        fill.light?.intensity = 160
        fill.light?.color = UIColor(red: 0.45, green: 0.55, blue: 0.75, alpha: 1)
        scene.rootNode.addChildNode(fill)

        // Rotes Licht aus der offenen Schleuse
        let door = SCNNode()
        door.light = SCNLight()
        door.light?.type = .omni
        door.light?.color = UIColor(red: 1, green: 0.3, blue: 0.2, alpha: 1)
        door.light?.intensity = 160
        door.light?.attenuationStartDistance = 0.3
        door.light?.attenuationEndDistance = 2.2
        // In der Kammer: leuchtet nur durch die offene Tür nach außen
        door.simdPosition = [EVAAirlock.outerX + 0.6, 1.4, EVAAirlock.doorZ]
        scene.rootNode.addChildNode(door)
    }

    private func buildPlanet() {
        let planet = SpaceBackdrop.targetPlanet()
        planet.scale = SCNVector3(70, 70, 70)
        planet.simdPosition = [-90, -110, -160]
        scene.rootNode.addChildNode(planet)
    }

    private func buildDoorVent() {
        let vent = SCNParticleSystem()
        vent.particleImage = EVAAirlockRig.puff
        vent.birthRate = 70
        vent.emissionDuration = 0.9
        vent.loops = false
        vent.particleLifeSpan = 0.7
        vent.particleSize = 0.14
        vent.particleSizeVariation = 0.06
        vent.particleColor = UIColor(white: 1, alpha: 0.35)
        vent.emitterShape = SCNBox(width: 0.1, height: 1.8, length: 1.0, chamferRadius: 0)
        vent.birthLocation = .volume
        vent.emittingDirection = SCNVector3(-1, 0.1, 0)
        vent.spreadingAngle = 30
        vent.particleVelocity = 3.5
        vent.particleVelocityVariation = 1.5
        vent.isLightingEnabled = false
        doorVent.simdPosition = [EVAAirlock.outerX - 0.2, 1.2, EVAAirlock.doorZ]
        doorVent.addParticleSystem(vent)
        scene.rootNode.addChildNode(doorVent)
    }

    /// Einschlagkrater des Notfalls: aufgerissene Platte, Glutrand, ausströmendes Gas, Leitung.
    private func spawnBreach(_ site: IncidentSite) {
        let (p, normal) = site.hullPoint
        let node = SCNNode()
        node.simdPosition = p
        node.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: normal)
        let crater = SCNCylinder(radius: 0.8, height: 0.03)
        crater.radialSegmentCount = 20
        let dark = SCNMaterial()
        dark.lightingModel = .constant
        dark.diffuse.contents = UIColor(white: 0.03, alpha: 1)
        crater.materials = [dark]
        node.addChildNode(SCNNode(geometry: crater))
        let glow = SCNTube(innerRadius: 0.5, outerRadius: 0.82, height: 0.04)
        glow.radialSegmentCount = 20
        let ember = SCNMaterial()
        ember.lightingModel = .constant
        ember.diffuse.contents = UIColor(red: 1, green: 0.4, blue: 0.1, alpha: 1)
        ember.emission.contents = ember.diffuse.contents
        glow.materials = [ember]
        let glowNode = SCNNode(geometry: glow)
        glowNode.simdPosition = [0, 0.01, 0]
        glowNode.runAction(.repeatForever(.sequence([.fadeOpacity(to: 0.45, duration: 0.4), .fadeOpacity(to: 1, duration: 0.4)])))
        node.addChildNode(glowNode)
        // Hochgebogene Plattenstücke
        let plate = SCNMaterial()
        plate.lightingModel = .physicallyBased
        plate.diffuse.contents = UIColor(white: 0.7, alpha: 1)
        plate.metalness.contents = 0.6
        for i in 0..<5 {
            let angle = Float(i) / 5 * 2 * .pi
            let shard = SCNNode(geometry: SCNBox(width: 0.32, height: 0.03, length: 0.22, chamferRadius: 0))
            shard.geometry?.materials = [plate]
            shard.simdPosition = [cos(angle) * 0.62, 0.08, sin(angle) * 0.62]
            shard.simdEulerAngles = [sin(angle) * 0.7, -angle, -cos(angle) * 0.7]
            node.addChildNode(shard)
        }
        // Gerissene Leitung daneben
        let pipe = SCNMaterial()
        pipe.lightingModel = .physicallyBased
        pipe.diffuse.contents = UIColor(red: 0.85, green: 0.38, blue: 0.1, alpha: 1)
        for dz: Float in [-1, 1] {
            let piece = SCNNode(geometry: SCNCylinder(radius: 0.06, height: 0.9))
            piece.geometry?.materials = [pipe]
            piece.simdPosition = [0.95, 0.07, dz * 0.62]
            piece.simdEulerAngles = [.pi / 2 + dz * 0.25, 0, 0]
            node.addChildNode(piece)
        }
        scene.rootNode.addChildNode(node)

        let gas = SCNParticleSystem()
        gas.particleImage = EVAAirlockRig.puff
        gas.birthRate = 22
        gas.particleLifeSpan = 0.9
        gas.particleSize = 0.14
        gas.particleColor = UIColor(white: 0.95, alpha: 0.3)
        gas.emittingDirection = SCNVector3(0, 1, 0)
        gas.spreadingAngle = 20
        gas.particleVelocity = 2.2
        gas.isLightingEnabled = false
        let gasNode = SCNNode()
        gasNode.simdPosition = [0, 0.05, 0]
        gasNode.addParticleSystem(gas)
        node.addChildNode(gasNode)

        let sparks = SpaceBackdrop.burst(color: UIColor(red: 1, green: 0.75, blue: 0.3, alpha: 1), count: 60, speed: 2.8)
        sparks.loops = true
        sparks.emissionDuration = 0.1
        sparks.idleDuration = 0.5
        sparks.spreadingAngle = 50
        sparks.emittingDirection = SCNVector3(0, 1, 0)
        sparks.particleSize = 0.05
        let sparkNode = SCNNode()
        sparkNode.simdPosition = [0.95, 0.1, 0]
        sparkNode.addParticleSystem(sparks)
        node.addChildNode(sparkNode)

        let marker = makeMarker(symbol: "burst.fill", tint: UIColor(red: 1, green: 0.25, blue: 0.15, alpha: 1), size: 0.8)
        marker.simdPosition = p + normal * 1.4
        scene.rootNode.addChildNode(marker)
        damages.append(DamageSpot(position: p, normal: normal, node: node, effects: [gasNode, sparkNode, glowNode],
                                  marker: marker, isBreach: true))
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
        var used: [SIMD3<Float>] = damages.map(\.position)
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

            let marker = makeMarker(symbol: "bolt.trianglebadge.exclamationmark.fill", tint: UIColor(red: 1, green: 0.55, blue: 0.2, alpha: 1))
            marker.simdPosition = p + normal * 1.1
            scene.rootNode.addChildNode(marker)

            damages.append(DamageSpot(position: p, normal: normal, node: node, effects: [sparkNode], marker: marker, isBreach: false))
        }
    }

    private func spawnAsteroids(yields: [Int], rng: inout SplitMix64) {
        let oreMaterial = SCNMaterial()
        oreMaterial.lightingModel = .constant
        oreMaterial.diffuse.contents = UIColor(red: 0.95, green: 0.6, blue: 0.3, alpha: 1)
        oreMaterial.emission.contents = oreMaterial.diffuse.contents
        let reach = min(plan.tetherRange - 3, 20)
        for (i, yield) in yields.enumerated() {
            // Verteilt rund um die Schleuse, oberhalb/seitlich der Station, innerhalb der Leine
            let angle = Float(i) / Float(yields.count) * 2 * .pi + Float.random(in: -0.4...0.4, using: &rng)
            let distance = Float.random(in: 8...max(9, reach), using: &rng)
            let height = Float.random(in: 3...7, using: &rng)
            var center = anchor + SIMD3(-abs(cos(angle)) * distance * 0.6, height, sin(angle) * distance * 0.8)
            center.y = max(center.y, StationExteriorBuilder.hullCenterY + 6.5)
            if simd_distance(center, anchor) > plan.tetherRange - 2 {
                center = anchor + simd_normalize(center - anchor) * (plan.tetherRange - 2)
            }
            let radius = Float.random(in: 0.8...1.3, using: &rng)
            let rock = MeshLibrary.asteroid(seed: plan.seed &+ UInt64(i) &* 31, large: false)
            rock.scale = SCNVector3(radius, radius, radius)
            rock.simdPosition = center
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

    private func makeMarker(symbol: String, tint: UIColor, size: CGFloat = 0.6) -> SCNNode {
        let plane = SCNPlane(width: size, height: size)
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
        phaseTime += dt
        shake = max(0, shake - dt * 1.5)

        switch phase {
        case .intro:
            updateIntro(dt)
        case .returning:
            updateReturn(dt)
            return
        case .finished:
            updateCamera(dt)
            return
        case .active:
            if fade > 0 { setFade(max(0, fade - Double(dt) * 2.5)) }
            updatePhysics(dt)
        }

        updateTargets(dt)
        updateTetherVisual()
        if phase == .active { updateCamera(dt) }
        // Marker wachsen mit der Entfernung (bleiben auf dem Bildschirm etwa gleich groß)
        let camera = cameraNode.simdPosition
        for marker in markers where marker.parent != nil {
            let scale = simd_clamp(simd_distance(camera, marker.simdPosition) / 7, 1, 5)
            marker.simdScale = SIMD3(repeating: scale)
        }

        if phase == .active {
            oxygenRemaining = max(0, oxygenRemaining - TimeInterval(dt))
        }
        uiTimer += dt
        if uiTimer > 0.1 || dt == 0 {
            uiTimer = 0
            updateUIState()
        }
        if oxygenRemaining <= 0, phase == .active { finish(.oxygen) }
    }

    private func setFade(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        if abs(clamped - fade) > 0.015 || clamped == 0 || clamped == 1 {
            if clamped != fade { fade = clamped }
        }
    }

    /// Aus der Schleuse gesogen: schnelle Fahrt aus der Tür, Kamera seitlich, dann hinter die Figur.
    private func updateIntro(_ dt: Float) {
        let t = min(phaseTime / Self.introDuration, 1)
        setFade(Double(max(0, 1 - phaseTime / 0.45)))
        let start = SIMD3<Float>(EVAAirlock.outerX + 0.6, 1.25, EVAAirlock.doorZ)
        let end = EVAAirlock.exitPoint + SIMD3(-2.2, 0.9, 0)
        let eased = 1 - pow(1 - t, 3)
        position = simd_mix(start, end, SIMD3(repeating: eased))
        // Leichtes Taumeln, dann zum Ziel drehen
        let goal = objectiveHeading() ?? EVAAirlock.headingOut
        heading = EVAAirlock.headingOut + angleDelta(EVAAirlock.headingOut, goal) * smoothstep(0.35, 1, t)
        avatar.root.simdPosition = position
        avatar.root.simdOrientation = simd_quatf(angle: heading, axis: SIMD3(0, 1, 0))
            * simd_quatf(angle: (1 - t) * 0.9 * sin(phaseTime * 6), axis: SIMD3(0, 0, 1))
        avatar.body.simdEulerAngles = [-0.5 * (1 - t), 0, 0]
        animator?.updateFlight(deltaTime: dt, lateral: .zero, boost: false)
        shake = max(shake, 0.25 * (1 - t))

        // Kamera: von der Seite vor der Tür hinter die Figur
        let follow = followPose(yaw: heading)
        let blend = smoothstep(0.45, 1, t)
        let camPos = simd_mix(Self.doorCamera, follow.position, SIMD3(repeating: blend))
        let look = simd_mix(position + SIMD3(0, 0.3, 0), follow.look, SIMD3(repeating: blend))
        placeCamera(camPos, look: look)
        cameraYaw = heading
        currentDistance = Self.cameraDistance

        if phaseTime >= Self.introDuration {
            phase = .active
            phaseTime = 0
            velocity = SIMD3(-sin(heading), 0, -cos(heading)) * 0.4
        }
    }

    /// Zurück in die Schleuse: Bogen zur Tür, hinein, Abblende.
    private func updateReturn(_ dt: Float) {
        let t = min(phaseTime / Self.returnDuration, 1)
        let door = EVAAirlock.exitPoint
        let inside = SIMD3<Float>(EVAAirlock.outerX + 0.9, 1.1, EVAAirlock.doorZ)
        let p: SIMD3<Float>
        if t < 0.7 {
            let k = smoothstep(0, 1, t / 0.7)
            let mid = (returnStart + door) / 2 + SIMD3(0, 1.5, 0)
            // Quadratische Bézierkurve über die Hülle hinweg
            p = (1 - k) * (1 - k) * returnStart + 2 * (1 - k) * k * mid + k * k * door
        } else {
            p = simd_mix(door, inside, SIMD3(repeating: smoothstep(0.7, 1, t)))
        }
        let direction = p - position
        if simd_length(SIMD2(direction.x, direction.z)) > 0.001 {
            heading = approachAngle(heading, atan2(-direction.x, -direction.z), rate: 8 * dt)
        }
        position = p
        avatar.root.simdPosition = position
        avatar.root.simdOrientation = simd_quatf(angle: heading, axis: SIMD3(0, 1, 0))
        animator?.updateFlight(deltaTime: dt, lateral: SIMD2(0, 0.6), boost: false)
        updateTetherVisual()
        let k = smoothstep(0, 0.5, t)
        placeCamera(simd_mix(returnCamera.position, Self.doorCamera, SIMD3(repeating: k)),
                    look: simd_mix(returnCamera.look, position, SIMD3(repeating: k)))
        setFade(Double(smoothstep(0.72, 1, t)))
        if phaseTime >= Self.returnDuration {
            loop?.stop()
            setFade(1)
            let callback = onReturned
            onReturned = nil
            callback?()
        }
    }

    private func updatePhysics(_ dt: Float) {
        let input = simd_length(moveInput) > 0.05 ? moveInput : .zero
        heading -= input.x * Self.turnSpeed * dt
        let forward = SIMD3<Float>(-sin(heading), 0, -cos(heading))
        var thrust = forward * input.y * Self.thrust
        thrust.y += verticalInput * Self.verticalThrust
        // Höhenassistent zum Ziel vor einem (nur ohne eigene Höhen-Eingabe)
        if abs(verticalInput) < 0.05, input.y > 0.2, let goal = assistTarget() {
            let horizontal = SIMD2(goal.x - position.x, goal.z - position.z)
            let distance = max(simd_length(horizontal), 0.5)
            let toGoal = SIMD3(horizontal.x, 0, horizontal.y) / distance
            if simd_dot(toGoal, forward) > 0.5 {
                // Liegt die Hülle dazwischen (Ziel auf der anderen Seite)? Dann erst darüber hinweg.
                var goalY = goal.y
                let hullTop = StationExteriorBuilder.hullCenterY + StationExteriorBuilder.hullRadius + 1.4
                if abs(position.z) < StationExteriorBuilder.hullHalfLength + 1, abs(position.x) > 1.5,
                   goal.x * position.x < 0 || (abs(goal.x) < 1.5 && goal.y > position.y + 1) {
                    goalY = max(goalY, hullTop)
                }
                // Höhe so anpassen, dass man bei Ankunft auf Zielhöhe ist
                let wantedVy = simd_clamp((goalY - position.y) / max(distance / Self.maxSpeed, 0.6), -2.5, 2.5)
                thrust.y += (wantedVy - velocity.y) * 3
            }
        }
        velocity += thrust * dt
        // Dämpfung: Anzugdüsen bremsen automatisch, stärker ohne Eingabe
        let active = simd_length(input) > 0 || abs(verticalInput) > 0.05
        velocity *= exp(-(active ? 0.6 : 1.6) * dt)
        if simd_length(velocity) > Self.maxSpeed { velocity = simd_normalize(velocity) * Self.maxSpeed }
        // Beim Arbeiten fast stillhalten
        if isHolding, target != nil { velocity *= exp(-5 * dt) }
        position += velocity * dt
        resolveCollisions()
        applyTether()

        avatar.root.simdPosition = position
        avatar.root.simdOrientation = simd_quatf(angle: heading, axis: SIMD3(0, 1, 0))
        let right = SIMD3<Float>(cos(heading), 0, -sin(heading))
        let local = SIMD2(simd_dot(velocity, right), simd_dot(velocity, forward)) / Self.maxSpeed
        avatar.body.simdEulerAngles = SIMD3(-0.35 * local.y - 0.1 + 0.25 * velocity.y / Self.maxSpeed, 0, -0.3 * input.x)
        animator?.updateFlight(deltaTime: dt, lateral: simd_clamp(local, SIMD2(repeating: -1), SIMD2(repeating: 1)), boost: false)
    }

    /// Ziel für den Höhenassistenten: Einschlagstelle, sonst nächstes offenes Ziel vor einem.
    private func assistTarget() -> SIMD3<Float>? {
        if let breach = damages.first(where: { $0.isBreach && !$0.isRepaired }) {
            return breach.position + breach.normal * 1.1
        }
        let forward = SIMD3<Float>(-sin(heading), 0, -cos(heading))
        var best: (SIMD3<Float>, Float)?
        let candidates = damages.filter { !$0.isRepaired }.map { $0.position + $0.normal * 1.1 }
            + asteroids.filter { !$0.isMined }.map { $0.center + simd_normalize(position - $0.center) * ($0.radius + 1.0) }
        for point in candidates {
            let flat = SIMD3(point.x - position.x, 0, point.z - position.z)
            let d = simd_length(flat)
            guard d > 0.3, simd_dot(flat / d, forward) > 0.8 else { continue }
            if d < (best?.1 ?? .infinity) { best = (point, d) }
        }
        return best?.0
    }

    private func objectiveHeading() -> Float? {
        guard let goal = damages.first(where: { $0.isBreach && !$0.isRepaired })?.position else { return nil }
        let d = goal - position
        return atan2(-d.x, -d.z)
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
        // Module, Schleuse und Solarflügel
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
        guard phase == .active else {
            toolSparks.isHidden = true
            return
        }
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
        var isBreach = false
        switch kind {
        case .damage:
            isBreach = damages[index].isBreach
            let seconds = SpacewalkRules.repairSeconds * (isBreach ? 1.3 : 1) / max(plan.repairSpeedMultiplier, 0.1)
            if isHolding { damages[index].progress += dt / seconds }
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
        let newTarget = Target(kind: kind, index: index, progress: (progress * 50).rounded() / 50, isBreach: isBreach)
        if newTarget != target { target = newTarget }
    }

    private func completeRepair(_ index: Int) {
        guard !damages[index].isRepaired else { return }
        damages[index].isRepaired = true
        let damage = damages[index]
        damage.effects.forEach { $0.removeFromParentNode() }
        damage.marker.removeFromParentNode()
        damage.node.childNodes.forEach { $0.removeFromParentNode() }
        // Flicken-Platte
        let patch = SCNNode(geometry: SCNBox(width: damage.isBreach ? 1.7 : 0.95, height: 0.05,
                                             length: damage.isBreach ? 1.5 : 0.75, chamferRadius: 0.05))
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
        if damage.isBreach { breachRepaired = true }
        isHolding = false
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
        isHolding = false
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
        let warning = tension > 0.9
        tetherMaterial.diffuse.contents = warning ? UIColor(red: 1, green: 0.3, blue: 0.25, alpha: 1)
                                                  : UIColor(red: 0.95, green: 0.65, blue: 0.2, alpha: 1)
    }

    /// Kamera fest hinter der Figur (folgt der Drehung leicht geglättet, feste Neigung).
    private func followPose(yaw: Float) -> (position: SIMD3<Float>, look: SIMD3<Float>) {
        let focus = position + SIMD3(0, 0.6, 0)
        let pitch = Self.cameraPitch
        let direction = SIMD3<Float>(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch))
        return (focus + direction * currentDistance, focus + SIMD3(0, 0.1, 0))
    }

    private func updateCamera(_ dt: Float) {
        cameraYaw = dt == 0 ? heading : cameraYaw + angleDelta(cameraYaw, heading) * (1 - exp(-7 * dt))
        let focus = position + SIMD3(0, 0.6, 0)
        let pitch = Self.cameraPitch
        let direction = SIMD3<Float>(sin(cameraYaw) * cos(pitch), -sin(pitch), cos(cameraYaw) * cos(pitch))
        var wanted = Self.cameraDistance
        let hits = scene.rootNode.hitTestWithSegment(
            from: SCNVector3(focus), to: SCNVector3(focus + direction * (Self.cameraDistance + 0.3)),
            options: [
                SCNHitTestOption.categoryBitMask.rawValue: StationExteriorBuilder.hullCategory,
                SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue,
                SCNHitTestOption.backFaceCulling.rawValue: false,
            ]
        )
        if let hit = hits.first {
            wanted = max(0.8, simd_distance(focus, SIMD3(hit.worldCoordinates)) - 0.3)
        }
        if wanted < currentDistance || dt == 0 {
            currentDistance = wanted
        } else {
            currentDistance += (wanted - currentDistance) * (1 - exp(-3 * dt))
        }
        placeCamera(focus + direction * currentDistance, look: focus + SIMD3(0, 0.1, 0))
    }

    private func placeCamera(_ position: SIMD3<Float>, look: SIMD3<Float>) {
        var p = position
        if shake > 0 {
            let t = Float(CACurrentMediaTime())
            p += SIMD3(sin(t * 53), sin(t * 41 + 1), sin(t * 47 + 2)) * 0.08 * shake
        }
        cameraNode.simdPosition = p
        cameraNode.simdLook(at: look, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
    }

    private func updateUIState() {
        let fraction = simd_distance(position, anchor) / plan.tetherRange
        if abs(fraction - tetherFraction) > 0.01 { tetherFraction = fraction }
        if let breach = damages.first(where: { $0.isBreach && !$0.isRepaired }) {
            let d = breach.position - position
            let bearing = angleDelta(heading, atan2(-d.x, -d.z))
            let distance = simd_length(d)
            if objectiveBearing == nil || abs(bearing - objectiveBearing!) > 0.03 { objectiveBearing = bearing }
            if objectiveDistance == nil || abs(distance - objectiveDistance!) > 0.2 { objectiveDistance = distance }
            let height = breach.position.y + 1 - position.y
            if abs(height - objectiveHeight) > 0.2 { objectiveHeight = height }
        } else if objectiveBearing != nil {
            objectiveBearing = nil
            objectiveDistance = nil
        }
        #if DEBUG
        let state = String(format: "%.2f,%.2f,%.2f,%.3f,%.3f,%.2f,%@,%@", position.x, position.y, position.z, heading,
                           objectiveBearing ?? 0, objectiveDistance ?? -1, phase.rawValue,
                           target.map { $0.kind == .damage ? ($0.isBreach ? "breach" : "damage") : "asteroid" } ?? "none")
        if state != debugState { debugState = state }
        #endif
    }

    private func finish(_ reason: EndReason) {
        guard outcome == nil else { return }
        toolSparks.isHidden = true
        target = nil
        isHolding = false
        moveInput = .zero
        verticalInput = 0
        if phase == .active || phase == .intro { phase = .finished }
        outcome = Outcome(reason: reason, repairs: repairs, ore: ore, asteroidsMined: asteroidsMined, breachRepaired: breachRepaired)
        updateUIState()
    }

    private func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = simd_clamp((x - a) / (b - a), 0, 1)
        return t * t * (3 - 2 * t)
    }

    private func angleDelta(_ from: Float, _ to: Float) -> Float {
        var delta = to - from
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        return delta
    }

    private func approachAngle(_ current: Float, _ target: Float, rate: Float) -> Float {
        current + angleDelta(current, target) * min(1, rate)
    }
}
