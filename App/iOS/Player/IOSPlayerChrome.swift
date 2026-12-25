#if os(iOS)
import AVFoundation
import AVKit
import SwiftUI
import UIKit
import DokiUI

enum IOSGlassMenuStyle {
    case embeddedIcon
    case embeddedText
    case standalonePill
}

@MainActor @Observable
final class IOSPlayerOrientation {
    private static weak var lockedWindow: UIWindow?
    private static weak var owner: IOSPlayerOrientation?
    private static var mask: UIInterfaceOrientationMask = .allButUpsideDown
    private weak var controller: UIViewController?
    private(set) var isOpening = true
    private var hasRequestedDismissal = false
    private var openingTimeout: Task<Void, Never>?
    private var browsingOrientation: UIInterfaceOrientation = .portrait
    private var restoring: (() -> Void)?
    private var restoreTimeout: Task<Void, Never>?
    private var requestID = UUID()

    var screen: UIScreen? { controller?.view.window?.windowScene?.screen }

    static func supportedOrientations(for window: UIWindow?) -> UIInterfaceOrientationMask {
        guard owner != nil, let window, window === lockedWindow else { return .allButUpsideDown }
        return mask
    }

    static func release() {
        owner = nil
        lockedWindow = nil
        mask = .allButUpsideDown
    }

    func begin(in controller: UIViewController) {
        guard self.controller == nil, !hasRequestedDismissal,
              let window = controller.view.window, let scene = window.windowScene else { return }
        self.controller = controller
        let current = scene.effectiveGeometry.interfaceOrientation
        browsingOrientation = current.isLandscape ? current : .portrait
        Self.owner = self
        Self.lockedWindow = window
        if current.isLandscape {
            Self.mask = .landscape
            finishOpening()
        } else {
            set(landscape: true)
            openingTimeout = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                self?.finishOpening()
            }
        }
    }

    func set(landscape: Bool) {
        guard restoring == nil else { return }
        let requested: UIInterfaceOrientationMask = landscape ? .landscapeRight : .portrait
        request(requested, supported: landscape ? .landscape : .portrait)
    }

    func restoreBeforeDismissal(_ completion: @escaping () -> Void) {
        hasRequestedDismissal = true
        finishOpening()
        guard let scene = controller?.view.window?.windowScene else {
            completion()
            return
        }
        let requested: UIInterfaceOrientationMask = switch browsingOrientation {
        case .landscapeLeft: .landscapeLeft
        case .landscapeRight: .landscapeRight
        default: .portrait
        }
        restoring = completion
        request(requested, supported: requested)
        if scene.effectiveGeometry.interfaceOrientation == browsingOrientation,
           controller?.transitionCoordinator == nil {
            finishRestoring()
            return
        }

        // A scene can decline rotation or detach while the cover is closing.
        restoreTimeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.finishRestoring()
        }
    }

    func didTransition() {
        guard let direction = controller?.view.window?.windowScene?.effectiveGeometry.interfaceOrientation else { return }
        if direction.isLandscape { finishOpening() }
        if direction == browsingOrientation { finishRestoring() }
    }

    private func request(_ requested: UIInterfaceOrientationMask, supported: UIInterfaceOrientationMask) {
        guard let window = controller?.view.window, let scene = window.windowScene else { return }
        Self.mask = supported
        let id = UUID()
        requestID = id
        var presenter = window.rootViewController
        while let next = presenter?.presentedViewController { presenter = next }
        presenter?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: requested)) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.requestID == id else { return }
                self.finishOpening()
                self.finishRestoring()
            }
        }
    }

    private func finishOpening() {
        guard isOpening else { return }
        openingTimeout?.cancel()
        openingTimeout = nil
        isOpening = false
    }

    private func finishRestoring() {
        guard let completion = restoring else { return }
        restoring = nil
        restoreTimeout?.cancel()
        restoreTimeout = nil
        completion()
    }
}

struct IOSPlayerOrientationHost: UIViewControllerRepresentable {
    let orientation: IOSPlayerOrientation

    func makeUIViewController(context: Context) -> Controller {
        Controller(orientation: orientation)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        let orientation: IOSPlayerOrientation

        init(orientation: IOSPlayerOrientation) {
            self.orientation = orientation
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            orientation.begin(in: self)
        }

        override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                self?.orientation.didTransition()
            }
        }
    }
}

enum IOSPlayerVideoFill: String, CaseIterable, Sendable {
    case fit
    case fill
    case stretch

    var gravity: AVLayerVideoGravity {
        switch self {
        case .fit: .resizeAspect
        case .fill: .resizeAspectFill
        case .stretch: .resize
        }
    }

    var title: String {
        switch self {
        case .fit: "适应屏幕"
        case .fill: "铺满裁剪"
        case .stretch: "拉伸填满"
        }
    }

    var systemImage: String {
        switch self {
        case .fit: "rectangle.center.inset.filled"
        case .fill: "arrow.up.left.and.arrow.down.right"
        case .stretch: "arrow.left.and.right"
        }
    }

    static func resolutionBadge(for size: CGSize) -> String? {
        let shortSide = min(size.width, size.height)
        let longSide = max(size.width, size.height)
        guard shortSide >= 100, longSide >= 100 else { return nil }
        if shortSide >= 2000 || longSide >= 3800 { return "4K" }
        if shortSide >= 1000 { return "1080P" }
        if shortSide >= 700 { return "720P" }
        if shortSide >= 460 { return "480P" }
        return "\(Int(shortSide.rounded()))P"
    }
}

private struct IOSPlayerChromeGroupedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var iosPlayerChromeGrouped: Bool {
        get { self[IOSPlayerChromeGroupedKey.self] }
        set { self[IOSPlayerChromeGroupedKey.self] = newValue }
    }
}

private struct IOSPlayerGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if !reduceTransparency, #available(iOS 26.0, *) {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            content
                .background(Color(white: 0.14, opacity: 0.88), in: shape)
                .overlay {
                    shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.6)
                }
        }
    }
}

extension View {
    func iosPlayerGlassSurface<S: InsettableShape>(
        in shape: S,
        interactive: Bool = false,
        reduceTransparency: Bool
    ) -> some View {
        modifier(
            IOSPlayerGlassSurfaceModifier(
                shape: shape,
                interactive: interactive,
                reduceTransparency: reduceTransparency
            )
        )
    }
}

/// Groups multiple player toolbar controls inside one continuous Liquid Glass capsule,
/// signaling embedded children via `iosPlayerChromeGrouped` so they do not draw loose bubbles.
/// The glass sits behind the row with `interactive: false` so tapping an embedded menu button
/// does not stretch the whole capsule or flash a white bar when the menu opens.
struct IOSPlayerGlassGroup<Content: View>: View {
    var horizontalPadding: CGFloat = 4
    var verticalPadding: CGFloat = 2
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            content()
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .background {
            Capsule()
                .fill(.clear)
                .iosPlayerGlassSurface(in: Capsule(), interactive: false, reduceTransparency: reduceTransparency)
        }
        .environment(\.iosPlayerChromeGrouped, true)
    }
}

struct IOSPlayerCircleButtonStyle: ButtonStyle {
    var size: CGFloat = 40
    @Environment(\.isEnabled) private var enabled
    @Environment(\.iosPlayerChromeGrouped) private var grouped
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background {
                if grouped && configuration.isPressed {
                    Circle().fill(.white.opacity(0.16))
                }
            }
            .modifier(
                OptionalCircleGlassModifier(
                    enabled: !grouped,
                    reduceTransparency: reduceTransparency
                )
            )
            .contentShape(.interaction, Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.38)
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.90 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.68), value: configuration.isPressed)
    }
}

private struct OptionalCircleGlassModifier: ViewModifier {
    let enabled: Bool
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.iosPlayerGlassSurface(in: Circle(), interactive: true, reduceTransparency: reduceTransparency)
        } else {
            content
        }
    }
}

struct IOSPlayerPillButtonStyle: ButtonStyle {
    var height: CGFloat = 34
    var horizontalPadding: CGFloat = 12
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .iosPlayerGlassSurface(in: Capsule(), interactive: true, reduceTransparency: reduceTransparency)
            .contentShape(Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.40)
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.94 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

/// Time + battery status pill embedded inside the landscape top-right glass capsule,
/// where the system status bar is hidden.
struct IOSPlayerStatusBadge: View {
    static let storageKey = "doki.ios.player.showsStatusBadge"
    @State private var battery = IOSPlayerBatteryMonitor()

    var body: some View {
        HStack(spacing: 5) {
            TimelineView(.everyMinute) { context in
                Text(context.date, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
            }
            if let level = battery.level {
                HStack(spacing: 3) {
                    Text(level, format: .percent.precision(.fractionLength(0)))
                    Image(systemName: battery.symbol)
                        .foregroundStyle(level <= 0.2 && !battery.charging ? .red : .white)
                }
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(.white.opacity(0.90))
        .lineLimit(1)
        .fixedSize()
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 40)
        .onAppear { battery.start() }
        .onDisappear { battery.stop() }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ios-player-status-badge")
    }
}

@MainActor
@Observable
final class IOSPlayerBatteryMonitor {
    private(set) var level: Double?
    private(set) var charging = false
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var enabledMonitoring = false

    var symbol: String {
        guard let level else { return "battery.100percent" }
        if charging { return "battery.100percent.bolt" }
        if level >= 0.875 { return "battery.100percent" }
        if level >= 0.625 { return "battery.75percent" }
        if level >= 0.375 { return "battery.50percent" }
        if level >= 0.125 { return "battery.25percent" }
        return "battery.0percent"
    }

    func start() {
        guard observers.isEmpty else { return }
        let device = UIDevice.current
        if !device.isBatteryMonitoringEnabled {
            device.isBatteryMonitoringEnabled = true
            enabledMonitoring = true
        }
        read()
        for name in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: device, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.read()
                }
            }
            observers.append(observer)
        }
    }

    func stop() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        if enabledMonitoring {
            UIDevice.current.isBatteryMonitoringEnabled = false
            enabledMonitoring = false
        }
    }

    private func read() {
        let raw = Double(UIDevice.current.batteryLevel)
        level = raw >= 0 ? min(1, max(0, raw)) : nil
        let state = UIDevice.current.batteryState
        charging = state == .charging || state == .full
    }
}

final class HoldAwareMenuButton: UIButton {
    var onMenuVisibilityChanged: ((ObjectIdentifier, Bool) -> Void)?
    var isMenuVisible: Bool { presentation != nil }
    private var presentation: UUID?
    private var isDismissing = false
    private var latestMenu: UIMenu?
    private var revision: Int?
    private var lastVisibleUpdateAt: Date = .distantPast
    private var deferredMenu: (menu: UIMenu, revision: Int)?
    private var deferredUpdateTask: Task<Void, Never>?

    deinit {
        deferredUpdateTask?.cancel()
    }

    func updateMenu(_ latest: UIMenu, revision: Int) {
        latestMenu = latest
        if !isMenuVisible {
            deferredUpdateTask?.cancel()
            deferredUpdateTask = nil
            deferredMenu = nil
            menu = latest
            self.revision = revision
        } else if !isDismissing, self.revision != revision {
            let now = Date()
            let elapsed = now.timeIntervalSince(lastVisibleUpdateAt)
            let interval = PlayerMenuPresenter.sourceUpdateCoalesceInterval
            let shouldCoalesce = (title(for: .normal) == "换源") && elapsed < interval
            if shouldCoalesce {
                deferredMenu = (latest, revision)
                if deferredUpdateTask == nil {
                    let delay = max(0.01, interval - elapsed)
                    deferredUpdateTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(delay))
                        guard let self, !Task.isCancelled else { return }
                        self.flushDeferredMenuUpdate()
                    }
                }
            } else {
                applyVisibleMenu(latest, revision: revision)
            }
        } else {
            self.revision = revision
        }
    }

    private func flushDeferredMenuUpdate() {
        deferredUpdateTask = nil
        guard let pending = deferredMenu else { return }
        deferredMenu = nil
        guard isMenuVisible, !isDismissing, self.revision != pending.revision else { return }
        applyVisibleMenu(pending.menu, revision: pending.revision)
    }

    private func applyVisibleMenu(_ latest: UIMenu, revision: Int) {
        deferredUpdateTask?.cancel()
        deferredUpdateTask = nil
        deferredMenu = nil
        self.revision = revision
        lastVisibleUpdateAt = Date()
        contextMenuInteraction?.updateVisibleMenu {
            PlayerMenuPresenter.refreshedMenu($0, from: latest)
        }
    }

    func detachMenu() {
        deferredUpdateTask?.cancel()
        deferredUpdateTask = nil
        deferredMenu = nil
        let callback = onMenuVisibilityChanged
        let identity = ObjectIdentifier(self)
        onMenuVisibilityChanged = nil
        guard isMenuVisible else { return }
        presentation = nil
        Task { @MainActor in callback?(identity, false) }
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        presentation = UUID()
        isDismissing = false
        lastVisibleUpdateAt = Date()
        onMenuVisibilityChanged?(ObjectIdentifier(self), true)
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        let endingPresentation = presentation
        isDismissing = true
        deferredUpdateTask?.cancel()
        deferredUpdateTask = nil
        deferredMenu = nil
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        if let animator {
            animator.addCompletion { [weak self] in
                Task { @MainActor in self?.finishMenu(endingPresentation) }
            }
        } else {
            finishMenu(endingPresentation)
        }
    }

    private func finishMenu(_ endingPresentation: UUID?) {
        guard let endingPresentation, endingPresentation == presentation else { return }
        deferredUpdateTask?.cancel()
        deferredUpdateTask = nil
        deferredMenu = nil
        presentation = nil
        isDismissing = false
        menu = latestMenu
        onMenuVisibilityChanged?(ObjectIdentifier(self), false)
    }
}

/// Compact UIButton.menu host (ADR-155): supports embedded icon inside a Liquid Glass bar group
/// or a standalone glass pill, updating visible menus in-place via `updateVisibleMenu`.
struct IOSGlassMenuButton: UIViewRepresentable {
    let title: String
    let systemImage: String
    let menu: UIMenu
    // Only menu-driven changes should refresh an open popup.
    var revision: Int = 0
    var style: IOSGlassMenuStyle = .standalonePill
    var iconSize: CGFloat = 40
    var accessibilityLabelText: String? = nil
    var accessibilityID: String? = nil
    var reduceTransparency: Bool = false
    var onMenuVisibilityChanged: ((ObjectIdentifier, Bool) -> Void)? = nil

    func makeUIView(context: Context) -> HoldAwareMenuButton {
        let button = HoldAwareMenuButton(configuration: makeConfiguration())
        button.overrideUserInterfaceStyle = .dark
        button.showsMenuAsPrimaryAction = true
        button.changesSelectionAsPrimaryAction = false
        button.preferredMenuElementOrder = .fixed
        button.onMenuVisibilityChanged = onMenuVisibilityChanged
        button.updateMenu(menu, revision: revision)
        button.setContentHuggingPriority(.required, for: .vertical)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .vertical)
        applyAccessibility(to: button)
        return button
    }

    func updateUIView(_ button: HoldAwareMenuButton, context: Context) {
        button.onMenuVisibilityChanged = onMenuVisibilityChanged
        button.updateMenu(menu, revision: revision)
        guard !button.isMenuVisible else { return }
        let configuration = makeConfiguration()
        if button.configuration != configuration { button.configuration = configuration }
        applyAccessibility(to: button)
    }

    static func dismantleUIView(_ uiView: HoldAwareMenuButton, coordinator: ()) {
        uiView.detachMenu()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: HoldAwareMenuButton, context: Context) -> CGSize {
        switch style {
        case .embeddedIcon:
            return CGSize(width: iconSize, height: iconSize)
        case .embeddedText:
            let measured = uiView.sizeThatFits(CGSize(width: 120, height: 34))
            return CGSize(width: max(42, ceil(measured.width)), height: 34)
        case .standalonePill:
            let measured = uiView.sizeThatFits(CGSize(width: 400, height: 38))
            return CGSize(width: max(84, ceil(measured.width)), height: 38)
        }
    }

    private func applyAccessibility(to button: HoldAwareMenuButton) {
        button.isAccessibilityElement = true
        button.accessibilityLabel = accessibilityLabelText ?? title
        if let accessibilityID {
            button.accessibilityIdentifier = accessibilityID
        }
    }

    private func makeConfiguration() -> UIButton.Configuration {
        switch style {
        case .embeddedIcon:
            var config = UIButton.Configuration.plain()
            let sym = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            config.image = UIImage(systemName: systemImage, withConfiguration: sym)
            config.baseForegroundColor = .white
            config.contentInsets = .zero
            return config
        case .embeddedText:
            var config = UIButton.Configuration.plain()
            config.title = title
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold)
                return out
            }
            config.baseForegroundColor = .white
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 9, bottom: 0, trailing: 9)
            return config
        case .standalonePill:
            var config: UIButton.Configuration
            if reduceTransparency {
                config = .filled()
                config.baseBackgroundColor = UIColor(white: 0.16, alpha: 0.90)
                config.background.strokeColor = UIColor.white.withAlphaComponent(0.18)
                config.background.strokeWidth = 0.6
            } else {
                config = .glass()
            }
            let sym = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            config.image = UIImage(systemName: systemImage, withConfiguration: sym)
            config.title = title
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
                return out
            }
            config.baseForegroundColor = .white
            config.buttonSize = .small
            config.cornerStyle = .capsule
            config.imagePadding = 5
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            return config
        }
    }
}

/// Native AirPlay button matching the visual weight and size of adjacent SF Symbol toolbar icons.
/// Keeps a real `AVRoutePickerView` (alpha 0.02) underneath to trigger the system route picker,
/// with a non-interactive `airplay.video` image centered above it.
struct IOSAirPlayButton: UIViewRepresentable {
    var iconSize: CGFloat = 40

    func makeUIView(context: Context) -> IOSAirPlayMarkView {
        IOSAirPlayMarkView()
    }

    func updateUIView(_ uiView: IOSAirPlayMarkView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: IOSAirPlayMarkView, context: Context) -> CGSize {
        CGSize(width: iconSize, height: iconSize)
    }
}

final class IOSAirPlayMarkView: UIView {
    private let picker = AVRoutePickerView()
    private let mark = UIImageView()
    private let pressed = UIView()
    private weak var pickerButton: UIButton?

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark

        pressed.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        pressed.alpha = 0
        pressed.isUserInteractionEnabled = false
        addSubview(pressed)

        picker.tintColor = .white
        picker.activeTintColor = .white
        picker.prioritizesVideoDevices = true
        picker.alpha = 0.02
        addSubview(picker)

        let sym = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        mark.image = UIImage(systemName: "airplay.video", withConfiguration: sym)
        mark.tintColor = .white
        mark.contentMode = .center
        mark.isUserInteractionEnabled = false
        addSubview(mark)

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "隔空播放"
        accessibilityIdentifier = "ios-player-airplay"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        pressed.frame = bounds
        pressed.layer.cornerRadius = min(bounds.width, bounds.height) / 2
        picker.frame = bounds
        mark.frame = bounds

        guard pickerButton == nil else { return }
        func findButton(in view: UIView) -> UIButton? {
            view as? UIButton ?? view.subviews.lazy.compactMap(findButton).first
        }
        guard let found = findButton(in: picker) else { return }
        pickerButton = found
        found.addTarget(self, action: #selector(handleTouchDown), for: [.touchDown, .touchDragEnter])
        found.addTarget(self, action: #selector(handleTouchUp), for: [.touchUpInside, .touchUpOutside, .touchDragExit, .touchCancel])
    }

    @objc private func handleTouchDown() {
        pressed.alpha = 1
        mark.alpha = 0.72
    }

    @objc private func handleTouchUp() {
        pressed.alpha = 0
        mark.alpha = 1
    }

    override func accessibilityActivate() -> Bool {
        if let pickerButton {
            pickerButton.sendActions(for: .touchUpInside)
            return true
        }
        for subview in picker.subviews {
            if let button = subview as? UIButton {
                button.sendActions(for: .touchUpInside)
                return true
            }
        }
        return false
    }
}
#endif
