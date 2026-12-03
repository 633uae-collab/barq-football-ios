import SwiftUI

enum VARDecision: CaseIterable {
    case redCancelled, upgradeCancelled, redConfirmed, penaltyConfirmed, penaltyCancelled, goalCancelled, goalConfirmed, reviewing, unspecified

    init(_ detail: String?) {
        let text = (detail ?? "").lowercased().replacingOccurrences(of: "-", with: " ")
        let words = " " + text.split(whereSeparator: { !$0.isLetter }).joined(separator:" ") + " "
        func contains(_ phrases: [String]) -> Bool { phrases.contains { words.contains(" " + $0 + " ") } }
        let cancelled = contains(["cancelled","canceled","disallowed","overturned","ruled out","not awarded","denied","no penalty","no goal","no red card"])
        let confirmed = contains(["confirmed","awarded","stands","upheld"]) && !contains(["not confirmed","not yet confirmed","not awarded"])
        if text.contains("upgrade") && cancelled { self = .upgradeCancelled }
        else if text.contains("red card") && cancelled { self = .redCancelled }
        else if (text.contains("red card") || text.contains("card upgrade")) && confirmed { self = .redConfirmed }
        else if text.contains("penalty") && cancelled { self = .penaltyCancelled }
        else if text.contains("penalty") && confirmed { self = .penaltyConfirmed }
        else if text.contains("goal") && cancelled { self = .goalCancelled }
        else if text.contains("goal") && confirmed { self = .goalConfirmed }
        else if contains(["in progress","checking","under review","pending","ongoing"]) { self = .reviewing }
        else { self = .unspecified }
    }

    var wording: String {
        switch self {
        case .redCancelled: "إلغاء البطاقة الحمراء"
        case .upgradeCancelled: "إلغاء تحويل البطاقة إلى حمراء"
        case .redConfirmed: "تأكيد البطاقة الحمراء"
        case .penaltyConfirmed: "تأكيد ركلة الجزاء"
        case .penaltyCancelled: "إلغاء ركلة الجزاء"
        case .goalCancelled: "إلغاء الهدف"
        case .goalConfirmed: "تأكيد الهدف"
        case .reviewing: "مراجعة جارية"
        case .unspecified: "مراجعة الحكم"
        }
    }
}

struct VARDecisionMark: View {
    let decision: VARDecision
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            switch decision {
            case .redConfirmed, .redCancelled, .upgradeCancelled:
                ZStack {
                    if decision == .upgradeCancelled {
                        RoundedRectangle(cornerRadius: 2).fill(.yellow).frame(width: 9, height: 14).offset(x: -4, y: -2)
                    }
                    RoundedRectangle(cornerRadius: 2).fill(.red).frame(width: 10, height: 15)
                }.frame(width: 19, height: 20)
            case .goalConfirmed, .goalCancelled, .penaltyConfirmed, .penaltyCancelled:
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "soccerball.inverse").font(.system(size: 17)).foregroundStyle(.primary)
                    if decision == .penaltyConfirmed || decision == .penaltyCancelled {
                        Text(verbatim: "P").font(.system(size: 8, weight: .black)).padding(1)
                            .background(.background, in: .circle).offset(x: 3, y: -4)
                    }
                }.frame(width: 19,height: 20)
            case .reviewing, .unspecified:
                Text(verbatim: "VAR").font(.system(size: 8,weight: .bold)).padding(.horizontal, 2)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(.secondary,lineWidth: 1))
                    .phaseAnimator(decision == .reviewing && !reduceMotion ? [false,true] : [false]) { content,phase in
                        content.opacity(decision == .reviewing && !reduceMotion && phase ? 0.55 : 1)
                    } animation: { _ in .easeInOut(duration:0.85) }
            }
            switch decision {
            case .redConfirmed, .penaltyConfirmed, .goalConfirmed: badge(true)
            case .redCancelled, .upgradeCancelled, .penaltyCancelled, .goalCancelled: badge(false)
            default: EmptyView()
            }
        }.frame(width: 22,height: 22).environment(\.layoutDirection,.leftToRight).accessibilityHidden(true)
    }
    private func badge(_ confirmed: Bool) -> some View {
        Image(systemName: confirmed ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(.system(size: 10, weight: .bold)).symbolRenderingMode(.palette)
            .foregroundStyle(.white, confirmed ? Color.green : Color.red)
            .background(.black,in: .circle).offset(x: 2, y: 2)
    }
}
