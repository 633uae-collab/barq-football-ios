import XCTest
import ActivityKit
@testable import BARQ

/// Verifies the APNs payloads produced by backend-addons/push.js (dumped from a real fixture into Payloads/)
/// decode into the exact Swift types the app and widget use.
final class PushPayloadTests: XCTestCase {
    func payload(_ name: String) throws -> [String: Any] {
        let b = Bundle(for: Self.self)
        let url = try XCTUnwrap(b.url(forResource: name, withExtension: nil) ?? b.url(forResource: name, withExtension: nil, subdirectory: "Payloads"), "missing \(name)")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    func aps(_ name: String) throws -> [String: Any] { try XCTUnwrap(payload(name)["aps"] as? [String: Any]) }
    func decode<T: Decodable>(_ o: Any, _ t: T.Type) throws -> T { try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: o)) }

    func testContentStateRoundTrip() throws {
        let s = MatchActivityAttributes.ContentState(homeGoals: 2, awayGoals: 1, minute: 63, status: "2H", lastEvent: "هدف - صلاح 63'", insight: "ضغط")
        let back = try JSONDecoder().decode(MatchActivityAttributes.ContentState.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(s, back)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["homeGoals", "awayGoals", "minute", "status", "lastEvent", "insight"])
    }
    func testLiveUpdatePayloadDecodes() throws {
        let a = try aps("live-update.json")
        XCTAssertEqual(a["event"] as? String, "update")
        XCTAssertNotNil(a["timestamp"] as? Int)
        let s = try decode(XCTUnwrap(a["content-state"]), MatchActivityAttributes.ContentState.self)
        XCTAssertEqual(s.status, "2H")
    }
    func testLiveEndPayload() throws {
        let a = try aps("live-end.json")
        XCTAssertEqual(a["event"] as? String, "end")
        XCTAssertNotNil(a["dismissal-date"])
        _ = try decode(XCTUnwrap(a["content-state"]), MatchActivityAttributes.ContentState.self)
    }
    func testPushToStartPayload() throws {
        let a = try aps("push-to-start.json")
        XCTAssertEqual(a["event"] as? String, "start")
        XCTAssertEqual(a["attributes-type"] as? String, String(describing: MatchActivityAttributes.self))
        let attrs = try decode(XCTUnwrap(a["attributes"]), MatchActivityAttributes.self)
        XCTAssertGreaterThan(attrs.fixtureId, 0)
        _ = try decode(XCTUnwrap(a["content-state"]), MatchActivityAttributes.ContentState.self)
        XCTAssertNotNil(a["alert"])
    }
    func testAlertPayloadDeepLinksToFixture() throws {
        let p = try payload("alert.json")
        let fixture = try XCTUnwrap(p["fixture"] as? Int)
        let alert = try XCTUnwrap((p["aps"] as? [String: Any])?["alert"] as? [String: Any])
        XCTAssertFalse((alert["title"] as? String ?? "").isEmpty)
        XCTAssertEqual((p["aps"] as? [String: Any])?["thread-id"] as? String, "fixture-\(fixture)")
    }
    func testLocalNotificationMatchesAPNsShape() throws {
        let i = Insight(id: 7, fixture: 99, minute: 50, type: "red", level: "high", team: nil, title: "t", body: "b", nums: nil, at: 0, match: nil)
        let c = Notifier.content(for: i)
        XCTAssertEqual(c.threadIdentifier, "fixture-99")
        XCTAssertEqual(c.userInfo["fixture"] as? Int, 99)
        XCTAssertEqual(c.interruptionLevel, .timeSensitive)
    }
    func testDensityFilter() {
        func ins(_ t: String, _ l: String) -> Insight { Insight(id: 1, fixture: 1, minute: 1, type: t, level: l, team: nil, title: "", body: "", nums: nil, at: 0, match: nil) }
        XCTAssertTrue(Notifier.allowed(ins("ft", "low"), density: 0))
        XCTAssertFalse(Notifier.allowed(ins("pressure", "high"), density: 0))
        XCTAssertTrue(Notifier.allowed(ins("pressure", "high"), density: 1))
        XCTAssertFalse(Notifier.allowed(ins("possession", "medium"), density: 1))
        XCTAssertTrue(Notifier.allowed(ins("possession", "medium"), density: 2))
        XCTAssertTrue(Notifier.allowed(ins("goal", "low"), density: 0))
        XCTAssertTrue(Notifier.allowed(ins("kickoff", "low"), density: 0))
        XCTAssertTrue(Notifier.allowed(ins("red", "low"), density: 0))
        XCTAssertFalse(Notifier.allowed(ins("ht", "low"), density: 0))
        XCTAssertTrue(Notifier.allowed(ins("ht", "low"), density: 1))
        XCTAssertFalse(Notifier.allowed(ins("second", "low"), density: 0))
        XCTAssertTrue(Notifier.allowed(ins("second", "low"), density: 1))
    }
    func testMutedFavoriteIsSilentUnlessTheMatchIsSaved() {
        let match = InsightMatch(home: "Liverpool", away: "Arsenal", homeLogo: nil, awayLogo: nil, league: nil, score: nil)
        let i = Insight(id: 1, fixture: 9, minute: 3, type: "goal", level: "high", team: "Liverpool", title: "t", body: "b", nums: nil, at: 0, match: match)
        XCTAssertFalse(Notifier.allowed(i, density: 2, favoriteNames: ["Liverpool"], mutedNames: ["Liverpool"], fixtureSaved: false))
        XCTAssertTrue(Notifier.allowed(i, density: 2, favoriteNames: ["Liverpool"], mutedNames: ["Liverpool"], fixtureSaved: true))
        XCTAssertTrue(Notifier.allowed(i, density: 2, favoriteNames: ["Liverpool", "Arsenal"], mutedNames: ["Liverpool"], fixtureSaved: false))
        XCTAssertTrue(Notifier.allowed(i, density: 0, favoriteNames: [], mutedNames: [], fixtureSaved: false))
    }
    func testStateFromRealEvents() throws {
        let j = #"{"match":{"id":1,"date":"","ts":0,"status":{"short":"2H","elapsed":70},"league":{"id":1,"name":"L"},"home":{"id":1,"name":"A"},"away":{"id":2,"name":"B"},"goals":{"home":1,"away":0}},"events":[{"time":{"elapsed":12},"team":{"id":1,"name":"A"},"player":{"id":4000173896,"name":"Mohamed Salah"},"type":"Goal","detail":"Normal Goal"},{"time":{"elapsed":40},"team":{"id":2,"name":"B"},"type":"subst"}],"lineups":[],"statistics":[]}"#
        let d = try JSONDecoder().decode(MatchDetail.self, from: Data(j.utf8))
        let s = MatchActivityAttributes.ContentState.from(d)
        XCTAssertEqual(s.minute, 70); XCTAssertEqual(s.homeGoals, 1); XCTAssertEqual(s.lastEvent, (L.lang == "en" ? "Goal - Mohamed Salah 12'" : "هدف - محمد صلاح 12'"))
    }
    func testLiveUpdateKeepsLastEventWhenTheNewPayloadHasNone() throws {
        let earlier = #"{"match":{"id":1,"date":"","ts":0,"status":{"short":"2H","elapsed":70},"league":{"id":1,"name":"L"},"home":{"id":1,"name":"A"},"away":{"id":2,"name":"B"},"goals":{"home":1,"away":0}},"events":[{"time":{"elapsed":70},"team":{"id":2,"name":"B"},"type":"Card","detail":"Yellow Card"},{"time":{"elapsed":12},"team":{"id":1,"name":"A"},"player":{"id":4000173896,"name":"Mohamed Salah"},"type":"Goal","detail":"Normal Goal"}],"lineups":[],"statistics":[]}"#
        let withGoal = try JSONDecoder().decode(MatchDetail.self, from: Data(earlier.utf8))
        let added = earlier.replacingOccurrences(of: "\"elapsed\":70", with: "\"elapsed\":90,\"extra\":4")
        let stoppage = try JSONDecoder().decode(MatchDetail.self, from: Data(added.utf8))
        XCTAssertEqual(MatchActivityAttributes.ContentState.from(stoppage).lastEvent, L.lang == "en" ? "Yellow Card - B 90+4'" : "بطاقة صفراء - ب 90+4'")
        XCTAssertEqual(MatchActivityAttributes.ContentState.from(withGoal).lastEvent, (L.lang == "en" ? "Yellow Card - B 70'" : "بطاقة صفراء - ب 70'"))
        let empty = #"{"match":{"id":1,"date":"","ts":0,"status":{"short":"2H","elapsed":71},"league":{"id":1,"name":"L"},"home":{"id":1,"name":"A"},"away":{"id":2,"name":"B"},"goals":{"home":1,"away":0}},"events":[],"lineups":[],"statistics":[]}"#
        let blank = try JSONDecoder().decode(MatchDetail.self, from: Data(empty.utf8))
        let existing = MatchActivityAttributes.ContentState(homeGoals: 1, awayGoals: 0, minute: 70, status: "2H", lastEvent: (L.lang == "en" ? "Goal - Mohamed Salah 12'" : "هدف - محمد صلاح 12'"), insight: "ضغط")
        let next = LiveActivities.nextState(existing: existing, detail: blank)
        XCTAssertEqual(next.minute, 71)
        XCTAssertEqual(next.lastEvent, (L.lang == "en" ? "Goal - Mohamed Salah 12'" : "هدف - محمد صلاح 12'"))
        XCTAssertEqual(next.insight, "ضغط")
        let replaced = LiveActivities.nextState(existing: existing, detail: withGoal, insight: "جديد")
        XCTAssertEqual(replaced.lastEvent, (L.lang == "en" ? "Yellow Card - B 70'" : "بطاقة صفراء - ب 70'"))
        XCTAssertEqual(replaced.insight, "جديد")
    }

    // Real backend responses (API-SPORTS via BARQ server) captured 2026-11-01; regression for null ids in transfers / league.
    func raw(_ n: String) throws -> Data {
        let b = Bundle(for: Self.self)
        return try Data(contentsOf: XCTUnwrap(b.url(forResource: n, withExtension: "json")))
    }
    func testRealTeamDecodes() throws {
        let t = try JSONDecoder().decode(TeamResponse.self, from: raw("real-team-40"))
        XCTAssertEqual(t.team?.id, 40); XCTAssertFalse(t.squad?.isEmpty ?? true)
    }
    func testRealPlayerDecodes() throws {
        let p = try JSONDecoder().decode(PlayerResponse.self, from: raw("real-player-1100"))
        XCTAssertEqual(p.player?.id, 1100); XCTAssertFalse(p.stats?.isEmpty ?? true)
    }
    func testRealMatchDecodes() throws {
        let m = try JSONDecoder().decode(MatchDetail.self, from: raw("real-match-1557453"))
        XCTAssertEqual(m.match.id, 1557453)
        _ = MatchActivityAttributes.ContentState.from(m)
    }
}
