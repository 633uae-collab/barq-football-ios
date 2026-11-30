import XCTest
import UIKit

final class PremiumExperienceUITests: XCTestCase {
    func testAnalystEmblemStaysInComposer() {
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-lang", "en", "-startTab", "ai", "-apiOverride", "https://127.0.0.1:9"]
        app.launch()
        let badge = app.descendants(matching: .any)["analyst-composer-emblem"].firstMatch
        XCTAssertTrue(badge.waitForExistence(timeout: 30))
        let send = app.buttons["analyst-send"]
        XCTAssertTrue(send.exists)
        XCTAssertLessThan(abs(badge.frame.midY - send.frame.midY), 12)
        XCTAssertFalse(app.descendants(matching: .any)["analyst-welcome-logo"].firstMatch.exists)
    }

    func testCoveredDestinationIsNotExposedToAccessibility() {
        continueAfterFailure = false
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-lang", "ar", "-startTab", "home", "-apiOverride", "https://127.0.0.1:9", "-splashHold", "start"]
        app.launch()
        defer { app.terminate() }
        let splash = app.descendants(matching: .any).matching(identifier: "splash").firstMatch
        XCTAssertTrue(splash.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["home-notifications"].exists, "Covered controls must not receive VoiceOver focus before reveal")
        XCTAssertFalse(app.tabBars.firstMatch.exists, "Covered tabs must not be exposed before reveal")
        XCTAssertFalse(app.buttons["ob-next"].exists)
    }

    func testFooterPhysicalPositionsAndMandatoryClubsResume() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["FOTIQ_UI_TEST"] = "1"
        let base = ["-lang", "ar", "-apiOverride", "https://127.0.0.1:9"]
        app.launchArguments = base + ["-resetOnboarding", "YES"]
        app.launch()
        func el(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
        XCTAssertTrue(el("ob-skip").waitForExistence(timeout: 30))
        XCTAssertLessThan(el("ob-skip").frame.midX, el("ob-next").frame.midX)
        XCTAssertFalse(el("ob-skip").isEnabled)
        XCTAssertFalse(el("ob-next").isEnabled)
        app.terminate()
        app.launchArguments = base
        app.launch()
        XCTAssertTrue(el("ob-club-40").waitForExistence(timeout: 30))
        XCTAssertFalse(el("ob-back").exists, "Relaunch must not bypass mandatory clubs")
        XCTAssertFalse(el("ob-next").isEnabled)
        el("ob-club-40").tap()
        XCTAssertTrue(el("ob-next").isEnabled)
        el("ob-next").tap()
        XCTAssertTrue(el("ob-back").waitForExistence(timeout: 15))
        XCTAssertLessThan(el("ob-skip").frame.midX, el("ob-next").frame.midX)
        el("ob-skip").tap()
        XCTAssertTrue(el("ob-start").waitForExistence(timeout: 10))
        XCTAssertLessThan(el("ob-skip").frame.midX, el("ob-start").frame.midX)
        let directory = URL(fileURLWithPath: "/tmp/fotiq-launch-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try app.screenshot().pngRepresentation.write(to: directory.appendingPathComponent("04-premium-footer.png"))
        el("ob-start").tap()
        XCTAssertTrue(el("home-notifications").waitForExistence(timeout: 20))
        XCTAssertTrue(app.tabBars.firstMatch.exists)
    }

    func testAnalystTabUsesTheAnimatedEmblem() throws {
        continueAfterFailure = false
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-lang", "ar", "-startTab", "ai", "-apiOverride", "https://127.0.0.1:9"]
        app.launch()

        let analyst = app.tabBars.buttons["المحلل"]
        XCTAssertTrue(analyst.waitForExistence(timeout: 30))
        XCTAssertTrue(analyst.isHittable)

        let directory = URL(fileURLWithPath: "/tmp/fotiq-launch-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let firstTab = analyst.screenshot().pngRepresentation
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent("05-analyst-tab-emblem-start.png"))
        sleep(2)
        let secondTab = analyst.screenshot().pngRepresentation
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: directory.appendingPathComponent("06-analyst-tab-emblem-rotated.png"))

        XCTAssertNotEqual(firstTab, secondTab, "The compact analyst emblem must keep rotating in the native tab bar")
        XCTAssertEqual(app.tabBars.buttons.count, 5, "The emblem must not change the approved tab-bar layout")
    }
    func testArabicAnalystIconRotatesOnHomeBeforeSelectingAnyTab() throws {
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-lang", "ar", "-apiOverride", "https://127.0.0.1:8443"]
        app.launch()
        let icon = app.tabBars.buttons["المحلل"]
        XCTAssertTrue(icon.waitForExistence(timeout: 30))
        sleep(3)
        let before = icon.screenshot().image
        sleep(2)
        let after = icon.screenshot().image
        // Crop away the tab title and bar edges. Compare decoded pixels, not PNG metadata.
        func centerPixels(_ image: UIImage) throws -> Data {
            let cg = try XCTUnwrap(image.cgImage)
            let w = cg.width, h = cg.height
            let crop = CGRect(x: w / 2 - h / 6, y: h / 4, width: h / 3, height: h / 3)
            let center = try XCTUnwrap(cg.cropping(to: crop))
            let space = CGColorSpaceCreateDeviceRGB()
            let context = try XCTUnwrap(CGContext(data: nil, width: center.width, height: center.height,
                bitsPerComponent: 8, bytesPerRow: center.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(center, in: CGRect(x: 0, y: 0, width: center.width, height: center.height))
            return Data(bytes: try XCTUnwrap(context.data), count: center.height * context.bytesPerRow)
        }
        XCTAssertNotEqual(try centerPixels(before), try centerPixels(after))
    }

    func testEnglishAnalystTabKeepsItsAnimatedEmblemAcrossTabs() throws {
        continueAfterFailure = false
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-lang", "en", "-apiOverride", "https://127.0.0.1:9"]
        app.launch()
        defer { app.terminate() }

        let bar = app.tabBars.firstMatch
        let analyst = bar.buttons["Analyst"]
        XCTAssertTrue(analyst.waitForExistence(timeout: 30))
        analyst.tap()
        XCTAssertTrue(app.buttons["analyst-new-chat"].waitForExistence(timeout: 10))
        let frames = URL(fileURLWithPath: "/tmp/fotiq-launch-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        func verifyMotion(_ context: String) throws {
            sleep(2)
            let first = analyst.screenshot().pngRepresentation
            try first.write(to: frames.appendingPathComponent("analyst-en-\(context)-first.png"))
            sleep(2)
            let second = analyst.screenshot().pngRepresentation
            try second.write(to: frames.appendingPathComponent("analyst-en-\(context)-second.png"))
            if first == second {
                for (label, data) in [("first", first), ("second", second)] {
                    let frame = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
                    frame.name = "Analyst-\(context)-\(label)"
                    frame.lifetime = .keepAlways
                    add(frame)
                }
                let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                screen.name = "Analyst tab layout-\(context)"
                screen.lifetime = .keepAlways
                add(screen)
            }
            XCTAssertNotEqual(first, second, "The native Analyst emblem must rotate: \(context)")
        }
        try verifyMotion("selected")
        bar.buttons["Favorites"].tap()
        try verifyMotion("unselected")
        XCTAssertEqual(bar.buttons.count, 5)
    }

    func testBackgroundResumeDoesNotRestartLaunchOrOnboarding() throws {
        continueAfterFailure = false
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-lang", "ar", "-startTab", "home", "-apiOverride", "https://127.0.0.1:9"]
        app.launch()
        XCTAssertTrue(app.buttons["home-notifications"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.otherElements["splash"].exists)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["home-notifications"].exists)
        XCTAssertFalse(app.otherElements["splash"].exists, "Background return must retain the active interface")
        XCTAssertFalse(app.staticTexts["ob-title"].exists)
        XCTAssertEqual(app.tabBars.buttons.count, 5)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["home-notifications"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["ob-title"].exists)
        XCTAssertEqual(app.tabBars.buttons.count, 5)
    }

    func testRealDynamicWelcomeCaptureWithoutSending() throws {
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-lang", "ar", "-startTab", "ai", "-apiOverride", "https://barq-football-ios.onrender.com"]
        app.launch()
        XCTAssertTrue(app.buttons["analyst-new-chat"].waitForExistence(timeout: 40))
        app.buttons["analyst-new-chat"].tap()
        XCTAssertTrue(app.staticTexts["analyst-welcome"].waitForExistence(timeout: 10))
        sleep(25)
        XCTAssertTrue(app.staticTexts["analyst-welcome"].exists)
        XCTAssertFalse(app.staticTexts["analyst-answer"].exists)
        XCTAssertFalse(app.buttons["analyst-send"].isEnabled)
        XCTAssertEqual(app.tabBars.buttons.count, 5)
        let directory = URL(fileURLWithPath: "/tmp/fotiq-launch-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try app.screenshot().pngRepresentation.write(to: directory.appendingPathComponent("07-real-dynamic-welcome.png"))
        try app.staticTexts["analyst-welcome"].label.write(to: directory.appendingPathComponent("welcome-observed.txt"), atomically: true, encoding: .utf8)
    }

}
