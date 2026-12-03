import XCTest
import SwiftUI
@testable import BARQ

final class FootballLocalizationTests: XCTestCase {
    func testNamesByProviderIdentityInBothLanguages() {
        let cases=[(4000231050,"Raphinha","رافينيا"),(4000362150,"Lamine Yamal","لامين يامال"),
                   (4000231388,"Kylian Mbappé","كيليان مبابي"),(4000173896,"Mohamed Salah","محمد صلاح"),
                   (4000253989,"Erling Haaland","إيرلينغ هالاند"),(4000291281,"Jude Bellingham","جود بيلينغهام")]
        for (id,en,ar) in cases {
            XCTAssertEqual(FootballNames.label(.player,id,en,language:"ar"),ar)
            XCTAssertEqual(FootballNames.label(.player,id,en,language:"en"),en)
            XCTAssertEqual(FootballNames.query(ar),en)
        }
        XCTAssertEqual(FootballNames.label(.coach,7248,"Mikel Arteta",language:"ar"),"ميكيل أرتيتا")
        XCTAssertEqual(FootballNames.label(.club,529,"Barcelona",language:"ar"),"برشلونة")
    }
    func testSparseMatchRefreshPreservesSamePersonsPhotoAndMatchStatistics() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "real-match-1557453", withExtension: "json"))
        var original = try JSONDecoder().decode(MatchDetail.self, from: Data(contentsOf: url))
        original.resolveLineupPhotos()
        let id = try XCTUnwrap(original.lineups[0].startXI[0].player.id)
        let portrait = try XCTUnwrap(playerPortraitAddress(id))
        original.lineups[0].startXI[0].player.photo = portrait
        original.lineups[0].startXI[0].player.matchStats = PlayerMetrics(minutes: 80)
        var next = original
        next.players = nil
        next.lineups.removeLast()
        next.lineups[0].startXI[0].player.photo = nil
        next.lineups[0].startXI[0].player.matchStats = nil
        next.lineups[0].coach = nil
        next.resolveLineupPhotos(previous: original)
        XCTAssertEqual(next.lineups[0].startXI[0].player.photo, portrait)
        XCTAssertEqual(next.lineups[0].startXI[0].player.matchStats?.minutes, 80)
        XCTAssertEqual(next.lineups.map(\.coach), original.lineups.map(\.coach))

        next.lineups[0].coach = next.lineups[1].coach
        next.lineups[0].coach?.photo = nil
        next.lineups[0].startXI[0].player.matchStats = PlayerMetrics(minutes: 90)
        next.resolveLineupPhotos(previous: original)
        XCTAssertNil(next.lineups[0].coach?.photo)
        XCTAssertEqual(next.lineups[0].startXI[0].player.matchStats?.minutes, 90)

        next.match.id += 1
        next.lineups.removeAll()
        next.resolveLineupPhotos(previous: original)
        XCTAssertTrue(next.lineups.isEmpty)
    }

    func testSeparateVARDecisionsAndNoDecisionFromAnUnknownStatus() {
        let cases:[(String,VARDecision)] = [("Red card cancelled",.redCancelled),("Card upgrade cancelled",.upgradeCancelled),
            ("Red card confirmed",.redConfirmed),("Penalty confirmed",.penaltyConfirmed),("Penalty cancelled",.penaltyCancelled),
            ("Goal cancelled",.goalCancelled),("Goal confirmed",.goalConfirmed),("Check in progress",.reviewing),("VAR",.unspecified)]
        for (detail,expected) in cases { XCTAssertEqual(VARDecision(detail),expected) }
        XCTAssertEqual(VARDecision(nil),.unspecified)
        XCTAssertEqual(VARDecision("Unconfirmed penalty"),.unspecified)
        XCTAssertEqual(VARDecision("Goal not yet confirmed"),.unspecified)
    }

    @MainActor func testDecisionGraphicsAreDistinctForEachPublishedVerdict() throws {
        let outcomes:[VARDecision] = [.redCancelled,.upgradeCancelled,.redConfirmed,.penaltyConfirmed,.penaltyCancelled,.goalCancelled,.goalConfirmed]
        for direction in [LayoutDirection.leftToRight,.rightToLeft] {
            var images=Set<Data>()
            for verdict in outcomes {
                let mark=VARDecisionMark(decision:verdict).padding(8).background(Color.black)
                    .environment(\.colorScheme,.dark).environment(\.layoutDirection,direction)
                let renderer=ImageRenderer(content:mark)
                renderer.scale=3
                let png=try XCTUnwrap(renderer.uiImage?.pngData())
                XCTAssertTrue(images.insert(png).inserted)
            }
        }
    }
}
