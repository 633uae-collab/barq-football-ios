import Foundation
import CryptoKit

/// Cache only the extended competition calendars. Today's scoreboard has its own fast refresh.
actor LeagueScheduleCache {
    static let shared = LeagueScheduleCache()
    // Club and league IDs overlap at the provider. Keep their calendars in separate namespaces.
    static let clubs = LeagueScheduleCache(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("club-schedules-v1", isDirectory: true))
    static let lifetime: TimeInterval = 6 * 3600
    struct Entry: Codable {
        let savedAt: Date
        let fixtures: [Fixture]
        func isFresh(at now: Date) -> Bool {
            (0..<LeagueScheduleCache.lifetime).contains(now.timeIntervalSince(savedAt))
        }
    }

    private let directory: URL
    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("competition-schedules-v1", isDirectory: true)) {
        self.directory = directory
    }

    private func file(_ league: Int, scope: String) -> URL {
        let namespace = SHA256.hash(data: Data(scope.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(namespace)-\(league).json")
    }

    func read(_ league: Int, scope: String, now: Date) -> Entry? {
        guard let data = try? Data(contentsOf: file(league, scope: scope)), data.count < 1_000_000,
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              (0..<86400).contains(now.timeIntervalSince(entry.savedAt)) else { return nil }
        return entry
    }

    func store(_ entry: Entry, league: Int, scope: String) {
        guard let data = try? JSONEncoder().encode(entry), data.count < 1_000_000 else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(league, scope: scope), options: .atomic)
    }
}
