import SwiftUI

enum MatchFilter: String, CaseIterable { case all, live, upcoming, finished
    var title: LocalizedStringKey { switch self { case .all: "الكل"; case .live: "مباشر"; case .upcoming: "القادمة"; case .finished: "انتهت" } }
    var symbol: String { switch self { case .all: "list.bullet"; case .live: "dot.radiowaves.left.and.right"; case .upcoming: "clock"; case .finished: "flag.checkered" } }
}

struct MatchesView: View {
    @Environment(AppStore.self) private var store
    @State private var day = 0
    @State private var filter: MatchFilter = .all
    @State private var data: FixturesResponse?
    @State private var error: String?
    @State private var favDays = Set<Int>()

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if filter == .live { FavoriteClubStrip() }
                DayStrip(offset: $day, highlight: favDays)
                Picker("الحالة", selection: $filter) {
                    ForEach(MatchFilter.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }.pickerStyle(.segmented)
                if filter == .upcoming { FavoriteCompetitionsLink() }
                if filter == .live {
                    Label("أنديتي المفضلة فقط", systemImage: "star.fill")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                LoadState(value: data, error: error, retry: load) { d in
                    let groups = grouped(d)
                    if groups.isEmpty { EmptyState(symbol: "soccerball", title: "لا توجد مباريات") }
                    LazyVStack(spacing: 10) {
                        ForEach(groups.indices, id: \.self) { gi in
                            let lg = groups[gi].0, list = groups[gi].1
                            NavigationLink(value: Route.league(lg.id)) {
                                HStack { RemoteImage(url: lg.logo, fallback: "trophy", size: 22); Text(lg.label).font(.subheadline.bold()); Spacer(); Image(systemName: "chevron.left").font(.caption) }
                            }.buttonStyle(.plain).padding(.top, 6)
                            ForEach(list) { MatchRow(f: $0, showKickoff: filter == .live) }
                        }
                    }
                }
            }.padding(.horizontal).padding(.bottom, 30)
        }
        .screenBackground()
        .navigationTitle(Text(verbatim: L.s("المباريات")))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { NavigationLink(value: Route.calendar) { Image(systemName: "calendar") } }
        }
        .barqDestinations()
        .onFootballReconnect { if error != nil { Task { await load() } } }
        .task(id: day) { data = nil; await load() }
        .task(id: store.favTeams.map(\.id)) { favDays = await FavoriteDays.load(teams: Set(store.favTeams.map(\.id))) }
        .refreshable { await load() }
        .task(id: day) {
            // live refresh every 15s while viewing today
            while day == 0 && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                if error == nil { await load() }
            }
        }
    }

    func load() async {
        let requested = day
        do {
            let page: FixturesResponse = try await API.shared.get("/api/fixtures?date=\(Fmt.day(requested))", maxAge: 10)
            guard !Task.isCancelled, requested == day else { return }
            data = page; error = nil
        } catch {
            guard !Task.isCancelled, requested == day else { return }
            if data == nil { data = await API.shared.saved("/api/fixtures?date=\(Fmt.day(requested))", after: error) }
            self.error = error.localizedDescription
        }
    }

    /// Leagues ordered by their best match importance; matches inside by importance.
    func grouped(_ d: FixturesResponse) -> [(LeagueRef, [Fixture])] {
        let favorites = store.matchFavorites
        let list: [Fixture]
        switch filter {
        case .all: list = d.fixtures
        case .live: list = d.fixtures.filter { $0.isLive && favorites.followsClub(in: $0) }
        case .upcoming: list = HomeFeed.upcoming(d.fixtures, leagues: favorites.leagues, now: Date(), limit: d.fixtures.count)
        case .finished: list = d.fixtures.filter(\.isDone)
        }
        let byLeague = Dictionary(grouping: list, by: { $0.league.id })
        return byLeague.values.map { fs in (fs[0].league, MatchSort.byImportance(fs)) }
            .sorted { a, b in
                let fa = store.favLeagues.firstIndex(of: a.0.id) ?? 999, fb = store.favLeagues.firstIndex(of: b.0.id) ?? 999
                if fa != fb { return fa < fb }
                let ia = a.1.first?.importance ?? 0, ib = b.1.first?.importance ?? 0
                return ia != ib ? ia > ib : a.0.id < b.0.id
            }
    }
}

/// Days-from-today whose fixtures include a favourite team. The strip draws a dot on each one.
enum FavoriteDays {
    /// Today through the next 14 days (the window CalendarView documents).
    static let window: ClosedRange<Int> = 0...14
    static func offsets(in fixturesByOffset: [Int: [Fixture]], teams: Set<Int>) -> Set<Int> {
        guard !teams.isEmpty else { return [] }
        return Set(fixturesByOffset.compactMap { offset, list in
            list.contains { teams.contains($0.home.id) || teams.contains($0.away.id) } ? offset : nil
        })
    }
    static func load(teams: Set<Int>) async -> Set<Int> {
        guard !teams.isEmpty else { return [] }
        var bag: [Int: [Fixture]] = [:]
        // Reuse the same daily pages as Home and stop prefetching when the provider is unavailable.
        let start = Date()
        for offset in window {
            guard !Task.isCancelled else { break }
            do {
                let date = Fmt.day(offset, from: start)
                let page: FixturesResponse = try await API.shared.get("/api/fixtures?date=\(date)",
                    maxAge: offset == 0 ? 60 : 21600, attempts: 1)
                bag[offset] = page.fixtures
            } catch { break }
        }
        return offsets(in: bag, teams: teams)
    }
}

/// Horizontal day strip with glowing dots on days with favourite-team matches.
struct DayStrip: View {
    @Binding var offset: Int
    var highlight: Set<Int>
    @State private var showMonth = false
    var body: some View {
        let days = -7...14
        // Keep dates chosen in the month calendar visible even outside the quick-pick window.
        let offsets = days.contains(offset) ? Array(days) : (Array(days) + [offset]).sorted()
        let today = Date()
        let choices = offsets.map { day in
            let title: LocalizedStringKey
            switch day {
            case -1: title = "أمس"
            case 0: title = "اليوم"
            case 1: title = "بكرة"
            default: title = LocalizedStringKey(Fmt.dateLabel(today.addingTimeInterval(Double(day) * 86400)))
            }
            return GlassDragChoice(id: day, title: title, marked: highlight.contains(day))
        }
        GlassDragPicker(choices: choices, selection: $offset, identifier: "match-day", calendarAction: { showMonth = true })
        .sheet(isPresented: $showMonth) {
            MonthPicker(offset: $offset).presentationDetents([.medium])
        }
    }
}

struct MonthPicker: View {
    @Binding var offset: Int
    @State private var date = Date()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            DatePicker("التاريخ", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical).padding()
                .navigationTitle(Text(verbatim: L.s("اختر يوم")))
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button("تم", systemImage: "checkmark") {
                        let cal = Calendar.current
                        offset = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: date)).day ?? 0
                        dismiss()
                    }.buttonStyle(.glassProminent)
                } }
        }
    }
}

/// Calendar page: day strip + favourites highlighting (scans the next 14 days' fixtures).
struct CalendarView: View {
    @Environment(AppStore.self) private var store
    @State private var offset = 0
    @State private var favDays = Set<Int>()
    @State private var list: [Fixture]?
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                DayStrip(offset: $offset, highlight: favDays)
                LoadState(value: list, error: error, retry: loadCalendar) { l in
                    if l.isEmpty { EmptyState(symbol: "calendar", title: "لا توجد مباريات في هذا اليوم") }
                    ForEach(MatchSort.byImportance(l)) { MatchRow(f: $0) }
                }
            }.padding()
        }
        .screenBackground()
        .navigationTitle(Text(verbatim: L.s("التقويم")))
        .task(id: offset) { list = nil; error = nil; await loadCalendar() }
        .onFootballReconnect { if error != nil { Task { await loadCalendar() } } }
        .task(id: store.favTeams.map(\.id)) { favDays = await FavoriteDays.load(teams: Set(store.favTeams.map(\.id))) }
    }
    private func loadCalendar() async {
            let requested = offset
            do {
                let page: FixturesResponse = try await API.shared.get("/api/fixtures?date=\(Fmt.day(requested))", maxAge: 60)
                guard !Task.isCancelled, requested == offset else { return }
                list = page.fixtures; error = nil
            } catch {
                guard !Task.isCancelled, requested == offset else { return }
                if list == nil, let snapshot: FixturesResponse = await API.shared.saved("/api/fixtures?date=\(Fmt.day(requested))", after: error) { list = snapshot.fixtures }
                self.error = error.localizedDescription
            }
        }
}
