import XCTest

/// Versteckter Cheat: 10× auf den CC0-Hinweis in den Einstellungen tippen.
@MainActor
final class CheatUITests: XCTestCase {
    func testTenTapsOnDisclaimerUnlockEverything() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AstraResetStation", "-AstraNoIncidents"]
        app.launch()
        defer { app.terminate() }

        XCTAssertTrue(app.buttons["Einstellungen"].waitForExistence(timeout: 10))
        app.buttons["Einstellungen"].tap()
        let disclaimer = app.descendants(matching: .any)["settings.disclaimer"].firstMatch
        XCTAssertTrue(disclaimer.waitForExistence(timeout: 3))
        if !disclaimer.isHittable { app.swipeUp() }

        for _ in 0..<10 { disclaimer.tap() }
        let message = app.staticTexts["settings.cheatMessage"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 2))
        if message.label.contains("Cheat aus") {
            // War aus einem früheren Lauf noch aktiv → erneut einschalten
            try await Task.sleep(for: .seconds(2.5))
            for _ in 0..<10 { disclaimer.tap() }
            XCTAssertTrue(message.waitForExistence(timeout: 2))
        }
        XCTAssertTrue(message.label.contains("Cheat aktiv"), "Meldung: \(message.label)")

        app.buttons["Einstellungen schließen"].tap()
        // Brieftasche im Hub zeigt die Cheat-Summe
        let credits = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] '9.999.999 Credits' OR label CONTAINS[c] '9,999,999 Credits'")).firstMatch
        if !credits.waitForExistence(timeout: 3) {
            let labels = app.descendants(matching: .any).allElementsBoundByIndex.prefix(80).map(\.label).filter { $0.contains("Credit") || $0.contains("999") }
            XCTFail("Cheat-Guthaben nicht sichtbar. Gefundene Labels: \(labels)")
        }

        // Zurücksetzen: erneut 10× → Cheat aus (damit andere Tests normal starten)
        app.buttons["Einstellungen"].tap()
        XCTAssertTrue(disclaimer.waitForExistence(timeout: 3))
        if !disclaimer.isHittable { app.swipeUp() }
        for _ in 0..<10 { disclaimer.tap() }
        XCTAssertTrue(message.waitForExistence(timeout: 2))
        XCTAssertTrue(message.label.contains("Cheat aus"), "Meldung: \(message.label)")
    }
}
