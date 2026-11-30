import Foundation
import simd

/// Gemeinsame Regeln der Schleusen-Sequenz.
@MainActor
enum AirlockSequence {
    private static let seenKey = "astra.airlock.seen"

    /// Nach dem ersten vollständigen Durchlauf darf man per Tippen überspringen.
    static var isSkippable: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-AstraAirlockSkippable") { return true }
        #endif
        return UserDefaults.standard.bool(forKey: seenKey)
    }

    static func markSeen() {
        UserDefaults.standard.set(true, forKey: seenKey)
    }

    // Kamerapositionen in der Kammer (Weltkoordinaten)
    /// Ecke an der Außentür, Blick zurück zur Innentür (Figur kommt herein, Innentür schließt).
    static let cameraBack = SIMD3<Float>(-6.05, 2.2, 10.12)
    static let lookBack = SIMD3<Float>(-4.5, 1.0, 11.0)
    /// Ecke an der Innentür, Blick zur Außentür (Druckausgleich, Tür öffnet, Figur wird hinausgesogen).
    static let cameraFront = SIMD3<Float>(-4.35, 2.2, 11.75)
    static let lookFront = SIMD3<Float>(-6.4, 1.1, 10.9)
}

/// Zustand einer laufenden Kamerafahrt im Hub.
struct AirlockCinematic {
    enum Kind {
        /// Korridor → Kammer → Innentür zu → Druckausgleich → Außentür auf → hinaus ins All.
        case exit
        /// All → Kammer → Außentür zu → Druck aufbauen → Innentür auf → in den Korridor.
        case entry
        /// Schnellreise per kurzer Abblende (Schnellzugriff aus der Ferne).
        case travel(to: SIMD3<Float>, heading: Float)
    }

    let kind: Kind
    var time: Float = 0
    /// Dauer des Hineinlaufens (abhängig vom Startpunkt).
    var walk: Float = 1.2
    let startPosition: SIMD3<Float>
    let startHeading: Float
    let startCamera: SIMD3<Float>
    let startLook: SIMD3<Float>
    /// Bereits ausgelöste Ton-/Haptik-Marken.
    var fired: Set<Int> = []
    var completion: (() -> Void)?

    var duration: Float {
        switch kind {
        case .exit: walk + 4.3
        case .entry: 4.6
        case .travel: 0.55
        }
    }
}
