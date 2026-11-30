import XCTest

/// Echte Touch-Gesten im Simulator: prüft die Gleit-Steuerung und Bedienelemente im Hub.
/// Position/Blickrichtung kommen aus dem DEBUG-Messpunkt `hub.debug.pose` ("x,z,heading").
@MainActor
final class HubControlsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // Start im Crew-Bereich, Blick Richtung Luftschleuse (−Z)
        app.launchArguments = ["-AstraHubPose", "0,9.5,0,-0.22"]
        app.launch()
        XCTAssertTrue(pose.waitForExistence(timeout: 10))
        // Station kurz einschwingen lassen
        try await Task.sleep(for: .seconds(1))
    }

    override func tearDown() async throws {
        app.terminate()
    }

    private var pose: XCUIElement { app.otherElements["hub.debug.pose"].firstMatch }

    private func readPose() -> (x: Double, z: Double, heading: Double) {
        let parts = (pose.value as? String ?? "").split(separator: ",").compactMap { Double($0) }
        guard parts.count == 3 else { return (.nan, .nan, .nan) }
        return (parts[0], parts[1], parts[2])
    }

    /// Finger in der Bildschirmmitte aufsetzen, ziehen und gedrückt halten.
    private func glide(dx: CGFloat, dy: CGFloat, hold: TimeInterval) {
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        let end = start.withOffset(CGVector(dx: dx, dy: dy))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: hold)
    }

    func testGlideUpWalksForward() {
        let before = readPose()
        glide(dx: 0, dy: -90, hold: 1.5)
        let after = readPose()
        XCTAssertLessThan(after.z, before.z - 1.5, "Figur ist nicht vorwärts (−Z) gelaufen: \(before) → \(after)")
        XCTAssertEqual(after.x, before.x, accuracy: 0.6, "Figur ist beim Geradeauslaufen seitlich abgedriftet")
    }

    func testGlideSidewaysTurnsInPlace() {
        let before = readPose()
        glide(dx: 90, dy: 0, hold: 0.8)
        let after = readPose()
        XCTAssertGreaterThan(abs(after.heading - before.heading), 0.8, "Figur hat sich nicht gedreht: \(before) → \(after)")
        XCTAssertEqual(after.z, before.z, accuracy: 0.5, "Beim Drehen sollte die Figur (fast) stehen bleiben")
    }

    func testGlideDownWalksBackwardSlowly() {
        let before = readPose()
        glide(dx: 0, dy: 90, hold: 1.0)
        let after = readPose()
        // Rückwärts = +Z; Platz bis zur Rückwand ist begrenzt, daher nur Richtung prüfen
        XCTAssertGreaterThan(after.z, before.z + 0.3, "Figur ist nicht rückwärts gelaufen: \(before) → \(after)")
    }

    func testNoFixedJoystick() {
        XCTAssertFalse(app.otherElements["Bewegungs-Joystick"].exists)
    }

    func testSettingsOpenAsFullScreen() {
        app.buttons["Einstellungen"].tap()
        XCTAssertTrue(app.staticTexts["Einstellungen"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Benachrichtigungen"].exists || app.staticTexts["BENACHRICHTIGUNGEN"].exists)
        XCTAssertGreaterThanOrEqual(app.sliders.count, 2, "Lautstärkeregler fehlen")
        app.buttons["Einstellungen schließen"].tap()
        XCTAssertTrue(pose.waitForExistence(timeout: 3))
    }
}
