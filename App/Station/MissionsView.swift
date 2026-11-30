import AstraCore
import SwiftUI

/// Tägliche Missionen (2 Grund-Slots, das Observatorium schaltet weitere frei).
struct MissionsView: View {
    @Environment(GameCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.hubActions) private var hubActions

    var body: some View {
        let station = coordinator.station
        VStack(spacing: 14) {
            StationSheetHeader(title: "Missionen") { dismiss() }
            ScrollView {
                VStack(spacing: 12) {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Label("Neue Missionen in \(StationFormat.duration(secondsUntilMidnight(context.date)))",
                              systemImage: "clock.arrow.circlepath")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(station.activeMissions) { mission in
                        MissionRow(mission: mission, reward: station.reward(for: mission)) {
                            if let price = station.claimMission(mission.id) {
                                Haptics.purchase()
                                _ = price
                            }
                        }
                    }
                    let locked = min(station.missions.count, 5) - station.missionSlots
                    if locked > 0 {
                        Button {
                            hubActions.openModule(.observatory)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "lock.fill")
                                    .foregroundStyle(Theme.textSecondary)
                                Text(station.isBuilt(.observatory)
                                     ? "Observatorium ausbauen: +\(locked) \(locked == 1 ? "Mission" : "Missionen")"
                                     : "Observatorium bauen: bis zu \(locked) weitere Missionen und +20 % Belohnung")
                                    .font(.system(size: 14, weight: .medium, design: .rounded))
                                    .foregroundStyle(Theme.textSecondary)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .padding(14)
                            .panel()
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .background(StationBackground().ignoresSafeArea())
    }

    private func secondsUntilMidnight(_ date: Date) -> TimeInterval {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let next = calendar.date(byAdding: .day, value: 1, to: start) ?? date
        return next.timeIntervalSince(date)
    }
}

private struct MissionRow: View {
    let mission: StationMission
    let reward: Price
    let onClaim: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: mission.kind.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(mission.isClaimed ? Theme.textSecondary : Theme.accent)
                .frame(width: 44, height: 44)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text(mission.title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(mission.isClaimed ? Theme.textSecondary : Theme.textPrimary)
                    .strikethrough(mission.isClaimed)
                ProgressView(value: Double(mission.progress), total: Double(mission.target))
                    .tint(mission.isComplete ? Theme.credit : Theme.accent)
                HStack {
                    Text("\(mission.progress)/\(mission.target)")
                        .font(.hud(12))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    PriceLabel(price: reward, size: 12)
                }
            }
            if mission.isComplete && !mission.isClaimed {
                Button("Abholen", action: onClaim)
                    .buttonStyle(HoloButtonStyle(tint: Theme.credit))
            } else if mission.isClaimed {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.credit)
            }
        }
        .padding(14)
        .panel()
    }
}

/// Spacewalk-Startbildschirm (Wartungsluke): Kennzahlen, Start, Zusatz-Ausflug per Werbung.
struct SpacewalkLaunchView: View {
    @Environment(GameCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.hubActions) private var hubActions
    @State private var isShowingAd = false

    var body: some View {
        let station = coordinator.station
        VStack(spacing: 16) {
            StationSheetHeader(title: "Wartungsluke") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let breach = station.incidents.first(where: { $0.kind == .hullBreach }) {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Notfall: \(breach.site.title)", systemImage: "burst.fill")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.alert)
                            Text("Ein Asteroid hat die Hülle durchschlagen. Der Notfall-Einsatz zählt nicht zum Tageslimit.")
                                .font(.system(size: 14, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                            Button {
                                hubActions.startIncidentSpacewalk(breach.id)
                            } label: {
                                Label("Notfall-Spacewalk starten", systemImage: "exclamationmark.triangle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(HoloButtonStyle(tint: Theme.alert))
                        }
                        .padding(14)
                        .panel()
                    }
                    Text("Raus an die Außenhülle: Repariere Schäden und baue Erz auf nahen Asteroiden ab. Die Halteleine begrenzt deine Reichweite, der Sauerstoff die Zeit.")
                        .font(.system(size: 15, design: .rounded))
                        .foregroundStyle(Theme.textSecondary)
                    SpacewalkStats()
                        .padding(14)
                        .panel()
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Halten an Schadstellen repariert die Hülle", systemImage: "bolt.trianglebadge.exclamationmark.fill")
                        Label("Halten an Asteroiden baut Erz ab (Schrott)", systemImage: "circle.hexagongrid.fill")
                        Label("Gleiten: vorwärts schweben · seitlich: drehen", systemImage: "hand.draw.fill")
                        Label("Auf/Ab-Knöpfe: Höhe · Höhe passt sich zum Ziel an", systemImage: "arrow.up.arrow.down")
                    }
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .labelStyle(TintedIconLabelStyle(tint: Theme.accent))
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panel()

                    if station.spacewalksRemaining > 0 {
                        Button {
                            hubActions.startSpacewalk()
                        } label: {
                            Label("Spacewalk starten", systemImage: "figure.walk.motion")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(HoloButtonStyle())
                    } else {
                        Text("Heute keine Ausflüge mehr – der Hangar-Ausbau bringt zusätzliche Spacewalks.")
                            .font(.system(size: 14, design: .rounded))
                            .foregroundStyle(Theme.textSecondary)
                        if station.canGrantExtraSpacewalk {
                            Button {
                                Task {
                                    isShowingAd = true
                                    if await coordinator.ads.showRewarded(.moduleSpeedup), station.grantExtraSpacewalk() {
                                        Haptics.purchase()
                                    }
                                    isShowingAd = false
                                }
                            } label: {
                                Label("Sauerstoff nachfüllen (+1 Ausflug)", systemImage: "play.rectangle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(HoloButtonStyle(tint: Theme.credit))
                            .disabled(isShowingAd)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .background(StationBackground().ignoresSafeArea())
    }
}
