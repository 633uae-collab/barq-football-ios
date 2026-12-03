import SwiftUI
import Charts

struct PlayerCareer: View {
    let data: PlayerDossier?
    let playerID: Int
    let currentClub: Int?
    @State private var selected: Int?
    @State private var totals: [Int: PlayerDossier.Stint] = [:]
    @State private var failed: Int?
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            SectionHeader(title:"المسيرة الاحترافية",symbol:"point.topleft.down.to.point.bottomright.curvepath")
            if let rows = data?.career {
                if rows.isEmpty { PlayerEmpty(text:"لم ينشر المصدر مسيرة اللاعب") }
                ForEach([false,true],id:\.self) { national in
                    let stints = rows.filter { ($0.national == true) == national }.sorted { lhs,rhs in
                        let l = currentClub != nil && lhs.team.id == currentClub
                        let r = currentClub != nil && rhs.team.id == currentClub
                        if l != r { return l }
                        return (lhs.seasons.max() ?? 0,lhs.seasons.min() ?? 0) > (rhs.seasons.max() ?? 0,rhs.seasons.min() ?? 0)
                    }
                    if national && !stints.isEmpty { SectionHeader(title:"المسيرة الدولية",symbol:"flag") }
                    ForEach(Array(stints.enumerated()),id:\.offset) { _, s in
                        HStack(alignment:.top,spacing:10) {
                            VStack(spacing:0) { Circle().fill(Color.accentColor).frame(width:8,height:8); Rectangle().fill(.secondary.opacity(0.32)).frame(width:1) }.padding(.vertical,5)
                            GlassCard(radius:17) {
                                HStack(spacing:10) {
                                    if let u=s.team.logo { RemoteImage(url:u,size:40) }
                                    VStack(alignment:.leading,spacing:5) {
                                        Text(verbatim:(national ? s.team.name.map(FootballNames.country) : s.team.label(.club)) ?? "—").font(.headline)
                                        if let first=s.seasons.min(),let last=s.seasons.max() {
                                            Text(verbatim:currentClub != nil && currentClub == s.team.id ? "\(first) – " + L.s("الآن") : first==last ? String(first) : "\(first) – \(last)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                        ForEach(Array((s.arrivals ?? []).enumerated()),id:\.offset) { _,a in
                                            Text(verbatim:[a.date,a.type.map(FootballTerm.value)].compactMap { $0 }.joined(separator:" · ")).font(.caption)
                                        }
                                        let total = s.team.id.flatMap { totals[$0] } ?? s
                                        let stats = [total.apps.map { "\($0) " + L.s("مباراة") },total.goals.map { "\($0) " + L.s("هدف") },total.assists.map { "\($0) " + L.s("صناعة") }].compactMap { $0 }
                                        if !stats.isEmpty { Text(verbatim:stats.joined(separator:"  ·  ")).font(.caption) }
                                        if let source=total.scope { Text(verbatim:[FootballTerm.value(source),total.asOf].compactMap { $0 }.joined(separator:" · ")).font(.caption2).foregroundStyle(.secondary) }
                                        if let teamID=s.team.id, playerID < 4_000_000_000, totals[teamID] == nil, stats.isEmpty {
                                            if selected==teamID { ProgressView() }
                                            else { Button(failed==teamID ? "إعادة المحاولة" : "إحصائيات الفترة") { selected=teamID }.font(.caption) }
                                        } else if stats.isEmpty, total.scope != nil { PlayerEmpty(text:"لا توجد حصيلة مكتملة للفترة") }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }.task(id:selected) {
            guard let teamID=selected else { return }
            do {
                let d: PlayerDossier=try await API.shared.get("/api/player/\(playerID)/dossier/stint?team=\(teamID)",maxAge:86400)
                try Task.checkCancellation()
                guard d.playerId==playerID, let row=d.career?.first, row.team.id==teamID else { throw APIError.badResponse }
                totals[teamID]=row; failed=nil
            } catch { if !Task.isCancelled { failed=teamID } }
            if !Task.isCancelled { selected=nil }
        }
    }
}

private struct CupPicture {
    let path: String
    let credit: String
    let license: String?
    var link: String { "https://upload.wikimedia.org/wikipedia/commons/" + path }
    var source: URL? { URL(string:"https://commons.wikimedia.org/wiki/File:" + String(path.split(separator:"/").last ?? "")) }
    static func known(_ title: String, country: String?, seasons: [String]) -> Self? {
        switch title.lowercased() {
        case "uefa champions league": return .init(path:"3/37/UEFA_Champions_League_original_trophy_(1995-2005).jpg",credit:"Jay Clark · CC BY-SA 2.5",license:"by-sa/2.5")
        case "uefa super cup": return .init(path:"9/96/UEFA_Super_Cup_Trophy_(6896943435).jpg",credit:"Daniel · CC BY 2.0",license:"by/2.0")
        case "fifa club world cup", "fifa club world cup - clubs":
            guard seasons.allSatisfy({ (Int($0.prefix(4)) ?? 3000) < 2025 }) else { return nil }
            return .init(path:"4/43/Spain_Madrid_Copa_Mundial_de_Clubes_de_la_FIFA.jpg",credit:"Medullaoblongata Projekt · CC BY-SA 4.0",license:"by-sa/4.0")
        case "la liga", "laliga", "primera división", "primera division":
            guard country?.lowercased() == "spain" else { return nil }
            return .init(path:"8/81/Trofeo_de_la_Liga.jpg",credit:"Alexbp1992 · CC BY-SA 3.0",license:"by-sa/3.0")
        case "copa del rey", "copa del rey de fútbol":
            guard country?.lowercased() == "spain" else { return nil }
            return .init(path:"e/e3/Copa_del_Rey_de_Futbol.JPG",credit:"Ignasi · CC BY-SA 4.0",license:"by-sa/4.0")
        case "premier league", "english premier league":
            guard country?.lowercased() == "england" else { return nil }
            return .init(path:"7/71/England_Premier_League_Champion'sTrophy.JPG",credit:"Mclarensenna · Public domain",license:nil)
        default: return nil
        }
    }
}
struct PlayerHonours: View {
    let data: PlayerDossier?
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            SectionHeader(title:"البطولات والإنجازات",symbol:"trophy")
            if let rows=data?.honours {
                if rows.isEmpty { PlayerEmpty(text:"لا توجد إنجازات منشورة لهذا اللاعب") }
                else {
                    let count=rows.reduce(0) { $0 + $1.seasons.count }
                    Text(verbatim:"\(count) " + L.s("إنجازات موثّقة")).font(.subheadline).foregroundStyle(.secondary)
                    ForEach([false,true],id:\.self) { personal in
                        let group=rows.filter { ($0.individual == true) == personal }
                        if !group.isEmpty {
                            if personal { Text("الجوائز الفردية").font(.headline) }
                            ScrollView(.horizontal) {
                                HStack(spacing:12) {
                                    ForEach(Array(group.enumerated()),id:\.offset) { _, h in
                                        VStack(alignment:.leading,spacing:8) {
                                            if let pic=CupPicture.known(h.name,country:h.country,seasons:h.seasons) {
                                                RemoteImage(url:pic.link,fallback:"photo",size:122).frame(maxWidth:.infinity)
                                                if let source=pic.source { Link(pic.credit,destination:source).font(.caption2).foregroundStyle(.secondary) }
                                                if let l=pic.license,let url=URL(string:"https://creativecommons.org/licenses/"+l+"/") { Link("ترخيص الصورة",destination:url).font(.caption2) }
                                            }
                                            Text(verbatim:FootballNames.label(.league,nil,h.name)).font(.headline)
                                            Text(verbatim:"×\(h.seasons.count)").font(.title2.bold().monospacedDigit()).foregroundStyle(Color.accentColor)
                                            Text(verbatim:h.seasons.sorted(by:>).joined(separator:" · ")).font(.caption)
                                        }.padding(16).frame(width:212,alignment:.leading).glassEffect(.regular,in:.rect(cornerRadius:22))
                                    }
                                }.padding(.vertical,4)
                            }.scrollIndicators(.hidden)
                        }
                    }
                }
            }
        }
    }
}
struct PlayerUpdates: View {
    let data: PlayerDossier?
    let matches: [PlayerAppearance]
    private var matchNews: [PlayerDossier.Update] {
        let cutoff = Date().addingTimeInterval(-30 * 86400)
        return matches.compactMap { game in
            guard let fixture = game.fixture, fixture.isDone, fixture.kickoff >= cutoff, fixture.kickoff <= Date(),
                  let goals = game.goals, goals > 0 else { return nil }
            let title = goals == 1 ? L.s("هدف أمام") + " " + FootballNames.label(.club,nil,game.opponent) : "\(goals) " + L.s("أهداف أمام") + " " + FootballNames.label(.club,nil,game.opponent)
            return .init(title:title,date:game.date,category:"match",detail:game.league.map { FootballNames.label(.league,nil,$0) },source:"مجريات المباراة",url:nil,fixtureId:game.id)
        }
    }
    private func kind(_ s:String) -> String { ["transfer":"انتقال مؤكّد","rumour":"شائعة","quote":"تصريح","news":"خبر","match":"أداء اللاعب"][s] ?? s }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            SectionHeader(title:"أخبار اللاعب",symbol:"newspaper")
            if let data {
                let news=((data.news ?? []) + matchNews).sorted { $0.date > $1.date }
                if news.isEmpty { PlayerEmpty(text:"لا توجد أخبار موثّقة منشورة") }
                ForEach(Array(news.enumerated()),id:\.offset) { _, n in
                    GlassCard(radius:18) {
                        VStack(alignment:.leading,spacing:7) {
                            HStack { Text(verbatim:L.s(kind(n.category))).foregroundStyle(n.category=="rumour" ? Color.orange : Color.accentColor); Spacer(); Text(verbatim:String(n.date.prefix(10))).foregroundStyle(.secondary) }.font(.caption.bold())
                            Text(verbatim:(L.lang == "en" ? n.titleEn : n.titleAr) ?? FootballTerm.value(n.title)).font(.headline)
                            if let detail=n.detail { Text(verbatim:FootballTerm.value(detail)).font(.subheadline) }
                            if let id=n.fixtureId { NavigationLink(value:Route.match(id)) { Label("تفاصيل المباراة",systemImage:"sportscourt") }.font(.caption) }
                            else if let s=n.url, let u=URL(string:s), u.scheme=="https" { Link(n.source,destination:u).font(.caption) }
                            else { Text(verbatim:L.s(n.source)).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                SectionHeader(title:"الإصابات",symbol:"cross.case")
                let injuries=(data.injuries ?? []).sorted { $0.start > $1.start }
                if injuries.isEmpty { PlayerEmpty(text:"لا توجد بيانات إصابات منشورة") }
                ForEach(Array(injuries.enumerated()),id:\.offset) { _,i in
                    GlassCard { VStack(alignment:.leading) { Text(verbatim:FootballTerm.value(i.type)).font(.headline); Text(verbatim:[i.start,i.end].compactMap { $0 }.joined(separator:" – ")).font(.caption)
                        if let d=i.confirmedReturn { Text(verbatim:L.s("العودة المؤكّدة") + " · " + d).font(.caption) } } }
                }
                SectionHeader(title:"القيمة السوقية",symbol:"chart.line.uptrend.xyaxis")
                let history=(data.valuations ?? []).sorted { $0.year < $1.year }
                if history.isEmpty { PlayerEmpty(text:"لم ينشر المصدر تقييماً سوقياً موثّقاً") }
                ForEach(Array(Set(history.map(\.currency))).sorted(),id:\.self) { currency in
                    let points=history.filter { $0.currency==currency }
                    GlassCard {
                        VStack(alignment:.leading) {
                            if points.count>1 {
                                Chart(points,id:\.year) { p in
                                    LineMark(x:.value("السنة",String(p.year)),y:.value("القيمة",p.value)).foregroundStyle(Color.green)
                                }.frame(height:106)
                            }
                            ForEach(points,id:\.year) { p in HStack { Text(verbatim:String(p.year)); Spacer(); Text(verbatim:p.value.formatted(.currency(code:p.currency))) } }.font(.footnote)
                        }
                    }
                }
            }
        }
    }
}
struct PlayerComparison: View {
    let id: Int
    let name: String
    let stat: PlayerSeasonStat?
    let season: Int?
    @State private var q = ""
    @State private var results = [SearchResponse.P]()
    @State private var peer: SearchResponse.P?
    @State private var other: PlayerSeasonStat?
    @State private var waiting = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    TextField("ابحث عن لاعب",text:$q).textFieldStyle(.roundedBorder)
                    if waiting { ProgressView() }
                    if let error { Text(verbatim:L.s(error)).font(.footnote) }
                    if let peer {
                        HStack { Text(verbatim:name); Spacer(); Text(verbatim:FootballNames.label(.player,peer.id,peer.name)) }.font(.headline)
                        if let stat, let other {
                            Text(verbatim:[stat.league?.label(.league),season.map(String.init)].compactMap { $0 }.joined(separator:" · ")).font(.caption)
                            let rows=PlayerMetric.list(stat), peers=PlayerMetric.list(other)
                            ForEach(rows) { r in
                                if let second=peers.first(where:{ $0.id == r.id }) {
                                    GlassCard(radius:14) { HStack { Text(verbatim:r.value); Spacer(); Text(LocalizedStringKey(r.id)).font(.caption); Spacer(); Text(verbatim:second.value) } }
                                }
                            }
                        } else if !waiting && error == nil { PlayerEmpty(text:"لا توجد إحصائيات مشتركة لهذه البطولة والموسم") }
                    } else {
                        ForEach(results) { r in Button { peer=r } label: { HStack { RemoteImage(url:r.photo,fallback:"person.crop.circle",size:36); Text(verbatim:FootballNames.label(.player,r.id,r.name)) } }.buttonStyle(.plain) }
                    }
                }.padding()
            }.screenBackground().navigationTitle(Text(verbatim: L.s("مقارنة اللاعبين"))).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("تم") { dismiss() } } }
            .onChange(of:q) { _,_ in peer=nil; other=nil }
            .task(id:q) {
                results=[]; error=nil
                guard q.trimmingCharacters(in:.whitespacesAndNewlines).count >= 3 else { return }
                do {
                    try await Task.sleep(for:.milliseconds(350))
                    var c=URLComponents(); c.path="/api/search"; c.queryItems=[.init(name:"q",value:FootballNames.query(q))]
                    results=FootballNames.localPlayers(q).filter { $0.id != id }
                    let response: SearchResponse=try await API.shared.get(c.string ?? "",maxAge:600)
                    try Task.checkCancellation()
                    let provided=Set(response.players.map(\.id))
                    results=response.players.filter { $0.id != id } + results.filter { !provided.contains($0.id) }
                    if results.isEmpty { error="لا توجد نتائج" }
                } catch { if !Task.isCancelled { self.error=error.localizedDescription } }
            }.task(id:peer?.id) {
                other=nil; waiting=false
                guard let peer, let season, let league=stat?.league?.id else { return }
                waiting=true
                defer { if !Task.isCancelled { waiting=false } }
                do {
                    let v: PlayerResponse=try await API.shared.get("/api/player/\(peer.id)?season=\(season)",maxAge:3600)
                    try Task.checkCancellation()
                    guard v.player?.id==peer.id else { throw APIError.server("PLAYER_NOT_FOUND") }
                    other=v.stats?.first { $0.league?.id==league && ($0.league?.season ?? v.season)==season }
                } catch { if !Task.isCancelled { self.error=error.localizedDescription } }
            }
        }
    }
}
