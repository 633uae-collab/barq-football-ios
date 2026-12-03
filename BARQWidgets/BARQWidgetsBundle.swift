import WidgetKit
import SwiftUI
import ActivityKit

@main
struct BARQWidgetsBundle: WidgetBundle {
    var body: some Widget { MatchLiveActivity() }
}

private extension ActivityViewContext<MatchActivityAttributes> {
    var english: Bool { UserDefaults(suiteName:"group.ae.barq.football")?.string(forKey:"lang") == "en" }
    var labels: MatchActivityAttributes.Labels {
        attributes.names?[english ? "en":"ar"] ?? .init(home:attributes.homeName,away:attributes.awayName,league:attributes.league)
    }
    var homeShort: String { String(labels.home.filter { !$0.isWhitespace }.prefix(3)).uppercased() }
    var awayShort: String { String(labels.away.filter { !$0.isWhitespace }.prefix(3)).uppercased() }
    var phase: String {
        switch state.status {
        case "FT","AET","PEN": return english ? "Full-time":"انتهت"
        case "HT","BT": return english ? "Break":"استراحة"
        case "INT","SUSP": return english ? "Suspended":"متوقفة"
        default: return "\(state.minute)′"
        }
    }
}

struct MatchLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MatchActivityAttributes.self) { context in
            LockScreenView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.55))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: "barq://match/\(context.attributes.fixtureId)"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.homeShort).font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.awayShort).font(.headline)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text("\(context.state.homeGoals) - \(context.state.awayGoals)")
                        .font(.title2.bold()).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 4) {
                        Text("FOTIQ").font(.caption2.weight(.heavy)).foregroundStyle(Color("BrandGreen"))
                        Label(context.phase, systemImage: "dot.radiowaves.left.and.right")
                            .font(.caption).foregroundStyle(.red)
                        if let ev = context.state.lastEvent { Text(ev).font(.caption2).lineLimit(1) }
                        if let ins = context.state.insight {
                            Label(ins, systemImage: "brain.head.profile").font(.caption2).lineLimit(2)
                        }
                    }
                }
            } compactLeading: {
                Text("\(context.homeShort) \(context.state.homeGoals)").font(.caption.bold()).monospacedDigit()
            } compactTrailing: {
                Text("\(context.state.awayGoals) \(context.awayShort)").font(.caption.bold()).monospacedDigit()
            } minimal: {
                Text("\(context.state.homeGoals)-\(context.state.awayGoals)").font(.caption2.bold()).monospacedDigit().foregroundStyle(Color("BrandGreen"))
            }
            .widgetURL(URL(string: "barq://match/\(context.attributes.fixtureId)"))
        }
    }
}

struct LockScreenView: View {
    let context: ActivityViewContext<MatchActivityAttributes>
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("FOTIQ").font(.caption.weight(.heavy)).foregroundStyle(Color("BrandGreen"))
                Text(context.labels.league).font(.caption).lineLimit(1)
                Spacer()
                Label(context.phase, systemImage: "circle.fill")
                    .font(.caption.bold()).foregroundStyle(context.state.status == "FT" ? .secondary : Color.red)
            }
            HStack {
                Text(context.labels.home).font(.headline).lineLimit(1).frame(maxWidth: .infinity)
                Text("\(context.state.homeGoals) - \(context.state.awayGoals)").font(.title.bold()).monospacedDigit()
                Text(context.labels.away).font(.headline).lineLimit(1).frame(maxWidth: .infinity)
            }
            if let ins = context.state.insight {
                Label(ins, systemImage: "brain.head.profile").font(.caption).lineLimit(2)
            }
        }
        .padding()
        .environment(\.layoutDirection, context.english ? .leftToRight : .rightToLeft)
    }
}
