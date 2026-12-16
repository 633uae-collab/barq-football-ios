import SwiftUI
import Charts

enum MCTab: String, CaseIterable { case timeline, lineups, stats, h2h, predict, ai
    var title: LocalizedStringKey { switch self { case .timeline: "الأحداث"; case .lineups: "التشكيلة"; case .stats: "الإحصائيات"; case .h2h: "المواجهات"; case .predict: "التوقعات"; case .ai: "تحليل AI" } }
    var symbol: String { switch self { case .timeline: "list.bullet.below.rectangle"; case .lineups: "sportscourt"; case .stats: "chart.bar.xaxis"; case .h2h: "shield.lefthalf.filled"; case .predict: "chart.pie"; case .ai: "brain.head.profile" } }
}

struct MatchCenterView: View {
    let fixtureId: Int
    @Environment(AppStore.self) private var store
    @State private var d: MatchDetail?
    @State private var minuteStart = Date()
    @State private var error: String?
    @State private var tab: MCTab = .timeline
    @State private var msg: String?
    // Scroll stability: when new events are inserted above while the user is scrolled down, keep their view in place.
    @State private var scrollPos = ScrollPosition(edge: .top)
    @State private var offsetY: CGFloat = 0
    @State private var holdPosition = false
    @State private var pendingY: CGFloat?   // last compensated offset; offsetY lags one layout pass behind scrollTo
    @State private var stabilizer = TimelineOrder.Stabilizer()   // keeps events across transiently shorter API responses
    @State private var contentH: CGFloat = 0
    @State private var transientFailure = false
    @State private var latestLoad = UUID()
    @State private var replayStep = 0
    private var replay: Bool { UserDefaults.standard.bool(forKey: "replay") }
    private var refreshSeconds: Double { replay ? 6 : 15 }

    var body: some View {
        ScrollView {
            LoadState(value: d, error: error, retry: load) { d in
                let beforeKickoff = HomeFeed.notStarted.contains(d.match.status.short) || d.match.status.short == "PST"
                VStack(spacing: 16) {
                    VStack(spacing: 4) {
                        Scoreboard(f: d.match, minuteStart: minuteStart, stale: d.stale == true || error != nil)
                        if HomeFeed.notStarted.contains(d.match.status.short) && d.match.kickoff > Date() {
                            BehindMatchView(detail: d)
                                .id(d.match.id)
                        }
                    }
                    GlassEffectContainer(spacing: 8) {
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(MCTab.allCases, id: \.self) { t in
                                    let details = t == .timeline
                                    let label = Label(details ? "التفاصيل" : t.title, systemImage: details ? "info.circle" : t.symbol)
                                        .font(.subheadline)
                                    Group {
                                        if tab == t {
                                            Button { } label: { label }.buttonStyle(.glassProminent)
                                        } else {
                                            Button { withAnimation(.snappy) { tab = t } } label: { label }.buttonStyle(.glass)
                                        }
                                    }
                                    .accessibilityIdentifier(details ? "match-tab-details" : "match-tab-\(t.rawValue)")
                                    .accessibilityAddTraits(tab == t ? .isSelected : [])
                                }
                            }.padding(.horizontal, 2)
                        }.scrollIndicators(.hidden)
                    }
                    switch tab {
                    case .timeline:
                        if !beforeKickoff {
                            GlassCard {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("مجريات").font(.headline)
                                    Divider()
                                    TimelineSection(d: d, stableIDs: stabilizer.aliases, animateInsert: !holdPosition)
                                }
                            }
                        }
                        MatchOverview(fixture: d.match, lineups: d.lineups).id(d.match.id)
                    case .lineups: LineupSection(lineups: d.lineups, fixture: d.match)
                    case .stats: StatsSection(stats: d.statistics)
                    case .h2h: H2HSection(home: d.match.home.id, away: d.match.away.id)
                    case .predict: PredictionSection(fixtureId: d.match.id)
                    case .ai: MatchAISection(fixtureId: d.match.id, live: d.match.isLive)
                    }
                }.padding(.horizontal).padding(.bottom, 30)
            }
        }
        .scrollPosition($scrollPos)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in offsetY = y }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { old, new in
            contentH = new
            if holdPosition, new > old {
                // Content can grow in several layout passes (two-line names measured lazily); accumulate from the
                // last target instead of the not-yet-updated offset, otherwise later passes under-compensate.
                let target = (pendingY ?? offsetY) + (new - old)
                pendingY = target
                scrollPos.scrollTo(y: target)
            }
        }
        .screenBackground()
        .navigationTitle(d.map { "\($0.match.home.label) × \($0.match.away.label)" } ?? "المباراة")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let f = d?.match {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { store.toggleSaved(f.id) } label: { Image(systemName: store.savedMatches.contains(f.id) ? "bookmark.fill" : "bookmark") }
                        .accessibilityIdentifier("match-save")
                        .accessibilityValue(store.savedMatches.contains(f.id) ? "saved" : "unsaved")
                    Menu {
                        if f.isUpcoming { Button("أضف لتقويم الآيفون", systemImage: "calendar.badge.plus") { Task { do { try await CalendarService.add(f); msg = "تمت الإضافة للتقويم" } catch { msg = error.localizedDescription } } } }
                        if !f.isDone { Button("تابع على شاشة القفل", systemImage: "platter.filled.bottom.iphone") { do { if let detail = d { try LiveActivities.start(detail) } else { try LiveActivities.start(for: f) }; msg = "بدأت المتابعة المباشرة" } catch { msg = error.localizedDescription } } }
                        Button("تفعيل تنبيهات المحلل", systemImage: "bell.badge") { Task { _ = await Notifier.requestPermission() } }
                    } label: { Image(systemName: "ellipsis") }
                }
            }
        }
        .alert(msg ?? "", isPresented: Binding(get: { msg != nil }, set: { if !$0 { msg = nil } })) { Button("تم") {} }
        .barqDestinations()
        .onFootballReconnect { if error != nil { Task { await load() } } }
        .task {
            await load()
            guard !Task.isCancelled, d == nil, transientFailure, !replay else { return }
            let failed = latestLoad
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            if failed == latestLoad && d == nil { await load() }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(refreshSeconds))
                guard !Task.isCancelled else { return }
                if let f = d?.match, f.isLive || replay || (f.status.short == "NS" && (-7200...7200).contains(Date().timeIntervalSince(f.kickoff))) {
                    await load()
                    if let detail = d, !replay { await LiveActivities.update(detail) }
                }
            }
        }
    }
    @MainActor func load() async {
        guard !Task.isCancelled else { return }
        let token = UUID()
        latestLoad = token
        transientFailure = false
        holdPosition = false
        pendingY = nil
        // QA replay mode (-replay YES): steps through REAL snapshots recorded from the backend during a live match.
        let path = replay ? "/api/replay/\(fixtureId)/\(replayStep)" : "/api/match/\(fixtureId)"
        do {
            let new: MatchDetail = try await API.shared.get(path)
            guard !Task.isCancelled else { return }
            guard latestLoad == token else { return }
            if replay { replayStep += 1 }
            var merged = new
            merged.resolveLineupPhotos(previous: d)
            if d?.match.id != new.match.id || d?.match.status != new.match.status {
                let sample = new.fetchedAt.map { Date(timeIntervalSince1970: $0 > 1e11 ? $0 / 1000 : $0) } ?? Date()
                minuteStart = min(Date(), sample)
                if let start = new.match.periodStart, let minute = new.match.status.elapsed {
                    let offset = new.match.status.short == "2H" ? 45 : 0
                    let played = (minute + (new.match.status.extra ?? 0) - offset) * 60
                    let anchor = Date(timeIntervalSince1970: Double(start + played))
                    if (0..<60).contains(sample.timeIntervalSince(anchor)) { minuteStart = anchor }
                }
            }
            if let old = d, old.match.id == new.match.id {
                merged.events = stabilizer.merge(previous: old.events, incoming: new.events)
            } else {
                stabilizer.seed(new.events)
            }
            // compare what is displayed (merged), not the raw response, which may be transiently shorter
            let grew = merged.events.count > (d?.events.count ?? 0) && d != nil
            pendingY = nil
            holdPosition = grew && offsetY > 260   // user is reading further down: do not yank the list
            let y0 = offsetY, h0 = contentH
            d = merged; error = nil
            if holdPosition {
                // Final exact correction once lazy rows have been measured: keep the reader's content where it was.
                try? await Task.sleep(for: .milliseconds(450))
                guard latestLoad == token, !Task.isCancelled else { return }
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { scrollPos.scrollTo(y: y0 + (contentH - h0)) }
                try? await Task.sleep(for: .milliseconds(300))
                guard latestLoad == token else { return }
                holdPosition = false; pendingY = nil
            }
        } catch {
            guard !Task.isCancelled else { return }
            guard latestLoad == token else { return }
            let fallback: MatchDetail? = d == nil && !replay ? await API.shared.saved(path, after: error) : nil
            guard latestLoad == token, !Task.isCancelled else { return }
            if var saved = fallback, saved.match.id == fixtureId {
                saved.resolveLineupPhotos()
                d = saved
            }
            if case APIError.temporary = error { transientFailure = true }
            self.error = error.localizedDescription
        }
    }
}

struct Scoreboard: View {
    let f: Fixture
    let minuteStart: Date
    let stale: Bool
    var body: some View {
        VStack(spacing: 14) {
            NavigationLink(value: Route.league(f.league.id)) {
                VStack(spacing: 2) {
                    HStack(spacing: 5) {
                        RemoteImage(url: f.league.logo, fallback: "trophy", size: 17)
                        Text(f.league.label).font(.caption.weight(.semibold))
                    }
                    if let round = f.league.round { Text(FootballTerm.value(round)).font(.caption2).foregroundStyle(.secondary) }
                }
            }.buttonStyle(.plain)
            HStack(alignment: .top) {
                team(f.home)
                VStack(spacing: 5) {
                    if f.isLive || f.isDone {
                        if f.isLive { matchClock }
                        FixtureScore(f: f)
                            .font(.system(size: 44, weight: .heavy, design: .rounded)).monospacedDigit()
                            .lineLimit(1).contentTransition(.numericText())
                        if f.isDone { StatusBadge(f: f) }
                    } else if f.status.short == "NS" {
                        MatchKickoff(f: f)
                    } else if f.status.short == "TBD" {
                        Text("التوقيت غير مؤكد").font(.caption)
                    } else {
                        Text(verbatim: f.status.label).font(.caption)
                    }
                    if f.status.short != "NS" { Text(Fmt.dateLabel(f.kickoff)).font(.caption2).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.center)
                .layoutPriority(f.isUpcoming ? 1 : 0)
                team(f.away)
            }
            if f.status.short == "NS" {
                TimelineView(.explicit([Date.distantPast, f.kickoff])) { _ in
                    if Date() < f.kickoff { MatchVoteCard(fixture: f).id(f.id) }
                }
            }
        }
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
    }
    @ViewBuilder private var matchClock: some View {
        let status = f.status
        Group {
            switch status.short {
            case "HT", "BT": Text("استراحة")
            case "INT", "SUSP": Text("اللعب متوقف")
            case "P": Text("ركلات الترجيح")
            default:
                if let minute = status.elapsed {
                    TimelineView(.periodic(from: minuteStart, by: 1)) { tick in
                        // The feed resolves minutes. Interpolate only inside the confirmed minute.
                        let extra = status.extra.flatMap { $0 > 0 ? "+\($0)" : nil } ?? ""
                        let prefix = String(minute) + extra
                        let seconds = min(59, max(0, Int(tick.date.timeIntervalSince(minuteStart))))
                        Text(verbatim: stale ? prefix + "′" : String(format: "%@:%02d", prefix, seconds))
                    }
                } else { Text("مباشر") }
            }
        }
        .font(.system(.subheadline, design: .rounded, weight: .semibold))
        .monospacedDigit().foregroundStyle(.secondary)
        .accessibilityIdentifier("match-live-clock")
    }

    func team(_ t: TeamRef) -> some View {
        NavigationLink(value: Route.team(t.id)) {
            VStack(spacing: 8) { RemoteImage(url: t.logo, size: 58); Text(t.label).accessibilityIdentifier("score-team-\(f.id)-\(t.id)").font(.subheadline.bold()).multilineTextAlignment(.center) }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }
}

/// Timeline ordering: newest at top, kickoff at bottom. Sort key = elapsed, then extra, then API order (later on top).
enum TimelineOrder {
    enum Marker: String { case kickoff, ht, ft }
    enum Row: Hashable { case event(index: Int, MatchEvent), marker(Marker) }
    static let pastHT: Set<String> = ["HT", "2H", "ET", "BT", "P", "FT", "AET", "PEN"]
    static func rows(_ events: [MatchEvent], status: String) -> [Row] {
        // Same-minute ties: API-SPORTS reshuffles same-minute events between refreshes (seen in recorded real snapshots,
        // e.g. 4 half-time subs), so ties are ordered deterministically by type priority then stable key, never by array index.
        typealias K = (Int, Int, Int, String)
        var items: [(K, Row)] = events.enumerated().map { i, e in ((e.time.elapsed ?? 0, e.time.extra ?? 0, priority(e), key(e) + "|" + (e.player?.name ?? "")), .event(index: i, e)) }
        if pastHT.contains(status) {
            // HT sits above every first-half event (incl. 45+x stoppage) and below the first second-half event
            items.append(((45, 999, 0, ""), .marker(.ht)))
        }
        if Fixture.doneCodes.contains(status) { items.append(((Int.max, 0, 0, ""), .marker(.ft))) }
        let sorted = items.sorted { l, r in
            if l.0.0 != r.0.0 { return l.0.0 > r.0.0 }
            if l.0.1 != r.0.1 { return l.0.1 > r.0.1 }
            if l.0.2 != r.0.2 { return l.0.2 > r.0.2 }
            return l.0.3 > r.0.3
        }.map(\.1)
        return sorted + [.marker(.kickoff)]
    }
    /// Within one minute: goal above VAR above card above substitution.
    static func priority(_ e: MatchEvent) -> Int {
        switch e.type.lowercased() { case "goal": 4; case "var": 3; case "card": 2; case "subst": 1; default: 0 }
    }
    /// Stable identity per event: fixture-independent key of type+minute+extra+player+team (+detail),
    /// with an occurrence counter for genuine duplicates. Independent of API array position, so a refresh never re-creates rows.
    static func key(_ e: MatchEvent) -> String {
        let t = e.type.lowercased()
        // Goals/VAR: the scorer is often missing on the first report and filled in a refresh later (seen live 2026-11-02,
        // goal 69' team 21159), so the player is not part of their identity; same-slot duplicates get the #n counter.
        let who = (t == "goal" || t == "var") ? "" : (e.player?.id.map(String.init) ?? e.player?.name ?? "")
        // API-SPORTS renumbers "Substitution N" and may re-label goal details between refreshes (seen live 2026-11-02,
        // Vancouver-Seattle), so those details are excluded; subs use the outgoing player (assist) instead.
        let extra: String = switch t {
        case "subst": e.assist?.id.map(String.init) ?? e.assist?.name ?? ""
        case "goal", "var": ""   // VAR detail also changes ("" -> "Penalty confirmed") on later refreshes
        default: e.detail ?? ""
        }
        return "\(t)|\(e.time.elapsed ?? 0)|\(e.time.extra ?? 0)|\(who)|\(e.team.id)|\(extra)"
    }
    /// Keeps previously seen events across refreshes: API-SPORTS sometimes returns a transiently shorter events list.
    /// An event missing from a response is kept until it has been absent `maxMisses` consecutive responses
    /// (a genuine API revision, e.g. an event deleted after VAR); revised fields of still-present events always win.
    struct Stabilizer {
        static let maxMisses = 3
        var misses: [String: Int] = [:]
        /// Current provider key -> first displayed row id. API-Football can correct an
        /// event minute/player after publishing it; the corrected content should replace
        /// the row without SwiftUI destroying and recreating that row.
        private(set) var aliases: [String: String] = [:]
        mutating func seed(_ events: [MatchEvent]) {
            for (key, _) in TimelineOrder.keyedEvents(events) where aliases[key] == nil { aliases[key] = key }
        }
        mutating func merge(previous: [MatchEvent], incoming: [MatchEvent]) -> [MatchEvent] {
            let incomingKeyed = TimelineOrder.keyedEvents(incoming)
            let inKeys = Set(incomingKeyed.map(\.0))
            let prevKeyed = TimelineOrder.keyedEvents(previous), prevKeys = Set(prevKeyed.map(\.0))
            seed(previous)
            // In-place provider revisions keep their row id, but a genuinely new event
            // must never steal the identity of a temporarily missing event. API-Football
            // often publishes several substitutions for one team within a minute, so
            // type+team alone is not an identity. Require compatible participants/details
            // and a unique one-to-one candidate in both directions.
            func participant(_ p: NamedRef?) -> String { p?.id.map(String.init) ?? p?.name ?? "" }
            func isRevision(_ old: MatchEvent, _ new: MatchEvent) -> Bool {
                let type = old.type.lowercased()
                guard type == new.type.lowercased(), old.team.id == new.team.id else { return false }
                switch type {
                case "subst":
                    return participant(old.player) == participant(new.player)
                        && participant(old.assist) == participant(new.assist)
                case "card":
                    return participant(old.player) == participant(new.player)
                        && (old.detail ?? "") == (new.detail ?? "")
                case "goal", "var":
                    let a = participant(old.player), b = participant(new.player)
                    let compatiblePlayer = a.isEmpty || b.isEmpty || a == b
                    return compatiblePlayer && abs((old.time.elapsed ?? 0) - (new.time.elapsed ?? 0)) <= 15
                default:
                    return participant(old.player) == participant(new.player)
                        && participant(old.assist) == participant(new.assist)
                        && (old.detail ?? "") == (new.detail ?? "")
                }
            }
            let missing = prevKeyed.filter { !inKeys.contains($0.0) }
            let added = incomingKeyed.filter { !prevKeys.contains($0.0) }
            var revised: [String: String] = [:], usedNew = Set<String>()
            for (oldKey, oldEvent) in missing {
                let candidates = added.filter { !usedNew.contains($0.0) && isRevision(oldEvent, $0.1) }
                guard candidates.count == 1, let candidate = candidates.first else { continue }
                let reverse = missing.filter { isRevision($0.1, candidate.1) }
                guard reverse.count == 1 else { continue }
                aliases[candidate.0] = aliases[oldKey] ?? oldKey
                revised[oldKey] = candidate.0
                usedNew.insert(candidate.0)
            }
            for k in inKeys where aliases[k] == nil { aliases[k] = k }
            var out = incoming
            for (k, e) in prevKeyed where !inKeys.contains(k) {
                if revised[k] != nil { misses[k] = nil; continue }
                let n = misses[k, default: 0] + 1
                if n < Self.maxMisses { misses[k] = n; out.append(e) } else { misses[k] = nil }
            }
            for k in inKeys { misses[k] = nil }
            let displayed = Set(TimelineOrder.keyedEvents(out).map(\.0))
            aliases = aliases.filter { displayed.contains($0.key) }
            return out
        }
    }
    static func keyedEvents(_ events: [MatchEvent]) -> [(String, MatchEvent)] {
        keyed(events, status: "").compactMap { if case .event(_, let e) = $0.row { return ($0.key, e) }; return nil }
    }
    struct Keyed { let key: String; let row: Row }
    static func keyed(_ events: [MatchEvent], status: String) -> [Keyed] {
        var seen: [String: Int] = [:]
        return rows(events, status: status).map { r in
            switch r {
            case .marker(let m): return Keyed(key: "m-" + m.rawValue, row: r)
            case .event(_, let e):
                let k = key(e); let n = seen[k, default: 0]; seen[k] = n + 1
                return Keyed(key: n == 0 ? k : "\(k)#\(n)", row: r)
            }
        }
    }
}

struct TimelineSection: View {
    let d: MatchDetail
    var stableIDs: [String: String] = [:]
    var animateInsert = true
    var body: some View {
        if d.events.isEmpty && d.match.isUpcoming { EmptyState(symbol: "list.bullet.below.rectangle", title: "لا توجد أحداث بعد") }
        else {
            VStack(spacing: 0) {
                ForEach(TimelineOrder.keyed(d.events, status: d.match.status.short).map {
                    TimelineOrder.Keyed(key: stableIDs[$0.key] ?? $0.key, row: $0.row)
                }, id: \.key) { item in
                    switch item.row {
                    case .marker(let m): marker(m).accessibilityElement(children: .combine).accessibilityIdentifier("tl-\(item.key)")
                    case .event(_, let e): eventRow(e).accessibilityElement(children: .contain).accessibilityIdentifier("tl-\(item.key)")
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.vertical, 6)
            .background(alignment: .center) { Rectangle().fill(.secondary.opacity(0.35)).frame(width: 2) }
            .animation(animateInsert ? .snappy : nil, value: d.events.count)
        }
    }

    func minuteText(_ e: MatchEvent) -> String { e.time.elapsed.map { String($0) + (e.time.extra.map { "+\($0)" } ?? "") + "′" } ?? "–" }

    @ViewBuilder func eventRow(_ e: MatchEvent) -> some View {
        let isHome = e.team.id == d.match.home.id
        HStack(spacing: 6) {
            Group { if isHome { card(e) } else { Color.clear.frame(height: 1) } }.frame(maxWidth: .infinity)
            Text(minuteText(e)).font(.caption2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 44, height: 26).glassEffect(.regular, in: .capsule)
            Group { if isHome { Color.clear.frame(height: 1) } else { card(e) } }.frame(maxWidth: .infinity)
        }
        .padding(.vertical, 2)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    @ViewBuilder func card(_ e: MatchEvent) -> some View {
        let isSub = e.type.lowercased() == "subst"
        HStack(alignment: .top, spacing: 6) {
            if e.type.lowercased() == "goal" {
                goalIcon(e)
            } else if e.type.lowercased() == "var" {
                VARDecisionMark(decision: VARDecision(e.detail))
            } else if !isSub, let icon = symbol(e) {
                Image(systemName: icon).foregroundStyle(color(e)).font(.subheadline)
            }
            VStack(alignment: .leading, spacing: 2) {
                if isSub {
                    // API-Football subst: `player` comes on, `assist` goes off (same mapping the app used before).
                    subLine(e.player?.label() ?? e.team.label, inbound: true).playerLink(id:e.player?.id, origin:origin(e.player,e))
                    if let a = e.assist?.label() { subLine(a, inbound: false).playerLink(id:e.assist?.id, origin:origin(e.assist,e)) }
                } else {
                    Text(verbatim: e.player?.label() ?? e.team.label).font(.caption.weight(.semibold))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .playerLink(id:e.player?.id, origin:origin(e.player,e))
                    if e.type.lowercased() == "goal", !(e.detail ?? "").lowercased().contains("penalty"), !(e.detail ?? "").lowercased().contains("own"), let a = e.assist?.label(), !a.isEmpty { Text("صناعة: \(a)").font(.caption2).foregroundStyle(.secondary).lineLimit(2).playerLink(id:e.assist?.id,origin:origin(e.assist,e)) }
                    else if e.type.lowercased() == "var" { Text(verbatim:L.s(VARDecision(e.detail).wording)).font(.caption2).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.9) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7).padding(.vertical, 5)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }

    private func origin(_ person: NamedRef?, _ event: MatchEvent) -> PlayerOrigin {
        PlayerOrigin(team:event.team, league:d.match.league, fixture:d.match.id, name:person?.name ?? "", photo:person?.photo)
    }

    func subLine(_ name: String, inbound: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: inbound ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                .foregroundStyle(inbound ? Color("BrandGreen") : .red).font(.caption)
                .accessibilityLabel(Text(inbound ? "دخول" : "خروج"))
            Text(verbatim: name).font(inbound ? .caption.weight(.semibold) : .caption2)
                .foregroundStyle(inbound ? .primary : .secondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    func marker(_ m: TimelineOrder.Marker) -> some View {
        let (title, sym): (LocalizedStringKey, String) = switch m {
        case .kickoff: ("بداية المباراة", "flag")
        case .ht: ("نهاية الشوط الأول", "pause.circle")
        case .ft: ("نهاية المباراة", "flag.checkered")
        }
        return Label(title, systemImage: sym).font(.caption.bold())
            .padding(.horizontal, 12).padding(.vertical, 5)
            .glassEffect(.regular.tint(Color("BrandGreen").opacity(0.25)), in: .capsule)
            .frame(maxWidth: .infinity).padding(.vertical, 3)
    }
    private func goalIcon(_ e: MatchEvent) -> some View {
        let detail = (e.detail ?? "").lowercased()
        let penalty = detail.contains("penalty")
        let missed = penalty && ["miss", "saved", "off target", "woodwork"].contains(where: { detail.contains($0) })
        return Image(systemName: "soccerball").symbolRenderingMode(.monochrome)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(missed ? Color.red : .white)
            .background(.black.opacity(0.72), in: Circle())
            .frame(width: 25, height: 24, alignment: .bottomLeading)
            .overlay(alignment: .topTrailing) {
                if penalty {
                    Text(verbatim: "P").font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.white).frame(width: 11, height: 11)
                        .background(.black, in: Circle())
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityLabel(Text(missed ? "ركلة جزاء ضائعة" : penalty ? "ركلة جزاء مسجلة" : "هدف"))
    }

    func symbol(_ e: MatchEvent) -> String? {
        switch e.type.lowercased() {
        case "card": return "rectangle.portrait.fill"
        case "subst": return "arrow.up.arrow.down"
        case "var": return nil
        default: return "circle"
        }
    }
    func color(_ e: MatchEvent) -> Color {
        if e.type.lowercased() == "card" { return (e.detail ?? "").localizedCaseInsensitiveContains("red") ? .red : .yellow }
        return .secondary
    }
}

/// Lineup drawn on a native pitch using API-Football grid "row:col".
struct LineupSection: View {
    let lineups: [Lineup]
    let fixture: Fixture
    @State private var selectedTeam: Int?
    var body: some View {
        if let l = lineups.first(where: { $0.team.id == selectedTeam }) ?? lineups.first {
            VStack(spacing: 12) {
                if lineups.count > 1 {
                    Picker("الفريق", selection: Binding(get: { l.team.id }, set: { selectedTeam = $0 })) {
                        ForEach(lineups, id: \.team.id) { team in Text(team.team.label).tag(team.team.id) }
                    }.pickerStyle(.segmented)
                }
                HStack {
                    RemoteImage(url: l.team.logo, size: 24)
                    Text(l.team.label).font(.subheadline.bold()).lineLimit(1)
                    Text(l.status == "official" ? "تشكيلة رسمية" : l.status == "expected" ? "تشكيلة متوقعة" : "حالة التشكيلة غير مؤكدة")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                Pitch(players: l.startXI.map(\.player), formation: l.formation, team: l.team, fixture: fixture)
                coachCard(l.coach)
                if let subs = l.substitutes, !subs.isEmpty {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: "الاحتياط", symbol: "arrow.up.arrow.down")
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 8)], spacing: 12) {
                                ForEach(subs, id: \.player.lineupIdentity) { entry in
                                    let p = entry.player
                                    VStack(spacing: 4) {
                                        PlayerPortrait(id: p.id, photo: p.portraitURL, size: 44, circle: true)
                                            .background(.primary.opacity(0.06), in: Circle())
                                            .overlay(alignment: .bottomTrailing) {
                                                if let n = p.number {
                                                    Text(verbatim: String(n)).font(.caption2.bold().monospacedDigit())
                                                        .foregroundStyle(.black).padding(.horizontal, 4)
                                                        .background(Color("BrandGreen"), in: Capsule())
                                                }
                                            }
                                        Text(verbatim: p.label).font(.caption.weight(.semibold))
                                            .multilineTextAlignment(.center).lineLimit(2)
                                        if let position = p.pos {
                                            positionLabel(position).font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                                    .playerLink(id: p.id, origin: PlayerOrigin(team: l.team, league: fixture.league, fixture: fixture.id, name: p.name, number: p.number, position: p.pos, photo: p.portraitURL, matchStats: p.matchStats))
                                    .playerPhotoAccessibility()
                                    .accessibilityIdentifier("lineup-sub-\(p.id.map(String.init) ?? p.name)")
                                }
                            }
                        }
                    }
                }
            }
        } else { EmptyState(symbol: "sportscourt", title: "التشكيلة لم تُعلن بعد") }
    }

    private func coachCard(_ coach: NamedRef?) -> some View {
        let name = coach?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let iraola = coach?.id == 2108 && name.caseInsensitiveCompare("Andoni Iraola") == .orderedSame
        return GlassCard {
            HStack(spacing: 12) {
                Group {
                    if iraola {
                        Image("Coach2108").resizable().scaledToFill().frame(width: 48, height: 48).clipShape(Circle())
                            .accessibilityLabel(Text("صورة المدرب"))
                            .accessibilityIdentifier("portrait-pixels-coach-2108")
                    } else {
                        PlayerPortrait(id: coach?.id, photo: coach?.photo, size: 48, circle: true, role: .coach)
                    }
                }.background(.primary.opacity(0.07), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("المدرب").font(.caption).foregroundStyle(.secondary)
                    if name.isEmpty {
                        Text("لم يذكر مصدر المباراة اسم المدرب").font(.caption)
                    } else {
                        Text(verbatim: FootballNames.label(.coach, coach?.id, name))
                            .font(.subheadline.bold()).accessibilityIdentifier("lineup-coach-name")
                    }
                    if iraola, let source = URL(string: "https://commons.wikimedia.org/wiki/File:Andoni_Iraola_in_a_press_conference_for_AFC_Bournemouth,_2026_(cropped).webp") {
                        Link("AFC Bournemouth · CC BY 4.0", destination: source).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func positionLabel(_ position: String) -> Text {
        switch position {
        case "G", "GK": Text("حارس مرمى")
        case "D": Text("الدفاع")
        case "M": Text("الوسط")
        case "F": Text("الهجوم")
        default: Text(verbatim: PlayerStyle.positionLabel(position))
        }
    }
}

struct StatsSection: View {
    let stats: [TeamStats]
    var body: some View {
        if stats.count < 2 { EmptyState(symbol: "chart.bar.xaxis", title: "لا توجد إحصائيات بعد") }
        else {
            VStack(spacing: 12) {
                HStack { RemoteImage(url: stats[0].team.logo, size: 26); Spacer(); RemoteImage(url: stats[1].team.logo, size: 26) }
                ForEach(stats[0].statistics, id: \.type) { s in
                    let a = s.value?.number ?? 0
                    let b = stats[1].statistics.first { $0.type == s.type }?.value?.number ?? 0
                    VStack(spacing: 4) {
                        HStack { Text(s.value?.text ?? "0"); Spacer(); Text(StatName.ar(s.type)).foregroundStyle(.secondary); Spacer(); Text(stats[1].statistics.first { $0.type == s.type }?.value?.text ?? "0") }
                            .font(.caption.monospacedDigit())
                        GeometryReader { g in
                            let tot = max(a + b, 0.0001)
                            HStack(spacing: 2) {
                                Capsule().fill(Color.accentColor).frame(width: g.size.width * a / tot)
                                Capsule().fill(Color.secondary.opacity(0.5))
                            }
                        }.frame(height: 6)
                    }
                }
            }
            .padding().glassEffect(.regular, in: .rect(cornerRadius: 22))
            .environment(\.layoutDirection, .leftToRight)
        }
    }
}

enum StatName {
    static let map: [String: String] = ["Shots on Goal": "تسديدات على المرمى", "Shots off Goal": "تسديدات خارج المرمى", "Total Shots": "التسديدات", "Blocked Shots": "تسديدات مصدودة",
        "Shots insidebox": "تسديدات داخل الصندوق", "Shots outsidebox": "تسديدات خارج الصندوق", "Fouls": "الأخطاء", "Corner Kicks": "الركنيات", "Offsides": "التسلل",
        "Ball Possession": "الاستحواذ", "Yellow Cards": "بطاقات صفراء", "Red Cards": "بطاقات حمراء", "Goalkeeper Saves": "تصديات الحارس", "Total passes": "التمريرات",
        "Passes accurate": "تمريرات دقيقة", "Passes %": "دقة التمرير", "expected_goals": "الأهداف المتوقعة xG", "goals_prevented": "أهداف منعها الحارس"]
    static func ar(_ k: String) -> String { DisplayLanguage.shared.code == "en" ? k : (map[k] ?? k) }
}

struct H2HSection: View {
    let home: Int, away: Int
    @State private var list: [Fixture]?
    @State private var error: String?
    var body: some View {
        LoadState(value: list, error: error, retry: load) { l in
            if l.isEmpty { EmptyState(symbol: "shield.lefthalf.filled", title: "لا توجد مواجهات سابقة") }
            else {
                let hw = l.filter { ($0.home.id == home && $0.home.winner == true) || ($0.away.id == home && $0.away.winner == true) }.count
                let aw = l.filter { ($0.home.id == away && $0.home.winner == true) || ($0.away.id == away && $0.away.winner == true) }.count
                HStack { stat(hw, "فوز"); stat(l.count - hw - aw, "تعادل"); stat(aw, "فوز") }
                ForEach(l) { MatchRow(f: $0) }
            }
        }
        .task { await load() }
        .onFootballReconnect { if error != nil { Task { await load() } } }
    }
    private func load() async {
        let path = "/api/h2h/\(home)/\(away)"
        do { list = try await (API.shared.get(path, maxAge: 300) as FixtureList).fixtures; error = nil }
        catch {
            guard !Task.isCancelled else { return }
            if list == nil, let cached: FixtureList = await API.shared.saved(path, after: error) { list = cached.fixtures }
            self.error = error.localizedDescription
        }
    }
    func stat(_ n: Int, _ t: LocalizedStringKey) -> some View {
        VStack { Text("\(n)").font(.title.bold()); Text(t).font(.caption) }.frame(maxWidth: .infinity).padding(10).glassEffect(.regular, in: .rect(cornerRadius: 16))
    }
}

struct PredictionSection: View {
    let fixtureId: Int
    @State private var p: Prediction?
    @State private var error: String?
    var body: some View {
        LoadState(value: p, error: error, retry: load) { p in
            if let pc = p.percent, let t = p.teams {
                VStack(alignment: .leading, spacing: 14) {
                    Label("احتمالات تقديرية للفوز (API-SPORTS)", systemImage: "chart.pie").font(.headline)
                    Text("تقدير إحصائي وليس نتيجة مؤكدة").font(.caption).foregroundStyle(.secondary)
                    Chart {
                        BarMark(x: .value("p", pct(pc.home)), y: .value("t", t.home.label)).foregroundStyle(.blue)
                        BarMark(x: .value("p", pct(pc.draw)), y: .value("t", L.s("تعادل"))).foregroundStyle(.gray)
                        BarMark(x: .value("p", pct(pc.away)), y: .value("t", t.away.label)).foregroundStyle(.purple)
                    }
                    .chartXScale(domain: 0...100).frame(height: 140)
                    if let a = p.advice { Label("نصيحة تقديرية: \(a)", systemImage: "lightbulb").font(.callout) }
                    WhyList(p: p)
                }.padding().glassEffect(.regular, in: .rect(cornerRadius: 22))
            } else { EmptyState(symbol: "chart.pie", title: "لا يوجد توقع لهذه المباراة") }
        }
        .task { await load() }
        .onFootballReconnect { if error != nil { Task { await load() } } }
    }
    private func load() async {
        let path = "/api/predictions/\(fixtureId)"
        do { p = try await API.shared.get(path, maxAge: 3600); error = nil }
        catch {
            guard !Task.isCancelled else { return }
            if p == nil { p = await API.shared.saved(path, after: error) }
            self.error = error.localizedDescription
        }
    }
    func pct(_ s: String?) -> Double { Double((s ?? "0").replacingOccurrences(of: "%", with: "")) ?? 0 }
}

/// Explains the prediction using the comparison block (form, attack, defence, h2h...).
struct WhyList: View {
    let p: Prediction
    static let names: [String: String] = ["form": "الفورمة", "att": "الهجوم", "def": "الدفاع", "poisson_distribution": "توزيع بواسون", "h2h": "المواجهات", "goals": "الأهداف", "total": "المجموع"]
    var body: some View {
        if let c = p.comparison, let t = p.teams {
            VStack(alignment: .leading, spacing: 6) {
                Label("ليش؟", systemImage: "text.magnifyingglass").font(.subheadline.bold())
                ForEach(c.keys.sorted(), id: \.self) { k in
                    let h = Double((c[k]?.home ?? "0").replacingOccurrences(of: "%", with: "")) ?? 0
                    let a = Double((c[k]?.away ?? "0").replacingOccurrences(of: "%", with: "")) ?? 0
                    HStack {
                        Text(L.s(Self.names[k] ?? k)).frame(width: 90, alignment: .leading)
                        Text(h > a ? t.home.label : (a > h ? t.away.label : L.s("متساوي"))).bold()
                        Spacer()
                        Text("\(Int(h))% - \(Int(a))%").monospacedDigit().foregroundStyle(.secondary)
                    }.font(.caption)
                }
            }
        }
    }
}

struct MatchAISection: View {
    let fixtureId: Int
    let live: Bool
    @State private var r: InsightsResponse?
    @State private var error: String?
    var body: some View {
        LoadState(value: r, error: error, retry: load) { r in
            VStack(spacing: 10) {
                HStack {
                    Image(systemName: "brain.head.profile").foregroundStyle(.cyan)
                    Text(statusText(r)).font(.subheadline)
                    Spacer()
                }.padding().glassEffect(.regular, in: .rect(cornerRadius: 18))
                if r.insights.isEmpty { EmptyState(symbol: "waveform.path.ecg", title: "المحلل يجمع البيانات", message: "يحتاج ٨ دقائق من الإحصائيات المباشرة قبل أي تحليل") }
                ForEach(r.insights) { InsightCard(insight: $0) }
            }
        }
        .onFootballReconnect { if error != nil { Task { await load() } } }
        .task {
            await load()
            while live && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                if error == nil { await load() }
            }
        }
    }
    private func load() async {
        let path = "/api/insights/\(fixtureId)"
        do { r = try await API.shared.get(path); error = nil }
        catch {
            guard !Task.isCancelled else { return }
            if r == nil { r = await API.shared.saved(path, after: error) }
            self.error = error.localizedDescription
        }
    }
    func statusText(_ r: InsightsResponse) -> String {
        switch r.status {
        case "stale": return L.s("البيانات متأخرة، المحلل متوقف مؤقتاً")
        case "not_tracked": return L.s("المحلل لا يتابع هذه المباراة")
        default: return L.s("المحلل يتابع المباراة مباشرة")
        }
    }
}
