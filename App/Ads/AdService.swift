import SwiftUI

/// Stellen im Spiel, an denen eine Belohnungs-Werbung (Rewarded Ad) angeboten wird.
/// Der rawValue dient als Analytics-/AdMob-Placement-Name.
enum RewardedPlacement: String, CaseIterable, Sendable {
    /// Nach einem Crash weiterfliegen (einmal pro Run).
    case revive
    /// Credits eines Runs verdoppeln (Game-Over-Screen).
    case doubleRunCredits
    /// Upgrade-Stufe per Werbung freischalten, wenn das Geld knapp ist.
    case adUpgrade
    /// Kleiner Credit-Zuschuss, wenn die Brieftasche fast leer ist.
    case coinTopUp
    /// Spacewalk-Ausbeute verdoppeln.
    case spacewalkBonus
    /// Tägliche Belohnung verdoppeln.
    case dailyBonus
    /// Wartezeit eines Stationsmoduls (Bau/Produktion) verkürzen.
    case moduleSpeedup
}

/// Netzwerk-unabhängige Werbe-Schnittstelle. Produktiv: Google AdMob (siehe `AdMobAdService`-Notiz
/// in `docs/Ads.md`), in Entwicklung/Tests: `MockAdService`.
@MainActor
protocol AdService: AnyObject {
    /// Ist eine Belohnungs-Werbung geladen und sofort abspielbar?
    var isRewardedReady: Bool { get }
    func preload()
    /// Spielt eine Belohnungs-Werbung ab. `true` nur, wenn der Nutzer sie bis zum Ende gesehen hat
    /// und die Belohnung erhalten soll.
    func showRewarded(_ placement: RewardedPlacement) async -> Bool
    /// Vollbild-Werbung zwischen Runs (frequenzbegrenzt durch `AdsManager`).
    func showInterstitial() async
}

/// Zentrale für Werbung: Frequenz-Limits, Werbefreiheit (späterer IAP), Mock-Overlay-Zustand.
/// Zugriff über `GameCoordinator.ads`.
@MainActor
@Observable
final class AdsManager {
    /// Wird für die Mock-Werbung als Vollbild-Overlay angezeigt (nur Entwicklung).
    var mockAdInProgress: RewardedPlacement?
    var mockInterstitialInProgress = false
    /// Später per In-App-Kauf „Werbefrei“ setzbar: Interstitials aus, Belohnungen bleiben freiwillig.
    var hasRemovedAds = UserDefaults.standard.bool(forKey: "astra.ads.removed") {
        didSet { UserDefaults.standard.set(hasRemovedAds, forKey: "astra.ads.removed") }
    }

    @ObservationIgnored private(set) var service: AdService!
    @ObservationIgnored private var runsSinceInterstitial = 0
    @ObservationIgnored private var lastInterstitial = Date.distantPast

    /// Interstitial frühestens nach so vielen Runs und so vielen Sekunden.
    static let interstitialRunInterval = 3
    static let interstitialMinSeconds: TimeInterval = 150

    init() {
        #if canImport(GoogleMobileAds) && !DEBUG
        let admob = AdMobAdService()
        service = admob
        Task { await admob.start() }
        #else
        // Ohne SDK bzw. im Debug-Build: simulierte Werbung (kein Risiko für das AdMob-Konto)
        service = MockAdService(manager: self)
        service.preload()
        #endif
    }

    var isRewardedReady: Bool { service.isRewardedReady }

    func showRewarded(_ placement: RewardedPlacement) async -> Bool {
        let rewarded = await service.showRewarded(placement)
        service.preload()
        return rewarded
    }

    /// Nach jedem Run aufrufen; zeigt nur gelegentlich eine Vollbild-Werbung.
    func runFinished() async {
        runsSinceInterstitial += 1
        guard !hasRemovedAds,
              runsSinceInterstitial >= Self.interstitialRunInterval,
              Date().timeIntervalSince(lastInterstitial) >= Self.interstitialMinSeconds else { return }
        runsSinceInterstitial = 0
        lastInterstitial = Date()
        await service.showInterstitial()
    }
}

/// Simulierte Werbung für Entwicklung und Simulator: zeigt ein Overlay mit Countdown
/// (siehe `MockAdOverlay`) und belohnt nach Ablauf.
@MainActor
final class MockAdService: AdService {
    private weak var manager: AdsManager?
    private var continuation: CheckedContinuation<Bool, Never>?
    private(set) var isRewardedReady = false

    init(manager: AdsManager) {
        self.manager = manager
    }

    func preload() {
        isRewardedReady = true
    }

    func showRewarded(_ placement: RewardedPlacement) async -> Bool {
        guard isRewardedReady, let manager else { return false }
        isRewardedReady = false
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            manager.mockAdInProgress = placement
        }
    }

    func showInterstitial() async {
        guard let manager else { return }
        manager.mockInterstitialInProgress = true
        try? await Task.sleep(for: .seconds(2))
        manager.mockInterstitialInProgress = false
    }

    /// Vom Overlay aufgerufen.
    func finish(rewarded: Bool) {
        manager?.mockAdInProgress = nil
        continuation?.resume(returning: rewarded)
        continuation = nil
    }
}

/// Vollbild-Overlay der Mock-Werbung (wird in `RootView` eingeblendet).
struct MockAdOverlay: View {
    let ads: AdsManager
    @State private var remaining = 5

    var body: some View {
        ZStack {
            if let placement = ads.mockAdInProgress {
                Color.black.opacity(0.92).ignoresSafeArea()
                VStack(spacing: 18) {
                    Text("Test-Werbung")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Platzierung: \(placement.rawValue)")
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.7))
                    Text(remaining > 0 ? "Belohnung in \(remaining) s" : "Belohnung erhalten")
                        .font(.hud(20))
                        .foregroundStyle(Theme.credit)
                    HStack(spacing: 12) {
                        Button("Abbrechen") { finish(false) }
                            .buttonStyle(HoloButtonStyle(tint: Theme.panelRaised, foreground: Theme.textPrimary))
                        Button("Belohnung holen") { finish(true) }
                            .buttonStyle(HoloButtonStyle())
                            .disabled(remaining > 0)
                            .opacity(remaining > 0 ? 0.4 : 1)
                    }
                }
                .task(id: placement) {
                    remaining = 5
                    while remaining > 0 {
                        try? await Task.sleep(for: .seconds(1))
                        remaining -= 1
                    }
                }
            } else if ads.mockInterstitialInProgress {
                Color.black.opacity(0.92).ignoresSafeArea()
                Text("Test-Interstitial")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: ads.mockAdInProgress)
        .animation(.easeInOut(duration: 0.2), value: ads.mockInterstitialInProgress)
    }

    private func finish(_ rewarded: Bool) {
        (ads.service as? MockAdService)?.finish(rewarded: rewarded)
    }
}
