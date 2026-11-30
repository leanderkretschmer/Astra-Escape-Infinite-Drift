import AstraCore
import SwiftUI

/// Spacewalk-Bildschirm: 3D-Szene, HUD (Sauerstoff, Leine, Aufgaben, Zielrichtung),
/// Gleit-Steuerung wie im Hub, Höhen-Knöpfe, Halten-Knopf und Ergebnis.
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
    @State private var glide: (origin: CGPoint, offset: CGSize)?
    @State private var reward: Price?
    @State private var isHoldPressed = false
    @State private var confirmEnd = false

    private var isPlaying: Bool { controller.phase == .active }
    private var canSkip: Bool { AirlockSequence.isSkippable }

    var body: some View {
        ZStack {
            SceneKitView(scene: controller.scene, pointOfView: controller.cameraNode)
                .ignoresSafeArea()

            // Ganze Fläche: Gleiten = schweben/drehen (Stick erscheint am Finger)
            Color.clear
                .contentShape(Rectangle())
                .gesture(glideGesture, including: isPlaying ? .all : .none)
                .ignoresSafeArea()

            if let glide {
                GlideIndicator(origin: glide.origin, offset: glide.offset, radius: Self.glideRadius)
                    .ignoresSafeArea()
            }

            if isPlaying {
                VStack(spacing: 0) {
                    hud
                    Spacer()
                    controls
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .transition(.opacity)
            }

            if confirmEnd { endConfirmation }

            if let outcome = controller.outcome, controller.phase == .finished {
                resultOverlay(outcome)
                    .transition(.opacity)
            }

            Color.black
                .opacity(controller.fade)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            if controller.phase == .intro || controller.phase == .returning {
                skipLayer
            }

            #if DEBUG
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("spacewalk.debug.state")
                .accessibilityValue(controller.debugState)
                .allowsHitTesting(false)
            #endif
        }
        .animation(.easeInOut(duration: 0.3), value: controller.outcome)
        .animation(.easeInOut(duration: 0.25), value: controller.phase)
        .onAppear { controller.start() }
        .onDisappear { controller.stop() }
        .onChange(of: controller.outcome) { _, outcome in
            guard let outcome, reward == nil else { return }
            glide = nil
            isHoldPressed = false
            reward = coordinator.station.finishSpacewalk(repairs: outcome.repairs, ore: outcome.ore,
                                                         asteroidsMined: outcome.asteroidsMined,
                                                         breachRepaired: outcome.breachRepaired)
            controller.stop()
        }
        .onChange(of: controller.target == nil) { _, noTarget in
            // Ziel verschwunden (erledigt/weggeschwebt): Halten beenden
            if noTarget { isHoldPressed = false; controller.isHolding = false }
        }
    }

    // MARK: HUD

    private var hud: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                oxygenGauge
                Spacer()
                Button {
                    Haptics.tap()
                    confirmEnd = true
                } label: {
                    Label("Beenden", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .panel(cornerRadius: 22)
                }
                .accessibilityIdentifier("spacewalk.end")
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
            if controller.hasBreach {
                objectiveChip
            }
        }
        .padding(.top, 8)
    }

    /// Hauptziel des Notfalls: Richtungspfeil + Entfernung.
    @ViewBuilder
    private var objectiveChip: some View {
        HStack(spacing: 8) {
            if controller.breachRepaired {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.credit)
                Text("Hüllenbruch geflickt – zurück zur Schleuse")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
            } else if let bearing = controller.objectiveBearing, let distance = controller.objectiveDistance {
                Image(systemName: "location.north.fill")
                    .rotationEffect(.radians(Double(-bearing)))
                    .foregroundStyle(Theme.alert)
                Text("Einschlagstelle \(Int(distance.rounded())) m")
                    .font(.hud(13))
                    .foregroundStyle(Theme.textPrimary)
                if abs(controller.objectiveHeight) > 1.5 {
                    Image(systemName: controller.objectiveHeight > 0 ? "arrow.up" : "arrow.down")
                        .foregroundStyle(Theme.accent)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .panel(cornerRadius: 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("spacewalk.objective")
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
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .panel(cornerRadius: 12)
    }

    // MARK: Steuerung

    private var controls: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(hint)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .panel(cornerRadius: 12)
                    .allowsHitTesting(false)
            }
            Spacer()
            VStack(spacing: 10) {
                HoldPadButton(symbol: "chevron.up", label: "Steigen", identifier: "spacewalk.up") { pressed in
                    controller.verticalInput = pressed ? 1 : 0
                }
                HoldPadButton(symbol: "chevron.down", label: "Sinken", identifier: "spacewalk.down") { pressed in
                    controller.verticalInput = pressed ? -1 : 0
                }
            }
            holdButton
        }
    }

    private var hint: String {
        if controller.target != nil { return "Halten zum Arbeiten" }
        if controller.hasBreach, !controller.breachRepaired { return "Gleiten: schweben · seitlich: drehen" }
        return controller.repairs + controller.asteroidsMined == controller.damageTotal + controller.asteroidTotal
            ? "Alles erledigt – Beenden"
            : "Fliege zu einer Markierung"
    }

    /// Großer Halten-Knopf mit Fortschrittsring. Bleibt immer an derselben Stelle (kein
    /// Neuaufbau beim Ziel-Wechsel – sonst geht der laufende Finger verloren).
    private var holdButton: some View {
        let target = controller.target
        let isRepair = target?.kind != .asteroid
        let enabled = target != nil
        let tint = isRepair ? (target?.isBreach == true ? Theme.alert : Theme.accent) : Theme.credit
        return VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(Theme.panel.opacity(0.85))
                Circle()
                    .trim(from: 0, to: CGFloat(target?.progress ?? 0))
                    .stroke(tint, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(5)
                Image(systemName: isRepair ? "wrench.and.screwdriver.fill" : "hammer.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(isHoldPressed && enabled ? Theme.void : Theme.textPrimary)
                    .padding(22)
                    .background(Circle().fill(isHoldPressed && enabled ? tint : .clear))
                    .padding(10)
            }
            .frame(width: 104, height: 104)
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(isHoldPressed ? 0.94 : 1)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isHoldPressed else { return }
                        isHoldPressed = true
                        if controller.target != nil {
                            controller.isHolding = true
                            Haptics.pickup()
                        }
                    }
                    .onEnded { _ in
                        isHoldPressed = false
                        controller.isHolding = false
                    }
            )
            Text(!enabled ? "Kein Ziel" : (isRepair ? "Halten: Reparieren" : "Halten: Abbauen"))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
        }
        .accessibilityElement()
        .accessibilityIdentifier("spacewalk.hold")
        .accessibilityLabel(isRepair ? "Reparieren" : "Abbauen")
        .accessibilityValue(enabled ? "\(Int((target?.progress ?? 0) * 100)) Prozent" : "kein Ziel")
        .accessibilityHint("Gedrückt halten")
        .animation(.snappy(duration: 0.15), value: isHoldPressed)
    }

    // MARK: Gleiten

    static let glideRadius: CGFloat = 70

    private var glideGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .local)
            .onChanged { value in
                let origin = glide?.origin ?? value.startLocation
                let dx = value.location.x - origin.x
                let dy = value.location.y - origin.y
                let length = max(hypot(dx, dy), 0.001)
                let clamped = min(length, Self.glideRadius)
                glide = (origin, CGSize(width: dx / length * clamped, height: dy / length * clamped))
                let deadZone: CGFloat = 8
                let magnitude = clamped < deadZone ? 0 : (clamped - deadZone) / (Self.glideRadius - deadZone)
                controller.moveInput = SIMD2(Float(dx / length * magnitude), Float(-dy / length * magnitude))
            }
            .onEnded { _ in
                glide = nil
                controller.moveInput = .zero
            }
    }

    // MARK: Überspringen

    private var skipLayer: some View {
        Color.clear
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .onTapGesture {
                guard canSkip else { return }
                if controller.phase == .intro { controller.skipIntro() } else { controller.skipReturn() }
            }
            .overlay(alignment: .bottom) {
                if canSkip {
                    Text("Tippen zum Überspringen")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .panel(cornerRadius: 12)
                        .padding(.bottom, 40)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityElement()
            .accessibilityIdentifier("cinematic.skip")
            .accessibilityAddTraits(.isButton)
    }

    // MARK: Beenden

    private var endConfirmation: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
                .onTapGesture { confirmEnd = false }
            VStack(spacing: 14) {
                Text("Spacewalk beenden?")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(controller.hasBreach && !controller.breachRepaired
                     ? "Der Hüllenbruch ist noch offen. Die bisherige Ausbeute wird gutgeschrieben."
                     : "Die bisherige Ausbeute wird gutgeschrieben.")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                Button {
                    confirmEnd = false
                    controller.endManually()
                } label: {
                    Label("Zurück zur Schleuse", systemImage: "arrow.uturn.backward")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HoloButtonStyle())
                Button("Weiterarbeiten") { confirmEnd = false }
                    .buttonStyle(HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textPrimary))
            }
            .padding(20)
            .background(Theme.void.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            .padding(.horizontal, 32)
        }
        .transition(.opacity)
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
                Text(outcome.reason == .oxygen ? "Die Leine zieht dich sicher zur Schleuse zurück."
                     : (outcome.breachRepaired ? "Hüllenbruch geflickt – die Station ist wieder dicht." : "Zurück zur EVA-Schleuse."))
                    .font(.system(size: 15, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 8) {
                    if controller.hasBreach {
                        resultRow("Hüllenbruch", outcome.breachRepaired ? "geflickt" : "offen")
                    }
                    resultRow("Schäden repariert", "\(outcome.repairs)/\(controller.damageTotal)")
                    resultRow("Asteroiden abgebaut", "\(outcome.asteroidsMined)/\(controller.asteroidTotal)")
                    resultRow("Erz gewonnen", "\(outcome.ore)")
                }
                .padding(14)
                .panel()
                if let reward {
                    RewardDoubler(reward: reward, placement: .spacewalkBonus) {}
                }
                Button {
                    Haptics.tap()
                    controller.returnToAirlock {
                        coordinator.returnToHub(throughAirlock: true)
                    }
                } label: {
                    Label("Zurück zur Station", systemImage: "house.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textPrimary))
                .accessibilityIdentifier("spacewalk.returnToStation")
                if controller.plan.incidentID == nil {
                    Text(coordinator.station.spacewalksRemaining == 1 ? "Heute noch 1 Ausflug" : "Heute noch \(coordinator.station.spacewalksRemaining) Ausflüge")
                        .font(.hud(13))
                        .foregroundStyle(Theme.textSecondary)
                }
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
}

/// Runder Halte-Knopf (z. B. Steigen/Sinken): meldet Drücken/Loslassen.
struct HoldPadButton: View {
    let symbol: String
    let label: String
    let identifier: String
    let onPress: (Bool) -> Void
    @State private var isPressed = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(isPressed ? Theme.void : Theme.textPrimary)
            .frame(width: 52, height: 46)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isPressed ? Theme.accent : Theme.panel.opacity(0.85)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isPressed else { return }
                        isPressed = true
                        Haptics.tap()
                        onPress(true)
                    }
                    .onEnded { _ in
                        isPressed = false
                        onPress(false)
                    }
            )
            .onDisappear { if isPressed { isPressed = false; onPress(false) } }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
    }
}
