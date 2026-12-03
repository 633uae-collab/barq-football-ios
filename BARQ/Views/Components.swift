// Score children follow the SAME semantic direction as the surrounding team row.
// Only each number is LTR; never force the home/away pair to LTR inside an RTL row.
import SwiftUI
import Network
import CryptoKit

/// Remote image with in-memory cache, shared disk URLCache and retry (AsyncImage gives up on the first
/// failure/cancellation, which left placeholder shields in fast-scrolling carousels).
final class ImageStore {
    static let shared = ImageStore()
    let mem: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 256
        return cache
    }()
    private let pendingLock = NSLock()
    private var pending: [URL: Task<UIImage?, Never>] = [:]
    let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 24 << 20, diskCapacity: 200 << 20)
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.timeoutIntervalForRequest = 10
        c.timeoutIntervalForResource = 15
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()
    /// Bounded parallel warm-up; never gates navigation or waits on the UI thread.
    func preload(_ addresses: [String]) async {
        var seen = Set<String>()
        let urls = addresses.filter { seen.insert($0).inserted }.compactMap(URL.init(string:))
        await withTaskGroup(of: Void.self) { group in
            var next = 0
            for _ in 0..<min(6, urls.count) {
                let url = urls[next]; next += 1
                group.addTask { _ = await self.image(url) }
            }
            while await group.next() != nil {
                guard !Task.isCancelled else { group.cancelAll(); return }
                if next < urls.count {
                    let url = urls[next]; next += 1
                    group.addTask { _ = await self.image(url) }
                }
            }
        }
    }
    private func isProviderPlaceholder(_ data: Data, url: URL) -> Bool {
        guard data.count == 8624, url.host == "media.api-sports.io" else { return false }
        // The upstream CDN returns this stock silhouette as a successful image response.
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() ==
            "575e4487e3942dd820fe682e8b81f9c59b0b0d60265433ce5bd1884db4004035"
    }
    func image(_ url: URL) async -> UIImage? {
        let key = url.absoluteString as NSString
        if let i = mem.object(forKey: key) { return i }
        // Coalesce prefetch and visible-tile requests. Decode off the main actor
        // before publishing, so first drawing a downloaded logo does not decode it.
        let task = pendingLock.withLock { () -> Task<UIImage?, Never> in
            if let task = pending[url] { return task }
            let task = Task.detached(priority: .userInitiated) { [self] () -> UIImage? in
                defer { pendingLock.withLock { _ = pending.removeValue(forKey: url) } }
                if let local = PickerCrestStore.shared.image(for: url) {
                    mem.setObject(local, forKey: key)
                    return local
                }
                if let bytes = await LaunchHomeCache.shared.imageBytes(key as String), !isProviderPlaceholder(bytes, url:url), let image = UIImage(data: bytes) {
                    let decoded = image.preparingForDisplay() ?? image
                    mem.setObject(decoded, forKey: key)
                    return decoded
                }
                var request = URLRequest(url: url)
                if ["thumb.wikimedia.org","upload.wikimedia.org"].contains(url.host ?? "") {
                    request.setValue("FOTIQ/1.0 (+https://github.com/633uae-collab/barq-football-ios)", forHTTPHeaderField: "User-Agent")
                    request.setValue("image/*", forHTTPHeaderField: "Accept")
                }
                for attempt in 0..<2 {
                    if let (data, response) = try? await session.data(for: request),
                       (response as? HTTPURLResponse)?.statusCode == 200,
                       !isProviderPlaceholder(data, url:url), let image = UIImage(data: data) {
                        let decoded = image.preparingForDisplay() ?? image
                        let control = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Cache-Control") ?? ""
                        if !control.lowercased().contains("no-store") {
                            // Finish the bounded local write before publication,
                            // so an immediate full reopen can prepare this image.
                            await LaunchHomeCache.shared.saveImage(data, address: url.absoluteString)
                        }
                        mem.setObject(decoded, forKey: key)
                        return decoded
                    }
                    session.configuration.urlCache?.removeCachedResponse(for: request)
                    if Task.isCancelled { return nil }
                    try? await Task.sleep(for: .milliseconds(400 * (attempt + 1)))
                }
                return nil
            }
            pending[url] = task
            return task
        }
        return await task.value
    }
}

struct PlayerPortrait: View {
    let id: Int?
    let photo: String?
    var sourceID: Int? = nil
    var other: String? = nil
    var size: CGFloat
    var circle = false

    private struct Credit: Decodable {
        let url: String
        let page: URL
        let author: String
        let license: String
    }
    private struct Response: Decodable { let id: Int; let portrait: Credit? }
    @State private var credited: (id: Int, image: Credit)?
    private var lookupID: Int? { sourceID ?? id }
    private var asset: Credit? { credited?.id == lookupID ? credited?.image : nil }

    var body: some View {
        let urls = [asset?.url,validPortrait(photo),validPortrait(other),playerPortraitAddress(id),playerPortraitAddress(sourceID)].compactMap { $0 }
        VStack(spacing: 2) {
            RemoteImage(url: urls.first, otherURLs: Array(urls.dropFirst()), fallback: "person.crop.circle", size: size, circle: circle, onUnavailable: loadCredit)
                .contextMenu {
                    if let asset { Link("© " + asset.author + " · " + asset.license, destination: asset.page) }
                }
            if let asset, size >= 96 {
                Link("© " + asset.author + " · " + asset.license, destination: asset.page)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    .accessibilityIdentifier("player-portrait-credit-\(lookupID ?? 0)")
            }
        }
    }
    private func loadCredit() async {
        guard let lookupID, asset == nil, !Task.isCancelled else { return }
        let path = "/api/player/\(lookupID)/portrait"
        guard let response: Response = try? await API.shared.get(path, maxAge: 86400, attempts: 1),
              response.id == lookupID, let credit = response.portrait, !Task.isCancelled,
              credit.page.scheme == "https", credit.page.host == "commons.wikimedia.org",
              let url = URL(string: credit.url), url.scheme == "https",
              ["thumb.wikimedia.org","upload.wikimedia.org"].contains(url.host ?? ""),
              await ImageStore.shared.image(url) != nil, !Task.isCancelled else { return }
        credited = (lookupID, credit)
    }
}

struct RemoteImage: View {
    let url: String?
    var otherURLs: [String] = []
    var alternateURL: String? = nil
    var fallback: String = "shield"
    var size: CGFloat = 32
    var circle = false
    var waitForLaunch = true
    var onUnavailable: (() async -> Void)? = nil
    @Environment(\.launchPreparedImages) private var prepared
    @State private var loaded: (address: String, image: UIImage)?
    @State private var imageAttempt = 0
    var body: some View {
        Group {
            if let image = prepared[url ?? ""] ?? (loaded?.address == url ? loaded?.image : nil) { Image(uiImage: image).resizable().scaledToFit().transition(.opacity) }
            else { Image(systemName: fallback).resizable().scaledToFit().foregroundStyle(.secondary).padding(size * 0.18) }
        }
        .frame(width: size, height: size)
        .clipShape(circle ? AnyShape(Circle()) : AnyShape(Rectangle()))
        .onFootballReconnect {
            if let url, prepared[url] == nil, loaded?.address != url { imageAttempt += 1 }
        }
        .task(id: "\(url ?? "")|\(alternateURL ?? "")|\(otherURLs.joined(separator: "|"))|\(imageAttempt)") {
            guard !Task.isCancelled else { return }
            guard let s = url, let u = URL(string: s) else { loaded = nil; await onUnavailable?(); return }
            // Prepared launch pixels participate in the first body evaluation;
            // do not enqueue one @State transaction per cached logo afterwards.
            if prepared[s] != nil { return }
            if let c = ImageStore.shared.mem.object(forKey: s as NSString) {
                // A prefetch can populate memory after the immutable preparation
                // map was built. That late cache hit is still a state mutation.
                if waitForLaunch { await LaunchGate.wait() }
                guard !Task.isCancelled else { return }
                loaded = (s, c)
                return
            }
            // Immutable local/bundled pixels are already present. A cache miss
            // must not compete with motion for network callbacks or decoding.
            if waitForLaunch { await LaunchGate.wait() }
            guard !Task.isCancelled else { return }
            var r = await ImageStore.shared.image(u)
            var tried: Set<String> = [s]
            for address in [alternateURL].compactMap({ $0 }) + otherURLs {
                guard r == nil, !Task.isCancelled else { break }
                if tried.insert(address).inserted, let alternate = URL(string: address) { r = await ImageStore.shared.image(alternate) }
            }
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { loaded = r.map { (s, $0) } }
            if r == nil { await onUnavailable?() }
        }
    }
}

/// Real iOS 26 Liquid Glass card.
struct GlassCard<Content: View>: View {
    var radius: CGFloat = 22
    var interactive = false
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(interactive ? .regular.interactive() : .regular, in: .rect(cornerRadius: radius))
    }
}

struct SectionHeader: View {
    let title: LocalizedStringKey
    let symbol: String
    var body: some View {
        Label(title, systemImage: symbol).font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
    }
}

struct LivePill: View {
    var minute: Int?
    var extra: Int? = nil
    var status: String? = nil
    var label: String {
        if status == "HT" { return L.s("استراحة") }
        guard let m = minute else { return "LIVE" }
        return extra.map { "\(m)+\($0)'" } ?? "\(m)'"
    }
    @State private var pulse = false
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(.red).frame(width: 7, height: 7).opacity(pulse ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.8).repeatForever(), value: pulse)
            Text(label).font(.caption.bold()).monospacedDigit()
        }
        .foregroundStyle(.red)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .glassEffect(.regular.tint(.red.opacity(0.25)), in: .capsule)
        // An endless repeatForever animation keeps the app from ever reporting "idle" to XCUITest
        // (seen in run 41651134723: "App event loop idle notification not received" after opening Matches with live games),
        // so UI-test launches (FOTIQ_UI_TEST=1) show the same dot without the pulse. Users always get the pulse.
        .task {
            guard ProcessInfo.processInfo.environment["FOTIQ_UI_TEST"] != "1" else { return }
            await LaunchGate.wait()
            guard !Task.isCancelled else { return }
            pulse = true
        }
    }
}

struct KickoffLabel: View {
    let date: Date
    var body: some View {
        Text(verbatim: "\(HomeFeed.uaeDate(date)) · \(HomeFeed.uaeTime(date))")
            .font(.caption2.monospacedDigit())
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
    }
}

struct FavoriteCompetitionsLink: View {
    var body: some View {
        NavigationLink(value: Route.leagues) {
            Label("دورياتي وبطولاتي فقط", systemImage: "star.fill")
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.glass)
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StatusBadge: View {
    let f: Fixture
    var body: some View {
        if f.isLive { LivePill(minute: f.status.elapsed, extra: f.status.extra, status: f.status.short) }
        else if f.isDone { Label("انتهت", systemImage: "flag.checkered").font(.caption).foregroundStyle(.secondary) }
        else { Label(Fmt.time(f.kickoff), systemImage: "clock").font(.caption).foregroundStyle(.secondary) }
    }
}

struct EmptyState: View {
    let symbol: String
    let title: LocalizedStringKey
    var message: LocalizedStringKey? = nil
    var body: some View {
        ContentUnavailableView { Label(title, systemImage: symbol) } description: { if let m = message { Text(m) } }
    }
}

struct LoadState<T, C: View>: View {
    let value: T?
    let error: String?
    var retry: (() async -> Void)? = nil
    @ViewBuilder var content: (T) -> C
    var body: some View {
        if let v = value {
            VStack(spacing: 12) {
                if let error {
                    Text("تعذر تحديث البيانات. المعروض آخر نسخة محمّلة").font(.footnote).foregroundStyle(.secondary)
                    Text(error).font(.caption)
                    if let retry { Button("إعادة المحاولة") { Task { await retry() } }.buttonStyle(.glass) }
                }
                content(v)
            }
        }
        else if let e = error {
            ContentUnavailableView {
                Label("تعذر التحميل", systemImage: "wifi.exclamationmark")
            } description: { Text(e) } actions: {
                if let r = retry { Button("إعادة المحاولة") { Task { await r() } }.buttonStyle(.glass) }
            }
        } else { ProgressView().frame(maxWidth: .infinity, minHeight: 160) }
    }
}

/// Match row card with long-press quick preview + actions (contextMenu with preview).
struct MatchRow: View {
    let f: Fixture
    var showKickoff = false
    @Environment(AppStore.self) private var store
    @State private var toast: String?
    var body: some View {
        NavigationLink(value: Route.match(f.id)) {
            HStack(spacing: 10) {
                teamCol(f.home)
                VStack(spacing: 4) {
                    if f.isUpcoming { Text(Fmt.time(f.kickoff)).font(.headline).monospacedDigit() }
                    else { FixtureScore(f: f).font(.title3.bold()).monospacedDigit() }
                    StatusBadge(f: f)
                    if showKickoff { KickoffLabel(date: f.kickoff) }
                }.frame(width: 92)
                teamCol(f.away)
            }
            .padding(.vertical, 12).padding(.horizontal, 10)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
        }
        .accessibilityIdentifier("match-row-\(f.id)")
        .buttonStyle(.plain)
        .contextMenu {
            Button { store.toggleSaved(f.id) } label: { Label(store.savedMatches.contains(f.id) ? "إزالة من المحفوظة" : "حفظ المباراة", systemImage: "bookmark") }
            Button { store.toggleFav(f.home) } label: { Label("مفضلة: \(f.home.label)", systemImage: store.isFav(team: f.home.id) ? "star.fill" : "star") }
            Button { store.toggleFav(f.away) } label: { Label("مفضلة: \(f.away.label)", systemImage: store.isFav(team: f.away.id) ? "star.fill" : "star") }
            if f.isUpcoming { Button { Task { do { try await CalendarService.add(f); toast = "تمت الإضافة للتقويم" } catch { toast = error.localizedDescription } } } label: { Label("أضف لتقويم الآيفون", systemImage: "calendar.badge.plus") } }
            if f.isLive || f.isUpcoming { Button { Task { do { _ = try await LiveActivities.startReal(fixtureId: f.id); toast = "بدأت المتابعة المباشرة" } catch { toast = error.localizedDescription } } } label: { Label("تابع على شاشة القفل", systemImage: "platter.filled.bottom.iphone") } }
        } preview: {
            MatchPreview(f: f).environment(store)
        }
        .alert(toast ?? "", isPresented: Binding(get: { toast != nil }, set: { if !$0 { toast = nil } })) { Button("تم") {} }
    }
    func teamCol(_ t: TeamRef) -> some View {
        VStack(spacing: 6) {
            RemoteImage(url: t.logo, size: 38)
            Text(t.label).accessibilityIdentifier("score-team-\(f.id)-\(t.id)").font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity)
    }
}

struct MatchPreview: View {
    let f: Fixture
    var body: some View {
        VStack(spacing: 12) {
            HStack { RemoteImage(url: f.league.logo, fallback: "trophy", size: 20); Text(f.league.label).font(.caption); Spacer(); StatusBadge(f: f) }
            HStack {
                VStack { RemoteImage(url: f.home.logo, size: 56); Text(f.home.label).font(.subheadline.bold()) }.frame(maxWidth: .infinity)
                FixtureScore(f: f).font(.largeTitle.bold()).monospacedDigit()
                VStack { RemoteImage(url: f.away.logo, size: 56); Text(f.away.label).font(.subheadline.bold()) }.frame(maxWidth: .infinity)
            }
            if let v = f.venue { Label(v, systemImage: "sportscourt").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(20).frame(width: 340)
    }
}

enum Route: Hashable { case match(Int), league(Int), team(Int), player(Int), matchPlayer(Int, PlayerOrigin), notifications, settings, calendar, leagues, news }

extension View {
    func barqDestinations() -> some View {
        navigationDestination(for: Route.self) { r in
            switch r {
            case .match(let id): MatchCenterView(fixtureId: id)
            case .league(let id): LeagueCenterView(leagueId: id)
            case .team(let id): ClubView(teamId: id)
            case .player(let id): PlayerView(playerId: id)
            case .matchPlayer(let id, let origin): PlayerView(playerId: id, origin: origin)
            case .notifications: NotificationsView()
            case .settings: SettingsView()
            case .calendar: CalendarView()
            case .leagues: LeaguesView()
            case .news: NewsView()
            }
        }
    }
    func screenBackground() -> some View {
        background(
            LinearGradient(colors: [Color.blue.opacity(0.22), Color.clear, Color.purple.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        )
    }
}



struct FixtureScore: View {
    let f: Fixture
    var body: some View {
        Group {
            if f.isUpcoming {
                Text(Fmt.time(f.kickoff)).environment(\.layoutDirection, .leftToRight)
            } else {
                HStack(spacing: 5) {
                    Text(f.goals.home.map(String.init) ?? "–")
                        .environment(\.layoutDirection, .leftToRight)
                        .accessibilityIdentifier("score-home-\(f.id)")
                    Text("-").accessibilityHidden(true)
                    Text(f.goals.away.map(String.init) ?? "–")
                        .environment(\.layoutDirection, .leftToRight)
                        .accessibilityIdentifier("score-away-\(f.id)")
                }
            }
        }.monospacedDigit()
    }
}



extension View {
    @ViewBuilder func playerLink(id: Int?, origin: PlayerOrigin) -> some View {
        if let id, id > 0 {
            NavigationLink(value: Route.matchPlayer(id, origin)) { self.contentShape(Rectangle()) }
                .buttonStyle(.plain)
        } else { self }
    }
}

private final class FootballConnection {
    static let shared = FootballConnection()
    static let restored = Notification.Name("FOTIQConnectionRestored")
    private let monitor = NWPathMonitor()

    private init() {
        var wasOffline = false
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            if wasOffline && online {
                DispatchQueue.main.async { NotificationCenter.default.post(name: Self.restored, object: nil) }
            }
            wasOffline = !online
        }
        monitor.start(queue: DispatchQueue(label: "FOTIQ.connectivity"))
    }
}
extension View {
    func onFootballReconnect(_ refresh: @escaping () -> Void) -> some View {
        self.onAppear { _ = FootballConnection.shared }
            .onReceive(NotificationCenter.default.publisher(for: FootballConnection.restored)) { _ in refresh() }
    }
}
