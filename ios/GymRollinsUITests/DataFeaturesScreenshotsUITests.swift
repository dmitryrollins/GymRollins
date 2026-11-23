import XCTest

/// Captures the data-features screens (exercise history Trends for each metric, Records, the Library detail, the
/// workout summary with records, Body › Weight after a weigh-in) from the app's mock-data seeds (nothing real is
/// read), each at the default text size and at one accessibility size. Skipped unless
/// `DATA_FEATURES_SCREENSHOTS_DIR` is set, so the normal suite is unaffected. Run it by hand:
/// `TEST_RUNNER_DATA_FEATURES_SCREENSHOTS_DIR=/some/dir xcodebuild test … -only-testing:GymRollinsUITests/DataFeaturesScreenshotsUITests`.
/// Files are `<screen>-default.png` and `<screen>-ax.png`.
@MainActor
final class DataFeaturesScreenshotsUITests: XCTestCase {
    nonisolated private static var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["DATA_FEATURES_SCREENSHOTS_DIR"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// The text sizes every screen is shot at: the default, and an accessibility size.
    private static let sizes: [(suffix: String, category: String?)] = [
        ("default", nil), ("ax", "UICTContentSizeCategoryAccessibilityXL"),
    ]

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard Self.outputDirectory != nil else {
            throw XCTSkip("DATA_FEATURES_SCREENSHOTS_DIR isn't set; this test only runs when capturing screenshots")
        }
    }

    // MARK: Helpers

    private func launch(_ category: String?, _ extra: [String] = ["-seedHistory"]) -> XCUIApplication {
        let app = XCUIApplication()
        let size = category.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? []
        app.launchArguments = ["-uiTesting", "-fixedNow", XCUIApplication.fixedNow] + extra + size
        app.launchReady(firstElement: app.buttons["today.start"])
        return app
    }

    private func capture(_ name: String, _ suffix: String) throws {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "\(name)-\(suffix)"
        attachment.lifetime = .keepAlways
        add(attachment)
        let directory = try XCTUnwrap(Self.outputDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try shot.pngRepresentation.write(to: directory.appendingPathComponent("\(name)-\(suffix).png"))
    }

    /// Lets animations (sheets, chart drawing) finish before the capture.
    private func settle(_ seconds: TimeInterval = 1.2) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func openBenchHistory(_ app: XCUIApplication) {
        app.tabBars.buttons["Body"].tap()
        app.openBodySection("Strength")
        let lift = app.buttons["body.lift.0025"]
        XCTAssertTrue(lift.waitForExistence(timeout: 5))
        lift.tap()
        XCTAssertTrue(app.segmentedControls["history.section"].waitForExistence(timeout: 5))
    }

    /// Drags the page up until the whole element sits above the tab bar, so a chart's x axis isn't cropped.
    private func scrollWhole(_ app: XCUIApplication, _ id: String) {
        let element = app.descendants(matching: .any)[id]
        XCTAssertTrue(element.waitForExistence(timeout: 5), id)
        let tabBar = app.tabBars.firstMatch
        let limit = tabBar.exists ? tabBar.frame.minY : app.windows.firstMatch.frame.maxY
        for _ in 0..<8 where element.frame.maxY > limit - 40 {
            app.swipeUp(velocity: .slow)
        }
    }

    // MARK: Screens

    func test01TrendsEachMetric() throws {
        for (suffix, category) in Self.sizes {
            let app = launch(category)
            openBenchHistory(app)
            app.segmentedControls["history.section"].buttons["Trends"].tap()
            for metric in ["e1RM", "weight", "volume", "reps"] {
                let chip = app.buttons["history.metric.\(metric)"]
                XCTAssertTrue(chip.waitForExistence(timeout: 5), metric)
                chip.tap()
                if category != nil { scrollWhole(app, "history.chart") } // the long page: the chart is below the fold
                settle()
                try capture("01-trends-\(metric)", suffix)
            }
            app.terminate()
        }
    }

    func test02Records() throws {
        for (suffix, category) in Self.sizes {
            let app = launch(category)
            openBenchHistory(app)
            app.segmentedControls["history.section"].buttons["Records"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["records.top.e1RM"].waitForExistence(timeout: 5))
            if category != nil { app.swipeUp() }
            settle()
            try capture("02-records", suffix)
            app.terminate()
        }
    }

    func test03LibraryDetail() throws {
        for (suffix, category) in Self.sizes {
            let app = launch(category)
            app.tabBars.buttons["Library"].tap()
            let search = app.librarySearch()
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
            search.typeText("barbell bench press")
            let row = app.buttons["library.row.0025"]
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.tap()
            XCTAssertTrue(app.buttons["detail.historyRow"].waitForExistence(timeout: 5))
            settle()
            try capture("03-library-detail", suffix)
            app.terminate()
        }
    }

    /// A workout that beats the seeded bench history, so the summary lists its records.
    func test04SummaryWithRecords() throws {
        for (suffix, category) in Self.sizes {
            let app = launch(category)
            app.startWorkout()
            app.openExercise("0025")
            for index in 2...4 {
                app.textFields["logging.set.\(index).reps"].clearAndType("10")
            }
            app.dismissKeyboardIfPresent()
            app.buttons["logging.logAll"].tapCenter()
            app.openNextExercise()
            app.backToOverview()
            app.buttons["workout.finish"].tapCenter()
            XCTAssertTrue(app.buttons["finish.discardEmpty"].waitForExistence(timeout: 3))
            app.buttons["finish.discardEmpty"].tap()
            XCTAssertTrue(app.buttons["summary.record.0"].waitForExistence(timeout: 5))
            settle()
            try capture("04-summary-records", suffix)
            app.terminate()
        }
    }

    /// Body › Weight after a weigh-in of a sample value.
    func test05BodyWeightAfterWeighIn() throws {
        for (suffix, category) in Self.sizes {
            let app = launch(category, ["-seedHistory", "-seedBodyweight"])
            app.tabBars.buttons["Body"].tap()
            app.openBodySection("Weight")
            app.buttons["body.addWeighIn"].tapCenter()
            let value = app.textFields["weighin.value"]
            XCTAssertTrue(value.waitForExistence(timeout: 5))
            // Select All is flaky here, so delete the prefilled digits one by one.
            value.clearAndType("181.4")
            XCTAssertEqual(value.value as? String, "181.4", "the field must hold exactly the typed weight")
            app.dismissKeyboardIfPresent()
            // At an accessibility size the sheet is taller than the screen: scroll Save into view first.
            for _ in 0..<6 where !app.buttons["weighin.save"].isHittable { app.swipeUp() }
            app.buttons["weighin.save"].tapCenter()
            // The sheet closes, and the new value shows on Body › Weight (the seeded rows behind it don't count).
            XCTAssertTrue(app.textFields["weighin.value"].waitForNonExistence(timeout: 5))
            let shown = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '181.4'")).firstMatch
            XCTAssertTrue(shown.waitForExistence(timeout: 5), "the saved weight shows on Body")
            settle()
            try capture("05-body-weight", suffix)
            app.terminate()
        }
    }
}
