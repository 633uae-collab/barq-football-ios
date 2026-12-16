import Foundation
import SQLite3
import Observation

@Observable final class DisplayLanguage {
    static let shared = DisplayLanguage()
    var code = AppLanguage.code(UserDefaults.standard.string(forKey: "lang"))
}

enum FootballKind: String { case player, coach, club, league, venue }
enum FootballNames {
    static func label(_ kind: FootballKind, _ id: Int?, _ name: String, language: String = DisplayLanguage.shared.code) -> String {
        guard !name.isEmpty else { return name }
        return FootballNameIndex.shared.label(kind, id, name, language: language)
    }
    static func query(_ raw: String) -> String { FootballNameIndex.shared.englishQuery(raw) ?? raw }
    static func localPlayers(_ term: String) -> [SearchResponse.P] { FootballNameIndex.shared.players(term) }
    static func country(_ raw: String) -> String {
        guard !raw.isEmpty else { return raw }
        let lang = DisplayLanguage.shared.code
        let extras = ["England":"إنجلترا","Scotland":"اسكتلندا","Wales":"ويلز","World":"العالم","Northern Ireland":"أيرلندا الشمالية","South Korea":"كوريا الجنوبية","USA":"الولايات المتحدة","UAE":"الإمارات"]
        if let ar = extras[raw] { return lang == "ar" ? ar : raw }
        if let code = regions[raw.lowercased()] { return Locale(identifier: lang).localizedString(forRegionCode:code) ?? raw }
        return label(.club,nil,raw)
    }
    private static let regions: [String:String] = {
        var result: [String:String] = [:]
        for value in Locale.Region.isoRegions {
            for lang in ["en","ar"] {
                if let key = Locale(identifier:lang).localizedString(forRegionCode:value.identifier) { result[key.lowercased()] = value.identifier }
            }
            result[value.identifier.lowercased()] = value.identifier
        }
        return result
    }()
}

private final class FootballNameIndex: @unchecked Sendable {
    static let shared = FootballNameIndex()
    private var db: OpaquePointer?
    private var learned: OpaquePointer?
    private let lock = NSLock()
    private let memo = NSCache<NSString,NSString>()
    private let transient = unsafeBitCast(-1,to: sqlite3_destructor_type.self)
    private init() {
        memo.countLimit = 6500
        if let path = Bundle.main.url(forResource:"FootballNames",withExtension:"sqlite")?.path {
            sqlite3_open_v2(path,&db,SQLITE_OPEN_READONLY,nil)
        }
        if let cache = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first {
            try? FileManager.default.createDirectory(at:cache,withIntermediateDirectories:true)
            if sqlite3_open(cache.appendingPathComponent("football-names-v1.sqlite").path,&learned) == SQLITE_OK {
                sqlite3_exec(learned,"CREATE TABLE IF NOT EXISTS names(kind TEXT,id INTEGER,en TEXT,ar TEXT,ek TEXT,ak TEXT,PRIMARY KEY(kind,id,ek)); CREATE INDEX IF NOT EXISTS ar_key ON names(ak);",nil,nil,nil)
            }
        }
    }
    private func key(_ value: String) -> String {
        let text = value.folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"en_US_POSIX")).decomposedStringWithCompatibilityMapping
        return String(text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && !CharacterSet.nonBaseCharacters.contains($0) }.map(Character.init))
            .replacingOccurrences(of:"ى",with:"ي").replacingOccurrences(of:"ة",with:"ه")
    }
    private func select(_ database: OpaquePointer?, _ sql: String, _ args: [String]) -> String? {
        guard let database else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(database,sql,-1,&stmt,nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        for (i,value) in args.enumerated() { sqlite3_bind_text(stmt,Int32(i+1),value,-1,transient) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let text = sqlite3_column_text(stmt,0) else { return nil }
        return String(cString:text)
    }
    func label(_ kind: FootballKind, _ id: Int?, _ raw: String, language: String) -> String {
        let arabic = raw.range(of:"[ء-ي]",options:.regularExpression) != nil
        if language == "en" && !arabic { return raw }
        if language == "ar" && arabic { return raw }
        let cacheKey = "\(language)|\(kind.rawValue)|\(id ?? 0)|\(raw)" as NSString
        if let hit=memo.object(forKey:cacheKey) { return hit as String }
        let value: String = lock.withLock {
            let k=kind.rawValue, normalized=key(raw)
            let column=language == "ar" ? "ar" : "en"
            let match=arabic ? "ak" : "ek"
            var result: String?
            if let id, id>0 {
                result=select(db,"SELECT \(column) FROM names WHERE kind=? AND id=? AND id>0 LIMIT 1",[k,String(id)])
                if result == nil { result=select(learned,"SELECT \(column) FROM names WHERE kind=? AND id=? AND \(match)=?",[k,String(id),normalized]) }
            }
            if result == nil {
                result=select(db,"SELECT min(\(column)) FROM names WHERE kind=? AND \(match)=? AND id>0 HAVING count(DISTINCT \(column))=1",[k,normalized])
            }
            if result == nil { result=select(db,"SELECT min(\(column)) FROM names WHERE kind=? AND \(match)=? HAVING count(DISTINCT \(column))=1",[k,normalized]) }
            let spelled=result ?? (arabic ? raw.applyingTransform(.toLatin,reverse:false) ?? raw : Self.transcribe(raw))
            if let id, id>0, !arabic, language=="ar" {
                _=select(learned,"INSERT OR IGNORE INTO names VALUES(?,?,?,?,?,?)",[k,String(id),raw,spelled,normalized,key(spelled)])
            }
            return spelled
        }
        memo.setObject(value as NSString,forKey:cacheKey)
        return value
    }
    func englishQuery(_ raw: String) -> String? {
        guard raw.range(of:"[ء-ي]",options:.regularExpression) != nil else { return nil }
        return lock.withLock {
            let sql="SELECT min(en) FROM names WHERE ak=? HAVING count(DISTINCT ek)=1"
            let k = key(raw)
            return select(db,"SELECT min(en) FROM names WHERE ak=? AND id>0 HAVING count(DISTINCT ek)=1",[k]) ?? select(learned,sql,[k]) ?? select(db,sql,[k])
        }
    }
    func players(_ raw: String) -> [SearchResponse.P] {
        let k = key(raw)
        guard k.count >= 3 else { return [] }
        let column = raw.range(of:"[ء-ي]",options:.regularExpression) == nil ? "ek" : "ak"
        return lock.withLock {
            var rows: [SearchResponse.P] = []
            var seen = Set<Int>()
            for database in [learned,db] {
                guard let database else { continue }
                var statement: OpaquePointer?
                let sql = "SELECT id,en FROM names WHERE kind='player' AND id>0 AND instr(\(column),?)>0 ORDER BY (\(column)=?) DESC, (instr(\(column),?)=1) DESC,length(\(column)),id LIMIT 25"
                guard sqlite3_prepare_v2(database,sql,-1,&statement,nil) == SQLITE_OK else { continue }
                defer { sqlite3_finalize(statement) }
                for index in 1...3 { sqlite3_bind_text(statement,Int32(index),k,-1,transient) }
                while sqlite3_step(statement) == SQLITE_ROW {
                    let id=Int(sqlite3_column_int64(statement,0))
                    if seen.insert(id).inserted, let text=sqlite3_column_text(statement,1) {
                        rows.append(.init(id:id,name:String(cString:text)))
                    }
                }
            }
            return Array(rows.prefix(25))
        }
    }
    private static let words: [String:String] = [
        "mohamed":"محمد","mohammed":"محمد","ahmed":"أحمد","abdullah":"عبدالله","ali":"علي","al":"ال","el":"ال","bin":"بن","van":"فان","de":"دي","di":"دي","san":"سان","saint":"سان","fc":"إف سي","cf":"سي إف","united":"يونايتد","city":"سيتي","town":"تاون","sporting":"سبورتينغ","stadium":"ملعب","arena":"أرينا","league":"دوري","cup":"كأس","championship":"بطولة","super":"سوبر","premier":"الممتاز","national":"الوطني","international":"الدولي","women":"السيدات","women's":"السيدات","men":"الرجال","youth":"الشباب","world":"العالم","ii":"الرديف","qualifiers":"التصفيات","playoffs":"الملحق","friendly":"ودية","friendlies":"وديات","division":"الدرجة","first":"الأولى","second":"الثانية","professional":"المحترفين","champions":"الأبطال","uefa":"الاتحاد الأوروبي","afc":"الاتحاد الآسيوي","fifa":"فيفا","uefa euro":"أمم أوروبا","group":"المجموعة","stage":"مرحلة","round":"الجولة","football":"كرة القدم","reserve":"الرديف","reserves":"الرديف","liga":"ليغا","u19":"تحت 19","u21":"تحت 21"]
    private static let sounds:[(String,String)] = [
        ("sch","ش"),("tch","تش"),("sh","ش"),("ph","ف"),("kh","خ"),("gh","غ"),("ch","تش"),("th","ث"),("zh","ج"),("ck","ك"),("qu","ك"),("ou","و"),("oo","و"),("ee","ي"),("ie","ي"),("ei","اي"),("ay","اي"),("ai","اي"),("ng","نغ"),("ll","ل"),("ss","س"),("tt","ت"),("nn","ن"),("a","ا"),("b","ب"),("c","ك"),("d","د"),("e","ي"),("f","ف"),("g","غ"),("h","ه"),("i","ي"),("j","ج"),("k","ك"),("l","ل"),("m","م"),("n","ن"),("o","و"),("p","ب"),("q","ق"),("r","ر"),("s","س"),("t","ت"),("u","و"),("v","ف"),("w","و"),("x","كس"),("y","ي"),("z","ز")]
    private static func transcribe(_ original: String) -> String {
        let latin=(original.applyingTransform(.toLatin,reverse:false) ?? original)
            .folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"en_US_POSIX"))
        var output="", token=""
        func appendWord() {
            if let known=words[token] { output += known }
            else {
                var piece=token[...]
                while !piece.isEmpty {
                    if let rule=sounds.first(where:{piece.hasPrefix($0.0)}) { output+=rule.1; piece=piece.dropFirst(rule.0.count) }
                    else { output.append(piece.removeFirst()) }
                }
            }
            token=""
        }
        for char in latin { if char.isLetter || char.isNumber { token.append(char) } else { appendWord(); output.append(char) } }
        appendWord()
        return output
    }
}
extension Prediction.PTeam { var label: String { FootballNames.label(.club,id,name) } }
extension TeamRef { var label: String { FootballNames.label(.club,id,name) } }
extension LeagueRef { var label: String { FootballNames.label(.league,id,name) } }
extension LineupPlayer.P { var label: String { FootballNames.label(.player,id,name) } }
extension TopPlayer { var label: String { FootballNames.label(.player,id,name) } }
extension SquadPlayer { var label: String { FootballNames.label(.player,id,name) } }
extension TeamInfo { var label: String { FootballNames.label(.club,id,name) } }
extension NamedRef {
    func label(_ kind: FootballKind = .player) -> String? { name.map { FootballNames.label(kind,id,$0) } }
}
extension LooseRef {
    func label(_ kind: FootballKind) -> String? { name.map { FootballNames.label(kind,id,$0) } }
}

extension FixtureStatus {
    var label: String {
        let states: [String:(String,String)] = [
            "TBD":("موعد غير محدد","Time to be confirmed"),"NS":("لم تبدأ","Not started"),
            "1H":("الشوط الأول","First half"),"HT":("استراحة","Half-time"),"2H":("الشوط الثاني","Second half"),
            "ET":("وقت إضافي","Extra time"),"BT":("استراحة","Break"),"P":("ركلات الترجيح","Penalty shootout"),
            "SUSP":("معلّقة","Suspended"),"INT":("متوقفة","Interrupted"),"FT":("انتهت","Full-time"),
            "AET":("انتهت بعد وقت إضافي","After extra time"),"PEN":("انتهت بركلات الترجيح","After penalties"),
            "PST":("مؤجلة","Postponed"),"CANC":("ملغاة","Cancelled"),"ABD":("أُوقفت المباراة","Abandoned"),
            "AWD":("حُسمت إدارياً","Awarded"),"WO":("انسحاب","Walkover"),"LIVE":("مباشر","Live")]
        guard let state=states[short] else { return FootballTerm.value(long ?? short) }
        return L.lang == "en" ? state.1 : state.0
    }
}
enum FootballTerm {
    static let translations = [
        "Free transfer":"انتقال حر","Free":"انتقال حر","Loan":"إعارة","Transfer":"انتقال","Permanent transfer":"انتقال دائم","End of loan":"نهاية الإعارة","Return from loan":"عودة من الإعارة",
        "Right":"اليمنى","Left":"اليسرى","Both":"كلتا القدمين","Goalkeeper":"حارس مرمى","Defender":"مدافع","Midfielder":"وسط","Forward":"مهاجم","Attacker":"مهاجم",
        "Yellow Card":"بطاقة صفراء","Red Card":"بطاقة حمراء","Own Goal":"هدف عكسي","Normal Goal":"هدف","Missed Penalty":"ركلة جزاء ضائعة","Second Yellow card":"البطاقة الصفراء الثانية","Penalty":"ركلة جزاء","Substitution":"تبديل",
        "Unknown":"غير محدد","Goal":"هدف","Injury":"إصابة","Muscle injury":"إصابة عضلية","Knee injury":"إصابة في الركبة","Hamstring injury":"إصابة في العضلة الخلفية",
        "English Premier League":"الدوري الإنجليزي الممتاز","DFB · Senior national team":"DFB · المنتخب الأول","Regular Season":"الموسم العادي",
        "Group Stage":"دور المجموعات","Round of 16":"دور الـ16","Quarter-finals":"ربع النهائي","Semi-finals":"نصف النهائي","Final":"النهائي",
        "Total shots":"إجمالي التسديدات","Shots on target":"تسديدات على المرمى","Total passes":"إجمالي التمريرات","Pass accuracy":"دقة التمرير","Fouls committed":"الأخطاء المرتكبة","Corner kicks":"الركنيات"]
    static func value(_ raw: String) -> String {
        let en = L.lang == "en"
        if en && (raw == "هدف" || raw == "Normal Goal") { return "Goal" }
        if let match=translations.first(where: { $0.key.caseInsensitiveCompare(raw) == .orderedSame || $0.value == raw }) { return en ? match.key : match.value }
        if let dash=raw.range(of:" - "),translations.keys.contains(String(raw[..<dash.lowerBound])) {
            return value(String(raw[..<dash.lowerBound])) + " · " + String(raw[dash.upperBound...])
        }
        return L.s(raw)
    }
}
