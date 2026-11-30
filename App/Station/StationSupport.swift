import AstraCore
import SwiftUI

extension StationManager {
    /// Produktiv-Instanz mit UserDefaults-Persistenz (eigener Schlüssel `astra.station.v1`).
    ///
    /// DEBUG-Startargumente:
    /// * `-AstraResetStation` – Stationsstand löschen
    /// * `-AstraUnlockAllModules [Stufe]` – alle Module sofort auf Stufe (Standard 1)
    /// * `-AstraNoIncidents` – keine zufälligen Notfälle (UI-Tests), offene werden verworfen
    static func live(upgrades: UpgradeManager) -> StationManager {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-AstraResetStation") {
            UserDefaults.standard.removeObject(forKey: "astra.station.v1")
        }
        #endif
        let manager = StationManager(upgrades: upgrades, store: UserDefaultsStationStore())
        #if DEBUG
        if let index = arguments.firstIndex(of: "-AstraUnlockAllModules") {
            let level = arguments.indices.contains(index + 1) ? Int(arguments[index + 1]) ?? 1 : 1
            manager.debugSetAllModules(level: level)
        }
        if arguments.contains("-AstraNoIncidents") {
            for incident in manager.incidents { manager.resolveIncident(incident.id) }
            return manager
        }
        #endif
        // Stationsnotfälle in Echtzeit
        manager.incidentsEnabled = true
        return manager
    }
}

/// Preis-Anzeige (Credits + Schrott), rot eingefärbt wenn nicht bezahlbar.
struct PriceLabel: View {
    let price: Price
    var affordable = true
    var size: CGFloat = 15

    var body: some View {
        HStack(spacing: 10) {
            if price.credits > 0 || price.scrap == 0 {
                CurrencyLabel(kind: .credits, amount: price.credits, size: size)
            }
            if price.scrap > 0 {
                CurrencyLabel(kind: .scrap, amount: price.scrap, size: size)
            }
        }
        .opacity(affordable ? 1 : 0.55)
    }
}

/// Kleines Abzeichen (Punkt) für Badges in Leisten und Listen.
struct BadgeDot: View {
    var body: some View {
        Circle()
            .fill(Theme.credit)
            .frame(width: 10, height: 10)
            .overlay(Circle().strokeBorder(Theme.void, lineWidth: 2))
            .accessibilityHidden(true)
    }
}

enum StationFormat {
    /// „1 Std. 05 Min.“ bzw. „4:32 Min.“
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        if hours > 0 { return String(format: "%d Std. %02d Min.", hours, minutes) }
        return String(format: "%d:%02d Min.", minutes, secs)
    }

    static func amount(_ value: Double, resource: StationResource) -> String {
        resource == .credits ? "\(Int(value.rounded(.down)))" : String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }
}

/// Kopfzeile für Stations-Sheets mit Brieftasche und Schließen-Knopf.
struct StationSheetHeader: View {
    let title: String
    let onClose: () -> Void
    @Environment(GameCoordinator.self) private var coordinator

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            Spacer()
            CurrencyLabel(kind: .credits, amount: coordinator.upgrades.wallet.credits)
            CurrencyLabel(kind: .scrap, amount: coordinator.upgrades.wallet.scrap)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 44, height: 44)
                    .panel(cornerRadius: 22)
            }
            .accessibilityLabel("Schließen")
        }
    }
}

/// Belohnungs-Zeile nach Minispielen/Spacewalks inkl. „Verdoppeln per Werbung“.
struct RewardDoubler: View {
    let reward: Price
    let placement: RewardedPlacement
    let onDoubled: () -> Void
    @Environment(GameCoordinator.self) private var coordinator
    @State private var isDoubled = false
    @State private var isShowingAd = false

    var body: some View {
        VStack(spacing: 14) {
            PriceLabel(price: isDoubled ? Price(credits: reward.credits * 2, scrap: reward.scrap * 2) : reward, size: 24)
                .contentTransition(.numericText())
            if !isDoubled, reward.credits + reward.scrap > 0 {
                Button {
                    Task {
                        isShowingAd = true
                        let rewarded = await coordinator.ads.showRewarded(placement)
                        isShowingAd = false
                        if rewarded {
                            coordinator.station.grantBonus(reward)
                            withAnimation(.snappy) { isDoubled = true }
                            Haptics.purchase()
                            onDoubled()
                        }
                    }
                } label: {
                    Label("Ausbeute verdoppeln", systemImage: "play.rectangle.fill")
                }
                .buttonStyle(HoloButtonStyle(tint: Theme.credit))
                .disabled(isShowingAd)
            } else if isDoubled {
                Label("Verdoppelt!", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.credit)
            }
        }
    }
}

/// Hintergrund der Stations-Sheets: Navy mit dezentem Holo-Raster.
struct StationBackground: View {
    var body: some View {
        ZStack {
            Theme.void
            Canvas { context, size in
                let spacing: CGFloat = 28
                var path = Path()
                var x: CGFloat = 0
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    x += spacing
                }
                var y: CGFloat = 0
                while y < size.height {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    y += spacing
                }
                context.stroke(path, with: .color(Theme.accent.opacity(0.04)), lineWidth: 1)
            }
            LinearGradient(colors: [Theme.accent.opacity(0.08), .clear], startPoint: .top, endPoint: .center)
        }
    }
}

/// Aktionen, die Stations-Sheets im Hub auslösen (schließen das Sheet zuerst).
struct HubActions {
    var startSpacewalk: () -> Void = {}
    /// Notfall-Spacewalk zu einem Hüllenbruch (ID).
    var startIncidentSpacewalk: (Int) -> Void = { _ in }
    var openShop: () -> Void = {}
    var startEscape: () -> Void = {}
    var openMissions: () -> Void = {}
    var openModule: (StationModuleID) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var hubActions = HubActions()
}
