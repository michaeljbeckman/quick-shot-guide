import XCTest

/// Drives apps with known taps while the simulator screen is recorded from outside
/// (`xcrun simctl io recordVideo`), so Quick Shot Guide's tap finding can be measured against the truth.
/// Each action is printed as `ACT <epoch seconds> <kind> <minX> <minY> <maxX> <maxY> <name>` in unit space
/// of the screen; kind is tap, scroll, swipeback or type (the last three should get no circle).
final class TapRecordingTests: XCTestCase {
    private var screen = CGRect.zero

    private func log(_ kind: String, _ f: CGRect, _ name: String) {
        let w = screen.width, h = screen.height
        print(String(format: "ACT %.3f %@ %.4f %.4f %.4f %.4f %@", Date().timeIntervalSince1970, kind,
                     f.minX / w, f.minY / h, f.maxX / w, f.maxY / h, name))
    }

    @MainActor private func tap(_ e: XCUIElement, _ name: String, wait: UInt32 = 3) {
        guard e.waitForExistence(timeout: 5), e.isHittable else { print("ACTMISS \(name)"); return }
        log("tap", e.frame, name)
        e.tap()
        sleep(wait)
    }

    @MainActor private func start(_ bundle: String) -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: bundle)
        app.terminate()
        app.launch()
        screen = app.windows.firstMatch.frame
        sleep(3)
        return app
    }

    @MainActor private func back(_ app: XCUIApplication) {
        tap(app.navigationBars.buttons.element(boundBy: 0), "Back")
    }

    @MainActor func testSettingsTaps() throws {
        let s = start("com.apple.Preferences")
        for name in ["General", "About"] { tap(s.staticTexts[name].firstMatch, name) }
        back(s); tap(s.staticTexts["Keyboard"].firstMatch, "Keyboard"); back(s); back(s)
        tap(s.staticTexts["Accessibility"].firstMatch, "Accessibility")
        tap(s.staticTexts["Display & Text Size"].firstMatch, "Display & Text Size"); back(s); back(s)
    }

    @MainActor func testSettingsScrollAndSwitch() throws {
        let s = start("com.apple.Preferences")
        log("scroll", .zero, "swipe up"); s.swipeUp(); sleep(3)
        tap(s.staticTexts["Privacy & Security"].firstMatch, "Privacy & Security")
        tap(s.staticTexts["Location Services"].firstMatch, "Location Services"); back(s)
        log("swipeback", .zero, "edge swipe back")
        let start = s.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: s.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        sleep(3)
        log("scroll", .zero, "swipe down"); s.swipeDown(); sleep(3)
    }

    @MainActor func testFiles() throws {
        let f = start("com.apple.DocumentsApp")
        tap(f.tabBars.buttons.element(boundBy: f.tabBars.buttons.count - 1), "last tab")
        tap(f.tabBars.buttons.element(boundBy: 0), "first tab")
        tap(f.tabBars.buttons.element(boundBy: f.tabBars.buttons.count - 1), "last tab")
        tap(f.cells.element(boundBy: 0), "first cell"); back(f)
    }

    @MainActor func testReminders() throws {
        let r = start("com.apple.reminders")
        if r.buttons["Continue"].exists { r.buttons["Continue"].tap(); sleep(2) }
        tap(r.cells.element(boundBy: 0), "first list"); back(r)
        tap(r.buttons["Add List"].firstMatch, "Add List")
        log("type", .zero, "typing"); r.typeText("Trip"); sleep(2)
        tap(r.buttons["Cancel"].firstMatch, "Cancel")
    }

    @MainActor func testPhotos() throws {
        let p = start("com.apple.mobileslideshow")
        tap(p.images.element(boundBy: 0), "first photo")
        log("scroll", .zero, "swipe left"); p.swipeLeft(); sleep(3)
        back(p)
    }

    @MainActor func testSafari() throws {
        let s = start("com.apple.mobilesafari")
        let field = s.textFields.firstMatch.exists ? s.textFields.firstMatch : s.buttons["Address"].firstMatch
        tap(field, "address bar")
        log("type", .zero, "typing"); s.typeText("example"); sleep(2)
        tap(s.buttons["Cancel"].firstMatch, "Cancel")
    }

    @MainActor func testQuickShotGuide() throws {
        let m = XCUIApplication()
        m.launchArguments = ["-demo", "home"]
        m.launch()
        screen = m.windows.firstMatch.frame
        sleep(4)
        tap(m.buttons["Capture from Anywhere"].firstMatch, "Capture from Anywhere")
        tap(m.buttons["Done"].firstMatch, "Done")
        tap(m.cells.element(boundBy: 0), "first guide"); back(m)
    }
}
