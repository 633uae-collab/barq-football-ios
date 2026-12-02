import XCTest

final class HomeLayoutUITests: XCTestCase {
    private func openPickerScreen(_ screen: String, language: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication.fotiq()
        let base = "https://127.0.0.1:8443"
        app.launchArguments = ["-screen", screen, "-id", "1557453", "-lang", language,
                               "-apiOverride", screen == "match" ? base + "/story" : base]
        app.launch()
        return app
    }

    private func selectByDrag(in app: XCUIApplication, prefix: String, from: String, to: String, rtl: Bool) {
        let start = app.buttons["\(prefix)-\(from)"], end = app.buttons["\(prefix)-\(to)"]
        XCTAssertTrue(start.waitForExistence(timeout: 35))
        XCTAssertTrue(end.isHittable)
        XCTAssertTrue(start.isSelected)
        XCTAssertEqual(start.frame.midX > end.frame.midX, rtl)
        let middle = CGVector(dx: 0.5, dy: 0.5)
        start.coordinate(withNormalizedOffset: middle)
            .press(forDuration: 0.15, thenDragTo: end.coordinate(withNormalizedOffset: middle))
        XCTAssertTrue(end.isSelected, end.debugDescription)
        start.tap()
        XCTAssertTrue(start.isSelected)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Glass Drag " + prefix
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testMatchTabsSelectByTapInArabic() {
        let app = openPickerScreen("match", language: "ar")
        let details = app.buttons["match-tab-details"]
        XCTAssertTrue(details.waitForExistence(timeout: 35))
        XCTAssertTrue(details.isSelected)
        XCTAssertTrue(details.label.contains("التفاصيل"))
        XCTAssertFalse(app.buttons["match-tab-timeline"].exists)
        XCTAssertFalse(app.staticTexts["لا توجد أحداث بعد"].exists)
        XCTAssertTrue(app.buttons["match-vote-home"].exists)
        XCTAssertFalse(app.staticTexts["مصوّت"].exists)
        let stats = app.buttons["match-tab-stats"]
        stats.tap()
        XCTAssertTrue(stats.isSelected)
        details.tap()
        XCTAssertTrue(details.isSelected)

        app.buttons["match-tab-lineups"].tap()
        let players = app.descendants(matching: .any)
        let liverpoolKeeper = players["lineup-player-280"].firstMatch
        XCTAssertTrue(liverpoolKeeper.waitForExistence(timeout: 8))
        let arsenal = app.segmentedControls.buttons["Arsenal"]
        arsenal.tap()
        XCTAssertTrue(players["lineup-player-19465"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(liverpoolKeeper.exists)
        app.swipeUp(velocity: .slow)
        let starter = players["lineup-player-19465"].firstMatch
        starter.tap()
        XCTAssertTrue(app.staticTexts["المعلومات الشخصية"].waitForExistence(timeout: 12))
        XCTAssertEqual(app.staticTexts["player-profile-name"].label, "David Raya")
        app.navigationBars.buttons.firstMatch.tap()
        let pitch = XCTAttachment(screenshot: app.screenshot())
        pitch.name = "FOTIQ lineup"
        pitch.lifetime = .keepAlways
        add(pitch)

        let coach = app.staticTexts["lineup-coach-name"]
        let firstSub = players["lineup-sub-47315"].firstMatch
        let lastSub = players["lineup-sub-47311"].firstMatch
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(coach.isHittable)
        XCTAssertEqual(coach.label, "Mikel Arteta")
        XCTAssertTrue(firstSub.isHittable)
        XCTAssertTrue(lastSub.isHittable)
        XCTAssertLessThan(lastSub.frame.maxY, app.frame.maxY - 12)
        let bench = XCTAttachment(screenshot: app.screenshot())
        bench.name = "FOTIQ substitutes and coach"
        bench.lifetime = .keepAlways
        add(bench)
        firstSub.tap()
        XCTAssertTrue(app.staticTexts["المعلومات الشخصية"].waitForExistence(timeout: 12))
        XCTAssertEqual(app.staticTexts["player-profile-name"].label, "Martín Zubimendi")

        app.terminate()
        app.launchArguments = ["-screen", "match", "-id", "1490586", "-lang", "ar",
                               "-apiOverride", "https://127.0.0.1:8443"]
        app.launch()
        let events = app.buttons["match-tab-details"]
        XCTAssertTrue(events.waitForExistence(timeout: 35))
        XCTAssertTrue(events.isSelected)
        XCTAssertTrue(events.label.contains("التفاصيل"))
    }

    func testKeyPlayersShowSeasonStatsForBothClubsInAllThreeRoles() {
        let app = openPickerScreen("match", language: "ar")
        let home = app.buttons["match-leader-link-40"]
        let away = app.buttons["match-leader-link-42"]
        XCTAssertTrue(home.waitForExistence(timeout: 35))
        let card = app.descendants(matching: .any)["match-leaders-card"].firstMatch
        let height = app.frame.height
        let distance = max(0, min(height * 0.5, card.frame.midY - app.frame.midY))
        if distance > 10 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                .press(forDuration: 0.12, thenDragTo: app.coordinate(withNormalizedOffset:
                    CGVector(dx: 0.5, dy: 0.75 - distance / height)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(home.label.contains("Alexander Isak"), home.label)
        XCTAssertTrue(away.label.contains("Kai Havertz"), away.label)
        let shot = XCTAttachment(screenshot: card.screenshot())
        shot.name = "FOTIQ verified comparison"
        shot.lifetime = .keepAlways
        add(shot)
        away.tap()
        XCTAssertTrue(app.staticTexts["المعلومات الشخصية"].waitForExistence(timeout: 12))
        XCTAssertEqual(app.staticTexts["player-profile-name"].label, "Kai Havertz")
        app.navigationBars.buttons.firstMatch.tap()
        app.segmentedControls.buttons["الوسط"].tap()
        XCTAssertTrue(home.label.contains("Florian Wirtz"), home.label)
        XCTAssertTrue(away.label.contains("Declan Rice"), away.label)
        app.segmentedControls.buttons["الدفاع"].tap()
        XCTAssertTrue(home.label.contains("Virgil van Dijk"), home.label)
        XCTAssertTrue(away.label.contains("Gabriel Magalhães"), away.label)
    }

    private func liveApp(_ page: String, id: Int? = nil, query: String? = nil) throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FOTIQ_VERIFY_SERVICE"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication.fotiq()
        app.launchArguments = ["-screen", page, "-lang", "ar", "-apiOverride", "https://barq-football-ios.onrender.com"]
        if let id { app.launchArguments += ["-id", String(id)] }
        if let query { app.launchArguments += ["-q", query] }
        app.launch()
        return app
    }

    func testProviderBackedHomeAndMatches() throws {
        let home = try liveApp("home")
        let state = home.scrollViews["home-scroll"]
        let loaded = NSPredicate(format: "value == %@", "جدول المباريات")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: state)], timeout: 55), .completed)
        home.terminate()
        let matches = try liveApp("matches")
        let row = matches.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "match-row-")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 55), matches.debugDescription)
    }

    func testProviderBackedLineupAndGoalkeeper() throws {
        let app = try liveApp("match", id: 4_401_879_221)
        let lineups = app.buttons["match-tab-lineups"]
        XCTAssertTrue(lineups.waitForExistence(timeout: 55), app.debugDescription)
        lineups.tap()
        XCTAssertTrue(app.descendants(matching: .any)["lineup-player-4000307069"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
    }

    func testProviderBackedClubAndLeague() throws {
        let club = try liveApp("club", id: 42)
        XCTAssertTrue(club.staticTexts["Arsenal"].firstMatch.waitForExistence(timeout: 55), club.debugDescription)
        club.terminate()
        let league = try liveApp("league", id: 39)
        let row = league.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Arsenal")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 55), league.debugDescription)
    }

    func testProviderBackedPlayerFromSearch() throws {
        let app = try liveApp("search", query: "Havertz")
        let player = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Kai Havertz")).firstMatch
        XCTAssertTrue(player.waitForExistence(timeout: 55), app.debugDescription)
        player.tap()
        let name = app.staticTexts["player-profile-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 55), app.debugDescription)
        XCTAssertEqual(name.label, "Kai Havertz")
        XCTAssertTrue(app.staticTexts["إحصائيات الموسم"].exists)
    }

    func testProviderBackedAnalystWelcome() throws {
        let app = try liveApp("ai")
        let welcome = app.staticTexts["analyst-welcome"]
        XCTAssertTrue(welcome.waitForExistence(timeout: 55), app.debugDescription)
        let fetched = NSPredicate(format: "value != nil AND value != %@", "")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: fetched, object: welcome)], timeout: 55), .completed)
    }

    func testNotificationFiltersScrubInEnglish() {
        let app = openPickerScreen("notifications", language: "en")
        selectByDrag(in: app, prefix: "notif-filter", from: "all", to: "goals", rtl: false)
    }

    func testMatchDaysScrubInArabicAndOpenCalendar() {
        let app = openPickerScreen("matches", language: "ar")
        selectByDrag(in: app, prefix: "match-day", from: "0", to: "1", rtl: true)
        app.buttons["match-day-calendar"].tap()
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 5))
    }

    func testArabicStarredPagesSwipeBothWaysAndFindANextMatchOutsideFavoriteLeagues() throws {
        let app = XCUIApplication.fotiq()
        let clubs: [[String: Any]] = [("Barcelona", 529), ("Dender", 6215), ("Liverpool", 40)].map { name, id in
            ["id": id, "name": name, "logo": "https://media.api-sports.io/football/teams/\(id).png"]
        }
        let data = try JSONSerialization.data(withJSONObject: clubs)
        let encoded = "<" + data.map { String(format: "%02x", $0) }.joined() + ">"
        app.launchArguments = ["-lang", "ar", "-apiOverride", "https://127.0.0.1:8443", "-favTeams", encoded,
                               "-favLeagues", "<5b33395d>"]
        app.launch()
        let elements = app.descendants(matching: .any)
        let hero = elements["home-hero"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 35), app.debugDescription)
        let empty = app.staticTexts["لا توجد مباراة قادمة معلنة"]
        XCTAssertTrue(empty.waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["جاري تحميل المباريات"].exists)
        XCTAssertFalse(elements["hero-club-40"].firstMatch.isHittable)
        hero.swipeRight()
        let game = elements["hero-page-1559185"].firstMatch
        XCTAssertTrue(game.waitForExistence(timeout: 15))
        XCTAssertTrue(game.isHittable)
        XCTAssertTrue(elements["home-live-card"].firstMatch.frame.contains(game.frame))
        XCTAssertFalse(elements["schedule-league-145"].firstMatch.exists)
        let dots = elements["club-page-position"].firstMatch
        XCTAssertTrue(dots.isHittable)
        XCTAssertTrue(elements["home-live-card"].firstMatch.frame.contains(dots.frame))
        let secondPosition = dots.value as? String
        hero.swipeRight()
        let next = elements["hero-club-40"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        XCTAssertNotEqual(dots.value as? String, secondPosition)
        XCTAssertTrue(elements["schedule-league-39"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(elements["upcoming-row-1557453"].firstMatch.isHittable)
        XCTAssertFalse(elements["upcoming-star-1557453"].firstMatch.exists)
        let nextGame = elements.matching(NSPredicate(format: "identifier IN %@", ["hero-page-1635658", "hero-page-1557459"])).firstMatch
        XCTAssertTrue(nextGame.waitForExistence(timeout: 15))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Arabic home paging preview"; shot.lifetime = .keepAlways; add(shot)
        hero.swipeLeft()
        XCTAssertTrue(elements["hero-club-6215"].firstMatch.waitForExistence(timeout: 10))
        hero.swipeLeft()
        XCTAssertTrue(empty.waitForExistence(timeout: 10))
        XCTAssertTrue(elements["hero-club-529"].firstMatch.isHittable)
    }

    func testBehindMatchOpensClosesAndReopensWithThreeAttributedLines() {
        continueAfterFailure = false
        let app = XCUIApplication.fotiq()
        func open(_ id: String, base: String) {
            app.launchArguments = ["-screen", "match", "-id", id, "-lang", "ar", "-apiOverride", base]
            app.launch()
        }
        let elements = app.descendants(matching: .any)
        open("1559185", base: "https://127.0.0.1:8443")
        let toggle = app.buttons["behind-match-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 35))
        XCTAssertFalse(elements["match-countdown"].firstMatch.exists)
        open("1557453", base: "https://127.0.0.1:8443/story")
        XCTAssertTrue(toggle.waitForExistence(timeout: 35))
        XCTAssertTrue(elements["match-countdown"].firstMatch.waitForExistence(timeout: 10))
        let time = app.staticTexts["match-kickoff-time"]
        XCTAssertLessThan(time.frame.height, 36)
        XCTAssertLessThan(time.frame.maxY, toggle.frame.minY)
        let last = app.staticTexts["behind-match-line-2"]
        XCTAssertFalse(last.exists)
        var pass = 0
        let metrics = XCTMeasureOptions()
        metrics.iterationCount = 2
        measure(metrics: [XCTHitchMetric(application: app), XCTCPUMetric(application: app), XCTMemoryMetric(application: app)], options: metrics) {
            defer { pass += 1 }
            toggle.tap()
            XCTAssertTrue(last.waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["behind-match-line-0"].label.contains("Liverpool"))
            XCTAssertTrue(app.staticTexts["behind-match-line-1"].label.contains("Arsenal"))
            XCTAssertTrue(elements["behind-match-source"].firstMatch.exists)
            if pass == 0 {
                let attachment = XCTAttachment(screenshot: app.screenshot())
                attachment.name = "Behind match Arabic"; attachment.lifetime = .keepAlways; add(attachment)
            }
            // A press during the opening is deliberately ignored. Wait until all three lines have settled.
            Thread.sleep(forTimeInterval: 0.5)
            toggle.tap()
            XCTAssertTrue(last.waitForNonExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.3)
        }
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
        let rail = all["home-hero"].firstMatch
        let first = all["hero-club-40"].firstMatch
        let second = all["hero-club-42"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(card.frame.contains(first.frame))
        XCTAssertTrue(card.frame.contains(rail.frame))
        XCTAssertGreaterThan(rail.frame.width, card.frame.width * 0.80)
        XCTAssertGreaterThanOrEqual(first.frame.height, 44)
        rail.swipeLeft()
        XCTAssertTrue(second.waitForExistence(timeout: 15))
        XCTAssertTrue(second.isHittable)
        XCTAssertFalse(first.isHittable)
        rail.swipeRight()
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCTAssertTrue(first.isHittable)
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
        let tomorrow = all["upcoming-row-1557459"].firstMatch
        for _ in 0..<4 where !tomorrow.isHittable { visibleContent.swipeUp() }
        XCTAssertTrue(tomorrow.isHittable, "A day heading must have its actual matches while scrolling")
        for _ in 0..<6 where !later.isHittable { visibleContent.swipeUp() }
        XCTAssertTrue(later.isHittable, app.debugDescription)
        let laterLeague = all["schedule-league-145"].firstMatch
        XCTAssertTrue(laterLeague.exists)
        XCTAssertGreaterThan(later.frame.midY, laterLeague.frame.midY)
        later.tap()
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(later.isHittable)

    }
}
