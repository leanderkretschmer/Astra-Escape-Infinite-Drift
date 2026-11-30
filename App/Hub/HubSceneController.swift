import SceneKit
import SwiftUI
import simd

/// Interaktive Stelle in der Station.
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
    /// Punkt auf dem Boden, an dem der Spieler stehen muss.
    let position: SIMD3<Float>
    let isAvailable: Bool
}

/// Raumstations-Hub: freie 3D-Bewegung (Third- oder First-Person) im Korridor-Modul
/// von `StationBuilder`, mit Kollision, Kamera-Raycast und Konsolen-Erkennung.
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
    @ObservationIgnored var pitch: Float = -0.22

    @ObservationIgnored let scene = SCNScene()
    @ObservationIgnored let cameraNode = SCNNode()
    @ObservationIgnored private let avatar = AstronautFactory.make()
    @ObservationIgnored private var loop: FrameLoop?
    @ObservationIgnored private var position = SIMD3<Float>(0, 0, 9.5)
    @ObservationIgnored private var heading: Float = 0
    @ObservationIgnored private var animator: AstronautAnimator?
    /// Geglättete Laufgeschwindigkeit (Anlaufen/Abbremsen statt sofortigem Start/Stopp).
    @ObservationIgnored private var velocity: SIMD3<Float> = .zero
    @ObservationIgnored private var colliders: [FloorRect] = []
    @ObservationIgnored private var alarmLight: SCNLight?
    @ObservationIgnored private var cameraDistance: Float = 3.2
    /// Aktuell genutzter Abstand (nach Wand-Kollision, geglättet).
    @ObservationIgnored private var currentDistance: Float = 3.2
    /// Geglätteter Fokuspunkt (Kopf), damit die Kamera nicht ruckelt.
    @ObservationIgnored private var focus = SIMD3<Float>(0, 1.6, 9.5)
    /// Sekunden seit dem letzten manuellen Umsehen.
    @ObservationIgnored private var timeSinceManualLook: Float = 10

    static let defaultPitch: Float = -0.22
    /// So lange nach einem Wischen dreht die Kamera nicht automatisch nach.
    static let autoFollowDelay: Float = 0.8

    static let walkSpeed: Float = 3.2
    static let playerRadius: Float = 0.4
    static let interactionRadius: Float = 1.5

    let consoles: [HubConsole] = [
        HubConsole(id: .upgrades, title: "Holotisch", prompt: "Upgrade-Terminal öffnen",
                   symbol: "cpu", position: StationBuilder.holotablePosition + SIMD3(0, 0, 1.4), isAvailable: true),
        HubConsole(id: .escape, title: "Luftschleuse", prompt: "Escape-Run starten",
                   symbol: "door.left.hand.open", position: SIMD3(0, 0, -10.2), isAvailable: true),
        HubConsole(id: .spacewalk, title: "Wartungsluke", prompt: "Spacewalk – in Entwicklung",
                   symbol: "figure.walk.motion", position: StationBuilder.hatchPosition, isAvailable: false),
    ]

    init() {
        let builder = StationBuilder()
        scene.rootNode.addChildNode(builder.build())
        colliders = builder.colliders
        alarmLight = builder.alarmLight
        scene.background.contents = UIColor(red: 0.01, green: 0.015, blue: 0.03, alpha: 1)
        scene.lightingEnvironment.contents = StationTextures.environment
        scene.lightingEnvironment.intensity = 0.9

        scene.rootNode.addChildNode(avatar.root)
        // Stehhöhe: gestreckte Beine reichen ~1,0 m unter den Körperursprung
        avatar.body.position.y = 1.0
        avatar.shield.removeFromParentNode()
        for flame in avatar.thrusters { flame.birthRate = 0 }
        animator = AstronautAnimator(rig: avatar, mode: .ground)

        let camera = SCNCamera()
        camera.fieldOfView = 72
        camera.projectionDirection = .horizontal
        camera.zNear = 0.05
        camera.zFar = 60
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = -0.15
        camera.bloomIntensity = 0.55
        camera.bloomThreshold = 0.85
        camera.bloomBlurRadius = 8
        camera.vignettingIntensity = 0.55
        camera.vignettingPower = 0.8
        camera.screenSpaceAmbientOcclusionIntensity = 0.9
        camera.screenSpaceAmbientOcclusionRadius = 0.35
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        #if DEBUG
        // Screenshot-Hilfe: `-AstraHubPose "x,z,yaw,pitch"` und optional `-AstraHubFPV YES`
        let defaults = UserDefaults.standard
        if let pose = defaults.string(forKey: "AstraHubPose")?.split(separator: ",").compactMap({ Float(String($0)) }),
           pose.count == 4 {
            position = SIMD3(pose[0], 0, pose[1])
            yaw = pose[2]
            heading = pose[2]
            pitch = pose[3]
        }
        // `-AstraHubWalk "x,y"`: konstante Joystick-Eingabe (Auto-Follow-Kamera testen)
        if let walk = defaults.string(forKey: "AstraHubWalk")?.split(separator: ",").compactMap({ Float(String($0)) }),
           walk.count == 2 {
            moveInput = SIMD2(walk[0], walk[1])
        }
        if defaults.bool(forKey: "AstraHubFPV") { isFirstPerson = true; avatar.root.isHidden = true }
        #endif

        loop = FrameLoop { [weak self] dt in self?.frame(dt) }
        frame(0)
    }

    func start() { loop?.start() }
    func stop() { loop?.stop() }

    /// Manuelles Umsehen (Wischen). Setzt die Auto-Follow-Pause zurück.
    func look(yaw newYaw: Float, pitch newPitch: Float) {
        yaw = newYaw
        pitch = simd_clamp(newPitch, -1.1, 0.7)
        timeSinceManualLook = 0
    }

    // MARK: - Update

    private func frame(_ dt: Float) {
        let dt = min(dt, 1.0 / 20.0)

        // Bewegung relativ zur Kamerablickrichtung
        var desired = SIMD3<Float>.zero
        if simd_length(moveInput) > 0.05 {
            let forward = SIMD3<Float>(-sin(yaw), 0, -cos(yaw))
            let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
            let direction = right * moveInput.x + forward * moveInput.y
            desired = direction * Self.walkSpeed
            let targetHeading = atan2(-direction.x, -direction.z)
            heading = approachAngle(heading, targetHeading, rate: 12 * dt)
        }
        // Anlaufen/Abbremsen in ~0,2 s
        velocity += (desired - velocity) * (dt == 0 ? 1 : 1 - exp(-12 * dt))
        let previous = position
        position += velocity * dt
        resolveCollisions()

        // Animation nach der tatsächlich zurückgelegten Strecke (gegen Wände: kein Treten auf der Stelle)
        let actualSpeed = dt > 0 ? simd_length(SIMD2(position.x - previous.x, position.z - previous.z)) / dt : 0
        animator?.update(deltaTime: dt, speed: actualSpeed)

        avatar.root.simdPosition = position
        avatar.root.simdEulerAngles = SIMD3(0, heading, 0)

        timeSinceManualLook += dt
        autoFollow(dt)
        updateCamera(dt)
        updateNearbyConsole()

        // Notbeleuchtung pulsiert – die Station ist beschädigt
        let t = Float(CACurrentMediaTime())
        alarmLight?.intensity = CGFloat(30 + 150 * max(0, sin(t * 2.2)))
    }

    private func resolveCollisions() {
        let r = Self.playerRadius
        var p = SIMD2(position.x, position.z)
        let maxX = StationBuilder.halfWidth - 0.45 - r
        let maxZ = StationBuilder.halfLength - r - 0.1
        p.x = simd_clamp(p.x, -maxX, maxX)
        p.y = simd_clamp(p.y, -maxZ, maxZ)

        // Kreis gegen Rechtecke, zwei Durchläufe für Ecken
        for _ in 0..<2 {
            for rect in colliders {
                let closest = SIMD2(simd_clamp(p.x, rect.minX, rect.maxX), simd_clamp(p.y, rect.minZ, rect.maxZ))
                let delta = p - closest
                let distance = simd_length(delta)
                guard distance < r else { continue }
                if distance > 0.0001 {
                    p = closest + delta / distance * r
                } else {
                    // Mittelpunkt im Rechteck: auf kürzestem Weg hinausschieben
                    let pushes: [(Float, SIMD2<Float>)] = [
                        (p.x - rect.minX, [-1, 0]), (rect.maxX - p.x, [1, 0]),
                        (p.y - rect.minZ, [0, -1]), (rect.maxZ - p.y, [0, 1]),
                    ]
                    let best = pushes.min { $0.0 < $1.0 }!
                    p += best.1 * (best.0 + r)
                }
            }
        }
        position = SIMD3(p.x, 0, p.y)
    }

    /// Dreht die Kamera beim Laufen sanft hinter den Spieler und führt die Neigung
    /// auf den Standardwert zurück – so reicht ein Daumen zum Steuern.
    private func autoFollow(_ dt: Float) {
        let moving = simd_length(moveInput)
        guard !isFirstPerson, moving > 0.1, timeSinceManualLook > Self.autoFollowDelay else { return }
        // Rückwärtslaufen (zur Kamera hin) nicht verfolgen, sonst dreht sich alles um 180°
        guard moveInput.y > -0.35 else { return }
        var delta = heading - yaw
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        guard abs(delta) < 2.4 else { return }
        // Beim reinen Seitwärtslaufen nur langsam nachdrehen, sonst läuft man im Kreis
        let forwardShare = max(0, moveInput.y) / moving
        let rate = 2.2 * moving * (0.25 + 0.75 * forwardShare)
        yaw += delta * (1 - exp(-rate * dt))
        pitch += (Self.defaultPitch - pitch) * (1 - exp(-1.5 * dt))
    }

    private func updateCamera(_ dt: Float) {
        pitch = simd_clamp(pitch, -1.1, 0.7)
        let head = position + SIMD3(0, 1.6, 0)
        if isFirstPerson {
            focus = head
            cameraNode.simdPosition = head
            cameraNode.simdEulerAngles = SIMD3(pitch, yaw, 0)
            return
        }

        // Fokus folgt dem Kopf leicht verzögert (glättet das Wippen), aber ohne Nachschleifen
        focus = dt == 0 ? head : simd_mix(focus, head, SIMD3(repeating: 1 - exp(-18 * dt)))
        let direction = SIMD3<Float>(sin(yaw) * cos(pitch), -sin(pitch), cos(yaw) * cos(pitch))

        // Wand-Kollision: Raycast vom Kopf zur Wunschposition
        var target = cameraDistance
        let hits = scene.rootNode.hitTestWithSegment(
            from: SCNVector3(focus),
            to: SCNVector3(focus + direction * (cameraDistance + 0.3)),
            options: [
                SCNHitTestOption.categoryBitMask.rawValue: StationBuilder.collisionCategory,
                SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue,
                SCNHitTestOption.backFaceCulling.rawValue: false,
            ]
        )
        if let hit = hits.first {
            target = max(0.5, simd_distance(focus, SIMD3(hit.worldCoordinates)) - 0.3)
        }
        // Heranziehen sofort (nie durch die Wand), Zurückfahren weich
        if target < currentDistance || dt == 0 {
            currentDistance = target
        } else {
            currentDistance += (target - currentDistance) * (1 - exp(-4 * dt))
        }

        // Position direkt aus Winkel + Abstand – kein Positions-Lerp, der durch Wände schneiden könnte
        cameraNode.simdPosition = focus + direction * currentDistance
        // Up-Vektor explizit, sonst übernimmt `simdLook(at:)` eine evtl. schon gekippte Ausrichtung
        cameraNode.simdLook(at: focus + SIMD3(0, 0.1, 0), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        // Sehr nah an der Kamera: Modell ausblenden, statt hineinzuschauen
        avatar.root.opacity = currentDistance < 0.9 ? CGFloat(max(0.1, (currentDistance - 0.5) / 0.4)) : 1
    }

    private func updateNearbyConsole() {
        let flat = SIMD2(position.x, position.z)
        let nearest = consoles
            .map { ($0, simd_distance(flat, SIMD2($0.position.x, $0.position.z))) }
            .filter { $0.1 < Self.interactionRadius }
            .min { $0.1 < $1.1 }?.0
        if nearest != nearbyConsole { nearbyConsole = nearest }
    }

    private func approachAngle(_ current: Float, _ target: Float, rate: Float) -> Float {
        var delta = target - current
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        return current + delta * min(1, rate)
    }
}
