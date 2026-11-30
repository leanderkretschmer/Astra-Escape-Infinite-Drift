import AstraCore
import SwiftUI

/// Hinweise zu neuen Stationsnotfällen im Spiel: erkennt neue Notfälle, zeigt ein Banner
/// (sofern `NotificationPreferences` es erlaubt) und leitet „hinlaufen“ an den Hub weiter.
@MainActor
@Observable
final class IncidentAlerts {
    static let shared = IncidentAlerts()

    /// Aktuelles Banner (nil = keins).
    private(set) var banner: StationIncident?
    /// Zuletzt neu entstandener Notfall (für Effekte wie die Erschütterung im Hub).
    private(set) var lastNew: StationIncident?
    /// Antippen des Banners: Hub soll zu diesem Notfall laufen.
    var walkRequest: Int?
    #if DEBUG
    /// Aktuelle Hub-Sequenz für UI-Tests (bleibt über Screen-Wechsel hinweg abfragbar).
    var debugCinematic = "none"
    #endif

    @ObservationIgnored private var known: Set<Int>?
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    /// Mit dem aktuellen Stand abgleichen (regelmäßig aufrufen).
    func sync(with incidents: [StationIncident]) {
        let ids = Set(incidents.map(\.id))
        guard let known else {
            // Erster Abgleich nach dem Start: bestehende Notfälle zählen nicht als neu
            self.known = ids
            return
        }
        let fresh = incidents.filter { !known.contains($0.id) }
        self.known = ids
        if let banner, !ids.contains(banner.id) { dismiss() }
        guard let newest = fresh.last else { return }
        lastNew = newest
        if NotificationPreferences.shared.allows(.stationEvents) {
            show(newest)
        }
    }

    func show(_ incident: StationIncident) {
        banner = incident
        Haptics.denied()
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        hideTask?.cancel()
        banner = nil
    }

    /// Banner angetippt (nur im Hub): hinlaufen.
    func requestWalk(to incident: StationIncident) {
        walkRequest = incident.id
        dismiss()
    }
}

/// Banner oben im Bild. Im Hub antippbar („hinlaufen“), sonst nur ein dezenter Hinweis.
struct IncidentBannerOverlay: View {
    @Environment(GameCoordinator.self) private var coordinator
    @State private var alerts = IncidentAlerts.shared

    private var isHub: Bool { coordinator.screen == .hub }

    var body: some View {
        VStack {
            #if DEBUG
            // Immer vorhandener Messpunkt (UI-Tests): Sequenz-Phase im Hub
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("app.debug.cinematic")
                .accessibilityValue(alerts.debugCinematic)
                .allowsHitTesting(false)
            #endif
            if let incident = alerts.banner {
                banner(incident)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, isHub ? 4 : 64)
        .animation(.spring(duration: 0.4), value: alerts.banner)
        .task {
            // Notfälle laufen in Echtzeit – auch während Escape-Run und Spacewalk prüfen
            while !Task.isCancelled {
                coordinator.station.refresh()
                alerts.sync(with: coordinator.station.incidents)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func banner(_ incident: StationIncident) -> some View {
        Button {
            guard isHub else { return }
            Haptics.tap()
            alerts.requestWalk(to: incident)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: incident.kind.symbol)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.void)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.alert))
                VStack(alignment: .leading, spacing: 2) {
                    Text(incident.kind.title.uppercased())
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(Theme.alert)
                    Text(incident.message)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if isHub {
                    Image(systemName: "figure.walk")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(12)
            .background(Theme.void.opacity(0.94), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.alert.opacity(0.7), lineWidth: 1.5))
            .shadow(color: Theme.alert.opacity(0.35), radius: 12)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(isHub)
        .opacity(isHub ? 1 : 0.9)
        .scaleEffect(isHub ? 1 : 0.92, anchor: .top)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("incident.banner")
        .accessibilityLabel("\(incident.kind.title): \(incident.message)")
        .accessibilityAddTraits(isHub ? .isButton : [])
    }
}
