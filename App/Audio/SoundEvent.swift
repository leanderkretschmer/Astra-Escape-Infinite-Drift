import Foundation

/// Alle Soundeffekte des Spiels. Der Rohwert ist der Dateiname (ohne `.caf`) in `App/Audio/Sounds/`.
enum SoundEvent: String, CaseIterable, Sendable {
    case creditPickup = "credit_pickup"
    case scrapPickup = "scrap_pickup"
    case powerUp = "power_up"
    case shieldHit = "shield_hit"
    case smash
    case emp
    case crash
    case uiTap = "ui_tap"
    case purchase
    case denied
    case countdownTick = "countdown_tick"
    case countdownGo = "countdown_go"
    case launch
    case boost
    // Station: Luftschleuse und Notfälle
    case airlockDoorOpen = "airlock_door_open"
    case airlockDoorClose = "airlock_door_close"
    case airlockHiss = "airlock_hiss"
    case asteroidImpact = "asteroid_impact"
    case stationAlarm = "station_alarm"

    /// Grundlautstärke relativ zur SFX-Lautstärke (Dateien sind bereits grob angeglichen).
    var baseVolume: Float {
        switch self {
        case .creditPickup: 0.55
        case .scrapPickup: 0.7
        case .uiTap, .countdownTick: 0.6
        case .crash: 1.0
        case .launch: 0.8
        case .airlockHiss: 0.7
        case .stationAlarm: 0.55
        case .asteroidImpact: 1.0
        default: 0.8
        }
    }

    /// Zufällige Tonhöhen-Streuung (Abspielrate ±) für häufige Sounds, damit sie nicht monoton klingen.
    var rateJitter: Float {
        switch self {
        case .creditPickup, .scrapPickup: 0.04
        case .smash, .shieldHit, .uiTap: 0.03
        default: 0
        }
    }

    /// Mindestabstand zwischen zwei Wiedergaben desselben Sounds (verhindert Lautstärke-Stapeln).
    var minInterval: TimeInterval {
        switch self {
        case .creditPickup: 0.03
        case .uiTap: 0.05
        default: 0.06
        }
    }
}

/// Musikstücke. Rohwert = Dateiname (ohne `.m4a`) in `App/Audio/Music/`.
enum MusicTrack: String, CaseIterable, Sendable {
    /// Ruhiger Space-Track für die Station.
    case hub = "music_hub"
    /// Treibender Track für den Escape-Run.
    case escape = "music_escape"
    /// Düsteres Ambient für den Außeneinsatz.
    case spacewalk = "music_spacewalk"

    /// Lautheit der Tracks zueinander (Feinabstimmung zusätzlich zur Normalisierung der Dateien).
    var gain: Float {
        switch self {
        case .hub: 0.8
        case .escape: 0.75
        case .spacewalk: 0.85
        }
    }
}

extension MusicTrack {
    /// Passender Track je Screen.
    @MainActor
    init(for screen: GameCoordinator.Screen) {
        switch screen {
        case .hub: self = .hub
        case .escape: self = .escape
        case .spacewalk: self = .spacewalk
        }
    }
}
