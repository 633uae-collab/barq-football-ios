import SwiftUI
import UIKit

enum PlayerPane: String, CaseIterable {
    case overview = "نظرة عامة", stats = "الإحصائيات", matches = "المباريات", career = "المسيرة", honours = "البطولات", news = "الأخبار"
}

struct PlayerView: View {
    let playerId: Int
    var origin: PlayerOrigin? = nil
    @Environment(AppStore.self) private var store
    @State private var profile: PlayerResponse?
    @State private var pane = PlayerPane.overview
    @State private var baseError: String?
    @State private var sectionError: String?
    @State private var season: Int?
    @State private var selectedRow: Int?
    @State private var historyStats: [Int: [PlayerSeasonStat]] = [:]
    @State private var sections: [String: PlayerDossier] = [:]
    @State private var recent: [PlayerAppearance]?
    @State private var busy = false
    @State private var retry = 0
    @State private var comparing = false
    @State private var notifyDenied = false
    @State private var followLimit = false
    @State private var clubColor = Color.accentColor
    private var p: PlayerInfo? { profile?.player }
    private var name: String { FootballNames.label(.player,p?.id ?? playerId,p?.name ?? origin?.name ?? "") }
    private var primary: PlayerSeasonStat? {
        let values = (profile?.stats ?? []).filter { !PlayerMetric.list($0).isEmpty }
        if let club = profile?.player?.team?.id ?? origin?.team?.id {
            return values.first { $0.team?.id == club && $0.league?.id == origin?.league?.id } ?? values.first { $0.team?.id == club } ?? values.first
        }
        return values.first
    }
    private var team: TeamRef? {
        if let t = p?.team ?? origin?.team { return t }
        guard let row = primary?.team, let id = row.id, let name = row.name else { return nil }
        return TeamRef(id: id, name: name, logo: row.logo)
    }
    private var role: String? { p?.position ?? origin?.position ?? primary?.pos }
    private var baseSeason: Int? { profile?.season ?? origin?.league?.season ?? primary?.league?.season }
    private var values: [PlayerSeasonStat] {
        let rows = season == nil || season == baseSeason ? profile?.stats : season.flatMap { historyStats[$0] }
        return (rows ?? []).filter { !PlayerMetric.list($0).isEmpty }
    }
    private var stat: PlayerSeasonStat? {
        if let selectedRow, values.indices.contains(selectedRow) { return values[selectedRow] }
        if let primary, let matching = values.first(where: { $0.team?.id == primary.team?.id && $0.league?.id == primary.league?.id }) { return matching }
        return values.first
    }
    private var following: Bool { store.followedPlayers.contains { $0.id == playerId } }
    private func profilePath(_ id: Int, year: Int? = nil) -> String {
        var parts = URLComponents()
        parts.path = "/api/player/\(id)"
        var items = [URLQueryItem]()
        for (key,value) in [("season",year ?? origin?.league?.season),("league",origin?.league?.id),("team",origin?.team?.id),("number",origin?.number)] {
            if let value { items.append(.init(name:key,value:String(value))) }
        }
        if let origin { items.append(.init(name:"name",value:origin.name)) }
        if !items.isEmpty { parts.queryItems = items }
        return parts.string ?? "/api/player/\(id)"
    }
    var body: some View {
        VStack(spacing: 0) {
            if pane != .overview { Text(verbatim: name).font(.headline).padding(.vertical, 5) }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(PlayerPane.allCases, id: \.self) { item in
                            Button {
                                pane = item
                                withAnimation { proxy.scrollTo(item, anchor: .center) }
                            } label: {
                                Text(LocalizedStringKey(item.rawValue)).font(.subheadline.weight(pane == item ? .bold : .medium))
                                    .padding(.horizontal, 10).padding(.vertical, 7)
                                    .glassEffect(.regular.tint(pane == item ? Color.accentColor.opacity(0.30) : .clear).interactive(), in: .capsule)
                            }.buttonStyle(.plain).id(item).accessibilityIdentifier("player-tab-\(item)")
                            .accessibilityAddTraits(pane == item ? .isSelected : [])
                        }
                    }.padding(.horizontal)
                }.scrollIndicators(.hidden)
            }.padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let baseError { notice(baseError) }
                    if pane == .overview, !name.isEmpty { hero }
                    switch pane {
                        case .overview:
                            if let p { personal(p) }
                            if let m = origin?.matchStats { PlayerMatchMetrics(metrics: m) }
                            if let primary {
                                SectionHeader(title: "إحصائيات الموسم", symbol: "chart.bar")
                                PlayerStatTiles(stat: primary, limit: 4)
                            }
                            HStack {
                                Button("إحصائيات الموسم", systemImage: "chart.bar") { pane = .stats }.buttonStyle(.glass)
                                Button("مقارنة", systemImage: "person.2") { comparing = true }.buttonStyle(.glass)
                            }
                            PlayerFormChart(matches: recent ?? [], teamID: team?.id)
                            PlayerPositionPitch(primary: role, secondary: p?.additionalPositions ?? [], heat: sections["updates"]?.heatmap ?? [])
                        case .stats:
                            SectionHeader(title: "إحصائيات الموسم", symbol: "chart.bar")
                            if baseSeason != nil { filters }
                            if let stat { PlayerStatTiles(stat: stat) }
                            else if profile != nil && !busy && sectionError == nil { PlayerEmpty(text: "لا توجد إحصائيات منشورة لهذا الموسم") }
                            if let m = origin?.matchStats { PlayerMatchMetrics(metrics: m) }
                            Button("مقارنة بلاعب آخر", systemImage: "person.2") { comparing = true }.buttonStyle(.glass)
                        case .matches:
                            SectionHeader(title: "آخر المباريات", symbol: "sportscourt")
                            PlayerFormChart(matches: recent ?? [], teamID: team?.id)
                            ForEach(recent ?? []) { PlayerGameRow(game: $0, team: team) }
                            if recent?.isEmpty == true { PlayerEmpty(text: "لا توجد مشاركات منشورة") }
                        case .career: PlayerCareer(data: sections["career"], playerID: playerId, currentClub: p?.team?.id)
                        case .honours: PlayerHonours(data: sections["honours"])
                        case .news: PlayerUpdates(data: sections["updates"], matches: recent ?? [])
                    }
                    if profile == nil && baseError == nil { ProgressView().frame(maxWidth: .infinity) }
                    if busy { ProgressView().frame(maxWidth: .infinity) }
                    if let sectionError { notice(sectionError) }
                }.padding(.horizontal).padding(.bottom, 28)
            }.id(pane)
        }.screenBackground().navigationBarTitleDisplayMode(.inline)
        .task(id: "\(playerId)-\(retry)") { await loadProfile() }
        .task(id: "\(playerId)-\(p?.id ?? 0)-\(pane)-\(season ?? 0)-\(retry)") { if p != nil { await loadPane() } }
        .task(id: team?.logo) {
            guard let address = team?.logo, let u = URL(string: address), let image = await ImageStore.shared.image(u),
                  !Task.isCancelled, let tint = PlayerStyle.tint(image) else { return }
            clubColor = tint
        }
        .onFootballReconnect { if baseError != nil || sectionError != nil { retry += 1 } }
        .sheet(isPresented: $comparing) { PlayerComparison(id: playerId, name: name, stat: stat, season: season) }
    }
    private func notice(_ text: String) -> some View {
        HStack { Text(verbatim: L.s(text)).font(.footnote); Spacer(); Button("إعادة المحاولة") { retry += 1 } }
    }
    private var hero: some View {
        VStack(spacing: 10) {
            PlayerPortrait(id: playerId, photo: p?.photo, sourceID: p?.sourceId, other: origin?.photo, size: 132)
            Text(verbatim: name).font(.title.bold()).accessibilityIdentifier("player-profile-name")
            if let team {
                NavigationLink(value: Route.team(team.id)) {
                    HStack(spacing: 6) { RemoteImage(url: team.logo, size: 22); Text(verbatim: team.label); Image(systemName: "chevron.forward").font(.caption2) }
                }.buttonStyle(.plain)
            }
            HStack {
                if let role { Text(verbatim: PlayerStyle.positionLabel(role)) }
                if let n = p?.number ?? origin?.number { Text(verbatim: "#\(n)").monospacedDigit() }
                if let country = p?.nationality { Text(verbatim: PlayerStyle.country(country)) }
            }.font(.caption.weight(.medium))
            HStack {
                Button(following ? "تتابعه" : "متابعة", systemImage: following ? "bell.fill" : "bell.badge") {
                    if following { store.followedPlayers.removeAll { $0.id == playerId }; notifyDenied = false }
                    else if store.followedPlayers.count >= 500 { followLimit = true }
                    else {
                        store.followedPlayers.append(.init(id: playerId, team: team?.id))
                        Task { notifyDenied = !(await Notifier.requestPermission()) }
                    }
                }.buttonStyle(.glassProminent)
                NavigationLink {
                    AnalystChatView(playerContext: AnalystContext(fixtureId: origin?.fixture, teamIds: team.map { [$0.id] }, playerIds: [playerId]), playerName: name)
                } label: { Label("اسأل المحلل", systemImage: "waveform") }.buttonStyle(.glass)
            }.font(.subheadline)
            if followLimit { Text("وصلت إلى حد متابعة اللاعبين").font(.caption) }
            if notifyDenied { Text("المتابعة مفعّلة. فعّل الإشعارات من إعدادات الآيفون.").font(.caption) }
        }.padding(16).frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [clubColor.opacity(0.45), clubColor.opacity(0.07), .clear], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 30))
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
    }
    private func personal(_ player: PlayerInfo) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "المعلومات الشخصية", symbol: "person.text.rectangle")
                let birth = player.birth?.date ?? player.birthDate
                let price = sections["updates"]?.valuations?.max(by: { $0.year < $1.year })
                let fields: [(String,String?)] = [("العمر",player.age.map { "\($0) " + L.s("سنة") }), ("الطول",PlayerStyle.measure(player.height,height:true)),("الوزن",PlayerStyle.measure(player.weight,height:false)),("تاريخ الميلاد",birth.map { String($0.prefix(10)) }),("القدم المفضلة",player.foot.map(FootballTerm.value)),("القيمة السوقية",price.map { $0.value.formatted(.currency(code:$0.currency)) })]
                LazyVGrid(columns: [GridItem(.flexible()),GridItem(.flexible())], alignment: .leading, spacing: 10) {
                    ForEach(fields.indices, id: \.self) { i in
                        if let v = fields[i].1 { VStack(alignment: .leading) { Text(LocalizedStringKey(fields[i].0)).foregroundStyle(.secondary).font(.caption); Text(verbatim: v).font(.subheadline.bold()) } }
                    }
                }
            }
        }
    }
    private var filters: some View {
        HStack {
            Menu {
                ForEach(Array(Set((sections["seasons"]?.seasons ?? []) + [baseSeason].compactMap { $0 })).sorted(by: >), id: \.self) { n in
                    Button(String(n)) { if season != n { selectedRow = nil; season = n } }
                }
            } label: { Label(season.map(String.init) ?? L.s("الموسم"), systemImage: "calendar") }.buttonStyle(.glass)
            Menu {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    let duplicate = values.filter { $0.league?.id == value.league?.id }.count > 1
                    let title = [value.league?.label(.league), duplicate ? value.team?.label(.club) : nil].compactMap { $0 }.joined(separator: " · ")
                    Button(title) { selectedRow = index }
                }
            } label: { Label(stat?.league?.label(.league) ?? L.s("البطولة"), systemImage: "trophy").lineLimit(1) }.buttonStyle(.glass)
        }.font(.footnote)
    }
    private func loadProfile() async {
        let path = profilePath(playerId)
        do {
            let response: PlayerResponse = try await API.shared.get(path, maxAge: retry == 0 ? 600 : 0, attempts: 2)
            try Task.checkCancellation()
            guard response.player?.id == playerId else { throw APIError.server("PLAYER_NOT_FOUND") }
            var refreshed = response
            let retained = profile.map { refreshed.restoreMissingStats(from: $0) } ?? false
            profile = refreshed
            baseError = retained ? "تعذر تحديث البيانات. المعروض آخر نسخة محمّلة" : nil
        } catch {
            guard !Task.isCancelled else { return }
            if case APIError.temporary = error, retry == 0, profile == nil {
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                guard !Task.isCancelled else { return }
                if let recovered: PlayerResponse = try? await API.shared.get(path, maxAge: 0, attempts: 1),
                   recovered.player?.id == playerId, !Task.isCancelled {
                    profile = recovered
                    baseError = nil
                    if season == nil { season = baseSeason }
                    return
                }
            }
            guard !Task.isCancelled else { return }
            if profile == nil, let cached: PlayerResponse = await API.shared.saved(path, after: error), cached.player?.id == playerId { profile = cached }
            if profile != nil { baseError = "تعذر تحديث البيانات. المعروض آخر نسخة محمّلة" }
            else if case APIError.server("PLAN_LIMIT") = error { baseError = "تعذر جلب البيانات من المزوّد" }
            else { baseError = error.localizedDescription }
        }
        if season == nil { season = baseSeason }
    }
    private func dossier(_ key: String, suffix: String = "") async throws -> PlayerDossier {
        var identities = [playerId]
        if let external = p?.sourceId, external != playerId, external > 4_000_000_000 { identities.append(external) }
        var lastError: Error = APIError.badResponse
        for identity in identities {
            let route = "/api/player/\(identity)/dossier/\(key)\(suffix)"
            do {
                let data: PlayerDossier = try await API.shared.get(route, maxAge: retry == 0 ? 3600 : 0, attempts: 1)
                try Task.checkCancellation()
                guard data.playerId == identity else { throw APIError.server("PLAYER_NOT_FOUND") }
                return data
            } catch {
                try Task.checkCancellation()
                if let saved: PlayerDossier = await API.shared.saved(route, after: error), saved.playerId == identity { return saved }
                lastError = error
            }
        }
        throw lastError
    }
    private func loadPane() async {
        busy = true; sectionError = nil
        defer { if !Task.isCancelled { busy = false } }
        do {
            switch pane {
            case .overview, .matches, .news:
                if recent == nil || retry > 0, let team, let year = baseSeason, let l = primary?.league?.id ?? origin?.league?.id {
                    let query = "?team=\(team.id)&league=\(l)&season=\(year)"
                    do { recent = try await dossier("matches", suffix: query).matches ?? [] }
                    catch {
                        try Task.checkCancellation()
                        do {
                            let data: PlayerAppearances = try await API.shared.get("/api/player/\(p?.sourceId ?? playerId)/recent?league=\(l)&team=\(team.id)&season=\(year)", maxAge: 600, attempts: 1)
                            try Task.checkCancellation()
                            recent = data.matches
                        } catch { if pane != .news { throw error } }
                    }
                }
                if pane == .news, sections["updates"] == nil || retry > 0 { sections["updates"] = try await dossier("updates") }
                else if pane == .overview, sections["updates"] == nil { sections["updates"] = try? await dossier("updates") }
            case .stats:
                if let season, season != baseSeason, historyStats[season] == nil || retry > 0 {
                    let identity = p?.sourceId ?? playerId
                    let route = profilePath(identity, year: season)
                    let data: PlayerResponse
                    do { data = try await API.shared.get(route, maxAge: retry == 0 ? 3600 : 0) }
                    catch {
                        guard let saved: PlayerResponse = await API.shared.saved(route, after: error) else { throw error }
                        data = saved
                    }
                    try Task.checkCancellation()
                    guard data.player?.id == identity, data.season == season else { throw APIError.badResponse }
                    let rows = (data.stats ?? []).filter { $0.league?.season == nil || $0.league?.season == season }
                    if rows.allSatisfy({ PlayerMetric.list($0).isEmpty }), historyStats[season]?.isEmpty == false {
                        throw APIError.badResponse
                    }
                    historyStats[season] = rows
                }
                if sections["seasons"] == nil || retry > 0 { sections["seasons"] = try await dossier("seasons", suffix: "?league=\(primary?.league?.id ?? 0)&season=\(baseSeason ?? 0)") }
            default:
                let key = pane == .news ? "updates" : pane == .career ? "career" : "honours"
                if sections[key] == nil || retry > 0 { sections[key] = try await dossier(key) }
            }
        } catch { if !Task.isCancelled { sectionError = "تعذّر تحميل بيانات هذا القسم" } }
    }
}
