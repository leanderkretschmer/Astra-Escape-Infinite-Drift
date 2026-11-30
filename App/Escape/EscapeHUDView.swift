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

/// Countdown, Pause-Menü, Weiterfliegen-Angebot und Game-Over-Bildschirm.
struct EscapeOverlayView: View {
    struct Actions {
        let resume: () -> Void
        let retry: () -> Void
        let hub: () -> Void
        /// Run sofort abbrechen (Pause-Menü, ohne Interstitial)
        let quit: () -> Void
        let reviveWithAd: () -> Void
        let reviveWithScrap: () -> Void
        let declineRevive: () -> Void
        let doubleCredits: () -> Void
    }

    let hud: EscapeHUD
    let actions: Actions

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
                PausePanel(onResume: actions.resume, onQuit: actions.quit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.void.opacity(0.6))

            case .reviveOffer(let secondsLeft):
                RevivePanel(
                    secondsLeft: secondsLeft,
                    scrapCost: hud.reviveScrapCost,
                    canAffordScrap: hud.canAffordScrapRevive,
                    isAdInProgress: hud.isAdInProgress,
                    onAd: actions.reviveWithAd,
                    onScrap: actions.reviveWithScrap,
                    onDecline: actions.declineRevive
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.void.opacity(0.55))
                .transition(.opacity)

            case .gameOver(let stats, let newHighscore):
                GameOverPanel(
                    stats: stats,
                    isNewHighscore: newHighscore,
                    creditsDoubled: hud.creditsDoubled,
                    isAdInProgress: hud.isAdInProgress,
                    onDouble: actions.doubleCredits,
                    onRetry: actions.retry,
                    onHub: actions.hub
                )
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

/// Pause mit Steuerungs-Einstellungen (Schema + Empfindlichkeit).
private struct PausePanel: View {
    @Environment(GameCoordinator.self) private var coordinator
    let onResume: () -> Void
    let onQuit: () -> Void

    var body: some View {
        @Bindable var coordinator = coordinator
        VStack(spacing: 18) {
            Text("Pausiert")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)

            VStack(alignment: .leading, spacing: 10) {
                Text("Steuerung")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .textCase(.uppercase)
                    .tracking(1.2)
                    .foregroundStyle(Theme.textSecondary)
                Picker("Steuerung", selection: $coordinator.controlScheme) {
                    ForEach(ControlScheme.allCases) { scheme in
                        Text(scheme.title).tag(scheme)
                    }
                }
                .pickerStyle(.segmented)
                HStack {
                    Image(systemName: "tortoise.fill").foregroundStyle(Theme.textSecondary)
                    Slider(value: $coordinator.steeringSensitivity, in: ControlScheme.sensitivityRange)
                        .tint(Theme.accent)
                        .accessibilityLabel("Empfindlichkeit")
                    Image(systemName: "hare.fill").foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: 300)

            AudioSettingsView()
                .frame(maxWidth: 300)

            Button("Weiterfliegen", action: onResume)
                .buttonStyle(HoloButtonStyle())
            Button("Run abbrechen", action: onQuit)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .frame(minHeight: 44)
        }
        .padding(28)
        .panel(cornerRadius: 24)
        .padding(.horizontal, 16)
    }
}

/// „Weiterfliegen?“ – Werbung (kostenlos) oder Schrott, mit ablaufendem Ring.
private struct RevivePanel: View {
    let secondsLeft: Int
    let scrapCost: Int
    let canAffordScrap: Bool
    let isAdInProgress: Bool
    let onAd: () -> Void
    let onScrap: () -> Void
    let onDecline: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .stroke(Theme.textSecondary.opacity(0.2), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: CGFloat(secondsLeft) / CGFloat(EscapeGameController.reviveOfferSeconds))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: secondsLeft)
                Text("\(secondsLeft)")
                    .font(.hud(34, weight: .black))
                    .foregroundStyle(Theme.textPrimary)
                    .contentTransition(.numericText(countsDown: true))
            }
            .frame(width: 92, height: 92)

            VStack(spacing: 4) {
                Text("Weiterfliegen?")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text("Dein Run und deine Ausbeute bleiben erhalten.")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }

            Button(action: onAd) {
                Label("Werbung ansehen", systemImage: "play.rectangle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(HoloButtonStyle())
            .disabled(isAdInProgress)

            Button(action: onScrap) {
                HStack(spacing: 8) {
                    Text("Für")
                    CurrencyLabel(kind: .scrap, amount: scrapCost, size: 16)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textPrimary))
            .disabled(!canAffordScrap || isAdInProgress)
            .opacity(canAffordScrap ? 1 : 0.45)

            Button("Nein danke", action: onDecline)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .frame(minHeight: 44)
                .disabled(isAdInProgress)
        }
        .padding(24)
        .frame(maxWidth: 340)
        .panel(cornerRadius: 28)
        .padding(.horizontal, 16)
    }
}

struct GameOverPanel: View {
    let stats: RunStats
    let isNewHighscore: Bool
    let creditsDoubled: Bool
    let isAdInProgress: Bool
    let onDouble: () -> Void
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
                CurrencyLabel(kind: .credits, amount: creditsDoubled ? stats.credits * 2 : stats.credits, size: 20)
                CurrencyLabel(kind: .scrap, amount: stats.scrap, size: 20)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 20)
            .background(Theme.panelRaised, in: Capsule())
            .animation(.snappy, value: creditsDoubled)

            if stats.credits > 0 {
                if creditsDoubled {
                    Label("Credits verdoppelt", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.credit)
                        .frame(minHeight: 50)
                } else {
                    Button(action: onDouble) {
                        HStack(spacing: 8) {
                            Image(systemName: "play.rectangle.fill")
                            Text("Credits verdoppeln")
                            Text("+\(stats.credits)")
                                .foregroundStyle(Theme.void.opacity(0.7))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(HoloButtonStyle(tint: Theme.credit))
                    .disabled(isAdInProgress)
                }
            }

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
            .disabled(isAdInProgress)
        }
        .padding(24)
        .frame(maxWidth: 360)
        .panel(cornerRadius: 28)
        .padding(.horizontal, 16)
    }
}
