import XCTest

/// Uses the real iPhone photo library on the Simulator. Part of launch-check.yml, never of the app.
final class PickerCheck: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-violaPickerCheck"]
        app.launch()
    }

    private func shoot(_ name: String) {
        let folder = ProcessInfo.processInfo.environment["SHOTS_DIR"] ?? "/tmp"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/picker-\(name).png"))
    }

    private func items(_ start: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start))
    }

    private func waitForLibrary(_ name: String) {
        let found = items("Photo, ").firstMatch.waitForExistence(timeout: 90)
        shoot(name)
        XCTAssertTrue(found, "The photo library did not open:\n\(app.debugDescription)")
    }

    private func result() -> String {
        let label = app.staticTexts["pickResult"]
        let done = NSPredicate(format: "label BEGINSWITH 'done' OR label BEGINSWITH 'error'")
        let waiting = XCTNSPredicateExpectation(predicate: done, object: label)
        XCTAssertEqual(XCTWaiter().wait(for: [waiting], timeout: 90), .completed, app.debugDescription)
        print("PICKER_RESULT \(name): \(label.label)")
        return label.label
    }

    func testChosenPhotosAndVideoReachThePage() {
        waitForLibrary("library")
        let video = items("Video, ").firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 10), app.debugDescription)
        video.tap()
        let photos = items("Photo, ").allElementsBoundByIndex.filter { $0.isHittable }
        XCTAssertGreaterThan(photos.count, 1, app.debugDescription)
        photos[photos.count - 1].tap()
        photos[photos.count - 2].tap()
        shoot("chosen")
        let add = app.buttons.matching(NSPredicate(format: "label IN {'Add', 'Done'}")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), app.debugDescription)
        add.tap()
        let text = result()
        shoot("result")
        XCTAssertTrue(text.hasPrefix("done 3 [ok] "), text)
        XCTAssertTrue(text.contains(" video/"), text)
        XCTAssertFalse(text.lowercased().contains("heic"), text)
    }

    func testCancel() {
        waitForLibrary("cancel")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(result().hasPrefix("done 0 [ok]"))
    }

    func testPulledDown() {
        waitForLibrary("pull")
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09))
        from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(result().hasPrefix("done 0 [ok]"))
    }
}
