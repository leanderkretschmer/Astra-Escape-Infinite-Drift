import AstraCore
import SceneKit
import SwiftUI
import simd

/// Interaktive Stelle in der Station.
struct HubConsole: Identifiable, Equatable {
    enum Action: Hashable {
        case upgrades
        case escape
        case spacewalk
        /// Modulraum (ausgebaut) oder Modultür (noch nicht gebaut).
        case module(StationModuleID)
    }

    let id: Action
    let title: String
    let prompt: String
    let symbol: String
    /// Punkt auf dem Boden, an dem der Spieler stehen muss.
    let position: SIMD3<Float>
    /// Punkt, zu dem der Astronaut nach dem automatischen Hinlaufen blickt.
    let focus: SIMD3<Float>
    let isAvailable: Bool
    /// Höhe des schwebenden 3D-Markers über dem Boden.
    var markerHeight: Float = 2.25
}

/// Raumstations-Hub: freie 3D-Bewegung (Third- oder First-Person) im Korridor-Modul
/// von `StationBuilder` samt Modulräumen, mit Kollision, Kamera-Raycast, Konsolen-Erkennung
/// und Tap-to-Walk (A*-Wegfindung über `NavGrid`).
@MainActor
@Observable
final class HubSceneController {
    /// Ankunft an einer Konsole nach Tap-to-Walk (Zähler, damit gleiche Ziele erneut auslösen).
    struct Arrival: Equatable {
        let action: HubConsole.Action
        let serial: Int
    }

    // UI-relevanter Zustand
    private(set) var nearbyConsole: HubConsole?
    private(set) var consoles: [HubConsole] = []
    private(set) var lastArrival: Arrival?
    /// Gedrosselt (≈10 Hz) für die Minimap.
    private(set) var mapPosition = SIMD2<Float>(0, 9.5)
    private(set) var mapHeading: Float = 0
    private(set) var isAutoWalking = false
    var isFirstPerson = false {
        didSet { avatar.root.isHidden = isFirstPerson }
    }

    // Eingaben (von SwiftUI gesetzt)
    @ObservationIgnored var moveInput: SIMD2<Float> = .zero
    @ObservationIgnored var yaw: Float = 0
    @ObservationIgnored var pitch: Float = -0.22
    /// Für Projektion/Hit-Tests bei Tap-to-Walk (von `HubSceneView` gesetzt).
    @ObservationIgnored weak var view: SCNView?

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
    @ObservationIgnored private var walkable: [NavRect] = []
    @ObservationIgnored private var navGrid: NavGrid?
    @ObservationIgnored private var stationNode: SCNNode?
    private(set) var layout: StationLayout
    @ObservationIgnored private var alarmLight: SCNLight?
    @ObservationIgnored private var cameraDistance: Float = 3.2
    /// Aktuell genutzter Abstand (nach Wand-Kollision, geglättet).
    @ObservationIgnored private var currentDistance: Float = 3.2
    /// Geglätteter Fokuspunkt (Kopf), damit die Kamera nicht ruckelt.
    @ObservationIgnored private var focus = SIMD3<Float>(0, 1.6, 9.5)
    /// Sekunden seit dem letzten manuellen Umsehen.
    @ObservationIgnored private var timeSinceManualLook: Float = 10

    // Tap-to-Walk
    @ObservationIgnored private var route: [SIMD2<Float>] = []
    @ObservationIgnored private var routeConsole: HubConsole?
    @ObservationIgnored private var faceTarget: Float?
    @ObservationIgnored private var stuckTime: Float = 0
    @ObservationIgnored private var arrivalSerial = 0
    @ObservationIgnored private let targetMarker = SCNNode()
    @ObservationIgnored private let markerRoot = SCNNode()
    @ObservationIgnored private var markerNodes: [HubConsole.Action: SCNNode] = [:]
    @ObservationIgnored private var badges: Set<HubConsole.Action> = []
    @ObservationIgnored private var mapTimer: Float = 0

    static let defaultPitch: Float = -0.22
    /// So lange nach einem Wischen dreht die Kamera nicht automatisch nach.
    static let autoFollowDelay: Float = 0.8

    static let walkSpeed: Float = 3.2
    static let playerRadius: Float = 0.4
    static let interactionRadius: Float = 1.5

    init(layout: StationLayout = .empty) {
        self.layout = layout
        scene.background.contents = UIColor(red: 0.01, green: 0.015, blue: 0.03, alpha: 1)
        scene.lightingEnvironment.contents = StationTextures.environment
        scene.lightingEnvironment.intensity = 0.9
        buildStation(layout)

        scene.rootNode.addChildNode(avatar.root)
        // Stehhöhe: gestreckte Beine reichen ~1,0 m unter den Körperursprung
        avatar.body.position.y = 1.0
        avatar.shield.removeFromParentNode()
        for flame in avatar.thrusters { flame.birthRate = 0 }
        animator = AstronautAnimator(rig: avatar, mode: .ground)

        scene.rootNode.addChildNode(markerRoot)
        buildTargetMarker()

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
        // `-AstraHubWalkTo "x,z"`: Tap-to-Walk zu einem Bodenpunkt testen
        if let target = defaults.string(forKey: "AstraHubWalkTo")?.split(separator: ",").compactMap({ Float(String($0)) }),
           target.count == 2 {
            walk(toFloor: SIMD2(target[0], target[1]))
        }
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

    // MARK: - Station (Neu-)Aufbau

    /// Baut die Station neu, wenn sich Module geändert haben (Bau begonnen/abgeschlossen).
    func rebuild(layout newLayout: StationLayout) {
        guard newLayout != layout else { return }
        layout = newLayout
        buildStation(newLayout)
        // Falls der Spieler in einem nicht mehr begehbaren Bereich stand
        resolveCollisions()
        if let target = route.last { walk(toFloor: target, console: routeConsole) }
    }

    private func buildStation(_ layout: StationLayout) {
        stationNode?.removeFromParentNode()
        let builder = StationBuilder(layout: layout)
        let node = builder.build()
        scene.rootNode.addChildNode(node)
        stationNode = node
        colliders = builder.colliders
        walkable = builder.walkable
        alarmLight = builder.alarmLight
        navGrid = NavGrid(walkable: walkable, blocked: colliders.map(\.navRect), radius: Self.playerRadius)
        consoles = Self.makeConsoles(layout)
        rebuildMarkers()
    }

    private static func makeConsoles(_ layout: StationLayout) -> [HubConsole] {
        var result: [HubConsole] = [
            HubConsole(id: .upgrades, title: "Holotisch", prompt: "Upgrade-Terminal öffnen", symbol: "cpu",
                       position: StationBuilder.holotablePosition + SIMD3(0, 0, 1.4),
                       focus: StationBuilder.holotablePosition + SIMD3(0, 1, 0), isAvailable: true, markerHeight: 2.35),
            HubConsole(id: .escape, title: "Luftschleuse", prompt: "Escape-Run starten", symbol: "door.left.hand.open",
                       position: SIMD3(0, 0, -10.2), focus: SIMD3(0, 1.6, -12), isAvailable: true, markerHeight: 3.4),
            HubConsole(id: .spacewalk, title: "Wartungsluke", prompt: "Spacewalk vorbereiten", symbol: "figure.walk.motion",
                       position: StationBuilder.hatchPosition, focus: StationBuilder.hatchPosition + SIMD3(0.95, 0.8, 0),
                       isAvailable: true, markerHeight: 2.0),
        ]
        for room in ModuleRoom.all {
            let definition = StationCatalog.definition(room.id)
            switch layout.state(room.id) {
            case .built:
                result.append(HubConsole(id: .module(room.id), title: definition.title, prompt: "\(definition.title) öffnen",
                                         symbol: definition.symbol, position: room.consolePoint, focus: room.focusPoint,
                                         isAvailable: true, markerHeight: 2.2))
            case .constructing:
                result.append(HubConsole(id: .module(room.id), title: definition.title, prompt: "Baufortschritt ansehen",
                                         symbol: "hammer.fill", position: room.doorConsolePoint,
                                         focus: SIMD3(room.side * 4, 1.2, room.doorZ), isAvailable: true, markerHeight: 2.0))
            case .locked:
                result.append(HubConsole(id: .module(room.id), title: "\(definition.title) – nicht gebaut",
                                         prompt: "\(definition.title) bauen", symbol: "lock.fill",
                                         position: room.doorConsolePoint, focus: SIMD3(room.side * 4, 1.2, room.doorZ),
                                         isAvailable: true, markerHeight: 2.0))
            }
        }
        return result
    }

    // MARK: - Marker

    /// Setzt, welche Konsolen ein Abzeichen tragen (Produktion bereit, Minispiel frei …).
    func setBadges(_ newBadges: Set<HubConsole.Action>) {
        guard newBadges != badges else { return }
        badges = newBadges
        rebuildMarkers()
    }

    private func rebuildMarkers() {
        markerRoot.childNodes.forEach { $0.removeFromParentNode() }
        markerNodes = [:]
        for console in consoles {
            var locked = false
            if case .module(let id) = console.id, layout.state(id).level == 0 { locked = true }
            let tint: UIColor = badges.contains(console.id)
                ? UIColor(red: 1, green: 0.78, blue: 0.28, alpha: 1)
                : (locked ? UIColor(white: 0.6, alpha: 1) : UIColor(red: 0.35, green: 0.88, blue: 1, alpha: 1))
            let plane = SCNPlane(width: 0.42, height: 0.42)
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = HubGraphics.marker(symbol: console.symbol, tint: tint, badge: badges.contains(console.id))
            material.writesToDepthBuffer = false
            material.isDoubleSided = true
            plane.materials = [material]
            let node = SCNNode(geometry: plane)
            node.simdPosition = console.position + SIMD3(0, console.markerHeight, 0)
            node.constraints = [SCNBillboardConstraint()]
            node.renderingOrder = 10
            let bob = SCNAction.moveBy(x: 0, y: 0.08, z: 0, duration: 1.2)
            bob.timingMode = .easeInEaseOut
            node.runAction(.repeatForever(.sequence([bob, bob.reversed()])))
            markerRoot.addChildNode(node)
            markerNodes[console.id] = node
        }
    }

    private func buildTargetMarker() {
        let ring = SCNTube(innerRadius: 0.28, outerRadius: 0.36, height: 0.01)
        ring.radialSegmentCount = 32
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor(red: 0.35, green: 0.88, blue: 1, alpha: 0.9)
        material.emission.contents = material.diffuse.contents
        material.blendMode = .add
        material.writesToDepthBuffer = false
        ring.materials = [material]
        targetMarker.geometry = ring
        targetMarker.isHidden = true
        let pulse = SCNAction.sequence([.scale(to: 1.25, duration: 0.5), .scale(to: 0.9, duration: 0.5)])
        targetMarker.runAction(.repeatForever(pulse))
        scene.rootNode.addChildNode(targetMarker)
    }

    // MARK: - Tap-to-Walk

    /// Tippen auf den Bildschirm: Konsolen-Marker/-Objekt → hinlaufen, sonst zum Bodenpunkt laufen.
    func handleTap(at point: CGPoint) {
        guard let view else { return }
        // 1. Marker in Bildschirmnähe (großzügige Trefferfläche für Daumen)
        var best: (HubConsole, CGFloat)?
        for console in consoles {
            guard let node = markerNodes[console.id] else { continue }
            let projected = view.projectPoint(node.presentation.worldPosition)
            guard projected.z > 0, projected.z < 1 else { continue }
            let distance = hypot(CGFloat(projected.x) - point.x, CGFloat(projected.y) - point.y)
            if distance < 40, distance < (best?.1 ?? .infinity), isVisible(node.presentation.simdWorldPosition) {
                best = (console, distance)
            }
        }
        if let best {
            walk(to: best.0)
            return
        }
        // 2. Geometrie treffen (Boden, Möbel, Wände)
        let hits = view.hitTest(point, options: [
            .categoryBitMask: StationBuilder.collisionCategory,
            .searchMode: SCNHitTestSearchMode.closest.rawValue,
            .backFaceCulling: true,
        ])
        guard let hit = hits.first else { return }
        let world = SIMD3<Float>(hit.worldCoordinates)
        if let console = consoles.first(where: {
            simd_distance(SIMD2(world.x, world.z), SIMD2($0.focus.x, $0.focus.z)) < 0.9 && world.y > 0.3
        }) {
            walk(to: console)
            return
        }
        walk(toFloor: SIMD2(world.x, world.z))
    }

    /// Kein Wandstück zwischen Kamera und Punkt?
    private func isVisible(_ point: SIMD3<Float>) -> Bool {
        let from = cameraNode.simdWorldPosition
        let hits = scene.rootNode.hitTestWithSegment(from: SCNVector3(from), to: SCNVector3(point), options: [
            SCNHitTestOption.categoryBitMask.rawValue: StationBuilder.collisionCategory,
            SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.any.rawValue,
        ])
        return hits.isEmpty
    }

    func walk(to console: HubConsole) {
        walk(toFloor: SIMD2(console.position.x, console.position.z), console: console)
    }

    func walk(to action: HubConsole.Action) {
        guard let console = consoles.first(where: { $0.id == action }) else { return }
        walk(to: console)
    }

    func walk(toFloor target: SIMD2<Float>, console: HubConsole? = nil) {
        guard let grid = navGrid,
              let path = grid.path(from: SIMD2(position.x, position.z), to: target), let goal = path.last else {
            cancelRoute()
            return
        }
        route = path
        routeConsole = console
        faceTarget = nil
        stuckTime = 0
        isAutoWalking = true
        targetMarker.simdPosition = SIMD3(goal.x, 0.02, goal.y)
        targetMarker.isHidden = false
    }

    func cancelRoute() {
        route = []
        routeConsole = nil
        targetMarker.isHidden = true
        if isAutoWalking { isAutoWalking = false }
    }

    // MARK: - Update

    private func frame(_ dt: Float) {
        let dt = min(dt, 1.0 / 20.0)

        // Bewegung relativ zur Kamerablickrichtung
        var desired = SIMD3<Float>.zero
        let forward = SIMD3<Float>(-sin(yaw), 0, -cos(yaw))
        let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
        /// Eingabe im Kamera-Raum (für die Auto-Follow-Kamera), auch beim automatischen Laufen.
        var followInput = moveInput
        if simd_length(moveInput) > 0.05 {
            if !route.isEmpty { cancelRoute() }
            faceTarget = nil
            let direction = right * moveInput.x + forward * moveInput.y
            desired = direction * Self.walkSpeed
            let targetHeading = atan2(-direction.x, -direction.z)
            heading = approachAngle(heading, targetHeading, rate: 12 * dt)
        } else if !route.isEmpty {
            let flat = SIMD2(position.x, position.z)
            if route.count > 1, simd_distance(flat, route[0]) < 0.3 { route.removeFirst() }
            let target = route[0]
            let toTarget = target - flat
            let distance = simd_length(toTarget)
            if route.count == 1, distance < 0.1 {
                arrive()
            } else {
                let dir2 = toTarget / max(distance, 0.0001)
                let direction = SIMD3(dir2.x, 0, dir2.y)
                let slow = route.count == 1 ? min(1, distance / 0.7) : 1
                desired = direction * Self.walkSpeed * max(slow, 0.25)
                heading = approachAngle(heading, atan2(-direction.x, -direction.z), rate: 12 * dt)
                followInput = SIMD2(simd_dot(direction, right), simd_dot(direction, forward))
            }
        }
        if let face = faceTarget {
            heading = approachAngle(heading, face, rate: 8 * dt)
            if abs(angleDelta(heading, face)) < 0.02 { faceTarget = nil }
        }
        // Anlaufen/Abbremsen in ~0,2 s
        velocity += (desired - velocity) * (dt == 0 ? 1 : 1 - exp(-12 * dt))
        let previous = position
        position += velocity * dt
        resolveCollisions()

        // Animation nach der tatsächlich zurückgelegten Strecke (gegen Wände: kein Treten auf der Stelle)
        let actualSpeed = dt > 0 ? simd_length(SIMD2(position.x - previous.x, position.z - previous.z)) / dt : 0
        animator?.update(deltaTime: dt, speed: actualSpeed)

        // Hängt das automatische Laufen fest (z. B. Tür wurde geschlossen)? Dann abbrechen.
        if !route.isEmpty, dt > 0 {
            stuckTime = actualSpeed < 0.3 ? stuckTime + dt : 0
            if stuckTime > 0.8 { cancelRoute() }
        }

        avatar.root.simdPosition = position
        avatar.root.simdEulerAngles = SIMD3(0, heading, 0)

        timeSinceManualLook += dt
        autoFollow(dt, input: followInput)
        updateCamera(dt)
        updateNearbyConsole()

        fadeNearMarkers()

        mapTimer += dt
        if mapTimer > 0.1 || dt == 0 {
            mapTimer = 0
            let flat = SIMD2(position.x, position.z)
            if simd_distance(flat, mapPosition) > 0.05 { mapPosition = flat }
            if abs(angleDelta(mapHeading, heading)) > 0.05 { mapHeading = heading }
        }

        // Notbeleuchtung pulsiert – die Station ist beschädigt
        let t = Float(CACurrentMediaTime())
        alarmLight?.intensity = CGFloat(30 + 150 * max(0, sin(t * 2.2)))
    }

    /// Marker direkt vor der Kamera ausblenden (sonst füllen sie den Bildschirm).
    private func fadeNearMarkers() {
        let camera = cameraNode.simdPosition
        for node in markerNodes.values {
            let d = simd_distance(camera, node.simdPosition)
            node.opacity = CGFloat(simd_clamp((d - 1.6) / 1.4, 0, 1))
        }
    }

    private func arrive() {
        let console = routeConsole
        cancelRoute()
        guard let console else { return }
        let toFocus = SIMD2(console.focus.x - position.x, console.focus.z - position.z)
        if simd_length(toFocus) > 0.05 { faceTarget = atan2(-toFocus.x, -toFocus.y) }
        arrivalSerial += 1
        lastArrival = Arrival(action: console.id, serial: arrivalSerial)
    }

    private func resolveCollisions() {
        let r = Self.playerRadius
        var p = SIMD2(position.x, position.z)
        p = clampToWalkable(p)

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
        p = clampToWalkable(p)
        position = SIMD3(p.x, 0, p.y)
    }

    /// Hält den Mittelpunkt in der Vereinigung der begehbaren Rechtecke (Korridor, Türen, Räume).
    private func clampToWalkable(_ p: SIMD2<Float>) -> SIMD2<Float> {
        guard !walkable.isEmpty, !walkable.contains(where: { $0.contains(p) }) else { return p }
        return walkable.map { $0.clamped(p) }.min { simd_distance($0, p) < simd_distance($1, p) } ?? p
    }

    /// Dreht die Kamera beim Laufen sanft hinter den Spieler und führt die Neigung
    /// auf den Standardwert zurück – so reicht ein Daumen zum Steuern.
    private func autoFollow(_ dt: Float, input: SIMD2<Float>) {
        let moving = simd_length(input)
        guard !isFirstPerson, moving > 0.1, timeSinceManualLook > Self.autoFollowDelay else { return }
        // Rückwärtslaufen (zur Kamera hin) nicht verfolgen, sonst dreht sich alles um 180°
        guard input.y > -0.35 else { return }
        let delta = angleDelta(yaw, heading)
        guard abs(delta) < 2.4 else { return }
        // Beim reinen Seitwärtslaufen nur langsam nachdrehen, sonst läuft man im Kreis
        let forwardShare = max(0, input.y) / moving
        let rate = 2.2 * min(moving, 1) * (0.25 + 0.75 * forwardShare)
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

/// SCNView-Wrapper für den Hub, der die View an den Controller weitergibt
/// (Projektion und Hit-Tests für Tap-to-Walk).
struct HubSceneView: UIViewRepresentable {
    let hub: HubSceneController

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.scene = hub.scene
        view.pointOfView = hub.cameraNode
        view.rendersContinuously = true
        view.isPlaying = true
        view.preferredFramesPerSecond = 120
        view.antialiasingMode = .multisampling2X
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.isJitteringEnabled = false
        hub.view = view
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        if view.scene !== hub.scene { view.scene = hub.scene }
        if view.pointOfView !== hub.cameraNode { view.pointOfView = hub.cameraNode }
        hub.view = view
    }

    static func dismantleUIView(_ view: SCNView, coordinator: ()) {
        view.isPlaying = false
        view.scene = nil
    }
}
