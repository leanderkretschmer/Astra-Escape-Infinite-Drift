import SwiftUI

/// Darstellung eines schwebenden Joysticks. Die Logik (Ursprung, Auslenkung)
/// liegt in der jeweiligen Steuerungs-Ebene; hier nur die Optik.
struct JoystickVisual: View {
    let origin: CGPoint
    /// Auslenkung in Punkten, bereits auf `radius` begrenzt.
    let offset: CGSize
    var radius: CGFloat = 60

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Theme.accent.opacity(0.5), lineWidth: 2)
                .background(Circle().fill(Theme.panel.opacity(0.35)))
                .frame(width: radius * 2, height: radius * 2)
            Circle()
                .fill(Theme.accent.opacity(0.85))
                .frame(width: 48, height: 48)
                .shadow(color: Theme.accent.opacity(0.6), radius: 10)
                .offset(offset)
        }
        .position(origin)
        .allowsHitTesting(false)
    }
}

/// Fester Joystick (z. B. links unten im Hub). Liefert eine Richtung mit Länge 0…1.
struct FixedJoystick: View {
    var radius: CGFloat = 58
    let onChange: (CGVector) -> Void

    @State private var offset: CGSize = .zero

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Theme.accent.opacity(0.45), lineWidth: 2)
                .background(Circle().fill(Theme.panel.opacity(0.45)))
            Circle()
                .fill(Theme.accent.opacity(0.85))
                .frame(width: 46, height: 46)
                .offset(offset)
        }
        .frame(width: radius * 2, height: radius * 2)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let v = CGVector(dx: value.translation.width, dy: value.translation.height)
                    let length = max(hypot(v.dx, v.dy), 0.001)
                    let clamped = min(length, radius)
                    offset = CGSize(width: v.dx / length * clamped, height: v.dy / length * clamped)
                    onChange(CGVector(dx: offset.width / radius, dy: offset.height / radius))
                }
                .onEnded { _ in
                    withAnimation(.snappy(duration: 0.15)) { offset = .zero }
                    onChange(.zero)
                }
        )
        .accessibilityLabel("Bewegungs-Joystick")
    }
}

/// Dezente Anzeige des unsichtbaren Gleit-Sticks im Hub: erscheint nur, solange der Finger
/// auf dem Bildschirm gleitet, an der Stelle, an der er aufgesetzt wurde.
struct GlideIndicator: View {
    let origin: CGPoint
    let offset: CGSize
    let radius: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1.5)
                .frame(width: radius * 2, height: radius * 2)
            Circle()
                .fill(Color.white.opacity(0.22))
                .frame(width: 34, height: 34)
                .offset(offset)
        }
        .position(origin)
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}
