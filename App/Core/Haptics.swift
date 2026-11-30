import UIKit

@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let notification = UINotificationFeedbackGenerator()

    static func prepare() {
        light.prepare()
        heavy.prepare()
        notification.prepare()
    }

    static func pickup() { light.impactOccurred(intensity: 0.6) }
    static func powerUp() { notification.notificationOccurred(.success) }
    static func impact() { heavy.impactOccurred() }
    static func crash() { notification.notificationOccurred(.error) }
    static func purchase() { notification.notificationOccurred(.success) }
    static func denied() { notification.notificationOccurred(.warning) }
}
