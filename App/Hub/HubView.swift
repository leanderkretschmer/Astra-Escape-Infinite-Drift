import AstraCore
import SwiftUI
import simd

/// Hub-Bildschirm. Der `HubSceneController` wird beim ersten Erscheinen mit dem aktuellen
/// Stationsausbau erzeugt (nicht im `init`, sonst würde jede Neuberechnung eine Station bauen).
struct HubView: View {
    @Environment(GameCoordinator.self) private var coordinator
    @State private var hub: HubSceneController?

    var body: some View {
        ZStack {
            if let hub {
                HubContent(hub: hub)
            } else {
                Theme.void.ignoresSafeArea()
            }
        }
        .onAppear {
            if hub == nil {
                coordinator.station.refresh()
                hub = HubSceneController(layout: StationLayout(station: coordinator.station))
            }
        }
    }
}

/// Sheets, die aus dem Hub geöffnet werden.
enum HubSheet: Identifiable, Equatable {
    case modules(StationModuleID?)
    case missions
    case spacewalk
    case minigame(MinigameID)
    case incident(Int)

    var id: String {
        switch self {
        case .modules(let id): "modules.\(id?.rawValue ?? "all")"
        case .missions: "missions"
        case .spacewalk: "spacewalk"
        case .minigame(let game): "minigame.\(game.rawValue)"
        case .incident(let id): "incident.\(id)"
        }
    }
}

private struct HubContent: View {
    @Environment(GameCoordinator.self) private var coordinator
    let hub: HubSceneController
    /// Unsichtbarer Gleit-Stick: Ursprung und aktuelle Auslenkung des Fingers.
    @State private var glide: (origin: CGPoint, offset: CGSize)?
    @State private var showsSettings = false
    @State private var sheet: HubSheet?
    @State private var badges: Set<HubConsole.Action> = []
    @State private var toast: String?
    @State private var alerts = IncidentAlerts.shared
    /// Nach dem Hinlaufen zur Schleuse direkt die Sequenz starten (Wert = Notfall-ID oder nil).
    @State private var pendingAirlockExit: Int??

    private var station: StationManager { coordinator.station }

    var body: some View {
        @Bindable var coordinator = coordinator
        ZStack {
            HubSceneView(hub: hub)
                .ignoresSafeArea()

            // Ganze Fläche: Gleiten = laufen/drehen (Stick erscheint dort, wo der Finger aufsetzt),
            // Tippen = hinlaufen
            Color.clear
                .contentShape(Rectangle())
                .gesture(glideGesture, including: hub.isCinematic ? .none : .all)
                .simultaneousGesture(SpatialTapGesture().onEnded { value in
                    hub.handleTap(at: value.location)
                }, including: hub.isCinematic ? .none : .all)
                .ignoresSafeArea()

            if let glide {
                GlideIndicator(origin: glide.origin, offset: glide.offset, radius: Self.glideRadius)
                    .ignoresSafeArea()
            }

            #if DEBUG
            // Messpunkt für UI-Tests: Position und Blickrichtung der Figur (unsichtbar)
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("hub.debug.pose")
                .accessibilityValue(String(format: "%.2f,%.2f,%.3f", hub.mapPosition.x, hub.mapPosition.y, hub.mapHeading))
                .allowsHitTesting(false)
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("hub.debug.incidents")
                .accessibilityValue(station.incidents.map { "\($0.id):\($0.kind.rawValue)" }.joined(separator: ";"))
                .allowsHitTesting(false)
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("hub.debug.cinematic")
                .accessibilityValue(hub.cinematicPhase.isEmpty ? "none" : hub.cinematicPhase)
                .allowsHitTesting(false)
            #endif

            if !hub.isCinematic {
            VStack(spacing: 0) {
                topBar
                HStack(alignment: .top) {
                    StationMinimap(hub: hub, badges: badges)
                    Spacer()
                    constructionChip
                }
                .padding(.top, 10)
                Spacer()
                bottomControls
                quickBar
                    .padding(.top, 10)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
            .transition(.opacity)
            }

            Color.black
                .opacity(hub.fade)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            if hub.isCinematic, hub.cinematicPhase != "schnellreise" {
                cinematicSkipLayer
            }

            if let toast {
                Text(toast)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .panel(cornerRadius: 22)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: toast)
        .animation(.easeInOut(duration: 0.3), value: hub.isCinematic)
        .fullScreenCover(isPresented: $showsSettings) {
            SettingsView()
                .environment(coordinator)
                .statusBarHidden()
        }
        .onAppear {
            hub.start()
            refresh()
            if coordinator.hubEntersThroughAirlock {
                coordinator.hubEntersThroughAirlock = false
                hub.playAirlockEntry()
            }
            applyDebugLaunchArguments()
        }
        .onDisappear { hub.stop() }
        .task {
            // Bauaufträge abschließen, Badges/Produktion aktualisieren
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                refresh()
            }
        }
        .onChange(of: StationLayout(station: station)) { _, layout in
            hub.rebuild(layout: layout)
        }
        .onChange(of: hub.lastArrival) { _, arrival in
            guard let arrival, let console = hub.consoles.first(where: { $0.id == arrival.action }) else { return }
            if let pending = pendingAirlockExit, console.id == .spacewalk || console.id == pending.map(HubConsole.Action.incident) {
                pendingAirlockExit = nil
                runAirlockExit(incident: pending)
                return
            }
            interact(with: console)
        }
        #if DEBUG
        .onChange(of: hub.cinematicPhase, initial: true) { _, phase in
            alerts.debugCinematic = phase.isEmpty ? "none" : phase
        }
        #endif
        .onChange(of: alerts.walkRequest) { _, request in
            guard let request else { return }
            alerts.walkRequest = nil
            guard !hub.isCinematic else { return }
            sheet = nil
            hub.walk(to: .incident(request))
        }
        .onChange(of: alerts.lastNew) { _, incident in
            refresh()
            if incident?.kind == .hullBreach { hub.playImpact() }
        }
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .modules(let id): StationModulesView(initial: id)
                case .missions: MissionsView()
                case .spacewalk: SpacewalkLaunchView()
                case .minigame(let game): MinigameContainer(game: game)
                case .incident(let id): IncidentRepairView(incidentID: id)
                }
            }
            .environment(coordinator)
            .environment(\.hubActions, hubActions)
            .presentationDragIndicator(.visible)
            .presentationBackground(Theme.void)
            .overlay { MockAdOverlay(ads: coordinator.ads) }
        }
    }

    // MARK: Leisten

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
            Button {
                Haptics.tap()
                showsSettings = true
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

    /// Laufender Bauauftrag als kleiner Chip (öffnet das Modul).
    @ViewBuilder
    private var constructionChip: some View {
        if let job = station.construction {
            Button {
                sheet = .modules(job.module)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "hammer.fill")
                    Text(StationFormat.duration(max(0, job.finishesAt.timeIntervalSince(station.now))))
                        .font(.hud(13))
                }
                .foregroundStyle(Theme.credit)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .panel(cornerRadius: 18)
            }
            .accessibilityLabel("Bauauftrag \(StationCatalog.definition(job.module).title)")
        }
    }

    private var bottomControls: some View {
        HStack(alignment: .bottom) {
            Spacer()
            VStack(alignment: .trailing, spacing: 10) {
                if let console = hub.nearbyConsole {
                    Button {
                        interact(with: console)
                    } label: {
                        Label(console.prompt, systemImage: console.symbol)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .buttonStyle(console.isAvailable
                        ? HoloButtonStyle()
                        : HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textSecondary))
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                } else {
                    Text(hub.isAutoWalking ? "Unterwegs …" : "Tippe auf eine Konsole")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .panel(cornerRadius: 14)
                }
            }
            .animation(.snappy, value: hub.nearbyConsole)
        }
    }

    /// Schnellzugriff: alle Stationsfunktionen ohne Laufen erreichbar.
    private var quickBar: some View {
        HStack(spacing: 0) {
            quickButton("Escape", "bolt.fill", tint: Theme.alert, badge: false) { coordinator.startEscape() }
            quickButton("Upgrades", "cpu", badge: false) { coordinator.openShop() }
            quickButton("Module", "square.grid.2x2.fill",
                        badge: station.hasAnyCollectable || station.hasFreeMinigame || station.construction == nil && anyModuleAffordable) {
                sheet = .modules(nil)
            }
            quickButton("Spacewalk", "figure.walk.motion", badge: station.spacewalksRemaining > 0) { sheet = .spacewalk }
            quickButton("Missionen", "checklist", badge: station.hasClaimableMission) { sheet = .missions }
        }
        .padding(.vertical, 6)
        .panel(cornerRadius: 22)
    }

    private var anyModuleAffordable: Bool {
        StationModuleID.allCases.contains { station.canBuild($0) }
    }

    private func quickButton(_ title: String, _ symbol: String, tint: Color = Theme.accent, badge: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(height: 24)
                    .overlay(alignment: .topTrailing) {
                        if badge { BadgeDot().offset(x: 8, y: -4) }
                    }
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(badge ? "\(title), neu" : title)
    }

    // MARK: Gleit-Steuerung

    /// Auslenkung (Punkte) für volle Geschwindigkeit bzw. volle Drehung.
    static let glideRadius: CGFloat = 70

    private var glideGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .local)
            .onChanged { value in
                let origin = glide?.origin ?? value.startLocation
                let dx = value.location.x - origin.x
                let dy = value.location.y - origin.y
                let length = max(hypot(dx, dy), 0.001)
                let clamped = min(length, Self.glideRadius)
                let offset = CGSize(width: dx / length * clamped, height: dy / length * clamped)
                glide = (origin, offset)
                // Kleine Totzone gegen Zittern; x = drehen, y = vor/zurück
                let deadZone: CGFloat = 8
                let magnitude = clamped < deadZone ? 0 : (clamped - deadZone) / (Self.glideRadius - deadZone)
                hub.moveInput = SIMD2(Float(dx / length * magnitude), Float(-dy / length * magnitude))
            }
            .onEnded { _ in
                glide = nil
                hub.moveInput = .zero
            }
    }

    // MARK: Aktionen

    private var hubActions: HubActions {
        HubActions(
            startSpacewalk: { closeSheet { beginAirlockExit(incident: nil) } },
            startIncidentSpacewalk: { id in closeSheet { beginAirlockExit(incident: id) } },
            openShop: { closeSheet { coordinator.openShop() } },
            startEscape: { closeSheet { coordinator.startEscape() } },
            openMissions: { closeSheet { sheet = .missions } },
            openModule: { id in closeSheet { sheet = .modules(id) } }
        )
    }

    private func closeSheet(then action: @escaping () -> Void) {
        guard sheet != nil else { action(); return }
        sheet = nil
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            action()
        }
    }

    /// Zur EVA-Schleuse (laufen bzw. aus der Ferne kurz abblenden) und die Sequenz abspielen.
    private func beginAirlockExit(incident: Int?) {
        guard !hub.isCinematic else { return }
        if incident == nil, station.spacewalksRemaining == 0 {
            Haptics.denied()
            sheet = .spacewalk
            return
        }
        let door = SIMD2(EVAAirlock.corridorPoint.x, EVAAirlock.corridorPoint.z)
        let distance = simd_distance(hub.mapPosition, door)
        if distance < 1.6 {
            runAirlockExit(incident: incident)
        } else if distance > 9 {
            hub.quickTravel(to: EVAAirlock.corridorPoint, heading: EVAAirlock.headingOut) {
                runAirlockExit(incident: incident)
            }
        } else {
            pendingAirlockExit = .some(incident)
            hub.walk(to: incident.map(HubConsole.Action.incident) ?? .spacewalk)
        }
    }

    private func runAirlockExit(incident: Int?) {
        hub.playAirlockExit {
            if !coordinator.startSpacewalk(incident: incident) {
                Haptics.denied()
                hub.playAirlockEntry()
            }
        }
    }

    /// Tippen während der Sequenz: überspringen (nach dem ersten Mal).
    private var cinematicSkipLayer: some View {
        Color.clear
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .onTapGesture { hub.skipCinematic() }
            .overlay(alignment: .bottom) {
                if AirlockSequence.isSkippable {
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

    private func interact(with console: HubConsole) {
        hub.cancelRoute()
        switch console.id {
        case .upgrades: coordinator.openShop()
        case .escape: coordinator.startEscape()
        case .spacewalk: sheet = .spacewalk
        case .module(let id): sheet = .modules(id)
        case .incident(let id):
            guard let incident = station.incident(id) else { return }
            if incident.kind == .hullBreach {
                beginAirlockExit(incident: id)
            } else {
                Haptics.tap()
                sheet = .incident(id)
            }
        }
    }

    private func refresh() {
        station.refresh()
        var newBadges: Set<HubConsole.Action> = []
        for id in StationModuleID.allCases where station.hasCollectable(id) {
            newBadges.insert(.module(id))
        }
        if station.playsRemaining(.reactorCalibration) > 0 { newBadges.insert(.module(.reactor)) }
        if station.isBuilt(.observatory), station.playsRemaining(.sensorScan) > 0 { newBadges.insert(.module(.observatory)) }
        if station.spacewalksRemaining > 0 { newBadges.insert(.spacewalk) }
        if newBadges != badges { badges = newBadges }
        hub.setBadges(newBadges)
        hub.setIncidents(station.incidents)
    }


    /// DEBUG: `-AstraStartSpacewalk`, `-AstraOpenModules [modul]`, `-AstraOpenMissions`, `-AstraOpenSpacewalk`,
    /// `-AstraOpenMinigame <reactorCalibration|sensorScan>` (mit `-AstraMinigameAutostart` direkt ins Spiel),
    /// `-AstraWalkToConsole <modul|upgrades|escape|spacewalk>`,
    /// `-AstraIncident <bug|wires|component|asteroid>` (Notfall sofort auslösen + Banner),
    /// optional `-AstraIncidentSite <IncidentSite>` (fester Ort).
    private func applyDebugLaunchArguments() {
        #if DEBUG
        guard !Self.didApplyDebugArguments else { return }
        Self.didApplyDebugArguments = true
        let arguments = ProcessInfo.processInfo.arguments
        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1),
                  !arguments[index + 1].hasPrefix("-") else { return nil }
            return arguments[index + 1]
        }
        if let kind = value(after: "-AstraIncident").flatMap(Self.debugIncidentKind) {
            station.refresh()
            let site = value(after: "-AstraIncidentSite").flatMap(IncidentSite.init(rawValue:))
            if let incident = station.triggerIncident(kind, site: site) {
                refresh()
                IncidentAlerts.shared.show(incident)
                if kind == .hullBreach { hub.playImpact() }
            }
        }
        if arguments.contains("-AstraStartSpacewalk") {
            if station.spacewalksRemaining == 0 { station.grantExtraSpacewalk() }
            coordinator.startSpacewalk()
        } else if arguments.contains("-AstraOpenModules") {
            sheet = .modules(value(after: "-AstraOpenModules").flatMap(StationModuleID.init(rawValue:)))
        } else if arguments.contains("-AstraOpenMissions") {
            sheet = .missions
        } else if let game = value(after: "-AstraOpenMinigame").flatMap(MinigameID.init(rawValue:)) {
            sheet = .minigame(game)
        } else if arguments.contains("-AstraOpenSpacewalk") {
            sheet = .spacewalk
        } else if let target = value(after: "-AstraWalkToConsole") {
            let action: HubConsole.Action? = switch target {
            case "upgrades": .upgrades
            case "escape": .escape
            case "spacewalk": .spacewalk
            default: StationModuleID(rawValue: target).map { .module($0) }
            }
            if let action { hub.walk(to: action) }
        }
        #endif
    }

    #if DEBUG
    @MainActor private static var didApplyDebugArguments = false

    private static func debugIncidentKind(_ name: String) -> IncidentKind? {
        switch name.lowercased() {
        case "bug", "systemfault", "fault": .systemFault
        case "wires", "wiring", "kabel": .wiring
        case "component", "bauteil": .component
        case "asteroid", "hullbreach", "breach": .hullBreach
        default: nil
        }
    }
    #endif
}
