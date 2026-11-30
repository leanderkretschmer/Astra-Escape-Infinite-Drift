import SwiftUI
import AstraCore

struct EscapeHUDView: View {
    let hud: EscapeHUD
    let onPause: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(hud.score, format: .number)
                        .font(.hud(34, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .contentTransition(.numericText(value: Double(hud.score)))
                    Text("\(hud.distance.formatted()) m · \(hud.speed) km/h")
                        .font(.hud(13, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Punkte \(hud.score), Distanz \(hud.distance) Meter")

                if hud.multiplier > 1 {
                    Text("×\(hud.multiplier)")
                        .font(.hud(18, weight: .heavy))
                        .foregroundStyle(Theme.void)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Theme.color(for: .multiplier), in: Capsule())
                        .transition(.scale.combined(with: .opacity))
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    CurrencyLabel(kind: .credits, amount: hud.credits, size: 17)
                    CurrencyLabel(kind: .scrap, amount: hud.scrap, size: 14)
                }

                Button(action: onPause) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 44, height: 44)
                        .panel(cornerRadius: 22)
                }
                .accessibilityLabel("Pause")
                .padding(.leading, 6)
            }

            HStack(spacing: 8) {
                ForEach(hud.activePowerUps) { active in
                    PowerUpChip(kind: active.kind, fraction: active.fraction)
                        .transition(.scale.combined(with: .opacity))
                }
                Spacer()
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .animation(.snappy, value: hud.activePowerUps.map(\.kind))
        .animation(.snappy, value: hud.multiplier)
        .allowsHitTesting(isRunning)
        .opacity(isGameOver ? 0 : 1)
    }

    private var isRunning: Bool { hud.phase == .running }

    private var isGameOver: Bool {
        if case .gameOver = hud.phase { return true }
        return false
    }
}

struct PowerUpChip: View {
    let kind: PowerUpKind
    let fraction: Double

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: Theme.symbol(for: kind))
                .foregroundStyle(Theme.color(for: kind))
            Capsule()
                .fill(Theme.textSecondary.opacity(0.25))
                .frame(width: 44, height: 5)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Theme.color(for: kind))
                        .frame(width: 44 * fraction, height: 5)
                }
        }
        .font(.system(size: 14, weight: .bold))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .panel(cornerRadius: 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Theme.title(for: kind)) aktiv")
    }
}

/// Countdown, Pause-Menü und Game-Over-Bildschirm.
struct EscapeOverlayView: View {
    let hud: EscapeHUD
    let onResume: () -> Void
    let onRetry: () -> Void
    let onHub: () -> Void

    var body: some View {
        ZStack {
            switch hud.phase {
            case .countdown(let value):
                VStack(spacing: 8) {
                    Text("\(value)")
                        .font(.system(size: 96, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.accent)
                        .contentTransition(.numericText(countsDown: true))
                    Text(value == 3 ? "Luftschleuse offen" : "Bereit zum Abstoßen")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    Text("Ziehe, um auszuweichen")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary.opacity(0.8))
                        .padding(.top, 20)
                }
                .allowsHitTesting(false)
                .animation(.snappy, value: value)

            case .paused:
                VStack(spacing: 18) {
                    Text("Pausiert")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Button("Weiterfliegen", action: onResume)
                        .buttonStyle(HoloButtonStyle())
                    Button("Run abbrechen", action: onHub)
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minHeight: 44)
                }
                .padding(28)
                .panel(cornerRadius: 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.void.opacity(0.55))

            case .gameOver(let stats, let newHighscore):
                GameOverPanel(stats: stats, isNewHighscore: newHighscore, onRetry: onRetry, onHub: onHub)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.void.opacity(0.6))
                    .transition(.opacity)

            case .running:
                EmptyView()
            }
        }
        .animation(.easeOut(duration: 0.3), value: hud.phase)
    }
}

struct GameOverPanel: View {
    let stats: RunStats
    let isNewHighscore: Bool
    let onRetry: () -> Void
    let onHub: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Text(isNewHighscore ? "Neuer Rekord!" : "Kollision")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .textCase(.uppercase)
                    .tracking(2)
                    .foregroundStyle(isNewHighscore ? Theme.credit : Theme.alert)
                Text(stats.score, format: .number)
                    .font(.hud(52, weight: .black))
                    .foregroundStyle(Theme.textPrimary)
                Text("\(Int(stats.distance).formatted()) m in \(Int(stats.duration)) s")
                    .font(.hud(15, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }

            HStack(spacing: 24) {
                CurrencyLabel(kind: .credits, amount: stats.credits, size: 20)
                CurrencyLabel(kind: .scrap, amount: stats.scrap, size: 20)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 20)
            .background(Theme.panelRaised, in: Capsule())

            VStack(spacing: 10) {
                Button(action: onRetry) {
                    Label("Erneut fliehen", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HoloButtonStyle())

                Button(action: onHub) {
                    Label("Zurück zur Station", systemImage: "house.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textPrimary))
            }
        }
        .padding(24)
        .frame(maxWidth: 360)
        .panel(cornerRadius: 28)
        .padding(.horizontal, 16)
    }
}
