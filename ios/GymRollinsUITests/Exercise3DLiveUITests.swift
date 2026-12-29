import XCTest

/// The real 3D files and player inside the exercise screen, whose gestures depend on UIKit's own scrolling and swipe
/// back. Needs the network, so it runs only with `TEST_RUNNER_LIVE_3D=1`: about 3 MB for the bench press the first time,
/// and the app also fetches the planned week's other 3D exercises. Colours and movement can't be asserted here: look at
/// the attached screenshots.
@MainActor
final class Exercise3DLiveUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["LIVE_3D"] == "1" else {
            throw XCTSkip("LIVE_3D isn't set; this test downloads the real 3D files")
        }
    }

    private func openBench() -> (app: XCUIApplication, body: XCUIElement) {
        let app = XCUIApplication.launchReady(["-uiTestingPhotos", "-uiTesting3DLive"])
        app.openBenchDetail()
        let body = app.images["exercise.3d"]
        XCTAssertTrue(body.waitForExistence(timeout: 90), "3D never became ready")
        XCTAssertEqual(body.frame.width / body.frame.height, 10 / 9, accuracy: 0.02)
        return (app, body)
    }

    private func capture(_ name: String, after seconds: TimeInterval = 1.5) {
        Thread.sleep(forTimeInterval: seconds)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testDragsTurnTheBodyScrollThePageAndChangeSide() {
        let (app, body) = openBench()
        let title = app.staticTexts["detail.title"]
        capture("3d")

        // To the right, as the system's swipe back would go.
        body.drag(from: 0.1, to: 0.95)
        XCTAssertTrue(title.exists)
        XCTAssertTrue(body.exists)
        capture("turned")

        // Up on the body: the page scrolls.
        let before = title.frame.minY
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            .press(forDuration: 0.05, thenDragTo: body.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)),
                   withVelocity: .default, thenHoldForDuration: 0.1)
        XCTAssertLessThan(title.frame.minY, before - 50)
        capture("scrolled")
        app.swipeDown()

        // From the strip at the card's right edge.
        body.drag(from: 0.96, to: 0.4)
        XCTAssertTrue(app.images["exercise.photo"].waitForExistence(timeout: 5))
        XCTAssertTrue(body.waitForNonExistence(timeout: 5))
        capture("photos")
        app.images["exercise.photo"].drag(from: 0.1, to: 0.95)
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        XCTAssertTrue(title.exists)

        // The swipe from the screen's own edge still goes back.
        let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.35))
        edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 330, dy: 0)))
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["library.row.0025"].waitForExistence(timeout: 5))
    }

    func testPinchingPausingAndChoosingAMistake() {
        let (app, body) = openBench()
        let frame = body.frame
        body.pinch(withScale: 2, velocity: 2)
        XCTAssertEqual(body.frame, frame, "a pinch zooms the body, not the page")
        XCTAssertTrue(app.staticTexts["detail.title"].exists)
        capture("pinched")

        let playPause = app.buttons["exercise.3d.playPause"]
        if playPause.label == "Play" { playPause.tap() }
        playPause.tap()
        XCTAssertEqual(playPause.label, "Play")
        capture("paused")
        capture("paused, a second later", after: 1)
        playPause.tap()

        // The two screenshots show the same pose: the movement waits under the note.
        app.buttons["exercise.3d.aiBadge"].tap()
        let note = app.alerts["AI-generated 3D"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        capture("under the note")
        capture("under the note, a second later", after: 1)
        note.buttons["OK"].tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
        capture("playing again")

        app.buttons["exercise.3d.form.flare"].tap()
        XCTAssertEqual(body.label, "Barbell Bench Press, Mistake: Elbows flare out")
        capture("mistake", after: 2)
        app.buttons["exercise.3d.form.right"].tap()
        XCTAssertEqual(body.label, "Barbell Bench Press, Right form")
        capture("right form again", after: 2)
    }

    /// Asserts only that the page springs back. Look at the screenshots for the slow rotation: it goes on after a
    /// scroll that starts on the body, and stops once the user turns the body.
    func testAPullOnTheBodySpringsThePageBack() {
        let (_, body) = openBench()
        let top = body.frame.minY
        // Pulled down at the top of the page, so it springs back to where it was.
        body.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: body.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(body.frame.minY, top, accuracy: 1)
        capture("after a scroll")
        capture("after a scroll, still turning", after: 8)
        body.drag(from: 0.4, to: 0.6)
        capture("after a turn")
        capture("after a turn, staying", after: 8)
    }
}
