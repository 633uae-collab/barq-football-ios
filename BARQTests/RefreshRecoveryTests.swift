import XCTest
@testable import BARQ

final class RefreshRecoveryTests: XCTestCase {
    func testPartialRefreshAndZeroGoals() {
        let player = PlayerInfo(id: 42, name: "Test")
        let previous = PlayerResponse(player: player, stats: [PlayerSeasonStat(goals: 8)], season: 2026)
        var fresh = PlayerResponse(player: player, stats: [PlayerSeasonStat()], season: 2026)
        XCTAssertTrue(fresh.restoreMissingStats(from: previous))
        XCTAssertEqual(fresh.stats?.first?.goals, 8)
        fresh.stats = [PlayerSeasonStat(goals: 0)]
        XCTAssertFalse(fresh.restoreMissingStats(from: previous))
        XCTAssertEqual(fresh.stats?.first?.goals, 0)
    }

    func testNeverCopyAcrossPlayersOrSeasons() {
        let player = PlayerInfo(id: 42, name: "Test")
        let previous = PlayerResponse(player: player, stats: [PlayerSeasonStat(minutes: 90)], season: 2026)
        var fresh = PlayerResponse(player: player, season: 2025)
        XCTAssertFalse(fresh.restoreMissingStats(from: previous))
        fresh.season = 2026
        fresh.player?.id = 43
        XCTAssertFalse(fresh.restoreMissingStats(from: previous))
        XCTAssertNil(fresh.stats)
    }

    func testPortraitFallbackUsesValidSourceAndSeparateRoles() {
        let first = PortraitRequest(role: .player, id: 0, sourceID: 123, addresses: [])
        let second = PortraitRequest(role: .player, id: 123, sourceID: nil, addresses: ["https://example.org/photo.png"])
        let coach = PortraitRequest(role: .coach, id: 123, sourceID: nil, addresses: [])
        XCTAssertEqual(first.identity, "player:123")
        XCTAssertEqual(first.identity, second.identity)
        XCTAssertNotEqual(first.identity, coach.identity)
    }
}
