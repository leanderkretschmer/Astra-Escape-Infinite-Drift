import UIKit

/// Haptisches Feedback – jede Funktion spielt zusätzlich den passenden Soundeffekt,
/// damit alle Aufrufstellen automatisch auch klingen.
@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()

    static func prepare() {
        light.prepare()
        medium.prepare()
        heavy.prepare()
        selection.prepare()
        notification.prepare()
        AudioManager.shared.prepare()
    }

    /// Credit eingesammelt.
    static func pickup() {
        light.impactOccurred(intensity: 0.6)
        AudioManager.shared.play(.creditPickup)
    }

    /// Schrott eingesammelt.
    static func scrapPickup() {
        light.impactOccurred(intensity: 0.8)
        AudioManager.shared.play(.scrapPickup)
    }

    static func powerUp() {
        notification.notificationOccurred(.success)
        AudioManager.shared.play(.powerUp)
    }

    /// Allgemeiner harter Treffer (z. B. Hindernis im Boost zertrümmert).
    static func impact() {
        heavy.impactOccurred()
        AudioManager.shared.play(.smash)
    }

    /// Schild hat einen Treffer abgefangen.
    static func shieldHit() {
        heavy.impactOccurred()
        AudioManager.shared.play(.shieldHit)
    }

    static func emp() {
        heavy.impactOccurred(intensity: 0.7)
        AudioManager.shared.play(.emp)
    }

    static func boost() {
        medium.impactOccurred()
        AudioManager.shared.play(.boost)
    }

    static func crash() {
        notification.notificationOccurred(.error)
        AudioManager.shared.play(.crash)
    }

    static func purchase() {
        notification.notificationOccurred(.success)
        AudioManager.shared.play(.purchase)
    }

    static func denied() {
        notification.notificationOccurred(.warning)
        AudioManager.shared.play(.denied)
    }

    /// Button-/Auswahl-Tap in Menüs.
    static func tap() {
        selection.selectionChanged()
        AudioManager.shared.play(.uiTap)
    }

    /// Countdown 3-2-1.
    static func countdownTick() {
        light.impactOccurred(intensity: 0.5)
        AudioManager.shared.play(.countdownTick)
    }

    /// Countdown beendet – „Los!“.
    static func countdownGo() {
        medium.impactOccurred()
        AudioManager.shared.play(.countdownGo)
    }

    /// Abstoßen aus der Luftschleuse / Start des Runs.
    static func launch() {
        heavy.impactOccurred(intensity: 0.8)
        AudioManager.shared.play(.launch)
    }
}
