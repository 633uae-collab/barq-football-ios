import SwiftUI

struct Pitch: View {
    let players: [LineupPlayer.P]
    let formation: String?
    let team: TeamRef
    let fixture: Fixture
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 80

    private struct Spot {
        let player: LineupPlayer.P
        let row: Int
        let column: Int
        init?(_ player: LineupPlayer.P) {
            let goalkeeper = ["G", "GK"].contains(player.pos ?? "")
            let parts = (player.grid ?? (goalkeeper ? "1:1" : "")).split(separator: ":")
            guard parts.count == 2, let row = Int(parts[0]), let column = Int(parts[1]),
                  (1...11).contains(row), (1...11).contains(column) else { return nil }
            self.player = player
            self.row = row
            self.column = column
        }
    }

    var body: some View {
        let rows = Dictionary(grouping: players.compactMap(Spot.init), by: \.row)
        let keys = rows.keys.sorted(by: >)
        let missing = players.filter { Spot($0) == nil }
        VStack(spacing: 10) {
            if !keys.isEmpty {
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        ForEach(Array(keys.enumerated()), id: \.element) { index, row in
                            let line = (rows[row] ?? []).sorted { $0.column < $1.column }
                            let depth = CGFloat(index) / CGFloat(max(1, keys.count - 1))
                            HStack(spacing: 1) {
                                ForEach(Array(line.enumerated()), id: \.offset) { _, spot in
                                    portrait(spot.player, size: min(46, geo.size.width * 0.72 / CGFloat(line.count)))
                                }
                            }
                            .padding(.horizontal, geo.size.width * (0.075 - 0.055 * depth))
                            .frame(maxHeight: .infinity)
                        }
                    }.padding(.top, 8).padding(.bottom, 26)
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .frame(height: CGFloat(keys.count) * rowHeight + 30)
                .background { PitchGrass().accessibilityHidden(true) }
                .overlay(alignment: .bottomTrailing) {
                    if let formation {
                        Text(verbatim: formation).font(.caption2.bold().monospacedDigit())
                            .accessibilityIdentifier("lineup-formation")
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(.black.opacity(0.45), in: Capsule()).padding(6)
                    }
                }
                .foregroundStyle(.white).environment(\.layoutDirection, .leftToRight)

            }
            if !missing.isEmpty {
                Text("لم يحدّد المصدر مواقع هؤلاء اللاعبين").font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 76))]) {
                    ForEach(Array(missing.enumerated()), id: \.offset) { _, p in portrait(p, size: 40) }
                }
            }
        }
    }

    private func portrait(_ p: LineupPlayer.P, size: CGFloat) -> some View {
        return VStack(spacing: 3) {
            RemoteImage(url: p.portraitURL, alternateURL: p.alternatePortrait, fallback: "person.fill", size: size, circle: true)
                .background(.white.opacity(0.15), in: Circle())
                .overlay { Circle().strokeBorder(.white.opacity(0.66), lineWidth: 1) }
                .overlay(alignment: .topLeading) {
                    if let n = p.number {
                        Text(verbatim: String(n)).font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(.white).padding(.horizontal, 3).frame(minWidth: 15, minHeight: 15)
                            .background(Color(red: 0.02, green: 0.16, blue: 0.16), in: Capsule())
                            .overlay { Capsule().strokeBorder(Color("BrandGreen"), lineWidth: 1) }
                            .offset(x: -3, y: -2)
                    }
                }
            Text(verbatim: p.label).font(.caption2.weight(.semibold)).lineLimit(2)
                .multilineTextAlignment(.center).minimumScaleFactor(0.85)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
            .playerLink(id: p.id, origin: PlayerOrigin(team: team, league: fixture.league, fixture: fixture.id, name: p.name, number: p.number, position: p.pos, photo: p.portraitURL, matchStats: p.matchStats))
            .accessibilityIdentifier("lineup-player-\(p.id.map(String.init) ?? p.name)")
    }
}

private struct PitchGrass: View {
    var body: some View {
        Canvas { context, size in
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                let inset = 0.075 * (1 - y) + 0.012
                return CGPoint(x: (inset + (1 - 2 * inset) * x) * size.width,
                               y: (0.035 + 0.925 * y) * size.height)
            }
            func region(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                var path = Path()
                path.move(to: point(x, y)); path.addLine(to: point(x + w, y))
                path.addLine(to: point(x + w, y + h)); path.addLine(to: point(x, y + h))
                path.closeSubpath()
                return path
            }
            let ink = GraphicsContext.Shading.color(.white.opacity(0.28))
            for index in 0..<10 {
                let shade = index.isMultiple(of: 2) ? Color(red: 0.045, green: 0.28, blue: 0.22) : Color(red: 0.055, green: 0.31, blue: 0.24)
                context.fill(region(0, CGFloat(index)/10, 1, 0.1), with: .color(shade))
            }
            context.stroke(region(0.025, 0.025, 0.95, 0.95), with: ink, lineWidth: 1.3)
            var halfway = Path()
            halfway.move(to: point(0.025, 0.5)); halfway.addLine(to: point(0.975, 0.5))
            context.stroke(halfway, with: ink)
            let center = point(0.5, 0.5), radius = size.width * 0.12
            context.stroke(Path(ellipseIn: CGRect(x: center.x-radius, y: center.y-radius*0.76, width: 2*radius, height: radius*1.52)), with: ink)
            for y in [CGFloat(0.025), 0.805] {
                context.stroke(region(0.24, y, 0.52, 0.17), with: ink)
            }
            for y in [CGFloat(0.025), 0.915] {
                context.stroke(region(0.38, y, 0.24, 0.06), with: ink)
            }
        }.background(Color(red: 0.025, green: 0.12, blue: 0.12), in: RoundedRectangle(cornerRadius: 18))
    }
}
