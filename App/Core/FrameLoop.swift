import QuartzCore
import UIKit

/// CADisplayLink-Wrapper auf dem Main-Thread.
/// Fordert auf ProMotion-Geräten bis zu 120 Hz an; die Spiellogik ist
/// framerate-unabhängig, daher funktionieren 60 Hz genauso.
@MainActor
final class FrameLoop: NSObject {
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private let onFrame: (Float) -> Void

    init(onFrame: @escaping (Float) -> Void) {
        self.onFrame = onFrame
    }

    var isRunning: Bool { link != nil }

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTimestamp = nil
    }

    func stop() {
        link?.invalidate()
        link = nil
        lastTimestamp = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        defer { lastTimestamp = link.timestamp }
        guard let last = lastTimestamp else { return }
        onFrame(Float(link.timestamp - last))
    }
}
