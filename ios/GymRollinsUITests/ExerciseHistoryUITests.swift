import XCTest

/// Exercise history's History | Trends | Records switch and the metric chips on Trends.
final class ExerciseHistoryUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func openBenchHistory(_ app: XCUIApplication) {
        app.tabBars.buttons["Body"].tap()
        app.openBodySection("Strength")
        let lift = app.buttons["body.lift.0025"]
        XCTAssertTrue(lift.waitForExistence(timeout: 5))
        lift.tap()
        XCTAssertTrue(app.segmentedControls["history.section"].waitForExistence(timeout: 5))
    }

    /// The sample profile is in pounds: the Volume stat reads in lb, and the chip picked is kept across launches.
    func testTrendsSwitchShowsVolumeInPounds() {
        var app = XCUIApplication.launchReady(["-seedHistory", "-diskStore", "-resetStore"])
        openBenchHistory(app)
        app.segmentedControls["history.section"].buttons["Trends"].tap()
        let volume = app.buttons["history.metric.volume"]
        XCTAssertTrue(volume.waitForExistence(timeout: 5))
        volume.tap()
        let last = app.descendants(matching: .any)["history.stat.last"]
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertTrue(last.label.hasSuffix("lb"), last.label)

        app.terminate()
        app = XCUIApplication.launchReady(["-seedHistory", "-diskStore", "-resetStore"])
        openBenchHistory(app)
        app.segmentedControls["history.section"].buttons["Trends"].tap()
        let kept = app.buttons["history.metric.volume"]
        XCTAssertTrue(kept.waitForExistence(timeout: 5))
        XCTAssertTrue(kept.isSelected, "the metric picked is kept across launches")
        XCTAssertTrue(app.descendants(matching: .any)["history.stat.last"].label.hasSuffix("lb"))
    }
}

extension ExerciseHistoryUITests {
    /// Records lists the top records and the best weight per rep target; a row opens its workout.
    func testRecordsSectionListsBestWeightByReps() {
        let app = XCUIApplication.launchReady(["-seedHistory", "-diskStore", "-resetStore"])
        openBenchHistory(app)
        app.segmentedControls["history.section"].buttons["Records"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["records.top.e1RM"].waitForExistence(timeout: 5))
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'records.reps.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.staticTexts["detail.headline"].waitForExistence(timeout: 5))
    }
}
