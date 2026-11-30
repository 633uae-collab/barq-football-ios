import Foundation

/// One fixture is the boundary for every statistic and event displayed together.
enum MatchFootprint {
    struct Contributor: Identifiable {
        let id: Int
        let name: String
        var photo: String?
        var goals = 0
        var assists = 0
        var rating: Double?
        var events: [String] = []
        var goalTime: EventTime?
        var assistTime: EventTime?
        var saves = 0
        var penaltiesSaved = 0
        var dismissals = 0
        var score: Double {
            Double(3 * goals + 2 * assists + 2 * dismissals) + Double(penaltiesSaved) * 3 + Double(saves) * 0.35 + (rating ?? 0) / 2
        }
    }

    static func featured(_ fixtures: [Fixture], favorites: HomeFeed.Favorites, stats: [StarPlayer]) -> Fixture? {
        let covered = Set(stats.map(\.fixture))
        return MatchSort.byImportance(fixtures.filter { $0.isLive || ["FT", "AET", "PEN"].contains($0.status.short) })
            .max { a, b in
                func priority(_ f: Fixture) -> Int {
                    (favorites.followsClub(in: f) ? 8 : 0) + (f.isLive ? 4 : 0)
                        + (covered.contains(f.id) ? 2 : 0) + (favorites.leagues.contains(f.league.id) ? 1 : 0)
                }
                return priority(a) < priority(b)
            }
    }

    static func contributors(for fixture: Fixture, stats: [StarPlayer], detail: MatchDetail?) -> [Contributor] {
        let teams = [fixture.home.id, fixture.away.id]
        var rows: [Int: Contributor] = [:]
        var goals: [Int: Int] = [:], assists: [Int: Int] = [:]
        let matchStats = detail.flatMap { $0.match.id == fixture.id ? $0.standouts : nil } ?? []
        for player in stats + matchStats where player.fixture == fixture.id && teams.contains(player.team.id)
                && player.id > 0 && !player.name.isEmpty {
            var row = rows[player.id] ?? Contributor(id: player.id, name: player.name, photo: player.photo)
            row.goals = max(row.goals, player.goals)
            row.assists = max(row.assists, player.assists)
            row.saves = max(row.saves, player.saves ?? 0)
            row.penaltiesSaved = max(row.penaltiesSaved, player.penaltiesSaved ?? 0)
            row.goalTime = player.goalTime ?? row.goalTime
            row.assistTime = player.assistTime ?? row.assistTime
            row.rating = player.rating.flatMap { $0 > 0 && $0 <= 10 ? $0 : nil }
            if row.goals > 0 || row.assists > 0 || row.saves >= 3 || row.penaltiesSaved > 0 || (row.rating ?? 0) >= 7.5 { rows[row.id] = row }
        }
        if let detail, detail.match.id == fixture.id {
            for team in detail.players ?? [] {
                guard let teamID = team.team?.id, teams.contains(teamID) else { continue }
                for player in team.players ?? [] {
                    guard let id = player.id, id > 0, let name = player.name, !name.isEmpty,
                          let rating = player.rating?.number, rating > 0, rating <= 10 else { continue }
                    var row = rows[id] ?? Contributor(id: id, name: name, photo: player.photo)
                    row.rating = rating
                    row.photo = player.photo ?? row.photo
                    rows[id] = row
                }
            }
            var seen = Set<MatchEvent>()
            let events = detail.events.filter { teams.contains($0.team.id) && seen.insert($0).inserted }
            for event in events {
                let kind = event.detail?.lowercased() ?? ""
                let isGoal = event.type.lowercased() == "goal" && ["normal goal", "penalty"].contains(kind)
                let isRed = event.type.lowercased() == "card" && ["red card", "second yellow card"].contains(kind)
                if isGoal {
                    if event.comments?.range(of: "shoot[ -]?out", options: [.regularExpression, .caseInsensitive]) != nil { continue }
                    // A later VAR cancellation can name the same scorer and the original minute.
                    let annulled = events.contains { review in
                        review.type.lowercased() == "var" && (review.detail ?? "").lowercased().contains("goal cancelled")
                            && review.team.id == event.team.id && review.time == event.time
                            && (review.player?.id == nil || review.player?.id == event.player?.id)
                    }
                    if annulled { continue }
                }
                guard isGoal || isRed else { continue }
                func record(_ person: NamedRef?, _ label: String) -> Int? {
                    guard let id = person?.id, id > 0, let name = person?.name, !name.isEmpty else { return nil }
                    var row = rows[id] ?? Contributor(id: id, name: name, photo: nil)
                    let minute = event.time.elapsed.map { String($0) + (event.time.extra.map { "+" + String($0) } ?? "") + "′" }
                    row.events.append([L.s(label), minute].compactMap { $0 }.joined(separator: " "))
                    rows[id] = row
                    return id
                }
                if isRed {
                    if let id = record(event.player, "طرد") { rows[id]?.dismissals += 1 }
                } else {
                    if let id = record(event.player, "هدف") { goals[id, default: 0] += 1; rows[id]?.goalTime = event.time }
                    if let id = record(event.assist, "تمريرة حاسمة") { assists[id, default: 0] += 1; rows[id]?.assistTime = event.time }
                }
            }
        }
        return rows.values.map { entry in
            var row = entry
            row.goals = max(row.goals, goals[row.id] ?? 0)
            row.assists = max(row.assists, assists[row.id] ?? 0)
            if row.photo == nil { row.photo = "https://media.api-sports.io/football/players/\(row.id).png" }
            return row
        }.sorted { a, b in a.score != b.score ? a.score > b.score : a.id < b.id }
    }
}
