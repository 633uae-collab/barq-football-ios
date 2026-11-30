import SwiftUI

struct MatchFootprintCard: View {
    let fixture: Fixture?
    let stats: [StarPlayer]
    let detail: MatchDetail?
    @State private var showingMore = false

    var body: some View {
        let contributors = fixture.map { MatchFootprint.contributors(for: $0, stats: stats, detail: detail) } ?? []
        Group {
            VStack(alignment: .leading, spacing: 12) {
                Label("بصمة اللقاء", systemImage: "waveform.path.ecg").font(.headline)
                if let fixture {
                    Text(verbatim: "\(fixture.home.name) × \(fixture.away.name)").font(.subheadline.weight(.medium))
                }
                if contributors.isEmpty {
                    Text("تظهر بصمة اللاعبين عند توفر إحصائيات أو أحداث مؤكدة.")
                        .font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("footprint-empty")
                } else {
                    ForEach(contributors.prefix(3)) { player in
                        NavigationLink(value: Route.player(player.id)) { row(player) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("footprint-player-\(player.id)")
                    }
                    Button("عرض المزيد") { showingMore = true }
                        .buttonStyle(.glass).controlSize(.small).accessibilityIdentifier("footprint-more")
                }
            }
        }
        .accessibilityElement(children: .contain)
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
        MatchImpactRow(player: player)
    }
}

private struct MatchImpactRow: View {
    let player: MatchFootprint.Contributor

    @ScaledMetric(relativeTo: .body) private var photoSize: CGFloat = 66

    var body: some View {
        let reason = player.impactReason
        HStack(spacing: 12) {
            LaunchPreparedPlayerPhoto(url: player.photo)
                .id(player.photo)
                .frame(width: min(photoSize, 88), height: min(photoSize, 88))
                .background(.white.opacity(0.08))
                .clipShape(.rect(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: player.name).font(.headline)
                Label(reason.label, systemImage: reason.icon)
                    .font(.caption.weight(.bold)).foregroundStyle(Color.accentColor)
                Text(verbatim: reason.text).font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
        .contentShape(.rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}

extension MatchFootprint.Contributor {

    var impactReason: (label: LocalizedStringKey, icon: String, text: String) {
        if penaltiesSaved > 0 {
            let count = penaltiesSaved
            let text = count == 1 ? L.s("تصدّى لركلة جزاء") : L.f("ركلات الجزاء التي تصدّى لها %@",
                count.formatted(.number.locale(Fmt.locale)))
            return ("تصدٍّ", "hand.raised.fill", text)
        }
        if goals > 0 {
            if let stamp = Self.clock(goalTime) { return ("هدف", "soccerball", L.f("سجّل في الدقيقة %@", stamp)) }
            let text = goals == 1 ? L.s("سجّل هدفًا في المباراة") : L.f("عدد الأهداف التي سجّلها %@", goals.formatted(.number.locale(Fmt.locale)))
            return ("هدف", "soccerball", text)
        }
        if assists > 0 {
            if let stamp = Self.clock(assistTime) { return ("صناعة", "arrowshape.turn.up.right.fill", L.f("صنع هدفًا في الدقيقة %@", stamp)) }
            let text = assists == 1 ? L.s("صنع هدفًا في المباراة") : L.f("عدد الأهداف التي صنعها %@", assists.formatted(.number.locale(Fmt.locale)))
            return ("صناعة", "arrowshape.turn.up.right.fill", text)
        }
        if saves >= 3 {
            let count = saves
            return ("تصدٍّ", "hand.raised.fill", L.f("عدد تصدّياته في المباراة %@", count.formatted(.number.locale(Fmt.locale))))
        }
        if dismissals > 0 { return ("طرد", "rectangle.portrait.fill", events.last ?? L.s("طرد")) }
        if let rating {
            let value = rating.formatted(.number.precision(.fractionLength(1)).locale(Fmt.locale))
            return ("التقييم", "star.fill", L.f("حصل على تقييم %@ من ١٠", value))
        }
        return ("مشاركة", "figure.soccer", L.s("شارك في المباراة"))
    }

    private static func clock(_ time: EventTime?) -> String? {
        guard let elapsed = time?.elapsed else { return nil }
        let base = elapsed.formatted(.number.locale(Fmt.locale))
        guard let extra = time?.extra, extra > 0 else { return base }
        return "\u{2066}" + base + "+" + extra.formatted(.number.locale(Fmt.locale)) + "\u{2069}"
    }
}
