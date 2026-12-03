import SwiftUI

struct LeaguesView: View {
    @Environment(AppStore.self) private var store
    @State private var cat: CatalogResponse?
    @State private var error: String?
    @State private var query = ""
    @State private var editFavs = false

    static let continentOrder = ["world", "asia", "europe", "americas", "africa", "other"]

    var body: some View {
        List {
            if let error {
                if cat != nil { Text("تعذر تحديث البيانات. المعروض آخر نسخة محمّلة").font(.footnote) }
                Text(verbatim: error).font(.caption)
                Button("إعادة المحاولة") { Task { await loadCatalog() } }
            }
            if let c = cat {
                let filtered = c.leagues.filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) || $0.name.localizedCaseInsensitiveContains(query) || ($0.countryAr ?? "").contains(query) }
                let favs = store.favLeagues.compactMap { id in c.leagues.first { $0.id == id } }
                if query.isEmpty && !favs.isEmpty {
                    Section {
                        ForEach(favs) { row($0, featured: true) }
                            .onMove { store.favLeagues.move(fromOffsets: $0, toOffset: $1) }
                    } header: { Label("بطولاتي", systemImage: "star.fill") }
                }
                ForEach(Self.continentOrder, id: \.self) { k in
                    let ls = filtered.filter { ($0.continent ?? "other") == k }
                        .sorted { (c.order?.firstIndex(of: $0.id) ?? 9999, $0.id) < (c.order?.firstIndex(of: $1.id) ?? 9999, $1.id) }
                    if !ls.isEmpty {
                        Section { ForEach(ls) { row($0, featured: false) } } header: { Label(c.continents?[k] ?? k, systemImage: symbol(k)) }
                    }
                }
            } else if error == nil { ProgressView() }
        }
        .id(DisplayLanguage.shared.code)
        .scrollContentBackground(.hidden)
        .screenBackground()
        .environment(\.editMode, .constant(editFavs ? .active : .inactive))
        .searchable(text: $query, prompt: "ابحث عن دوري")
        .navigationTitle(Text(verbatim: L.s("الدوريات")))
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(editFavs ? "تم" : "ترتيب", systemImage: editFavs ? "checkmark" : "arrow.up.arrow.down") { editFavs.toggle() } } }
        .task { await loadCatalog() }
        .refreshable { await loadCatalog() }
        .onFootballReconnect { if error != nil { Task { await loadCatalog() } } }
    }
    func loadCatalog() async {
        do {
            let response: CatalogResponse = try await API.shared.get("/api/catalog", maxAge: 3600)
            store.rememberCompetitions(response.leagues)
            cat = response; error = nil
        } catch {
            guard !Task.isCancelled else { return }
            if cat == nil { cat = await API.shared.saved("/api/catalog", after: error) }
            self.error = error.localizedDescription
        }
    }

    func symbol(_ k: String) -> String {
        switch k { case "world": "globe"; case "asia": "globe.asia.australia"; case "europe": "globe.europe.africa"; case "americas": "globe.americas"; case "africa": "globe.europe.africa.fill"; default: "map" }
    }

    func row(_ l: LeagueMeta, featured: Bool) -> some View {
        NavigationLink(value: Route.league(l.id)) {
            HStack(spacing: 12) {
                RemoteImage(url: l.logo, fallback: "trophy", size: featured ? 40 : 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.displayName).font(featured ? .headline : .subheadline)
                    Text(FootballNames.country(l.country ?? l.countryAr ?? "")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { store.toggleLeague(l.id) } label: { Image(systemName: store.favLeagues.contains(l.id) ? "star.fill" : "star").foregroundStyle(.yellow) }.buttonStyle(.borderless)
            }
        }
        .listRowBackground(Color.clear)
    }
}

/// Shown when the host backend ignores `?season=` and returns a different year than the one the picker asked for.
enum SeasonNote {
    static let mismatch = "تعذر جلب هذا الموسم، الظاهر هو الموسم الحالي"
    static func text(requested: Int?, returned: Int?) -> String? {
        guard let requested, let returned, requested != returned else { return nil }
        return mismatch
    }
}

enum LCTab: String, CaseIterable { case table, scorers, assists, fixtures
    var title: LocalizedStringKey { switch self { case .table: "الترتيب"; case .scorers: "الهدافون"; case .assists: "صناع الأهداف"; case .fixtures: "المباريات" } }
    var symbol: String { switch self { case .table: "list.number"; case .scorers: "soccerball.inverse"; case .assists: "figure.soccer"; case .fixtures: "calendar" } }
}

struct LeagueCenterView: View {
    let leagueId: Int
    @Environment(AppStore.self) private var store
    @State private var tab: LCTab = .table
    @State private var standings: StandingsResponse?
    @State private var scorers: TopPlayersResponse?
    @State private var assists: TopPlayersResponse?
    @State private var fixtures: LeagueFixtures?
    @State private var error: String?
    @State private var seasonNote: String?
    @State private var season: Int?

    var meta: LeagueMeta? { standings?.league ?? fixtures?.league }
    var seasonQuery: String { season.map { "?season=\($0)" } ?? "" }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack(spacing: 14) {
                    RemoteImage(url: meta?.logo, fallback: "trophy", size: 64)
                    VStack(alignment: .leading) {
                        Text(meta?.displayName ?? "").font(.title2.bold())
                        Text(FootballNames.country(meta?.country ?? meta?.countryAr ?? "")).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { store.toggleLeague(leagueId) } label: { Image(systemName: store.favLeagues.contains(leagueId) ? "star.fill" : "star") }.buttonStyle(.glass)
                }.padding().glassEffect(.regular, in: .rect(cornerRadius: 26))

                Picker("القسم", selection: $tab) { ForEach(LCTab.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) } }.pickerStyle(.segmented)
                if let seasonNote { Text(LocalizedStringKey(seasonNote)).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                if let error {
                    Text(verbatim: error).font(.caption).foregroundStyle(.secondary)
                    Button("إعادة المحاولة") { Task { await load() } }.buttonStyle(.glass)
                }
                switch tab {
                case .table: table
                case .scorers: players(scorers, goals: true)
                case .assists: players(assists, goals: false)
                case .fixtures:
                    if let f = fixtures {
                        SectionHeader(title: "القادمة", symbol: "clock"); ForEach(f.next) { MatchRow(f: $0) }
                        SectionHeader(title: "النتائج", symbol: "flag.checkered"); ForEach(f.last) { MatchRow(f: $0) }
                    } else if error == nil { ProgressView() }
                }
            }.padding(.horizontal).padding(.bottom, 30)
        }
        .screenBackground()
        .navigationTitle(meta?.displayName ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // ?season= is built by backend-addons/season.js. Until that helper is mounted on the host, a mismatched response is labeled instead of shown as the picked year.
                Menu {
                    let cur = meta?.season ?? Calendar.current.component(.year, from: Date())
                    ForEach((cur - 4)...cur, id: \.self) { y in Button("\(String(y))/\(String(y + 1))") { standings = nil; scorers = nil; assists = nil; fixtures = nil; season = y } }
                } label: { Label(String(season ?? meta?.season ?? 0), systemImage: "calendar.badge.clock") }
            }
        }
        .task(id: tab.rawValue + seasonQuery) { await load() }
        .refreshable { await load() }
        .onFootballReconnect { if error != nil { Task { await load() } } }
    }

    var table: some View {
        Group {
            if let s = standings {
                if s.groups.isEmpty { EmptyState(symbol: "list.number", title: "لا يوجد جدول ترتيب لهذه البطولة") }
                ForEach(s.groups.indices, id: \.self) { gi in
                    VStack(spacing: 0) {
                        HStack { Text("#").frame(width: 24); Text("الفريق"); Spacer(); Text("لعب").frame(width: 32); Text("+/-").frame(width: 36); Text("نقاط").frame(width: 40) }
                            .font(.caption.bold()).foregroundStyle(.secondary).padding(.bottom, 6)
                        ForEach(s.groups[gi]) { r in
                            NavigationLink(value: Route.team(r.team.id)) {
                                HStack {
                                    Text("\(r.rank)").frame(width: 24).monospacedDigit()
                                    RemoteImage(url: r.team.logo, size: 22)
                                    Text(r.team.label).lineLimit(1)
                                    Spacer()
                                    Text(verbatim: r.all?.played.map(String.init) ?? "—").frame(width: 32)
                                    Text(verbatim: r.goalsDiff.map(String.init) ?? "—").frame(width: 36)
                                    Text("\(r.points)").bold().frame(width: 40)
                                }.font(.subheadline.monospacedDigit()).padding(.vertical, 6)
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }.padding().glassEffect(.regular, in: .rect(cornerRadius: 22))
                }
            } else if error == nil { ProgressView() }
        }
    }

    func players(_ r: TopPlayersResponse?, goals: Bool) -> some View {
        Group {
            if let r {
                if r.players.isEmpty { EmptyState(symbol: "person.3", title: "لا توجد بيانات") }
                ForEach(Array(r.players.enumerated()), id: \.element.id) { i, p in
                    NavigationLink(value: Route.player(p.id)) {
                        HStack(spacing: 10) {
                            Text("\(i + 1)").monospacedDigit().frame(width: 22)
                            RemoteImage(url: p.photo, fallback: "person.crop.circle", size: 40, circle: true)
                            VStack(alignment: .leading) { Text(p.label).font(.subheadline.bold()); Text(p.team?.label ?? "").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text(verbatim: (goals ? p.goals : p.assists).map(String.init) ?? "—").font(.title3.bold()).monospacedDigit()
                        }.padding(10).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
                    }.buttonStyle(.plain)
                }
            } else if error == nil { ProgressView() }
        }
    }

    func load() async {
        let selected = tab
        let suffix = seasonQuery
        let endpoint: String
        switch selected {
        case .table: endpoint = "standings"
        case .scorers: endpoint = "topscorers"
        case .assists: endpoint = "topassists"
        case .fixtures: endpoint = "league"
        }
        let path = "/api/\(endpoint)/\(leagueId)\(suffix)"
        error = nil; seasonNote = nil
        do {
            switch selected {
            case .table:
                let page: StandingsResponse = try await API.shared.get(path, maxAge: 300)
                try Task.checkCancellation()
                standings = page; seasonNote = SeasonNote.text(requested: season, returned: page.league?.season)
            case .fixtures:
                let page: LeagueFixtures = try await API.shared.get(path, maxAge: 300)
                try Task.checkCancellation()
                fixtures = page; seasonNote = SeasonNote.text(requested: season, returned: page.league?.season)
            case .scorers, .assists:
                let page: TopPlayersResponse = try await API.shared.get(path, maxAge: 3600)
                try Task.checkCancellation()
                if selected == .scorers { scorers = page } else { assists = page }
            }
        } catch {
            guard !Task.isCancelled, selected == tab, suffix == seasonQuery else { return }
            let cached: Bool
            switch selected {
            case .table:
                if standings == nil { standings = await API.shared.saved(path, after: error) }; cached = standings != nil
            case .fixtures:
                if fixtures == nil { fixtures = await API.shared.saved(path, after: error) }; cached = fixtures != nil
            case .scorers:
                if scorers == nil { scorers = await API.shared.saved(path, after: error) }; cached = scorers != nil
            case .assists:
                if assists == nil { assists = await API.shared.saved(path, after: error) }; cached = assists != nil
            }
            self.error = (cached ? L.s("تعذر تحديث البيانات. المعروض آخر نسخة محمّلة") + " · " : "") + error.localizedDescription
        }
    }
}
