import XCTest

final class NavigationUITests: XCTestCase {
    @MainActor
    func testSharedTabsAndSelection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NavigationFixture", "-AppleLanguages", "(id)", "-AppleLocale", "id_ID"]
        app.launch()
        let tabs = app.tabBars.firstMatch
        let library = tabs.buttons["Galeri"]
        let collections = tabs.buttons["Koleksi"]
        let transfer = tabs.buttons["Transfer"]
        let files = tabs.buttons["File"]
        XCTAssertTrue(library.waitForExistence(timeout: 12))
        XCTAssertTrue(library.isSelected)
        XCTAssertTrue(app.staticTexts["Perpustakaan"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Pilih"].waitForExistence(timeout: 4))
        app.swipeUp()
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Perpustakaan"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        for destination in [transfer, files, collections, library] {
            XCTAssertTrue(destination.waitForExistence(timeout: 6))
            destination.tap()
            XCTAssertTrue(destination.isSelected)
            for button in [library, collections, files, transfer] {
                XCTAssertTrue(button.exists)
            }
        }
        app.buttons["Pilih"].tap()
        let all = app.buttons["Pilih Semua"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        XCTAssertTrue(app.buttons["Kosongkan"].waitForExistence(timeout: 5))
        app.buttons["Batal"].tap()
        XCTAssertTrue(transfer.waitForExistence(timeout: 5))
        transfer.tap()
        XCTAssertTrue(app.navigationBars["Transfer"].waitForExistence(timeout: 5))
        app.buttons["Pengaturan"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Pengaturan"].waitForExistence(timeout: 5))
        let toggle = app.switches["backup.separate"].firstMatch
        let enable = app.buttons["backup.enable"].firstMatch
        for _ in 0..<6 {
            if toggle.exists && enable.exists && toggle.isHittable && enable.isHittable { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(enable.isEnabled)
        XCTAssertFalse(app.secureTextFields["backup.key"].exists)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(app.secureTextFields["backup.key"].waitForExistence(timeout: 5))
        XCTAssertFalse(enable.isEnabled)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(enable.isEnabled)
        library.tap()
        XCTAssertTrue(app.staticTexts["Perpustakaan"].waitForExistence(timeout: 5))
    }
}
