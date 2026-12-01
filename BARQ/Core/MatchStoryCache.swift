import Foundation

actor MatchStoryCache {
    static let shared = MatchStoryCache()
    typealias Lookup = (MatchDetail, Date) async -> MatchStory?
    private struct Entry { let story: MatchStory?; let expires: Date }
    private var entries: [String: Entry] = [:]
    private var pending: [String: Task<MatchStory?, Never>] = [:]
    private let lookup: Lookup
    init(lookup: @escaping Lookup = MatchStoryCache.resolve) { self.lookup = lookup }

    static func key(_ d: MatchDetail) -> String {
        let f = d.match
        let sides = d.lineups.map { side in
            "\(side.team.id):\(side.formation ?? ""):" + side.startXI.compactMap { $0.player.id }.map(String.init).joined(separator: ",")
        }.joined(separator: ";")
        return "\(L.lang):\(f.id):\(f.league.id):\(f.home.id):\(f.away.id):\(f.ts):\(f.status.short):\(sides)"
    }

    func story(for d: MatchDetail, now: Date = Date()) async -> MatchStory? {
        let key = Self.key(d)
        if let hit = entries[key], hit.expires > now { return hit.story }
        if let task = pending[key] { return await task.value }
        let lookup = self.lookup
        let task = Task { await lookup(d, now) }
        pending[key] = task
        let value = await task.value
        pending[key] = nil
        entries = entries.filter { $0.value.expires > now }
        if entries.count >= 80, let oldest = entries.min(by: { $0.value.expires < $1.value.expires }) {
            entries.removeValue(forKey: oldest.key)
        }
        let lifetime: TimeInterval = value == nil ? 90 : (d.match.kickoff.timeIntervalSince(now) <= 3600 ? 300 : 1800)
        entries[key] = Entry(story: value, expires: min(d.match.kickoff, now.addingTimeInterval(lifetime)))
        return value
    }

    static func resolve(_ d: MatchDetail, _ now: Date) async -> MatchStory? {
        let f = d.match
        if let story = await MatchBriefCatalog.shared.story(for: f, now: now) { return story }
        async let history: FixtureList? = try? API.shared.get("/api/h2h/\(f.home.id)/\(f.away.id)", maxAge: 3600, attempts: 1)
        async let table = standings(f)
        async let teams = confirmedLineupClubs(d)
        return await BehindMatch.story(d, history: history?.fixtures ?? [], table: table, clubs: teams, now: now)
    }

    private static func standings(_ f: Fixture) async -> StandingsResponse? {
        guard f.status.short == "NS", let season = f.league.season else { return nil }
        return try? await API.shared.get("/api/standings/\(f.league.id)?season=\(season)", maxAge: 300, attempts: 1)
    }

    private static func confirmedLineupClubs(_ d: MatchDetail) async -> [TeamResponse] {
        let sides = [d.match.home.id, d.match.away.id]
        let teams = Set(d.lineups.filter { $0.startXI.count == 11 && sides.contains($0.team.id) }.map { $0.team.id })
        return await withTaskGroup(of: TeamResponse?.self) { group in
            for team in teams {
                group.addTask { try? await API.shared.get("/api/team/\(team)", maxAge: 3600, attempts: 1) }
            }
            var clubs: [TeamResponse] = []
            for await club in group { if let club { clubs.append(club) } }
            return clubs
        }
    }
}

/// The editorial index contains reviewed, attributed prose only. API evidence covers
/// the rest of the schedule. One cached index serves all fixtures and both languages.
private actor MatchBriefCatalog {
    static let shared = MatchBriefCatalog()
    private let bundled: [MatchBrief] = {
        guard let file = Bundle.main.url(forResource: "match-briefs", withExtension: "json"),
              let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([MatchBrief].self, from: data)) ?? []
    }()
    private var remote: [MatchBrief] = []
    private var refreshAt = Date.distantPast
    private var pending: Task<[MatchBrief]?, Never>?

    func story(for f: Fixture, now: Date) async -> MatchStory? {
        if now >= refreshAt && UserDefaults.standard.string(forKey: "apiOverride") == nil {
            if let pending {
                if let update = await pending.value { remote = update }
            }
            else {
                let task = Task { () -> [MatchBrief]? in
                    guard let url = URL(string: "https://raw.githubusercontent.com/633uae-collab/barq-football-ios/codex/fotiq-home-135-4/BARQ/Resources/match-briefs.json") else { return nil }
                    var req = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 3)
                    req.setValue("application/json", forHTTPHeaderField: "Accept")
                    guard let (data, response) = try? await URLSession.shared.data(for: req),
                          (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 512_000 else { return nil }
                    return try? JSONDecoder().decode([MatchBrief].self, from: data)
                }
                pending = task
                let result = await task.value
                if let result { remote = result }
                refreshAt = now.addingTimeInterval(result == nil ? 300 : 1800)
                pending = nil
            }
        }
        let candidates = (remote + bundled).filter { $0.home == f.home.id && $0.away == f.away.id && $0.league == f.league.id }
        let ranked = candidates.sorted {
            if ($0.kind == "history") != ($1.kind == "history") { return $0.kind != "history" }
            return $0.published > $1.published
        }
        return ranked.lazy.compactMap { $0.story(for: f, now: now, english: L.lang == "en") }.first
    }
}
