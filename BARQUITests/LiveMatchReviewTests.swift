import XCTest
import Vision

final class LiveMatchReviewTests: XCTestCase {
    private func open(_ id: Int, language: String = "ar", endpoint: String = "https://127.0.0.1:8443/review") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-screen", "match", "-id", String(id), "-lang", language,
                               "-apiOverride", endpoint]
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
        let missed = app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH 'tl-goal|19|'")).firstMatch
        for _ in 0..<5 where !missed.isHittable { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(missed.isHittable)
        let goal = app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH 'tl-goal|34|'")).firstMatch
        XCTAssertTrue(goal.exists)
        shot(app,"01b-goal-assist-missed-penalty")
    }

    func testScoredPenalty() {
        let app = open(1559185)
        let decision = app.staticTexts["إلغاء تحويل البطاقة إلى حمراء"].firstMatch
        for _ in 0..<6 where !decision.isHittable { app.swipeUp(velocity:.slow) }
        XCTAssertTrue(decision.isHittable)
        shot(app,"02a-var")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tl-goal|22|'")).firstMatch
        for _ in 0..<8 where !row.isHittable || row.frame.midY > app.frame.height * 0.8 {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(row.isHittable)
        shot(app, "02-penalty")
    }

    func testBreakAndAddedTime() {
        let app = open(1647438)
        XCTAssertEqual(app.staticTexts["match-live-clock"].label, "استراحة")
        shot(app, "03-break")
    }

    func testVerifiedPortraitAndPublishedSeason() {
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-screen","player","-id","4000362150","-lang","ar","-apiOverride","https://127.0.0.1:8443/review"]
        app.launch()
        XCTAssertTrue(app.staticTexts["player-profile-name"].waitForExistence(timeout: 30))
        let credit = app.descendants(matching: .any)["player-portrait-credit-4000362150"].firstMatch
        XCTAssertTrue(credit.waitForExistence(timeout: 55))
        shot(app, "22-player-portrait")
        app.buttons["player-tab-stats"].tap()
        XCTAssertTrue(app.staticTexts["دقائق اللعب"].waitForExistence(timeout: 20))
        shot(app, "23-player-season")
    }

    func testPlayerSections() {
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-startTab","search","-lang","ar","-apiOverride","https://127.0.0.1:8443/review"]
        app.launch()
        let search = app.searchFields.firstMatch
        if search.waitForExistence(timeout: 20) {
            search.tap()
            search.typeText("Havertz")
            let result = app.buttons.containing(.staticText, identifier:"كاي هافرتز").firstMatch
            if result.waitForExistence(timeout: 10) { result.tap() }
            else if app.staticTexts["كاي هافرتز"].firstMatch.exists { app.staticTexts["كاي هافرتز"].firstMatch.tap() }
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
            let text = ["المشاركات","بوروسيا دورتموند","تشيلسي","دوري أبطال أوروبا","هدف أمام مانشستر سيتي"][n]
            let ready = key == "matches" ? app.buttons["player-game-4401915295"].firstMatch : app.staticTexts[text].firstMatch
            XCTAssertTrue(ready.waitForExistence(timeout: 15))
            sleep(n == 3 ? 5 : 2)
            shot(app, "\(10 + n)-" + key)
            if key == "stats" {
                let passing = app.staticTexts["دقة التمرير"].firstMatch
                for _ in 0..<5 where !passing.isHittable { app.swipeUp(velocity: .slow) }
                XCTAssertTrue(passing.isHittable)
                shot(app, "21-season-passing")
            }
        }
    }

    func testSwitchSettingsLanguageInPlace() throws {
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-screen","settings","-lang","ar"]
        app.launch()
        let picker = app.descendants(matching:.any)["settings-language"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout:20))
        picker.tap()
        app.buttons["English"].firstMatch.tap()
        let favorites = app.buttons["settings-edit-favorites"]
        let english = NSPredicate(format:"label CONTAINS[c] %@", "favorite")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:english,object:favorites)],timeout:8),.completed)
        // Accessibility labels can be correct even when UIKit mirrors the rendered rows.
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["en-US"]
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: image).perform([request])
        let words = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ").lowercased()
        XCTAssertTrue(words.contains("favorite") && words.contains("appearance"), "English settings rows must read left to right: \(words)")
        shot(app,"16-language-english")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout:8))
        picker.tap()
        let arabic = app.buttons.matching(NSPredicate(format:"label CONTAINS %@ OR label CONTAINS %@", "العربية","Arabic")).firstMatch
        XCTAssertTrue(arabic.waitForExistence(timeout:5))
        arabic.tap()
        XCTAssertTrue(app.navigationBars["الإعدادات"].waitForExistence(timeout:8))
        XCTAssertTrue(favorites.label.contains("المفضلة"))
        shot(app,"17-language-arabic")
    }

    func testReopenLineupWithEnglishNamesAndCachedPortrait() {
        let app = open(1557453)
        app.buttons["match-tab-lineups"].tap()
        let selector = "lineup-player-280"
        assertPlayerPhoto(app.descendants(matching: .any)[selector].firstMatch)
        app.terminate()
        let english = open(1557453, language: "en")
        english.buttons["match-tab-lineups"].tap()
        let player = english.descendants(matching: .any)[selector].firstMatch
        assertPlayerPhoto(player, language: "en")
        XCTAssertTrue(player.label.contains("Alisson"))
        english.swipeUp(velocity: .slow)
        let coach = english.staticTexts["lineup-coach-name"]
        for _ in 0..<3 where !coach.isHittable { english.swipeUp(velocity: .slow) }
        XCTAssertEqual(coach.label, "Andoni Iraola")
        shot(english, "24-english-lineup")
    }

    func testPublishedMatchTeamSheets() {
        let endpoint = "https://barq-football-ios.onrender.com"
        for away in [false, true] {
            let app = open(1557453, endpoint: endpoint)
            app.buttons["match-tab-lineups"].tap()
            let side = away ? "أرسنال" : "ليفربول"
            let team = app.segmentedControls.buttons[side]
            XCTAssertTrue(team.isHittable)
            team.tap()
            let starterIDs = away ? ["19465","4000196176"] : ["280","4000196876"]
            func person(_ prefix: String, _ ids: [String]) -> XCUIElement {
                app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", ids.map { prefix + $0 })).firstMatch
            }
            assertPlayerPhoto(person("lineup-player-", starterIDs))
            let scroll = app.scrollViews.firstMatch
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.66))
            let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.43))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
            shot(app, away ? "27-published-arsenal-pitch" : "25-published-liverpool-pitch")
            let coach = app.staticTexts["lineup-coach-name"]
            app.swipeUp(velocity: .slow)
            for _ in 0..<3 where !coach.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertEqual(coach.label, away ? "ميكيل أرتيتا" : "أندوني إيراولا")
            let photo = app.descendants(matching: .any)[away ? "portrait-pixels-coach-7248" : "portrait-pixels-coach-2108"].firstMatch
            XCTAssertTrue(photo.waitForExistence(timeout: 30))
            let subIDs = away ? ["47315","4000169532"] : ["452685","4000226177"]
            let sub = person("lineup-sub-", subIDs)
            for _ in 0..<4 where !sub.isHittable { app.swipeUp(velocity: .slow) }
            assertPlayerPhoto(sub)
            XCTAssertFalse(sub.label.components(separatedBy: .alphanumerics.inverted).contains("SUB"))
            shot(app, away ? "28-published-arsenal-bench" : "26-published-liverpool-bench")
            app.terminate()
        }
    }

    func testHomeLineup() { lineup(away: false) }
    func testAwayLineup() { lineup(away: true) }

    private func assertPlayerPhoto(_ control: XCUIElement, language: String = "ar") {
        let label = language == "ar" ? "صورة اللاعب" : "Player photo"
        let visible = NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", label, label)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: visible, object: control)], timeout: 35), .completed)
    }

    private func lineup(away: Bool) {
        let app = open(1557453)
        app.buttons["match-tab-lineups"].tap()
        let name = away ? "أرسنال" : "ليفربول"
        app.segmentedControls.buttons[name].tap()
        let coach = app.staticTexts["lineup-coach-name"]
        let player = app.descendants(matching: .any)[away ? "lineup-player-19465" : "lineup-player-280"].firstMatch
        XCTAssertTrue(player.waitForExistence(timeout: 15))
        assertPlayerPhoto(player)
        app.segmentedControls.buttons[away ? "ليفربول" : "أرسنال"].tap()
        app.segmentedControls.buttons[name].tap()
        assertPlayerPhoto(player)
        let scroll = app.scrollViews.firstMatch
        let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.66))
        let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.43))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
        sleep(3)
        shot(app, away ? "06-away-pitch" : "04-home-pitch")
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(coach.isHittable)
        XCTAssertEqual(coach.label, away ? "ميكيل أرتيتا" : "أندوني إيراولا")
        let bench = app.descendants(matching: .any)[away ? "lineup-sub-47315" : "lineup-sub-452685"].firstMatch
        assertPlayerPhoto(bench)
        let coachPhoto = app.descendants(matching: .any)[away ? "portrait-pixels-coach-7248" : "portrait-pixels-coach-2108"].firstMatch
        XCTAssertTrue(coachPhoto.waitForExistence(timeout: 35))
        shot(app, away ? "07-away-bench" : "05-home-bench")
        if away {
            app.descendants(matching: .any)["lineup-sub-47315"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts["player-profile-name"].waitForExistence(timeout: 15))
            XCTAssertEqual(app.staticTexts["player-profile-name"].label, "مارتن زوبيميندي")
            shot(app, "08-player")
        }
    }
}
