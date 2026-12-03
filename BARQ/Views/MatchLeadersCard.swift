import SwiftUI

private struct SeasonLeader: Decodable {
    let id: Int
    let name: String
    let number: Int?
    let photo: String?
    let rating: Double?
    let goals: Int?
    let assists: Int?
    let apps: Int?

    func teammate(in lineup: Lineup?) -> LineupPlayer.P? {
        guard let lineup else { return nil }
        let roster = (lineup.startXI + (lineup.substitutes ?? [])).map(\.player)
        if let exact = roster.first(where: { $0.id == id }) { return exact }
        // ESPN and API-Football use different player IDs. Only accept a unique
        // match in this club's lineup, with the same shirt and complete surname.
        guard id >= 4_000_000_000, let number, number > 0 else { return nil }
        func parts(_ value: String) -> [String] {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .split { !$0.isLetter }.map(String.init)
        }
        let full = parts(name)
        let matches = roster.filter { player in
            guard let primary = player.id, (1..<4_000_000_000).contains(primary),
                  player.number == number, !full.isEmpty else { return false }
            let short = parts(player.name)
            if full == short { return true }
            return short.count >= 2 && short.first?.count == 1 && short.first?.first == full.first?.first &&
                short.dropFirst().elementsEqual(full.dropFirst())
        }
        return matches.count == 1 ? matches[0] : nil
    }
}

private struct SeasonLeaders: Decodable {
    let team: Int
    let league: Int
    let season: Int
    let leaders: [String: SeasonLeader]
}

struct MatchLeadersCard: View {
    let fixture: Fixture
    let lineups: [Lineup]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var role = "attack"
    @State private var squads: [Int: SeasonLeaders] = [:]
    @State private var failed: Set<Int> = []
    @State private var reasons: [Int:String] = [:]
    @State private var attempt = 0

    var body: some View {
        GlassCard {
            VStack(spacing: 12) {
                SectionHeader(title: "أهم اللاعبين", symbol: "person.2")
                Picker("المركز", selection: $role) {
                    Text("الهجوم").tag("attack")
                    Text("الوسط").tag("midfield")
                    Text("الدفاع").tag("defence")
                }.pickerStyle(.segmented)
                let home = squads[fixture.home.id]?.leaders[role]
                let away = squads[fixture.away.id]?.leaders[role]
                if home != nil || away != nil {
                    if typeSize.isAccessibilitySize {
                        HStack(alignment: .top) {
                            person(home, team: fixture.home)
                            person(away, team: fixture.away)
                        }
                        comparison(home, away)
                    } else {
                        HStack(alignment: .center, spacing: 6) {
                            person(home, team: fixture.home)
                            comparison(home, away)
                                .frame(minWidth: 125, idealWidth: 142, maxWidth: 170)
                            person(away, team: fixture.away)
                        }
                    }
                    if let season = fixture.league.season {
                        Text(verbatim: "\(fixture.league.label) · \(season)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                } else if fixture.league.season != nil && squads.count + failed.count < 2 {
                    ProgressView("تحميل إحصاءات اللاعبين").font(.caption).padding(.vertical, 10)
                } else if failed.isEmpty {
                    Text("لم ينشر المصدر إحصاءات لهذا المركز").font(.caption).foregroundStyle(.secondary)
                }
                if !failed.isEmpty {
                    if let reason = reasons[fixture.home.id] ?? reasons[fixture.away.id] { Text(verbatim: reason).font(.caption).foregroundStyle(.secondary) }
                    Button("إعادة المحاولة") { attempt += 1 }.font(.caption)
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("match-leaders-card")
        .onFootballReconnect { if !failed.isEmpty { attempt += 1 } }
        .task(id: attempt) {
            guard let season = fixture.league.season else { return }
            async let h: Void = load(fixture.home.id, season: season)
            async let a: Void = load(fixture.away.id, season: season)
            _ = await (h, a)
        }
    }

    @MainActor private func load(_ team: Int, season: Int) async {
        guard squads[team] == nil || failed.contains(team) else { return }
        failed.remove(team); reasons[team] = nil
        let path = "/api/match-leaders/\(team)?league=\(fixture.league.id)&season=\(season)"
        do {
            let data: SeasonLeaders = try await API.shared.get(path,
                                                              maxAge: 3600, attempts: 2)
            try Task.checkCancellation()
            guard data.team == team, data.league == fixture.league.id, data.season == season else { throw APIError.badResponse }
            squads[team] = data
        } catch {
            guard !Task.isCancelled else { return }
            if squads[team] == nil, let cached: SeasonLeaders = await API.shared.saved(path, after: error),
               cached.team == team, cached.league == fixture.league.id, cached.season == season { squads[team] = cached }
            failed.insert(team)
            reasons[team] = squads[team] == nil ? error.localizedDescription : L.s("تعذر تحديث البيانات. المعروض آخر نسخة محمّلة")
        }
    }

    private func person(_ leader: SeasonLeader?, team: TeamRef) -> some View {
        let rosterPlayer = leader?.teammate(in: lineups.first { $0.team.id == team.id })
        let photo = rosterPlayer?.portraitURL ?? leader?.photo
        return VStack(spacing: 6) {
            RemoteImage(url: photo,
                        fallback: "person.fill", size: 54, circle: true)
                .background(Color.primary.opacity(0.07), in: Circle())
                .overlay { Circle().strokeBorder(Color.primary.opacity(0.18)) }
                .overlay(alignment: .bottomTrailing) {
                    if let rating = leader?.rating {
                        Text(rating, format: .number.precision(.fractionLength(1)))
                            .font(.caption2.bold().monospacedDigit()).foregroundStyle(.black)
                            .padding(.horizontal, 5).background(Color("BrandGreen"), in: Capsule())
                            .accessibilityLabel(Text("التقييم") + Text(" ") + Text(rating, format: .number.precision(.fractionLength(1))))
                    }
                }
            if let leader {
                Text(verbatim: FootballNames.label(.player,leader.id,leader.name)).font(.caption.bold()).lineLimit(3)
                    .accessibilityIdentifier("match-leader-\(team.id)")
            } else if squads[team.id] == nil && !failed.contains(team.id) {
                ProgressView().controlSize(.small)
            } else {
                Text("—").foregroundStyle(.secondary)
            }
            Text(verbatim: team.label).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
        .playerLink(id: leader?.id, origin: PlayerOrigin(team: team, league: fixture.league, fixture: fixture.id,
            name: leader?.name ?? "", number: leader?.number ?? rosterPlayer?.number, position: rosterPlayer?.pos,
            photo: photo, matchStats: rosterPlayer?.matchStats))
        .accessibilityIdentifier("match-leader-link-\(team.id)")
    }

    private func comparison(_ home: SeasonLeader?, _ away: SeasonLeader?) -> some View {
        VStack(spacing: 8) {
            metric("الأهداف", home?.goals, away?.goals)
            metric("الصناعة", home?.assists, away?.assists)
            metric("المشاركات", home?.apps, away?.apps)
        }
    }

    private func metric(_ label: LocalizedStringKey, _ home: Int?, _ away: Int?) -> some View {
        HStack(spacing: 2) {
            value(home)
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                .frame(maxWidth: .infinity)
            value(away)
        }.accessibilityElement(children: .combine)
    }

    private func value(_ n: Int?) -> some View {
        Text(verbatim: n.map(String.init) ?? "—").font(.caption.bold().monospacedDigit())
            .padding(.horizontal, 3).frame(minWidth: 24, minHeight: 22)
            .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
}
