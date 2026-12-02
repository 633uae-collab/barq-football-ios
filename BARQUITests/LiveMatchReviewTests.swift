import XCTest

final class LiveMatchReviewTests: XCTestCase {
    private func open(_ id: Int) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-screen", "match", "-id", String(id), "-lang", "ar",
                               "-apiOverride", "https://127.0.0.1:8443/review"]
        app.launch()
        XCTAssertTrue(app.buttons["match-tab-details"].waitForExistence(timeout: 40))
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Review-" + name
        image.lifetime = .keepAlways
        add(image)
    }

    func testGoalAssistAndMissedPenalty() {
        let app = open(1490586)
        let clock = app.descendants(matching: .any)["match-live-clock"].firstMatch
        XCTAssertTrue(clock.exists)
        XCTAssertFalse(app.buttons["match-vote-home"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["match-footprint"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["مجريات"].exists)
        let first = clock.label
        let tick = NSPredicate { _, _ in clock.label != first }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: tick, object: clock)], timeout: 8), .completed)
        shot(app, "01-live")
    }

    func testScoredPenalty() {
        let app = open(1559185)
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tl-goal|22|'")).firstMatch
        for _ in 0..<8 where !row.isHittable || row.frame.midY > app.frame.height * 0.8 {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(row.isHittable)
        shot(app, "02-penalty")
    }

    func testPlayOpensPublishedEvent() {
        let app = open(4_401_882_794)
        let play = app.descendants(matching: .any)["event-clip-83-0"].firstMatch
        for _ in 0..<6 where !play.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(play.isHittable)
        XCTAssertFalse(app.descendants(matching: .any)["event-clip-50-0"].firstMatch.exists)
        shot(app, "16-event-play")
        play.tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15))
    }

    func testBreakAndAddedTime() {
        let app = open(1647438)
        XCTAssertEqual(app.staticTexts["match-live-clock"].label, "استراحة")
        shot(app, "03-break")
    }

    func testPlayerSections() {
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-startTab","search","-lang","ar","-apiOverride","https://127.0.0.1:8443/review"]
        app.launch()
        let search = app.searchFields.firstMatch
        if search.waitForExistence(timeout: 20) {
            search.tap()
            search.typeText("Havertz")
            let result = app.buttons.containing(.staticText, identifier:"Kai Havertz").firstMatch
            if result.waitForExistence(timeout: 10) { result.tap() }
            else if app.staticTexts["Kai Havertz"].firstMatch.exists { app.staticTexts["Kai Havertz"].firstMatch.tap() }
        }
        if !app.staticTexts["player-profile-name"].waitForExistence(timeout: 8) {
            app.terminate()
            app.launchArguments = ["-screen","player","-id","4000231182","-lang","ar","-apiOverride","https://127.0.0.1:8443/review"]
            app.launch()
        }
        XCTAssertTrue(app.staticTexts["player-profile-name"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["المعلومات الشخصية"].waitForExistence(timeout: 15))
        sleep(3)
        shot(app, "09-overview")
        let positions = app.staticTexts["مراكز اللاعب"].firstMatch
        for _ in 0..<4 where !positions.isHittable { app.swipeUp(velocity:.slow) }
        if positions.isHittable {
            app.swipeUp(velocity:.slow)
            shot(app, "15-positions")
        }
        for (n, key) in ["stats","matches","career","honours","news"].enumerated() {
            let button = app.buttons["player-tab-" + key]
            for _ in 0..<5 where !button.isHittable {
                app.scrollViews.containing(.button, identifier: "player-tab-overview").firstMatch.swipeRight()
            }
            XCTAssertTrue(button.isHittable)
            button.tap()
            let text = ["المشاركات","Borussia Dortmund","Chelsea","UEFA Champions League","هدف أمام Manchester City"][n]
            let ready = key == "matches" ? app.buttons["player-game-4401915295"].firstMatch : app.staticTexts[text].firstMatch
            XCTAssertTrue(ready.waitForExistence(timeout: 15))
            sleep(n == 3 ? 5 : 2)
            shot(app, "\(10 + n)-" + key)
        }
    }

    func testHomeLineup() { lineup(away: false) }
    func testAwayLineup() { lineup(away: true) }

    private func lineup(away: Bool) {
        let app = open(1557453)
        app.buttons["match-tab-lineups"].tap()
        let name = away ? "Arsenal" : "Liverpool"
        app.segmentedControls.buttons[name].tap()
        let coach = app.staticTexts["lineup-coach-name"]
        let player = app.descendants(matching: .any)[away ? "lineup-player-19465" : "lineup-player-280"].firstMatch
        XCTAssertTrue(player.waitForExistence(timeout: 15))
        let scroll = app.scrollViews.firstMatch
        let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.66))
        let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.43))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
        sleep(3)
        shot(app, away ? "06-away-pitch" : "04-home-pitch")
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(coach.isHittable)
        sleep(2)
        shot(app, away ? "07-away-bench" : "05-home-bench")
        if away {
            app.descendants(matching: .any)["lineup-sub-47315"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts["player-profile-name"].waitForExistence(timeout: 15))
            XCTAssertEqual(app.staticTexts["player-profile-name"].label, "Martín Zubimendi")
            shot(app, "08-player")
        }
    }
}
