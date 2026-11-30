import SwiftUI
import AstraCore

struct HubView: View {
    @Environment(GameCoordinator.self) private var coordinator
    @State private var hub = HubSceneController()
    @State private var lookAnchor: (yaw: Float, pitch: Float)?
    @State private var showsSpacewalkInfo = false

    var body: some View {
        @Bindable var coordinator = coordinator
        ZStack {
            SceneKitView(scene: hub.scene, pointOfView: hub.cameraNode)
                .ignoresSafeArea()

            // Rechte Bildschirmhälfte: Kamera drehen
            GeometryReader { proxy in
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(lookGesture(width: proxy.size.width))
            }
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomControls
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .onAppear { hub.start() }
        .onDisappear { hub.stop() }
        .alert("Wartungsschleuse", isPresented: $showsSpacewalkInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Spacewalks zur Hüllenreparatur und zum Asteroiden-Bergbau folgen in einem späteren Meilenstein. Leinenreichweite aktuell: \(Int(coordinator.upgrades.stationStats.tetherRange)) m.")
        }
    }

    private var topBar: some View {
        @Bindable var coordinator = coordinator
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Station Astra-7")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .textCase(.uppercase)
                    .tracking(1.5)
                    .foregroundStyle(Theme.alert)
                Text("Rekord \(coordinator.upgrades.highscore.formatted())")
                    .font(.hud(15))
                    .foregroundStyle(Theme.textPrimary)
            }
            Spacer()
            CurrencyLabel(kind: .credits, amount: coordinator.upgrades.wallet.credits)
            CurrencyLabel(kind: .scrap, amount: coordinator.upgrades.wallet.scrap)
            Menu {
                Picker("Escape-Steuerung", selection: $coordinator.controlScheme) {
                    ForEach(ControlScheme.allCases) { scheme in
                        Text(scheme.title).tag(scheme)
                    }
                }
                Toggle("Ego-Perspektive", isOn: $hub.isFirstPerson)
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 44, height: 44)
                    .panel(cornerRadius: 22)
            }
            .accessibilityLabel("Einstellungen")
        }
        .padding(.top, 8)
    }

    private var bottomControls: some View {
        HStack(alignment: .bottom) {
            FixedJoystick { vector in
                hub.moveInput = SIMD2(Float(vector.dx), Float(-vector.dy))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 10) {
                if let console = hub.nearbyConsole {
                    Button {
                        interact(with: console)
                    } label: {
                        Label(console.prompt, systemImage: console.symbol)
                    }
                    .buttonStyle(console.isAvailable
                        ? HoloButtonStyle()
                        : HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textSecondary))
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                } else {
                    Text("Gehe zu einer Konsole")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .panel(cornerRadius: 14)
                }
                Button {
                    coordinator.startEscape()
                } label: {
                    Label("Schnellstart", systemImage: "bolt.fill")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minHeight: 44)
                }
                .accessibilityHint("Startet den Escape-Run ohne zur Luftschleuse zu gehen")
            }
            .animation(.snappy, value: hub.nearbyConsole)
        }
    }

    private func interact(with console: HubConsole) {
        switch console.id {
        case .upgrades: coordinator.openShop()
        case .escape: coordinator.startEscape()
        case .spacewalk: showsSpacewalkInfo = true
        }
    }

    private func lookGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let anchor = lookAnchor ?? (hub.yaw, hub.pitch)
                lookAnchor = anchor
                // Eine Wischbewegung über die ganze Breite ≈ 180°; vertikal etwas träger
                let sensitivity: Float = .pi / Float(width)
                hub.look(
                    yaw: anchor.yaw - Float(value.translation.width) * sensitivity,
                    pitch: anchor.pitch - Float(value.translation.height) * sensitivity * 0.7
                )
            }
            .onEnded { _ in lookAnchor = nil }
    }
}
