import AstraCore
import SwiftUI
import simd

/// Kleine Draufsicht auf Korridor und Modulräume. Oben = Luftschleuse (−Z).
/// Tippen lässt den Astronauten zum Punkt bzw. zur nächsten Konsole laufen.
struct StationMinimap: View {
    let hub: HubSceneController
    let badges: Set<HubConsole.Action>

    private static let worldX: ClosedRange<Float> = -9.4...9.4
    private static let worldZ: ClosedRange<Float> = -12.3...12.3
    static let size = CGSize(width: 86, height: 112)

    private var scale: CGFloat {
        Self.size.width / CGFloat(Self.worldX.upperBound - Self.worldX.lowerBound)
    }

    private func toMap(_ x: Float, _ z: Float) -> CGPoint {
        CGPoint(x: CGFloat(x - Self.worldX.lowerBound) * scale, y: CGFloat(z - Self.worldZ.lowerBound) * scale)
    }

    private func rect(x: ClosedRange<Float>, z: ClosedRange<Float>) -> CGRect {
        let a = toMap(x.lowerBound, z.lowerBound), b = toMap(x.upperBound, z.upperBound)
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    var body: some View {
        let layout = hub.layout
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                // Korridor
                let corridor = Path(roundedRect: rect(x: -4...4, z: -12...12), cornerRadius: 3)
                context.fill(corridor, with: .color(Theme.accent.opacity(0.16)))
                context.stroke(corridor, with: .color(Theme.accent.opacity(0.6)), lineWidth: 1)
                // Module
                for room in ModuleRoom.all {
                    let xRange: ClosedRange<Float> = room.side > 0 ? 4...9 : -9...(-4)
                    let r = Path(roundedRect: rect(x: xRange, z: room.roomZ).insetBy(dx: 1, dy: 1), cornerRadius: 2)
                    switch layout.state(room.id) {
                    case .built:
                        context.fill(r, with: .color(Theme.accent.opacity(0.12)))
                        context.stroke(r, with: .color(Theme.accent.opacity(0.5)), lineWidth: 1)
                    case .constructing:
                        context.stroke(r, with: .color(Theme.credit.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    case .locked:
                        context.stroke(r, with: .color(Theme.textSecondary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    }
                    // Tür
                    let door = rect(x: room.side > 0 ? 3.7...4.3 : -4.3...(-3.7),
                                    z: (room.doorZ - 0.8)...(room.doorZ + 0.8))
                    context.fill(Path(door), with: .color(layout.state(room.id).level > 0 ? Theme.accent : Theme.alert.opacity(0.7)))
                }
                // Konsolen
                for console in hub.consoles {
                    let p = toMap(console.position.x, console.position.z)
                    let dot = CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)
                    let color: Color = badges.contains(console.id) ? Theme.credit : Theme.accent
                    context.fill(Path(ellipseIn: dot), with: .color(color.opacity(0.9)))
                }
            }
            // Spieler
            let p = toMap(hub.mapPosition.x, hub.mapPosition.y)
            Image(systemName: "location.north.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .shadow(color: Theme.accent, radius: 3)
                .rotationEffect(.radians(Double(-hub.mapHeading)))
                .position(p)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .padding(6)
        .panel(cornerRadius: 12)
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { value in
            let local = CGPoint(x: value.location.x - 6, y: value.location.y - 6)
            let x = Float(local.x / scale) + Self.worldX.lowerBound
            let z = Float(local.y / scale) + Self.worldZ.lowerBound
            let point = SIMD2(x, z)
            if let console = hub.consoles.min(by: {
                simd_distance(SIMD2($0.position.x, $0.position.z), point) < simd_distance(SIMD2($1.position.x, $1.position.z), point)
            }), simd_distance(SIMD2(console.position.x, console.position.z), point) < 1.6 {
                hub.walk(to: console)
            } else {
                hub.walk(toFloor: point)
            }
        })
        .accessibilityLabel("Stationskarte")
        .accessibilityHint("Tippen, um dorthin zu laufen")
    }
}
