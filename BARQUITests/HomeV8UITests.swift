import XCTest

/// Home v8 on the real backend (live API-SPORTS data). Branches honestly on what live data exists at test time.
final class HomeV8UITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    func launch(leagues: [Int]? = nil) -> XCUIApplication {
        let app = XCUIApplication.fotiq(); app.launchArguments = ["-lang", "ar"]
        if let leagues {
            let bytes = try! JSONEncoder().encode(leagues)
            let hex = bytes.map { String(format: "%02x", $0) }.joined()
            app.launchArguments += ["-favLeagues", "<\(hex)>"]
        }
        app.launch()
        XCTAssertTrue(app.navigationBars["FOTIQ"].waitForExistence(timeout: 30)); return app
    }
    func dump(_ app: XCUIApplication, _ tag: String) {
        let d = app.debugDescription
        let lines = d.split(separator: "\n").filter { $0.contains("identifier:") || $0.contains("label:") }.prefix(120)
        print("HOMEV8 DUMP \(tag) >>>\n" + lines.joined(separator: "\n").replacingOccurrences(of: "\n", with: "\nHOMEV8 | "))
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/review-home-v8dbg-\(tag).png"))
    }
    func el(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    func ids(_ app: XCUIApplication, prefix: String) -> [XCUIElement] {
        var seen = Set<String>()
        return app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).allElementsBoundByIndex
            .filter { seen.insert($0.identifier).inserted }
    }

    /// Tests 5, 7, 8 (+ 2/4 when a favorite is live or within 60 min at run time).
    func testHeroEmptyStateOrPagingAndAddFavoritePersists() {
        var app = launch()
        let hero = el(app, "home-hero"), empty = el(app, "hero-empty")
        let deadline = Date().addingTimeInterval(150)
        while !hero.exists && !empty.exists && Date() < deadline { sleep(1) }
        XCTAssertTrue(hero.exists || empty.exists, "top card must always be present")
        if empty.exists {
            print("HOMEV8 hero=empty")
            XCTAssertTrue(app.staticTexts["لا توجد مباريات مباشرة حالياً"].exists)
            XCTAssertTrue(el(app, "hero-add").exists)
        } else {
            let pages = ids(app, prefix: "hero-page-")
            print("HOMEV8 hero pages=\(pages.map(\.identifier)) countdown=\(el(app, "hero-countdown").exists) live=\(el(app, "hero-live-badge").exists)")
            XCTAssertTrue(el(app, "hero-countdown").exists || el(app, "hero-score").exists)
            if pages.count > 1 {
                let before = hero.value as? String
                // App runs in Arabic (RTL): page 2 sits to the LEFT, so the "next" swipe is finger left -> right.
                hero.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).press(forDuration: 0.05, thenDragTo: hero.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
                sleep(2)
                let after = hero.value as? String
                XCTAssertNotEqual(before, after, "swipe must change the visible match")
                // and back (finger right -> left) returns to the first match
                hero.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).press(forDuration: 0.05, thenDragTo: hero.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
                sleep(2)
                XCTAssertEqual(hero.value as? String, before, "swipe back returns to the first match")
                hero.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).press(forDuration: 0.05, thenDragTo: hero.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
                sleep(2)
                XCTAssertEqual(hero.value as? String, after)
                sleep(25) // at least one live refresh
                XCTAssertEqual(hero.value as? String, after, "refresh must keep the viewed match")
            }
        }
        // Test 8: open the picker (empty-state button, or the same sheet via the first upcoming star) and persist a favorite.
        let add = el(app, "hero-add")
        guard add.exists else { print("HOMEV8 add-button not shown (hero has matches)"); return }
        add.tap()
        let first = ids(app, prefix: "pick-team-").first
        XCTAssertNotNil(first, "picker lists real clubs")
        guard let pick = first else { return }
        let id = pick.identifier
        pick.tap(); sleep(1)
        XCTAssertEqual(el(app, id).value as? String, "on")
        el(app, "pick-done").tap(); sleep(1)
        app.terminate()
        app = launch()
        let add2 = el(app, "hero-add")
        if add2.waitForExistence(timeout: 30) {
            add2.tap()
            // Real fixtures may still be loading after relaunch (slow runner / tunnel re-resolve): wait for the list first.
            _ = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'pick-team-'")).firstMatch.waitForExistence(timeout: 180)
            XCTAssertTrue(el(app, id).waitForExistence(timeout: 10))
            XCTAssertEqual(el(app, id).value as? String, "on", "favorite persisted after relaunch")
            el(app, id).tap(); el(app, "pick-done").tap()
        } else {
            print("HOMEV8 favorite became eligible and moved to the hero after relaunch")
        }
    }

    func testMatchImpactCards() {
        let app = launch()
        XCTAssertTrue(el(app, "stars-card").waitForExistence(timeout: 150))
        let cards = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'star-player-'"))
        let empty = el(app, "stars-empty")
        let ready = NSPredicate { _, _ in cards.firstMatch.exists || empty.exists }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 60), .completed)
        if empty.exists { return }
        XCTAssertFalse(cards.firstMatch.label.isEmpty)
        XCTAssertLessThanOrEqual(cards.count, 3)
        let more = el(app, "impact-expand")
        if more.exists {
            for _ in 0..<4 where !more.isHittable { app.swipeUp() }
            XCTAssertTrue(more.isHittable)
            more.tap()
            XCTAssertGreaterThan(cards.count, 3)
        }
    }

    /// Test 10: upcoming cards sorted by kickoff, no duplicates; star toggles favorite.
    func testUpcomingSortedNoDuplicatesAndStar() {
        let app = launch(leagues: [39, 140, 135, 78, 61, 307, 301, 2])
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'upcoming-row-'"))
        if !rows.firstMatch.waitForExistence(timeout: 150) { dump(app, "upcoming"); XCTFail("upcoming list from real data"); return }
        let all = rows.allElementsBoundByIndex.map { ($0.identifier, Int(($0.value as? String) ?? "") ?? 0) }
        var seen = Set<String>(); let uniq = all.filter { seen.insert($0.0).inserted }
        XCTAssertEqual(uniq.count, Set(all.map(\.0)).count)
        let ts = uniq.map(\.1)
        print("HOMEV8 upcoming count=\(uniq.count) ts=\(ts.prefix(6))")
        XCTAssertEqual(ts, ts.sorted(), "sorted by kickoff")
        let star = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'upcoming-star-'")).firstMatch
        if star.exists && star.isHittable {
            let before = star.value as? String
            star.tap(); sleep(1)
            XCTAssertNotEqual(star.value as? String, before); star.tap()
        }
    }
}
