import XCTest

/// Photographs the reminder in every form on the Simulator. Used only by reminder-check.yml, never part of the app.
final class ReminderShots: XCTestCase {
    private let logo = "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"
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    private func shoot(_ name: String) throws {
        let folder = ProcessInfo.processInfo.environment["SHOTS_DIR"] ?? "/tmp"
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }

    private func show(seconds: Int, colors: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-violaDemoReminder", "\(seconds)", logo, colors]
        app.launch()
        sleep(6)
        XCUIDevice.shared.press(.home)
        sleep(3)
    }

    /// Several pictures: slow Macs need long for the animation, and the view closes again by itself.
    private func expand(_ name: String) throws {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).press(forDuration: 1.5)
        for part in ["a", "b", "c", "d"] {
            sleep(2)
            try shoot("\(name)-\(part)")
        }
    }

    private func lock() {
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        sleep(5)
        XCUIDevice.shared.press(.home)
        sleep(4)
    }

    func testUpcoming() throws {
        show(seconds: 4_530, colors: "28ABE0,EDD638,101010,48B7E4")
        try shoot("1-compact")
        try expand("2-expanded")
        XCUIDevice.shared.press(.home)
        sleep(1)
        lock()
        try shoot("3-lock-a")
        XCUIDevice.shared.press(.home)   // wakes the screen if the first press did not
        sleep(4)
        try shoot("3-lock-b")
    }

    /// Nobody tells the phone anything here: at the due time it must turn to "overdue" by itself.
    func testTurnsOverdueAlone() throws {
        show(seconds: 25, colors: "DF1111,7D0A0A,FFFFFF,F08080")
        sleep(25)
        try shoot("4-overdue-first-seconds")
        sleep(75)
        try shoot("5-overdue-compact")
        try expand("6-overdue-expanded")
        XCUIDevice.shared.press(.home)
        sleep(1)
        lock()
        try shoot("7-overdue-lock-a")
        XCUIDevice.shared.press(.home)   // wakes the screen if the first press did not
        sleep(4)
        try shoot("7-overdue-lock-b")
    }
}
