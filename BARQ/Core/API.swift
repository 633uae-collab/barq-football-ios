import Foundation
import os

/// Talks to the FOTIQ Node backend. The API-SPORTS key never lives in the app.
/// Base URL resolves like the web app: published config.json -> {"api": "..."}; overridable in Settings.
actor API {
    static let shared = API()
    private var base: String?
    private var fixed: String?
    private let session: URLSession
    private let analystSession: URLSession
    private let retryDelay: Double
    private let now: () -> Date
    private var budgetResetsAt = Date.distantPast
    private var generation = UUID()
    private var pending: [String: Task<Data, Error>] = [:]
    /// `protocolClasses` lets unit tests inject a URLProtocol stub (offline / server error / missing data).
    init(protocolClasses: [AnyClass]? = nil, fixedBase: String? = nil, retryDelay: Double = 1, now: @escaping () -> Date = Date.init) {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 25
        if let p = protocolClasses { c.protocolClasses = p; c.urlCache = nil }
        session = URLSession(configuration: c)
        let ai = URLSessionConfiguration.ephemeral
        ai.timeoutIntervalForRequest = 150
        ai.timeoutIntervalForResource = 180
        ai.urlCache = nil
        if let p = protocolClasses { ai.protocolClasses = p }
        analystSession = URLSession(configuration: ai)
        base = fixedBase; fixed = fixedBase
        self.now = now
        self.retryDelay = retryDelay
    }
    // Only public football GETs are eligible. Never persist chats, votes or preferences.
    private let snapshotDisk = LaunchImageDiskCache(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("sports-responses-v1"), maximumBytes: 16 << 20, maximumEntryBytes: 1 << 20,
        maximumEntries: 160, maximumAge: 7 * 86400)
    private var snapshotScope: String {
        fixed ?? UserDefaults.standard.string(forKey: "apiOverride") ?? (Bundle.main.object(forInfoDictionaryKey: "FOTIQAPIBase") as? String) ?? Self.configURL
    }
    private func canSave(_ path: String) -> Bool {
        let parts = path.split(separator: "?").first?.split(separator: "/") ?? []
        return parts.count >= 2 && parts.first == "api" && ["feed","insights","h2h","predictions","fixtures","match","player","team","league","catalog","standings","topscorers","topassists","match-leaders","search"].contains(String(parts[1])) && !parts.contains("votes")
    }
    func saved<T: Decodable>(_ path: String, after error: Error, as: T.Type = T.self) -> T? {
        guard let cause = error as? APIError, canSave(path) else { return nil }
        switch cause {
        case .offline: break
        case .temporary, .dailyBudget, .server("PLAN_LIMIT"):
            guard path.hasPrefix("/api/player/") else { return nil }
        default: return nil
        }
        guard let data = mem[path]?.1 ?? snapshotDisk.load(snapshotScope + "|" + path) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private var mem: [String: (Date, Data)] = [:]

    static var configURL: String {
        UserDefaults.standard.string(forKey: "configURL")
            ?? (Bundle.main.object(forInfoDictionaryKey: "BARQConfigURL") as? String)
            ?? "https://koora-ae.surge.sh/config.json"
    }

    func resetBase() {
        generation = UUID()
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
        mem.removeAll()
        budgetResetsAt = .distantPast
        base = fixed
    }

    private func checkBudget(_ path: String) throws {
        let resource = path.split(separator: "?").first?.split(separator: "/").dropFirst().first
        if let resource, ["fixtures", "feed", "match", "stars", "catalog", "league", "team",
                          "lineups", "standings", "predictions", "h2h", "topscorers", "topassists"].contains(String(resource)),
           now() < budgetResetsAt { throw APIError.dailyBudget }
    }

    private func checkedBase(_ value: String) throws -> String {
        guard let url = URL(string: value), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { throw APIError.bad }
        return value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    func resolveBase() async throws -> String {
        if let b = base { return b }
        if let o = UserDefaults.standard.string(forKey: "apiOverride"), !o.isEmpty { return try checkedBase(o) }
        // Public deployment URL from build settings; API credentials remain server-side.
        if let o = Bundle.main.object(forInfoDictionaryKey: "FOTIQAPIBase") as? String, o.hasPrefix("http") { return try checkedBase(o) }
        guard let url = URL(string: Self.configURL + "?t=\(Int(Date().timeIntervalSince1970))") else { throw APIError.offline }
        let (d, response) = try await session.data(from: url)
        try Self.validate(d, response)
        struct C: Decodable { var api: String }
        let c = try JSONDecoder().decode(C.self, from: d)
        let b = try checkedBase(c.api)
        base = b
        return b
    }

    /// Retries transient failures. The free Pinggy tunnel rotates its URL (the new one is published to config.json),
    /// so a dead/old tunnel (network error, 5xx, or a non-JSON interstitial page) drops the cached base and re-resolves.
    func get<T: Decodable>(_ path: String, maxAge: TimeInterval = 0, attempts: Int = 3, as: T.Type = T.self) async throws -> T {
        if maxAge > 0, let hit = mem[path], now().timeIntervalSince(hit.0) < maxAge {
            return try JSONDecoder().decode(T.self, from: hit.1)
        }
        try Task.checkCancellation()
        try checkBudget(path)
        let scope = generation
        // Coalesce cacheable reads across tabs. Uncached reads retain caller-owned cancellation.
        if maxAge == 0 {
            let bytes = try await read(path, attempts: attempts, scope: scope, as: T.self)
            return try JSONDecoder().decode(T.self, from: bytes)
        }
        let task: Task<Data, Error>
        if let existing = pending[path] { task = existing }
        else {
            task = Task {
                defer { if generation == scope { pending.removeValue(forKey: path) } }
                return try await read(path, attempts: attempts, scope: scope, as: T.self)
            }
            pending[path] = task
        }
        let bytes = try await task.value
        try Task.checkCancellation()
        return try JSONDecoder().decode(T.self, from: bytes)
    }

    private func read<T: Decodable>(_ path: String, attempts: Int, scope: UUID, as: T.Type) async throws -> Data {
        var last: Error = APIError.offline
        for attempt in 0..<max(1, attempts) {
            if attempt > 0 { try await Task.sleep(for: .seconds(Double(attempt) * retryDelay)) }
            try Task.checkCancellation()
            try checkBudget(path)
            do {
                var data = try await fetchOnce(path)
                try Task.checkCancellation()
                guard generation == scope else { throw CancellationError() }
                let decoded = try JSONDecoder().decode(T.self, from: data)
                if var profile = decoded as? PlayerResponse {
                    let parts = path.prefix { $0 != "?" }.split(separator: "/")
                    guard let id = parts.last.flatMap({ Int($0) }), profile.player?.id == id else {
                        throw APIError.server("PLAYER_NOT_FOUND")
                    }
                    if let bytes = mem[path]?.1 ?? snapshotDisk.load(snapshotScope + "|" + path),
                       let previous = try? JSONDecoder().decode(PlayerResponse.self, from: bytes),
                       profile.restoreMissingStats(from: previous) {
                        // Keep the original snapshot timestamp. A partial result must not
                        // extend the lifetime of old metrics or suppress the next fetch.
                        return try JSONEncoder().encode(profile)
                    }
                }
                if let detail = decoded as? MatchDetail, path.hasPrefix("/api/match/"),
                   let id = Int(path.dropFirst("/api/match/".count).prefix(while: { $0.isNumber })),
                   detail.match.id != id { throw APIError.badResponse }
                if mem.count >= 128, let oldest = mem.min(by: { $0.value.0 < $1.value.0 })?.key {
                    mem.removeValue(forKey: oldest)
                }
                if canSave(path), mem[path]?.1 != data { try? snapshotDisk.save(data, for: snapshotScope + "|" + path) }
                mem[path] = (now(), data)
                return data
            }
            catch let e as APIError {
                guard generation == scope else { throw CancellationError() }
                last = e
                switch e {
                case .dailyBudget:
                    let nextUTC = (floor(now().timeIntervalSince1970 / 86400) + 1) * 86400
                    budgetResetsAt = Date(timeIntervalSince1970: nextUTC)
                    throw e
                case .offline: base = fixed; throw e
                case .temporary: base = fixed
                default: throw e
                }
            } catch is DecodingError { throw APIError.temporary(L.s("تعذر قراءة ردّ الخادم")) }
        }
        throw last
    }

    private func fetchOnce(_ path: String) async throws -> Data {
        let b: String
        do { b = try await resolveBase() } catch {
            try Task.checkCancellation()
            if let e = error as? APIError { throw e }
            throw Self.transport(error)
        }
        guard let url = URL(string: b + path) else { throw APIError.bad }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("1", forHTTPHeaderField: "X-Pinggy-No-Screen")
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) } catch {
            try Task.checkCancellation()
            base = fixed; throw Self.transport(error)
        }
        try Self.validate(data, resp)
        #if DEBUG && targetEnvironment(simulator)
        if path.hasPrefix("/api/replay/"),
           ProcessInfo.processInfo.environment["FOTIQ_CAPTURE_REPLAY"] == "1" {
            // Keep the exact bytes delivered to this simulator before timeline merging.
            let parts = path.split(separator: "/")
            if parts.count == 4, let fixture = Int(parts[2]), let step = Int(parts[3]) {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fotiq-replay")
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try data.write(to: directory.appendingPathComponent("\(fixture)-\(step).json"), options: .atomic)
                } catch {
                    Logger(subsystem: "ae.barq.transport", category: "replay").error("Could not save replay snapshot for step \(step, privacy: .public)")
                }
            }
        }
        #endif
        return data
    }

    static func transport(_ error: Error) -> APIError {
        if let urlError = error as? URLError, [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(urlError.code) { return .offline }
        return .temporary(L.s("تعذر الاتصال بخادم FOTIQ"))
    }

    func analystWelcome(language: String) async throws -> AnalystWelcome {
        let b = try await resolveBase()
        guard let url = URL(string: b + "/api/analyst/welcome?lang=" + (language == "en" ? "en" : "ar")) else { throw APIError.bad }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let data: Data, response: URLResponse
        do { (data, response) = try await analystSession.data(for: request) }
        catch { try Task.checkCancellation(); throw Self.transport(error) }
        try Self.validate(data, response)
        return try JSONDecoder().decode(AnalystWelcome.self, from: data)
    }

    /// One POST per deliberate send. Never retry or cache a generated answer.
    func askAnalyst(_ question: String, context: AnalystContext = AnalystContext(), history: [AnalystHistoryMessage] = []) async throws -> AnalystReply {
        let b = try await resolveBase()
        guard let url = URL(string: b + "/api/analyst/chat") else { throw APIError.bad }
        struct Request: Encodable { let question: String; let context: AnalystContext; let history: [AnalystHistoryMessage]; let language: String }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(Request(question: question, context: context, history: history, language: L.lang))
        let data: Data, response: URLResponse
        do { (data, response) = try await analystSession.data(for: request) }
        catch {
            // Diagnostic codes only: never log URL, question, headers, userInfo,
            // certificate contents, answer or credentials. TLS validation stays on.
            let error = error as NSError
            let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
            Logger(subsystem: "ae.barq.transport", category: "analyst").error("POST transport failure code=\(error.code, privacy: .public) underlyingCode=\(underlying?.code ?? 0, privacy: .public)")
            throw error
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.offline }
        guard (200..<300).contains(http.statusCode) else {
            let code = (try? JSONDecoder().decode(ServerError.self, from: data))?.error
            // Only known service codes may be included in CI diagnostics.
            let reportedCode = code ?? "OTHER"
            let diagnosticCode: String
            switch reportedCode {
            case "AI_FACT_CHECK_FAILED", "AI_INCOMPLETE_RESPONSE", "AI_FREE_QUOTA_REACHED",
                 "AI_UPSTREAM_UNAVAILABLE", "AI_EVIDENCE_TOO_LARGE", "AI_AUTH_FAILED",
                 "AI_BUSY", "PLAN_LIMIT", "LOCAL_REQUEST_BUDGET", "AI_CHAT_DISABLED",
                 "UPSTREAM_BUSY", "UPSTREAM_TIMEOUT", "UPSTREAM_UNAVAILABLE", "UPSTREAM_INVALID_JSON",
                 "UPSTREAM_INVALID_RESPONSE", "UPSTREAM_REJECTED_REQUEST", "UPSTREAM_RESPONSE_TOO_LARGE",
                 "API_AUTH_FAILED", "API_KEY_NOT_CONFIGURED", "INTERNAL_ERROR":
                diagnosticCode = reportedCode
            default:
                diagnosticCode = "OTHER"
            }
            Logger(subsystem: "ae.barq.transport", category: "analyst").error("POST HTTP status=\(http.statusCode, privacy: .public) code=\(diagnosticCode, privacy: .public)")
            throw AnalystChatError(code: code ?? "AI_UPSTREAM_UNAVAILABLE", retryAfter: Int(http.value(forHTTPHeaderField: "Retry-After") ?? ""))
        }
        let reply = try JSONDecoder().decode(AnalystReply.self, from: data)
        guard !reply.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              reply.model == "openai/gpt-oss-120b" else { throw APIError.badResponse }
        return reply
    }

    func send(_ method: String, _ path: String, body: Encodable) async throws {
        let b: String
        do { b = try await resolveBase() }
        catch {
            try Task.checkCancellation()
            if let error = error as? APIError { throw error }
            throw APIError.offline
        }
        guard let url = URL(string: b + path) else { throw APIError.bad }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "X-Pinggy-No-Screen")
        req.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: req) }
        catch { try Task.checkCancellation(); base = fixed; throw APIError.offline }
        do { try Self.validate(data, response, acknowledgement: true) }
        catch { base = fixed; throw error }
    }

    /// A tunnel can return HTTP 200 with HTML. Never acknowledge that as a saved preference/token.
    /// 204 is the only accepted empty write response; JSON writes must explicitly return {"ok":true}.
    static func validate(_ data: Data, _ response: URLResponse, acknowledgement: Bool = false) throws {
        guard let http = response as? HTTPURLResponse else { throw APIError.offline }
        let status = http.statusCode
        let html = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().contains("html")
            || String(data: data.prefix(256), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") == true
        let message = html ? nil : (try? JSONDecoder().decode(ServerError.self, from: data))?.error
        // Preserve actionable provider/account errors (covered by the existing PLAN_LIMIT regression).
        if status == 429 && message == "LOCAL_REQUEST_BUDGET" { throw APIError.dailyBudget }
        if message == "PLAN_LIMIT" { throw APIError.server("PLAN_LIMIT") }
        if status == 429 || status >= 500 || html { throw APIError.temporary(message ?? L.s("الخادم غير متاح مؤقتاً، جرّب بعد شوي")) }
        guard (200..<300).contains(status) else { throw APIError.server(message ?? "HTTP \(status)") }
        if let message, !message.isEmpty { throw APIError.server(message) }
        if acknowledgement {
            if status == 204 { return }
            struct Ack: Decodable { var ok: Bool }
            guard let ack = try? JSONDecoder().decode(Ack.self, from: data), ack.ok else { throw APIError.badResponse }
        }
    }
}

struct AnyEncodable: Encodable {
    let v: Encodable
    init(_ v: Encodable) { self.v = v }
    func encode(to e: Encoder) throws { try v.encode(to: e) }
}

enum APIError: LocalizedError {
    case offline, bad, badResponse, dailyBudget, server(String), temporary(String)
    var errorDescription: String? {
        switch self {
        case .offline: return L.s("لا يوجد اتصال بالإنترنت")
        case .dailyBudget: return L.s("اكتمل حد تحديث المباريات اليوم. يتجدد عند الساعة ٤ صباحاً بتوقيت الإمارات.")
        case .bad: return L.s("طلب غير صالح")
        case .badResponse: return L.s("لم يؤكد الخادم حفظ التغييرات، سنحاول مرة أخرى")
        case .server(let m), .temporary(let m):
            switch m {
            case "TEAM_NOT_FOUND", "PLAYER_NOT_FOUND", "PLAYER_SEASON_UNAVAILABLE", "PLAYER_IDENTITY_UNCONFIRMED", "PRIMARY_DATA_UNAVAILABLE", "PREDICTION_NOT_AVAILABLE", "MATCH_NOT_FOUND", "CURRENT_SEASON_UNAVAILABLE": return L.s("لم ينشر المصدر هذه البيانات")
            case "API_AUTH_FAILED", "UPSTREAM_REJECTED_REQUEST", "API_KEY_NOT_CONFIGURED": return L.s("تعذر جلب البيانات من المزوّد")
            case "UPSTREAM_TIMEOUT", "UPSTREAM_UNAVAILABLE", "SCHEDULE_UNAVAILABLE": return L.s("تعذر الاتصال بخادم FOTIQ")
            default: return m
            }
        }
    }
}

enum Fmt {
    static var tz: TimeZone { TimeZone(identifier: UserDefaults.standard.string(forKey: "tz") ?? "Asia/Dubai") ?? .current }
    static var locale: Locale { Locale(identifier: DisplayLanguage.shared.code == "en" ? "en_US" : "ar_AE") }
    static func day(_ offset: Int, from: Date = Date()) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.timeZone = tz
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: from.addingTimeInterval(Double(offset) * 86400))
    }
    static func dayString(_ d: Date) -> String { day(0, from: d) }
    static func time(_ d: Date) -> String {
        let f = DateFormatter(); f.timeZone = tz; f.locale = locale; f.dateFormat = "h:mm a"; return f.string(from: d)
    }
    static func dateLabel(_ d: Date) -> String {
        let f = DateFormatter(); f.timeZone = tz; f.locale = locale; f.dateFormat = "EEE d MMM"; return f.string(from: d)
    }
    static func ago(_ d: Date) -> String {
        let m = Int(Date().timeIntervalSince(d) / 60)
        if m < 1 { return L.s("الآن") }
        if m < 60 { return L.f("قبل %lld د", m) }
        return L.f("قبل %lld س", m / 60)
    }
}

/// In-app language lookup. `String(localized:)` follows the DEVICE language; FOTIQ lets the user pick ar/en inside the app,
/// so non-SwiftUI strings must be resolved from the chosen .lproj explicitly.
enum L {
    static var lang: String { DisplayLanguage.shared.code }
    static func s(_ key: String) -> String {
        if let p = Bundle.main.path(forResource: lang, ofType: "lproj"), let b = Bundle(path: p) {
            return b.localizedString(forKey: key, value: key, table: nil)
        }
        return key
    }
    static func f(_ key: String, _ args: CVarArg...) -> String { String(format: s(key), locale: Locale(identifier: lang), arguments: args) }
    /// Arabic labels for analyst metric keys coming from the server (`nums`).
    static func metric(_ k: String) -> String {
        let ar: [String: String] = ["shotsOnGoal": "على المرمى", "opponentShotsOnGoal": "تسديدات الخصم على المرمى", "observedMinutes": "دقائق مرصودة", "source": "المصدر", "engine": "محرك التحليل", "window": "الفترة", "sot": "على المرمى", "shots": "التسديدات", "corners": "الركنيات", "box": "داخل المنطقة",
                                    "poss": "الاستحواذ", "xg": "الأهداف المتوقعة", "score": "النتيجة", "minute": "الدقيقة", "pressure": "الضغط"]
        return s(ar[k] ?? k)
    }
}

struct ServerError: Decodable { var error: String? }

/// In-app language. SwiftUI `Text` follows the device language; the settings picker must override `Bundle.main`
/// so the string catalog (Arabic source, English translations) follows `lang` on this launch, not only after a reboot.
enum AppLanguage {
    static func code(_ raw: String?) -> String { raw == "en" ? "en" : "ar" }

    fileprivate static var strings: Bundle?
    private static var catalogs: [String: Bundle] = [:]
    private static var installed = false

    static func apply(_ raw: String?) {
        let lang = code(raw)
        DisplayLanguage.shared.code = lang
        UserDefaults(suiteName:"group.ae.barq.football")?.set(lang,forKey:"lang")
        UserDefaults.standard.set([lang], forKey: "AppleLanguages")
        if !installed {
            // Snapshot lproj bundles before swapping the class. path(forResource:) after the swap can re-enter localizedString.
            for c in ["ar", "en"] {
                if let path = Bundle.main.path(forResource: c, ofType: "lproj"), let b = Bundle(path: path) { catalogs[c] = b }
            }
            object_setClass(Bundle.main, LocalizedMainBundle.self)
            installed = true
        }
        strings = catalogs[lang]
    }
}

@objc(FOTIQLocalizedMainBundle)
final class LocalizedMainBundle: Bundle {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        let table = tableName ?? "Localizable"
        if table == "Localizable", let b = AppLanguage.strings {
            return b.localizedString(forKey: key, value: value ?? key, table: tableName)
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}
