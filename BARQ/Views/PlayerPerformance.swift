import SwiftUI

enum PlayerStyle {
    static func role(_ source: String) -> String {
        ["goalkeeper":"حارس مرمى","g":"حارس مرمى","gk":"حارس مرمى","defender":"مدافع","d":"مدافع","midfielder":"وسط","m":"وسط","attacker":"مهاجم","forward":"مهاجم","f":"مهاجم"][source.lowercased()] ?? source
    }
    private static let positions: [String: (ar: String, en: String)] = [
        "SUB": ("بديل", "Substitute"), "RB": ("ظهير أيمن", "Right-back"), "LB": ("ظهير أيسر", "Left-back"),
        "RWB": ("ظهير جناح أيمن", "Right wing-back"), "LWB": ("ظهير جناح أيسر", "Left wing-back"),
        "CB": ("قلب دفاع", "Centre-back"), "CD": ("قلب دفاع", "Centre-back"),
        "CD-R": ("قلب دفاع أيمن", "Right centre-back"), "CD-L": ("قلب دفاع أيسر", "Left centre-back"),
        "CM": ("وسط مركزي", "Central midfielder"), "DM": ("وسط دفاعي", "Defensive midfielder"),
        "RM": ("وسط أيمن", "Right midfielder"), "LM": ("وسط أيسر", "Left midfielder"),
        "AM": ("وسط هجومي", "Attacking midfielder"), "AM-R": ("وسط هجومي أيمن", "Right attacking midfielder"),
        "AM-L": ("وسط هجومي أيسر", "Left attacking midfielder"), "RW": ("جناح أيمن", "Right winger"),
        "LW": ("جناح أيسر", "Left winger"), "CF": ("مهاجم صريح", "Centre-forward"), "ST": ("رأس حربة", "Striker")
    ]
    static func positionLabel(_ source: String) -> String {
        if let label = positions[source.uppercased()] { return L.lang == "en" ? label.en : label.ar }
        return L.s(role(source))
    }
    static func country(_ name: String) -> String {
        let en = Locale(identifier: "en")
        let homeNations = ["England":"🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}", "Wales":"🏴\u{E0067}\u{E0062}\u{E0077}\u{E006C}\u{E0073}\u{E007F}", "Scotland":"🏴\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}"]
        if let flag = homeNations[name] { return "\(flag) " + FootballNames.country(name) }
        guard let code = Locale.Region.isoRegions.first(where: { en.localizedString(forRegionCode: $0.identifier)?.caseInsensitiveCompare(name) == .orderedSame || $0.identifier == name.uppercased() })?.identifier else { return FootballNames.country(name) }
        let flag = code.uppercased().unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }.map(String.init).joined()
        return flag + " " + (Locale(identifier: L.lang).localizedString(forRegionCode: code) ?? name)
    }
    static func measure(_ input: String?, height: Bool) -> String? {
        guard let input else { return nil }
        let values = input.split(whereSeparator: { !$0.isNumber && $0 != "." }).compactMap { Double($0) }
        guard var n = values.first else { return input }
        if height && input.contains("'") { n = (n * 12 + (values.dropFirst().first ?? 0)) * 2.54 }
        else if !height && input.lowercased().contains("lb") { n *= 0.45359237 }
        else if height && input.hasSuffix(" m") { n *= 100 }
        return "\(Int(n.rounded())) " + (height ? L.s("سم") : L.s("كغ"))
    }
    static func tint(_ image: UIImage) -> Color? {
        guard let cg = image.cgImage else { return nil }
        var pixels = [UInt8](repeating: 0, count: 16*16*4)
        let drawn = pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0,y: 0,width: 16,height: 16)); return true
        }
        guard drawn else { return nil }
        var bins: [Int: (Int,Int,Int,Int)] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i+3] > 200 {
            let r = Int(pixels[i]), g = Int(pixels[i+1]), b = Int(pixels[i+2])
            guard max(r,g,b) - min(r,g,b) > 48 else { continue }
            let key = (r / 48)*36+(g / 48)*6+b / 48
            let a = bins[key] ?? (0,0,0,0)
            bins[key] = (a.0+1,a.1+r,a.2+g,a.3+b)
        }
        guard let c = bins.values.max(by: { $0.0 < $1.0 }) else { return nil }
        let div = Double(c.0)*255
        return Color(red: Double(c.1)/div, green: Double(c.2)/div, blue: Double(c.3)/div)
    }
}

struct PlayerEmpty: View {
    let text: LocalizedStringKey
    var body: some View { Text(text).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8) }
}

struct PlayerMetric: Identifiable {
    let id: String
    let icon: String
    let value: String
    static func list(_ s: PlayerSeasonStat) -> [Self] {
        typealias Field = (String,String,String?)
        let general: [Field] = [("المشاركات","person.crop.rectangle",s.apps.map(String.init)),("أساسي","person.fill",s.starts.map(String.init)),("دقائق اللعب","stopwatch",s.minutes.map(String.init)),("متوسط التقييم","star",s.rating.flatMap(Double.init).map { $0.formatted(.number.precision(.fractionLength(1))) })]
        let attack: [Field] = [("الأهداف","soccerball",s.goals.map(String.init)),("الصناعة","arrow.turn.up.right",s.assists.map(String.init)),("التسديدات","scope",s.shots.map(String.init)),("على المرمى","viewfinder",s.sot.map(String.init)),("المراوغات الناجحة","figure.soccer",s.dribbles.map(String.init)),("xG","soccerball",s.xG.map { $0.formatted() }),("xA","arrow.up.forward",s.xA.map { $0.formatted() })]
        let pass: [Field] = [("التمريرات","arrow.right",s.passes.map(String.init)),("الفرص المصنوعة","point.3.connected.trianglepath.dotted",s.keyPasses.map(String.init)),("دقة التمرير","percent",s.accuracy.map { $0.hasSuffix("%") ? $0 : $0+"%" })]
        let defense: [Field] = [("التصديات","hand.raised",s.saves.map(String.init)),("التدخلات","shield",s.tackles.map(String.init))]
        var ordered = general
        switch PlayerStyle.role(s.pos ?? "") {
        case "حارس مرمى": ordered += defense + pass + attack
        case "مدافع": ordered += defense + pass + attack
        case "وسط": ordered += pass + attack + defense
        default: ordered += attack + pass + defense
        }
        ordered += [("إنذارات","rectangle.portrait",s.yellow.map(String.init)),("طرد","rectangle.portrait.fill",s.red.map(String.init)),("جزاء مسجّلة","checkmark.circle",s.penaltyScored.map(String.init)),("جزاء ضائعة","xmark.circle",s.penaltyMissed.map(String.init))]
        return ordered.compactMap { f in f.2.map { Self(id: f.0, icon: f.1, value: $0) } }
    }
}
struct PlayerStatTiles: View {
    let stat: PlayerSeasonStat
    var limit: Int? = nil
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()),GridItem(.flexible())], spacing: 10) {
            ForEach(Array(PlayerMetric.list(stat).prefix(limit ?? Int.max))) { m in
                GlassCard(radius: 17) {
                    VStack(alignment: .leading, spacing: 7) {
                        Image(systemName: m.icon).font(.caption).foregroundStyle(Color.accentColor)
                        Text(verbatim: m.value).font(.title2.bold().monospacedDigit())
                        Text(LocalizedStringKey(m.id)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
struct PlayerMatchMetrics: View {
    let metrics: PlayerMetrics
    var body: some View {
        GlassCard {
            VStack(alignment: .leading) {
                SectionHeader(title: "إحصائيات هذه المباراة", symbol: "sportscourt")
                let facts = [("دقائق",metrics.minutes),("الأهداف",metrics.goals),("الصناعة",metrics.assists),("التسديدات",metrics.shots),("على المرمى",metrics.sot),("الفرص المصنوعة",metrics.keyPasses),("التدخلات",metrics.tackles),("التصديات",metrics.saves)]
                ForEach(facts.indices, id: \.self) { i in
                    if let n = facts[i].1 { HStack { Text(LocalizedStringKey(facts[i].0)); Spacer(); Text(verbatim: String(n)) } }
                }
                if let rating = metrics.rating { HStack { Text("التقييم"); Spacer(); Text(verbatim: rating) } }
            }.font(.footnote)
        }
    }
}
struct PlayerFormChart: View {
    let matches: [PlayerAppearance]
    let teamID: Int?
    @State private var show = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var games: [PlayerAppearance] { Array(matches.sorted { $0.date > $1.date }.prefix(5).reversed()) }
    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "مستوى اللاعب", symbol: "chart.xyaxis.line")
                if games.contains(where: { $0.rating.flatMap(Double.init) != nil }) {
                    Text("التقييم في آخر خمس مشاركات").font(.caption).foregroundStyle(.secondary)
                    GeometryReader { g in
                        let w = max(g.size.width, 1)
                        let slot = w / CGFloat(max(1, games.count))
                        let points: [CGPoint?] = games.enumerated().map { i, game in
                            guard let v = game.rating.flatMap(Double.init), (0...10).contains(v) else { return nil }
                            return CGPoint(x: (CGFloat(i)+0.5)*slot, y: 23+CGFloat(1-v/10)*92)
                        }
                        ZStack(alignment: .topLeading) {
                            ForEach([0,1,2], id: \.self) { i in
                                Rectangle().fill(.secondary.opacity(0.12)).frame(height: 1).offset(y: 23+CGFloat(i)*46)
                            }
                            Path { path in
                                for (i, pt) in points.enumerated() {
                                    guard let pt else { continue }
                                    if i == 0 || points[i-1] == nil { path.move(to: pt) }
                                    else { path.addLine(to: pt) }
                                }
                            }.trim(from: 0, to: show ? 1 : 0).stroke(.green,style: StrokeStyle(lineWidth: 2.5,lineCap:.round,lineJoin:.round))
                            ForEach(games.indices,id: \.self) { i in
                                let game = games[i]
                                if let pt = points[i] {
                                    NavigationLink(value: Route.match(game.id)) {
                                        VStack(spacing: 2) { Text(verbatim: game.rating.flatMap(Double.init)?.formatted(.number.precision(.fractionLength(1))) ?? "").font(.caption.bold()); Circle().fill(.green).frame(width: 8,height: 8) }
                                            .padding(6).contentShape(Rectangle())
                                    }.buttonStyle(.plain).position(x:pt.x,y:pt.y-8)
                                }
                                let rival = game.fixture.map { $0.home.id == teamID ? $0.away.logo : $0.home.logo } ?? game.opponentLogo
                                NavigationLink(value: Route.match(game.id)) { RemoteImage(url: rival, size: 23) }
                                    .accessibilityLabel(FootballNames.label(.club,nil,game.opponent)).position(x:slot*(CGFloat(i)+0.5),y:133)
                            }
                        }
                    }.frame(height:151).environment(\.layoutDirection,.leftToRight)
                    .onAppear { withAnimation(reduced ? nil : .easeOut(duration: 0.7)) { show = true } }
                } else { PlayerEmpty(text: "لم ينشر المصدر تقييمات هذه المشاركات") }
            }
        }
    }
}

struct PlayerGameRow: View {
    let game: PlayerAppearance
    let team: TeamRef?
    var body: some View {
        NavigationLink(value: Route.match(game.id)) {
            GlassCard(radius: 18, interactive: true) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack { Text(verbatim: game.league.map { FootballNames.label(.league,nil,$0) } ?? ""); Spacer(); Text(verbatim: String(game.date.prefix(10))) }.font(.caption2).foregroundStyle(.secondary)
                    if let f = game.fixture {
                        HStack(spacing: 5) { RemoteImage(url: f.home.logo, size: 22); Text(verbatim:f.home.label).lineLimit(2); Spacer(); FixtureScore(f:f); Spacer(); Text(verbatim:f.away.label).lineLimit(2); RemoteImage(url:f.away.logo,size:22) }.font(.caption.bold())
                    } else {
                        HStack { RemoteImage(url:team?.logo,size:22); RemoteImage(url:game.opponentLogo,size:22); Text(verbatim:FootballNames.label(.club,nil,game.opponent)).font(.subheadline.bold()) }
                    }
                    let foot = [game.starter.map { L.s($0 ? "أساسي" : "بديل") },game.minutes.map { "\($0) " + L.s("د") },game.rating.map { L.s("التقييم")+" "+$0 },game.goals.map { L.s("الأهداف")+" "+String($0) },game.assists.map { L.s("صناعة")+" "+String($0) }].compactMap { $0 }.joined(separator:"  ·  ")
                    if !foot.isEmpty { Text(verbatim:foot).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }.buttonStyle(.plain).accessibilityIdentifier("player-game-\(game.id)")
    }
}

struct PlayerPositionPitch: View {
    let primary: String?
    let secondary: [String]
    let heat: [PlayerDossier.HeatPoint]
    private func spot(_ role: String) -> CGPoint? {
        let code = role.lowercased()
        let bands: [String: CGPoint] = ["gk":.init(x:0.5,y:0.88),"lb":.init(x:0.16,y:0.7),"rb":.init(x:0.84,y:0.7),"cb":.init(x:0.5,y:0.7),"dm":.init(x:0.5,y:0.62),"cm":.init(x:0.5,y:0.48),"am":.init(x:0.5,y:0.34),"lw":.init(x:0.16,y:0.25),"rw":.init(x:0.84,y:0.25),"cf":.init(x:0.5,y:0.2),"st":.init(x:0.5,y:0.2)]
        if let p = bands[code] { return p }
        let alias = ["حارس مرمى":"gk","مدافع":"cb","وسط":"cm","مهاجم":"cf"]
        return alias[PlayerStyle.role(role)].flatMap { bands[$0] }
    }
    var body: some View {
        GlassCard {
            VStack(alignment:.leading,spacing:8) {
                SectionHeader(title:"مراكز اللاعب",symbol:"sportscourt")
                GeometryReader { g in
                    let w=g.size.width, h=g.size.height
                    ZStack {
                        RoundedRectangle(cornerRadius:9).fill(.green.opacity(0.14))
                        RoundedRectangle(cornerRadius:5).stroke(.white.opacity(0.4),lineWidth:1).padding(6)
                        Rectangle().fill(.white.opacity(0.35)).frame(height:1).padding(.horizontal,6)
                        Circle().stroke(.white.opacity(0.35)).frame(width:36,height:36)
                        ForEach(heat.indices,id:\.self) { i in
                            let p=heat[i]
                            if (0...1).contains(p.x),(0...1).contains(p.y),p.weight>0 {
                                Circle().fill(.orange.opacity(min(0.8,p.weight))).blur(radius:5).frame(width:24,height:24).position(x:w*CGFloat(p.x),y:h*CGFloat(p.y))
                            }
                        }
                        let roles = [primary].compactMap { $0 } + secondary
                        ForEach(roles.indices,id:\.self) { i in
                            if let p = spot(roles[i]) {
                                let color = i == 0 ? Color.green : Color.mint.opacity(0.65)
                                if ["مدافع","وسط","مهاجم"].contains(PlayerStyle.role(roles[i])) {
                                    Capsule().fill(color.opacity(0.38)).overlay(Capsule().stroke(color,lineWidth:1))
                                        .frame(width:w*0.77,height:17).position(x:w*0.5,y:h*p.y)
                                } else {
                                    Circle().fill(color).overlay(Circle().stroke(.white,lineWidth:1))
                                        .frame(width:i == 0 ? 17 : 12,height:i == 0 ? 17 : 12).position(x:w*p.x,y:h*p.y)
                                }
                            }
                        }
                    }
                }.frame(height:146)
                Text(verbatim: ([primary].compactMap { $0 } + secondary).map { L.s(PlayerStyle.role($0)) }.joined(separator:" · ")).font(.caption)
            }
        }
    }
}
