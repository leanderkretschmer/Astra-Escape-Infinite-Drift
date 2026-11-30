import AstraCore
import SwiftUI

/// Spacewalk-Bildschirm: 3D-Szene, HUD (Sauerstoff, Leine, Aufgaben), Joystick, Halten-Knopf
/// und Ergebnis mit „Ausbeute verdoppeln“.
struct SpacewalkView: View {
    @Environment(GameCoordinator.self) private var coordinator
    @State private var controller: SpacewalkSceneController?

    var body: some View {
        ZStack {
            Theme.void.ignoresSafeArea()
            if let controller {
                SpacewalkContent(controller: controller)
            } else if coordinator.station.activeSpacewalk == nil {
                VStack(spacing: 16) {
                    Text("Kein Spacewalk aktiv")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                    Button("Zurück zur Station") { coordinator.returnToHub() }
                        .buttonStyle(HoloButtonStyle())
                }
            }
        }
        .onAppear {
            guard controller == nil, let plan = coordinator.station.activeSpacewalk else { return }
            controller = SpacewalkSceneController(plan: plan, layout: StationLayout(station: coordinator.station))
        }
    }
}

private struct SpacewalkContent: View {
    @Environment(GameCoordinator.self) private var coordinator
    let controller: SpacewalkSceneController
    @State private var lookAnchor: (yaw: Float, pitch: Float)?
    @State private var reward: Price?
    @State private var isHoldPressed = false
    @State private var confirmEnd = false

    var body: some View {
        ZStack {
            SceneKitView(scene: controller.scene, pointOfView: controller.cameraNode)
                .ignoresSafeArea()
            GeometryReader { proxy in
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(lookGesture(width: proxy.size.width))
            }
            .ignoresSafeArea()

            if controller.outcome == nil {
                VStack(spacing: 0) {
                    hud
                    Spacer()
                    controls
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            if let outcome = controller.outcome {
                resultOverlay(outcome)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: controller.outcome)
        .onAppear { controller.start() }
        .onDisappear { controller.stop() }
        .onChange(of: controller.outcome) { _, outcome in
            guard let outcome, reward == nil else { return }
            reward = coordinator.station.finishSpacewalk(repairs: outcome.repairs, ore: outcome.ore,
                                                         asteroidsMined: outcome.asteroidsMined)
            controller.stop()
        }
        .confirmationDialog("Spacewalk beenden?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Zurück zur Luke", role: .destructive) { controller.endManually() }
            Button("Weiterarbeiten", role: .cancel) {}
        } message: {
            Text("Die bisherige Ausbeute wird gutgeschrieben.")
        }
    }

    // MARK: HUD

    private var hud: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                oxygenGauge
                Spacer()
                Button {
                    confirmEnd = true
                } label: {
                    Label("Beenden", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .panel(cornerRadius: 22)
                }
            }
            HStack(spacing: 8) {
                taskChip(symbol: "wrench.and.screwdriver.fill", text: "\(controller.repairs)/\(controller.damageTotal)",
                         done: controller.repairs == controller.damageTotal)
                taskChip(symbol: "circle.hexagongrid.fill", text: "\(controller.asteroidsMined)/\(controller.asteroidTotal)",
                         done: controller.asteroidsMined == controller.asteroidTotal)
                taskChip(symbol: "gearshape.2.fill", text: "\(controller.ore) Erz", done: false)
                Spacer()
                tetherGauge
            }
        }
        .padding(.top, 8)
    }

    private var oxygenGauge: some View {
        let fraction = controller.oxygenRemaining / controller.plan.oxygen
        let low = controller.oxygenRemaining < 15
        return HStack(spacing: 8) {
            Image(systemName: "aqi.medium")
                .foregroundStyle(low ? Theme.alert : Theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("O₂ \(Int(controller.oxygenRemaining.rounded(.up))) s")
                    .font(.hud(15))
                    .foregroundStyle(low ? Theme.alert : Theme.textPrimary)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.panelRaised)
                        Capsule().fill(low ? Theme.alert : Theme.accent)
                            .frame(width: proxy.size.width * max(0, fraction))
                    }
                }
                .frame(width: 110, height: 6)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .panel(cornerRadius: 14)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sauerstoff \(Int(controller.oxygenRemaining)) Sekunden")
    }

    private var tetherGauge: some View {
        let fraction = min(controller.tetherFraction, 1)
        let tense = fraction > 0.9
        return HStack(spacing: 6) {
            Image(systemName: "link")
            Text("\(Int((fraction * controller.plan.tetherRange).rounded()))/\(Int(controller.plan.tetherRange)) m")
                .font(.hud(13))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(tense ? Theme.alert : Theme.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .panel(cornerRadius: 12)
        .accessibilityLabel("Halteleine \(Int(fraction * 100)) Prozent")
    }

    private func taskChip(symbol: String, text: String, done: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: done ? "checkmark.circle.fill" : symbol)
                .foregroundStyle(done ? Theme.credit : Theme.accent)
            Text(text)
                .font(.hud(13))
                .foregroundStyle(Theme.textPrimary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .panel(cornerRadius: 12)
    }

    // MARK: Steuerung

    private var controls: some View {
        HStack(alignment: .bottom) {
            FixedJoystick { vector in
                controller.moveInput = SIMD2(Float(vector.dx), Float(-vector.dy))
            }
            Spacer()
            if let target = controller.target {
                holdButton(target)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                Text(controller.repairs + controller.asteroidsMined == controller.damageTotal + controller.asteroidTotal
                     ? "Alles erledigt – zurück zur Luke"
                     : "Fliege zu einer Markierung")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .panel(cornerRadius: 14)
            }
        }
        .animation(.snappy, value: controller.target?.kind)
    }

    private func holdButton(_ target: SpacewalkSceneController.Target) -> some View {
        let isRepair = target.kind == .damage
        return VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(Theme.panel.opacity(0.85))
                Circle()
                    .trim(from: 0, to: CGFloat(target.progress))
                    .stroke(isRepair ? Theme.accent : Theme.credit, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(5)
                Image(systemName: isRepair ? "wrench.and.screwdriver.fill" : "hammer.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(isHoldPressed ? Theme.void : Theme.textPrimary)
                    .padding(22)
                    .background(Circle().fill(isHoldPressed ? (isRepair ? Theme.accent : Theme.credit) : .clear))
                    .padding(10)
            }
            .frame(width: 104, height: 104)
            .scaleEffect(isHoldPressed ? 0.94 : 1)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !isHoldPressed { isHoldPressed = true; controller.isHolding = true; Haptics.pickup() }
                    }
                    .onEnded { _ in isHoldPressed = false; controller.isHolding = false }
            )
            Text(isRepair ? "Halten: Reparieren" : "Halten: Abbauen")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
        }
        .accessibilityElement()
        .accessibilityLabel(isRepair ? "Reparieren" : "Abbauen")
        .accessibilityHint("Gedrückt halten")
        .animation(.snappy(duration: 0.15), value: isHoldPressed)
    }

    // MARK: Ergebnis

    private func resultOverlay(_ outcome: SpacewalkSceneController.Outcome) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 18) {
                Text(outcome.reason == .oxygen ? "Sauerstoff aufgebraucht" : "Spacewalk beendet")
                    .font(.system(size: 28, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)
                Text(outcome.reason == .oxygen ? "Die Leine hat dich sicher zur Luke zurückgezogen." : "Zurück in der Wartungsschleuse.")
                    .font(.system(size: 15, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 8) {
                    resultRow("Hüllenschäden repariert", "\(outcome.repairs)/\(controller.damageTotal)")
                    resultRow("Asteroiden abgebaut", "\(outcome.asteroidsMined)/\(controller.asteroidTotal)")
                    resultRow("Erz gewonnen", "\(outcome.ore)")
                }
                .padding(14)
                .panel()
                if let reward {
                    RewardDoubler(reward: reward, placement: .spacewalkBonus) {}
                }
                Button {
                    coordinator.returnToHub()
                } label: {
                    Label("Zurück zur Station", systemImage: "house.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textPrimary))
                Text(coordinator.station.spacewalksRemaining == 1 ? "Heute noch 1 Ausflug" : "Heute noch \(coordinator.station.spacewalksRemaining) Ausflüge")
                    .font(.hud(13))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(22)
            .background(Theme.void.opacity(0.92), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            .padding(.horizontal, 20)
        }
    }

    private func resultRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 15, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(value)
                .font(.hud(16))
                .foregroundStyle(Theme.textPrimary)
        }
    }

    private func lookGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let anchor = lookAnchor ?? (controller.yaw, controller.pitch)
                lookAnchor = anchor
                let sensitivity: Float = .pi / Float(width)
                controller.look(
                    yaw: anchor.yaw - Float(value.translation.width) * sensitivity,
                    pitch: anchor.pitch - Float(value.translation.height) * sensitivity * 0.7
                )
            }
            .onEnded { _ in lookAnchor = nil }
    }
}
