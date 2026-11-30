import AstraCore
import SwiftUI

/// Übersicht aller Stationsmodule mit Bau-Status; Tippen öffnet die Detailansicht.
struct StationModulesView: View {
    @Environment(GameCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @State private var path: [StationModuleID]

    init(initial: StationModuleID? = nil) {
        _path = State(initialValue: initial.map { [$0] } ?? [])
    }

    private var station: StationManager { coordinator.station }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 14) {
                StationSheetHeader(title: "Stationsmodule") { dismiss() }
                ScrollView {
                    VStack(spacing: 12) {
                        ConstructionBanner()
                        ForEach(StationCatalog.all) { definition in
                            NavigationLink(value: definition.id) {
                                ModuleRow(definition: definition)
                            }
                            .buttonStyle(.plain)
                        }
                        Text("Module kosten viel – jeder Escape-Run und jeder Spacewalk bringt dich näher an den nächsten Ausbau.")
                            .font(.system(size: 13, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .background(StationBackground().ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: StationModuleID.self) { id in
                ModuleDetailView(id: id)
            }
        }
    }
}

/// Eine Zeile der Modulliste.
private struct ModuleRow: View {
    let definition: StationModuleDefinition
    @Environment(GameCoordinator.self) private var coordinator

    var body: some View {
        let station = coordinator.station
        let level = station.level(of: definition.id)
        HStack(spacing: 14) {
            ModuleIcon(symbol: definition.symbol, isBuilt: level > 0)
                .overlay(alignment: .topTrailing) {
                    if hasBadge(station) { BadgeDot().offset(x: 3, y: -3) }
                }
            VStack(alignment: .leading, spacing: 5) {
                Text(definition.title)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                ModuleLevelPips(level: level, maxLevel: definition.maxLevel)
                Group {
                    if station.isUnderConstruction(definition.id) {
                        Text("Im Bau – \(StationFormat.duration(station.remainingConstructionTime()))")
                            .foregroundStyle(Theme.credit)
                    } else if level == 0 {
                        Text("Nicht gebaut")
                            .foregroundStyle(Theme.textSecondary)
                    } else {
                        Text(StationCatalog.perks(definition.id, level: level).first ?? "")
                            .foregroundStyle(Theme.accent)
                    }
                }
                .font(.system(size: 13, weight: .medium, design: .rounded))
            }
            Spacer(minLength: 8)
            if let price = station.nextPrice(for: definition.id), level == 0 {
                PriceLabel(price: price, affordable: coordinator.upgrades.wallet.canAfford(price), size: 13)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(14)
        .panel()
        .contentShape(Rectangle())
    }

    private func hasBadge(_ station: StationManager) -> Bool {
        if station.hasCollectable(definition.id) { return true }
        switch definition.id {
        case .reactor: return station.playsRemaining(.reactorCalibration) > 0
        case .observatory: return station.isBuilt(.observatory) && station.playsRemaining(.sensorScan) > 0
        default: return false
        }
    }
}

struct ModuleIcon: View {
    let symbol: String
    var isBuilt = true
    var size: CGFloat = 52

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(isBuilt ? Theme.accent : Theme.textSecondary)
            .frame(width: size, height: size)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isBuilt ? Theme.accent.opacity(0.5) : Theme.line, lineWidth: 1))
    }
}

struct ModuleLevelPips: View {
    let level: Int
    let maxLevel: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<maxLevel, id: \.self) { i in
                Capsule()
                    .fill(i < level ? Theme.accent : Theme.panelRaised)
                    .frame(width: 18, height: 5)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Stufe \(level) von \(maxLevel)")
    }
}

/// Zeigt den laufenden Bauauftrag mit Restzeit und Werbe-Beschleunigung.
struct ConstructionBanner: View {
    @Environment(GameCoordinator.self) private var coordinator
    @State private var isShowingAd = false

    var body: some View {
        let station = coordinator.station
        if let job = station.construction {
            let definition = StationCatalog.definition(job.module)
            let total = definition.buildDuration(forLevel: job.targetLevel)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = max(0, job.finishesAt.timeIntervalSince(context.date))
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Bautrupp: \(definition.title) → Stufe \(job.targetLevel)", systemImage: "hammer.fill")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.credit)
                        Spacer()
                    }
                    ProgressView(value: 1 - remaining / max(total, 1))
                        .tint(Theme.credit)
                    HStack {
                        Text("Fertig in \(StationFormat.duration(remaining))")
                            .font(.hud(14))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        if station.adSpeedupsRemaining > 0 {
                            Button {
                                Task {
                                    isShowingAd = true
                                    if await coordinator.ads.showRewarded(.moduleSpeedup) {
                                        station.speedUpConstruction()
                                        Haptics.purchase()
                                    }
                                    isShowingAd = false
                                }
                            } label: {
                                Label("−30 Min.", systemImage: "play.rectangle.fill")
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                            }
                            .buttonStyle(HoloButtonStyle(tint: Theme.credit))
                            .disabled(isShowingAd)
                        }
                    }
                }
                .padding(14)
                .panel()
            }
        }
    }
}

// MARK: - Detail

struct ModuleDetailView: View {
    let id: StationModuleID
    @Environment(GameCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.hubActions) private var hubActions
    @State private var activeGame: MinigameID?
    @State private var toast: String?
    @State private var isShowingAd = false

    private var station: StationManager { coordinator.station }
    private var definition: StationModuleDefinition { StationCatalog.definition(id) }

    var body: some View {
        let level = station.level(of: id)
        ScrollView {
            VStack(spacing: 14) {
                HStack(spacing: 14) {
                    ModuleIcon(symbol: definition.symbol, isBuilt: level > 0, size: 64)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(definition.title)
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        ModuleLevelPips(level: level, maxLevel: definition.maxLevel)
                    }
                    Spacer()
                }
                Text(definition.summary)
                    .font(.system(size: 15, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if station.isUnderConstruction(id) { ConstructionBanner() }

                moduleFeatures(level: level)

                buildCard(level: level)
            }
            .padding(16)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(StationBackground().ignoresSafeArea())
        .navigationBarBackButtonHidden(false)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 10) {
                    CurrencyLabel(kind: .credits, amount: coordinator.upgrades.wallet.credits, size: 14)
                    CurrencyLabel(kind: .scrap, amount: coordinator.upgrades.wallet.scrap, size: 14)
                }
            }
        }
        .tint(Theme.accent)
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .panel(cornerRadius: 22)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: toast)
        .fullScreenCover(item: $activeGame) { game in
            MinigameContainer(game: game)
                .environment(coordinator)
                .overlay { MockAdOverlay(ads: coordinator.ads) }
        }
    }

    // MARK: Modulfunktionen

    @ViewBuilder
    private func moduleFeatures(level: Int) -> some View {
        switch id {
        case .hydroponics, .workshop:
            if level > 0 { ProductionCard(id: id, onMessage: show) }
            if id == .workshop, level > 0 { WorkshopTradeCard(onMessage: show) }
        case .reactor:
            minigameCard(.reactorCalibration,
                         subtitle: level == 0 ? "Notreaktor: 1 Kalibrierung pro Tag. Der Ausbau bringt mehr Versuche und höhere Belohnungen."
                                              : "Stoppe den Regler im grünen Bereich – 3 Durchgänge.")
            if level > 0 { infoCard(StationCatalog.perks(id, level: level)) }
        case .observatory:
            if level > 0 {
                minigameCard(.sensorScan, subtitle: "Tippe Asteroiden-Echos auf dem Radar an, bevor sie verblassen.")
                Button {
                    hubActions.openMissions()
                } label: {
                    Label("Tägliche Missionen (\(station.missionSlots))", systemImage: "checklist")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textPrimary))
            }
        case .hangar:
            spacewalkCard(level: level)
        }
    }

    private func minigameCard(_ game: MinigameID, subtitle: String) -> some View {
        let remaining = station.playsRemaining(game)
        let unlocked = station.isMinigameUnlocked(game)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(game.title, systemImage: game.symbol)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("\(remaining)/\(station.dailyPlays(game)) heute")
                    .font(.hud(14))
                    .foregroundStyle(remaining > 0 ? Theme.accent : Theme.textSecondary)
            }
            Text(subtitle)
                .font(.system(size: 14, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
            HStack {
                Text("Belohnung bis")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                PriceLabel(price: station.minigameReward(game, quality: 1), size: 14)
            }
            Button {
                activeGame = game
            } label: {
                Label(remaining > 0 ? "Starten" : "Morgen wieder verfügbar", systemImage: remaining > 0 ? "play.fill" : "moon.zzz.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(remaining > 0 && unlocked ? HoloButtonStyle()
                                                   : HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textSecondary))
            .disabled(remaining == 0 || !unlocked)
        }
        .padding(14)
        .panel()
    }

    private func spacewalkCard(level: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Außeneinsatz", systemImage: "figure.walk.motion")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            SpacewalkStats()
            Button {
                hubActions.startSpacewalk()
            } label: {
                Label("Zur Wartungsluke", systemImage: "arrow.right.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(HoloButtonStyle())
            .disabled(station.spacewalksRemaining == 0)
            if level > 0 { infoCard(StationCatalog.perks(id, level: level)) }
        }
        .padding(14)
        .panel()
    }

    private func infoCard(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(lines, id: \.self) { line in
                Label(line, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .labelStyle(TintedIconLabelStyle(tint: Theme.accent))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .panel()
    }

    // MARK: Ausbau

    @ViewBuilder
    private func buildCard(level: Int) -> some View {
        if let price = station.nextPrice(for: id), let duration = station.nextBuildDuration(for: id) {
            let affordable = coordinator.upgrades.wallet.canAfford(price)
            let busy = station.construction != nil
            VStack(alignment: .leading, spacing: 12) {
                Text(level == 0 ? "Modul bauen" : "Ausbau auf Stufe \(level + 1)")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(StationCatalog.perks(id, level: level + 1), id: \.self) { perk in
                        Label(perk, systemImage: "arrow.up.circle.fill")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                            .labelStyle(TintedIconLabelStyle(tint: Theme.credit))
                    }
                    Label("Bauzeit \(StationFormat.duration(duration))", systemImage: "clock.fill")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .labelStyle(TintedIconLabelStyle(tint: Theme.textSecondary))
                }
                HStack {
                    PriceLabel(price: price, affordable: affordable, size: 18)
                    Spacer()
                    Button {
                        build()
                    } label: {
                        Text(busy ? "Bautrupp belegt" : (level == 0 ? "Bauen" : "Ausbauen"))
                    }
                    .buttonStyle(affordable && !busy ? HoloButtonStyle()
                                                     : HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textSecondary))
                    .disabled(busy)
                }
                if !affordable {
                    let missing = coordinator.upgrades.wallet.missing(for: price)
                    Text("Es fehlen \(missingText(missing)).")
                        .font(.system(size: 13, design: .rounded))
                        .foregroundStyle(Theme.alert)
                }
            }
            .padding(14)
            .panel()
        } else {
            Label("Maximal ausgebaut", systemImage: "star.fill")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.credit)
                .frame(maxWidth: .infinity)
                .padding(14)
                .panel()
        }
    }

    private func missingText(_ price: Price) -> String {
        var parts: [String] = []
        if price.credits > 0 { parts.append("\(price.credits.formatted()) Credits") }
        if price.scrap > 0 { parts.append("\(price.scrap) Schrott") }
        return parts.joined(separator: " und ")
    }

    private func build() {
        switch station.build(id) {
        case .started:
            Haptics.purchase()
            show("Bau gestartet!")
        case .insufficientFunds:
            Haptics.denied()
            show("Nicht genug Ressourcen")
        case .constructionBusy:
            Haptics.denied()
            show("Der Bautrupp ist noch beschäftigt")
        case .maxLevelReached:
            break
        }
    }

    private func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(for: .seconds(2))
            if toast == message { toast = nil }
        }
    }
}

struct TintedIconLabelStyle: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}

/// Spacewalk-Kennzahlen (Ausflüge, Sauerstoff, Leine).
struct SpacewalkStats: View {
    @Environment(GameCoordinator.self) private var coordinator

    var body: some View {
        let station = coordinator.station
        let stats = coordinator.upgrades.stationStats
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            GridRow {
                stat("Ausflüge heute", "\(station.spacewalksRemaining)/\(station.dailySpacewalks)", "calendar")
                stat("Sauerstoff", "\(Int(station.spacewalkOxygen)) s", "aqi.medium")
            }
            GridRow {
                stat("Halteleine", "\(Int(stats.tetherRange)) m", "link")
                stat("Reparatur", "×\(String(format: "%.1f", stats.repairSpeedMultiplier).replacingOccurrences(of: ".", with: ","))",
                     "wrench.and.screwdriver.fill")
            }
        }
    }

    private func stat(_ title: String, _ value: String, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.accent)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                Text(value)
                    .font(.hud(15))
                    .foregroundStyle(Theme.textPrimary)
            }
        }
    }
}

// MARK: - Produktion & Werkstatt

/// Lagerstand einer passiven Produktion mit Einsammeln und Werbe-Beschleunigung.
struct ProductionCard: View {
    let id: StationModuleID
    let onMessage: (String) -> Void
    @Environment(GameCoordinator.self) private var coordinator
    @State private var isShowingAd = false

    var body: some View {
        let station = coordinator.station
        if let spec = station.production(of: id) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let pending = station.pending(id, at: context.date)
                let fill = station.storageFill(id, at: context.date)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(id == .hydroponics ? "Ernte" : "Recycler-Ausbeute",
                              systemImage: id == .hydroponics ? "leaf.fill" : "arrow.3.trianglepath")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text("\(StationFormat.amount(spec.perHour, resource: spec.resource))/Std.")
                            .font(.hud(13))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        CurrencyLabel(kind: spec.resource == .credits ? .credits : .scrap,
                                      amount: Int(pending.rounded(.down)), size: 26)
                        Text("/ \(Int(spec.capacity))")
                            .font(.hud(15))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        if fill >= 1 {
                            Text("Lager voll")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.alert)
                        } else {
                            let hours = (spec.capacity - pending) / spec.perHour
                            Text("voll in \(StationFormat.duration(hours * 3600))")
                                .font(.system(size: 13, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    ProgressView(value: min(fill, 1))
                        .tint(fill >= 1 ? Theme.alert : Theme.credit)
                    HStack(spacing: 10) {
                        Button {
                            let price = station.collect(id)
                            if price.credits + price.scrap > 0 {
                                Haptics.purchase()
                                onMessage("+\(price.credits > 0 ? "\(price.credits) Credits" : "\(price.scrap) Schrott") eingesammelt")
                            }
                        } label: {
                            Label("Einsammeln", systemImage: "tray.and.arrow.down.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(station.hasCollectable(id, at: context.date) || pending >= 1 ? HoloButtonStyle()
                                     : HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textSecondary))
                        .disabled(pending < 1)
                        if station.adSpeedupsRemaining > 0, fill < 1 {
                            Button {
                                Task {
                                    isShowingAd = true
                                    if await coordinator.ads.showRewarded(.moduleSpeedup), station.boostProduction(id) {
                                        Haptics.purchase()
                                        onMessage("+2 Std. Produktion")
                                    }
                                    isShowingAd = false
                                }
                            } label: {
                                Label("+2 Std.", systemImage: "play.rectangle.fill")
                            }
                            .buttonStyle(HoloButtonStyle(tint: Theme.credit))
                            .disabled(isShowingAd)
                        }
                    }
                }
                .padding(14)
                .panel()
            }
        }
    }
}

/// Werkstatt: Schrott verkaufen oder ankaufen (mit Tageslimits).
struct WorkshopTradeCard: View {
    let onMessage: (String) -> Void
    @Environment(GameCoordinator.self) private var coordinator
    @State private var amount = 5

    var body: some View {
        let station = coordinator.station
        let level = station.level(of: .workshop)
        let sellRate = StationCatalog.creditsPerScrapSold(workshopLevel: level)
        let buyRate = StationCatalog.creditsPerScrapBought(workshopLevel: level)
        VStack(alignment: .leading, spacing: 12) {
            Label("Recycler-Handel", systemImage: "arrow.left.arrow.right")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
            Stepper(value: $amount, in: 1...30) {
                HStack(spacing: 6) {
                    Text("Menge")
                        .foregroundStyle(Theme.textSecondary)
                    CurrencyLabel(kind: .scrap, amount: amount)
                }
                .font(.system(size: 15, design: .rounded))
            }
            HStack(spacing: 10) {
                tradeButton(title: "Verkaufen", detail: "+\(amount * sellRate) Cr", symbol: "arrow.up.right",
                            enabled: amount <= station.scrapSaleRemainingToday && coordinator.upgrades.wallet.scrap >= amount) {
                    let credits = station.sellScrap(amount)
                    if credits > 0 { Haptics.purchase(); onMessage("+\(credits) Credits") } else { Haptics.denied() }
                }
                tradeButton(title: "Ankaufen", detail: "−\(amount * buyRate) Cr", symbol: "arrow.down.left",
                            enabled: amount <= station.scrapPurchaseRemainingToday
                                && coordinator.upgrades.wallet.credits >= amount * buyRate) {
                    if station.buyScrap(amount) { Haptics.purchase(); onMessage("+\(amount) Schrott") } else { Haptics.denied() }
                }
            }
            Text("Heute noch: \(station.scrapSaleRemainingToday) verkaufen · \(station.scrapPurchaseRemainingToday) ankaufen")
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(14)
        .panel()
    }

    private func tradeButton(title: String, detail: String, symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Label(title, systemImage: symbol)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Text(detail)
                    .font(.hud(12))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .foregroundStyle(enabled ? Theme.void : Theme.textSecondary)
            .background(enabled ? Theme.accent : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(!enabled)
    }
}
