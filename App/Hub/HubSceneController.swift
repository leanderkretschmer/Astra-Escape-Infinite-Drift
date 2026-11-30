import SceneKit
import SwiftUI
import simd

/// Interaktive Konsole in der Station.
struct HubConsole: Identifiable, Equatable {
    enum Action: Equatable {
        case upgrades
        case escape
        case spacewalk
    }

    let id: Action
    let title: String
    let prompt: String
    let symbol: String
    let position: SIMD3<Float>
    let isAvailable: Bool
}

/// Raumstations-Hub: freie 3D-Bewegung (Third- oder First-Person) mit Konsolen.
@MainActor
@Observable
final class HubSceneController {
    // UI-relevanter Zustand
    private(set) var nearbyConsole: HubConsole?
    var isFirstPerson = false {
        didSet { avatar.root.isHidden = isFirstPerson }
    }

    // Eingaben (von SwiftUI gesetzt)
    @ObservationIgnored var moveInput: SIMD2<Float> = .zero
    @ObservationIgnored var yaw: Float = 0
    @ObservationIgnored var pitch: Float = -0.25

    @ObservationIgnored let scene = SCNScene()
    @ObservationIgnored let cameraNode = SCNNode()
    @ObservationIgnored private let avatar = AstronautFactory.make()
    @ObservationIgnored private var loop: FrameLoop?
    @ObservationIgnored private var position = SIMD3<Float>(0, 0, 3)
    @ObservationIgnored private var heading: Float = 0
    @ObservationIgnored private var walkTime: Float = 0
    @ObservationIgnored private var alarmLight = SCNLight()

    static let roomRadius: Float = 9
    static let walkSpeed: Float = 3.4

    let consoles: [HubConsole] = [
        HubConsole(id: .upgrades, title: "Upgrade-Terminal", prompt: "Terminal öffnen",
                   symbol: "cpu", position: SIMD3(0, 0, -6.5), isAvailable: true),
        HubConsole(id: .escape, title: "Luftschleuse", prompt: "Escape-Run starten",
                   symbol: "door.left.hand.open", position: SIMD3(7.2, 0, 0), isAvailable: true),
        HubConsole(id: .spacewalk, title: "Wartungsschleuse", prompt: "Spacewalk – in Entwicklung",
                   symbol: "figure.walk.motion", position: SIMD3(-7.2, 0, 0), isAvailable: false),
    ]

    init() {
        buildStation()
        scene.rootNode.addChildNode(avatar.root)
        avatar.body.position.y = 0.95
        avatar.shield.removeFromParentNode()
        for flame in avatar.thrusters { flame.birthRate = 0 }

        let camera = SCNCamera()
        camera.fieldOfView = 70
        camera.projectionDirection = .horizontal
        camera.zNear = 0.05
        camera.zFar = 200
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.bloomIntensity = 0.4
        camera.bloomThreshold = 1.0
        camera.vignettingIntensity = 0.5
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        loop = FrameLoop { [weak self] dt in self?.frame(dt) }
        frame(0)
    }

    func start() { loop?.start() }
    func stop() { loop?.stop() }

    // MARK: - Update

    private func frame(_ dt: Float) {
        let dt = min(dt, 1.0 / 20.0)

        // Bewegung relativ zur Kamerablickrichtung
        if simd_length(moveInput) > 0.05 {
            let forward = SIMD3<Float>(-sin(yaw), 0, -cos(yaw))
            let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
            let direction = right * moveInput.x + forward * moveInput.y
            position += direction * Self.walkSpeed * dt
            let targetHeading = atan2(-direction.x, -direction.z)
            heading = approachAngle(heading, targetHeading, rate: 12 * dt)
            walkTime += dt * simd_length(moveInput) * 9
        }
        resolveCollisions()

        avatar.root.simdPosition = position
        avatar.root.simdEulerAngles = SIMD3(0, heading, 0)
        // Leichtes Schweben/Wippen (Magnetstiefel bei geringer Schwerkraft)
        avatar.body.position.y = 0.95 + sin(walkTime) * 0.04

        updateCamera(dt)
        updateNearbyConsole()

        // Notbeleuchtung pulsiert – die Station ist beschädigt
        let t = Float(CACurrentMediaTime())
        alarmLight.intensity = CGFloat(40 + 110 * max(0, sin(t * 2.2)))
    }

    private func resolveCollisions() {
        let radius: Float = 0.45
        var flat = SIMD2(position.x, position.z)
        let maxR = Self.roomRadius - radius - 0.4
        if simd_length(flat) > maxR {
            flat = simd_normalize(flat) * maxR
        }
        for console in consoles {
            let c = SIMD2(console.position.x, console.position.z)
            let delta = flat - c
            let minDistance: Float = 0.9 + radius
            let d = simd_length(delta)
            if d < minDistance, d > 0.0001 {
                flat = c + delta / d * minDistance
            }
        }
        position = SIMD3(flat.x, 0, flat.y)
    }

    private func updateCamera(_ dt: Float) {
        pitch = simd_clamp(pitch, -1.1, 0.6)
        let head = position + SIMD3(0, 1.55, 0)
        if isFirstPerson {
            cameraNode.simdPosition = head
            cameraNode.simdEulerAngles = SIMD3(pitch, yaw, 0)
        } else {
            let distance: Float = 3.6
            let offset = SIMD3<Float>(
                sin(yaw) * cos(pitch),
                -sin(pitch),
                cos(yaw) * cos(pitch)
            ) * distance
            var desired = head + offset
            // Kamera nicht durch die Außenwand schieben
            let flat = SIMD2(desired.x, desired.z)
            let limit = Self.roomRadius - 0.4
            if simd_length(flat) > limit {
                let clamped = simd_normalize(flat) * limit
                desired = SIMD3(clamped.x, desired.y, clamped.y)
            }
            desired.y = simd_clamp(desired.y, 0.4, 4.4)
            cameraNode.simdPosition = simd_mix(cameraNode.simdPosition, desired, SIMD3(repeating: min(1, dt * 14 + (dt == 0 ? 1 : 0))))
            cameraNode.simdLook(at: head)
        }
    }

    private func updateNearbyConsole() {
        let flat = SIMD2(position.x, position.z)
        let nearest = consoles
            .map { ($0, simd_distance(flat, SIMD2($0.position.x, $0.position.z))) }
            .filter { $0.1 < 2.1 }
            .min { $0.1 < $1.1 }?.0
        if nearest != nearbyConsole { nearbyConsole = nearest }
    }

    private func approachAngle(_ current: Float, _ target: Float, rate: Float) -> Float {
        var delta = target - current
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        return current + delta * min(1, rate)
    }

    // MARK: - Stationsaufbau

    private func buildStation() {
        scene.background.contents = UIColor(red: 0.01, green: 0.015, blue: 0.03, alpha: 1)

        let floorMaterial = MeshLibrary.hullMaterial(UIColor(red: 0.16, green: 0.18, blue: 0.22, alpha: 1), metal: 0.4)
        floorMaterial.roughness.contents = 0.75
        let floor = SCNCylinder(radius: CGFloat(Self.roomRadius), height: 0.2)
        floor.radialSegmentCount = 32
        floor.materials = [floorMaterial]
        let floorNode = SCNNode(geometry: floor)
        floorNode.position.y = -0.1
        scene.rootNode.addChildNode(floorNode)

        // Bodenmarkierungs-Ringe
        for r: CGFloat in [3, 6] {
            let ring = SCNTorus(ringRadius: r, pipeRadius: 0.02)
            ring.ringSegmentCount = 64
            ring.materials = [MeshLibrary.emissive(UIColor(Theme.accent).withAlphaComponent(0.35))]
            let node = SCNNode(geometry: ring)
            node.position.y = 0.01
            scene.rootNode.addChildNode(node)
        }

        let wallMaterial = MeshLibrary.hullMaterial(UIColor(red: 0.3, green: 0.33, blue: 0.38, alpha: 1), metal: 0.5)
        wallMaterial.isDoubleSided = true
        let wall = SCNTube(innerRadius: CGFloat(Self.roomRadius), outerRadius: CGFloat(Self.roomRadius) + 0.3, height: 5)
        wall.radialSegmentCount = 24
        wall.materials = [wallMaterial]
        let wallNode = SCNNode(geometry: wall)
        wallNode.position.y = 2.5
        scene.rootNode.addChildNode(wallNode)

        let ceiling = SCNCylinder(radius: CGFloat(Self.roomRadius) + 0.3, height: 0.2)
        ceiling.radialSegmentCount = 24
        let ceilingMaterial = MeshLibrary.hullMaterial(UIColor(red: 0.12, green: 0.13, blue: 0.16, alpha: 1), metal: 0.2)
        ceilingMaterial.roughness.contents = 0.9
        ceiling.materials = [ceilingMaterial]
        let ceilingNode = SCNNode(geometry: ceiling)
        ceilingNode.position.y = 5
        scene.rootNode.addChildNode(ceilingNode)

        // Wandstreben
        for i in 0..<12 {
            let angle = Float(i) / 12 * 2 * .pi
            let rib = SCNBox(width: 0.35, height: 5, length: 0.25, chamferRadius: 0.03)
            rib.materials = [MeshLibrary.hullMaterial(UIColor(white: 0.22, alpha: 1))]
            let node = SCNNode(geometry: rib)
            node.position = SCNVector3(sin(angle) * (Self.roomRadius - 0.1), 2.5, cos(angle) * (Self.roomRadius - 0.1))
            node.eulerAngles.y = angle
            scene.rootNode.addChildNode(node)
        }

        // Beobachtungsfenster mit Sternen
        let window = SCNPlane(width: 4, height: 2)
        let windowMaterial = SCNMaterial()
        windowMaterial.lightingModel = .constant
        windowMaterial.diffuse.contents = SpaceBackdrop.starfield
        windowMaterial.diffuse.contentsTransform = SCNMatrix4MakeScale(0.3, 0.4, 1)
        window.materials = [windowMaterial]
        let windowNode = SCNNode(geometry: window)
        windowNode.position = SCNVector3(0, 2.8, Self.roomRadius - 0.05)
        windowNode.eulerAngles.y = .pi
        scene.rootNode.addChildNode(windowNode)

        for console in consoles {
            scene.rootNode.addChildNode(makeConsole(console))
        }

        // Licht
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 340
        ambient.light?.color = UIColor(red: 0.45, green: 0.5, blue: 0.65, alpha: 1)
        scene.rootNode.addChildNode(ambient)

        // Deckenstrahler (Spot nach unten) + gerichtetes Fülllicht – keine Hotspots an der Decke
        let main = SCNNode()
        main.light = SCNLight()
        main.light?.type = .spot
        main.light?.intensity = 900
        main.light?.spotInnerAngle = 50
        main.light?.spotOuterAngle = 120
        main.light?.color = UIColor(red: 0.75, green: 0.88, blue: 1, alpha: 1)
        main.position = SCNVector3(0, 4.8, 0)
        main.eulerAngles.x = -.pi / 2
        scene.rootNode.addChildNode(main)

        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 380
        fill.light?.color = UIColor(red: 0.8, green: 0.85, blue: 1, alpha: 1)
        fill.eulerAngles = SCNVector3(-0.6, 0.4, 0)
        scene.rootNode.addChildNode(fill)

        alarmLight.type = .omni
        alarmLight.color = UIColor(red: 1, green: 0.15, blue: 0.1, alpha: 1)
        alarmLight.attenuationEndDistance = 12
        let alarmNode = SCNNode()
        alarmNode.light = alarmLight
        alarmNode.position = SCNVector3(-5, 4, 5)
        scene.rootNode.addChildNode(alarmNode)

        // Beschädigtes Paneel mit Funkenflug
        let sparks = SpaceBackdrop.burst(color: UIColor(red: 1, green: 0.75, blue: 0.3, alpha: 1), count: 60, speed: 3)
        sparks.loops = true
        sparks.emissionDuration = 0.08
        sparks.idleDuration = 1.6
        sparks.idleDurationVariation = 1.2
        sparks.isAffectedByGravity = true
        sparks.acceleration = SCNVector3(0, -6, 0)
        sparks.spreadingAngle = 60
        sparks.emittingDirection = SCNVector3(0, -1, -0.4)
        sparks.particleSize = 0.05
        let sparkNode = SCNNode()
        sparkNode.position = SCNVector3(-5.6, 3.6, 6.3)
        sparkNode.addParticleSystem(sparks)
        scene.rootNode.addChildNode(sparkNode)
    }

    private func makeConsole(_ console: HubConsole) -> SCNNode {
        let root = SCNNode()
        root.simdPosition = console.position
        // Konsole schaut zur Raummitte
        root.eulerAngles.y = atan2(-console.position.x, -console.position.z) + .pi

        let color: UIColor = switch console.id {
        case .upgrades: UIColor(Theme.accent)
        case .escape: UIColor(red: 0.35, green: 1, blue: 0.5, alpha: 1)
        case .spacewalk: UIColor(red: 1, green: 0.6, blue: 0.2, alpha: 1)
        }

        if console.id == .upgrades {
            let base = SCNBox(width: 1.4, height: 1.0, length: 0.7, chamferRadius: 0.06)
            base.materials = [MeshLibrary.hullMaterial(UIColor(white: 0.3, alpha: 1))]
            let baseNode = SCNNode(geometry: base)
            baseNode.position.y = 0.5
            root.addChildNode(baseNode)

            let screen = SCNBox(width: 1.3, height: 0.75, length: 0.05, chamferRadius: 0.02)
            screen.materials = [MeshLibrary.emissive(color.withAlphaComponent(0.85))]
            let screenNode = SCNNode(geometry: screen)
            screenNode.position = SCNVector3(0, 1.35, -0.1)
            screenNode.eulerAngles.x = 0.35
            root.addChildNode(screenNode)

            // Hologramm über dem Terminal
            let holo = SCNBox(width: 0.35, height: 0.35, length: 0.35, chamferRadius: 0)
            let holoMaterial = MeshLibrary.emissive(color.withAlphaComponent(0.5))
            holoMaterial.fillMode = .lines
            holo.materials = [holoMaterial]
            let holoNode = SCNNode(geometry: holo)
            holoNode.position.y = 2.1
            holoNode.runAction(.repeatForever(.rotateBy(x: 0.5, y: .pi * 2, z: 0, duration: 4)))
            root.addChildNode(holoNode)
        } else {
            // Schleusentor in der Wand
            let frame = SCNBox(width: 2.4, height: 3.2, length: 0.4, chamferRadius: 0.1)
            frame.materials = [MeshLibrary.hullMaterial(UIColor(white: 0.25, alpha: 1))]
            let frameNode = SCNNode(geometry: frame)
            frameNode.position = SCNVector3(0, 1.6, 1.4)
            root.addChildNode(frameNode)

            let door = SCNBox(width: 1.8, height: 2.7, length: 0.1, chamferRadius: 0.05)
            door.materials = [MeshLibrary.hullMaterial(UIColor(white: 0.5, alpha: 1))]
            let doorNode = SCNNode(geometry: door)
            doorNode.position = SCNVector3(0, 1.45, 1.17)
            root.addChildNode(doorNode)

            let stripe = SCNBox(width: 1.8, height: 0.12, length: 0.02, chamferRadius: 0)
            stripe.materials = [MeshLibrary.emissive(color)]
            let stripeNode = SCNNode(geometry: stripe)
            stripeNode.position = SCNVector3(0, 2.9, 1.1)
            root.addChildNode(stripeNode)
        }

        // Interaktionsring am Boden
        let ring = SCNTorus(ringRadius: 0.95, pipeRadius: 0.03)
        ring.materials = [MeshLibrary.emissive(color.withAlphaComponent(console.isAvailable ? 0.9 : 0.35))]
        let ringNode = SCNNode(geometry: ring)
        ringNode.position = SCNVector3(0, 0.02, -1.2)
        if console.isAvailable {
            ringNode.runAction(.repeatForever(.sequence([.fadeOpacity(to: 0.35, duration: 0.9), .fadeOpacity(to: 1, duration: 0.9)])))
        }
        root.addChildNode(ringNode)
        return root
    }
}
