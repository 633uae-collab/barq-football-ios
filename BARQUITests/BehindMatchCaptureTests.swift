import XCTest

final class BehindMatchCaptureTests: XCTestCase {
    func testCaptureClosedAndOpen() throws {
        continueAfterFailure = false
        let app = XCUIApplication.fotiq()
        let club: [[String: Any]] = [["id": 55, "name": "Brentford", "logo": "https://media.api-sports.io/football/teams/55.png"]]
        let data = try JSONSerialization.data(withJSONObject: club)
        let fav = "<" + data.map { String(format: "%02x", $0) }.joined() + ">"
        app.launchArguments = ["-lang", "ar", "-apiOverride", "https://127.0.0.1:8443", "-favTeams", fav, "-favLeagues", "<5b33395d>"]
        app.launch()
        let game = app.descendants(matching: .any)["hero-page-1557489"].firstMatch
        if game.waitForExistence(timeout: 55) {
            game.tap()
        } else {
            app.terminate()
            app.launchArguments += ["-screen", "match", "-id", "1557489"]
            app.launch()
        }
        let toggle = app.buttons["behind-match-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 35), app.debugDescription)
        let folder = URL(fileURLWithPath: "/tmp/fotiq-native-story", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Thread.sleep(forTimeInterval: 1.5)
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("FOTIQ-Behind-Match-Closed.png"))
        toggle.tap()
        let line = app.staticTexts["behind-match-line-2"]
        XCTAssertTrue(line.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.staticTexts["behind-match-line-0"].label.contains("تياغو"))
        Thread.sleep(forTimeInterval: 3)
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("FOTIQ-Behind-Match-Open.png"))
        let bounds = [toggle.frame, app.staticTexts["behind-match-line-0"].frame, app.staticTexts["behind-match-line-1"].frame, line.frame]
        let rects = bounds.map { [$0.minX, $0.minY, $0.width, $0.height] }
        let audit = try JSONSerialization.data(withJSONObject: ["screenWidth": app.frame.width, "rects": rects])
        try audit.write(to: folder.appendingPathComponent("bounds.json"))
        toggle.tap()
        XCTAssertTrue(line.waitForNonExistence(timeout: 8))
    }
}
