import SwiftUI
import UIKit

/// The exact original matte-removal result is prepared by XcodeGen, not by
/// a million-pixel Swift loop on the main thread during the first launch frame.
enum TransparentBrandMark {
    static let image: UIImage = {
        let width = 1024, height = 1024
        guard let url = Bundle.main.url(forResource: "PreparedBrandMark", withExtension: "rgba"),
              let pixels = try? Data(contentsOf: url, options: .mappedIfSafe),
              pixels.count == width * height * 4,
              let provider = CGDataProvider(data: pixels as CFData),
              let output = CGImage(width: width, height: height, bitsPerComponent: 8,
                bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return UIImage(named: "SplashMark") ?? UIImage() }
        return UIImage(cgImage: output)
    }()
}

struct BrandMark: View {
    var height: CGFloat = 28
    var body: some View {
        Image(uiImage: TransparentBrandMark.image).resizable().interpolation(.high)
            .frame(width: height * 2, height: height * 2)
            .frame(width: height * 0.90, height: height).clipped()
            .accessibilityLabel("FOTIQ")
    }
}

struct BrandHeading: View {
    var symbol: String? = nil
    var title: LocalizedStringKey? = nil
    var body: some View {
        HStack(spacing: 8) {
            BrandMark()
            if let symbol { Image(systemName: symbol).foregroundStyle(Color.accentColor) }
            if let title { Text(title).font(.headline) }
        }
    }
}

/// The original analyst hero emblem and 14-second rotation, shared by both placements.
/// No repeat-forever animation survives scrolling off screen or backgrounding.
struct AnalystEmblem: View {
    var size: CGFloat = 170
    /// Tab-bar labels are always on screen, while the larger hero should animate
    /// only while its scroll position is visible. Both placements still pause in
    /// the background and for Reduce Motion.
    var alwaysAnimate = false
    var tabSceneIsActive: Bool? = nil
    var tabReduceMotion: Bool? = nil
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var start = Date()
    var body: some View {
        let active = tabSceneIsActive ?? (phase == .active)
        let reduced = tabReduceMotion ?? reduceMotion
        TimelineView(.animation(
            minimumInterval: size <= 32 ? 1.0 / 24 : 1.0 / 30,
            paused: !(alwaysAnimate || visible) || !active || reduced
        )) { context in
            let angle = reduced ? 0 : context.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 14) / 14 * 360
            AnalystEmblemFace(size: size, angle: angle)
        }
        .frame(width: size, height: size)
        .onScrollVisibilityChange(threshold: 0.1) { visible = $0 }
        .onDisappear { visible = false }
        .accessibilityLabel("التحليل المباشر")
    }
}

private struct AnalystEmblemFace: View {
    let size: CGFloat
    let angle: Double
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [.cyan.opacity(0.6), .purple.opacity(0.3), .clear], center: .center, startRadius: 4, endRadius: 90)).frame(width: 170, height: 170).blur(radius: 8)
            Circle().trim(from: 0.04, to: 0.90)
                .stroke(AngularGradient(colors: [.cyan, .purple, .cyan], center: .center),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .frame(width: 140, height: 140)
                .rotationEffect(.degrees(angle))
            Image(systemName: "circle.hexagongrid").resizable().scaledToFit().frame(width: 140).foregroundStyle(.cyan.opacity(0.35)).rotationEffect(.degrees(angle))
            Image(systemName: "soccerball").resizable().scaledToFit().frame(width: 74).foregroundStyle(.white).shadow(color: .cyan, radius: 18)
                .rotation3DEffect(.degrees(angle), axis: (x: 0.3, y: 1, z: 0))
        }.frame(width: 170, height: 170).scaleEffect(size / 170)
            .frame(width: size, height: size)
    }
}

@MainActor enum AnalystTabArtwork {
    static let image: UIImage = {
        let renderer = ImageRenderer(content: AnalystEmblemFace(size: 30, angle: 0))
        renderer.scale = 3
        return (renderer.uiImage ?? UIImage(systemName: "soccerball") ?? UIImage()).withRenderingMode(.alwaysOriginal)
    }()
}

/// Installs a live copy of the exact hero emblem inside the native analyst tab
/// button. iOS 26 snapshots custom `Tab` labels, so putting TimelineView directly
/// in the label produces a static icon. This bridge leaves UITabBar, its Liquid
/// Glass material, dimensions, ordering, text, hit testing and accessibility fully
/// system-owned; it hides only the analyst button's placeholder UIImageView.
struct AnalystTabBarEmblemInstaller: UIViewRepresentable {
    let selection: AppTab
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.onWindowChange = { [weak coordinator = context.coordinator, weak view] in
            guard let view else { return }
            coordinator?.scheduleInstall(from: view)
        }
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        context.coordinator.updateMotion(active: scenePhase == .active, reduced: reduceMotion)
        context.coordinator.refresh(from: uiView, selection: selection)
    }

    static func dismantleUIView(_ uiView: ProbeView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class ProbeView: UIView {
        var onWindowChange: (() -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?()
        }
    }

    @MainActor final class Coordinator {
        private weak var analystButton: UIControl?
        private weak var placeholderImage: UIImageView?
        private var host: UIHostingController<AnyView>?
        private var installTask: Task<Void, Never>?
        private var settleTask: Task<Void, Never>?
        private var lastSelection: AppTab?
        private var active = false
        private var reduced = false

        private func emblem() -> AnyView {
            AnyView(AnalystEmblem(size: 30, alwaysAnimate: true, tabSceneIsActive: active, tabReduceMotion: reduced)
                .accessibilityHidden(true))
        }

        func updateMotion(active: Bool, reduced: Bool) {
            guard self.active != active || self.reduced != reduced else { return }
            self.active = active
            self.reduced = reduced
            host?.rootView = emblem()
        }

        func refresh(from probe: UIView, selection: AppTab) {
            let changed = lastSelection != nil && lastSelection != selection
            lastSelection = selection
            scheduleInstall(from: probe)
            guard changed else { return }
            settleTask?.cancel()
            settleTask = Task { @MainActor [weak self, weak probe] in
                // UIKit can replace the tab button or just its image during a
                // selection transition. Keep the live host if both survive.
                for delay in [150, 400, 700, 1000] {
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                    guard let self, let root = probe?.window else { return }
                    _ = self.install(in: root)
                }
            }
        }

        func scheduleInstall(from probe: UIView) {
            guard let window = probe.window else { stop(); return }
            if let button = analystButton, let image = placeholderImage,
               button.window === window, image.isDescendant(of: button), host?.view.superview === button { return }
            if host != nil { removeInstalledEmblem() }
            guard installTask == nil else { return }
            installTask = Task { @MainActor [weak self, weak probe] in
                // Do not construct a second hosting hierarchy or start its TimelineView
                // while the launch compositor is fading. The system tab bar itself is
                // already laid out; install its animated emblem after launch completes.
                defer { if !Task.isCancelled { self?.installTask = nil } }
                await LaunchGate.wait()
                guard !Task.isCancelled else { return }
                // The system creates UITabBar after the TabView hierarchy appears.
                // This bounded wait runs only at installation, never per animation frame.
                for _ in 0..<30 where !Task.isCancelled {
                    guard let self, let probe, let root = probe.window else { return }
                    if self.install(in: root) { return }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }

        private func install(in root: UIView) -> Bool {
            guard let tabBar = root.firstDescendant(of: UITabBar.self) else { return false }
            let identifiers: Set<String> = ["المحلل", "Analyst", L.s("المحلل")]
            let candidates = tabBar.allDescendants(of: UIControl.self).reversed().filter { control in
                control.isVisible(in: tabBar) &&
                [control.accessibilityLabel, control.accessibilityIdentifier].compactMap { $0 }
                    .contains(where: identifiers.contains)
            }
            let hitButton = candidates.first { control in
                let center = CGPoint(x: control.bounds.midX, y: control.bounds.midY)
                let hit = tabBar.hitTest(control.convert(center, to: tabBar), with: nil)
                return hit === control || hit?.isDescendant(of: control) == true
            }
            guard let button = hitButton ?? candidates.first else { return false }
            let visibleImage = button.allDescendants(of: UIImageView.self).first { image in
                if let overlay = host?.view, image.isDescendant(of: overlay) { return false }
                return image.isVisible(in: button)
            }
            if button === analystButton, let image = placeholderImage,
               image.isDescendant(of: button), image.superview?.isVisible(in: button) == true,
               visibleImage == nil || visibleImage === image,
               let overlay = host?.view, overlay.superview === button {
                image.isHidden = true
                if button.subviews.last !== overlay { button.bringSubviewToFront(overlay) }
                return true
            }
            guard let imageView = visibleImage else { return false }
            if host != nil { detachEmblem() }

            // The visible ring occupies 140/170 of the artwork. At 30 points its
            // visible diameter is ~25 points, matching the native soccerball.
            let controller = UIHostingController(rootView: emblem())
            controller.view.backgroundColor = .clear
            controller.view.isUserInteractionEnabled = false
            controller.view.translatesAutoresizingMaskIntoConstraints = false
            let parent = button.nearestViewController
            parent?.addChild(controller)
            button.addSubview(controller.view)
            NSLayoutConstraint.activate([
                controller.view.widthAnchor.constraint(equalToConstant: 30),
                controller.view.heightAnchor.constraint(equalToConstant: 30),
                controller.view.centerXAnchor.constraint(equalTo: imageView.centerXAnchor),
                controller.view.centerYAnchor.constraint(equalTo: imageView.centerYAnchor)
            ])
            controller.didMove(toParent: parent)
            imageView.isHidden = true

            analystButton = button
            placeholderImage = imageView
            host = controller
            return true
        }

        func stop() {
            settleTask?.cancel()
            settleTask = nil
            removeInstalledEmblem()
        }

        private func removeInstalledEmblem() {
            installTask?.cancel()
            installTask = nil
            detachEmblem()
        }

        private func detachEmblem() {
            host?.willMove(toParent: nil)
            host?.view.removeFromSuperview()
            host?.removeFromParent()
            placeholderImage?.isHidden = false
            host = nil
            analystButton = nil
            placeholderImage = nil
        }
    }
}

private extension UIView {
    func isVisible(in ancestor: UIView) -> Bool {
        guard !bounds.isEmpty, ancestor.bounds.intersects(convert(bounds, to: ancestor)) else { return false }
        var current: UIView? = self
        while let view = current {
            if view.isHidden || view.alpha <= 0.01 { return false }
            if view === ancestor { return true }
            current = view.superview
        }
        return false
    }

    var nearestViewController: UIViewController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }

    func firstDescendant<T: UIView>(of type: T.Type) -> T? {
        if let match = self as? T { return match }
        for child in subviews {
            if let match = child.firstDescendant(of: type) { return match }
        }
        return nil
    }

    func allDescendants<T: UIView>(of type: T.Type) -> [T] {
        var result = self is T ? [self as! T] : []
        for child in subviews { result.append(contentsOf: child.allDescendants(of: type)) }
        return result
    }
}
