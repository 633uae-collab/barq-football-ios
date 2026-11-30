import SwiftUI

/// Fixed height shared by every hero state so the top card never changes size.
let heroHeight: CGFloat = 206

/// TOP: favorite matches that are live or start within 60 min. One full-size match per page, swipe like iOS pages.
/// Selection is keyed by fixture id, so a refresh never jumps back to the first match.
struct FavoritesHero: View {
    let matches: [Fixture]
    let lineupsReady: Set<Int>
    var clubs: [TeamRef] = []
    var dataAvailable = true
    var onAdd: () -> Void
    @State private var selected: Int?

    var body: some View {
        VStack(spacing: 6) {
            if !clubs.isEmpty {
                GeometryReader { rail in
                    let gap: CGFloat = 10
                    let count = CGFloat(clubs.count)
                    let slot = max(76, (rail.size.width - (count - 1) * gap) / count)
                    ScrollView(.horizontal) {
                        HStack(spacing: gap) {
                            ForEach(clubs) { club in
                                let match = matches.first { $0.home.id == club.id || $0.away.id == club.id }
                                NavigationLink(value: match.map { Route.match($0.id) } ?? Route.team(club.id)) {
                                    RemoteImage(url: club.logo, size: 60)
                                        .frame(width: slot, height: 68).contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(verbatim: club.name))
                                .accessibilityIdentifier("hero-club-\(club.id)")
                            }
                        }
                        .frame(minWidth: rail.size.width)
                    }
                    .scrollIndicators(.hidden)
                    .accessibilityIdentifier("hero-clubs")
                }
                .frame(height: 68)
            }
            if !dataAvailable {
                Label("البث المباشر", systemImage: "dot.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity, minHeight: 36)
            } else if matches.isEmpty {
                HeroEmpty(onAdd: onAdd)
            } else {
                if !matches.contains(where: \.isLive) {
                    Text("لا توجد مباريات مباشرة حالياً").font(.subheadline).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(matches) { f in
                            FavoriteHeroCard(f: f, lineupsReady: lineupsReady.contains(f.id), hasPager: matches.count > 1)
                                .overlay(alignment: .bottom) {
                                    if matches.count > 1 { pager.padding(.bottom, 8) }
                                }
                                .containerRelativeFrame(.horizontal)
                                .id(f.id)
                        }
                    }.scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $selected)
                .scrollIndicators(.hidden)
                .frame(height: heroHeight - 24)
                .accessibilityIdentifier("home-hero")
                .accessibilityValue(Text(verbatim: "\(selected ?? matches[0].id)"))

            }
        }
        .modifier(HeroBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-live-card")
        .onAppear { selected = HomeFeed.keepSelection(selected, in: matches.map(\.id)) }
        .onChange(of: matches.map(\.id)) { _, ids in selected = HomeFeed.keepSelection(selected, in: ids) }
    }
    var pager: some View {
        HStack(spacing: 6) {
            ForEach(matches) { f in
                let on = f.id == (selected ?? matches.first?.id)
                Button { withAnimation(.smooth) { selected = f.id } } label: {
                    Capsule().fill(on ? Color.accentColor : Color.white.opacity(0.25))
                        .frame(width: on ? 14 : 5, height: 5)
                        .frame(minWidth: 24, minHeight: 24)
                }.buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "\(f.home.name) - \(f.away.name)"))
            }
        }.accessibilityIdentifier("hero-dots")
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
    var hasPager = false
    var body: some View {
        VStack(spacing: 8) {
            NavigationLink(value: Route.match(f.id)) {
                VStack(spacing: 8) {
                    HStack {
                        RemoteImage(url: f.league.logo, fallback: "trophy", size: 20)
                        Text(f.league.name).font(.caption.weight(.semibold)).lineLimit(1)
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
            if !f.isLive {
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
        .padding(.bottom, hasPager ? 24 : 0)
        .frame(maxWidth: .infinity, minHeight: heroHeight - 24)
    }

    func team(_ t: TeamRef) -> some View {
        VStack(spacing: 6) {
            RemoteImage(url: t.logo, size: 52)
            Text(verbatim: t.name).font(.subheadline.bold()).lineLimit(2).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity)
    }

    @ViewBuilder var center: some View {
        if f.isLive {
            VStack(spacing: 6) {
                FixtureScore(f: f).font(.system(size: 30, weight: .heavy, design: .rounded)).monospacedDigit()
                    .accessibilityIdentifier("hero-score")
                LivePill(minute: f.status.elapsed, extra: f.status.extra, status: f.status.short)
                KickoffLabel(date: f.kickoff)
            }
        } else {
            VStack(spacing: 4) {
                // Per-second countdown for users. Under UI tests (FOTIQ_UI_TEST=1) it ticks every 30 s: a 1 s re-render of the glass hero
                // kept the app from ever going idle for XCUITest when a favourite kicked off within the hero window (same issue as LivePill).
                LaunchPreparedCountdown(kickoff: f.kickoff)
                Text("على البداية").font(.caption2).foregroundStyle(.secondary)
                KickoffLabel(date: f.kickoff)
                Text("بتوقيت الإمارات").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct CompetitionMatchesCard: View {
    let group: HomeFeed.CompetitionGroup
    let meta: LeagueMeta?
    let language: String

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    RemoteImage(url: group.league.logo ?? meta?.logo, fallback: "trophy", size: 26)
                    Text(verbatim: HomeFeed.leagueName(group.league, meta: meta, language: language))
                        .font(.headline)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("schedule-league-\(group.id)")
                ForEach(group.matches) { fixture in
                    Divider()
                    UpcomingRow(f: fixture)
                }
            }
        }
    }
}

struct UpcomingRow: View {
    let f: Fixture
    @Environment(AppStore.self) private var store
    var body: some View {
        let starred = store.savedMatches.contains(f.id)
        HStack(spacing: 4) {
            NavigationLink(value: Route.match(f.id)) {
                HStack(spacing: 4) {
                    teamCol(f.home)
                    VStack(spacing: 3) {
                        if f.isLive || f.isDone {
                            FixtureScore(f: f).font(.headline).monospacedDigit()
                            StatusBadge(f: f)
                        } else if HomeFeed.notStarted.contains(f.status.short) {
                            Text(HomeFeed.uaeTime(f.kickoff)).font(.subheadline.bold()).monospacedDigit()
                            Text("القادمة").font(.caption2).foregroundStyle(.secondary)
                        } else { StatusBadge(f: f) }
                    }.frame(minWidth: 64)
                    teamCol(f.away)
                }
                .padding(.vertical, 4).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "\(f.home.name) × \(f.away.name) · \(statusLabel) · \(resultLabel)"))
            .accessibilityIdentifier("upcoming-row-\(f.id)")
            .accessibilityValue(Text(verbatim: "\(f.ts)"))
            Button { withAnimation(.snappy) { store.toggleSaved(f.id) } } label: {
                Image(systemName: starred ? "star.fill" : "star").font(.footnote.bold())
                    .foregroundStyle(starred ? Color.accentColor : .secondary)
                    .frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(starred ? "إزالة من المفضلة" : "إضافة للمفضلة"))
            .accessibilityValue(Text(verbatim: starred ? "on" : "off"))
            .accessibilityIdentifier("upcoming-star-\(f.id)")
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
    func teamCol(_ t: TeamRef) -> some View {
        VStack(spacing: 6) {
            RemoteImage(url: t.logo, size: 38)
            Text(t.name).font(.caption.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity)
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

