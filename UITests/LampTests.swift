import XCTest

/// The whole app against `lab-light`, found with the system's Bonjour.
final class LampTests: XCTestCase {
    @MainActor func testALampIsAddedTurnedOnAndRemoved() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        // Given a lamp on the network
        app.buttons["Add a device"].firstMatch.tap()
        let code = app.textFields["code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        let found = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'product 0x8000'")).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 20), "Bonjour finds it")
        attach(app, "add")

        // When its code is typed
        code.tap()
        code.typeText("34970112332")
        app.buttons["Add"].tap()

        // Then it is there, and its switch works
        let row = app.staticTexts["Terminal Lamp"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        row.tap()
        let toggle = app.switches["on-1"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.switches.firstMatch.tap()
        expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: toggle)
        waitForExpectations(timeout: 10)
        attach(app, "device")

        // When it is removed, Then the list is empty again
        app.buttons["Actions"].tap()
        app.buttons["Remove"].firstMatch.tap()
        let confirm = app.buttons.matching(identifier: "Remove").allElementsBoundByIndex.last
        confirm?.tap()
        XCTAssertTrue(app.staticTexts["No devices yet"].waitForExistence(timeout: 30))
    }

    @MainActor private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
