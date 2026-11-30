import SwiftUI

/// Konfiguration der AdMob-Anzeigenblöcke. Bis zur Freigabe die offiziellen Google-Test-IDs
/// verwenden – echte IDs NIE im Simulator/Debug anklicken (Kontosperre-Risiko).
enum AdMobConfig {
    /// Offizielle Google-Test-IDs (iOS).
    static let testRewardedUnitID = "ca-app-pub-3940256099942544/1712485313"
    static let testInterstitialUnitID = "ca-app-pub-3940256099942544/4411468910"

    /// Echte IDs aus der AdMob-Konsole hier eintragen (siehe docs/Ads.md).
    static let rewardedUnitID = testRewardedUnitID
    static let interstitialUnitID = testInterstitialUnitID
}

#if canImport(GoogleMobileAds)
import GoogleMobileAds
import UserMessagingPlatform

/// Produktive Werbung über Google AdMob (Google Mobile Ads SDK ≥ 12).
/// Wird automatisch kompiliert, sobald das Paket `GoogleMobileAds` eingebunden ist
/// (Swift Package: https://github.com/googleads/swift-package-manager-google-mobile-ads).
/// Vorher bleibt `MockAdService` aktiv. Einbindung und Pflicht-Einträge: docs/Ads.md.
@MainActor
final class AdMobAdService: NSObject, AdService, FullScreenContentDelegate {
    private var rewarded: RewardedAd?
    private var interstitial: InterstitialAd?
    private var rewardContinuation: CheckedContinuation<Bool, Never>?
    private var interstitialContinuation: CheckedContinuation<Void, Never>?
    private var earnedReward = false
    private var isStarted = false

    var isRewardedReady: Bool { rewarded != nil }

    /// Einwilligung (DSGVO/UMP) einholen und SDK starten. Einmal beim App-Start aufrufen.
    func start() async {
        guard !isStarted else { return }
        isStarted = true
        do {
            try await ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters())
            if let root = Self.rootViewController {
                try await ConsentForm.loadAndPresentIfRequired(from: root)
            }
        } catch {
            // Ohne Einwilligungsinfo trotzdem fortfahren – canRequestAds entscheidet unten.
        }
        guard ConsentInformation.shared.canRequestAds else { return }
        await MobileAds.shared.start()
        preload()
    }

    func preload() {
        guard ConsentInformation.shared.canRequestAds else { return }
        if rewarded == nil {
            RewardedAd.load(with: AdMobConfig.rewardedUnitID, request: Request()) { [weak self] ad, _ in
                Task { @MainActor in
                    self?.rewarded = ad
                    ad?.fullScreenContentDelegate = self
                }
            }
        }
        if interstitial == nil {
            InterstitialAd.load(with: AdMobConfig.interstitialUnitID, request: Request()) { [weak self] ad, _ in
                Task { @MainActor in
                    self?.interstitial = ad
                    ad?.fullScreenContentDelegate = self
                }
            }
        }
    }

    func showRewarded(_ placement: RewardedPlacement) async -> Bool {
        guard let ad = rewarded, let root = Self.rootViewController else { return false }
        rewarded = nil
        earnedReward = false
        return await withCheckedContinuation { continuation in
            rewardContinuation = continuation
            ad.present(from: root) { [weak self] in
                self?.earnedReward = true
            }
        }
    }

    func showInterstitial() async {
        guard let ad = interstitial, let root = Self.rootViewController else { return }
        interstitial = nil
        await withCheckedContinuation { continuation in
            interstitialContinuation = continuation
            ad.present(from: root)
        }
    }

    // MARK: FullScreenContentDelegate

    nonisolated func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        Task { @MainActor in self.finishPresentation() }
    }

    nonisolated func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        Task { @MainActor in self.finishPresentation() }
    }

    private func finishPresentation() {
        if let continuation = rewardContinuation {
            rewardContinuation = nil
            continuation.resume(returning: earnedReward)
        }
        if let continuation = interstitialContinuation {
            interstitialContinuation = nil
            continuation.resume()
        }
        preload()
    }

    private static var rootViewController: UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
#endif
