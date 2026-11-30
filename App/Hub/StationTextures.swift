import UIKit
import AstraCore

/// Texturen für das Stationsinnere. Boden, Wände, Metall, Kiste und Luke sind KI-generierte,
/// kachelbare JPEGs aus `App/Hub/Textures` (aufbereitet mit Tools/process_textures.py);
/// fehlt eine Datei, wird die alte prozedurale Variante gezeichnet. Alle Bilder werden
/// einmalig geladen bzw. erzeugt und gecached.
@MainActor
enum StationTextures {
    // MARK: - Öffentliche Texturen (Namen/Typen stabil, StationBuilder hängt daran)

    /// Dunkle Bodenplatten mit Lochblech-Feldern und orangen Fugenlinien (1 Kachel = 2 m).
    static let floor: UIImage = BundledTexture.image("station_floor") ?? proceduralFloor
    /// Helle, weiß-graue Wandpaneele mit orangen Akzenten (1 Kachel = 2 m).
    static let wall: UIImage = BundledTexture.image("station_wall") ?? proceduralWall
    /// Dunkles, gebürstetes Metall für Rahmen, Rippen und Gehäuse.
    static let darkMetal: UIImage = BundledTexture.image("station_darkmetal") ?? proceduralDarkMetal
    /// Gelbe Frachtkiste mit verstärkten Kanten und Beschriftung (eine Seite pro Bild).
    static let crate: UIImage = BundledTexture.image("station_crate") ?? proceduralCrate
    /// Wartungsluke mit Rohrleitungen, Griffen und Warnmarkierungen.
    static let hatch: UIImage = BundledTexture.image("station_hatch") ?? proceduralHatch

    // MARK: - Normal-Maps (neu, optional – nil, wenn die Datei fehlt)
    // Aus der Albedo-Helligkeit abgeleitet; gleiche Kachelung wie die Albedo verwenden
    // (z. B. `material.normal.contents = StationTextures.floorNormal`).

    static let floorNormal: UIImage? = BundledTexture.image("station_floor_normal")
    static let wallNormal: UIImage? = BundledTexture.image("station_wall_normal")
    static let darkMetalNormal: UIImage? = BundledTexture.image("station_darkmetal_normal")
    static let crateNormal: UIImage? = BundledTexture.image("station_crate_normal")
    static let hatchNormal: UIImage? = BundledTexture.image("station_hatch_normal")

    // MARK: - Prozedurale Fallbacks

    private static func render(_ size: CGFloat, _ draw: (CGContext, CGFloat) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { ctx in
            draw(ctx.cgContext, size)
        }
    }

    /// Dunkle, blaugrüne Bodenplatten mit Fugen, Schrauben und Lochgitter-Feldern (1 Kachel = 2 m).
    private static var proceduralFloor: UIImage { render(512) { cg, s in
        var rng = SplitMix64(seed: 11)
        UIColor(red: 0.09, green: 0.14, blue: 0.17, alpha: 1).setFill()
        cg.fill(CGRect(x: 0, y: 0, width: s, height: s))
        let plate = s / 2
        for py in 0..<2 {
            for px in 0..<2 {
                let r = CGRect(x: CGFloat(px) * plate, y: CGFloat(py) * plate, width: plate, height: plate).insetBy(dx: 3, dy: 3)
                let shade = CGFloat.random(in: 0.92...1.08, using: &rng)
                UIColor(red: 0.12 * shade, green: 0.19 * shade, blue: 0.23 * shade, alpha: 1).setFill()
                cg.fill(r)
                UIColor(white: 1, alpha: 0.06).setStroke()
                cg.setLineWidth(2)
                cg.stroke(r.insetBy(dx: 6, dy: 6))
                if (px + py) % 2 == 0 {
                    // Lochgitter
                    UIColor(red: 0.03, green: 0.05, blue: 0.06, alpha: 1).setFill()
                    let inner = r.insetBy(dx: 30, dy: 30)
                    var y = inner.minY
                    while y < inner.maxY {
                        var x = inner.minX
                        while x < inner.maxX {
                            cg.fillEllipse(in: CGRect(x: x, y: y, width: 9, height: 9))
                            x += 16
                        }
                        y += 16
                    }
                } else {
                    // Rillenprofil
                    UIColor(white: 0, alpha: 0.25).setFill()
                    var x = r.minX + 24
                    while x < r.maxX - 24 {
                        cg.fill(CGRect(x: x, y: r.minY + 24, width: 3, height: r.height - 48))
                        x += 14
                    }
                }
                UIColor(white: 0.55, alpha: 0.5).setFill()
                for corner in [CGPoint(x: r.minX + 12, y: r.minY + 12), CGPoint(x: r.maxX - 18, y: r.minY + 12),
                               CGPoint(x: r.minX + 12, y: r.maxY - 18), CGPoint(x: r.maxX - 18, y: r.maxY - 18)] {
                    cg.fillEllipse(in: CGRect(origin: corner, size: CGSize(width: 6, height: 6)))
                }
            }
        }
        // Gebrauchsspuren
        for _ in 0..<160 {
            UIColor(white: CGFloat.random(in: 0...1, using: &rng), alpha: 0.04).setFill()
            cg.fill(CGRect(x: .random(in: 0..<s, using: &rng), y: .random(in: 0..<s, using: &rng),
                           width: .random(in: 2...30, using: &rng), height: .random(in: 1...3, using: &rng)))
        }
    } }

    /// Helle Wandpaneele mit Fugen, Einlassungen und kleinen Beschriftungsfeldern (1 Kachel = 2 m).
    private static var proceduralWall: UIImage { render(512) { cg, s in
        var rng = SplitMix64(seed: 23)
        UIColor(red: 0.70, green: 0.72, blue: 0.72, alpha: 1).setFill()
        cg.fill(CGRect(x: 0, y: 0, width: s, height: s))
        let rows: [CGFloat] = [0, 0.35, 0.75, 1]
        for i in 0..<(rows.count - 1) {
            let y0 = rows[i] * s, y1 = rows[i + 1] * s
            var x: CGFloat = 0
            while x < s {
                let w = min(s - x, CGFloat([128, 192, 256].randomElement(using: &rng)!))
                let r = CGRect(x: x, y: y0, width: w, height: y1 - y0).insetBy(dx: 2, dy: 2)
                let shade = CGFloat.random(in: 0.94...1.04, using: &rng)
                UIColor(red: 0.80 * shade, green: 0.82 * shade, blue: 0.82 * shade, alpha: 1).setFill()
                cg.fill(r)
                if Bool.random(using: &rng) {
                    UIColor(white: 0, alpha: 0.08).setFill()
                    cg.fill(r.insetBy(dx: 18, dy: 18))
                }
                if rng.next() % 5 == 0 {
                    UIColor(red: 0.95, green: 0.55, blue: 0.15, alpha: 0.9).setFill()
                    cg.fill(CGRect(x: r.minX + 14, y: r.minY + 14, width: 26, height: 8))
                }
                if rng.next() % 4 == 0 {
                    UIColor(white: 0.25, alpha: 0.6).setFill()
                    for k in 0..<3 {
                        cg.fill(CGRect(x: r.maxX - 50, y: r.maxY - 30 + CGFloat(k) * 6, width: 34, height: 2))
                    }
                }
                x += w
            }
        }
        UIColor(white: 0.25, alpha: 0.9).setFill()
        for y in rows.dropFirst().dropLast() {
            cg.fill(CGRect(x: 0, y: y * s - 2, width: s, height: 4))
        }
    } }

    /// Dunkle Metalloberfläche für Rahmen, Rippen und Gehäuse.
    private static var proceduralDarkMetal: UIImage { render(256) { cg, s in
        var rng = SplitMix64(seed: 5)
        UIColor(red: 0.20, green: 0.23, blue: 0.26, alpha: 1).setFill()
        cg.fill(CGRect(x: 0, y: 0, width: s, height: s))
        for _ in 0..<500 {
            UIColor(white: CGFloat.random(in: 0...1, using: &rng), alpha: 0.05).setFill()
            cg.fill(CGRect(x: .random(in: 0..<s, using: &rng), y: .random(in: 0..<s, using: &rng),
                           width: .random(in: 4...40, using: &rng), height: 1))
        }
        UIColor(white: 0, alpha: 0.35).setStroke()
        cg.setLineWidth(3)
        cg.stroke(CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: 2, dy: 2))
    } }

    /// Gelbe Transportkiste mit dunklen Kanten und Etikett.
    private static var proceduralCrate: UIImage { render(256) { cg, s in
        UIColor(red: 0.93, green: 0.72, blue: 0.12, alpha: 1).setFill()
        cg.fill(CGRect(x: 0, y: 0, width: s, height: s))
        UIColor(red: 0.18, green: 0.2, blue: 0.22, alpha: 1).setFill()
        cg.fill(CGRect(x: 0, y: 0, width: s, height: 26))
        cg.fill(CGRect(x: 0, y: s - 26, width: s, height: 26))
        cg.fill(CGRect(x: 0, y: 0, width: 18, height: s))
        cg.fill(CGRect(x: s - 18, y: 0, width: 18, height: s))
        UIColor(white: 0, alpha: 0.15).setFill()
        for y in stride(from: CGFloat(50), to: s - 40, by: 22) {
            cg.fill(CGRect(x: 30, y: y, width: s - 60, height: 4))
        }
        UIColor(white: 0.95, alpha: 1).setFill()
        cg.fill(CGRect(x: s * 0.55, y: s * 0.38, width: s * 0.3, height: s * 0.2))
        UIColor(white: 0.2, alpha: 1).setFill()
        for k in 0..<3 {
            cg.fill(CGRect(x: s * 0.58, y: s * 0.42 + CGFloat(k) * 9, width: s * 0.22, height: 3))
        }
    } }

    /// Gelb-schwarze Warnstreifen.
    static let hazard: UIImage = render(128) { cg, s in
        UIColor(red: 0.95, green: 0.72, blue: 0.1, alpha: 1).setFill()
        cg.fill(CGRect(x: 0, y: 0, width: s, height: s))
        UIColor(white: 0.08, alpha: 1).setFill()
        for i in stride(from: -s, to: s * 2, by: 32) {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: i, y: 0))
            path.addLine(to: CGPoint(x: i + 16, y: 0))
            path.addLine(to: CGPoint(x: i + 16 + s, y: s))
            path.addLine(to: CGPoint(x: i + s, y: s))
            cg.addPath(path)
            cg.fillPath()
        }
    }

    /// Beige Wartungsluke mit Leitungsmuster (wie die Bodenluke im Referenzbild).
    private static var proceduralHatch: UIImage { render(256) { cg, s in
        var rng = SplitMix64(seed: 77)
        UIColor(red: 0.86, green: 0.80, blue: 0.68, alpha: 1).setFill()
        cg.fill(CGRect(x: 0, y: 0, width: s, height: s))
        UIColor(red: 0.55, green: 0.42, blue: 0.25, alpha: 0.8).setStroke()
        cg.setLineWidth(4)
        for _ in 0..<14 {
            var p = CGPoint(x: .random(in: 20...(s - 20), using: &rng), y: .random(in: 20...(s - 20), using: &rng))
            cg.move(to: p)
            for _ in 0..<4 {
                if Bool.random(using: &rng) { p.x = .random(in: 20...(s - 20), using: &rng) } else { p.y = .random(in: 20...(s - 20), using: &rng) }
                cg.addLine(to: p)
            }
            cg.strokePath()
        }
        UIColor(white: 0.3, alpha: 0.7).setStroke()
        cg.setLineWidth(6)
        cg.stroke(CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: 10, dy: 10))
    } }

    private static var screenCache: [String: UIImage] = [:]

    /// Bildschirm-UI: Balken, Kurven, Raster – je nach Variante und Farbe.
    static func screen(variant: Int, tint: UIColor) -> UIImage {
        let key = "\(variant)-\(tint.description)"
        if let cached = screenCache[key] { return cached }
        let image = render(256) { cg, s in
            var rng = SplitMix64(seed: UInt64(variant) &* 97 &+ 3)
            UIColor(red: 0.02, green: 0.05, blue: 0.08, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 0, width: s, height: s))
            tint.withAlphaComponent(0.12).setStroke()
            cg.setLineWidth(1)
            for x in stride(from: CGFloat(0), to: s, by: 16) {
                cg.move(to: CGPoint(x: x, y: 0)); cg.addLine(to: CGPoint(x: x, y: s))
            }
            cg.strokePath()
            tint.withAlphaComponent(0.9).setFill()
            tint.setStroke()
            switch variant % 4 {
            case 0:
                for i in 0..<10 {
                    let w = CGFloat.random(in: 30...200, using: &rng)
                    cg.fill(CGRect(x: 16, y: 20 + CGFloat(i) * 22, width: w, height: 10))
                }
            case 1:
                cg.setLineWidth(3)
                var y = s / 2
                cg.move(to: CGPoint(x: 0, y: y))
                for x in stride(from: CGFloat(0), through: s, by: 8) {
                    y = min(max(y + .random(in: -24...24, using: &rng), 30), s - 30)
                    cg.addLine(to: CGPoint(x: x, y: y))
                }
                cg.strokePath()
            case 2:
                cg.setLineWidth(4)
                let c = CGPoint(x: s / 2, y: s / 2)
                for r in stride(from: CGFloat(30), to: s / 2 - 8, by: 26) {
                    let start = CGFloat.random(in: 0...6, using: &rng)
                    cg.addArc(center: c, radius: r, startAngle: start, endAngle: start + .random(in: 2...5, using: &rng), clockwise: false)
                    cg.strokePath()
                }
            default:
                for row in 0..<6 {
                    for col in 0..<4 {
                        if Bool.random(using: &rng) {
                            cg.fill(CGRect(x: 14 + CGFloat(col) * 60, y: 14 + CGFloat(row) * 40, width: 50, height: 28))
                        } else {
                            cg.stroke(CGRect(x: 14 + CGFloat(col) * 60, y: 14 + CGFloat(row) * 40, width: 50, height: 28))
                        }
                    }
                }
            }
        }
        screenCache[key] = image
        return image
    }

    /// Weiche Umgebungsbeleuchtung für PBR-Reflexionen (heller Deckenbereich, dunkler Boden).
    static let environment: UIImage = {
        let size = CGSize(width: 256, height: 128)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [
                UIColor(red: 0.75, green: 0.82, blue: 0.9, alpha: 1).cgColor,
                UIColor(red: 0.35, green: 0.40, blue: 0.45, alpha: 1).cgColor,
                UIColor(red: 0.06, green: 0.09, blue: 0.1, alpha: 1).cgColor,
            ] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.5, 1])!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
    }()
}
