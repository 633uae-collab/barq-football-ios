import SwiftUI

private enum HomeMatchFont {
    static let team = Font.footnote.weight(.medium)
    static let league = Font.caption.weight(.semibold)
    static let matchValue = Font.footnote.weight(.semibold).monospacedDigit()
}

/// A stable page per starred club, including clubs without a scheduled fixture.
struct FavoritesHero: View {
    let matches: [Fixture]
    let lineupsReady: Set<Int>
    var clubs: [TeamRef] = []
    var now = Date()
    var refresh = 0
    var onAdd: () -> Void

    @ScaledMetric(relativeTo: .body) private var pageHeight: CGFloat = 118
    @ScaledMetric(relativeTo: .caption) private var lineupHeight: CGFloat = 40
    @State private var selected: Int?
    @State private var calendars: [Int: [Fixture]] = [:]
    @State private var failedClub: Int?
    @State private var retry = 0

    private var current: Int? { HomeFeed.keepSelection(selected, in: clubs.map(\.id)) }

    private func game(_ id: Int) -> Fixture? {
        HomeFeed.clubFixture(id, in: matches + (calendars[id] ?? []), now: now)
    }

    var body: some View {
        VStack(spacing: 4) {
            if clubs.isEmpty {
                HeroEmpty(onAdd: onAdd)
            } else {
                HStack {
                    if let club = clubs.first(where: { $0.id == current }) {
                        NavigationLink(value: Route.team(club.id)) {
                            Label("فرقي", systemImage: "star.fill").font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: club.name))
                        .accessibilityIdentifier("hero-club-\(club.id)")
                    }
                    Spacer()
                    Button(action: onAdd) { Image(systemName: "star") }
                        .buttonStyle(.glass).accessibilityLabel("اختيار الأندية").accessibilityIdentifier("hero-add")
                }
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(clubs) { club in
                            VStack(spacing: 7) {
                                if let fixture = game(club.id) {
                                    FavoriteHeroCard(f: fixture, lineupsReady: lineupsReady.contains(fixture.id))
                                } else {
                                    VStack(spacing: 8) {
                                        Text(verbatim: club.name).font(HomeMatchFont.team)
                                        if failedClub == club.id {
                                            Text("تعذر تحديث جدول النادي").font(.subheadline)
                                            Button("إعادة المحاولة") { retry += 1 }.buttonStyle(.glass)
                                        } else if calendars[club.id] != nil {
                                            Text("لا توجد مباراة قادمة معلنة").font(.subheadline)
                                        } else {
                                            ProgressView().controlSize(.small).accessibilityLabel("جدول النادي")
                                        }
                                    }.frame(maxHeight: .infinity)
                                }
                            }
                            .containerRelativeFrame(.horizontal)
                            .id(club.id)
                        }
                    }.scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $selected)
                .scrollIndicators(.hidden)
                .frame(height: pageHeight + (showsLineup ? lineupHeight : 0))
                .accessibilityIdentifier("home-hero")
                .accessibilityValue(Text(verbatim: current.map(String.init) ?? ""))
                if clubs.count > 1, let index = clubs.firstIndex(where: { $0.id == current }) {
                    ClubPageDots(count: clubs.count, index: index) { page in
                        guard clubs.indices.contains(page) else { return }
                        withAnimation(.snappy) { selected = clubs[page].id }
                    }
                    .frame(height: 24)
                }
            }
        }
        .modifier(HeroBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-live-card")
        .onChange(of: clubs.map(\.id), initial: true) { _, ids in
            if let selected, !ids.contains(selected) { self.selected = ids.first }
            calendars = calendars.filter { ids.contains($0.key) }
        }
        .task(id: Request(club: current, day: HomeFeed.dayKey(from: now), refresh: refresh, retry: retry)) {
            guard let id = current else { return }
            await loadClub(id)
        }
    }

    private var showsLineup: Bool {
        guard let current, let fixture = game(current) else { return false }
        return !fixture.isLive && HomeFeed.heroEligible(fixture, now: now)
    }

    private struct Request: Equatable {
        let club: Int?
        let day: String
        let refresh: Int
        let retry: Int
    }

    private func loadClub(_ id: Int) async {
        let scope = LaunchHomePreparation.scope
        let cache = LeagueScheduleCache.clubs
        let entry = await cache.read(id, scope: scope, now: Date())
        guard !Task.isCancelled else { return }
        failedClub = nil
        if let entry { calendars[id] = entry.fixtures }
        if entry?.isFresh(at: Date()) == true || game(id)?.isLive == true { return }
        do {
            await LaunchGate.wait()
            // Pages browsed in passing do not need a club-detail network request.
            try await Task.sleep(for: .milliseconds(240))
            let reply: ClubCalendar = try await API.shared.get("/api/team/\(id)", maxAge: 600, attempts: 1)
            try Task.checkCancellation()
            let fixtures = reply.next
            calendars[id] = fixtures
            if reply.stale == true { failedClub = id }
            else { await cache.store(.init(savedAt: Date(), fixtures: fixtures), league: id, scope: scope) }
        } catch {
            guard !Task.isCancelled else { return }
            failedClub = id
        }
    }

    private struct ClubCalendar: Decodable {
        let next: [Fixture]
        let stale: Bool?
    }
}

/// The system page control keeps a long list of clubs within the card and
/// supports VoiceOver, direct page selection and the interface's reading order.
private struct ClubPageDots: UIViewRepresentable {
    let count: Int
    let index: Int
    let onSelect: (Int) -> Void
    @Environment(\.layoutDirection) private var direction

    final class Coordinator: NSObject {
        var onSelect: (Int) -> Void
        init(_ onSelect: @escaping (Int) -> Void) { self.onSelect = onSelect }
        @objc func changed(_ control: UIPageControl) { onSelect(control.currentPage) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onSelect) }

    func makeUIView(context: Context) -> UIPageControl {
        let control = UIPageControl()
        control.backgroundStyle = .minimal
        control.currentPageIndicatorTintColor = .white
        control.pageIndicatorTintColor = UIColor.white.withAlphaComponent(0.45)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.accessibilityIdentifier = "club-page-position"
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UIPageControl, context: Context) {
        context.coordinator.onSelect = onSelect
        control.semanticContentAttribute = direction == .rightToLeft ? .forceRightToLeft : .forceLeftToRight
        control.numberOfPages = count
        control.currentPage = index
    }
}

private struct HeroBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background {
                ZStack {
                    LinearGradient(colors: [.green.opacity(0.35), .blue.opacity(0.35), .black.opacity(0.4)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "sportscourt").resizable().scaledToFit().foregroundStyle(.white.opacity(0.06)).padding(10)
                }.clipShape(.rect(cornerRadius: 28))
            }
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
            .padding(.horizontal, 2)
    }
}

struct HeroEmpty: View {
    var onAdd: () -> Void
    var body: some View {
        VStack(spacing: 8) {
            Text("لا توجد مباريات مباشرة حالياً").font(.headline).multilineTextAlignment(.center)
            Button(action: onAdd) {
                Label("اختيار الأندية", systemImage: "star").font(.subheadline.bold())
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.glassProminent).tint(Color.accentColor)
            .accessibilityIdentifier("hero-add")
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hero-empty")
    }
}

struct FavoriteHeroCard: View {
    let f: Fixture
    let lineupsReady: Bool
    var body: some View {
        VStack(spacing: 4) {
            NavigationLink(value: Route.match(f.id)) {
                VStack(spacing: 4) {
                    HStack {
                        RemoteImage(url: f.league.logo, fallback: "trophy", size: 16)
                        Text(f.league.name).font(HomeMatchFont.league).lineLimit(1)
                        Spacer()
                        if f.isLive {
                            Label("مباشر", systemImage: "dot.radiowaves.left.and.right").font(.caption.bold()).foregroundStyle(.red)
                                .padding(.horizontal, 8).padding(.vertical, 3).glassEffect(.regular, in: .capsule)
                                .accessibilityIdentifier("hero-live-badge")
                        }
                    }
                    HStack(alignment: .top) {
                        team(f.home)
                        center.frame(minWidth: 110)
                        team(f.away)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("hero-page-\(f.id)")
            Spacer(minLength: 0)
            if !f.isLive && HomeFeed.heroEligible(f, now: Date()) {
                if lineupsReady {
                    NavigationLink(value: Route.match(f.id)) {
                        Label("عرض التشكيلة", systemImage: "sportscourt").font(.caption.bold())
                    }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("hero-lineups")
                } else {
                    Text("التشكيلة لم تُعلن بعد").font(.caption2).foregroundStyle(.secondary)
                        .accessibilityIdentifier("hero-no-lineups")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    func team(_ t: TeamRef) -> some View {
        VStack(spacing: 3) {
            RemoteImage(url: t.logo, size: 38)
            Text(verbatim: t.name).font(HomeMatchFont.team).lineLimit(2).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity)
    }

    @ViewBuilder var center: some View {
        if f.isLive {
            VStack(spacing: 3) {
                FixtureScore(f: f).font(HomeMatchFont.matchValue)
                    .accessibilityIdentifier("hero-score")
                LivePill(minute: f.status.elapsed, extra: f.status.extra, status: f.status.short)
                kickoff
            }
        } else {
            VStack(spacing: 4) {
                // Per-second countdown for users. Under UI tests (FOTIQ_UI_TEST=1) it ticks every 30 s: a 1 s re-render of the glass hero
                // kept the app from ever going idle for XCUITest when a favourite kicked off within the hero window (same issue as LivePill).
                if f.status.short == "TBD" {
                    Text("التوقيت غير مؤكد").font(.caption)
                } else {
                    LaunchPreparedCountdown(kickoff: f.kickoff).font(HomeMatchFont.matchValue)
                    Text("على البداية").font(.caption2).foregroundStyle(.secondary)
                }
                kickoff
                Text("بتوقيت الإمارات").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var kickoff: some View {
        VStack(spacing: 1) {
            Text(verbatim: HomeFeed.uaeDate(f.kickoff)).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: HomeFeed.uaeTime(f.kickoff)).font(HomeMatchFont.matchValue)
        }
        .multilineTextAlignment(.center)
    }
}

struct CompetitionMatchesCard: View {
    let group: HomeFeed.CompetitionGroup
    let meta: LeagueMeta?
    let language: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                RemoteImage(url: group.league.logo ?? meta?.logo, fallback: "trophy", size: 18)
                Text(verbatim: HomeFeed.leagueName(group.league, meta: meta, language: language))
                    .font(HomeMatchFont.league)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("schedule-league-\(group.id)")
            ForEach(group.matches) { fixture in
                Divider()
                UpcomingRow(f: fixture)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 22))
        }
    }
}

struct UpcomingRow: View {
    let f: Fixture
    @Environment(AppStore.self) private var store
    var body: some View {
        let starred = store.savedMatches.contains(f.id)
        NavigationLink(value: Route.match(f.id)) {
            HStack(spacing: 4) {
                team(f.home, isHome: true)
                VStack(spacing: 1) {
                    if f.isLive || f.isDone {
                        StatusBadge(f: f)
                        FixtureScore(f: f).font(HomeMatchFont.matchValue)
                    } else if HomeFeed.notStarted.contains(f.status.short) {
                        Text("القادمة").font(.caption).foregroundStyle(.secondary)
                        Text(HomeFeed.uaeTime(f.kickoff)).font(HomeMatchFont.matchValue)
                    } else { StatusBadge(f: f) }
                }.frame(minWidth: 64)
                team(f.away, isHome: false)
            }
            .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(f.home.name) × \(f.away.name) · \(statusLabel) · \(resultLabel)"))
        .accessibilityIdentifier("upcoming-row-\(f.id)")
        .accessibilityValue(Text(verbatim: "\(f.ts)"))
        .contextMenu {
            Button {
                store.toggleSaved(f.id)
            } label: {
                Text(starred ? "إزالة من المفضلة" : "إضافة للمفضلة")
            }
            .accessibilityIdentifier("schedule-toggle-favorite")
        }
    }
    private var resultLabel: String {
        if f.isLive || f.isDone {
            return "\(f.goals.home.map(String.init) ?? "–") - \(f.goals.away.map(String.init) ?? "–")"
        }
        return HomeFeed.uaeTime(f.kickoff)
    }
    private var statusLabel: String {
        if f.isLive { return L.s("مباشر") }
        if HomeFeed.notStarted.contains(f.status.short) { return L.s("القادمة") }
        if f.isDone { return L.s("انتهت") }
        return f.status.long ?? L.s("حالة المباراة")
    }
    private func team(_ team: TeamRef, isHome: Bool) -> some View {
        HStack(spacing: 5) {
            if !isHome { RemoteImage(url: team.logo, size: 23) }
            Text(verbatim: team.name)
                .font(HomeMatchFont.team)
                .multilineTextAlignment(isHome ? .trailing : .leading)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if isHome { RemoteImage(url: team.logo, size: 23) }
        }
        .frame(maxWidth: .infinity, alignment: isHome ? .trailing : .leading)
    }
}

/// "+ إضافة مباريات": pick matches, clubs and competitions from real loaded fixtures; saved in AppStore (UserDefaults + server prefs).
struct AddFavoritesSheet: View {
    let fixtures: [Fixture]
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 1
    @State private var q = ""
    var body: some View {
        NavigationStack {
            List {
                Picker("", selection: $tab) {
                    Text("المباريات").tag(0); Text("الأندية").tag(1); Text("البطولات").tag(2)
                }.pickerStyle(.segmented).listRowBackground(Color.clear)
                switch tab {
                case 0:
                    ForEach(matches) { f in
                        toggleRow(on: store.savedMatches.contains(f.id), id: "pick-match-\(f.id)") { store.toggleSaved(f.id) } label: {
                            HStack(spacing: 8) {
                                RemoteImage(url: f.home.logo, size: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: "\(f.home.name) - \(f.away.name)").font(.subheadline).lineLimit(1)
                                    Text(verbatim: "\(f.league.name) · \(HomeFeed.uaeDate(f.kickoff)) \(HomeFeed.uaeTime(f.kickoff))").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                RemoteImage(url: f.away.logo, size: 24)
                            }
                        }
                    }
                case 1:
                    ForEach(teams) { t in
                        toggleRow(on: store.isFav(team: t.id), id: "pick-team-\(t.id)") { store.toggleFav(t) } label: {
                            HStack { RemoteImage(url: t.logo, size: 26); Text(verbatim: t.name) }
                        }
                    }
                default:
                    ForEach(leagues, id: \.id) { l in
                        toggleRow(on: store.favLeagues.contains(l.id), id: "pick-league-\(l.id)") { store.toggleLeague(l.id) } label: {
                            HStack { RemoteImage(url: l.logo, fallback: "trophy", size: 26); Text(verbatim: l.name) }
                        }
                    }
                }
            }
            .searchable(text: $q)
            .navigationTitle("إضافة مباريات")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم", systemImage: "checkmark") { dismiss() }.buttonStyle(.glassProminent).accessibilityIdentifier("pick-done") } }
        }
    }
    func match(_ s: String) -> Bool { q.isEmpty || s.localizedCaseInsensitiveContains(q) }
    var matches: [Fixture] {
        HomeFeed.dedupe(fixtures).filter { !$0.isDone && match("\($0.home.name) \($0.away.name) \($0.league.name)") }.sorted { $0.ts != $1.ts ? $0.ts < $1.ts : $0.id < $1.id }
    }
    var teams: [TeamRef] {
        let directory = ClubDirectory.snapshot.clubs.values.flatMap { $0 }
        let playing = fixtures.flatMap { [$0.home, $0.away] }
        return ClubDirectory.unique(store.favTeams + playing + directory).filter { match($0.name) }.sorted { $0.name < $1.name }
    }
    var leagues: [LeagueRef] {
        var seen = Set<Int>()
        return fixtures.map(\.league).filter { seen.insert($0.id).inserted && match($0.name) }
    }
    func toggleRow<L: View>(on: Bool, id: String, action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action) {
            HStack { label(); Image(systemName: on ? "star.fill" : "star").foregroundStyle(on ? Color.accentColor : .secondary) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(verbatim: on ? "on" : "off"))
        .accessibilityIdentifier(id)
    }
}

