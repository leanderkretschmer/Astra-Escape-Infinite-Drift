import AstraCore
import SwiftUI

/// Reparatur eines Stationsnotfalls am Ort: passendes Minispiel, Erfolg behebt den Notfall.
/// Alternativ per Werbung eine Reparaturdrohne schicken.
struct IncidentRepairView: View {
    let incidentID: Int
    @Environment(GameCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @State private var reward: Price?
    @State private var isShowingAd = false

    private var incident: StationIncident? { coordinator.station.incident(incidentID) }

    var body: some View {
        VStack(spacing: 16) {
            StationSheetHeader(title: incident?.kind.title ?? "Reparatur") { dismiss() }
            if let reward {
                success(reward)
            } else if let incident {
                VStack(alignment: .leading, spacing: 6) {
                    Label(incident.site.title, systemImage: "mappin.and.ellipse")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.alert)
                    Text(instructions(incident.kind))
                        .font(.system(size: 15, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    switch incident.kind {
                    case .systemFault: CodeFaultGame(seed: UInt64(incident.id), onSolved: solve)
                    case .wiring: WiringGame(seed: UInt64(incident.id), onSolved: solve)
                    case .component: ComponentSwapGame(seed: UInt64(incident.id), onSolved: solve)
                    case .hullBreach:
                        Text("Hüllenbrüche werden draußen repariert – geh zur EVA-Schleuse.")
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .frame(maxHeight: .infinity)
                if incident.kind != .hullBreach {
                    Button {
                        Task {
                            isShowingAd = true
                            if await coordinator.ads.showRewarded(.moduleSpeedup) { solve() }
                            isShowingAd = false
                        }
                    } label: {
                        Label("Reparaturdrohne schicken", systemImage: "play.rectangle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textPrimary))
                    .disabled(isShowingAd)
                }
            } else {
                Spacer()
                Text("Bereits behoben.")
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(StationBackground().ignoresSafeArea())
    }

    private func instructions(_ kind: IncidentKind) -> String {
        switch kind {
        case .systemFault: "Ein Bug legt das Terminal lahm. Tippe die fehlerhafte Codezeile an."
        case .wiring: "Das Paneel ist offen. Ziehe jedes Kabel zur Buchse in derselben Farbe."
        case .component: "Ein Modul ist durchgebrannt. Zieh es in den Ausschuss und setz das Ersatzteil ein."
        case .hullBreach: ""
        }
    }

    private func solve() {
        guard reward == nil, let price = coordinator.station.resolveIncident(incidentID) else { return }
        Haptics.purchase()
        withAnimation(.snappy) { reward = price }
    }

    private func success(_ reward: Price) -> some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 64, weight: .semibold))
                .foregroundStyle(Theme.credit)
                .shadow(color: Theme.credit.opacity(0.6), radius: 18)
            Text("Repariert!")
                .font(.system(size: 28, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            PriceLabel(price: reward, size: 22)
            Spacer()
            Button {
                dismiss()
            } label: {
                Label("Fertig", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(HoloButtonStyle())
            .accessibilityIdentifier("incident.done")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("incident.solved")
    }
}

// MARK: - Systemfehler: fehlerhafte Codezeile finden

private struct CodeFaultGame: View {
    let seed: UInt64
    let onSolved: () -> Void
    @State private var round = 0
    @State private var wrong: Int?

    private struct Puzzle {
        let lines: [String]
        let bug: Int
    }

    private static let puzzles: [Puzzle] = [
        Puzzle(lines: ["func ventilate(o2: Double) {", "  let target = 0.21", "  if o2 = target {", "    valve.close()",
                       "  }", "}"], bug: 2),
        Puzzle(lines: ["var total = 0", "for cell in cells {", "  total += cell.charge", "}",
                       "let avg = total / 0", "panel.show(avg)"], bug: 4),
        Puzzle(lines: ["let doors = airlock.doors", "for i in 0...doors.count {", "  doors[i].seal()", "}",
                       "airlock.pressurize()", "log(\"ok\")"], bug: 1),
        Puzzle(lines: ["func heat(_ t: Double) -> Double {", "  guard t > 0 else { return 0 }", "  return heat(t)", "}",
                       "let core = heat(310)", "reactor.set(core)"], bug: 2),
        Puzzle(lines: ["struct Pump {", "  var rpm: Int", "}", "var pump = Pump(rpm: 1200)", "pump.rpm = \"max\"",
                       "pump.start()"], bug: 4),
        Puzzle(lines: ["let sensors = scan()", "if sensors.isEmpty {", "  alarm.on()", "}", "let first = sensors[sensors.count]",
                       "track(first)"], bug: 4),
    ]

    private var puzzle: Puzzle {
        Self.puzzles[Int((seed &* 7 &+ UInt64(round) &* 3) % UInt64(Self.puzzles.count))]
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Terminal \(round + 1)/2")
                    .font(.hud(13))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(puzzle.lines.enumerated()), id: \.offset) { index, line in
                    Button {
                        tap(index)
                    } label: {
                        HStack(spacing: 10) {
                            Text("\(index + 1)")
                                .foregroundStyle(Theme.textSecondary.opacity(0.6))
                                .frame(width: 18, alignment: .trailing)
                            Text(line)
                                .foregroundStyle(wrong == index ? Theme.alert : Theme.accent)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Spacer(minLength: 0)
                        }
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .padding(.vertical, 9)
                        .padding(.horizontal, 10)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(wrong == index ? Theme.alert.opacity(0.18) : Theme.panel.opacity(0.7)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("incident.code.line.\(index)")
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line, lineWidth: 1))
            #if DEBUG
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("incident.debug.solution")
                .accessibilityValue("\(puzzle.bug)")
            #endif
            Spacer(minLength: 0)
        }
    }

    private func tap(_ index: Int) {
        guard index == puzzle.bug else {
            Haptics.denied()
            withAnimation(.snappy) { wrong = index }
            return
        }
        Haptics.tap()
        wrong = nil
        if round >= 1 {
            onSolved()
        } else {
            withAnimation(.snappy) { round += 1 }
        }
    }
}

// MARK: - Kabelschaden: Kabel farblich verbinden

private struct WiringGame: View {
    let seed: UInt64
    let onSolved: () -> Void

    private struct Wire: Identifiable, Equatable {
        let id: String
        let color: Color
    }

    private static let wires = [
        Wire(id: "rot", color: Color(red: 1, green: 0.3, blue: 0.28)),
        Wire(id: "gelb", color: Color(red: 1, green: 0.82, blue: 0.25)),
        Wire(id: "blau", color: Color(red: 0.3, green: 0.6, blue: 1)),
        Wire(id: "gruen", color: Color(red: 0.35, green: 0.95, blue: 0.5)),
    ]

    @State private var connected: Set<String> = []
    @State private var dragging: (id: String, point: CGPoint)?

    private var leftOrder: [Wire] { shuffled(salt: 1) }
    private var rightOrder: [Wire] { shuffled(salt: 2) }

    private func shuffled(salt: UInt64) -> [Wire] {
        var rng = SplitMix64(seed: seed &* 31 &+ salt)
        var order = Self.wires.shuffled(using: &rng)
        if salt == 2, order == shuffled(salt: 1) { order.reverse() }
        return order
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.black.opacity(0.55))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.line, lineWidth: 1))
                // Verbundene + gezogene Kabel
                Canvas { context, _ in
                    for wire in Self.wires where connected.contains(wire.id) {
                        drawCable(&context, from: left(wire.id, size), to: right(wire.id, size), color: wire.color)
                    }
                    if let dragging, let wire = Self.wires.first(where: { $0.id == dragging.id }) {
                        drawCable(&context, from: left(wire.id, size), to: dragging.point, color: wire.color)
                    }
                }
                ForEach(rightOrder) { wire in
                    socket(wire, filled: connected.contains(wire.id))
                        .position(right(wire.id, size))
                        .accessibilityIdentifier("incident.wire.right.\(wire.id)")
                }
                ForEach(leftOrder) { wire in
                    plug(wire)
                        .position(left(wire.id, size))
                        .gesture(dragGesture(wire, size: size), including: connected.contains(wire.id) ? .none : .all)
                        .accessibilityIdentifier("incident.wire.left.\(wire.id)")
                }
            }
            .coordinateSpace(name: "wiring")
        }
        .frame(height: 340)
    }

    private func row(_ index: Int, _ size: CGSize) -> CGFloat {
        let spacing = (size.height - 60) / 3
        return 30 + CGFloat(index) * spacing
    }

    private func left(_ id: String, _ size: CGSize) -> CGPoint {
        CGPoint(x: 46, y: row(leftOrder.firstIndex { $0.id == id } ?? 0, size))
    }

    private func right(_ id: String, _ size: CGSize) -> CGPoint {
        CGPoint(x: size.width - 46, y: row(rightOrder.firstIndex { $0.id == id } ?? 0, size))
    }

    private func plug(_ wire: Wire) -> some View {
        ZStack {
            Circle().fill(wire.color)
            Circle().strokeBorder(Color.white.opacity(0.7), lineWidth: 2)
            Image(systemName: "bolt.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.void)
        }
        .frame(width: 50, height: 50)
        .contentShape(Circle().inset(by: -10))
        .shadow(color: wire.color.opacity(0.6), radius: 8)
    }

    private func socket(_ wire: Wire, filled: Bool) -> some View {
        ZStack {
            Circle().fill(filled ? wire.color : Theme.panel)
            Circle().strokeBorder(wire.color, lineWidth: 4)
            Circle().fill(Theme.void).frame(width: 14, height: 14).opacity(filled ? 0 : 1)
        }
        .frame(width: 50, height: 50)
    }

    private func drawCable(_ context: inout GraphicsContext, from a: CGPoint, to b: CGPoint, color: Color) {
        var path = Path()
        path.move(to: a)
        let mid = (a.x + b.x) / 2
        path.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
        context.stroke(path, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: 12, lineCap: .round))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 8, lineCap: .round))
    }

    private func dragGesture(_ wire: Wire, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("wiring"))
            .onChanged { value in dragging = (wire.id, value.location) }
            .onEnded { value in
                dragging = nil
                // Nächste Buchse in Reichweite
                let target = rightOrder.min {
                    hypot(right($0.id, size).x - value.location.x, right($0.id, size).y - value.location.y)
                        < hypot(right($1.id, size).x - value.location.x, right($1.id, size).y - value.location.y)
                }
                guard let target else { return }
                let point = right(target.id, size)
                guard hypot(point.x - value.location.x, point.y - value.location.y) < 55 else { return }
                if target.id == wire.id {
                    Haptics.tap()
                    AudioManager.shared.play(.scrapPickup)
                    connected.insert(wire.id)
                    if connected.count == Self.wires.count { onSolved() }
                } else {
                    Haptics.denied()
                }
            }
    }
}

// MARK: - Defektes Bauteil: durchgebranntes Modul tauschen

private struct ComponentSwapGame: View {
    let seed: UInt64
    let onSolved: () -> Void

    private enum Step { case removeBurnt, insertSpare }
    @State private var step = Step.removeBurnt
    @State private var dragOffset: CGSize = .zero

    private var burntSlot: Int { Int(seed % 3) }
    private var part: (name: String, symbol: String) {
        [("Sicherung", "bolt.batteryblock.fill"), ("Platine", "cpu.fill"), ("Filter", "aqi.medium")][Int(seed / 3 % 3)]
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.black.opacity(0.55))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.line, lineWidth: 1))
                Text("Schaltschrank")
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(Theme.textSecondary)
                    .position(x: size.width / 2, y: 20)
                ForEach(0..<3, id: \.self) { index in
                    slotView(index, size: size)
                }
                // Ausschuss (links unten) und Ersatzteil (rechts unten)
                VStack(spacing: 6) {
                    Image(systemName: "trash.fill").font(.system(size: 26))
                    Text("Ausschuss").font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(step == .removeBurnt ? Theme.alert : Theme.textSecondary)
                .frame(width: 100, height: 90)
                .background(RoundedRectangle(cornerRadius: 14).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .foregroundStyle(step == .removeBurnt ? Theme.alert : Theme.line))
                .position(bin(size))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("incident.component.bin")

                if step == .insertSpare {
                    module(burnt: false)
                        .offset(dragOffset)
                        .position(spare(size))
                        .gesture(drag(size: size))
                        .accessibilityIdentifier("incident.component.spare")
                } else {
                    module(burnt: false).opacity(0.35).position(spare(size))
                }
                Text(step == .removeBurnt ? "1. Defektes Modul herausziehen" : "2. Ersatzteil einsetzen")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .position(x: size.width / 2, y: size.height - 16)
            }
        }
        .frame(height: 360)
    }

    private func slot(_ index: Int, _ size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + CGFloat(index - 1) * min(110, size.width / 3.3), y: 110)
    }

    private func bin(_ size: CGSize) -> CGPoint { CGPoint(x: 70, y: size.height - 90) }
    private func spare(_ size: CGSize) -> CGPoint { CGPoint(x: size.width - 70, y: size.height - 90) }

    @ViewBuilder
    private func slotView(_ index: Int, size: CGSize) -> some View {
        let isBurntSlot = index == burntSlot
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(Theme.panel)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isBurntSlot && step == .insertSpare ? Theme.accent : Theme.line,
                                                                         style: StrokeStyle(lineWidth: 2, dash: isBurntSlot && step == .insertSpare ? [6, 4] : [])))
                .frame(width: 86, height: 110)
            if !isBurntSlot {
                module(burnt: false)
            } else if step == .removeBurnt {
                module(burnt: true)
                    .offset(dragOffset)
                    .gesture(drag(size: size))
                    .accessibilityIdentifier("incident.component.burnt")
            }
        }
        .position(slot(index, size))
        .accessibilityElement(children: isBurntSlot && step == .removeBurnt ? .contain : .ignore)
        .accessibilityIdentifier(isBurntSlot ? "incident.component.slot" : "incident.component.slot.\(index)")
    }

    private func module(burnt: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: burnt ? "flame.fill" : part.symbol)
                .font(.system(size: 26, weight: .semibold))
            Text(burnt ? "defekt" : part.name)
                .font(.system(size: 11, weight: .bold, design: .rounded))
        }
        .foregroundStyle(burnt ? Theme.alert : Theme.void)
        .frame(width: 70, height: 92)
        .background(RoundedRectangle(cornerRadius: 10).fill(burnt ? Color(white: 0.12) : Theme.accent))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(burnt ? Theme.alert.opacity(0.7) : .white.opacity(0.5), lineWidth: 1.5))
        .shadow(color: burnt ? Theme.alert.opacity(0.5) : Theme.accent.opacity(0.4), radius: burnt ? 10 : 6)
        .contentShape(Rectangle())
    }

    private func drag(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in dragOffset = value.translation }
            .onEnded { value in
                let start = step == .removeBurnt ? slot(burntSlot, size) : spare(size)
                let end = CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height)
                let goal = step == .removeBurnt ? bin(size) : slot(burntSlot, size)
                withAnimation(.snappy) { dragOffset = .zero }
                guard hypot(end.x - goal.x, end.y - goal.y) < 70 else {
                    Haptics.denied()
                    return
                }
                Haptics.tap()
                AudioManager.shared.play(.scrapPickup)
                if step == .removeBurnt {
                    withAnimation(.snappy) { step = .insertSpare }
                } else {
                    onSolved()
                }
            }
    }
}
