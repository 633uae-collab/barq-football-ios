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
                        Text(t.team?.label ?? "").font(.title.bold())
                        HStack(spacing: 14) {
                            if let c = t.team?.country { Label(FootballNames.country(c), systemImage: "flag") }
                            if let y = t.team?.founded { Label(String(y), systemImage: "calendar") }
                            if let v = t.venue?.name { Label(FootballNames.label(.venue,nil,v), systemImage: "sportscourt") }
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
                                        Text(p.label).font(.caption2.bold()).lineLimit(1)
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
                                Text(x.player.label() ?? "").font(.subheadline.bold()).lineLimit(1)
                                Spacer()
                                VStack(alignment: .trailing) { Text(x.date ?? "").font(.caption2.monospacedDigit()); Text(FootballTerm.value(x.type ?? "")).font(.caption2).foregroundStyle(.secondary) }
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
        .navigationTitle(t?.team?.label ?? "")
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
