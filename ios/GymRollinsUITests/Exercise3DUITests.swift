import XCTest

/// The exercise card with 3D, without the network: `-uiTesting3D` gives the barbell bench press two mistakes and a flat
/// stand-in player, `-uiTestingPhotos` its two stand-in photos.
@MainActor
final class Exercise3DUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testThreeDShowsFirstWithSwitchAndForms() {
        let app = XCUIApplication.launchReady(["-uiTestingPhotos", "-uiTesting3D"])
        app.openBenchDetail()
        let body = app.images["exercise.3d"]
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertEqual(body.label, "Barbell Bench Press, Right form")
        XCTAssertEqual(body.frame.width / body.frame.height, 10 / 9, accuracy: 0.02)
        XCTAssertTrue(app.buttons["exercise.3d.switch.three"].isSelected)
        XCTAssertFalse(app.buttons["exercise.3d.switch.photos"].isSelected)
        XCTAssertTrue(app.buttons["exercise.3d.form.right"].isSelected)
        XCTAssertEqual(app.buttons["exercise.3d.form.flare"].label, "Mistake: Elbows flare out")
        XCTAssertEqual(app.buttons["exercise.3d.form.path"].label, "Mistake: Bar path drifts")
        XCTAssertFalse(app.images["exercise.photo"].exists, "the page at the back isn't read out")
        for id in ["switch.three", "switch.photos", "playPause", "form.right", "form.flare"] {
            XCTAssertGreaterThanOrEqual(app.buttons["exercise.3d.\(id)"].frame.height, 43.5, id)
        }
    }

    func testSwitchAndSwipesChangeSide() {
        let app = XCUIApplication.launchReady(["-uiTestingPhotos", "-uiTesting3D"])
        app.openBenchDetail()
        let body = app.images["exercise.3d"]
        let photo = app.images["exercise.photo"]
        XCTAssertTrue(body.waitForExistence(timeout: 5))

        app.buttons["exercise.3d.switch.photos"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertTrue(body.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["exercise.3d.switch.photos"].isSelected)
        XCTAssertFalse(app.buttons["exercise.3d.playPause"].exists)
        app.buttons["exercise.3d.switch.three"].tap()
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertTrue(photo.waitForNonExistence(timeout: 5))

        // From the strip at the card's right edge to the photos.
        body.drag(from: 0.96, to: 0.4)
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertTrue(body.waitForNonExistence(timeout: 5))
        // A tap still flips the photos.
        XCTAssertEqual(photo.label, "Start position")
        photo.tap()
        wait(for: [expectation(for: NSPredicate(format: "label == %@", "End position"), evaluatedWith: photo)],
             timeout: 5)
        // Too short to count.
        photo.drag(from: 0.4, to: 0.52)
        XCTAssertTrue(photo.exists)
        // Back to 3D, and not back to the list: the system's swipe back starts anywhere on the screen.
        photo.drag(from: 0.1, to: 0.95)
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["detail.title"].exists)
    }

    /// The photo page waits to the right of the card, over the page's margin.
    func testThePhotosTakeNoTapsWhile3DShows() {
        let app = XCUIApplication.launchReady(["-uiTestingPhotos", "-uiTesting3D"])
        app.openBenchDetail()
        let body = app.images["exercise.3d"]
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        body.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 10, dy: 0)).tap()
        app.buttons["exercise.3d.switch.photos"].tap()
        let photo = app.images["exercise.photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertEqual(photo.label, "Start position", "a tap beside the card flipped the hidden photos")
    }

    func testChoosingAMistakeOnPhotosReturnsTo3D() {
        let app = XCUIApplication.launchReady(["-uiTestingPhotos", "-uiTesting3D"])
        app.openBenchDetail()
        let body = app.images["exercise.3d"]
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        app.buttons["exercise.3d.switch.photos"].tap()
        XCTAssertTrue(body.waitForNonExistence(timeout: 5))

        app.buttons["exercise.3d.form.flare"].tap()
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertEqual(body.label, "Barbell Bench Press, Mistake: Elbows flare out")
        XCTAssertTrue(app.buttons["exercise.3d.form.flare"].isSelected)
        XCTAssertFalse(app.buttons["exercise.3d.form.right"].isSelected)
    }

    func testLastSideIsRemembered() {
        let app = XCUIApplication.launchReady(["-uiTestingPhotos", "-uiTesting3D"])
        app.openBenchDetail()
        XCTAssertTrue(app.images["exercise.3d"].waitForExistence(timeout: 5))
        app.buttons["exercise.3d.switch.photos"].tap()
        XCTAssertTrue(app.images["exercise.photo"].waitForExistence(timeout: 5))

        app.navigationBars.buttons.firstMatch.tap()
        let row = app.buttons["library.row.0025"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let photos = app.buttons["exercise.3d.switch.photos"]
        XCTAssertTrue(photos.waitForExistence(timeout: 5))
        XCTAssertTrue(photos.isSelected)
        XCTAssertTrue(app.images["exercise.photo"].exists)
        XCTAssertFalse(app.images["exercise.3d"].exists)
    }

    func testPlayPauseTogglesItsLabel() {
        let app = XCUIApplication.launchReady(["-uiTestingPhotos", "-uiTesting3D"])
        app.openBenchDetail()
        let button = app.buttons["exercise.3d.playPause"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        // Whichever comes first: a simulator with Reduce Motion on starts paused.
        let first = button.label
        XCTAssertTrue(["Play", "Pause"].contains(first), first)
        let second = first == "Pause" ? "Play" : "Pause"
        button.tap()
        wait(for: [expectation(for: NSPredicate(format: "label == %@", second), evaluatedWith: button)], timeout: 5)
        button.tap()
        wait(for: [expectation(for: NSPredicate(format: "label == %@", first), evaluatedWith: button)], timeout: 5)
    }

    func testBadgeExplainsTheMovementIsComputerMade() {
        let app = XCUIApplication.launchReady(["-uiTestingPhotos", "-uiTesting3D"])
        app.openBenchDetail()
        let badge = app.buttons["exercise.3d.aiBadge"]
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        XCTAssertEqual(badge.label, "AI-generated 3D. Double-tap for details.")
        badge.tap()
        let alert = app.alerts["AI-generated 3D"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.containing(
            NSPredicate(format: "label CONTAINS 'made by computer, not recorded from a person'")).firstMatch.exists)
        alert.buttons["OK"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
    }

    /// No photos: nothing to switch to, but 3D and its forms are there.
    func testWithoutPhotosThereIsNoSwitch() {
        let app = XCUIApplication.launchReady(["-uiTesting3D"])
        app.openBenchDetail()
        let body = app.images["exercise.3d"]
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["exercise.3d.form.flare"].exists)
        XCTAssertFalse(app.buttons["exercise.3d.switch.photos"].exists)
    }

    func testAFailingPlayerLeavesThePhoto() {
        let app = XCUIApplication.launchReady(["-uiTestingPhotos", "-uiTesting3DFails"])
        app.openBenchDetail()
        let photo = app.images["exercise.photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertFalse(app.images["exercise.3d"].waitForExistence(timeout: 2))
        XCTAssertEqual(photo.frame.width / photo.frame.height, 3 / 2, accuracy: 0.02)
        XCTAssertFalse(app.buttons["exercise.3d.switch.three"].exists)
        XCTAssertFalse(app.buttons["exercise.3d.form.right"].exists)
        XCTAssertEqual(app.alerts.count, 0)
    }

    func testSettingsShowsAndRemovesTheDownloads() {
        let app = XCUIApplication.launchReady(["-uiTesting3D"])
        let row = app.openDataSettings(scrollingTo: "settings.3dDownloads")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("3D exercise downloads"), row.label)
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS '12 MB'"), evaluatedWith: row)], timeout: 5)
        XCTAssertTrue(row.isEnabled)

        row.tap()
        let message = "They download again when you open an exercise, and on Wi-Fi for the week ahead."
        XCTAssertTrue(app.staticTexts[message].waitForExistence(timeout: 5))
        app.buttons["Remove downloads"].firstMatch.tap()
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS 'None'"), evaluatedWith: row)], timeout: 5)
        XCTAssertFalse(row.isEnabled)
    }

    func testSettingsHasNoDownloadsRowWithout3D() {
        let app = XCUIApplication.launchReady([])
        XCTAssertTrue(app.openDataSettings(scrollingTo: "settings.exportCSV").exists)
        XCTAssertFalse(app.buttons["settings.3dDownloads"].exists)
    }

    func testPlainUITestingHasNo3D() {
        let app = XCUIApplication.launchReady(["-uiTestingPhotos"])
        app.openBenchDetail()
        let photo = app.images["exercise.photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertEqual(photo.frame.width / photo.frame.height, 3 / 2, accuracy: 0.02)
        XCTAssertFalse(app.images["exercise.3d"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["exercise.3d.switch.three"].exists)
        XCTAssertFalse(app.buttons["exercise.3d.form.right"].exists)
        // Nothing takes the drag here, so it is the system's swipe back. This also shows that the other tests' drags,
        // which stay on the screen, would have left it.
        photo.drag(from: 0.1, to: 0.95)
        XCTAssertTrue(app.staticTexts["detail.title"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["library.row.0025"].waitForExistence(timeout: 5))
    }
}

extension XCUIApplication {
    /// Settings, scrolled until the button is on screen: the form only makes the rows near it.
    func openDataSettings(scrollingTo id: String) -> XCUIElement {
        tabBars.buttons["Log"].tap()
        buttons["log.settings"].tap()
        let row = buttons[id]
        for _ in 0..<15 where !(row.exists && row.isHittable) { swipeUp() }
        return row
    }

    /// From launch to the barbell bench press's detail screen, through Library.
    func openBenchDetail(file: StaticString = #filePath, line: UInt = #line) {
        tabBars.buttons["Library"].tap()
        let search = librarySearch(file: file, line: line)
        search.tap()
        search.typeText("barbell bench press")
        let row = buttons["library.row.0025"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no bench press", file: file, line: line)
        row.tap()
        XCTAssertTrue(staticTexts["detail.title"].waitForExistence(timeout: 5), file: file, line: line)
    }
}

extension XCUIElement {
    /// Drags sideways at the element's middle height, between two shares of its width. Fast and without a stop at the
    /// end: a drag that stops halfway makes the system's swipe back spring back, and would prove nothing about it.
    func drag(from start: CGFloat, to end: CGFloat) {
        coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5)),
                   withVelocity: .fast, thenHoldForDuration: 0)
    }
}
