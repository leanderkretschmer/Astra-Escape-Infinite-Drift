import SwiftUI

/// Vollbild-Einstellungen (aus dem Hub über das Zahnrad): Ton, Steuerung, Benachrichtigungen.
struct SettingsView: View {
    @Environment(GameCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Bindable private var notifications = NotificationPreferences.shared
    @State private var airlockSeen = UserDefaults.standard.bool(forKey: "astra.airlock.seen")
    @State private var cheatTaps = 0
    @State private var lastCheatTap = Date.distantPast
    @State private var cheatMessage: String?

    /// Antippen nötig; Zähler setzt sich nach 2 s Pause zurück.
    private static let cheatTapsNeeded = 10

    var body: some View {
        @Bindable var coordinator = coordinator
        VStack(spacing: 0) {
            HStack {
                Text("Einstellungen")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Button {
                    Haptics.tap()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 44, height: 44)
                        .panel(cornerRadius: 22)
                }
                .accessibilityLabel("Einstellungen schließen")
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    section("Ton", symbol: "speaker.wave.2.fill") {
                        AudioSettingsView()
                    }

                    section("Steuerung im Escape-Run", symbol: "hand.draw.fill") {
                        VStack(alignment: .leading, spacing: 14) {
                            Picker("Steuerung", selection: $coordinator.controlScheme) {
                                ForEach(ControlScheme.allCases) { scheme in
                                    Text(scheme.title).tag(scheme)
                                }
                            }
                            .pickerStyle(.segmented)
                            Text(coordinator.controlScheme == .drag
                                 ? "Finger ziehen: Der Astronaut folgt deiner Bewegung."
                                 : "Daumen aufsetzen: Ein Joystick erscheint an dieser Stelle.")
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                            HStack(spacing: 12) {
                                Text("Empfindlichkeit")
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                Image(systemName: "tortoise.fill").foregroundStyle(Theme.textSecondary)
                                Slider(value: $coordinator.steeringSensitivity, in: ControlScheme.sensitivityRange)
                                    .tint(Theme.accent)
                                    .accessibilityLabel("Empfindlichkeit")
                                Image(systemName: "hare.fill").foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .padding(16)
                        .panel()
                    }

                    section("Station", symbol: "figure.walk") {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Über den Bildschirm gleiten: nach oben laufen, zur Seite drehen, nach unten rückwärts. Tippen auf eine Konsole oder den Boden: automatisch hinlaufen.")
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                            Divider().overlay(Theme.line)
                            toggleRow("Schleusen-Sequenz überspringbar",
                                      detail: "Aus: Die Sequenz läuft beim nächsten Spacewalk wieder ganz ab",
                                      symbol: "door.left.hand.open",
                                      isOn: Binding(
                                        get: { airlockSeen },
                                        set: { newValue in
                                            airlockSeen = newValue
                                            UserDefaults.standard.set(newValue, forKey: "astra.airlock.seen")
                                        }))
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .panel()
                    }

                    section("Benachrichtigungen", symbol: "bell.badge.fill") {
                        notificationSettings
                    }

                    // Versteckter Cheat: 10× antippen → unendlich Geld + alles freigeschaltet
                    Text("Musik & Soundeffekte: CC0 (OpenGameArt, Kenney.nl)")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary.opacity(0.7))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: registerCheatTap)
                        .padding(.top, 4)
                        .accessibilityIdentifier("settings.disclaimer")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.void.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let cheatMessage {
                Text(cheatMessage)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .panel(cornerRadius: 22)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("settings.cheatMessage")
            }
        }
        .animation(.snappy, value: cheatMessage)
        .task { await notifications.refreshAuthorization() }
    }

    // MARK: Cheat

    private func registerCheatTap() {
        let now = Date()
        cheatTaps = now.timeIntervalSince(lastCheatTap) > 2 ? 1 : cheatTaps + 1
        lastCheatTap = now
        let remaining = Self.cheatTapsNeeded - cheatTaps
        if remaining <= 0 {
            cheatTaps = 0
            toggleCheat()
        } else if remaining <= 5 {
            Haptics.tap()
            showCheatMessage("Noch \(remaining)×")
        }
    }

    private func toggleCheat() {
        let upgrades = coordinator.upgrades
        if upgrades.hasInfiniteFunds {
            upgrades.deactivateCheat()
            Haptics.denied()
            showCheatMessage("Cheat aus – Freischaltungen bleiben")
        } else {
            upgrades.activateCheat()
            coordinator.station.debugSetAllModules(level: .max)
            Haptics.purchase()
            showCheatMessage("Cheat aktiv: unendlich Geld, alles freigeschaltet")
        }
    }

    private func showCheatMessage(_ message: String) {
        cheatMessage = message
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if cheatMessage == message { cheatMessage = nil }
        }
    }

    private var notificationSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            toggleRow("Hinweise im Spiel", detail: "Banner, wenn in der Station etwas passiert",
                      symbol: "rectangle.topthird.inset.filled", isOn: $notifications.inGameBanners)
            Divider().overlay(Theme.line)
            toggleRow("Push-Benachrichtigungen", detail: pushDetail, symbol: "iphone.radiowaves.left.and.right",
                      isOn: Binding(
                        get: { notifications.pushEnabled },
                        set: { newValue in
                            if newValue {
                                Task { await notifications.enablePush() }
                            } else {
                                notifications.pushEnabled = false
                            }
                        }))
            if notifications.authorization == .denied {
                Button("In den iOS-Einstellungen erlauben") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.accent)
                .frame(minHeight: 44)
            }
            Divider().overlay(Theme.line)
            ForEach(NotificationPreferences.Category.allCases) { category in
                toggleRow(category.title, detail: category.detail, symbol: category.symbol,
                          isOn: Binding(get: { notifications.isEnabled(category) },
                                        set: { notifications.setEnabled(category, $0) }))
                    .disabled(!notifications.inGameBanners && !notifications.pushEnabled)
                    .opacity(!notifications.inGameBanners && !notifications.pushEnabled ? 0.5 : 1)
            }
        }
        .padding(16)
        .panel()
    }

    private var pushDetail: String {
        switch notifications.authorization {
        case .denied: "In iOS deaktiviert"
        case .authorized, .provisional: "Auch wenn die App geschlossen ist"
        default: "Erfordert deine Erlaubnis"
        }
    }

    private func toggleRow(_ title: String, detail: String, symbol: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .frame(width: 24)
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Text(detail)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .tint(Theme.accent)
        .frame(minHeight: 44)
    }

    private func section<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .textCase(.uppercase)
                .tracking(1.2)
                .foregroundStyle(Theme.textSecondary)
            content()
        }
    }
}
