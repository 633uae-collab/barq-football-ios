import Foundation

/// Any JSON scalar (API-Football mixes ints, strings, "45%" and null).
enum JSONValue: Codable, Hashable {
    case int(Int), double(Double), string(String), bool(Bool), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else { self = .null }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    var text: String {
        switch self {
        case .int(let v): return String(v)
        case .double(let v): return String(format: "%.2f", v)
        case .string(let v): return v
        case .bool(let v): return v ? "1" : "0"
        case .null: return "0"
        }
    }
    var number: Double {
        switch self {
        case .int(let v): return Double(v)
        case .double(let v): return v
        case .string(let v): return Double(v.replacingOccurrences(of: "%", with: "")) ?? 0
        default: return 0
        }
    }
}

struct TeamRef: Codable, Hashable, Identifiable {
    var id: Int
    var name: String
    var logo: String?
    var winner: Bool?
}

struct FixtureStatus: Codable, Hashable {
    var long: String?
    var short: String
    var elapsed: Int?
    var extra: Int?
}

struct LeagueRef: Codable, Hashable {
    var id: Int
    var name: String
    var logo: String?
    var round: String?
    var country: String?
    var season: Int?
}

struct Goals: Codable, Hashable { var home: Int?; var away: Int? }

struct Fixture: Codable, Hashable, Identifiable {
    var id: Int
    var date: String
    var ts: Int
    var status: FixtureStatus
    var venue: String?
    var referee: String?
    var broadcast: String?
    var league: LeagueRef
    var home: TeamRef
    var away: TeamRef
    var goals: Goals
    var imp: Double?
    struct Periods: Codable, Hashable { var first: Int?; var second: Int? }
    var periods: Periods?
    var periodStart: Int? {
        switch status.short {
        case "1H": periods?.first
        case "2H": periods?.second
        default: nil
        }
    }

    static let liveCodes: Set<String> = ["1H", "HT", "2H", "ET", "BT", "P", "LIVE", "INT", "SUSP"]
    static let doneCodes: Set<String> = ["FT", "AET", "PEN", "AWD", "WO"]
    var isLive: Bool { Self.liveCodes.contains(status.short) }
    var isDone: Bool { Self.doneCodes.contains(status.short) }
    var isUpcoming: Bool { !isLive && !isDone }
    var kickoff: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
    var scoreText: String { "\(goals.home ?? 0) - \(goals.away ?? 0)" }
    var importance: Double { imp ?? 0 }
}

/// Deterministic ordering: live first, then importance desc, then kickoff, then id.
enum MatchSort {
    static func byImportance(_ list: [Fixture]) -> [Fixture] {
        list.sorted { a, b in
            if a.isLive != b.isLive { return a.isLive }
            if a.importance != b.importance { return a.importance > b.importance }
            if a.ts != b.ts { return a.ts < b.ts }
            return a.id < b.id
        }
    }
    /// Top N for the home carousel: today's best, filled with tomorrow's if needed.
    static func topN(today: [Fixture], tomorrow: [Fixture], n: Int = 5) -> [Fixture] {
        let t = byImportance(today.filter { !$0.isDone || $0.isLive })
        let fallbackToday = byImportance(today)
        var out = Array(t.prefix(n))
        if out.count < n { out += fallbackToday.filter { !out.contains($0) }.prefix(n - out.count) }
        if out.count < n { out += byImportance(tomorrow).prefix(n - out.count) }
        return out
    }
}

struct LeagueMeta: Codable, Hashable, Identifiable {
    var id: Int
    var name: String
    var ar: String?
    var logo: String?
    var country: String?
    var countryAr: String?
    var continent: String?
    var group: String?
    var season: Int?
    var type: String?
    var active: Bool?
    var displayName: String { L.lang == "en" ? FootballNames.label(.league,id,name) : ((ar?.isEmpty == false ? ar : nil) ?? FootballNames.label(.league,id,name)) }
}

struct FixturesResponse: Codable {
    var date: String
    var fetchedAt: Double?
    var stale: Bool?
    var leagues: [String: LeagueMeta]?
    var fixtures: [Fixture]
}

struct CatalogResponse: Codable {
    var total: Int?
    var order: [Int]?
    var continents: [String: String]?
    var leagues: [LeagueMeta]
}

struct MetaResponse: Codable { var usedToday: Int; var cap: Int; var today: String; var tz: String }

// MARK: Match center
struct EventTime: Codable, Hashable { var elapsed: Int?; var extra: Int? }
struct NamedRef: Codable, Hashable { var id: Int?; var name: String?; var photo: String? }
struct MatchEvent: Codable, Hashable {
    var time: EventTime
    var team: TeamRef
    var player: NamedRef?
    var assist: NamedRef?
    var type: String
    var detail: String?
    var comments: String?
}
struct LineupPlayer: Codable, Hashable {
    struct P: Codable, Hashable { var id: Int?; var name: String; var number: Int?; var pos: String?; var grid: String?; var photo: String?; var matchStats: PlayerMetrics? }
    var player: P
}
func validPortrait(_ raw: String?) -> String? {
    guard let raw, let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
          url.scheme == "https", url.host != nil else { return nil }
    return url.absoluteString
}

func portraitAddress(id: Int?, kind: String) -> String? {
    guard let id, (1..<4_000_000_000).contains(id) else { return nil }
    return "https://media.api-sports.io/football/\(kind)/\(id).png"
}

func playerPortraitAddress(_ id: Int?) -> String? {
    if let id, id > 4_000_000_000 {
        return "https://a.espncdn.com/i/headshots/soccer/players/full/\(id - 4_000_000_000).png"
    }
    return portraitAddress(id: id, kind: "players")
}
extension LineupPlayer.P {
    var lineupIdentity: String {
        id.map(String.init) ?? [name, number.map(String.init) ?? "", grid ?? ""].joined(separator: "|")
    }
    var alternatePortrait: String? { playerPortraitAddress(id) }
    var portraitURL: String? { validPortrait(photo) ?? alternatePortrait }
}

struct Lineup: Codable, Hashable {
    var status: String?
    var team: TeamRef
    var formation: String?
    var startXI: [LineupPlayer]
    var substitutes: [LineupPlayer]?
    var coach: NamedRef?
}
struct StatItem: Codable, Hashable { var type: String; var value: JSONValue? }
struct TeamStats: Codable, Hashable { var team: TeamRef; var statistics: [StatItem] }

struct MatchDetail: Codable {
    var fetchedAt: Double?
    var stale: Bool?
    var match: Fixture
    var events: [MatchEvent]
    var lineups: [Lineup]
    var statistics: [TeamStats]
    var standouts: [StarPlayer]?
    var players: [RatedTeam]?

    mutating func resolveLineupPhotos(previous: MatchDetail? = nil) {
        var prior: [Lineup] = []
        if let previous, previous.match.id == match.id, previous.match.home.id == match.home.id,
           previous.match.away.id == match.away.id, !["CANC", "PST", "ABD"].contains(match.status.short) {
            prior = previous.lineups
            // A live poll can temporarily omit one side or its entire statistics block.
            for side in previous.statistics where !side.statistics.isEmpty {
                guard side.team.id == match.home.id || side.team.id == match.away.id else { continue }
                if let i = statistics.firstIndex(where: { $0.team.id == side.team.id }) {
                    if statistics[i].statistics.isEmpty { statistics[i] = side }
                } else { statistics.append(side) }
            }
            if players?.isEmpty != false { players = previous.players }
            if standouts?.isEmpty != false { standouts = previous.standouts }
            for side in prior where !lineups.contains(where: { $0.team.id == side.team.id }) {
                lineups.append(side)
            }
        }
        for index in lineups.indices {
            let side = lineups[index].team.id
            let old = prior.first { $0.team.id == side }
            if let old {
                if lineups[index].startXI.isEmpty {
                    lineups[index].startXI = old.startXI
                    if lineups[index].formation == nil { lineups[index].formation = old.formation }
                }
                if lineups[index].substitutes == nil { lineups[index].substitutes = old.substitutes }
                if var coach = lineups[index].coach {
                    if let id = coach.id, id == old.coach?.id {
                        if coach.name?.isEmpty != false { coach.name = old.coach?.name }
                        if validPortrait(coach.photo) == nil { coach.photo = old.coach?.photo }
                    }
                    lineups[index].coach = coach
                } else { lineups[index].coach = old.coach }
            }
            let former = Dictionary(((old?.startXI ?? []) + (old?.substitutes ?? [])).compactMap { entry in
                entry.player.id.map { ($0, entry.player) }
            }, uniquingKeysWith: { first, _ in first })
            let entries = players?.first(where: { $0.team?.id == side })?.players ?? []
            let photos = Dictionary(entries.compactMap { player -> (Int, String)? in
                guard let id = player.id, let url = validPortrait(player.photo) else { return nil }
                return (id, url)
            }, uniquingKeysWith: { first, _ in first })
            func resolved(_ entry: LineupPlayer) -> LineupPlayer {
                var copy = entry
                if let id = copy.player.id {
                    if validPortrait(copy.player.photo) == nil { copy.player.photo = photos[id] ?? former[id]?.photo }
                    if copy.player.matchStats == nil { copy.player.matchStats = former[id]?.matchStats }
                }
                return copy
            }
            lineups[index].startXI = lineups[index].startXI.map(resolved)
            lineups[index].substitutes = lineups[index].substitutes?.map(resolved)
        }
    }

    struct RatedTeam: Codable {
        var team: NamedRef?
        var players: [RatedPlayer]?
    }
    struct RatedPlayer: Codable {
        var id: Int?
        var name: String?
        var photo: String?
        var rating: JSONValue?
    }
}

struct Prediction: Codable {
    struct Pct: Codable { var home: String?; var draw: String?; var away: String? }
    struct PTeam: Codable { var id: Int; var name: String; var logo: String?; var form: String? }
    struct PTeams: Codable { var home: PTeam; var away: PTeam }
    struct Pair: Codable { var home: String?; var away: String? }
    var fetchedAt: Double?
    var percent: Pct?
    var advice: String?
    var comparison: [String: Pair]?
    var teams: PTeams?
}

struct FixtureList: Codable { var fetchedAt: Double?; var fixtures: [Fixture] }

// MARK: Leagues
struct StandingRow: Codable, Hashable, Identifiable {
    struct Record: Codable, Hashable {
        struct G: Codable, Hashable { var `for`: Int?; var against: Int? }
        var played: Int?; var win: Int?; var draw: Int?; var lose: Int?; var goals: G?
    }
    var rank: Int
    var team: TeamRef
    var points: Int
    var goalsDiff: Int?
    var group: String?
    var form: String?
    var description: String?
    var all: Record?
    var id: Int { team.id }
}
struct StandingsResponse: Codable { var league: LeagueMeta?; var groups: [[StandingRow]]; var note: String? }

struct TopPlayer: Codable, Hashable, Identifiable {
    var id: Int; var name: String; var photo: String?; var team: TeamRef?
    var goals: Int?; var assists: Int?; var apps: Int?
}
struct TopPlayersResponse: Codable { var players: [TopPlayer]; var note: String? }

struct LeagueFixtures: Codable { var league: LeagueMeta?; var next: [Fixture]; var last: [Fixture]; var stale: Bool? }

// MARK: Team / Player
struct TeamInfo: Codable, Hashable { var id: Int; var name: String; var logo: String?; var country: String?; var founded: Int? }
struct VenueInfo: Codable, Hashable { var name: String?; var city: String?; var capacity: Int?; var image: String? }
struct SquadPlayer: Codable, Hashable, Identifiable { var id: Int; var name: String; var photo: String?; var number: Int?; var pos: String?; var age: Int? }
/// API-SPORTS returns null ids for free agents / unknown clubs and null league ids for some qualifiers.
struct LooseRef: Codable, Hashable { var id: Int?; var name: String?; var logo: String?; var season: Int? }
struct Transfer: Codable, Hashable {
    var player: NamedRef; var date: String?; var type: String?; var `in`: LooseRef; var out: LooseRef
}
struct TeamResponse: Codable {
    var team: TeamInfo?; var venue: VenueInfo?
    var next: [Fixture]?; var last: [Fixture]?; var squad: [SquadPlayer]?; var transfers: [Transfer]?
    var squadLeague: LeagueRef?; var missing: [String]?; var unpublished: [String]?
}
struct PlayerInfo: Codable, Hashable {
    var id: Int; var name: String; var firstname: String?; var lastname: String?; var age: Int?
    struct Birth: Codable, Hashable { var date: String? }
    var birth: Birth?; var birthDate: String?; var additionalPositions: [String]?
    var nationality: String?; var height: String?; var weight: String?; var photo: String?
    var foot: String?; var number: Int?; var position: String?; var team: TeamRef?; var sourceId: Int?
}
struct PlayerMetrics: Codable, Hashable {
    var minutes: Int?; var goals: Int?; var assists: Int?; var shots: Int?; var sot: Int?
    var saves: Int?; var tackles: Int?; var keyPasses: Int?; var rating: String?
}
struct PlayerSeasonStat: Codable, Hashable {
    var team: LooseRef?; var league: LooseRef?
    var apps: Int?; var starts: Int?; var minutes: Int?; var rating: String?; var pos: String?
    var goals: Int?; var assists: Int?; var shots: Int?; var sot: Int?; var passes: Int?; var keyPasses: Int?
    var accuracy: String?; var xG: Double?; var xA: Double?; var penaltyScored: Int?; var penaltyMissed: Int?
    var dribbles: Int?; var tackles: Int?; var yellow: Int?; var red: Int?; var saves: Int?
}
struct PlayerFollow: Codable, Hashable { let id: Int; let team: Int? }
struct PlayerDossier: Decodable {
    struct Stint: Decodable { var scope: String?; var asOf: String?; var team: LooseRef; var seasons: [Int]; var national: Bool?; var arrivals: [Arrival]?; var apps: Int?; var goals: Int?; var assists: Int? }
    struct Arrival: Decodable { var date: String?; var type: String? }
    struct Honour: Decodable { var name: String; var country: String?; var seasons: [String]; var individual: Bool? }
    struct Update: Decodable { var titleEn: String? = nil; var titleAr: String? = nil; var title: String; var date: String; var category: String; var detail: String?; var source: String; var url: String?; var fixtureId: Int? }
    struct Injury: Decodable { var type: String; var start: String; var end: String?; var confirmedReturn: String? }
    struct Valuation: Decodable { var year: Int; var value: Double; var currency: String }
    struct HeatPoint: Decodable { var x: Double; var y: Double; var weight: Double }
    var playerId: Int
    var seasons: [Int]?; var career: [Stint]?; var honours: [Honour]?
    var news: [Update]?; var injuries: [Injury]?; var valuations: [Valuation]?; var heatmap: [HeatPoint]?
    var matches: [PlayerAppearance]?
}
struct PlayerResponse: Codable { var player: PlayerInfo?; var stats: [PlayerSeasonStat]?; var season: Int? }
extension PlayerResponse {
    mutating func restoreMissingStats(from previous: PlayerResponse) -> Bool {
        guard let id = player?.id, id > 0, previous.player?.id == id,
              let year = season, previous.season == year,
              !(stats ?? []).contains(where: { !PlayerMetric.list($0).isEmpty }) else { return false }
        let rows = (previous.stats ?? []).filter { ($0.league?.season == nil || $0.league?.season == year) && !PlayerMetric.list($0).isEmpty }
        guard !rows.isEmpty else { return false }
        stats = rows
        return true
    }
}
struct PlayerAppearance: Codable, Identifiable {
    var id: Int; var date: String; var opponent: String; var league: String?; var fixture: Fixture?; var starter: Bool?; var opponentLogo: String?
    var minutes: Int?; var goals: Int?; var assists: Int?; var rating: String?
}
struct PlayerAppearances: Codable { var matches: [PlayerAppearance] }
struct PlayerOrigin: Hashable {
    var team: TeamRef?; var league: LeagueRef?; var fixture: Int?
    var name: String; var number: Int?; var position: String?; var photo: String?; var matchStats: PlayerMetrics?
}
// MARK: Search
struct SearchResponse: Codable {
    struct L: Codable, Hashable, Identifiable { var id: Int; var name: String; var en: String?; var logo: String? }
    struct T: Codable, Hashable, Identifiable { var id: Int; var name: String; var logo: String?; var country: String? }
    struct P: Codable, Hashable, Identifiable { var id: Int; var name: String; var photo: String?; var nationality: String?; var position: String? }
    var q: String
    var translated: String?
    var leagues: [L]; var teams: [T]; var players: [P]; var matches: [Fixture]
    var notes: [String]?; var missing: [String]?
}

// MARK: AI analyst
struct InsightMatch: Codable, Hashable { var home: String; var away: String; var homeLogo: String?; var awayLogo: String?; var league: String?; var score: String? }
struct Insight: Codable, Hashable, Identifiable {
    var id: Int; var fixture: Int; var minute: Int; var type: String; var level: String
    var team: String?; var title: String; var body: String
    var nums: [String: JSONValue]?
    var at: Double
    var match: InsightMatch?
    private var pressure: (String,String)? {
        guard type == "pressure", let team, let n=nums, let shots=n["shotsOnGoal"], let against=n["opponentShotsOnGoal"], let minutes=n["observedMinutes"] else { return nil }
        let club=FootballNames.label(.club,nil,team)
        return L.lang == "en"
            ? ("Shots on target · "+club, "\(club) had \(shots.text) shots on target against \(against.text) in the last \(minutes.text) observed minutes.")
            : ("تفوق في التسديد على المرمى · "+club, "سجّل \(club) \(shots.text) تسديدات على المرمى مقابل \(against.text) خلال آخر \(minutes.text) دقائق مرصودة.")
    }
    var displayTitle: String { pressure?.0 ?? L.s(title) }
    var displayBody: String { pressure?.1 ?? L.s(body) }
    var date: Date { Date(timeIntervalSince1970: at / 1000) }
    /// SF Symbol per insight type (no emoji anywhere).
    var symbol: String {
        switch type {
        case "pressure": return "flame"
        case "shift": return "arrow.left.arrow.right"
        case "possession": return "circle.lefthalf.filled"
        case "red": return "rectangle.portrait.fill"
        case "goal": return "soccerball.inverse"
        case "kickoff", "second": return "whistle"
        case "ht": return "pause.circle"
        case "ft": return "flag.checkered"
        default: return "brain.head.profile"
        }
    }
}
struct FeedResponse: Codable { var tracking: Int?; var insights: [Insight] }
struct Momentum: Codable, Hashable { var home: Double?; var away: Double? }
struct InsightsResponse: Codable {
    var status: String; var minute: Int?; var lastAt: Double?
    var insights: [Insight]
}
