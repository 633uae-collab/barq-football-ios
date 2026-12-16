import SwiftUI

enum PortraitRole: String, Hashable { case player, coach }

private struct PortraitCredit: Codable {
    let url: String
    let page: URL
    let author: String
    let license: String
}

private struct PortraitRecord: Codable {
    let address: String
    let credit: PortraitCredit?
    let savedAt: Date
}

struct PortraitRequest: Hashable {
    let role: PortraitRole
    let id: Int?
    let sourceID: Int?
    let addresses: [String]
    var identity: String? {
        if let id = [id, sourceID].compactMap({ $0 }).first(where: { $0 > 0 }) { return "\(role.rawValue):\(id)" }
        return addresses.first.map { "\(role.rawValue):url:\($0)" }
    }
}

private struct LoadedPortrait {
    let identity: String
    let pixels: UIImage
    let record: PortraitRecord
}

/// Only successful, decoded images get an identity-to-URL entry. The image store
/// owns the pixels on disk. Player and coach identifiers occupy separate namespaces.
@MainActor private final class PersonPortraitStore {
    static let shared = PersonPortraitStore()
    private let defaultsKey = "person-portrait-sources-v1"
    private var records: [String: PortraitRecord]
    private var pending: [PortraitRequest: Task<LoadedPortrait?, Never>] = [:]
    private var misses: [PortraitRequest: Date] = [:]

    private init() {
        let saved = UserDefaults.standard.data(forKey: defaultsKey)
        records = saved.flatMap { try? JSONDecoder().decode([String:PortraitRecord].self, from: $0) } ?? [:]
    }

    func visible(_ request: PortraitRequest) -> LoadedPortrait? {
        guard let identity = request.identity else { return nil }
        if let record = records[identity], let pixels = ImageStore.shared.mem.object(forKey: record.address as NSString) {
            return LoadedPortrait(identity: identity, pixels: pixels, record: record)
        }
        return nil
    }

    func load(_ request: PortraitRequest, reconnect: Bool) async -> LoadedPortrait? {
        guard let identity = request.identity else { return nil }
        if let image = visible(request) { return image }
        if let task = pending[request] { return await task.value }
        if !reconnect, let last = misses[request], Date().timeIntervalSince(last) < 15 { return nil }
        let task = Task { await resolve(request, identity: identity) }
        pending[request] = task
        let result = await task.value
        pending[request] = nil
        if let result {
            misses.removeValue(forKey: request)
            if records[identity]?.address != result.record.address || records[identity]?.credit?.page != result.record.credit?.page {
                records[identity] = result.record
                if records.count > 768, let oldest = records.min(by: { $0.value.savedAt < $1.value.savedAt })?.key { records.removeValue(forKey: oldest) }
                if let bytes = try? JSONEncoder().encode(records) { UserDefaults.standard.set(bytes, forKey: defaultsKey) }
            }
        } else {
            misses = misses.filter { Date().timeIntervalSince($0.value) < 15 }
            misses[request] = Date()
        }
        return result
    }

    private func resolve(_ request: PortraitRequest, identity: String) async -> LoadedPortrait? {
        let previous = records[identity]
        var tried = Set<String>()
        for address in ([previous?.address].compactMap { $0 } + request.addresses) where tried.insert(address).inserted {
            guard let url = URL(string: address), let pixels = await ImageStore.shared.image(url) else { continue }
            let record = PortraitRecord(address: address, credit: address == previous?.address ? previous?.credit : nil, savedAt: Date())
            return LoadedPortrait(identity: identity, pixels: pixels, record: record)
        }
        guard request.role == .player, let lookupID = [request.sourceID, request.id].compactMap({ $0 }).first(where: { $0 > 0 }) else { return nil }
        struct Response: Decodable { let id: Int; let portrait: PortraitCredit? }
        let route = "/api/player/\(lookupID)/portrait"
        guard let response: Response = try? await API.shared.get(route, maxAge: 0, attempts: 1),
              response.id == lookupID, let credit = response.portrait,
              credit.page.scheme == "https", credit.page.host == "commons.wikimedia.org",
              let url = URL(string: credit.url), url.scheme == "https",
              ["thumb.wikimedia.org","upload.wikimedia.org"].contains(url.host ?? ""),
              let pixels = await ImageStore.shared.image(url) else { return nil }
        return LoadedPortrait(identity: identity, pixels: pixels, record: .init(address: credit.url, credit: credit, savedAt: Date()))
    }
}

private struct PortraitReadyKey: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct PortraitAccessibility: ViewModifier {
    @State private var ready = false
    func body(content: Content) -> some View {
        content.onPreferenceChange(PortraitReadyKey.self) { ready = $0 }
            .accessibilityValue(ready ? Text("صورة اللاعب") : Text("الصورة غير متوفرة"))
    }
}

extension View {
    func playerPhotoAccessibility() -> some View { modifier(PortraitAccessibility()) }
}

struct PlayerPortrait: View {
    let id: Int?
    let photo: String?
    var sourceID: Int? = nil
    var other: String? = nil
    var size: CGFloat
    var circle = false
    var role: PortraitRole = .player

    @State private var loaded: LoadedPortrait?
    @State private var missed: PortraitRequest?
    @State private var retry = 0
    @State private var lastReconnect: Date?
    private var request: PortraitRequest {
        let primary = role == .player ? playerPortraitAddress(id) : portraitAddress(id: id, kind: "coachs")
        let external = role == .player ? playerPortraitAddress(sourceID) : nil
        let addresses = [photo,other,primary,external].compactMap(validPortrait).filter { address in
            guard let u = URL(string: address) else { return false }
            let components = u.pathComponents
            if u.host == "media.api-sports.io", components.contains("football") {
                let bucket = role == .player ? "players" : "coachs"
                guard components.dropLast().last == bucket else { return false }
                guard let candidate = Int(u.deletingPathExtension().lastPathComponent), candidate > 0 else { return false }
                let known = [id,sourceID].compactMap { $0 }.filter { (1..<4_000_000_000).contains($0) }
                if let expected = known.first { return candidate == expected }
            }
            if u.host == "a.espncdn.com", u.path.contains("/headshots/soccer/players/"),
               let known = [id,sourceID].compactMap({ $0 }).first(where: { $0 > 4_000_000_000 }),
               let candidate = Int(u.deletingPathExtension().lastPathComponent) { return role == .player && candidate == known - 4_000_000_000 }
            return true
        }
        return PortraitRequest(role: role, id: id, sourceID: sourceID, addresses: addresses)
    }
    private struct LoadKey: Hashable { let request: PortraitRequest; let retry: Int }

    var body: some View {
        let target = request
        let retained = loaded.flatMap { $0.identity == target.identity ? $0 : nil }
        let shown = retained ?? PersonPortraitStore.shared.visible(target)
        VStack(spacing: 2) {
            Group {
                if let shown {
                    Image(uiImage: shown.pixels).resizable().scaledToFit()
                        .accessibilityLabel((role == .coach ? Text("صورة المدرب") : Text("صورة اللاعب")))
                        .accessibilityIdentifier("portrait-pixels-\(role.rawValue)-\(id ?? sourceID ?? 0)")
                } else {
                    Image(systemName: "person.crop.circle.dashed").resizable().scaledToFit()
                        .foregroundStyle(.secondary).padding(size * 0.18)
                        .accessibilityLabel(Text("الصورة غير متوفرة"))
                }
            }
            .frame(width: size, height: size)
            .clipShape(circle ? AnyShape(Circle()) : AnyShape(Rectangle()))
            .contextMenu {
                if let credit = shown?.record.credit { Link("© " + credit.author + " · " + credit.license, destination: credit.page) }
            }
            if let credit = shown?.record.credit, size >= 96 {
                Link("© " + credit.author + " · " + credit.license, destination: credit.page)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    .accessibilityIdentifier("player-portrait-credit-\(sourceID ?? id ?? 0)")
            } else if shown == nil && missed == target && size >= 96 {
                Text("الصورة غير متوفرة").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .preference(key: PortraitReadyKey.self, value: shown != nil)
        .accessibilityElement(children: .contain)
        .accessibilityValue(shown != nil ? (role == .coach ? Text("صورة المدرب") : Text("صورة اللاعب")) : Text("الصورة غير متوفرة"))
        .task(id: LoadKey(request: target, retry: retry)) {
            await LaunchGate.wait()
            guard !Task.isCancelled else { return }
            let result = await PersonPortraitStore.shared.load(target, reconnect: retry > 0)
            guard !Task.isCancelled else { return }
            if let result { loaded = result; missed = nil }
            else {
                missed = target
                // A reconnect can join a request started while offline. Allow one fresh attempt.
                if retry > 0 {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    if let recovered = await PersonPortraitStore.shared.load(target, reconnect: true), !Task.isCancelled {
                        loaded = recovered
                        missed = nil
                    }
                }
            }
        }
        .onChange(of: target.identity) { _, _ in retry = 0; lastReconnect = nil }
        .onFootballReconnect {
            guard shown == nil, lastReconnect.map({ Date().timeIntervalSince($0) >= 15 }) ?? true else { return }
            lastReconnect = Date()
            retry += 1
        }
    }
}
