import SwiftUI
import Charts

struct ClubView: View {
    let teamId: Int
    @Environment(AppStore.self) private var store
    @State private var t: TeamResponse?
    @State private var error: String?
    var body: some View {
        ScrollView {
            LoadState(value: t, error: error, retry: { await load() }) { t in
                // Instantiate match rows and glass surfaces only as they approach the viewport.
                // Eager layout of the full club history blocks accessibility snapshots on iOS 26.
                LazyVStack(spacing: 16) {
                    VStack(spacing: 10) {
                        RemoteImage(url: t.team?.logo, size: 96)
                        Text(t.team?.name ?? "").font(.title.bold())
                        HStack(spacing: 14) {
                            if let c = t.team?.country { Label(c, systemImage: "flag") }
                            if let y = t.team?.founded { Label(String(y), systemImage: "calendar") }
                            if let v = t.venue?.name { Label(v, systemImage: "sportscourt") }
                        }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        GlassEffectContainer(spacing: 10) {
                            HStack {
                                if let team = t.team {
                                    Button(store.isFav(team: team.id) ? "في المفضلة" : "أضف للمفضلة", systemImage: store.isFav(team: team.id) ? "star.fill" : "star") {
                                        store.toggleFav(TeamRef(id: team.id, name: team.name, logo: team.logo))
                                    }.buttonStyle(.glassProminent)
                                    Button(store.mutedTeams.contains(team.id) ? "الإشعارات مكتومة" : "الإشعارات مفعلة", systemImage: store.mutedTeams.contains(team.id) ? "bell.slash" : "bell") {
                                        store.toggleMuted(team.id)
                                    }.buttonStyle(.glass)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 22)
                    .glassEffect(.regular.tint(.blue.opacity(0.12)), in: .rect(cornerRadius: 30))

                    if let n = t.next, !n.isEmpty { SectionHeader(title: "المباريات القادمة", symbol: "clock"); ForEach(n) { MatchRow(f: $0) } }
                    if let l = t.last, !l.isEmpty { SectionHeader(title: "آخر النتائج", symbol: "flag.checkered"); ForEach(l) { MatchRow(f: $0) } }
                    if let s = t.squad, !s.isEmpty {
                        SectionHeader(title: "اللاعبون", symbol: "person.3")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96))], spacing: 10) {
                            ForEach(s) { p in
                                NavigationLink(value: Route.matchPlayer(p.id, PlayerOrigin(team: t.team.map { TeamRef(id: $0.id, name: $0.name, logo: $0.logo) }, league: t.squadLeague ?? (t.next?.first ?? t.last?.first)?.league, name: p.name, number: p.number, position: p.pos, photo: p.photo))) {
                                    VStack(spacing: 4) {
                                        RemoteImage(url: p.photo, fallback: "person.crop.circle", size: 56, circle: true)
                                        Text(p.name).font(.caption2.bold()).lineLimit(1)
                                        Text("\(p.number.map(String.init) ?? "-") · \(p.pos ?? "")").font(.caption2).foregroundStyle(.secondary)
                                    }.padding(8).frame(maxWidth: .infinity).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if let tr = t.transfers, !tr.isEmpty {
                        SectionHeader(title: "الانتقالات", symbol: "arrow.left.arrow.right")
                        ForEach(tr.indices, id: \.self) { i in
                            let x = tr[i]
                            HStack(spacing: 8) {
                                RemoteImage(url: x.out.logo, size: 24)
                                Image(systemName: "arrow.forward")
                                RemoteImage(url: x.in.logo, size: 24)
                                Text(x.player.name ?? "").font(.subheadline.bold()).lineLimit(1)
                                Spacer()
                                VStack(alignment: .trailing) { Text(x.date ?? "").font(.caption2.monospacedDigit()); Text(x.type ?? "").font(.caption2).foregroundStyle(.secondary) }
                            }.padding(10).glassEffect(.regular, in: .rect(cornerRadius: 14))
                        }
                    }
                    ForEach(["next", "last", "squad", "transfers"], id: \.self) { key in
                        if t.missing?.contains(key) == true || t.unpublished?.contains(key) == true {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(LocalizedStringKey(["next": "المباريات القادمة", "last": "آخر النتائج", "squad": "اللاعبون", "transfers": "الانتقالات"][key] ?? "")).font(.subheadline.bold())
                                if t.missing?.contains(key) == true {
                                    Text("تعذر تحديث هذا القسم").font(.footnote).foregroundStyle(.secondary)
                                    Button("إعادة المحاولة") { Task { await load(force: true) } }
                                } else {
                                    Text("لم ينشر المصدر هذه البيانات").font(.footnote).foregroundStyle(.secondary)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.padding(.horizontal).padding(.bottom, 30)
            }
        }
        .screenBackground()
        .navigationTitle(t?.team?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onFootballReconnect { if error != nil || t?.missing?.isEmpty == false { Task { await load(force: true) } } }
        .task(id: teamId) { await load() }
        .refreshable { await load(force: true) }
    }
    func load(force: Bool = false) async {
        do {
            let updated: TeamResponse = try await API.shared.get("/api/team/\(teamId)", maxAge: force ? 0 : 600)
            try Task.checkCancellation()
            guard updated.team?.id == teamId else { throw APIError.server("TEAM_NOT_FOUND") }
            t = updated; error = nil
        } catch {
            guard !Task.isCancelled else { return }
            if t == nil { t = await API.shared.saved("/api/team/\(teamId)", after: error) }
            self.error = error.localizedDescription
        }
    }
}

struct PlayerView: View {
    let playerId: Int
    var origin: PlayerOrigin? = nil
    @State private var profile: PlayerResponse?
    @State private var recent: [PlayerAppearance]?
    @State private var error: String?
    @State private var recentError: String?
    @State private var revision = 0

    private var stats: [PlayerSeasonStat] { profile?.stats ?? [] }
    private var relevant: PlayerSeasonStat? {
        stats.first { $0.league?.id == origin?.league?.id && $0.team?.id == origin?.team?.id } ?? stats.first
    }
    private var team: TeamRef? {
        if let t = profile?.player?.team ?? origin?.team { return t }
        guard let t = relevant?.team, let id = t.id, let name = t.name else { return nil }
        return TeamRef(id: id, name: name, logo: t.logo)
    }
    private var path: String {
        var parts = URLComponents()
        parts.path = "/api/player/\(playerId)"
        if let o = origin {
            var items: [URLQueryItem] = []
            if let n = o.league?.season { items.append(.init(name: "season", value: String(n))) }
            if let n = o.league?.id { items.append(.init(name: "league", value: String(n))) }
            if let n = o.team?.id { items.append(.init(name: "team", value: String(n))) }
            if let n = o.number { items.append(.init(name: "number", value: String(n))) }
            items.append(.init(name: "name", value: o.name))
            parts.queryItems = items
        }
        return parts.string ?? "/api/player/\(playerId)"
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let person = profile?.player?.name ?? origin?.name {
                    GlassCard {
                        VStack(spacing: 8) {
                            RemoteImage(url: profile?.player?.photo ?? origin?.photo, fallback: "person.crop.circle", size: 86, circle: true)
                            Text(verbatim: person).font(.title2.bold()).accessibilityIdentifier("player-profile-name")
                            if let team {
                                HStack { RemoteImage(url: team.logo, size: 22); Text(verbatim: team.name) }
                            }
                            HStack {
                                if let role = profile?.player?.position ?? origin?.position ?? relevant?.pos { Text(verbatim: role) }
                                if let n = profile?.player?.number ?? origin?.number { Text(verbatim: "#\(n)").monospacedDigit() }
                            }.font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity)
                    }
                }
                if let error {
                    Text(verbatim: error).font(.footnote).foregroundStyle(.secondary)
                    Button("إعادة المحاولة") { revision += 1 }.buttonStyle(.glass)
                }
                if let p = profile?.player {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeader(title: "المعلومات الشخصية", symbol: "person.text.rectangle")
                            information("العمر", p.age.map(String.init))
                            information("الجنسية", p.nationality)
                            information("الطول", p.height)
                            information("الوزن", p.weight)
                            information("القدم المفضلة", p.foot)
                        }
                    }
                    SectionHeader(title: "إحصائيات الموسم", symbol: "chart.bar")
                    if stats.isEmpty { Text("لم ينشر المصدر إحصائيات الموسم").font(.footnote).foregroundStyle(.secondary) }
                    ForEach(Array(stats.enumerated()), id: \.offset) { _, stat in StatBlock(s: stat, season: profile?.season) }
                } else if error == nil { ProgressView() }
                if let match = origin?.matchStats {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeader(title: "إحصائيات هذه المباراة", symbol: "sportscourt")
                            if let n = match.minutes { information("دقائق", String(n)) }
                            if let n = match.goals { information("الأهداف", String(n)) }
                            if let n = match.assists { information("الصناعة", String(n)) }
                            if let n = match.shots { information("تسديد", String(n)) }
                            if let n = match.saves { information("التصديات", String(n)) }
                            if let n = match.rating { information("تقييم", n) }
                        }
                    }
                }
                if profile?.player != nil {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeader(title: "آخر المباريات", symbol: "clock")
                            if let recent, !recent.isEmpty {
                                ForEach(recent) { game in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(verbatim: game.opponent).font(.subheadline.bold())
                                        Text(verbatim: [String(game.date.prefix(10)), game.league].compactMap { $0 }.joined(separator: " · ")).font(.caption2)
                                        HStack {
                                            if let n = game.minutes { Text(L.s("دقائق") + " \(n)") }
                                            if let n = game.goals { Text(L.s("الأهداف") + " \(n)") }
                                            if let n = game.assists { Text(L.s("الصناعة") + " \(n)") }
                                            if let n = game.rating { Text(L.s("تقييم") + " " + n) }
                                        }.font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            if let recentError {
                                Text(verbatim: recentError).font(.footnote)
                                Button("إعادة المحاولة") { revision += 1 }
                            } else if recent?.isEmpty == true { Text("لا توجد مشاركات منشورة").font(.footnote) }
                            else if recent == nil { ProgressView() }
                        }
                    }
                }
            }.padding(.horizontal).padding(.bottom, 24)
        }.screenBackground().navigationBarTitleDisplayMode(.inline)
        .onFootballReconnect { if error != nil || recentError != nil { revision += 1 } }
        .task(id: revision) { await load() }
        .refreshable { revision += 1 }
    }

    private func information(_ label: LocalizedStringKey, _ value: String?) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(verbatim: value ?? "—") }.font(.subheadline)
    }
    private func load() async {
        let key = path
        do {
            let data: PlayerResponse = try await API.shared.get(key, maxAge: 600, attempts: 2)
            try Task.checkCancellation()
            guard data.player?.id == playerId else { throw APIError.server("PLAYER_NOT_FOUND") }
            profile = data; error = nil
        } catch {
            guard !Task.isCancelled else { return }
            if profile == nil { profile = await API.shared.saved(key, after: error) }
            self.error = profile == nil ? error.localizedDescription : L.s("تعذر تحديث البيانات. المعروض آخر نسخة محمّلة") + " · " + error.localizedDescription
        }
        guard let p = profile?.player else { return }
        guard let league = origin?.league?.id ?? relevant?.league?.id, let season = origin?.league?.season ?? relevant?.league?.season ?? profile?.season,
              let club = team?.id else { recent = []; return }
        let recentPath = "/api/player/\(p.sourceId ?? p.id)/recent?league=\(league)&team=\(club)&season=\(season)"
        do {
            let data: PlayerAppearances = try await API.shared.get(recentPath, maxAge: 600, attempts: 2)
            try Task.checkCancellation()
            recent = data.matches; recentError = nil
        } catch {
            guard !Task.isCancelled else { return }
            if let saved: PlayerAppearances = await API.shared.saved(recentPath, after: error) { recent = saved.matches }
            recentError = error.localizedDescription
        }
    }
}

struct StatBlock: View {
    let s: PlayerSeasonStat
    var season: Int?
    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    RemoteImage(url: s.league?.logo, fallback: "trophy", size: 21)
                    Text(verbatim: s.league?.name ?? "—").font(.subheadline.bold())
                    Spacer()
                    if let year = s.league?.season ?? season { Text(verbatim: String(year)).font(.caption.monospacedDigit()) }
                }
                if let club = s.team?.name { Text(verbatim: club).font(.caption).foregroundStyle(.secondary) }
                let values: [(String,String?)] = [("المشاركات",s.apps.map(String.init)),("دقائق",s.minutes.map(String.init)),
                    ("الأهداف",s.goals.map(String.init)),("الصناعة",s.assists.map(String.init)),("تقييم",s.rating),
                    ("تسديد",s.shots.map(String.init)),("تمريرات مفتاحية",s.keyPasses.map(String.init)),
                    ("قطع",s.tackles.map(String.init)),("التصديات",s.saves.map(String.init)),
                    ("مراوغات",s.dribbles.map(String.init)),("على المرمى",s.sot.map(String.init))]
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))], spacing: 10) {
                    ForEach(values.indices, id: \.self) { i in
                        if i < 5 || values[i].1 != nil {
                            VStack { Text(verbatim: values[i].1 ?? "—").font(.headline.monospacedDigit())
                                Text(LocalizedStringKey(values[i].0)).font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }
    }
}
