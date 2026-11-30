import UIKit

/// Zur Laufzeit gezeichnete Bilder für den Hub: Türschilder und schwebende Konsolen-Marker.
@MainActor
enum HubGraphics {
    private static var cache: [String: UIImage] = [:]

    /// Leuchtschild über einer Modultür (Seitenverhältnis 1,5 : 0,32).
    static func sign(title: String, subtitle: String, tint: UIColor) -> UIImage {
        let key = "sign|\(title)|\(subtitle)|\(tint.description)"
        if let cached = cache[key] { return cached }
        let size = CGSize(width: 600, height: 128)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor(red: 0.03, green: 0.05, blue: 0.09, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            tint.withAlphaComponent(0.8).setStroke()
            cg.setLineWidth(5)
            cg.stroke(CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6))
            let titleAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 46, weight: .heavy),
                .foregroundColor: UIColor.white,
                .kern: 2,
            ]
            let subtitleAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 30, weight: .semibold),
                .foregroundColor: tint,
            ]
            let titleText = title.uppercased() as NSString
            let titleSize = titleText.size(withAttributes: titleAttributes)
            let scale = min(1, (size.width - 40) / titleSize.width)
            cg.saveGState()
            cg.translateBy(x: size.width / 2, y: 14)
            cg.scaleBy(x: scale, y: scale)
            titleText.draw(at: CGPoint(x: -titleSize.width / 2, y: 0), withAttributes: titleAttributes)
            cg.restoreGState()
            let sub = subtitle.uppercased() as NSString
            let subSize = sub.size(withAttributes: subtitleAttributes)
            sub.draw(at: CGPoint(x: (size.width - subSize.width) / 2, y: 76), withAttributes: subtitleAttributes)
        }
        cache[key] = image
        return image
    }

    /// Runder Marker mit SF-Symbol; `badge` zeigt einen Punkt (etwas einzusammeln / frei).
    static func marker(symbol: String, tint: UIColor, badge: Bool) -> UIImage {
        let key = "marker|\(symbol)|\(tint.description)|\(badge)"
        if let cached = cache[key] { return cached }
        let size = CGSize(width: 160, height: 160)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let rect = CGRect(x: 22, y: 22, width: 116, height: 116)
            // Weicher Schein
            let colors = [tint.withAlphaComponent(0.45).cgColor, tint.withAlphaComponent(0).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            cg.drawRadialGradient(gradient, startCenter: CGPoint(x: 80, y: 80), startRadius: 40,
                                  endCenter: CGPoint(x: 80, y: 80), endRadius: 80, options: [])
            UIColor(red: 0.04, green: 0.07, blue: 0.13, alpha: 0.92).setFill()
            cg.fillEllipse(in: rect)
            tint.setStroke()
            cg.setLineWidth(7)
            cg.strokeEllipse(in: rect.insetBy(dx: 4, dy: 4))
            let config = UIImage.SymbolConfiguration(pointSize: 52, weight: .bold)
            if let icon = UIImage(systemName: symbol, withConfiguration: config)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                let iconSize = icon.size
                icon.draw(in: CGRect(x: 80 - iconSize.width / 2, y: 80 - iconSize.height / 2,
                                     width: iconSize.width, height: iconSize.height))
            }
            if badge {
                UIColor(red: 1, green: 0.78, blue: 0.28, alpha: 1).setFill()
                cg.fillEllipse(in: CGRect(x: 112, y: 14, width: 38, height: 38))
                UIColor(red: 0.04, green: 0.07, blue: 0.13, alpha: 1).setStroke()
                cg.setLineWidth(5)
                cg.strokeEllipse(in: CGRect(x: 112, y: 14, width: 38, height: 38))
            }
        }
        cache[key] = image
        return image
    }
}
