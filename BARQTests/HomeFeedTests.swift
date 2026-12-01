import XCTest
@testable import BARQ

/// Home v8 rules with an injected clock and test-only fixtures (never shipped in the app).
final class HomeFeedTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_793_600_000)
    func fx(_ id: Int, inMin: Double, status: String = "NS", home: Int = 100, away: Int = 200, league: Int = 39, elapsed: Int? = nil) -> Fixture {
        Fixture(id: id, date: "", ts: Int(now.timeIntervalSince1970 + inMin * 60), status: .init(long: nil, short: status, elapsed: elapsed, extra: nil),
                venue: nil, referee: nil, league: .init(id: league, name: "L\(league)"),
                home: .init(id: home + id, name: "H\(id)"), away: .init(id: away + id, name: "A\(id)"), goals: .init(home: 1, away: 0), imp: nil)
    }
    func favs(_ ids: Int...) -> HomeFeed.Favorites { .init(teams: Set(ids.map { 100 + $0 })) }

    @MainActor
    func testCountdownOnlyForAConfirmedFixtureInItsLast24Hours() {
        let kickoff = fx(1, inMin: 1440)
        XCTAssertFalse(MatchCountdown.isVisible(kickoff, now: now.addingTimeInterval(-1)))
        XCTAssertTrue(MatchCountdown.isVisible(kickoff, now: now))
        XCTAssertTrue(MatchCountdown.isVisible(kickoff, now: kickoff.kickoff.addingTimeInterval(-1)))
        XCTAssertFalse(MatchCountdown.isVisible(kickoff, now: kickoff.kickoff))
        XCTAssertFalse(MatchCountdown.isVisible(kickoff, now: kickoff.kickoff.addingTimeInterval(1)))
        for status in ["TBD", "PST", "CANC", "1H", "FT"] {
            XCTAssertFalse(MatchCountdown.isVisible(fx(1, inMin: 30, status: status), now: now))
        }
    }

    func testBehindMatchUsesTheTwoClubsAndAnEarlierPlayedMeeting() {
        let current = fx(7, inMin: 60)
        var last = current
        last.id = 10; last.ts -= 86400; last.status.short = "FT"
        last.home = current.away; last.away = current.home
        last.goals = Goals(home: 2, away: 0)
        let detail = MatchDetail(match: current, events: [], lineups: [], statistics: [])
        var unrelated = last
        unrelated.id = 11; unrelated.home.id = 999; unrelated.home.name = "Wrong club"; unrelated.ts += 60
        var later = last
        later.id = 12; later.ts = current.ts + 86400; later.goals = Goals(home: 9, away: 0)
        let text = BehindMatch.story(detail, history: [unrelated, current, later, last], table: nil, now: now)
        XCTAssertEqual(text?.lines.count, 3)
        XCTAssertEqual(text?.lines.first, L.f("فاز %@ على %@ في آخر مواجهة مسجّلة بينهما بنتيجة %@ مقابل %@.", current.away.name, current.home.name, "2", "0"))
    }

    func testBehindMatchRequiresAStarterAndADatedTransferFromTheOpponent() {
        let f = fx(12, inMin: 120)
        let starters = (1...11).map { LineupPlayer(player: .init(id: $0, name: "P\($0)")) }
        let side = Lineup(team: f.home, formation: "4-4-2", startXI: starters)
        let d = MatchDetail(match: f, events: [], lineups: [side], statistics: [])
        let transfer = Transfer(player: .init(id: 3, name: "Returning Player"), date: "2025-07-01",
                                in: .init(id: f.home.id), out: .init(id: f.away.id))
        var club = TeamResponse(team: .init(id: f.home.id, name: f.home.name), transfers: [transfer])
        XCTAssertEqual(BehindMatch.story(d, history: [], table: nil, clubs: [club], now: now)?.lines.count, 3)
        XCTAssertTrue(BehindMatch.story(d, history: [], table: nil, clubs: [club], now: now)?.lines.first?.contains("Returning Player") == true)
        club.transfers?[0].out.id = 999
        XCTAssertNil(BehindMatch.story(d, history: [], table: nil, clubs: [club], now: now))
        club.transfers = [transfer]; club.transfers?[0].player.id = 99
        XCTAssertNil(BehindMatch.story(d, history: [], table: nil, clubs: [club], now: now))
    }

    func testStoryCacheSharesConcurrentRequestsAndReopens() async {
        actor Counter { var calls = 0; func mark() { calls += 1 } }
        let count = Counter()
        let cache = MatchStoryCache { _, _ in
            await count.mark()
            return MatchStory(lines: ["a", "b", "c"], source: "Test", sourceDate: nil, url: nil)
        }
        let detail = MatchDetail(match: fx(9, inMin: 120), events: [], lineups: [], statistics: [])
        async let a = cache.story(for: detail, now: now)
        async let b = cache.story(for: detail, now: now)
        let pair = await (a,b)
        XCTAssertEqual(pair.0, pair.1)
        _ = await cache.story(for: detail, now: now.addingTimeInterval(60))
        let calls = await count.calls
        XCTAssertEqual(calls, 1)
    }

    func testEditorialMatchUsesTeamsCompetitionAndUTCDateAndRejectsExpiredNews() throws {
        let file = try XCTUnwrap(Bundle.main.url(forResource: "match-briefs", withExtension: "json"))
        let brief = try XCTUnwrap(try JSONDecoder().decode([MatchBrief].self, from: Data(contentsOf: file)).first)
        let when = try XCTUnwrap(BehindMatch.day("2026-12-02"))
        var match = fx(1, inMin: 100); match.id = 1557489; match.ts = Int(when.timeIntervalSince1970) + 20 * 3600
        match.league.id = 39; match.home.id = 55; match.away.id = 42
        XCTAssertEqual(brief.story(for: match, now: when, english: false)?.lines.count, 3)
        match.ts += 86400
        XCTAssertNil(brief.story(for: match, now: when, english: false))
        match.ts -= 86400; match.league.id = 2
        XCTAssertNil(brief.story(for: match, now: when, english: false))
        let news = MatchBrief(home: 55, away: 42, league: 2, utcDay: "2026-12-02", published: "2026-11-01",
                              source: "Club", kind: "news", fixtureId: match.id, url: brief.url, ar: brief.ar, en: brief.en)
        XCTAssertNil(news.story(for: match, now: when, english: false))
    }

    func testStarredClubPagePrefersLiveThenItsNearestScheduledMatchAcrossCompetitions() {
        let club = 529
        func fixture(_ id: Int, _ minutes: Double, _ status: String, _ competition: Int) -> Fixture {
            var match = fx(id, inMin: minutes, status: status, league: competition)
            match.away.id = club
            return match
        }
        let league = fixture(1, 4800, "NS", 140), cup = fixture(2, 2200, "NS", 2)
        let live = fixture(3, -20, "2H", 1)
        let postponed = fixture(4, 10, "PST", 140)
        var finished = live
        finished.status.short = "FT"
        XCTAssertEqual(HomeFeed.clubFixture(club, in: [postponed, league, cup, live], now: now)?.id, live.id)
        XCTAssertEqual(HomeFeed.clubFixture(club, in: [finished, live, league, cup], now: now)?.id, cup.id)
        XCTAssertNil(HomeFeed.clubFixture(99999, in: [league, cup], now: now))
    }

    func testSelectedFixturesMixCompetitionsWithoutDuplicatingOrTruncatingMatches() {
        let upcoming = (1...28).map { fx($0, inMin: Double($0), league: $0.isMultiple(of: 2) ? 39 : 2) }
        let live = fx(30, inMin: -45, status: "1H", league: 2)
        let finished = fx(31, inMin: -120, status: "FT", league: 39)
        let other = fx(32, inMin: -24, status: "1H", league: 61)
        let source = [other, finished] + upcoming.reversed() + [live, upcoming[0]]
        XCTAssertEqual(HomeFeed.selectedFixtures(source, leagues: [2, 39]).map(\.id),
                       [30] + Array(1...28) + [31])
        XCTAssertTrue(HomeFeed.selectedFixtures(source, leagues: []).isEmpty)
    }

    func testSelectedScheduleGroupsByGulfDayCompetitionAndActualKickoff() {
        // 19:30 UTC is 23:30 in the UAE. Two kickoffs an hour apart belong to different days.
        let clock = ISO8601DateFormatter().date(from: "2026-12-01T19:30:00Z")!
        func match(_ id: Int, _ hours: Int, _ league: Int) -> Fixture {
            var value = fx(id, inMin: 0, league: league)
            value.ts = Int(clock.timeIntervalSince1970) + hours * 3600
            return value
        }
        let one = match(1, 0, 39), two = match(2, 1, 39), three = match(3, 3, 39)
        let cup = match(4, 2, 2), far = match(5, 240, 2)
        let days = HomeFeed.schedule([one, three, far, two, cup, two, match(6, -24, 2), match(7, 1, 140)],
                                     leagues: [39, 2], now: clock)
        XCTAssertEqual(days.map { HomeFeed.dayKey(from: $0.id) }, ["2026-12-01", "2026-12-02", "2026-12-11"])
        XCTAssertEqual(days.map { $0.competitions.map(\.id) }, [[39], [39, 2], [2]])
        XCTAssertEqual(days[1].competitions[0].matches.map(\.id), [2, 3])
        XCTAssertEqual(days[2].competitions[0].matches.map(\.id), [5])
    }

    func testRealScheduleCacheSurvivesReopeningAndHonorsScopeAndAge() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = LeagueScheduleCache(directory: directory)
        await cache.store(.init(savedAt: now, fixtures: [fx(11, inMin: 200)]), league: 39, scope: "test-server")
        let reopened = LeagueScheduleCache(directory: directory)
        let saved = await reopened.read(39, scope: "test-server", now: now)
        XCTAssertEqual(saved?.fixtures.map(\.id), [11])
        XCTAssertEqual(saved?.isFresh(at: now.addingTimeInterval(60)), true)
        XCTAssertEqual(saved?.isFresh(at: now.addingTimeInterval(21600)), false)
        let other = await reopened.read(39, scope: "other-server", now: now)
        let expired = await reopened.read(39, scope: "test-server", now: now.addingTimeInterval(86400))
        XCTAssertNil(other)
        XCTAssertNil(expired)
    }
    // (1) favorite more than 1 h away is not in the top card
    func test01_FavoriteMoreThanHourAwayNotInHero() {
        XCTAssertTrue(HomeFeed.hero([fx(1, inMin: 61)], favorites: favs(1), now: now).isEmpty)
        XCTAssertEqual(HomeFeed.upcoming([fx(1, inMin: 61)], leagues: [39], now: now).map(\.id), [1])
    }
    // (2) at 60 min it appears, with a countdown
    func test02_AtSixtyMinutesAppearsWithCountdown() {
        let f = fx(1, inMin: 60)
        XCTAssertEqual(HomeFeed.hero([f], favorites: favs(1), now: now).map(\.id), [1])
        XCTAssertEqual(HomeFeed.countdown(to: f.kickoff, now: now), "1:00:00")
        XCTAssertEqual(HomeFeed.countdown(to: f.kickoff, now: now.addingTimeInterval(1)), "59:59")
        XCTAssertEqual(HomeFeed.countdown(to: f.kickoff, now: now.addingTimeInterval(3599)), "00:01")
        // not a favorite -> never in hero
        XCTAssertTrue(HomeFeed.hero([f], favorites: favs(), now: now).isEmpty)
    }
    // (3) lineups available -> button (decided by MatchDetail.lineups.count >= 2)
    func test03_LineupsDecode() throws {
        let j = #"{"match":{"id":1,"date":"","ts":1,"status":{"short":"NS"},"league":{"id":1,"name":"L"},"home":{"id":1,"name":"A"},"away":{"id":2,"name":"B"},"goals":{}},"events":[],"statistics":[],"lineups":[{"team":{"id":1,"name":"A"},"formation":"4-3-3","startXI":[]},{"team":{"id":2,"name":"B"},"formation":"4-4-2","startXI":[]}]}"#
        let d = try JSONDecoder().decode(MatchDetail.self, from: Data(j.utf8))
        XCTAssertGreaterThanOrEqual(d.lineups.count, 2)
    }
    // (4) kickoff: status turns live -> stays in hero as live (score + minute), incl. HT/ET/penalties
    func test04_KickoffSwitchesToLive() {
        for s in ["1H", "HT", "2H", "ET", "BT", "P"] {
            let f = fx(1, inMin: -50, status: s, elapsed: 50)
            XCTAssertTrue(f.isLive); XCTAssertEqual(HomeFeed.hero([f], favorites: favs(1), now: now).map(\.id), [1], s)
        }
        XCTAssertEqual(HomeFeed.countdown(to: fx(1, inMin: -1).kickoff, now: now), "00:00")
    }
    // (5) multiple favorites: stable order (live first, then soonest) and selection survives refresh
    func test05_MultipleFavoritesOrderAndSelection() {
        let list = [fx(3, inMin: 40), fx(1, inMin: 10), fx(2, inMin: -30, status: "2H")]
        let hero = HomeFeed.hero(list, favorites: favs(1, 2, 3), now: now)
        XCTAssertEqual(hero.map(\.id), [2, 1, 3])
        // user swiped to match 3; a refresh reorders nothing and keeps 3 selected
        let refreshed = HomeFeed.hero(list.reversed(), favorites: favs(1, 2, 3), now: now.addingTimeInterval(20))
        XCTAssertEqual(refreshed.map(\.id), [2, 1, 3])
        XCTAssertEqual(HomeFeed.keepSelection(3, in: refreshed.map(\.id)), 3)
        XCTAssertEqual(HomeFeed.keepSelection(9, in: refreshed.map(\.id)), 2)
    }
    // (6) FT removed from hero; postponed removed too
    func test06_FinishedAndPostponedRemoved() {
        for s in ["FT", "AET", "PEN", "PST", "CANC"] {
            XCTAssertTrue(HomeFeed.hero([fx(1, inMin: -100, status: s)], favorites: favs(1), now: now).isEmpty, s)
        }
        // rescheduled: new timestamp drives eligibility/countdown
        XCTAssertTrue(HomeFeed.hero([fx(1, inMin: 180)], favorites: favs(1), now: now).isEmpty)
    }
    // (7) empty state when nothing qualifies
    func test07_EmptyWhenNothingEligible() {
        XCTAssertTrue(HomeFeed.hero([fx(1, inMin: 300), fx(2, inMin: -200, status: "FT")], favorites: favs(1, 2), now: now).isEmpty)
    }
    // (8) either starred club qualifies; starring only the competition does not
    func test08_AddingFavoriteAppearsAndPersists() {
        let f = fx(7, inMin: 30, league: 999)
        XCTAssertTrue(HomeFeed.hero([f], favorites: .init(), now: now).isEmpty)
        XCTAssertEqual(HomeFeed.hero([f], favorites: .init(teams: [f.home.id]), now: now).count, 1)
        XCTAssertEqual(HomeFeed.hero([f], favorites: .init(teams: [f.away.id]), now: now).count, 1)
        XCTAssertTrue(HomeFeed.hero([f], favorites: .init(leagues: [999]), now: now).isEmpty)
        let store = AppStore()
        let had = store.savedMatches.contains(424242)
        if !had { store.toggleSaved(424242) }
        XCTAssertTrue(AppStore().savedMatches.contains(424242), "persisted across a fresh store (app restart)")
        store.toggleSaved(424242)
        XCTAssertFalse(AppStore().savedMatches.contains(424242))
    }
    func testFavoriteDayDotsOnlyOnDaysThatIncludeAFavourite() {
        let mine = fx(1, inMin: 30)
        let other = fx(2, inMin: 80)
        let days = FavoriteDays.offsets(in: [0: [mine], 1: [other], 3: [mine, other]], teams: [mine.home.id])
        XCTAssertEqual(days, Set([0, 3]))
        XCTAssertTrue(FavoriteDays.offsets(in: [0: [mine]], teams: []).isEmpty)
        XCTAssertEqual(FavoriteDays.window, 0...14)
    }
    func testSeasonMismatchNote() {
        XCTAssertNil(SeasonNote.text(requested: nil, returned: 2026))
        XCTAssertNil(SeasonNote.text(requested: 2024, returned: 2024))
        XCTAssertNil(SeasonNote.text(requested: 2024, returned: nil))
        XCTAssertEqual(SeasonNote.text(requested: 2024, returned: 2026), SeasonNote.mismatch)
    }
    // (9) stars rotation order and decoding of real-shaped payload
    func test09_StarsRotationAndDecode() throws {
        XCTAssertEqual(HomeFeed.nextStar(1, in: [1, 2, 3]), 2)
        XCTAssertEqual(HomeFeed.nextStar(3, in: [1, 2, 3]), 1)
        XCTAssertNil(HomeFeed.nextStar(nil, in: []))
        let j = #"{"date":"2026-11-02","players":[{"id":5,"name":"P","photo":"https://x/p.png","team":{"id":1,"name":"T","logo":null},"fixture":9,"rating":7.5,"goals":1,"assists":0}]}"#
        let r = try JSONDecoder().decode(StarsResponse.self, from: Data(j.utf8))
        XCTAssertEqual(r.players.first?.goals, 1)
    }
    // (10) upcoming sorted soonest first, no duplicates, started matches excluded
    func test10_UpcomingSortedNoDuplicates() {
        let list = [fx(3, inMin: 300), fx(1, inMin: 20), fx(1, inMin: 20), fx(2, inMin: -10, status: "1H"), fx(4, inMin: 90), fx(5, inMin: -5)]
        XCTAssertEqual(HomeFeed.upcoming(list, leagues: [39], now: now).map(\.id), [1, 4, 3])
    }
    func testUpcomingRestrictsCompetitionsBeforeLimiting() {
        let list = [fx(1, inMin: 5, league: 39), fx(2, inMin: 10, league: 2), fx(3, inMin: 15, league: 140)]
        XCTAssertTrue(HomeFeed.upcoming(list, leagues: [], now: now).isEmpty)
        XCTAssertEqual(HomeFeed.upcoming(list, leagues: [2, 140], now: now, limit: 1).map(\.id), [2])
        XCTAssertEqual(HomeFeed.upcoming(list, leagues: [2, 140], now: now).map(\.id), [2, 3])
    }
    func testDefaultSectionsOrder() { XCTAssertEqual(AppStore.defaultSections, ["carousel", "stars", "upcoming"]) }
}
