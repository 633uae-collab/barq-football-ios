import SwiftUI

/// Uses the same player card on Home and in the fixture it describes.
struct MatchImpactSection: View {
    let players: [StarPlayer]?
    var fixtures: [Fixture] = []
    var onHome = false
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionHeader(title: "بصمة اللقاء", symbol: "sparkles")
            if let players {
                if players.isEmpty {
                    Text("تظهر بصمات اللاعبين عند توفّر أحداث أو إحصائيات كافية")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("stars-empty")
                } else {
                    ForEach(Array(players.prefix(expanded ? players.count : 3)), id: \.appearanceID) { player in
                        let fixture = fixtures.first { $0.id == player.fixture }
                        NavigationLink(value: Route.player(player.id)) {
                            MatchImpactRow(player: player, fixture: fixture, onHome: onHome)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("star-player-\(player.appearanceID)")
                    }
                    if players.count > 3 {
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
                        } label: {
                            Label(expanded ? LocalizedStringKey("عرض أقل") : LocalizedStringKey("عرض المزيد"), systemImage: expanded ? "chevron.up" : "chevron.down")
                                .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("impact-expand")
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(onHome ? "stars-card" : "match-impact")
    }
}

private struct MatchImpactRow: View {
    let player: StarPlayer
    let fixture: Fixture?
    let onHome: Bool
    @ScaledMetric(relativeTo: .body) private var photoSize: CGFloat = 66

    var body: some View {
        let reason = player.impactReason
        HStack(spacing: 12) {
            LaunchPreparedPlayerPhoto(url: player.photo)
                .id(player.photo)
                .frame(width: min(photoSize, 88), height: min(photoSize, 88))
                .background(.white.opacity(0.08))
                .clipShape(.rect(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: player.name).font(.headline)
                if onHome {
                    Text(verbatim: fixture.map { "\($0.home.name) × \($0.away.name)" } ?? player.team.name)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Label(reason.label, systemImage: reason.icon)
                    .font(.caption.weight(.bold)).foregroundStyle(Color.accentColor)
                Text(verbatim: reason.text).font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
        .contentShape(.rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}

extension StarPlayer {
    var appearanceID: String { "\(fixture)-\(team.id)-\(id)" }

    var impactReason: (label: LocalizedStringKey, icon: String, text: String) {
        if let count = penaltiesSaved, count > 0 {
            let text = count == 1 ? L.s("تصدّى لركلة جزاء") : L.f("ركلات الجزاء التي تصدّى لها %@",
                count.formatted(.number.locale(Fmt.locale)))
            return ("تصدٍّ", "hand.raised.fill", text)
        }
        if goals > 0 {
            if let stamp = Self.clock(goalTime) { return ("هدف", "soccerball", L.f("سجّل في الدقيقة %@", stamp)) }
            let text = goals == 1 ? L.s("سجّل هدفًا في المباراة") : L.f("عدد الأهداف التي سجّلها %@", goals.formatted(.number.locale(Fmt.locale)))
            return ("هدف", "soccerball", text)
        }
        if assists > 0 {
            if let stamp = Self.clock(assistTime) { return ("صناعة", "arrowshape.turn.up.right.fill", L.f("صنع هدفًا في الدقيقة %@", stamp)) }
            let text = assists == 1 ? L.s("صنع هدفًا في المباراة") : L.f("عدد الأهداف التي صنعها %@", assists.formatted(.number.locale(Fmt.locale)))
            return ("صناعة", "arrowshape.turn.up.right.fill", text)
        }
        if let count = saves, count >= 3 {
            return ("تصدٍّ", "hand.raised.fill", L.f("عدد تصدّياته في المباراة %@", count.formatted(.number.locale(Fmt.locale))))
        }
        if let rating {
            let value = rating.formatted(.number.precision(.fractionLength(1)).locale(Fmt.locale))
            return ("التقييم", "star.fill", L.f("حصل على تقييم %@ من ١٠", value))
        }
        return ("مشاركة", "figure.soccer", L.s("شارك في المباراة"))
    }

    private static func clock(_ time: EventTime?) -> String? {
        guard let elapsed = time?.elapsed else { return nil }
        let base = elapsed.formatted(.number.locale(Fmt.locale))
        guard let extra = time?.extra, extra > 0 else { return base }
        return "\u{2066}" + base + "+" + extra.formatted(.number.locale(Fmt.locale)) + "\u{2069}"
    }
}

extension MatchDetail {
    /// Older servers and recorded fixtures may only contain the official event feed.
    var impactPlayers: [StarPlayer] {
        if let standouts { return standouts.filter { $0.fixture == match.id } }
        var players: [Int: StarPlayer] = [:]
        let ordered = events.sorted {
            ($0.time.elapsed ?? -1, $0.time.extra ?? 0) < ($1.time.elapsed ?? -1, $1.time.extra ?? 0)
        }
        var seen = Set<MatchEvent>()
        for event in ordered where seen.insert(event).inserted && event.type.lowercased() == "goal" &&
            event.comments?.range(of: "shoot[ -]?out", options: [.regularExpression, .caseInsensitive]) == nil &&
            ["normal goal", "penalty"].contains(event.detail?.lowercased() ?? "") {
            for (person, isAssist) in [(event.player, false), (event.assist, true)] {
                guard let id = person?.id, id > 0, let name = person?.name, !name.isEmpty else { continue }
                var p = players[id] ?? StarPlayer(id: id, name: name,
                    photo: "https://media.api-sports.io/football/players/\(id).png", team: event.team,
                    fixture: match.id, goals: 0, assists: 0)
                if isAssist {
                    p.assists += 1
                    p.assistTime = event.time
                } else {
                    p.goals += 1
                    p.goalTime = event.time
                }
                players[id] = p
            }
        }
        return players.values.sorted {
            let lhs = $0.goals * 3 + $0.assists * 2
            let rhs = $1.goals * 3 + $1.assists * 2
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        }
    }
}
