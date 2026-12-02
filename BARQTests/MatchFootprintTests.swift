import XCTest
@testable import BARQ

final class MatchFootprintTests: XCTestCase {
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
