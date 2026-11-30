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
        /// Offener Stationsnotfall (ID).
        case incident(Int)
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
    /// Kamerafahrt (Schleuse, Schnellreise) aktiv: Eingaben gesperrt, Kamera übernommen.
    private(set) var isCinematic = false
    /// Name der aktuellen Sequenz-Phase (UI/Tests), leer ohne Sequenz.
    private(set) var cinematicPhase = ""
    /// Schwarzblende 0…1.
    private(set) var fade: Double = 0
    var isFirstPerson = false {
        didSet { avatar.root.isHidden = isFirstPerson }
    }

    // Eingaben (von SwiftUI gesetzt)
    /// Gleit-Eingabe: x = drehen (rechts positiv), y = vor (positiv) / zurück (negativ), je −1…1.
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
    @ObservationIgnored private(set) var airlock: EVAAirlockRig?
    @ObservationIgnored var cinematic: AirlockCinematic?
    /// Kamerawackeln 0…1 (klingt ab).
    @ObservationIgnored var shake: Float = 0
    @ObservationIgnored private let incidentRoot = SCNNode()
    @ObservationIgnored private var incidentNodes: [Int: SCNNode] = [:]
    @ObservationIgnored private(set) var incidents: [StationIncident] = []

    /// Feste Kameraneigung (leicht von oben).
    static let defaultPitch: Float = -0.24
    /// Drehgeschwindigkeit bei vollem seitlichem Wischen (rad/s).
    static let turnSpeed: Float = 2.6
    /// Rückwärtslaufen ist langsamer.
    static let backwardFactor: Float = 0.5
    /// Wie schnell die Kamera der Drehung der Figur folgt (1/s).
    static let cameraFollowRate: Float = 9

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
        scene.rootNode.addChildNode(incidentRoot)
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
        airlock = builder.airlockRig
        navGrid = NavGrid(walkable: walkable, blocked: colliders.map(\.navRect), radius: Self.playerRadius)
        consoles = Self.makeConsoles(layout, incidents: incidents)
        rebuildMarkers()
    }

    private static func makeConsoles(_ layout: StationLayout, incidents: [StationIncident]) -> [HubConsole] {
        // Notfälle zuerst: am gleichen Standpunkt haben sie Vorrang vor der normalen Konsole
        var result: [HubConsole] = incidents.map { incident in
            let location = incident.site.hubLocation
            return HubConsole(id: .incident(incident.id), title: incident.kind.title, prompt: incident.kind.prompt,
                              symbol: incident.kind.symbol, position: location.stand, focus: location.focus,
                              isAvailable: true, markerHeight: incident.kind == .hullBreach ? 2.75 : 2.45)
        }
        result += [
            HubConsole(id: .upgrades, title: "Holotisch", prompt: "Upgrade-Terminal öffnen", symbol: "cpu",
                       position: StationBuilder.holotablePosition + SIMD3(0, 0, 1.4),
                       focus: StationBuilder.holotablePosition + SIMD3(0, 1, 0), isAvailable: true, markerHeight: 2.35),
            HubConsole(id: .escape, title: "Luftschleuse", prompt: "Escape-Run starten", symbol: "door.left.hand.open",
                       position: SIMD3(0, 0, -10.2), focus: SIMD3(0, 1.6, -12), isAvailable: true, markerHeight: 3.4),
            HubConsole(id: .spacewalk, title: "EVA-Schleuse", prompt: "Spacewalk vorbereiten", symbol: "figure.walk.motion",
                       position: EVAAirlock.corridorPoint, focus: SIMD3(-4.4, 1.4, EVAAirlock.doorZ),
                       isAvailable: true, markerHeight: 2.5),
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

    // MARK: - Notfälle

    /// Offene Notfälle anzeigen (Konsolen + 3D-Effekte).
    func setIncidents(_ newIncidents: [StationIncident]) {
        guard newIncidents != incidents else { return }
        incidents = newIncidents
        let ids = Set(newIncidents.map(\.id))
        for (id, node) in incidentNodes where !ids.contains(id) {
            node.removeFromParentNode()
            incidentNodes[id] = nil
        }
        for incident in newIncidents where incidentNodes[incident.id] == nil {
            let node = IncidentEffects.make(for: incident)
            incidentRoot.addChildNode(node)
            incidentNodes[incident.id] = node
        }
        consoles = Self.makeConsoles(layout, incidents: newIncidents)
        rebuildMarkers()
        // Laufende Route zu einem behobenen Notfall abbrechen
        if case .incident(let id)? = routeConsole?.id, !ids.contains(id) { cancelRoute() }
    }

    /// Asteroideneinschlag: Erschütterung, Alarm, rotes Licht.
    func playImpact() {
        shake = 1.2
        AudioManager.shared.play(.asteroidImpact)
        Task { @MainActor in
            for _ in 0..<2 {
                try? await Task.sleep(for: .milliseconds(650))
                AudioManager.shared.play(.stationAlarm)
            }
        }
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
            var isIncident = false
            if case .incident = console.id { isIncident = true }
            let tint: UIColor = isIncident ? UIColor(red: 1, green: 0.28, blue: 0.18, alpha: 1)
                : badges.contains(console.id)
                ? UIColor(red: 1, green: 0.78, blue: 0.28, alpha: 1)
                : (locked ? UIColor(white: 0.6, alpha: 1) : UIColor(red: 0.35, green: 0.88, blue: 1, alpha: 1))
            let plane = SCNPlane(width: isIncident ? 0.55 : 0.42, height: isIncident ? 0.55 : 0.42)
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = HubGraphics.marker(symbol: console.symbol, tint: tint, badge: badges.contains(console.id) || isIncident)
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
        guard let view, cinematic == nil else { return }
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
        shake = max(0, shake - dt * 1.4)
        if cinematic != nil {
            updateCinematic(dt)
            fadeNearMarkers()
            updateMap(dt)
            let t = Float(CACurrentMediaTime())
            alarmLight?.intensity = CGFloat(30 + 150 * max(0, sin(t * 2.2)))
            return
        }

        // Bewegung relativ zur Kamerablickrichtung
        var desired = SIMD3<Float>.zero
        let forward = SIMD3<Float>(-sin(yaw), 0, -cos(yaw))
        let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
        /// Eingabe im Kamera-Raum (für die Auto-Follow-Kamera), auch beim automatischen Laufen.
        var followInput = moveInput
        if simd_length(moveInput) > 0.05 {
            if !route.isEmpty { cancelRoute() }
            faceTarget = nil
            // Drehen um die eigene Achse (rechts = Uhrzeigersinn von oben), Laufen in Blickrichtung
            heading -= moveInput.x * Self.turnSpeed * dt
            let facing = SIMD3<Float>(-sin(heading), 0, -cos(heading))
            let speed = moveInput.y >= 0 ? moveInput.y : moveInput.y * Self.backwardFactor
            desired = facing * Self.walkSpeed * speed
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

        _ = followInput
        updateCamera(dt)
        updateNearbyConsole()

        fadeNearMarkers()

        updateMap(dt)

        // Notbeleuchtung pulsiert – die Station ist beschädigt (stärker nach einem Einschlag)
        let t = Float(CACurrentMediaTime())
        alarmLight?.intensity = CGFloat(30 + 150 * max(0, sin(t * 2.2)) + 900 * shake)
    }

    private func updateMap(_ dt: Float) {
        mapTimer += dt
        if mapTimer > 0.1 || dt == 0 {
            mapTimer = 0
            let flat = SIMD2(position.x, position.z)
            if simd_distance(flat, mapPosition) > 0.05 { mapPosition = flat }
            if abs(angleDelta(mapHeading, heading)) > 0.05 { mapHeading = heading }
        }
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

    private func updateCamera(_ dt: Float) {
        // Kamera hängt fest hinter der Figur: dreht mit (leicht geglättet), feste Neigung
        yaw = dt == 0 ? heading : yaw + angleDelta(yaw, heading) * (1 - exp(-Self.cameraFollowRate * dt))
        pitch = Self.defaultPitch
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
        cameraNode.simdPosition = focus + direction * currentDistance + shakeOffset()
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

    func angleDelta(_ from: Float, _ to: Float) -> Float {
        var delta = to - from
        while delta > .pi { delta -= 2 * .pi }
        while delta < -.pi { delta += 2 * .pi }
        return delta
    }

    func approachAngle(_ current: Float, _ target: Float, rate: Float) -> Float {
        current + angleDelta(current, target) * min(1, rate)
    }
}

// MARK: - Kamerafahrten (Schleuse, Schnellreise)

extension HubSceneController {
    /// Spielt die Schleusen-Sequenz hinaus ins All; `completion` wechselt danach in den Spacewalk.
    func playAirlockExit(completion: @escaping () -> Void) {
        let walkDistance = simd_distance(SIMD2(position.x, position.z), SIMD2(EVAAirlock.corridorPoint.x, EVAAirlock.corridorPoint.z))
            + abs(EVAAirlock.corridorPoint.x - EVAAirlock.chamberPoint.x)
        var cinematic = makeCinematic(.exit, completion: completion)
        cinematic.walk = max(1.0, walkDistance / 2.6)
        begin(cinematic)
    }

    /// Rückkehr vom Spacewalk: Sequenz in umgekehrter Richtung, danach wieder Steuerung.
    func playAirlockEntry(completion: (() -> Void)? = nil) {
        position = SIMD3(EVAAirlock.outerX - 0.5, 0, EVAAirlock.doorZ)
        heading = EVAAirlock.headingIn
        airlock?.reset(innerOpen: 0, outerOpen: 1)
        fade = 1
        begin(makeCinematic(.entry, completion: completion))
    }

    /// Kurze Abblende zu einem Standpunkt (Schnellzugriff aus der Ferne).
    func quickTravel(to point: SIMD3<Float>, heading newHeading: Float, completion: (() -> Void)? = nil) {
        begin(makeCinematic(.travel(to: point, heading: newHeading), completion: completion))
    }

    /// Tippen während der Sequenz (nach dem ersten Mal erlaubt).
    func skipCinematic() {
        guard var cinematic, AirlockSequence.isSkippable else { return }
        switch cinematic.kind {
        case .exit:
            // Direkt in die Abblende springen
            cinematic.time = max(cinematic.time, cinematic.duration - 0.35)
            cinematic.fired.formUnion(0..<20)
        case .entry:
            cinematic.time = cinematic.duration
            cinematic.fired.formUnion(0..<20)
        case .travel:
            return
        }
        self.cinematic = cinematic
    }

    private func makeCinematic(_ kind: AirlockCinematic.Kind, completion: (() -> Void)?) -> AirlockCinematic {
        AirlockCinematic(kind: kind, startPosition: position, startHeading: heading,
                         startCamera: cameraNode.simdPosition, startLook: focus + SIMD3(0, 0.1, 0), completion: completion)
    }

    private func begin(_ newCinematic: AirlockCinematic) {
        cancelRoute()
        moveInput = .zero
        velocity = .zero
        faceTarget = nil
        cinematic = newCinematic
        isCinematic = true
        if case .travel = newCinematic.kind {
            cinematicPhase = "schnellreise"
        } else {
            cinematicPhase = "start"
        }
        updateCinematic(0)
    }

    func updateCinematic(_ dt: Float) {
        guard var c = cinematic else { return }
        c.time += dt
        let t = c.time
        let previous = position
        switch c.kind {
        case .exit: exitFrame(&c, t)
        case .entry: entryFrame(&c, t)
        case .travel(let point, let newHeading):
            setFade(Double(min(1, t / 0.22)) - Double(max(0, (t - 0.3) / 0.25)))
            if t >= 0.25, !c.fired.contains(0) {
                c.fired.insert(0)
                position = point
                heading = newHeading
                updateCamera(0)
            }
        }
        if case .travel = c.kind {} else {
            let speed = dt > 0 ? simd_length(SIMD2(position.x - previous.x, position.z - previous.z)) / dt : 0
            animator?.update(deltaTime: dt, speed: speed)
            avatar.root.simdPosition = position
            avatar.root.simdEulerAngles = SIMD3(0, heading, 0)
        }
        cinematic = c
        if t >= c.duration { finishCinematic() }
    }

    private func finishCinematic() {
        guard let c = cinematic else { return }
        cinematic = nil
        isCinematic = false
        cinematicPhase = ""
        switch c.kind {
        case .exit:
            AirlockSequence.markSeen()
            setFade(1)
        case .entry:
            AirlockSequence.markSeen()
            position = Self.entryEndPoint
            heading = EVAAirlock.headingIn
            avatar.root.simdPosition = position
            avatar.root.simdEulerAngles = SIMD3(0, heading, 0)
            avatar.body.simdEulerAngles = .zero
            airlock?.reset(innerOpen: 1, outerOpen: 0)
            updateCamera(0)
            setFade(0)
        case .travel:
            setFade(0)
        }
        c.completion?()
    }

    private func fire(_ c: inout AirlockCinematic, _ mark: Int, at time: Float, _ t: Float, _ action: () -> Void) {
        guard t >= time, !c.fired.contains(mark) else { return }
        c.fired.insert(mark)
        action()
    }

    private func setPhase(_ name: String) {
        if cinematicPhase != name { cinematicPhase = name }
    }

    private func setFade(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        if abs(clamped - fade) > 0.015 || ((clamped == 0 || clamped == 1) && clamped != fade) { fade = clamped }
    }

    private func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = simd_clamp((x - a) / (b - a), 0, 1)
        return t * t * (3 - 2 * t)
    }

    private func placeCinematicCamera(_ p: SIMD3<Float>, look: SIMD3<Float>) {
        cameraNode.simdPosition = p + shakeOffset()
        cameraNode.simdLook(at: look, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        avatar.root.opacity = 1
    }

    /// Hinaus: betreten, Innentür zu, Druckausgleich, Außentür auf, hinausgesogen, Abblende.
    private func exitFrame(_ c: inout AirlockCinematic, _ t: Float) {
        let w = c.walk
        let rig = airlock
        let head = SIMD3<Float>(0, 1.3, 0)
        if t < w {
            setPhase("betreten")
            // Weg: Start → vor die Tür → Kammermitte (nach Streckenanteil)
            let a = c.startPosition, b = EVAAirlock.corridorPoint, d = EVAAirlock.chamberPoint
            let l1 = simd_distance(a, b), l2 = simd_distance(b, d)
            let s = smooth(0, 1, t / w) * (l1 + l2)
            position = s < l1 ? simd_mix(a, b, SIMD3(repeating: s / max(l1, 0.001)))
                              : simd_mix(b, d, SIMD3(repeating: (s - l1) / max(l2, 0.001)))
            let target = s < l1 && l1 > 0.2 ? atan2(-(b - a).x, -(b - a).z) : EVAAirlock.headingOut
            heading = approachAngle(heading, target, rate: 0.2)
            let k = smooth(0, 1, t / w)
            placeCinematicCamera(simd_mix(c.startCamera, AirlockSequence.cameraBack, SIMD3(repeating: k)),
                                 look: simd_mix(c.startLook, position + head, SIMD3(repeating: k)))
            return
        }
        let r = t - w
        position = EVAAirlock.chamberPoint
        heading = approachAngle(heading, EVAAirlock.headingOut, rate: 0.15)
        fire(&c, 1, at: 0, r) { AudioManager.shared.play(.airlockDoorClose); Haptics.tap() }
        rig?.setInnerDoor(1 - smooth(0, 0.6, r))
        fire(&c, 2, at: 0.6, r) { AudioManager.shared.play(.stationAlarm) }
        fire(&c, 3, at: 0.8, r) { AudioManager.shared.play(.airlockHiss) }
        fire(&c, 4, at: 1.6, r) { AudioManager.shared.play(.stationAlarm) }
        let alarm: Float = r > 0.6 && r < 3.6 ? 1 : 0
        rig?.setAlarm(alarm, time: r)
        if r < 0.6 {
            setPhase("innentuer")
        } else if r < 2.4 {
            setPhase("druckausgleich")
            rig?.setFog(1, drift: SIMD3(-1.8 * smooth(0.6, 2.4, r), 0.2, 0))
        } else {
            rig?.setFog(0)
        }
        fire(&c, 5, at: 2.4, r) { AudioManager.shared.play(.airlockDoorOpen); self.shake = max(self.shake, 0.5) }
        rig?.setOuterDoor(smooth(2.4, 2.9, r))
        rig?.setVent(r > 2.5 ? 1 : 0)
        // Kamera: Blick zurück (Innentür), dann Schwenk zur Außentür
        let pan = smooth(0.7, 2.1, r)
        var camera = simd_mix(AirlockSequence.cameraBack, AirlockSequence.cameraFront, SIMD3(repeating: pan))
        var look = simd_mix(position + head, AirlockSequence.lookFront, SIMD3(repeating: pan))
        if r >= 2.9 {
            setPhase("hinaus")
            fire(&c, 6, at: 2.9, r) {
                AudioManager.shared.play(.airlockHiss)
                Haptics.launch()
                self.shake = 1
            }
            // Hinausgesogen: beschleunigt Richtung All, leicht abhebend und taumelnd
            let k = simd_clamp((r - 2.9) / 1.1, 0, 1)
            position = simd_mix(EVAAirlock.chamberPoint, SIMD3(-8.4, 0.6, EVAAirlock.doorZ), SIMD3(repeating: k * k))
            avatar.body.simdEulerAngles = SIMD3(-0.9 * k, 0, 0.4 * sin(r * 9) * k)
            look = simd_mix(AirlockSequence.lookFront, position + SIMD3(0, 1.0, 0), SIMD3(repeating: smooth(0, 0.4, k)))
            camera += SIMD3(-0.4, 0, -0.2) * k
        } else if r >= 2.4 {
            setPhase("aussentuer")
        }
        placeCinematicCamera(camera, look: look)
        setFade(Double(smooth(3.5, 4.2, r)))
    }

    /// Hinein: einschweben, Außentür zu, Druck aufbauen, Innentür auf, hinaus in den Korridor.
    private func entryFrame(_ c: inout AirlockCinematic, _ t: Float) {
        let rig = airlock
        let head = SIMD3<Float>(0, 1.3, 0)
        setFade(Double(1 - smooth(0, 0.5, t)))
        let start = SIMD3<Float>(EVAAirlock.outerX - 0.5, 0.35, EVAAirlock.doorZ)
        var camera = AirlockSequence.cameraFront
        var look = position + head
        if t < 1.0 {
            setPhase("einschweben")
            let k = 1 - pow(1 - t, 2)
            position = simd_mix(start, EVAAirlock.chamberPoint, SIMD3(repeating: k))
            avatar.body.simdEulerAngles = SIMD3(-0.5 * (1 - k), 0, 0)
            rig?.setAlarm(1, time: t)
            fire(&c, 0, at: 0, t) { AudioManager.shared.play(.airlockHiss) }
        } else {
            avatar.body.simdEulerAngles = .zero
        }
        fire(&c, 1, at: 1.0, t) { AudioManager.shared.play(.airlockDoorClose); Haptics.tap() }
        rig?.setOuterDoor(1 - smooth(1.0, 1.5, t))
        if t >= 1.0, t < 1.5 { setPhase("aussentuer") }
        if t >= 1.5, t < 2.9 {
            setPhase("druckaufbau")
            rig?.setFog(0.8)
        } else if t >= 2.9 {
            rig?.setFog(0)
        }
        fire(&c, 2, at: 1.5, t) { AudioManager.shared.play(.airlockHiss) }
        if t >= 1.0 { rig?.setAlarm(t < 2.6 ? 1 : 0, time: t) }
        fire(&c, 3, at: 2.6, t) { AudioManager.shared.play(.countdownGo) }
        fire(&c, 4, at: 2.9, t) { AudioManager.shared.play(.airlockDoorOpen) }
        rig?.setInnerDoor(smooth(2.9, 3.4, t))
        let pan = smooth(1.6, 2.8, t)
        camera = simd_mix(AirlockSequence.cameraFront, AirlockSequence.cameraBack, SIMD3(repeating: pan))
        if t >= 1.0 { look = EVAAirlock.chamberPoint + head }
        if t >= 3.3 {
            setPhase("zurueck")
            let k = smooth(3.3, 5.0, t)
            position = simd_mix(EVAAirlock.chamberPoint, Self.entryEndPoint, SIMD3(repeating: k))
            heading = EVAAirlock.headingIn
            look = position + head
            let follow = followPose()
            let blend = smooth(3.9, 5.2, t)
            camera = simd_mix(camera, follow.position, SIMD3(repeating: blend))
            look = simd_mix(look, follow.look, SIMD3(repeating: blend))
        }
        placeCinematicCamera(camera, look: look)
    }

    /// Endpunkt der Rückkehr: ein Stück im Korridor, damit die Kamera nicht in der Kammer hängt.
    static let entryEndPoint = SIMD3<Float>(0.2, 0, EVAAirlock.doorZ)

    /// Kameraposition „fest hinter der Figur“ für die aktuelle Position (ohne Glättung).
    private func followPose() -> (position: SIMD3<Float>, look: SIMD3<Float>) {
        let focus = position + SIMD3(0, 1.6, 0)
        let pitch = Self.defaultPitch
        let direction = SIMD3<Float>(sin(heading) * cos(pitch), -sin(pitch), cos(heading) * cos(pitch))
        var distance: Float = 3.2
        let hits = scene.rootNode.hitTestWithSegment(
            from: SCNVector3(focus), to: SCNVector3(focus + direction * 3.5),
            options: [
                SCNHitTestOption.categoryBitMask.rawValue: StationBuilder.collisionCategory,
                SCNHitTestOption.searchMode.rawValue: SCNHitTestSearchMode.closest.rawValue,
                SCNHitTestOption.backFaceCulling.rawValue: false,
            ]
        )
        if let hit = hits.first { distance = max(0.5, simd_distance(focus, SIMD3(hit.worldCoordinates)) - 0.3) }
        return (focus + direction * distance, focus + SIMD3(0, 0.1, 0))
    }

    func shakeOffset() -> SIMD3<Float> {
        guard shake > 0 else { return .zero }
        let t = Float(CACurrentMediaTime())
        return SIMD3(sin(t * 53), sin(t * 41 + 1), sin(t * 47 + 2)) * 0.07 * min(shake, 1)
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
