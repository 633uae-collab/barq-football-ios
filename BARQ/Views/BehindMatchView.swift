import SwiftUI

struct BehindMatchView: View {
    let detail: MatchDetail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass
    @State private var phase = Phase.rest
    @State private var press = 0
    @State private var expanded = false
    @State private var showLines = false
    @State private var flash = false
    @State private var story: MatchStory?
    @State private var loaded = false

    private enum Phase { case rest, charging, opening, open, closing }
    private var locked: Bool { phase != .rest && phase != .open }
    private var spring: Animation { reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.25, bounce: 0.07) }

    var body: some View {
        GlassEffectContainer(spacing: 5) {
            VStack(spacing: 0) {
                Button {
                    guard !locked else { return }
                    if expanded { phase = .closing }
                    else { press += 1; phase = .charging }
                } label: {
                    HStack(spacing: 7) {
                        glint
                        title
                        glint.scaleEffect(x: -1, y: 1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .overlay(alignment: .trailing) {
                        if expanded {
                            Image(systemName: "xmark").font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary).padding(.horizontal, 13).accessibilityHidden(true)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("وراء المواجهة"))
                .accessibilityValue(expanded ? Text("مفتوح") : Text("مغلق"))
                .accessibilityIdentifier("behind-match-toggle")
                if expanded {
                    Group {
                        if let story { StoryLines(story: story, visible: showLines) }
                        else if loaded {
                            Text("لم تتوفّر بعد تفاصيل موثّقة تكفي لرواية قصة هذه المباراة.")
                                .font(.footnote).foregroundStyle(.secondary)
                                .accessibilityIdentifier("behind-match-empty")
                        } else {
                            ProgressView().controlSize(.small).frame(minHeight: 72).accessibilityLabel("تحميل قصة المباراة")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.bottom, 14)
                    .transition(.opacity)
                }
            }
            .background {
                if flash && !reduceMotion {
                    RadialGradient(colors: [Color.accentColor.opacity(0.20), .clear], center: .center, startRadius: 0, endRadius: 125)
                        .clipShape(.rect(cornerRadius: 20)).allowsHitTesting(false)
                }
            }
            .background {
                Color.clear
                    .frame(width: expanded ? nil : 132, height: expanded ? nil : 24)
                    .glassEffect(expanded ? .regular : .identity, in: .rect(cornerRadius: 20))
                    .glassEffectID("behind-match-glass", in: glass)
                    .allowsHitTesting(false)
            }
        }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.35), trigger: press)
        .task(id: phase) {
            switch phase {
            case .charging:
                if !reduceMotion { do { try await Task.sleep(for: .milliseconds(700)) } catch { return } }
                guard !Task.isCancelled else { return }
                withAnimation(spring) { expanded = true; flash = true }
                phase = .opening
            case .opening:
                if !reduceMotion { do { try await Task.sleep(for: .milliseconds(250)) } catch { return } }
                guard !Task.isCancelled else { return }
                showLines = true
                withAnimation(.easeOut(duration: 0.20)) { flash = false }
                if !reduceMotion { do { try await Task.sleep(for: .milliseconds(350)) } catch { return } }
                if !Task.isCancelled { phase = .open }
            case .closing:
                showLines = false
                if !reduceMotion { do { try await Task.sleep(for: .milliseconds(250)) } catch { return } }
                guard !Task.isCancelled else { return }
                withAnimation(spring) { expanded = false }
                if !reduceMotion { do { try await Task.sleep(for: .milliseconds(250)) } catch { return } }
                if !Task.isCancelled { phase = .rest }
            case .rest, .open: break
            }
        }
        .task(id: StoryRequest(press: press, key: MatchStoryCache.key(detail))) {
            // Warm the fixture while its scoreboard is being read. A quick tap shares the same lookup.
            if press == 0 { do { try await Task.sleep(for: .milliseconds(200)) } catch { return } }
            let result = await MatchStoryCache.shared.story(for: detail)
            guard !Task.isCancelled else { return }
            story = result; loaded = true
        }
        .onDisappear { phase = .rest; expanded = false; flash = false; showLines = false }
    }

    private struct StoryRequest: Equatable { let press: Int; let key: String }

    private var glint: some View {
        Capsule().fill(.linearGradient(colors: [.clear, Color.accentColor.opacity(0.8)], startPoint: .leading, endPoint: .trailing))
            .frame(width: expanded ? 13 : 21, height: 1).accessibilityHidden(true)
    }

    private var title: some View {
        let word = Text("وراء المواجهة").font(.subheadline.weight(.semibold))
        return word.foregroundStyle(.white)
            .keyframeAnimator(initialValue: CGFloat.zero, trigger: press) { content, progress in
                let p = reduceMotion ? CGFloat.zero : progress
                let energy = sin(.pi * p)
                content
                    .overlay {
                        GeometryReader { bounds in
                            let w = bounds.size.width
                            HStack(spacing: 0) {
                                ForEach([-1, 1], id: \.self) { direction in
                                    Rectangle().fill(.linearGradient(colors: [.clear, .green, .clear], startPoint: .leading, endPoint: .trailing))
                                        .frame(width: w * 0.34)
                                        .position(x: w / 4 + CGFloat(direction) * (p - 0.5) * w / 2, y: bounds.size.height / 2)
                                }
                            }
                        }
                        .mask(word).opacity(max(0, Double(energy))).allowsHitTesting(false)
                    }
                    .offset(x: 1.3 * energy * sin(2 * .pi * (2 * p + 4 * p * p)))
                    .scaleEffect(1 + 0.032 * energy)
                    .rotationEffect(.degrees(Double(0.32 * energy * sin(6 * .pi * p))))
            } keyframes: { _ in
                MoveKeyframe(CGFloat.zero)
                LinearKeyframe(CGFloat(1), duration: 0.70)
            }
    }
}

private struct StoryLines: View {
    let story: MatchStory
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mounted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(story.lines.enumerated()), id: \.offset) { index, line in
                Text(verbatim: line)
                    .font(.subheadline).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    .opacity(visible && mounted ? 1 : 0)
                    .offset(y: visible && mounted || reduceMotion ? 0 : 3)
                    .animation(.easeOut(duration: reduceMotion ? 0.12 : 0.14)
                        .delay(reduceMotion ? 0 : Double(visible ? index : 2 - index) * 0.085), value: visible && mounted)
                    .accessibilityIdentifier("behind-match-line-\(index)")
            }
            let date = story.sourceDate.map { $0.formatted(.dateTime.day().month(.abbreviated).year().locale(Fmt.locale)) }
            let credit = [story.source, date].compactMap { $0 }.joined(separator: " · ")
            Group {
                if let url = story.url { Link(destination: url) { Text(verbatim: credit) } }
                else { Text(verbatim: credit) }
            }
            .font(.caption2).foregroundStyle(.secondary).padding(.top, 3)
            .opacity(visible && mounted ? 1 : 0)
            .accessibilityIdentifier("behind-match-source")
        }
        .onAppear { mounted = true }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("behind-match-story")
    }
}
