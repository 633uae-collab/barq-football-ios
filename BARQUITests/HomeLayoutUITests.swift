import XCTest

final class HomeLayoutUITests: XCTestCase {
    func testTwoArabicFavoritesShareTheFullWidthOfACompactLiveCard() throws {
        let app = XCUIApplication.fotiq()
        let clubs: [[String: Any]] = [("Barcelona", 529), ("Real Madrid", 541)].map { name, id in
            ["id": id, "name": name, "logo": "https://media.api-sports.io/football/teams/\(id).png"]
        }
        let data = try JSONSerialization.data(withJSONObject: clubs)
        let encoded = "<" + data.map { String(format: "%02x", $0) }.joined() + ">"
        app.launchArguments = ["-lang", "ar", "-apiOverride", "https://127.0.0.1:8443", "-favTeams", encoded]
        app.launch()
        let elements = app.descendants(matching: .any)
        let empty = elements["hero-empty"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 35), app.debugDescription)
        let card = elements["home-live-card"].firstMatch
        let first = elements["hero-club-529"].firstMatch, second = elements["hero-club-541"].firstMatch
        XCTAssertTrue(card.frame.contains(first.frame) && card.frame.contains(second.frame))
        XCTAssertEqual(first.frame.midY, second.frame.midY, accuracy: 1)
        XCTAssertEqual(first.frame.width, second.frame.width, accuracy: 1)
        XCTAssertGreaterThan(abs(first.frame.midX - second.frame.midX), card.frame.width * 0.40)
        XCTAssertLessThan(card.frame.height, 210)
        XCTAssertFalse(elements["hero-club-40"].firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Arabic two-club layout"; shot.lifetime = .keepAlways
        add(shot)
    }

    func testArabicQuotaMessageAndRetryKeepTheOriginalLiveCardOnScreen() {
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-lang", "ar", "-apiOverride", "https://127.0.0.1:8443/quota"]
        app.launch()
        let retry = app.buttons["home-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 35), app.debugDescription)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "٤ صباحاً")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "LOCAL_REQUEST_BUDGET")).firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["home-live-card"].firstMatch.exists)
        retry.tap()
        XCTAssertTrue(retry.exists)
    }

    func testHomeContainsScrollableClubsSelectedFixturesAndFiveNativeTabs() throws {
        continueAfterFailure = false
        let app = XCUIApplication.fotiq()
        func defaultsData(_ object: Any) throws -> String {
            let data = try JSONSerialization.data(withJSONObject: object)
            return "<" + data.map { String(format: "%02x", $0) }.joined() + ">"
        }
        let clubs: [[String: Any]] = [(40, "Liverpool"), (42, "Arsenal"), (529, "Barcelona"), (541, "Real Madrid"),
                                       (530, "Atletico Madrid"), (33, "Manchester United"), (47, "Tottenham")].map {
            ["id": $0.0, "name": $0.1, "logo": "https://media.api-sports.io/football/teams/\($0.0).png"]
        }
        app.launchArguments = ["-lang", "en", "-apiOverride", "https://127.0.0.1:8443",
                               "-favLeagues", try defaultsData([39, 145]), "-favTeams", try defaultsData(clubs)]
        app.launch()
        let all = app.descendants(matching: .any)
        let card = all["home-live-card"].firstMatch
        let rail = all["hero-clubs"].firstMatch
        let first = all["hero-club-40"].firstMatch
        let last = all["hero-club-47"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(card.frame.contains(first.frame))
        XCTAssertTrue(card.frame.contains(rail.frame))
        XCTAssertGreaterThan(rail.frame.width, card.frame.width * 0.80)
        XCTAssertGreaterThanOrEqual(first.frame.height, 60)
        rail.swipeLeft()
        XCTAssertTrue(last.isHittable)
        let position = last.frame.midY
        rail.swipeRight()
        XCTAssertTrue(first.isHittable)
        XCTAssertEqual(position, first.frame.midY, accuracy: 2)
        let row = all["upcoming-row-1557453"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), app.debugDescription)
        let leagueHeader = all["schedule-league-39"].firstMatch
        XCTAssertTrue(leagueHeader.exists)
        XCTAssertGreaterThan(row.frame.midY, leagueHeader.frame.midY)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "schedule-day-", "Today")).firstMatch.exists)
        let later = all["upcoming-row-1559185"].firstMatch
        XCTAssertFalse(all["upcoming-row-1490586"].firstMatch.exists)
        XCTAssertFalse(all["favorite-competitions"].firstMatch.exists)
        XCTAssertGreaterThanOrEqual(row.frame.minY, card.frame.maxY - 1)
        let bar = app.tabBars.firstMatch
        XCTAssertEqual(bar.buttons.count, 5)
        for button in bar.buttons.allElementsBoundByIndex {
            XCTAssertTrue(bar.frame.insetBy(dx: -1, dy: -1).contains(button.frame))
        }
        let visibleContent = app.scrollViews["home-scroll"].firstMatch
        XCTAssertTrue(visibleContent.exists)
        let upperEdgeOfTabs = try XCTUnwrap(bar.buttons.allElementsBoundByIndex.map { $0.frame.minY }.min())
        XCTAssertLessThanOrEqual(visibleContent.frame.maxY, upperEdgeOfTabs,
                                 "Scrolling Home content cannot draw behind the native navigation controls")
        XCTAssertTrue(bar.buttons["Analyst"].isHittable)
        XCTAssertLessThanOrEqual(bar.frame.maxY, app.frame.maxY)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Verified home layout"; attachment.lifetime = .keepAlways
        add(attachment)
        first.tap()
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(first.isHittable)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        for _ in 0..<4 where !later.isHittable { visibleContent.swipeUp() }
        XCTAssertTrue(later.isHittable, app.debugDescription)
        let laterLeague = all["schedule-league-145"].firstMatch
        XCTAssertTrue(laterLeague.exists)
        XCTAssertGreaterThan(later.frame.midY, laterLeague.frame.midY)
        later.tap()
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(later.isHittable)

    }
}
