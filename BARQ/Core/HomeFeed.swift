import Foundation

/// Pure, clock-injectable rules for the Home page (favorites hero, upcoming list, stars rotation).
/// All inputs are real backend data; tests inject fixtures + a fixed `now`.
enum HomeFeed {
    /// Statuses that mean "not started yet" (API-SPORTS). PST/CANC/ABD are excluded on purpose.
    static let notStarted: Set<String> = ["NS", "TBD"]
    static let heroWindow: TimeInterval = 3600

    struct Favorites: Equatable {
        var teams: Set<Int> = []
        var leagues: Set<Int> = []
        func followsClub(in f: Fixture) -> Bool {
            teams.contains(f.home.id) || teams.contains(f.away.id)
        }
    }

    /// Live (incl. HT, ET, BT, penalties), or not started and kicking off within 60 minutes.
    /// A match still "NS" shortly after its scheduled time (late status update) stays for up to 2 h.
    static let uiTest = ProcessInfo.processInfo.environment["FOTIQ_UI_TEST"] == "1"
    static func heroEligible(_ f: Fixture, now: Date) -> Bool {
        if f.isLive { return true }
        guard notStarted.contains(f.status.short) else { return false }
        let left = f.kickoff.timeIntervalSince(now)
        return left <= heroWindow && left > -7200
    }

    /// Stable order: live first, then soonest kickoff, then fixture id.
    static func hero(_ all: [Fixture], favorites: Favorites, now: Date) -> [Fixture] {
        dedupe(all).filter { favorites.followsClub(in: $0) && heroEligible($0, now: now) }.sorted { a, b in
            if a.isLive != b.isLive { return a.isLive }
            if a.ts != b.ts { return a.ts < b.ts }
            return a.id < b.id
        }
    }

    /// The day scoreboard wins over older calendar entries with the same fixture ID.
    static func clubFixture(_ club: Int, in fixtures: [Fixture], now: Date) -> Fixture? {
        dedupe(fixtures).filter { fixture in
            guard fixture.home.id == club || fixture.away.id == club else { return false }
            return fixture.isLive || (notStarted.contains(fixture.status.short) && fixture.kickoff > now)
        }.min { lhs, rhs in
            if lhs.isLive != rhs.isLive { return lhs.isLive }
            return (lhs.ts, lhs.id) < (rhs.ts, rhs.id)
        }
    }

    static func statusOrder(_ fixture: Fixture) -> Int {
        if fixture.isLive { return 0 }
        return notStarted.contains(fixture.status.short) ? 1 : 2
    }

    static func selectedFixtures(_ fixtures: [Fixture], leagues: Set<Int>) -> [Fixture] {
        return dedupe(fixtures).filter { leagues.contains($0.league.id) }.sorted { a, b in
            let first = statusOrder(a), second = statusOrder(b)
            if first != second { return first < second }
            if a.ts != b.ts { return first == 2 ? a.ts > b.ts : a.ts < b.ts }
            return a.id < b.id
        }
    }

    struct CompetitionGroup: Identifiable {
        var id: Int { league.id }
        let league: LeagueRef
        var matches: [Fixture]
    }

    struct ScheduleDay: Identifiable {
        let id: Date
        let competitions: [CompetitionGroup]
    }

    static let gulfCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = uae
        return calendar
    }()

    static func dayKey(offset: Int = 0, from now: Date = Date()) -> String {
        let parts = gulfCalendar.dateComponents([.year, .month, .day], from: now.addingTimeInterval(Double(offset) * 86400))
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func dayTitle(_ date: Date, now: Date) -> String {
        if gulfCalendar.isDate(date, inSameDayAs: now) { return L.s("اليوم") }
        if gulfCalendar.isDate(date, inSameDayAs: now.addingTimeInterval(86400)) { return L.s("غداً") }
        return uaeDate(date)
    }

    /// Current day feeds take precedence over the less frequently refreshed league schedules.
    static func schedule(_ fixtures: [Fixture], leagues: Set<Int>, now: Date) -> [ScheduleDay] {
        let start = gulfCalendar.startOfDay(for: now)
        let matches = dedupe(fixtures).filter { leagues.contains($0.league.id) && $0.kickoff >= start }
        let days = Dictionary(grouping: matches) { gulfCalendar.startOfDay(for: $0.kickoff) }
        return days.sorted { $0.key < $1.key }.map { day, fixtures in
            let groups = Dictionary(grouping: fixtures, by: { $0.league.id }).values.map { rows in
                let sorted = rows.sorted { ($0.ts, $0.id) < ($1.ts, $1.id) }
                return CompetitionGroup(league: sorted[0].league, matches: sorted)
            }.sorted { ($0.matches[0].ts, $0.id) < ($1.matches[0].ts, $1.id) }
            return ScheduleDay(id: day, competitions: groups)
        }
    }

    private static let arabicNames = [39: "الدوري الإنجليزي", 140: "الدوري الإسباني", 135: "الدوري الإيطالي",
        78: "الدوري الألماني", 61: "الدوري الفرنسي", 2: "دوري أبطال أوروبا", 3: "الدوري الأوروبي",
        307: "الدوري السعودي", 301: "دوري المحترفين الإماراتي", 1: "كأس العالم"]
    static func leagueName(_ league: LeagueRef, meta: LeagueMeta?, language: String) -> String {
        if language == "ar" {
            if let name = meta?.ar, !name.isEmpty { return name }
            if let name = arabicNames[league.id] { return name }
        }
        return FootballNames.label(.league,league.id,league.name,language:language)
    }

    /// Upcoming only (not started, kickoff in the future), soonest first, no duplicates.
    static func upcoming(_ all: [Fixture], leagues: Set<Int>, now: Date, limit: Int = 20) -> [Fixture] {
        Array(dedupe(all).filter { leagues.contains($0.league.id) && notStarted.contains($0.status.short) && $0.kickoff > now }
            .sorted { $0.ts != $1.ts ? $0.ts < $1.ts : $0.id < $1.id }.prefix(limit))
    }

    /// Keep what the user is looking at across refreshes; fall back to the first item only if it disappeared.
    static func keepSelection(_ current: Int?, in ids: [Int]) -> Int? {
        if let c = current, ids.contains(c) { return c }
        return ids.first
    }

    static func nextStar(_ current: Int?, in ids: [Int]) -> Int? {
        guard !ids.isEmpty else { return nil }
        guard let c = current, let i = ids.firstIndex(of: c) else { return ids.first }
        return ids[(i + 1) % ids.count]
    }

    /// "MM:SS" under an hour, "H:MM:SS" otherwise; "00:00" once kickoff time has passed.
    static func countdown(to kickoff: Date, now: Date) -> String {
        let s = max(0, Int(kickoff.timeIntervalSince(now).rounded(.up)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }

    static func dedupe(_ list: [Fixture]) -> [Fixture] {
        var seen = Set<Int>(); return list.filter { seen.insert($0.id).inserted }
    }

    /// Kickoff time always in UAE time (Asia/Dubai), as the spec requires.
    static let uae = TimeZone(identifier: "Asia/Dubai")!
    static func uaeTime(_ d: Date) -> String {
        let f = DateFormatter(); f.timeZone = uae; f.locale = Fmt.locale; f.dateFormat = "h:mm a"; return f.string(from: d)
    }
    static func uaeDate(_ d: Date) -> String {
        let f = DateFormatter(); f.timeZone = uae; f.locale = Fmt.locale; f.dateFormat = "EEE d MMM"; return f.string(from: d)
    }
}

/// /api/stars — players backed by real fixture stats (goals, assists or rating >= 7.5).
struct StarPlayer: Codable, Hashable, Identifiable {
    var id: Int
    var name: String
    var photo: String?
    var team: TeamRef
    var fixture: Int
    var league: String?
    var live: Bool?
    var rating: Double?
    var goals: Int
    var assists: Int
    var minutes: Int?
    var saves: Int?
    var penaltiesSaved: Int?
    var goalTime: EventTime?
    var assistTime: EventTime?
}
struct StarsResponse: Codable { var date: String; var fetchedAt: Double?; var stale: Bool?; var players: [StarPlayer] }
