import Foundation

struct MatchStory: Hashable {
    let lines: [String]
    let source: String
    let sourceDate: Date?
    let url: URL?
}

struct MatchBrief: Decodable {
    let home: Int, away: Int, league: Int
    let utcDay: String, published: String, source: String, kind: String
    let fixtureId: Int?
    let url: URL
    let ar: [String], en: [String]

    func story(for f: Fixture, now: Date, english: Bool) -> MatchStory? {
        let stamp = ISO8601DateFormatter().string(from: f.kickoff).prefix(10)
        let lines = english ? en : ar
        guard f.home.id == home, f.away.id == away, f.league.id == league, utcDay == String(stamp),
              let date = BehindMatch.day(published), date <= now, date <= f.kickoff,
              fixtureId == nil || fixtureId == f.id,
              kind == "history" || (fixtureId == f.id && ((kind == "news" && now.timeIntervalSince(date) <= 7 * 86400)
                  || (kind == "fixtureAnnouncement" && f.kickoff.timeIntervalSince(date) <= 30 * 86400))),
              url.scheme == "https", url.host != nil, url.user == nil, !source.isEmpty,
              lines.count == 3, lines.allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.count <= 220 })
              else { return nil }
        return MatchStory(lines: lines, source: source, sourceDate: date, url: url)
    }
}

enum BehindMatch {
    static func day(_ iso: String) -> Date? {
        guard iso.count == 10 else { return nil }
        return ISO8601DateFormatter().date(from: iso + "T00:00:00Z")
    }

    static func story(_ d: MatchDetail, history: [Fixture], table: StandingsResponse?,
                      clubs: [TeamResponse] = [], now: Date) -> MatchStory? {
        let f = d.match
        func report(_ lines: [String], _ date: Date?) -> MatchStory {
            MatchStory(lines: lines, source: "API-SPORTS", sourceDate: date, url: nil)
        }
        let rows = [f.home.id, f.away.id]
        for lineup in d.lineups where rows.contains(lineup.team.id) && lineup.startXI.count == 11 {
            let rival = lineup.team.id == f.home.id ? f.away : f.home
            let starters = Set(lineup.startXI.compactMap { $0.player.id })
            let transfers = clubs.filter { $0.team?.id == lineup.team.id }.flatMap { $0.transfers ?? [] }
            let matches = transfers.compactMap { t -> (Transfer, Date)? in
                guard let id = t.player.id, starters.contains(id), t.in.id == lineup.team.id, t.out.id == rival.id,
                      let date = day(t.date ?? ""), date < min(now, f.kickoff) else { return nil }
                return (t, date)
            }
            if let (t, date) = matches.max(by: { $0.1 < $1.1 }), let name = t.player.name, !name.isEmpty {
                return report([L.f("يواجه %@ ناديه السابق %@ بقميص %@.", name, rival.name, lineup.team.name),
                    L.f("يسجّل ملف الانتقالات انتقاله بين الناديين في %@.", date.formatted(.dateTime.day().month().year().locale(Fmt.locale))),
                    L.f("وتضعه التشكيلة المعلنة ضمن الأساسيين أمام فريقه السابق في %@.", f.league.name)], date)
            }
        }

        let stage = f.league.round?.components(separatedBy: " - ").first?.lowercased() ?? ""
        let prior = history.filter { $0.id != f.id && $0.ts < f.ts && $0.kickoff < now
            && Set([$0.home.id, $0.away.id]) == Set(rows) && ["FT", "AET", "PEN"].contains($0.status.short)
        }.max { $0.ts < $1.ts }
        let last = prior.flatMap(previousMeeting)
        let shape: [String] = [f.home.id, f.away.id].compactMap { id in
            guard let side = d.lineups.first(where: { $0.team.id == id && $0.startXI.count == 11 }),
                  let shape = side.formation, !shape.isEmpty else { return nil }
            return "\u{2066}\(shape)\u{2069}"
        }

        if ["final", "finals", "semi-finals", "semi-final", "semifinals"].contains(stage) {
            let final = ["final", "finals"].contains(stage)
            let opener = final ? L.f("يلتقي %@ و%@ في نهائي %@.", f.home.name, f.away.name, f.league.name)
                : L.f("يتواجه %@ و%@ في نصف نهائي %@.", f.home.name, f.away.name, f.league.name)
            let setting = f.venue.flatMap { $0.isEmpty ? nil : L.f("تُقام المواجهة على ملعب %@.", $0) }
            if let context = last ?? setting {
                return report([opener, context, final ? L.s("هذه المرة يحمل الفائز الكأس.") : L.s("والرهان هذه المرة هو بلوغ المباراة النهائية.")], last == nil ? nil : prior?.kickoff)
            }
        }
        if ["regular season", "league stage", "league phase", "group stage"].contains(stage) || stage.hasPrefix("group ") {
            if f.status.short == "NS", f.kickoff > now, let season = f.league.season,
               table?.league?.id == f.league.id, table?.league?.season == season,
               let group = table?.groups.first(where: { group in rows.allSatisfy { id in group.contains { $0.team.id == id } } }),
               let home = group.first(where: { $0.team.id == f.home.id }),
               let away = group.first(where: { $0.team.id == f.away.id }) {
                let gap = abs(home.points - away.points)
                let leader = home.points > away.points ? home : away
                let chaser = home.points > away.points ? away : home
                if gap <= 3 {
                    let context = gap == 0 ? L.f("يتساوى الفريقان حاليًا في رصيد النقاط (%@).", String(home.points))
                        : L.f("رصيد %@ الآن %@ نقطة مقابل %@ لفريق %@.", leader.team.name, String(leader.points), String(chaser.points), chaser.team.name)
                    let stakes = gap == 0 ? L.s("وعلى هذا الرصيد، ينفرد الفائز بالتقدّم على منافسه بثلاث نقاط.")
                        : (gap == 3 ? L.f("وبهذا الفارق، يكفي الفوز لفريق %@ ليعادل رصيد منافسه.", chaser.team.name)
                                    : L.f("وبهذا الفارق، يستطيع %@ تجاوز منافسه بالنقاط إذا فاز.", chaser.team.name))
                    let places = L.f("يحتل %@ المركز %@ في المجموعة ذاتها التي يحتل فيها %@ المركز %@.", home.team.name, String(home.rank), away.team.name, String(away.rank))
                    return report([last ?? places, context, stakes], last == nil ? nil : prior?.kickoff)
                }
            }
        }
        if let previous = prior, let last, let h = previous.goals.home, let a = previous.goals.away {
            let when = previous.kickoff.formatted(.dateTime.day().month(.wide).year().locale(Fmt.locale))
            let setting = previous.venue.flatMap { $0.isEmpty ? nil : L.f("كانت تلك المواجهة على ملعب %@ في %@.", $0, when) }
                ?? L.f("يعود ذلك اللقاء إلى %@.", when)
            let angle = h == a || previous.status.short == "PEN"
                ? L.f("فهل يستطيع أحد الفريقين حسم اللقاء هذه المرة في %@؟", f.league.name)
                : L.f("فهل ينجح %@ في قلب نتيجة المواجهة السابقة؟", (h < a ? previous.home : previous.away).name)
            return report([last, setting, angle], previous.kickoff)
        }
        if shape.count == 2 {
            return report([L.f("تُظهر تشكيلة %@ المعلنة الرسم %@.", f.home.name, shape[0]),
                L.f("وعلى الجانب الآخر، اختار %@ الرسم %@.", f.away.name, shape[1]),
                shape[0] == shape[1] ? L.s("ومع تماثل الرسمين، كيف يصنع أحد الفريقين زيادة عددية في الوسط؟")
                    : L.s("فأين تظهر المساحة الأولى حين يتقابل هذان الرسمان؟")], nil)
        }
        return nil
    }

    private static func previousMeeting(_ f: Fixture) -> String? {
        if f.status.short == "PEN" {
            guard let winner = [f.home, f.away].first(where: { $0.winner == true }) else { return nil }
            return L.f("حسم %@ آخر مواجهة مسجّلة بين الفريقين بركلات الترجيح.", winner.name)
        }
        guard let h = f.goals.home, let a = f.goals.away else { return nil }
        if h == a { return L.f("انتهت آخر مواجهة مسجّلة بين الفريقين بالتعادل %@ مقابل %@.", String(h), String(a)) }
        let (winner, loser) = h > a ? (f.home, f.away) : (f.away, f.home)
        return L.f("فاز %@ على %@ في آخر مواجهة مسجّلة بينهما بنتيجة %@ مقابل %@.", winner.name, loser.name, String(max(h, a)), String(min(h, a)))
    }
}
