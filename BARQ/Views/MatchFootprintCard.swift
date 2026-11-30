import SwiftUI

struct MatchFootprintCard: View {
    let fixture: Fixture?
    let stats: [StarPlayer]
    let detail: MatchDetail?
    @State private var showingMore = false

    var body: some View {
        let contributors = fixture.map { MatchFootprint.contributors(for: $0, stats: stats, detail: detail) } ?? []
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("بصمة اللقاء", systemImage: "waveform.path.ecg").font(.headline)
                if let fixture {
                    Text(verbatim: "\(fixture.home.name) × \(fixture.away.name)").font(.subheadline.weight(.medium))
                }
                if contributors.isEmpty {
                    Text("تظهر بصمة اللاعبين عند توفر إحصائيات أو أحداث مؤكدة.")
                        .font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("footprint-empty")
                } else {
                    ForEach(contributors.prefix(3)) { player in row(player) }
                    Button("عرض المزيد") { showingMore = true }
                        .buttonStyle(.glass).controlSize(.small).accessibilityIdentifier("footprint-more")
                }
            }
        }
        .accessibilityIdentifier("match-footprint")
        .sheet(isPresented: $showingMore) {
            NavigationStack {
                List {
                    if let fixture {
                        Section {
                            NavigationLink(value: Route.match(fixture.id)) {
                                Text(verbatim: "\(fixture.home.name) × \(fixture.away.name)")
                            }
                        }
                    }
                    ForEach(contributors) { player in
                        NavigationLink(value: Route.player(player.id)) {
                            VStack(alignment: .leading, spacing: 6) {
                                row(player)
                                if !player.events.isEmpty { Text(verbatim: player.events.joined(separator: " · ")).font(.footnote) }
                            }
                        }
                    }
                }
                .navigationTitle("بصمة اللقاء")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { showingMore = false } } }
                .barqDestinations()
            }
        }
    }

    private func row(_ player: MatchFootprint.Contributor) -> some View {
        HStack(spacing: 10) {
            RemoteImage(url: player.photo, fallback: "person.crop.circle", size: 42, circle: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: player.name).font(.subheadline.bold())
                Text(verbatim: reason(player)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("footprint-player-\(player.id)")
    }

    private func reason(_ p: MatchFootprint.Contributor) -> String {
        var parts: [String] = []
        if p.goals > 0 { parts.append("\(L.s("أهداف")): \(p.goals)") }
        if p.assists > 0 { parts.append("\(L.s("تمريرات حاسمة")): \(p.assists)") }
        if p.dismissals > 0 { parts.append(L.s("طرد")) }
        if let rating = p.rating { parts.append("\(L.s("التقييم")): \(String(format: "%.1f", rating))") }
        return parts.joined(separator: " · ")
    }
}
