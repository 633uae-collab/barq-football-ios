import SwiftUI

struct HomeView: View {
    @Environment(AppStore.self) private var store
    @State private var today: [Fixture] = []
    @State private var loading = false
    @State private var dayLoaded: String?
    @State private var error: String?
    @State private var loaded = false
    @State private var editing = false
    @State private var overnight: [Fixture] = []
    @State private var tomorrow: [Fixture] = []
    @State private var leagueSchedules: [Int: [Fixture]] = [:]
    @State private var scheduleLoading = false
    @State private var scheduleError: String?
    @State private var refreshGeneration = 0
    @State private var checkedCurrentDay = false
    @State private var schedule: [HomeFeed.ScheduleDay] = []
    @State private var showLaterDays = false
    @State private var stars: [StarPlayer]?
    @State private var footprintDetail: MatchDetail?
    @State private var lineupsReady: Set<Int> = []
    @State private var now = Date()
    @State private var visible = false
    @State private var adding = false
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // The launch coordinator decodes this off the main actor before mounting
        // Home. All existing cards participate in its first covered layout.
        let snapshot = LaunchHomePreparation.snapshot.flatMap { $0.usable(scope: LaunchHomePreparation.scope) ? $0 : nil }
        _today = State(initialValue: snapshot?.today ?? [])
        _tomorrow = State(initialValue: snapshot?.tomorrow ?? [])
        _stars = State(initialValue: snapshot?.stars)
        _lineupsReady = State(initialValue: snapshot?.lineupsReady ?? [])
        _loaded = State(initialValue: snapshot != nil)
        _dayLoaded = State(initialValue: snapshot.map { HomeFeed.dayKey(from: $0.savedAt) })
    }

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                LazyVStack(spacing: 14) {
                    feedContent
                }
                .animation(.smooth(duration: 0.3), value: store.homeSections)
                .padding(.horizontal)
                .padding(.top, 2)
            }
            .accessibilityIdentifier("home-scroll")
            .contentMargins(.bottom, 12, for: .scrollContent)
            .refreshable { await retryFeed() }
            // Native TabView supplies the safe content region. Clip the scroll surface
            // itself so only the screen gradient can extend beneath the glass bar.
            .frame(width: viewport.size.width, height: max(0, viewport.size.height - 8), alignment: .top)
            .clipped()
        }
        .screenBackground()
        .navigationTitle("FOTIQ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { BrandMark() }
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink(value: Route.notifications) {
                    Image(systemName: store.unread > 0 ? "bell.badge" : "bell")
                }
                .accessibilityLabel(Text("الإشعارات"))
                .accessibilityIdentifier("home-notifications")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink(value: Route.news) { Image(systemName: "newspaper") }
                    .accessibilityLabel(Text("الأخبار")).accessibilityIdentifier("home-news")
                Button { editing = true } label: { Image(systemName: "rectangle.3.group") }
                    .accessibilityLabel(Text("ترتيب الأقسام")).accessibilityIdentifier("home-reorder")
                NavigationLink(value: Route.settings) { Image(systemName: "gearshape") }
                    .accessibilityLabel(Text("الإعدادات")).accessibilityIdentifier("home-settings")
            }
        }
        .sheet(isPresented: $editing) { ReorderSectionsSheet() }
        .sheet(isPresented: $adding) { AddFavoritesSheet(fixtures: today + tomorrow) }
        .barqDestinations()
        .onAppear { visible = true }
        .onDisappear { visible = false }
        // Live refresh loop: one stable task (no restarts that cancel in-flight loads); refreshes only while Home is visible and the app is active.
        .task {
            await LaunchGate.wait()
            await load()
            while !Task.isCancelled {
                let hot = (today + overnight).contains { $0.isLive || HomeFeed.heroEligible($0, now: Date()) }
                try? await Task.sleep(for: .seconds(error != nil ? 90 : (hot ? 60 : 180)))
                if Task.isCancelled { break }
                if visible && scenePhase == .active { await load() }
            }
        }
        .task(id: ScheduleRequest(leagues: favorites.leagues, dayChecked: checkedCurrentDay,
                                  refresh: refreshGeneration, timeWindow: Int(now.timeIntervalSince1970 / 21600))) {
            await loadLeagueSchedules()
        }
        .onChange(of: today, initial: true) { rebuildSchedule() }
        .onChange(of: tomorrow) { rebuildSchedule() }
        .onChange(of: leagueSchedules) { rebuildSchedule() }
        .onChange(of: favorites.leagues) { rebuildSchedule() }
        .onChange(of: HomeFeed.dayKey(from: now)) { rebuildSchedule() }
        .task(id: footprintFixture?.id) { await loadFootprint() }
    }

    @ViewBuilder private var feedContent: some View {
        FavoritesHero(matches: today + overnight + tomorrow + leagueSchedules.values.flatMap { $0 },
                      lineupsReady: lineupsReady, clubs: store.favTeams, now: now, refresh: refreshGeneration) { adding = true }
        if let e = error {
            EmptyState(symbol: "wifi.exclamationmark", title: "تعذر التحميل", message: LocalizedStringKey(e))
            if loaded { Text("تعذر تحديث البيانات. المعروض آخر نسخة محمّلة").font(.footnote).foregroundStyle(.secondary) }
            Button("إعادة المحاولة") { Task { await retryFeed() } }.buttonStyle(.glass)
                .accessibilityIdentifier("home-retry")
        }
        if favorites.leagues.isEmpty {
            NavigationLink(value: Route.leagues) {
                Label("اختر الدوريات والبطولات من المفضلة", systemImage: "trophy")
            }.buttonStyle(.glass)
        } else {
            let tomorrowStart = HomeFeed.gulfCalendar.startOfDay(for: now.addingTimeInterval(86_400))
            let nearDays = schedule.prefix { $0.id <= tomorrowStart }
            ForEach(nearDays) { day in scheduleDay(day) }
            if nearDays.count < schedule.count {
                if nearDays.isEmpty && checkedCurrentDay && error == nil && scheduleError == nil {
                    Text("لا توجد مباريات اليوم أو غداً ضمن اختياراتك").font(.subheadline).foregroundStyle(.secondary)
                }
                Button {
                    showLaterDays.toggle()
                } label: {
                    Label(showLaterDays ? "عرض أقل" : "عرض المزيد",
                          systemImage: showLaterDays ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 32)
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier("schedule-toggle-later")
                if showLaterDays {
                    ForEach(schedule.dropFirst(nearDays.count)) { day in scheduleDay(day) }
                }
            }
            if let scheduleError, error == nil {
                Text(verbatim: scheduleError).font(.footnote).foregroundStyle(.secondary)
                Button("إعادة المحاولة") { refreshGeneration += 1 }.buttonStyle(.glass)
            } else if schedule.isEmpty && error == nil {
                if !checkedCurrentDay || scheduleLoading || !favorites.leagues.isSubset(of: Set(leagueSchedules.keys)) {
                    ProgressView().controlSize(.small).accessibilityLabel("جدول المباريات")
                } else {
                    Text("لا توجد مباريات مجدولة لاختياراتك حالياً").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        ForEach(store.homeSections.filter { $0 != "carousel" && $0 != "upcoming" }, id: \.self) { key in
            if loaded { section(key) }
        }
    }

    private func scheduleDay(_ day: HomeFeed.ScheduleDay) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: HomeFeed.dayTitle(day.id, now: now))
                .font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("schedule-day-\(HomeFeed.dayKey(from: day.id))")
            ForEach(day.competitions) { competition in
                CompetitionMatchesCard(group: competition, meta: store.competitionsByID[competition.id], language: store.lang)
            }
        }
    }

    @ViewBuilder func section(_ key: String) -> some View {
        switch key {
        case "stars":
            MatchFootprintCard(fixture: footprintFixture, stats: stars ?? [], detail: footprintDetail)
        case "ticker":
            let live = today.filter { $0.isLive && favorites.followsClub(in: $0) }
            if !live.isEmpty { LiveTicker(matches: live) }
        case "ai":
            if let i = store.notifications.first {
                NavigationLink(value: Route.match(i.fixture)) { InsightCard(insight: i) }.buttonStyle(.plain)
            }
        case "favorites":
            let favIds = Set(store.favTeams.map(\.id))
            let favs = today.filter { favIds.contains($0.home.id) || favIds.contains($0.away.id) }
            if !favs.isEmpty {
                SectionHeader(title: "فرقك اليوم", symbol: "star.fill")
                ForEach(favs) { MatchRow(f: $0) }
            }
        case "today":
            if loaded {
                SectionHeader(title: "مباريات اليوم", symbol: "soccerball")
                let list = Array(MatchSort.byImportance(today).prefix(12))
                if list.isEmpty { EmptyState(symbol: "calendar", title: "لا توجد مباريات اليوم") }
                ForEach(list) { MatchRow(f: $0) }
                NavigationLink(value: Route.leagues) {
                    Label("كل الدوريات", systemImage: "trophy").frame(maxWidth: .infinity)
                }.buttonStyle(.glass)
            }
        default: EmptyView()
        }
    }

    var favorites: HomeFeed.Favorites {
        store.matchFavorites
    }
    var heroMatches: [Fixture] { HomeFeed.hero(today + overnight + tomorrow, favorites: favorites, now: now) }

    private var footprintFixture: Fixture? {
        MatchFootprint.featured(today, favorites: favorites, stats: stars ?? [])
    }

    private func loadFootprint() async {
        guard let fixture = footprintFixture else { footprintDetail = nil; return }
        guard let detail: MatchDetail = try? await API.shared.get("/api/match/\(fixture.id)", maxAge: fixture.isLive ? 30 : 3600),
              !Task.isCancelled, footprintFixture?.id == detail.match.id else { return }
        footprintDetail = detail
    }

    private struct ScheduleRequest: Equatable {
        let leagues: Set<Int>
        let dayChecked: Bool
        let refresh: Int
        let timeWindow: Int
    }

    private func rebuildSchedule() {
        schedule = HomeFeed.schedule(today + tomorrow + leagueSchedules.values.flatMap { $0 },
                                     leagues: favorites.leagues, now: now)
    }

    private func retryFeed() async {
        await load()
        refreshGeneration += 1
    }

    private func loadLeagueSchedules() async {
        guard !Task.isCancelled else { return }
        let ids = favorites.leagues
        leagueSchedules = leagueSchedules.filter { ids.contains($0.key) }
        scheduleError = nil
        scheduleLoading = true
        defer { if !Task.isCancelled { scheduleLoading = false } }
        // A single cached calendar per selected competition also reaches knock-out rounds
        // weeks away. Reuse the league screen's API path and stop on a shared quota failure.
        let scope = LaunchHomePreparation.scope
        var needNetwork: [Int] = []
        for id in ids.sorted() {
            let entry = await LeagueScheduleCache.shared.read(id, scope: scope, now: Date())
            guard !Task.isCancelled else { return }
            if let entry { leagueSchedules[id] = entry.fixtures }
            if entry?.isFresh(at: Date()) != true { needNetwork.append(id) }
        }
        guard checkedCurrentDay else { return }
        await LaunchGate.wait()
        for id in needNetwork {
            do {
                try Task.checkCancellation()
                let result: LeagueFixtures = try await API.shared.get("/api/league/\(id)", maxAge: 300)
                try Task.checkCancellation()
                guard favorites.leagues.contains(id) else { continue }
                leagueSchedules[id] = result.next + result.last
                if result.stale == true {
                    scheduleError = L.s("بيانات المباريات مؤقتاً غير محدّثة")
                } else {
                    await LeagueScheduleCache.shared.store(.init(savedAt: Date(), fixtures: result.next + result.last),
                                                           league: id, scope: scope)
                }
            } catch {
                guard !Task.isCancelled else { return }
                scheduleError = loadMessage(error)
                if case APIError.dailyBudget = error { break }
                if case APIError.offline = error { break }
            }
        }
    }

    private func loadMessage(_ error: Error) -> String {
        if case APIError.dailyBudget = error { return error.localizedDescription }
        return L.s("ما قدرنا نحمّل المباريات. تحقق من اتصالك وجرّب مرة ثانية.")
    }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        now = Date()
        let day = HomeFeed.dayKey(from: now)
        defer { if !Task.isCancelled { checkedCurrentDay = true } }
        if let dayLoaded, dayLoaded != day {
            overnight = today.filter(\.isLive); today = []; tomorrow = []; loaded = false; lineupsReady = []; stars = nil; footprintDetail = nil
        }
        if !loaded, let saved = await LaunchHomeCache.shared.savedFixtures(scope: LaunchHomePreparation.scope), HomeFeed.dayKey(from: saved.savedAt) == day {
            today = saved.today; tomorrow = saved.tomorrow
            stars = saved.stars; lineupsReady = saved.lineupsReady
            loaded = true; dayLoaded = day
        }
        do {
            let current: FixturesResponse = try await API.shared.get("/api/fixtures?date=\(day)", maxAge: 60)
            try Task.checkCancellation()
            checkedCurrentDay = true
            today = current.fixtures
            dayLoaded = day
            now = Date()
            loaded = true
            saveLaunchSnapshot()
            error = current.stale == true ? L.s("بيانات المباريات مؤقتاً غير محدّثة") : nil
            if HomeFeed.gulfCalendar.component(.hour, from: now) < 4 && !favorites.teams.isEmpty {
                do {
                    let previous: FixturesResponse = try await API.shared.get("/api/fixtures?date=\(HomeFeed.dayKey(offset: -1, from: now))", maxAge: 120)
                    try Task.checkCancellation()
                    overnight = previous.fixtures.filter(\.isLive)
                    if previous.stale == true { error = L.s("بيانات المباريات مؤقتاً غير محدّثة") }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if case APIError.dailyBudget = error { throw error }
                    self.error = loadMessage(error)
                }
            } else { overnight = [] }
            let following: FixturesResponse = try await API.shared.get("/api/fixtures?date=\(HomeFeed.dayKey(offset: 1, from: now))", maxAge: 900)
            try Task.checkCancellation()
            tomorrow = following.fixtures
            if following.stale == true { error = L.s("بيانات المباريات مؤقتاً غير محدّثة") }
            saveLaunchSnapshot()
            if let s: StarsResponse = try? await API.shared.get("/api/stars", maxAge: 600) { stars = s.players }
            if footprintDetail?.match.id == footprintFixture?.id, footprintFixture?.isLive == true { await loadFootprint() }
            // Official lineups for pre-match hero cards only (few requests, cached server-side).
            var ready = lineupsReady
            for f in heroMatches where !f.isLive && !ready.contains(f.id) {
                if let d: MatchDetail = try? await API.shared.get("/api/match/\(f.id)", maxAge: 300), d.lineups.count >= 2 { ready.insert(f.id) }
            }
            lineupsReady = ready
            saveLaunchSnapshot()
        } catch is CancellationError {
            return
        } catch {
            self.error = loadMessage(error)
        }
    }

    private func saveLaunchSnapshot() {
        let snapshot = LaunchHomeSnapshot(scope: LaunchHomePreparation.scope, savedAt: Date(),
            today: today, tomorrow: tomorrow, stars: stars, lineupsReady: lineupsReady)
        Task { await LaunchHomeCache.shared.save(snapshot) }
    }
}

/// Top-5 carousel: swipe between the most important matches, glass page dots, auto-advance every 6s, pauses on touch.
struct TopCarousel: View {
    let matches: [Fixture]
    @State private var index: Int? = 0
    @State private var paused = false
    var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { i, f in
                        NavigationLink(value: Route.match(f.id)) { HeroCard(f: f, rank: i + 1, total: matches.count) }
                            .buttonStyle(.plain)
                            .containerRelativeFrame(.horizontal)
                            .id(i)
                    }
                }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $index)
            .scrollIndicators(.hidden)
            .simultaneousGesture(DragGesture().onChanged { _ in paused = true })
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 8) {
                    ForEach(matches.indices, id: \.self) { i in
                        Button { withAnimation { index = i } } label: {
                            Circle().fill(i == (index ?? 0) ? Color.accentColor : Color.secondary.opacity(0.4))
                                .frame(width: i == (index ?? 0) ? 10 : 7, height: i == (index ?? 0) ? 10 : 7)
                        }
                        .accessibilityLabel(Text("مباراة \(i + 1)"))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glassEffect(.regular, in: .capsule)
            }
        }
        .task(id: paused) {
            guard !paused else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                if paused || matches.isEmpty { break }
                withAnimation(.smooth) { index = ((index ?? 0) + 1) % matches.count }
            }
        }
    }
}

/// Team name that wraps to two lines and scales down slightly instead of truncating.
struct TeamName: View {
    let name: String
    var font: Font = .subheadline.bold()
    var body: some View {
        Text(verbatim: name).font(font)
            .lineLimit(2).minimumScaleFactor(0.75)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct HeroCard: View {
    let f: Fixture
    let rank: Int
    let total: Int
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                RemoteImage(url: f.league.logo, fallback: "trophy", size: 20)
                Text(f.league.name).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer()
                Text("\(rank) من \(total)").font(.caption.bold()).monospacedDigit()
                    .padding(.horizontal, 8).padding(.vertical, 3).glassEffect(.regular, in: .capsule)
            }
            HStack {
                VStack(spacing: 6) { RemoteImage(url: f.home.logo, size: 52); TeamName(name: f.home.name) }.frame(maxWidth: .infinity)
                VStack(spacing: 6) {
                    FixtureScore(f: f).font(.system(size: 30, weight: .heavy, design: .rounded)).monospacedDigit()

                    StatusBadge(f: f)
                    if !Calendar.current.isDateInToday(f.kickoff) { Text(Fmt.dateLabel(f.kickoff)).font(.caption2).foregroundStyle(.secondary) }
                }
                VStack(spacing: 6) { RemoteImage(url: f.away.logo, size: 52); TeamName(name: f.away.name) }.frame(maxWidth: .infinity)
            }
            if let v = f.venue { Label(v, systemImage: "sportscourt").font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background {
            // Stadium-style backdrop drawn natively (no stock photo).
            ZStack {
                LinearGradient(colors: [.green.opacity(0.35), .blue.opacity(0.35), .black.opacity(0.4)], startPoint: .top, endPoint: .bottom)
                Image(systemName: "sportscourt").resizable().scaledToFit().foregroundStyle(.white.opacity(0.06)).padding(10)
            }.clipShape(.rect(cornerRadius: 28))
        }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28))
        .padding(.horizontal, 2)
    }
}

struct LiveTicker: View {
    let matches: [Fixture]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "مباشر الآن", symbol: "dot.radiowaves.left.and.right")
            ScrollView(.horizontal) {
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        ForEach(matches) { f in
                            NavigationLink(value: Route.match(f.id)) {
                                HStack(spacing: 8) {
                                    RemoteImage(url: f.home.logo, size: 26)
                                    FixtureScore(f: f).font(.headline).monospacedDigit()
                                    RemoteImage(url: f.away.logo, size: 26)
                                    VStack {
                                        LivePill(minute: f.status.elapsed, extra: f.status.extra, status: f.status.short)
                                        KickoffLabel(date: f.kickoff)
                                    }
                                }
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .frame(minHeight: 48)
                                .contentShape(.capsule)
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(Text(verbatim: "\(f.home.name): \(f.goals.home.map(String.init) ?? "–")؛ \(f.away.name): \(f.goals.away.map(String.init) ?? "–")"))
                                .glassEffect(.regular.interactive(), in: .capsule)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }
}

struct InsightCard: View {
    let insight: Insight
    var body: some View {
        GlassCard(interactive: true) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: insight.symbol).font(.title3).foregroundStyle(.cyan)
                    Text(insight.title).font(.subheadline.bold()).lineLimit(2)
                    Spacer()
                    Text("\(insight.minute)'").font(.caption.bold()).monospacedDigit()
                }
                Text(insight.body).font(.callout).foregroundStyle(.secondary)
                if let n = insight.nums, !n.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(n.keys.sorted(), id: \.self) { k in
                            VStack(spacing: 2) { Text(n[k]!.text).font(.caption.bold()).monospacedDigit(); Text(L.metric(k)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
                        }
                    }
                }
                Text(Fmt.ago(insight.date)).font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }
}

struct ReorderSectionsSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    static let names: [String: (LocalizedStringKey, String)] = [
        "carousel": ("المباريات المفضلة", "sparkles.rectangle.stack"), "ticker": ("مباشر الآن", "dot.radiowaves.left.and.right"),
        "ai": ("آخر تحليل AI", "brain.head.profile"), "favorites": ("فرقك اليوم", "star"), "today": ("مباريات اليوم", "soccerball"),
        "stars": ("بصمة اللقاء", "waveform.path.ecg"), "upcoming": ("مباريات دورياتي وبطولاتي", "calendar"),
    ]
    var body: some View {
        @Bindable var s = store
        NavigationStack {
            List {
                Section {
                    let fixed = ["carousel", "upcoming"]
                    let movable = store.homeSections.filter { !fixed.contains($0) }
                    ForEach(fixed, id: \.self) { k in
                        Label(Self.names[k]?.0 ?? "", systemImage: Self.names[k]?.1 ?? "square")
                            .accessibilityIdentifier("reorder-row-\(k)")
                    }
                    ForEach(movable, id: \.self) { k in
                        Label(Self.names[k]?.0 ?? "", systemImage: Self.names[k]?.1 ?? "square")
                            .accessibilityIdentifier("reorder-row-\(k)")
                    }
                    .onMove { offsets, destination in
                        var order = movable
                        order.move(fromOffsets: offsets, toOffset: destination)
                        s.homeSections = fixed + order
                    }
                } header: { Text("اسحب لتغيير الترتيب") }
                Section {
                    // Live preview: miniature of the Home page in the order being edited.
                    VStack(spacing: 6) {
                        ForEach(Array((["carousel", "upcoming"] + store.homeSections.filter { $0 != "carousel" && $0 != "upcoming" }).enumerated()), id: \.element) { i, k in
                            HStack(spacing: 10) {
                                Text(verbatim: "\(i + 1)").font(.caption.bold()).monospacedDigit()
                                    .frame(width: 22, height: 22).glassEffect(.regular, in: .circle)
                                Image(systemName: Self.names[k]?.1 ?? "square").foregroundStyle(Color.accentColor)
                                Text(Self.names[k]?.0 ?? "").font(.footnote)
                                Spacer()
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
                        }
                    }
                    .animation(.smooth, value: s.homeSections)
                    .accessibilityIdentifier("reorder-preview")
                } header: { Text("معاينة الرئيسية") }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("ترتيب الأقسام")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("تم", systemImage: "checkmark") { dismiss() }.buttonStyle(.glassProminent) }
                ToolbarItem(placement: .cancellationAction) { Button("استعادة الافتراضي", systemImage: "arrow.counterclockwise") { withAnimation { s.homeSections = AppStore.defaultSections } }
                        .accessibilityIdentifier("reorder-reset") }
            }
        }
    }
}

