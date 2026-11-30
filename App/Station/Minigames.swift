import AstraCore
import SwiftUI

/// Rahmen für ein Minispiel: Intro (verbraucht beim Start einen Tagesversuch) → Spiel → Ergebnis.
struct MinigameContainer: View {
    let game: MinigameID
    @Environment(GameCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable {
        case intro
        case playing
        case result(quality: Double, reward: Price)
    }

    @State private var phase: Phase = .intro

    var body: some View {
        let station = coordinator.station
        VStack(spacing: 18) {
            StationSheetHeader(title: game.title) { dismiss() }
            switch phase {
            case .intro:
                Spacer()
                Image(systemName: game.symbol)
                    .font(.system(size: 64, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .shadow(color: Theme.accent.opacity(0.6), radius: 18)
                Text(instructions)
                    .font(.system(size: 16, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                HStack {
                    Text("Belohnung bis")
                        .font(.system(size: 14, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    PriceLabel(price: station.minigameReward(game, quality: 1))
                }
                Text("\(station.playsRemaining(game)) von \(station.dailyPlays(game)) Versuchen heute übrig")
                    .font(.hud(14))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button {
                    if station.startMinigame(game) {
                        withAnimation(.snappy) { phase = .playing }
                    } else {
                        Haptics.denied()
                    }
                } label: {
                    Label("Starten", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HoloButtonStyle())
                .disabled(station.playsRemaining(game) == 0)
            case .playing:
                Group {
                    switch game {
                    case .reactorCalibration: ReactorCalibrationGame(onFinish: finish)
                    case .sensorScan: SensorScanGame(onFinish: finish)
                    }
                }
                .transition(.opacity)
            case .result(let quality, let reward):
                Spacer()
                Text(quality >= 0.99 ? "Perfekt!" : (quality >= 0.5 ? "Gut gemacht" : (quality > 0 ? "Geschafft" : "Kein Treffer")))
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text("Genauigkeit \(Int((quality * 100).rounded())) %")
                    .font(.hud(18))
                    .foregroundStyle(Theme.accent)
                RewardDoubler(reward: reward, placement: .dailyBonus) {}
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text("Zurück zur Station")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textPrimary))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(StationBackground().ignoresSafeArea())
        .interactiveDismissDisabled(phase == .playing)
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-AstraMinigameAutostart"), coordinator.station.startMinigame(game) {
                phase = .playing
            }
            #endif
        }
    }

    private var instructions: String {
        switch game {
        case .reactorCalibration:
            "Der Plasma-Regler pendelt hin und her. Tippe auf „Stopp“, sobald er im grünen Bereich steht. Drei Durchgänge, jeder wird schneller und enger."
        case .sensorScan:
            "Asteroiden-Echos tauchen kurz auf dem Radar auf. Tippe sie an, bevor sie verblassen – rote Störsignale nicht berühren!"
        }
    }

    private func finish(quality: Double) {
        let reward = coordinator.station.completeMinigame(game, quality: quality)
        Haptics.purchase()
        withAnimation(.snappy) { phase = .result(quality: quality, reward: reward) }
    }
}

// MARK: - Reaktor-Kalibrierung

/// Timing-Spiel: Regler pendelt (Dreieckswelle), Stopp im grünen Bereich.
struct ReactorCalibrationGame: View {
    let onFinish: (Double) -> Void

    private struct Round {
        let zoneCenter: Double
        let zoneWidth: Double
        let speed: Double
    }

    private static let rounds: [Round] = [
        Round(zoneCenter: 0, zoneWidth: 0.24, speed: 0.55),
        Round(zoneCenter: 0, zoneWidth: 0.17, speed: 0.75),
        Round(zoneCenter: 0, zoneWidth: 0.11, speed: 0.95),
    ]

    @State private var roundIndex = 0
    @State private var zoneCenters: [Double] = (0..<3).map { _ in Double.random(in: 0.2...0.8) }
    @State private var roundStart = Date()
    @State private var scores: [Double] = []
    @State private var frozen: Double?
    @State private var lastHit: Bool?

    var body: some View {
        let round = Self.rounds[min(roundIndex, Self.rounds.count - 1)]
        let center = zoneCenters[min(roundIndex, 2)]
        VStack(spacing: 24) {
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(i < scores.count ? (scores[i] >= 1 ? Theme.credit : (scores[i] > 0 ? Theme.accent : Theme.alert))
                                               : Theme.panelRaised)
                        .frame(width: 14, height: 14)
                }
            }
            Spacer()
            ZStack {
                // Reaktorkern
                Circle()
                    .fill(RadialGradient(colors: [Theme.accent.opacity(0.9), Theme.accent.opacity(0.1)],
                                         center: .center, startRadius: 4, endRadius: 90))
                    .frame(width: 180, height: 180)
                    .blur(radius: lastHit == false ? 6 : 0)
                Image(systemName: "atom")
                    .font(.system(size: 70, weight: .light))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .scaleEffect(lastHit == true ? 1.08 : 1)
            .animation(.snappy, value: lastHit)
            Spacer()
            TimelineView(.animation(paused: frozen != nil)) { context in
                let value = frozen ?? position(at: context.date, speed: round.speed)
                GeometryReader { proxy in
                    let width = proxy.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.panelRaised)
                        Capsule()
                            .fill(Theme.credit.opacity(0.3))
                            .frame(width: width * round.zoneWidth * 1.8)
                            .offset(x: width * (center - round.zoneWidth * 0.9))
                        Capsule()
                            .fill(Color.green.opacity(0.85))
                            .frame(width: width * round.zoneWidth)
                            .offset(x: width * (center - round.zoneWidth / 2))
                        RoundedRectangle(cornerRadius: 3)
                            .fill(.white)
                            .frame(width: 6, height: 54)
                            .shadow(color: .white.opacity(0.8), radius: 6)
                            .offset(x: width * value - 3)
                    }
                    .frame(height: 42)
                    .frame(maxHeight: .infinity)
                }
                .frame(height: 60)
            }
            Button {
                stop(round: round, center: center)
            } label: {
                Text("STOPP")
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(HoloButtonStyle())
            .disabled(frozen != nil)
            .padding(.bottom, 12)
        }
        .onAppear { roundStart = Date() }
    }

    /// Dreieckswelle 0…1…0, Startpunkt links.
    private func position(at date: Date, speed: Double) -> Double {
        let t = date.timeIntervalSince(roundStart) * speed
        let phase = t.truncatingRemainder(dividingBy: 2)
        return phase < 1 ? phase : 2 - phase
    }

    private func stop(round: Round, center: Double) {
        let value = position(at: Date(), speed: round.speed)
        frozen = value
        let distance = abs(value - center)
        let score: Double = distance <= round.zoneWidth / 2 ? 1 : (distance <= round.zoneWidth * 0.9 ? 0.5 : 0)
        scores.append(score)
        lastHit = score >= 1
        if score >= 1 { Haptics.pickup() } else { Haptics.denied() }
        Task {
            try? await Task.sleep(for: .milliseconds(800))
            lastHit = nil
            if scores.count >= Self.rounds.count {
                onFinish(scores.reduce(0, +) / Double(Self.rounds.count))
            } else {
                roundIndex += 1
                frozen = nil
                roundStart = Date()
            }
        }
    }
}

// MARK: - Sensor-Scan

/// Radar-Spiel: Echos (Asteroiden) antippen, Störsignale meiden. 20 Sekunden.
struct SensorScanGame: View {
    let onFinish: (Double) -> Void

    private struct Blip: Identifiable {
        let id: Int
        let position: CGPoint   // relativ (−1…1)
        let appear: TimeInterval
        let duration: TimeInterval
        let isDecoy: Bool
    }

    private static let length: TimeInterval = 20

    @State private var start = Date()
    @State private var blips: [Blip] = Self.makeBlips()
    @State private var hits: Set<Int> = []
    @State private var decoysTapped: Set<Int> = []
    @State private var finished = false

    private static func makeBlips() -> [Blip] {
        var result: [Blip] = []
        var t: TimeInterval = 0.8
        var i = 0
        while t < length - 1.2 {
            let angle = Double.random(in: 0..<(2 * .pi))
            let radius = Double.random(in: 0.25...0.88)
            let decoy = i > 2 && Double.random(in: 0...1) < 0.22
            result.append(Blip(id: i, position: CGPoint(x: cos(angle) * radius, y: sin(angle) * radius),
                               appear: t, duration: decoy ? 1.6 : max(0.95, 1.6 - t * 0.03), isDecoy: decoy))
            t += Double.random(in: 0.7...1.15)
            i += 1
        }
        return result
    }

    private var targetCount: Int { blips.filter { !$0.isDecoy }.count }

    var body: some View {
        VStack(spacing: 16) {
            TimelineView(.animation(paused: finished)) { context in
                let elapsed = context.date.timeIntervalSince(start)
                VStack(spacing: 16) {
                    HStack {
                        Label("\(hits.count)/\(targetCount)", systemImage: "scope")
                            .font(.hud(18))
                            .foregroundStyle(Theme.accent)
                        Spacer()
                        Label("\(max(0, Int((Self.length - elapsed).rounded(.up)))) s", systemImage: "timer")
                            .font(.hud(18))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    GeometryReader { proxy in
                        let size = min(proxy.size.width, proxy.size.height)
                        let radius = size / 2
                        ZStack {
                            radar(radius: radius, elapsed: elapsed)
                            ForEach(blips.filter { isVisible($0, elapsed) }) { blip in
                                let age = (elapsed - blip.appear) / blip.duration
                                Button {
                                    tap(blip)
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill((blip.isDecoy ? Theme.alert : Color.green).opacity(0.25))
                                            .frame(width: 56, height: 56)
                                        Circle()
                                            .fill(blip.isDecoy ? Theme.alert : Color.green)
                                            .frame(width: 18, height: 18)
                                            .shadow(color: blip.isDecoy ? Theme.alert : .green, radius: 8)
                                    }
                                    .opacity(1 - age * 0.7)
                                    .scaleEffect(1 - age * 0.25)
                                }
                                .buttonStyle(.plain)
                                .position(x: radius + blip.position.x * radius, y: radius + blip.position.y * radius)
                                .accessibilityLabel(blip.isDecoy ? "Störsignal" : "Asteroiden-Echo")
                            }
                        }
                        .frame(width: size, height: size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            Text("Grün antippen · Rot meiden")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
        }
        .task {
            start = Date()
            try? await Task.sleep(for: .seconds(Self.length))
            finish()
        }
    }

    private func radar(radius: CGFloat, elapsed: TimeInterval) -> some View {
        ZStack {
            Circle().fill(Color(red: 0.02, green: 0.12, blue: 0.08))
            ForEach(1..<4) { ring in
                Circle()
                    .strokeBorder(Color.green.opacity(0.25), lineWidth: 1)
                    .padding(radius * CGFloat(ring) / 4)
            }
            Rectangle().fill(Color.green.opacity(0.2)).frame(width: 1)
            Rectangle().fill(Color.green.opacity(0.2)).frame(height: 1)
            // Rotierender Sweep
            AngularGradient(colors: [Color.green.opacity(0.45), .clear, .clear], center: .center,
                            startAngle: .degrees(0), endAngle: .degrees(360))
                .clipShape(Circle())
                .rotationEffect(.degrees(-elapsed * 140))
            Circle().strokeBorder(Color.green.opacity(0.6), lineWidth: 2)
        }
    }

    private func isVisible(_ blip: Blip, _ elapsed: TimeInterval) -> Bool {
        !hits.contains(blip.id) && !decoysTapped.contains(blip.id) && elapsed >= blip.appear && elapsed < blip.appear + blip.duration
    }

    private func tap(_ blip: Blip) {
        guard !finished else { return }
        if blip.isDecoy {
            decoysTapped.insert(blip.id)
            Haptics.denied()
        } else {
            hits.insert(blip.id)
            Haptics.pickup()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        let quality = max(0, Double(hits.count) - Double(decoysTapped.count)) / Double(max(targetCount, 1))
        onFinish(min(1, quality))
    }
}
