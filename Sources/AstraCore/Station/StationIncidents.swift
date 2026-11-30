import Foundation

// MARK: - Stationsnotfälle („Incidents“)
//
// Zufällige Ereignisse in Echtzeit: Systemfehler an Monitoren, Kabelschäden in Wandpaneelen,
// defekte Bauteile und Asteroideneinschläge (Hüllenbruch → Spacewalk). Bewusst „Incident“ statt
// „Event“, weil `StationEvent` bereits den Missionsfortschritt beschreibt.
//
// Der Planer ist rein funktional und deterministisch: Abstände, Art und Ort jedes Ereignisses
// hängen nur vom Seed und der laufenden Nummer ab. Dadurch lassen sich künftige Ereignisse für
// lokale Push-Benachrichtigungen exakt vorhersagen und alles ist mit fester Uhr testbar.

/// Art eines Notfalls.
public enum IncidentKind: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Bug an einem Monitor/Terminal – Minispiel: fehlerhafte Codezeile finden.
    case systemFault
    /// Kabelschaden in einem Wandpaneel – Minispiel: Kabel farblich verbinden.
    case wiring
    /// Durchgebranntes Bauteil – Minispiel: Modul herausziehen, Ersatz einsetzen.
    case component
    /// Asteroideneinschlag mit Hüllenbruch – Lösung: Spacewalk zur Einschlagstelle.
    case hullBreach

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .systemFault: "Systemfehler"
        case .wiring: "Kabelschaden"
        case .component: "Defektes Bauteil"
        case .hullBreach: "Asteroideneinschlag"
        }
    }

    /// Gewicht bei der Zufallsauswahl.
    var weight: Int {
        switch self {
        case .systemFault: 30
        case .wiring: 30
        case .component: 25
        case .hullBreach: 15
        }
    }
}

/// Ort eines Notfalls in bzw. an der Station.
public enum IncidentSite: String, Codable, CaseIterable, Sendable, Identifiable {
    // Korridor
    case commandMonitor
    case serverRack
    case radioRack
    case cargoPanel
    case crewPanel
    case airlockPanel
    // Modulräume (nur wenn das Modul gebaut ist)
    case hydroponicsPanel
    case workshopTerminal
    case hangarPanel
    case reactorConsole
    case observatoryTerminal
    // Außenhülle (Asteroideneinschlag)
    case hullDorsal
    case hullPortForward
    case hullStarboardAft
    case hullPortAft

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .commandMonitor: "Kommandopult"
        case .serverRack: "Serverschrank"
        case .radioRack: "Funk-Rack"
        case .cargoPanel: "Frachtzone"
        case .crewPanel: "Crew-Bereich"
        case .airlockPanel: "Luftschleuse"
        case .hydroponicsPanel: "Hydroponik"
        case .workshopTerminal: "Werkstatt"
        case .hangarPanel: "Hangar"
        case .reactorConsole: "Reaktor"
        case .observatoryTerminal: "Observatorium"
        case .hullDorsal: "Hülle oben"
        case .hullPortForward: "Hülle backbord vorn"
        case .hullStarboardAft: "Hülle steuerbord hinten"
        case .hullPortAft: "Hülle backbord hinten"
        }
    }

    /// Arten, die an diesem Ort auftreten können.
    public var kinds: [IncidentKind] {
        switch self {
        case .commandMonitor, .observatoryTerminal: [.systemFault]
        case .serverRack, .workshopTerminal, .reactorConsole: [.systemFault, .component]
        case .radioRack: [.systemFault, .wiring]
        case .cargoPanel, .hydroponicsPanel, .crewPanel, .airlockPanel: [.wiring, .component]
        case .hangarPanel: [.wiring]
        case .hullDorsal, .hullPortForward, .hullStarboardAft, .hullPortAft: [.hullBreach]
        }
    }

    /// Modul, das gebaut sein muss, damit hier etwas passieren kann.
    public var requiredModule: StationModuleID? {
        switch self {
        case .hydroponicsPanel: .hydroponics
        case .workshopTerminal: .workshop
        case .hangarPanel: .hangar
        case .reactorConsole: .reactor
        case .observatoryTerminal: .observatory
        default: nil
        }
    }

    /// Modul, dessen Produktion direkt leidet (Modulräume).
    public var affectedModule: StationModuleID? { requiredModule }

    public var isExterior: Bool { kinds == [.hullBreach] }
}

/// Ein offener Notfall.
public struct StationIncident: Codable, Sendable, Equatable, Identifiable, Hashable {
    public let id: Int
    public let kind: IncidentKind
    public let site: IncidentSite
    public let startedAt: Date

    public init(id: Int, kind: IncidentKind, site: IncidentSite, startedAt: Date) {
        self.id = id
        self.kind = kind
        self.site = site
        self.startedAt = startedAt
    }

    /// Kurzer Satz für Banner/Benachrichtigungen.
    public var message: String {
        switch kind {
        case .systemFault: "Systemfehler am \(site.title) – Fehler im Code beheben"
        case .wiring: "Kabelschaden: \(site.title) – Paneel öffnen und neu verkabeln"
        case .component: "Bauteil durchgebrannt: \(site.title) – Modul tauschen"
        case .hullBreach: "Asteroideneinschlag! Hüllenbruch – raus zur Einschlagstelle"
        }
    }
}

/// Balancing der Notfälle.
public struct IncidentRules: Sendable, Equatable {
    /// Abstand zwischen zwei Notfällen (Echtzeit).
    public var interval: ClosedRange<TimeInterval> = (15 * 60)...(45 * 60)
    /// Erster Notfall nach dem allerersten Start (kurz, damit man das System kennenlernt).
    public var firstDelay: ClosedRange<TimeInterval> = (4 * 60)...(8 * 60)
    /// Höchstens so viele gleichzeitig offen.
    public var maxOpen = 3
    /// Höchstens so viele Notfälle werden nach Offline-Zeit pro Aktualisierung nachgeholt.
    public var maxCatchUp = 2

    public init() {}

    public static let standard = IncidentRules()

    /// Kleine Belohnung fürs Beheben.
    public static func reward(_ kind: IncidentKind) -> Price {
        switch kind {
        case .systemFault: Price(credits: 40)
        case .wiring: Price(credits: 30, scrap: 2)
        case .component: Price(credits: 25, scrap: 4)
        case .hullBreach: Price(credits: 60, scrap: 6)
        }
    }

    /// Produktionsfaktor eines Moduls bei den offenen Notfällen (spürbar, aber fair):
    /// Notfall im Modulraum halbiert dessen Produktion, Störungen im Korridor kosten je 15 %,
    /// ein Hüllenbruch (Druckverlust) 25 % überall. Untergrenze 40 %.
    public static func productionFactor(for module: StationModuleID, open: [StationIncident]) -> Double {
        var factor = 1.0
        for incident in open {
            if incident.kind == .hullBreach {
                factor *= 0.75
            } else if let affected = incident.site.affectedModule {
                if affected == module { factor *= 0.5 }
            } else {
                factor *= 0.85
            }
        }
        return max(0.4, factor)
    }
}

/// Persistierter Zustand des Planers.
public struct IncidentState: Codable, Sendable, Equatable {
    public var open: [StationIncident] = []
    /// Zeitpunkt des nächsten geplanten Notfalls (`nil` = noch nie geplant).
    public var nextAt: Date?
    /// Laufende Nummer (= ID des nächsten Notfalls, Basis der Zufallswerte).
    public var serial = 0
    public var seed: UInt64

    public init(seed: UInt64) {
        self.seed = seed
    }
}

/// Reiner, deterministischer Planer.
public enum IncidentPlanner {
    /// Zufallsquelle für die Nummer `serial` (unabhängig von allen anderen Nummern).
    static func rng(seed: UInt64, serial: Int, salt: UInt64) -> SplitMix64 {
        SplitMix64(seed: seed ^ (UInt64(truncatingIfNeeded: serial) &* 0x9E37_79B9_7F4A_7C15) ^ salt)
    }

    /// Abstand bis zum Notfall nach `serial`.
    static func interval(seed: UInt64, serial: Int, rules: IncidentRules) -> TimeInterval {
        var rng = rng(seed: seed, serial: serial, salt: 0xA11C)
        let range = serial == 0 ? rules.firstDelay : rules.interval
        return TimeInterval.random(in: range, using: &rng).rounded()
    }

    /// Wählt Art und Ort. `forced` erzwingt eine Art (Debug/Tests).
    static func make(serial: Int, seed: UInt64, at date: Date, built: Set<StationModuleID>,
                     open: [StationIncident], forced: IncidentKind? = nil, site forcedSite: IncidentSite? = nil) -> StationIncident? {
        var rng = rng(seed: seed, serial: serial, salt: 0x517E)
        let used = Set(open.map(\.site))
        func sites(for kind: IncidentKind) -> [IncidentSite] {
            IncidentSite.allCases.filter { site in
                site.kinds.contains(kind) && !used.contains(site)
                    && (site.requiredModule.map { built.contains($0) } ?? true)
            }
        }
        var kinds = IncidentKind.allCases.filter { !sites(for: $0).isEmpty }
        // Höchstens ein Hüllenbruch gleichzeitig
        if open.contains(where: { $0.kind == .hullBreach }) { kinds.removeAll { $0 == .hullBreach } }
        let kind: IncidentKind
        if let forced {
            guard kinds.contains(forced) else { return nil }
            kind = forced
        } else {
            guard !kinds.isEmpty else { return nil }
            var roll = Int.random(in: 0..<kinds.reduce(0) { $0 + $1.weight }, using: &rng)
            var chosen = kinds[0]
            for candidate in kinds {
                if roll < candidate.weight { chosen = candidate; break }
                roll -= candidate.weight
            }
            kind = chosen
        }
        let candidates = sites(for: kind)
        if let forcedSite, candidates.contains(forcedSite) {
            return StationIncident(id: serial, kind: kind, site: forcedSite, startedAt: date)
        }
        let site = candidates[Int.random(in: 0..<candidates.count, using: &rng)]
        return StationIncident(id: serial, kind: kind, site: site, startedAt: date)
    }

    /// Schreitet bis `now` fort und liefert die neu entstandenen Notfälle (in zeitlicher Reihenfolge).
    /// `state.open` wird um diese ergänzt. Offline-Zeit wird nachgeholt, aber höchstens
    /// `rules.maxCatchUp` Notfälle; ist die Station „voll“, pausiert der Zeitplan.
    @discardableResult
    public static func advance(_ state: inout IncidentState, now: Date, built: Set<StationModuleID>,
                               rules: IncidentRules = .standard) -> [StationIncident] {
        guard let first = state.nextAt else {
            state.nextAt = now.addingTimeInterval(interval(seed: state.seed, serial: state.serial, rules: rules))
            return []
        }
        var nextAt = first
        var created: [StationIncident] = []
        while nextAt <= now {
            if state.open.count >= rules.maxOpen || created.count >= rules.maxCatchUp {
                // Pausieren: neu planen ab jetzt
                state.serial += 1
                nextAt = now.addingTimeInterval(interval(seed: state.seed, serial: state.serial, rules: rules))
                break
            }
            if let incident = make(serial: state.serial, seed: state.seed, at: nextAt, built: built, open: state.open) {
                state.open.append(incident)
                created.append(incident)
            }
            state.serial += 1
            nextAt = nextAt.addingTimeInterval(interval(seed: state.seed, serial: state.serial, rules: rules))
        }
        state.nextAt = nextAt
        return created
    }

    /// Die nächsten geplanten Notfälle (für lokale Benachrichtigungen), sofern bis dahin keiner
    /// behoben wird. Ändert den Zustand nicht.
    public static func forecast(_ state: IncidentState, built: Set<StationModuleID>, limit: Int,
                                rules: IncidentRules = .standard) -> [StationIncident] {
        guard var at = state.nextAt else { return [] }
        var copy = state
        var result: [StationIncident] = []
        while result.count < limit, copy.open.count < rules.maxOpen {
            if let incident = make(serial: copy.serial, seed: copy.seed, at: at, built: built, open: copy.open) {
                copy.open.append(incident)
                result.append(incident)
            }
            copy.serial += 1
            at = at.addingTimeInterval(interval(seed: copy.seed, serial: copy.serial, rules: rules))
        }
        return result
    }

    /// Löst sofort einen Notfall aus (Debug/UI-Tests). `nil`, wenn kein passender Ort frei ist.
    public static func trigger(_ kind: IncidentKind, in state: inout IncidentState, now: Date,
                               built: Set<StationModuleID>, site: IncidentSite? = nil) -> StationIncident? {
        guard let incident = make(serial: state.serial, seed: state.seed, at: now, built: built,
                                  open: state.open, forced: kind, site: site) else { return nil }
        state.open.append(incident)
        state.serial += 1
        return incident
    }
}
