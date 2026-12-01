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
                                .font(.title3.bold().monospacedDigit())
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
    var sessionOnly: Bool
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
                if let result {
                    HStack(spacing: 4) {
                        Text(verbatim: String(result.total)); Text("مصوّت")
                        if result.sessionOnly { Text("منذ تشغيل الخدمة").foregroundStyle(.secondary) }
                    }.font(.caption2).monospacedDigit()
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
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    Image(systemName: selected == key ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected == key ? Color("BrandGreen") : .secondary)
                    Text(verbatim: title).lineLimit(2).minimumScaleFactor(0.8)
                }
                if let result, result.total > 0, let count = result.counts[key] {
                    Text(Double(count) / Double(result.total), format: .percent.precision(.fractionLength(0)))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }.font(.caption.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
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

struct Pitch: View {
    let players: [LineupPlayer.P]
    private func grid(_ p: LineupPlayer.P) -> [Int]? {
        let fields = (p.grid ?? "").split(separator: ":")
        guard fields.count == 2, let r = Int(fields[0]), let c = Int(fields[1]),
              (1...11).contains(r), (1...11).contains(c) else { return nil }
        return [r,c]
    }
    var body: some View {
        let positioned = players.filter { grid($0) != nil }
        let rows = Dictionary(grouping: positioned) { grid($0)![0] }
        let unknown = players.filter { grid($0) == nil }
        VStack(spacing: 8) {
            if !rows.isEmpty {
                VStack(spacing: 10) {
                    ForEach(rows.keys.sorted(by: >), id: \.self) { row in
                        let group = (rows[row] ?? []).sorted { grid($0)![1] < grid($1)![1] }
                        HStack(spacing: 2) {
                            ForEach(Array(group.enumerated()), id: \.offset) { _, player in marker(player) }
                        }
                    }
                }.padding(8).frame(maxWidth: .infinity)
                    .background {
                        ZStack {
                            RoundedRectangle(cornerRadius: 18).fill(.green.opacity(0.32))
                            RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.35)).padding(5)
                            Rectangle().fill(.white.opacity(0.3)).frame(height: 1)
                            Circle().stroke(.white.opacity(0.3)).frame(width: 60)
                        }
                    }.environment(\.layoutDirection, .leftToRight)
            }
            if !unknown.isEmpty {
                Text("لم يحدّد المصدر مواقع هؤلاء اللاعبين").font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 70))]) {
                    ForEach(Array(unknown.enumerated()), id: \.offset) { _, player in marker(player) }
                }
            }
        }
    }

    private func marker(_ p: LineupPlayer.P) -> some View {
        let url = p.photo ?? p.id.flatMap { (1..<4_000_000_000).contains($0) ? "https://media.api-sports.io/football/players/\($0).png" : nil }
        return VStack(spacing: 3) {
            RemoteImage(url: url, fallback: "person.fill", size: 38, circle: true)
                .background(.black.opacity(0.17), in: Circle())
            Text(verbatim: [p.number.map(String.init), p.name].compactMap { $0 }.joined(separator: " · "))
                .font(.caption2.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2)
                .minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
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
        VStack(alignment: .leading, spacing: 18) {
            SectionHeader(title: "أهم اللاعبين", symbol: "person.2")
            Picker("المركز", selection: $role) {
                Text("الهجوم").tag("attack")
                Text("الوسط").tag("midfield")
                Text("الدفاع").tag("defence")
            }.pickerStyle(.segmented)
            HStack(alignment: .top, spacing: 12) {
                player(home?.leaders[role], team: fixture.home)
                player(away?.leaders[role], team: fixture.away)
            }
            SectionHeader(title: "معلومات المباراة", symbol: "info.circle")
            VStack(spacing: 8) {
                info("التاريخ", Fmt.dateLabel(fixture.kickoff))
                if fixture.status.short != "TBD" { info("وقت الانطلاق", Fmt.time(fixture.kickoff)) }
                info("البطولة", fixture.league.name)
                info("الجولة", fixture.league.round)
                info("الحكم", fixture.referee)
                info("الملعب", fixture.venue)
                info("القناة الناقلة", fixture.broadcast)
            }.font(.subheadline)
            SectionHeader(title: "جدول الترتيب", symbol: "list.number")
            if let table, !table.groups.isEmpty {
                ForEach(Array(table.groups.enumerated()), id: \.offset) { _, group in
                    if let name = group.first?.group, table.groups.count > 1 {
                        Text(verbatim: name).font(.caption.bold())
                    }
                    standingsRow(["#", L.s("النادي"), L.s("لعب"), L.s("له"), L.s("عليه"), "+/−", L.s("نقاط")], emphasized: false)
                    ForEach(group) { row in
                        let values = [String(row.rank), row.team.name, number(row.all?.played), number(row.all?.goals?.for), number(row.all?.goals?.against), number(row.goalsDiff), String(row.points)]
                        standingsRow(values, emphasized: [fixture.home.id, fixture.away.id].contains(row.team.id))
                    }
                }
            } else { Text("لا يتوفر ترتيب لهذه المباراة").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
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
    @ViewBuilder private func info(_ label: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty { LabeledContent(label) { Text(verbatim: value) } }
    }

    private func player(_ player: MatchLeader?, team: TeamRef) -> some View {
        VStack(spacing: 5) {
            Text(verbatim: team.name).font(.caption).foregroundStyle(.secondary)
            if let player {
                RemoteImage(url: player.photo, fallback: "person.fill", size: 48, circle: true)
                Text(verbatim: player.name).font(.subheadline.bold())
                info("التقييم", player.rating.map { String(format: "%.2f", $0) } ?? "—")
                info("الأهداف", number(player.goals))
                info("الصناعة", number(player.assists))
                info("المشاركات", number(player.apps))
            } else { Text("بيانات اللاعب غير متوفرة").font(.caption2).foregroundStyle(.secondary) }
        }.font(.caption).frame(maxWidth: .infinity)
    }

    private func standingsRow(_ values: [String], emphasized: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(values.indices, id: \.self) { index in
                if index == 1 { Text(verbatim: values[index]).frame(maxWidth: .infinity, alignment: .leading) }
                else { Text(verbatim: values[index]).frame(width: 28) }
            }
        }.font(.caption.monospacedDigit()).padding(.vertical, 3)
            .foregroundStyle(emphasized ? Color("BrandGreen") : Color.primary)
            .background(emphasized ? Color("BrandGreen").opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}
