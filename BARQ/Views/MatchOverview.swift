import SwiftUI

struct MatchKickoff: View {
    let f: Fixture

    var body: some View {
        TimelineView(.explicit([Date.distantPast, f.kickoff.addingTimeInterval(-86400), f.kickoff])) { _ in
            let now = Date()
            VStack(spacing: 4) {
                if MatchCountdown.isVisible(f, now: now) {
                    TimelineView(.periodic(from: now, by: 1)) { tick in
                        let n = max(0, Int(ceil(f.kickoff.timeIntervalSince(tick.date))))
                        VStack(spacing: 3) {
                            Text(Fmt.dayString(tick.date) == Fmt.dayString(f.kickoff) ? "اليوم" : "غداً")
                                .font(.caption.weight(.medium))
                            Text(verbatim: String(format: "%02d:%02d:%02d", n / 3600, n / 60 % 60, n % 60))
                                .font(.system(.title2, design: .rounded, weight: .bold).monospacedDigit())
                                .environment(\.layoutDirection, .leftToRight)
                                .accessibilityIdentifier("match-countdown")
                        }
                    }
                } else if now >= f.kickoff {
                    Text(verbatim: f.status.long ?? f.status.short).font(.caption)
                } else {
                    Text(Fmt.dateLabel(f.kickoff)).font(.caption).foregroundStyle(.secondary)
                }
                Text(verbatim: Fmt.time(f.kickoff)).font(.subheadline.weight(.medium).monospacedDigit())
                    .accessibilityIdentifier("match-kickoff-time")
            }
        }
    }
}

private struct VoteResult: Decodable {
    var counts: [String: Int]
    var total: Int { counts.values.reduce(0, +) }
}

struct MatchVoteCard: View {
    let fixture: Fixture
    @State private var result: VoteResult?
    @State private var busy = false
    @State private var voteFailed = false
    @AppStorage private var selected: String
    @AppStorage("match-poll-voter") private var voter = ""

    init(fixture: Fixture) {
        self.fixture = fixture
        _selected = AppStorage(wrappedValue: "", "match-poll-pick-\(fixture.id)")
    }

    private var path: String { "/api/match/\(fixture.id)/votes" }
    var body: some View {
        TimelineView(.explicit([Date.distantPast, fixture.kickoff])) { _ in
            let open = fixture.status.short == "NS" && Date() < fixture.kickoff
            VStack(spacing: 8) {
                Divider()
                Text("من سيفوز؟").font(.subheadline.bold())
                HStack(alignment: .top, spacing: 6) {
                    option("home", fixture.home.name, open)
                    option("draw", L.s("تعادل"), open)
                    option("away", fixture.away.name, open)
                }
                if voteFailed {
                    Button("تعذّر تحديث التصويت · إعادة المحاولة") { Task { await refresh() } }
                        .font(.caption2).disabled(busy)
                }
            }
        }.task(id: fixture.id) { await refresh() }
    }

    private func option(_ key: String, _ title: String, _ open: Bool) -> some View {
        Button {
            guard !busy, open else { return }
            busy = true
            Task {
                defer { busy = false }
                if voter.isEmpty { voter = UUID().uuidString }
                do {
                    try await API.shared.send("PUT", path, body: ["voter": voter, "choice": key])
                    selected = key
                    await refresh()
                } catch { voteFailed = true }
            }
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(selected == key ? Color("BrandGreen").opacity(0.15) : Color.primary.opacity(0.045))
                    Circle().strokeBorder(selected == key ? Color("BrandGreen") : Color.primary.opacity(0.16),
                                          lineWidth: selected == key ? 2.5 : 1)
                    if let result, result.total > 0, let count = result.counts[key] {
                        Text(Double(count) / Double(result.total), format: .percent.precision(.fractionLength(0)))
                            .font(.caption.bold().monospacedDigit())
                    } else {
                        Image(systemName: selected == key ? "checkmark" : (key == "draw" ? "equal" : "shield"))
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                }.frame(width: 40, height: 40)
                Text(verbatim: title).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity, minHeight: 56)
        }.buttonStyle(.plain).disabled(!open || busy)
            .accessibilityIdentifier("match-vote-\(key)")
            .accessibilityAddTraits(selected == key ? .isSelected : [])
    }

    private func refresh() async {
        do {
            let response: VoteResult = try await API.shared.get(path, attempts: 1)
            guard !Task.isCancelled else { return }
            result = response; voteFailed = false
        } catch { if !Task.isCancelled { voteFailed = true } }
    }
}

private struct MatchLeader: Decodable {
    let name: String
    let photo: String?
    let rating: Double?
    let goals: Int?
    let assists: Int?
    let apps: Int?
}
private struct ClubLeaders: Decodable {
    let team: Int
    let league: Int
    let season: Int
    let leaders: [String: MatchLeader]
}

struct MatchOverview: View {
    let fixture: Fixture
    @State private var role = "attack"
    @State private var home: ClubLeaders?
    @State private var away: ClubLeaders?
    @State private var table: StandingsResponse?
    var body: some View {
        VStack(spacing: 14) {
            GlassCard {
                VStack(spacing: 12) {
                    SectionHeader(title: "أهم اللاعبين", symbol: "person.2")
                    Picker("المركز", selection: $role) {
                        Text("الهجوم").tag("attack")
                        Text("الوسط").tag("midfield")
                        Text("الدفاع").tag("defence")
                    }.pickerStyle(.segmented)
                    let left = home?.leaders[role], right = away?.leaders[role]
                    HStack(alignment: .top, spacing: 8) {
                        player(left, team: fixture.home)
                        player(right, team: fixture.away)
                    }
                    if left != nil || right != nil {
                        Divider()
                        metric("الأهداف", left?.goals, right?.goals)
                        metric("الصناعة", left?.assists, right?.assists)
                        metric("المشاركات", left?.apps, right?.apps)
                    }
                }
            }
            GlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "معلومات المباراة", symbol: "info.circle")
                    info("التاريخ", symbol: "calendar", Fmt.dateLabel(fixture.kickoff),
                         detail: fixture.status.short == "TBD" ? nil : Fmt.time(fixture.kickoff))
                    info("البطولة", symbol: "trophy", fixture.league.name, detail: fixture.league.round)
                    info("الحكم", symbol: "whistle", fixture.referee)
                    info("الملعب", symbol: "mappin.and.ellipse", fixture.venue)
                    info("القناة الناقلة", symbol: "tv", fixture.broadcast)
                }
            }
            GlassCard {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "جدول الترتيب", symbol: "list.number")
                    if let table, !table.groups.isEmpty {
                        ForEach(Array(table.groups.enumerated()), id: \.offset) { _, group in
                            if let name = group.first?.group, table.groups.count > 1 {
                                Text(verbatim: name).font(.caption.bold())
                            }
                            standingsLine(nil)
                            ForEach(group) { row in standingsLine(row) }
                        }
                    } else { Text("لا يتوفر ترتيب لهذه المباراة").font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .task(id: fixture.id) {
            guard let season = fixture.league.season else { return }
            async let h = fetchLeaders(fixture.home.id, season: season)
            async let a = fetchLeaders(fixture.away.id, season: season)
            async let standings: StandingsResponse? = try? API.shared.get("/api/standings/\(fixture.league.id)?season=\(season)", maxAge: 3600, attempts: 1)
            let (hr, ar, sr) = await (h, a, standings)
            guard !Task.isCancelled else { return }
            home = hr; away = ar
            if sr?.league?.id == fixture.league.id, sr?.league?.season == season { table = sr }
        }
    }

    private func fetchLeaders(_ team: Int, season: Int) async -> ClubLeaders? {
        let value: ClubLeaders? = try? await API.shared.get("/api/match-leaders/\(team)?league=\(fixture.league.id)&season=\(season)", maxAge: 3600, attempts: 1)
        return value?.team == team && value?.league == fixture.league.id && value?.season == season ? value : nil
    }

    private func number(_ n: Int?) -> String { n.map(String.init) ?? "—" }

    @ViewBuilder private func info(_ label: LocalizedStringKey, symbol: String, _ value: String?, detail: String? = nil) -> some View {
        if let value, !value.isEmpty {
            Divider()
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: symbol).font(.headline).foregroundStyle(Color("BrandGreen"))
                    .frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.caption2).foregroundStyle(.secondary)
                    Text(verbatim: value).font(.subheadline.weight(.medium))
                    if let detail, !detail.isEmpty {
                        Text(verbatim: detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }.accessibilityElement(children: .combine)
        }
    }

    private func player(_ player: MatchLeader?, team: TeamRef) -> some View {
        VStack(spacing: 5) {
            RemoteImage(url: player?.photo, fallback: "person.fill", size: 54, circle: true)
                .background(Color.primary.opacity(0.07), in: Circle())
                .overlay { Circle().strokeBorder(Color.primary.opacity(0.18)) }
                .overlay(alignment: .bottomTrailing) {
                    if let rating = player?.rating {
                        Text(rating, format: .number.precision(.fractionLength(1)))
                            .font(.caption2.bold().monospacedDigit()).foregroundStyle(.black)
                            .padding(.horizontal, 5).background(Color("BrandGreen"), in: Capsule())
                            .accessibilityLabel(Text("التقييم") + Text(" ") + Text(rating, format: .number.precision(.fractionLength(1))))
                    }
                }
            if let player { Text(verbatim: player.name).font(.subheadline.bold()) }
            else { Text("بيانات اللاعب غير متوفرة").font(.caption) }
            HStack(spacing: 4) {
                RemoteImage(url: team.logo, size: 15)
                Text(verbatim: team.name)
            }.font(.caption2).foregroundStyle(.secondary)
        }.lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    private func metric(_ label: LocalizedStringKey, _ home: Int?, _ away: Int?) -> some View {
        HStack {
            metricValue(home)
            Text(label).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            metricValue(away)
        }.accessibilityElement(children: .combine)
    }

    private func metricValue(_ value: Int?) -> some View {
        Text(verbatim: number(value)).font(.subheadline.bold().monospacedDigit())
            .frame(width: 50, height: 24).background(.primary.opacity(0.065), in: Capsule())
    }

    private func standingsLine(_ row: StandingRow?) -> some View {
        let featured = row.map { $0.team.id == fixture.home.id || $0.team.id == fixture.away.id } ?? false
        let cells = row.map { [number($0.all?.played), number($0.all?.goals?.for), number($0.all?.goals?.against), number($0.goalsDiff), String($0.points)] }
            ?? [L.s("لعب"), L.s("له"), L.s("عليه"), "+/−", L.s("نقاط")]
        return HStack(spacing: 2) {
            Text(verbatim: row.map { String($0.rank) } ?? "#").frame(minWidth: 19)
            if let row { RemoteImage(url: row.team.logo, size: 19) }
            Text(verbatim: row?.team.name ?? L.s("النادي")).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(cells.indices, id: \.self) { i in
                Text(verbatim: cells[i]).fontWeight(i == 4 ? .bold : .regular).frame(minWidth: 24)
            }
        }
        .font(.caption.monospacedDigit()).padding(.horizontal, 4).padding(.vertical, 5)
        .foregroundStyle(featured ? Color("BrandGreen") : (row == nil ? Color.secondary : Color.primary))
        .background(featured ? Color("BrandGreen").opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}
