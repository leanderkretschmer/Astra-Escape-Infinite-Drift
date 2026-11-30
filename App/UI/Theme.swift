import SwiftUI
import AstraCore

/// Holografischer Sci-Fi-Look: tiefes Navy, Cyan als Interaktionsfarbe,
/// Bernstein für Währung, Rot für Warnungen der beschädigten Station.
enum Theme {
    static let void = Color(red: 0.02, green: 0.03, blue: 0.07)
    static let panel = Color(red: 0.06, green: 0.09, blue: 0.16)
    static let panelRaised = Color(red: 0.09, green: 0.13, blue: 0.22)
    static let line = Color(red: 0.25, green: 0.55, blue: 0.75).opacity(0.35)
    static let accent = Color(red: 0.35, green: 0.88, blue: 1.0)
    static let credit = Color(red: 1.0, green: 0.78, blue: 0.28)
    static let scrap = Color(red: 0.85, green: 0.55, blue: 0.38)
    static let alert = Color(red: 1.0, green: 0.33, blue: 0.30)
    static let textPrimary = Color.white
    static let textSecondary = Color(red: 0.62, green: 0.70, blue: 0.82)

    static func color(for powerUp: PowerUpKind) -> Color {
        switch powerUp {
        case .shield: Color(red: 0.35, green: 0.85, blue: 1.0)
        case .multiplier: Color(red: 0.55, green: 1.0, blue: 0.45)
        case .emp: Color(red: 0.75, green: 0.45, blue: 1.0)
        case .boost: Color(red: 1.0, green: 0.55, blue: 0.2)
        }
    }

    static func symbol(for powerUp: PowerUpKind) -> String {
        switch powerUp {
        case .shield: "shield.fill"
        case .multiplier: "multiply.circle.fill"
        case .emp: "dot.radiowaves.left.and.right"
        case .boost: "hare.fill"
        }
    }

    static func title(for powerUp: PowerUpKind) -> String {
        switch powerUp {
        case .shield: "Schild"
        case .multiplier: "×2 Punkte"
        case .emp: "EMP"
        case .boost: "Boost"
        }
    }
}

extension Font {
    static func hud(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

/// Kleine Währungsanzeige, im Hub, im Shop und auf dem Game-Over-Screen genutzt.
struct CurrencyLabel: View {
    enum Kind { case credits, scrap }
    let kind: Kind
    let amount: Int
    var size: CGFloat = 15

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: kind == .credits ? "circle.hexagongrid.fill" : "gearshape.2.fill")
                .foregroundStyle(kind == .credits ? Theme.credit : Theme.scrap)
            Text(amount, format: .number)
                .font(.hud(size))
                .foregroundStyle(Theme.textPrimary)
                .contentTransition(.numericText(value: Double(amount)))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(amount) \(kind == .credits ? "Credits" : "Schrott")")
    }
}

struct PanelBackground: ViewModifier {
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .background(Theme.panel.opacity(0.88), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.line, lineWidth: 1)
            )
    }
}

extension View {
    func panel(cornerRadius: CGFloat = 16) -> some View {
        modifier(PanelBackground(cornerRadius: cornerRadius))
    }
}

/// Primärer Button im Sci-Fi-Stil.
struct HoloButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent
    var foreground: Color = Theme.void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .bold, design: .rounded))
            .foregroundStyle(foreground)
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .frame(minHeight: 50)
            .background(tint, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}
