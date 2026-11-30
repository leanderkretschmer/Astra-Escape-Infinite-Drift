import SwiftUI
import simd
import AstraCore

struct EscapeView: View {
    @Environment(GameCoordinator.self) private var coordinator
    @Environment(\.scenePhase) private var scenePhase
    @State private var controller: EscapeGameController?

    let loadout: RunLoadout

    var body: some View {
        ZStack {
            if let controller {
                SceneKitView(scene: controller.renderer.scene, pointOfView: controller.renderer.cameraNode)
                    .ignoresSafeArea()
                EscapeControlLayer(controller: controller, scheme: coordinator.controlScheme)
                    .ignoresSafeArea()
                EscapeHUDView(hud: controller.hud, onPause: controller.pause)
                EscapeOverlayView(
                    hud: controller.hud,
                    onResume: controller.resume,
                    onRetry: coordinator.startEscape,
                    onHub: coordinator.returnToHub
                )
            }
        }
        .onAppear {
            if controller == nil {
                controller = EscapeGameController(loadout: loadout) { [coordinator] stats in
                    coordinator.finishRun(stats)
                }
            }
            controller?.start()
        }
        .onDisappear { controller?.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { controller?.pause() }
        }
    }
}

/// Unsichtbare Vollbild-Ebene, die Touch-Eingaben in `SteeringInput` übersetzt.
///
/// * **Ziehen (Standard):** relative Steuerung – der Astronaut folgt der Fingerbewegung
///   ab dem Aufsetzpunkt. Präzise und ohne verdeckten Daumen über dem Spieler.
/// * **Joystick:** schwebender Stick erscheint dort, wo der Daumen aufsetzt.
struct EscapeControlLayer: View {
    let controller: EscapeGameController
    let scheme: ControlScheme

    @State private var dragAnchor: (touch: CGPoint, player: SIMD2<Float>)?
    @State private var joystickOrigin: CGPoint?
    @State private var joystickOffset: CGSize = .zero

    private let joystickRadius: CGFloat = 60

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(dragGesture(size: proxy.size))
                if scheme == .joystick, let origin = joystickOrigin {
                    JoystickVisual(origin: origin, offset: joystickOffset, radius: joystickRadius)
                }
            }
        }
    }

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                switch scheme {
                case .drag:
                    let anchor = dragAnchor ?? (value.startLocation, controller.playerPosition)
                    dragAnchor = anchor
                    // Eine Wischbewegung über ~70 % der Bildschirmbreite deckt die ganze Ebene ab.
                    let half = controller.planeHalfExtents
                    let pointsPerMeter = Float(size.width) * 0.7 / (2 * half.x)
                    let delta = SIMD2<Float>(
                        Float(value.location.x - anchor.touch.x),
                        -Float(value.location.y - anchor.touch.y)
                    ) / pointsPerMeter
                    let target = simd_clamp(anchor.player + delta, -half, half)
                    // Ziel nicht über den Rand hinaus "aufladen": Anker nachziehen
                    if target != anchor.player + delta {
                        dragAnchor = (value.location, target)
                    }
                    controller.input = .target(target)
                case .joystick:
                    let origin = joystickOrigin ?? value.startLocation
                    joystickOrigin = origin
                    let dx = value.location.x - origin.x
                    let dy = value.location.y - origin.y
                    let length = max(hypot(dx, dy), 0.001)
                    let clamped = min(length, joystickRadius)
                    joystickOffset = CGSize(width: dx / length * clamped, height: dy / length * clamped)
                    // Kleine Totzone gegen Zittern
                    let magnitude = clamped < 6 ? 0 : clamped / joystickRadius
                    controller.input = .direction(SIMD2(Float(dx / length * magnitude), Float(-dy / length * magnitude)))
                }
            }
            .onEnded { _ in
                dragAnchor = nil
                joystickOrigin = nil
                joystickOffset = .zero
                controller.input = .none
            }
    }
}
