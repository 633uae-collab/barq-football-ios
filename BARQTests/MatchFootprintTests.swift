import XCTest
@testable import BARQ

final class MatchFootprintTests: XCTestCase {
    func testRecordedMatchKeepsEachContributionWithItsPlayerAndFixture() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "real-match-1557453", withExtension: "json"))
        let detail = try JSONDecoder().decode(MatchDetail.self, from: Data(contentsOf: url))
        let other = StarPlayer(id: 999, name: "Other", team: detail.match.home, fixture: detail.match.id + 1, goals: 12, assists: 10)
        let scorer = StarPlayer(id: 978, name: "K. Havertz", team: detail.match.home, fixture: detail.match.id, goals: 1, assists: 0)
        let rows = MatchFootprint.contributors(for: detail.match, stats: [other, scorer], detail: detail)
        XCTAssertGreaterThanOrEqual(rows.count, 3)
        XCTAssertEqual(rows.first(where: { $0.id == 978 })?.goals, 1)
        XCTAssertEqual(rows.first(where: { $0.id == 2937 })?.assists, 1)
        XCTAssertFalse(rows.contains { $0.id == other.id })
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        XCTAssertTrue(rows.prefix(3).allSatisfy { $0.photo != nil })
        var different = detail.match
        different.id += 2
        XCTAssertTrue(MatchFootprint.contributors(for: different, stats: [scorer], detail: detail).isEmpty)
    }

    func testKeeperEvidenceAndShootoutEventsStayDistinct() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "real-match-1557453", withExtension: "json"))
        var detail = try JSONDecoder().decode(MatchDetail.self, from: Data(contentsOf: url))
        detail.players = nil
        var event = try XCTUnwrap(detail.events.first { $0.type == "Goal" && $0.player?.id != nil })
        event.comments = "Penalty Shootout"
        detail.events = [event]
        XCTAssertTrue(MatchFootprint.contributors(for: detail.match, stats: [], detail: detail).isEmpty)
        let keeper = StarPlayer(id: 1, name: "Keeper", team: detail.match.home, fixture: detail.match.id,
                                goals: 0, assists: 0, saves: 5, penaltiesSaved: 1)
        detail.standouts = [keeper]
        let rows = MatchFootprint.contributors(for: detail.match, stats: [], detail: detail)
        XCTAssertEqual(rows.map(\.id), [keeper.id])
        XCTAssertEqual(rows.first?.saves, 5)
        XCTAssertEqual(rows.first?.penaltiesSaved, 1)
        XCTAssertEqual(rows.first?.goals, 0)
    }

    func testCompetitionAndClubSelectionsSurviveRelaunchAndRemoval() throws {
        let domain = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = AppStore(defaults: defaults, syncEnabled: false)
        let cup = LeagueMeta(id: 99773, name: "Selected Cup", type: "Cup")
        let club = TeamRef(id: 529, name: "Barcelona")
        store.rememberCompetitions([cup])
        store.toggleLeague(cup.id)
        store.toggleFav(club)
        let reopened = AppStore(defaults: defaults, syncEnabled: false)
        XCTAssertEqual(reopened.competitionsByID[cup.id]?.name, cup.name)
        XCTAssertTrue(reopened.favLeagues.contains(cup.id))
        XCTAssertEqual(reopened.favTeams.map(\.id), [club.id])
        reopened.toggleLeague(cup.id)
        reopened.toggleFav(club)
        let cleared = AppStore(defaults: defaults, syncEnabled: false)
        XCTAssertFalse(cleared.favLeagues.contains(cup.id))
        XCTAssertTrue(cleared.favTeams.isEmpty)
    }
}
