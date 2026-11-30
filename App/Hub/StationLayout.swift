import AstraCore
import simd

/// Ausbauzustand eines Modulraums aus Sicht des 3D-Hubs.
enum ModuleRoomState: Equatable {
    case locked
    case constructing
    case built(level: Int)

    var level: Int {
        if case .built(let level) = self { return level }
        return 0
    }
}

/// Momentaufnahme der Station für den `StationBuilder` (nur was die Geometrie beeinflusst).
struct StationLayout: Equatable {
    var modules: [StationModuleID: ModuleRoomState]

    static let empty = StationLayout(modules: [:])

    func state(_ id: StationModuleID) -> ModuleRoomState { modules[id] ?? .locked }

    @MainActor
    init(station: StationManager) {
        var modules: [StationModuleID: ModuleRoomState] = [:]
        for id in StationModuleID.allCases {
            if station.isBuilt(id) {
                modules[id] = .built(level: station.level(of: id))
            } else if station.isUnderConstruction(id) {
                modules[id] = .constructing
            } else {
                modules[id] = .locked
            }
        }
        self.modules = modules
    }

    init(modules: [StationModuleID: ModuleRoomState]) {
        self.modules = modules
    }
}

/// Lage eines Modul-Anbauraums: Seitentür im Korridor (zwischen zwei Rippen) und
/// ein 5 m tiefer Raum außerhalb der Korridorwand.
///
///     links (−X)                    Korridor                     rechts (+X)
///     Observatorium  ← Tür z −8 │                  │ Tür z −4 → Hydroponik
///     Reaktor        ← Tür z +4 │                  │ Tür z +4 → Werkstatt
///                               │                  │ Tür z +8 → Hangar/EVA
struct ModuleRoom {
    let id: StationModuleID
    /// −1 = linke Wand, +1 = rechte Wand.
    let side: Float
    let doorZ: Float
    let roomZ: ClosedRange<Float>
    /// Standpunkt vor dem Haupt-Bedienelement im ausgebauten Raum (X als Betrag, wird mit `side` gespiegelt).
    let consoleX: Float
    let consoleZ: Float
    /// Punkt, zu dem der Astronaut an der Konsole blickt.
    let focusX: Float
    let focusZ: Float

    static let innerX: Float = 4
    static let outerX: Float = 9
    static let height: Float = 2.9
    static let doorHalfWidth: Float = 0.8
    static let doorHeight: Float = 2.4

    static let all: [ModuleRoom] = [
        ModuleRoom(id: .hydroponics, side: 1, doorZ: -4, roomZ: -6.9...(-1.1),
                   consoleX: 7.4, consoleZ: -4, focusX: 8.6, focusZ: -4),
        ModuleRoom(id: .workshop, side: 1, doorZ: 4, roomZ: 1.6...6.0,
                   consoleX: 5.6, consoleZ: 3.6, focusX: 7.7, focusZ: 3.6),
        ModuleRoom(id: .hangar, side: 1, doorZ: 8, roomZ: 6.2...11.4,
                   consoleX: 7.0, consoleZ: 8.8, focusX: 9.0, focusZ: 8.8),
        ModuleRoom(id: .reactor, side: -1, doorZ: 4, roomZ: 1.0...7.0,
                   consoleX: 5.3, consoleZ: 4, focusX: 7.2, focusZ: 4),
        ModuleRoom(id: .observatory, side: -1, doorZ: -8, roomZ: -11.6...(-5.0),
                   consoleX: 7.0, consoleZ: -8, focusX: 9.0, focusZ: -8),
    ]

    static func room(_ id: StationModuleID) -> ModuleRoom {
        all.first { $0.id == id }!
    }

    static func doorGaps(side: Float) -> [ClosedRange<Float>] {
        all.filter { $0.side == side }.map { ($0.doorZ - doorHalfWidth)...($0.doorZ + doorHalfWidth) }
            .sorted { $0.lowerBound < $1.lowerBound }
    }

    var roomLength: Float { roomZ.upperBound - roomZ.lowerBound }
    var roomCenterZ: Float { (roomZ.lowerBound + roomZ.upperBound) / 2 }
    /// Mittelpunkt des Raums in X (Weltkoordinaten).
    var centerX: Float { side * (Self.innerX + Self.outerX) / 2 }

    /// Weltpunkt aus Raumkoordinaten: `depth` = Abstand von der Korridorachse (Betrag), `z` absolut.
    func world(_ depth: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { SIMD3(side * depth, y, z) }

    /// Bedienpunkt vor der geschlossenen Tür (im Korridor).
    var doorConsolePoint: SIMD3<Float> { SIMD3(side * 2.75, 0, doorZ) }
    var consolePoint: SIMD3<Float> { SIMD3(side * consoleX, 0, consoleZ) }
    var focusPoint: SIMD3<Float> { SIMD3(side * focusX, 1.2, focusZ) }

    /// Begehbare Bereiche (für den Spieler-Mittelpunkt) bei ausgebautem Raum.
    func walkable(radius r: Float) -> [NavRect] {
        let doorway = side > 0
            ? NavRect(x: 2.9...(Self.innerX + r + 0.3), z: (doorZ - Self.doorHalfWidth + r)...(doorZ + Self.doorHalfWidth - r))
            : NavRect(x: (-Self.innerX - r - 0.3)...(-2.9), z: (doorZ - Self.doorHalfWidth + r)...(doorZ + Self.doorHalfWidth - r))
        let inner = Self.innerX + r, outer = Self.outerX - r
        let room = side > 0
            ? NavRect(x: inner...outer, z: (roomZ.lowerBound + r)...(roomZ.upperBound - r))
            : NavRect(x: (-outer)...(-inner), z: (roomZ.lowerBound + r)...(roomZ.upperBound - r))
        return [doorway, room]
    }
}
