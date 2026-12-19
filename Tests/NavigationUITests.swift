import XCTest

final class NavigationUITests: XCTestCase {
    @MainActor
    func testWebPUploadAndRejectedSticker() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NavigationFixture", "-WebPFixture", "-AppleLanguages", "(id)", "-AppleLocale", "id_ID"]
        app.launch()
        let transfer = app.tabBars.buttons["Transfer"].firstMatch
        XCTAssertTrue(transfer.waitForExistence(timeout: 25))
        transfer.tap()
        let failure = app.staticTexts["Telegram menerima stiker. Berkas asli belum dicadangkan."].firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Coba lagi"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Jeda"].firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "WebP tanpa bukti dokumen"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testBackupAfterDate() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NavigationFixture", "-FilterFixture", "-AppleLanguages", "(id)", "-AppleLocale", "id_ID"]
        app.launch()
        let transfer = app.tabBars.buttons["Transfer"].firstMatch
        XCTAssertTrue(transfer.waitForExistence(timeout: 25))
        transfer.tap()
        let toggle = app.switches["auto.date.toggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        let edit = app.buttons["auto.date.edit"].firstMatch
        let switchPoint = CGVector(dx: 0.9, dy: 0.5)
        if edit.exists { toggle.coordinate(withNormalizedOffset: switchPoint).tap() }
        toggle.coordinate(withNormalizedOffset: switchPoint).tap()
        let apply = app.buttons["auto.date.apply"].firstMatch
        XCTAssertTrue(apply.waitForExistence(timeout: 15))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Batas tanggal cadangan"
        shot.lifetime = .keepAlways
        add(shot)
        apply.tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Filter tersimpan"].firstMatch.waitForExistence(timeout: 10))
        edit.tap()
        let cancel = app.buttons["auto.date.cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        toggle.coordinate(withNormalizedOffset: switchPoint).tap()
        XCTAssertTrue(edit.waitForNonExistence(timeout: 10))
    }

    @MainActor
    private func openRecovery(changedKey: Bool = false, scenario: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NavigationFixture", "-RecoveryFixture", "-AppleLanguages", "(id)", "-AppleLocale", "id_ID"]
        if changedKey { app.launchArguments.append("-ChangedRecoveryKey") }
        if let scenario { app.launchArguments.append(scenario) }
        app.launch()
        let transfer = app.tabBars.buttons["Transfer"].firstMatch
        XCTAssertTrue(transfer.waitForExistence(timeout: 25))
        transfer.tap()
        let settings = app.buttons["Pengaturan"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let recovery = app.buttons["backup.restore"].firstMatch
        XCTAssertTrue(recovery.waitForExistence(timeout: 10))
        recovery.tap()
        let pick = app.buttons["recovery.pick"].firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 10))
        XCTAssertTrue(pick.isEnabled)
        let channel = app.buttons["recovery.channel"].firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 10))
        channel.tap()
        return app
    }

    @MainActor
    func testRecoveryDifferentOwner() {
        let app = openRecovery(scenario: "-DifferentOwner")
        XCTAssertTrue(app.secureTextFields["recovery.ownerToken"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["recovery.commit"].firstMatch.exists)
        XCTAssertFalse(app.buttons["recovery.saved"].firstMatch.exists)
    }

    @MainActor
    func testRecoveryDifferentChannel() {
        let app = openRecovery(scenario: "-DifferentChannel")
        let error = app.descendants(matching: .any)["recovery.error"].firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["recovery.commit"].firstMatch.exists)
        XCTAssertFalse(app.secureTextFields["recovery.ownerToken"].firstMatch.exists)
    }

    @MainActor
    func testRecoveryFallsBackToOlderVersion() {
        let app = openRecovery(changedKey: true, scenario: "-OlderBackup")
        XCTAssertTrue(app.buttons["recovery.commit"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["CloudVault-99.cvbackup"].firstMatch.exists)
        XCTAssertFalse(app.buttons["recovery.saved"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["recovery.error"].firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Pemulihan versi sebelumnya"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testLocalRecoverySkipsBrokenJSONAndRanksByExportDate() {
        let app = openRecovery(scenario: "-LocalRecoveryFiles")
        XCTAssertTrue(app.buttons["recovery.commit"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["latest.json"].firstMatch.exists)
        XCTAssertFalse(app.buttons["recovery.saved"].firstMatch.exists)
    }

    @MainActor
    func testRecoveryKeyMismatch() {
        let app = openRecovery(changedKey: true)
        let saved = app.buttons["recovery.saved"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 15))
        XCTAssertTrue(saved.isEnabled)
        XCTAssertFalse(app.buttons["recovery.commit"].firstMatch.exists)
    }

    @MainActor
    func testRecoveryWithThumbnailPacks() {
        let app = openRecovery(scenario: "-PackPreview")
        XCTAssertTrue(app.switches["recovery.thumbnails"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["recovery.commit"].firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Pemulihan paket thumbnail"
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testRecoveryAfterReset() {
        let app = openRecovery()
        let pick = app.buttons["recovery.pick"].firstMatch
        XCTAssertTrue(app.buttons["recovery.commit"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["CloudVault-100.cvbackup"].firstMatch.exists)
        XCTAssertFalse(app.switches["recovery.thumbnails"].firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Pemulihan indeks"
        shot.lifetime = .keepAlways
        add(shot)
        pick.tap()
        XCTAssertTrue(pick.waitForNonExistence(timeout: 12) || !pick.isHittable)
    }

    @MainActor
    func testLivePhotoLoadingStyles() {
        continueAfterFailure = false
        for legacy in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-NavigationFixture", "-SlowMediaFixture", "-AppleLanguages", "(id)",
                                   "-AppleLocale", "id_ID", "-media.loadingStyle", legacy ? "legacy" : "compact"]
            app.launchEnvironment["TEST_MOTION"] = MotionFixture.movie.base64EncodedString()
            app.launch()
            let cell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Pemulihan.jpg")).firstMatch
            XCTAssertTrue(cell.waitForExistence(timeout: 18))
            cell.tap()
            let ring = app.buttons["media.loading.download"].firstMatch
            let cancel = app.buttons["Batal unduh"].firstMatch
            if legacy {
                XCTAssertTrue(cancel.waitForExistence(timeout: 12))
                XCTAssertFalse(ring.exists)
            } else {
                XCTAssertTrue(ring.waitForExistence(timeout: 12))
                XCTAssertFalse(cancel.exists)
            }
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = legacy ? "Unduhan Legacy" : "Unduhan Ringkas"
            shot.lifetime = .keepAlways
            add(shot)
            if !legacy { ring.tap() }
            XCTAssertTrue(cancel.waitForExistence(timeout: 8))
            cancel.tap()
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 10))
            XCTAssertTrue(app.buttons["Muat dari Telegram"].firstMatch.waitForExistence(timeout: 10))
            app.terminate()
        }
    }

    @MainActor
    func testStreamingBufferVisibility() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NavigationFixture", "-AppleLanguages", "(id)", "-AppleLocale", "id_ID"]
        app.launchEnvironment["TEST_STREAM"] = MotionFixture.movie.base64EncodedString()
        app.launch()
        let cell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Streaming.mp4")).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 15))
        cell.tap()
        let play = app.buttons["Putar streaming"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        play.tap()
        let toggle = app.buttons["stream.buffer.toggle"].firstMatch
        let panel = app.descendants(matching: .any)["stream.buffer.status"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertFalse(panel.exists)
        toggle.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["0:02"].firstMatch.waitForExistence(timeout: 15))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Buffer video"
        shot.lifetime = .keepAlways
        add(shot)
        toggle.tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(toggle.exists)
        toggle.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
    }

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
            XCTAssertTrue(destination.wait(for: \.isSelected, toEqual: true, timeout: 10))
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
        // The switch can be partially visible beneath the translucent navigation bar.
        if toggle.frame.midY < app.navigationBars["Pengaturan"].frame.maxY + 70 {
            let point = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.42))
            point.press(forDuration: 0.1, thenDragTo: point.withOffset(CGVector(dx: 0, dy: 160)),
                        withVelocity: .slow, thenHoldForDuration: 0.4)
        }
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

    @MainActor
    func testPhotoRecoveryWithoutOriginal() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-NavigationFixture", "-AppleLanguages", "(id)", "-AppleLocale", "id_ID"]
        app.launchEnvironment["TEST_MOTION"] = MotionFixture.movie.base64EncodedString()
        app.launch()
        let cell = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Pemulihan.jpg")).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 12))
        cell.tap()
        let motion = app.buttons["Putar video pasangan"].firstMatch
        XCTAssertTrue(motion.waitForExistence(timeout: 15))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Pemulihan tanpa foto asli"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["Info"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Apple iPhone 15"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Pemulihan.jpg"].exists)
        let info = XCTAttachment(screenshot: app.screenshot())
        info.name = "Info foto"
        info.lifetime = .keepAlways
        add(info)
        app.buttons["Selesai"].firstMatch.tap()
        app.buttons["Kembali"].firstMatch.tap()
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.tap()
        XCTAssertTrue(motion.waitForExistence(timeout: 12))
        let cached = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "Cache Telegram")).firstMatch
        XCTAssertTrue(cached.waitForExistence(timeout: 5))
        motion.tap()
        XCTAssertTrue(app.buttons["Maju 10 detik"].waitForExistence(timeout: 6))
    }
}
