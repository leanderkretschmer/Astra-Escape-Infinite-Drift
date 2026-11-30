import XCTest

/// Stationsnotfälle und Spacewalk mit ECHTEN Gesten (Tippen, Ziehen, Halten).
/// Messpunkte (nur DEBUG): `hub.debug.pose`, `hub.debug.incidents`, `hub.debug.cinematic`,
/// `spacewalk.debug.state` ("x,y,z,heading,bearing,distance,phase,target").
@MainActor
final class StationIncidentUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() async throws {
        app.terminate()
    }

    private func launch(_ extra: [String]) {
        app.launchArguments = ["-AstraResetStation", "-AstraNoIncidents", "-AstraHubPose", "0,9.5,0,-0.22"] + extra
        app.launch()
        XCTAssertTrue(element("hub.debug.pose").waitForExistence(timeout: 15))
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// Wert eines Messpunkts ("" wenn er gerade nicht existiert, z. B. beim Screen-Wechsel).
    private func value(_ id: String) -> String {
        let element = element(id)
        guard element.exists else { return "" }
        return element.value as? String ?? ""
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Wartet, bis `condition` erfüllt ist (pollt den Messpunkt).
    @discardableResult
    private func wait(_ timeout: TimeInterval, _ message: String, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail(message)
        return false
    }

    /// Finger aufsetzen, ziehen, halten (unsichtbarer Gleit-Stick).
    private func glide(dx: CGFloat, dy: CGFloat, hold: TimeInterval, at point: CGVector = CGVector(dx: 0.45, dy: 0.55)) {
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: point)
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: dy)),
                    withVelocity: .fast, thenHoldForDuration: hold)
    }

    private func spacewalkState() -> (x: Double, y: Double, z: Double, heading: Double, bearing: Double,
                                      distance: Double, phase: String, target: String)? {
        let parts = value("spacewalk.debug.state").split(separator: ",").map(String.init)
        guard parts.count == 8, let x = Double(parts[0]), let y = Double(parts[1]), let z = Double(parts[2]),
              let heading = Double(parts[3]), let bearing = Double(parts[4]), let distance = Double(parts[5]) else { return nil }
        return (x, y, z, heading, bearing, distance, parts[6], parts[7])
    }

    // MARK: 1. Kabelschaden: Banner → hinlaufen → Paneel → Kabel ziehen → behoben

    func testWiringIncidentViaBannerAndDragging() {
        launch(["-AstraIncident", "wires", "-AstraIncidentSite", "crewPanel"])
        XCTAssertTrue(value("hub.debug.incidents").contains("wiring"), "Notfall nicht ausgelöst: \(value("hub.debug.incidents"))")
        let banner = element("incident.banner")
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "Banner fehlt")
        snapshot("1-banner")
        let before = value("hub.debug.pose")
        banner.tap()

        // Figur läuft hin, am Ziel öffnet sich die Reparatur
        let plug = element("incident.wire.left.rot")
        XCTAssertTrue(plug.waitForExistence(timeout: 20), "Reparatur-Minispiel hat sich nicht geöffnet")
        XCTAssertNotEqual(before, value("hub.debug.pose"), "Figur ist nicht gelaufen")
        snapshot("1-wiring-open")

        for color in ["rot", "gelb", "blau", "gruen"] {
            let from = element("incident.wire.left.\(color)")
            let to = element("incident.wire.right.\(color)")
            XCTAssertTrue(to.exists)
            from.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: to.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                       withVelocity: .default, thenHoldForDuration: 0.1)
            if color == "blau" { snapshot("1-wiring-progress") }
        }
        XCTAssertTrue(element("incident.done").waitForExistence(timeout: 4), "Minispiel nicht gelöst")
        snapshot("1-solved")
        element("incident.done").tap()
        wait(5, "Notfall nicht entfernt") { value("hub.debug.incidents").isEmpty }
    }

    /// Systemfehler und Bauteiltausch über die Konsole am Ort.
    func testSystemFaultAndComponentMinigames() {
        launch(["-AstraIncident", "bug", "-AstraIncidentSite", "radioRack"])
        XCTAssertTrue(element("incident.banner").waitForExistence(timeout: 5))
        element("incident.banner").tap()
        let solution = element("incident.debug.solution")
        XCTAssertTrue(solution.waitForExistence(timeout: 20), "Code-Minispiel hat sich nicht geöffnet")
        snapshot("2-code")
        // Falsche Zeile zuerst (wird rot), dann zweimal die richtige
        let bug = Int(value("incident.debug.solution")) ?? 0
        element("incident.code.line.\((bug + 1) % 6)").tap()
        for _ in 0..<2 {
            let index = Int(value("incident.debug.solution")) ?? 0
            element("incident.code.line.\(index)").tap()
        }
        XCTAssertTrue(element("incident.done").waitForExistence(timeout: 4), "Codefehler nicht gelöst")
        element("incident.done").tap()
        wait(5, "Systemfehler nicht entfernt") { value("hub.debug.incidents").isEmpty }
    }

    func testComponentSwapByDragging() {
        launch(["-AstraIncident", "component", "-AstraIncidentSite", "cargoPanel"])
        XCTAssertTrue(element("incident.banner").waitForExistence(timeout: 5))
        element("incident.banner").tap()
        let burnt = element("incident.component.burnt")
        XCTAssertTrue(burnt.waitForExistence(timeout: 20), "Bauteil-Minispiel hat sich nicht geöffnet")
        snapshot("3-component")
        let bin = element("incident.component.bin")
        burnt.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: bin.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .default, thenHoldForDuration: 0.1)
        let spare = element("incident.component.spare")
        XCTAssertTrue(spare.waitForExistence(timeout: 3), "Defektes Teil ließ sich nicht entfernen")
        let slot = element("incident.component.slot")
        spare.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: slot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                   withVelocity: .default, thenHoldForDuration: 0.1)
        XCTAssertTrue(element("incident.done").waitForExistence(timeout: 4), "Ersatzteil nicht eingesetzt")
        element("incident.done").tap()
        wait(5, "Bauteil-Notfall nicht entfernt") { value("hub.debug.incidents").isEmpty }
    }

    // MARK: 2. Asteroideneinschlag → Schleuse → Spacewalk → Reparatur per Halten → zurück

    func testAsteroidImpactSpacewalkRepair() {
        launch(["-AstraIncident", "asteroid", "-AstraIncidentSite", "hullDorsal"])
        XCTAssertTrue(value("hub.debug.incidents").contains("hullBreach"))
        XCTAssertTrue(element("incident.banner").waitForExistence(timeout: 5))
        snapshot("4-impact-banner")
        element("incident.banner").tap()

        // Hinlaufen, dann läuft die Schleusen-Sequenz (Phasen nacheinander, Steuerung gesperrt)
        var phases: [String] = []
        var shots = 0
        let sequenceDone = wait(40, "Spacewalk wurde nicht erreicht") {
            let phase = value("app.debug.cinematic")
            if !phase.isEmpty, phase != "none", phases.last != phase {
                phases.append(phase)
                if shots < 6 { snapshot("4-airlock-\(phases.count)-\(phase)"); shots += 1 }
            }
            return element("spacewalk.debug.state").exists
        }
        guard sequenceDone else { return }
        XCTAssertTrue(phases.contains("innentuer") && phases.contains("druckausgleich") && phases.contains("hinaus"),
                      "Sequenz unvollständig: \(phases)")

        snapshot("4-spacewalk-intro")
        wait(5, "Spacewalk nicht aktiv") { spacewalkState()?.phase == "active" }
        snapshot("4-spacewalk-start")
        flyToBreach()
        snapshot("4-at-breach")

        // Reparatur per Halten (echter Finger auf dem Halte-Knopf)
        let hold = element("spacewalk.hold")
        XCTAssertTrue(hold.exists)
        hold.press(forDuration: 5)
        wait(3, "Hüllenbruch nicht repariert") { element("spacewalk.objective").label.contains("geflickt") }
        snapshot("4-repaired")

        element("spacewalk.end").tap()
        app.buttons["Zurück zur Schleuse"].tap()
        let back = element("spacewalk.returnToStation")
        XCTAssertTrue(back.waitForExistence(timeout: 4))
        snapshot("4-result")
        back.tap()

        // Rückweg durch die Schleuse, danach wieder steuerbar und Notfall behoben
        XCTAssertTrue(element("app.debug.cinematic").waitForExistence(timeout: 10))
        var entryPhases: [String] = []
        wait(15, "Rückkehr-Sequenz endet nicht") {
            let phase = value("app.debug.cinematic")
            if phase != "none", entryPhases.last != phase {
                entryPhases.append(phase)
                if entryPhases.count == 3 { snapshot("4-entry-\(phase)") }
            }
            return phase == "none" && !entryPhases.isEmpty
        }
        XCTAssertTrue(entryPhases.contains("druckaufbau"), "Rückkehr-Sequenz fehlt: \(entryPhases)")
        XCTAssertEqual(value("hub.debug.incidents"), "", "Hüllenbruch nicht behoben")
        snapshot("4-back-in-hub")
    }

    /// Steuert per Gleiten: seitlich drehen, bis die Einschlagstelle vorn liegt, dann vorwärts schweben.
    private func flyToBreach() {
        for _ in 0..<40 {
            guard let state = spacewalkState() else { XCTFail("Kein Spacewalk-Zustand"); return }
            if state.target == "breach" { return }
            if abs(state.bearing) > 0.3 {
                // Bearing > 0: Ziel links → nach links gleiten
                glide(dx: state.bearing > 0 ? -80 : 80, dy: 0, hold: min(1.2, abs(state.bearing) / 2.2 * 0.8))
            } else {
                glide(dx: 0, dy: -90, hold: min(1.6, max(0.4, state.distance / 4)))
            }
        }
        XCTFail("Einschlagstelle nicht erreicht: \(value("spacewalk.debug.state"))")
    }

    // MARK: 3. Freiwilliger Spacewalk über den Schnellzugriff: starten, bewegen, beenden

    func testVoluntarySpacewalkFromQuickBar() {
        launch(["-AstraAirlockSkippable"])
        let quick = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Spacewalk'")).firstMatch
        XCTAssertTrue(quick.waitForExistence(timeout: 5))
        quick.tap()
        let start = app.buttons["Spacewalk starten"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()

        // Sequenz läuft → per Tippen überspringen
        wait(15, "Sequenz startet nicht") { !["", "none", "schnellreise"].contains(value("app.debug.cinematic")) }
        snapshot("5-sequence")
        let skip = element("cinematic.skip")
        XCTAssertTrue(skip.waitForExistence(timeout: 3))
        skip.tap()
        wait(6, "Spacewalk nicht erreicht") { spacewalkState()?.phase == "active" }

        // Bewegen per Gleiten (echter Finger) – Position ändert sich
        let before = spacewalkState()!
        glide(dx: 0, dy: -90, hold: 1.5)
        let after = spacewalkState()!
        let moved = hypot(hypot(after.x - before.x, after.y - before.y), after.z - before.z)
        XCTAssertGreaterThan(moved, 1.0, "Astronaut hat sich nicht bewegt: \(before) → \(after)")
        // Drehen per seitlichem Gleiten
        glide(dx: 90, dy: 0, hold: 0.6)
        XCTAssertGreaterThan(abs(spacewalkState()!.heading - after.heading), 0.5, "Drehen funktioniert nicht")
        // Steigen per Halten
        let low = spacewalkState()!.y
        element("spacewalk.up").press(forDuration: 1.2)
        XCTAssertGreaterThan(spacewalkState()!.y, low + 0.5, "Steigen funktioniert nicht")
        snapshot("5-moving")

        element("spacewalk.end").tap()
        app.buttons["Zurück zur Schleuse"].tap()
        let back = element("spacewalk.returnToStation")
        XCTAssertTrue(back.waitForExistence(timeout: 4))
        back.tap()
        // Rückweg-Sequenz läuft und endet im steuerbaren Hub
        wait(10, "Rückkehr-Sequenz startet nicht") { value("app.debug.cinematic") != "none" }
        wait(12, "Nicht zurück im Hub") { value("app.debug.cinematic") == "none" && element("hub.debug.pose").exists }
        let pose = value("hub.debug.pose")
        glide(dx: 0, dy: -90, hold: 0.8)
        XCTAssertNotEqual(pose, value("hub.debug.pose"), "Steuerung im Hub nach der Rückkehr gesperrt")
    }
}
