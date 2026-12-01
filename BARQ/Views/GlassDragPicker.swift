import SwiftUI

struct GlassDragChoice<ID: Hashable>: Identifiable {
    let id: ID
    let title: LocalizedStringKey
    var symbol: String?
    var marked = false
}

/// A compact row of detents. Moving a finger previews a choice, lifting it commits once.
struct GlassDragPicker<ID: Hashable>: View {
    let choices: [GlassDragChoice<ID>]
    @Binding var selection: ID
    let identifier: String
    var calendarAction: (() -> Void)?

    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 102
    @ScaledMetric(relativeTo: .caption) private var barHeight: CGFloat = 34
    @Namespace private var trackSpace
    @GestureState private var dragProgress: CGFloat?

    private var selected: Int { choices.firstIndex { $0.id == selection } ?? 0 }
    private var progress: CGFloat { dragProgress ?? CGFloat(selected) }
    private var focused: Int { min(choices.count - 1, max(0, Int(progress.rounded()))) }
    private var spring: Animation? { reduceMotion ? nil : .spring(duration: 0.26, bounce: 0.12) }

    var body: some View {
        if !choices.isEmpty {
            HStack(spacing: 0) {
                GeometryReader { bounds in
                    let slots = GlassDragSlots(width: bounds.size.width, count: choices.count, preferredLabel: labelWidth)
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                            Capsule()
                                .fill(choice.marked ? Color("BrandGreen") : Color.primary.opacity(0.42))
                                .frame(width: 3, height: choice.marked ? 11 : 8)
                                .opacity(Double(min(1, abs(CGFloat(index) - progress))))
                                .position(x: physical(slots.center(index, at: progress), in: bounds.size.width),
                                          y: bounds.size.height / 2)
                                .accessibilityHidden(true)
                        }
                        indicator(choices[focused], width: slots.label)
                            .position(x: physical(slots.indicator(at: progress), in: bounds.size.width),
                                      y: bounds.size.height / 2)
                        ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                            Button { commit(index) } label: {
                                Color.clear
                                    .frame(width: slots.width(index, at: progress), height: bounds.size.height)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(choice.title))
                            .accessibilityIdentifier("\(identifier)-\(choice.id)")
                            .accessibilityAddTraits(choice.id == selection ? .isSelected : [])
                            .position(x: physical(slots.center(index, at: progress), in: bounds.size.width),
                                      y: bounds.size.height / 2)
                        }
                    }
                    .frame(width: bounds.size.width, height: bounds.size.height)
                    .contentShape(Rectangle())
                    .highPriorityGesture(scrub(slots: slots, width: bounds.size.width))
                    .coordinateSpace(name: trackSpace)
                    // Place measured positions in physical space. Text keeps the app's reading direction.
                    .environment(\.layoutDirection, .leftToRight)
                }
                if let calendarAction {
                    Rectangle().fill(.primary.opacity(0.16)).frame(width: 1, height: 15)
                        .accessibilityHidden(true)
                    Button(action: calendarAction) {
                        Image(systemName: "calendar").font(.subheadline.weight(.medium))
                            .foregroundStyle(Color("BrandGreen"))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("التقويم"))
                    .accessibilityIdentifier("\(identifier)-calendar")
                }
            }
            .frame(maxWidth: labelWidth + 16 + CGFloat(choices.count - 1) * 22 + (calendarAction == nil ? 0 : 45))
            .frame(height: max(44, barHeight + 8))
            .background {
                Color.clear.frame(height: barHeight)
                    .glassEffect(.regular, in: .capsule)
                    .scaleEffect(y: !reduceMotion && dragProgress != nil ? 1.07 : 1)
                    .animation(spring, value: dragProgress != nil)
            }
            .sensoryFeedback(.selection, trigger: focused)
            .frame(maxWidth: .infinity)
        }
    }

    private func indicator(_ choice: GlassDragChoice<ID>, width: CGFloat) -> some View {
        HStack(spacing: 4) {
            if let symbol = choice.symbol { Image(systemName: symbol) }
            Text(choice.title)
            if choice.marked { Circle().fill(Color("BrandGreen")).frame(width: 4, height: 4) }
        }
        .environment(\.layoutDirection, direction)
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 4)
        .frame(width: width, height: barHeight - 6)
        .background(.tint.opacity(0.16), in: Capsule())
        .overlay { Capsule().strokeBorder(.primary.opacity(dragProgress == nil ? 0.16 : 0.35), lineWidth: 0.75) }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func physical(_ x: CGFloat, in width: CGFloat) -> CGFloat {
        direction == .rightToLeft ? width - x : x
    }

    private func scrub(slots: GlassDragSlots, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named(trackSpace))
            .updating($dragProgress) { value, preview, _ in
                guard preview != nil || abs(value.translation.width) > abs(value.translation.height) else { return }
                preview = slots.progress(at: physical(value.location.x, in: width), resting: selected)
            }
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                commit(Int(slots.progress(at: physical(value.location.x, in: width), resting: selected).rounded()))
            }
    }

    private func commit(_ index: Int) {
        guard choices.indices.contains(index), choices[index].id != selection else { return }
        withAnimation(spring) { selection = choices[index].id }
    }
}

/// A label occupies one expanded slot. Its extra width transfers continuously between detents.
private struct GlassDragSlots {
    let count: Int
    let inset: CGFloat
    let label: CGFloat
    let pitch: CGFloat

    init(width: CGFloat, count: Int, preferredLabel: CGFloat) {
        self.count = count
        inset = min(8, width / 12)
        let usable = max(0, width - 2 * inset)
        label = count == 1 ? usable : min(preferredLabel, usable * 0.62)
        pitch = count > 1 ? (usable - label) / CGFloat(count - 1) : 0
    }

    func width(_ index: Int, at p: CGFloat) -> CGFloat {
        pitch + (label - pitch) * max(0, 1 - abs(CGFloat(index) - p))
    }

    func center(_ index: Int, at p: CGFloat) -> CGFloat {
        let expandedBefore = min(1, max(0, CGFloat(index) - p))
        return inset + CGFloat(index) * pitch + (label - pitch) * expandedBefore + width(index, at: p) / 2
    }

    func indicator(at p: CGFloat) -> CGFloat { inset + label / 2 + pitch * p }

    // Use the resting marks for hit testing throughout the gesture, even while they move visually.
    func progress(at x: CGFloat, resting: Int) -> CGFloat {
        var previous = center(0, at: CGFloat(resting))
        if x <= previous { return 0 }
        for i in 1..<count {
            let next = center(i, at: CGFloat(resting))
            if x <= next { return CGFloat(i - 1) + (x - previous) / max(1, next - previous) }
            previous = next
        }
        return CGFloat(count - 1)
    }
}
