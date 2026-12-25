import CoreText
import QuartzCore
import UIKit
import DokiDanmaku
#if os(iOS)
import AVFoundation
#endif

struct PlayerDanmakuOverlayConfiguration {
    let timeline: DanmakuTimeline
    let preferences: DanmakuPreferences
    let reduceMotion: Bool
    let isActive: Bool
    let playbackRate: Double
    let mediaTime: @MainActor () -> Double
}

/// CALayer bitmap host. All placement, collision, seek backfill and pending
/// queue logic lives in `DokiDanmaku.DanmakuScheduler`; this view only measures
/// text, creates/reuses pre-rasterized sprite layers and applies the frame
/// returned by the media clock. A display link supplies the frame cadence,
/// never the time source.
///
/// Glyphs are rendered off the UIKit/CATextLayer async-drawing path into cached
/// CoreText BGRA8 bitmaps (same approach as macOS), avoiding the QuartzCore /
/// CoreText backing-store race that froze playback when seeking or skipping
/// OP/ED while dense danmaku were being replaced.
final class DanmakuOverlayView: UIView {
    private var displayLink: CADisplayLink?
    private var scheduler: DanmakuScheduler?
    private var timeline: DanmakuTimeline?
    private var preferences = DanmakuPreferences()
    private var baseFontSize: CGFloat = 28
    private var reduceMotion = false
    private var playbackRate: Double = 1
    private var isActive = true
    /// Tracks whether AVKit transport chrome is visible on screen.
    private var transportChromeVisible = false
    private var mediaTimeProvider: (@MainActor () -> Double)?

    private var sprites: [String: CALayer] = [:]
    private var renderedItems: [String: DanmakuItem] = [:]
    private var visibleIDs: Set<String> = []
    private var spritePool: [CALayer] = []
    private var lastBounds: CGSize = .zero
    private var styleSignature = ""
    private var cachedStyleSignature = ""
    private var cachedBaseAttributes: [NSAttributedString.Key: Any] = [:]
    private let metricsCache = DanmakuTextMetricsCache()
    private let bitmapCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 400
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    #if os(iOS)
    private let scrollHost = UIView()
    private weak var player: AVPlayer?
    private var timeControlObserver: NSKeyValueObservation?
    private weak var observedItem: AVPlayerItem?
    private var timeJumpObserver: (any NSObjectProtocol)?
    private var isSeeking = false
    private var needsMediaRebase = true
    private var lastScheduledMediaTime: Double?
    private var lastAppliedGeneration: UInt64 = .max
    private var motionClock = IOSDanmakuMotionClock()
    private static let motionAnimationKey = "danmaku-scroll"
    #endif

    /// Exposed for performance tests — uses `.common` so danmaku keeps
    /// advancing while UIKit enters `.tracking` during popup menu scrolling.
    static let displayLinkRunLoopMode: RunLoop.Mode = .common
    var displayLinkRunLoopModeForTesting: RunLoop.Mode { Self.displayLinkRunLoopMode }

    /// Number of currently rendered comment sprites on screen (for unit tests).
    var visibleCommentCountForTesting: Int {
        guard !isHidden, alpha > 0.01 else { return 0 }
        return sprites.values.filter { $0.superlayer != nil && !$0.isHidden && $0.opacity > 0.01 }.count
    }

    /// First visible sprite's left edge in this view's coordinate space (for motion tests).
    var firstVisibleSpriteMinXForTesting: CGFloat? {
        guard !isHidden, alpha > 0.01 else { return nil }
        return sprites.values.first { $0.superlayer != nil && !$0.isHidden && $0.opacity > 0.01 }?.frame.minX
    }

    /// Visible sprites that have a pre-rasterized bitmap attached (for rendering tests).
    var visibleSpriteBitmapCountForTesting: Int {
        guard !isHidden, alpha > 0.01 else { return 0 }
        return sprites.values.filter {
            $0.superlayer != nil && !$0.isHidden && $0.opacity > 0.01 && $0.contents != nil
        }.count
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.masksToBounds = true
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        #if os(iOS)
        scrollHost.isUserInteractionEnabled = false
        scrollHost.backgroundColor = .clear
        scrollHost.frame = bounds
        addSubview(scrollHost)
        NotificationCenter.default.addObserver(
            self, selector: #selector(iosSceneEnteredBackground),
            name: UIScene.didEnterBackgroundNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(iosSceneDidActivate),
            name: UIScene.didActivateNotification, object: nil
        )
        #endif
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func configure(
        timeline: DanmakuTimeline,
        preferences: DanmakuPreferences,
        baseFontSize: CGFloat = 28,
        reduceMotion: Bool,
        isActive: Bool,
        playbackRate: Double,
        mediaTime: @escaping @MainActor () -> Double
    ) {
        let normalized = preferences.normalized()
        let nextStyle = Self.styleSignature(normalized, baseFontSize: baseFontSize)
        let styleChanged = nextStyle != styleSignature
        let unchanged = self.timeline?.instanceID == timeline.instanceID
            && self.preferences == normalized
            && self.baseFontSize == baseFontSize
            && self.reduceMotion == reduceMotion
            && self.playbackRate == playbackRate
            && self.isActive == isActive
            && scheduler?.viewport == bounds.size
        #if !os(iOS)
        if self.playbackRate != playbackRate || self.isActive != isActive {
            clockSmoother.reset()
        }
        #endif
        self.timeline = timeline
        self.preferences = normalized
        self.baseFontSize = baseFontSize
        self.reduceMotion = reduceMotion
        self.playbackRate = playbackRate
        self.isActive = isActive
        self.mediaTimeProvider = mediaTime
        self.styleSignature = nextStyle
        if styleChanged { bitmapCache.removeAllObjects() }

        guard normalized.enabled else {
            stopDisplayLink()
            clearSprites()
            #if os(iOS)
            scheduler = nil
            needsMediaRebase = true
            #endif
            return
        }
        isHidden = false
        guard bounds.width > 0, bounds.height > 0 else {
            // SwiftUI configures before the first layout pass. The usable size
            // arrives in layoutSubviews, which calls configure again.
            return
        }

        #if os(iOS)
        if isSeeking {
            freezeIOSMotion()
            stopDisplayLink()
            return
        }
        if unchanged, scheduler != nil, !needsMediaRebase { return }
        let media = currentMediaTime()
        if needsMediaRebase { scheduler?.invalidatePosition() }
        syncIOSMotion(to: media, force: needsMediaRebase)
        needsMediaRebase = false
        lastScheduledMediaTime = media
        #else
        if unchanged, scheduler != nil, (!isActive || displayLink != nil) {
            return
        }
        let media = currentMediaTime()
        #endif

        if scheduler == nil {
            scheduler = DanmakuScheduler(
                timeline: timeline,
                preferences: normalized,
                viewport: bounds.size,
                reduceMotion: reduceMotion,
                measure: { [metricsCache, weak self] item, preference in
                    metricsCache.metrics(for: item, preferences: preference, baseFontSize: self?.baseFontSize ?? baseFontSize)
                },
                playbackRate: playbackRate
            )
        } else if let frame = scheduler?.configure(
            timeline: timeline,
            preferences: normalized,
            viewport: bounds.size,
            reduceMotion: reduceMotion,
            at: media,
            playbackRate: playbackRate
        ) {
            apply(frame, at: media, updateMotion: true)
            if styleChanged { refreshVisibleSprites() }
            if isActive { startDisplayLinkIfNeeded() } else { stopDisplayLink() }
            return
        }

        if let frame = scheduler?.frame(at: media) {
            apply(frame, at: media, updateMotion: true)
        }
        if styleChanged { refreshVisibleSprites() }
        if isActive { startDisplayLinkIfNeeded() } else { stopDisplayLink() }
    }

    /// Whether AVKit transport chrome (and its UIMenu popups) is on screen.
    var isTransportChromeVisible: Bool { transportChromeVisible }

    /// Records whether AVKit transport chrome is on screen while keeping the
    /// danmaku overlay visible and its media-clock display link active.
    func setTransportChromeVisible(_ visible: Bool) {
        transportChromeVisible = visible
        guard preferences.enabled else { return }
        isHidden = false
        if isActive {
            startDisplayLinkIfNeeded()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        #if os(iOS)
        if window == nil { freezeIOSMotion() }
        #endif
        if window != nil, preferences.enabled, isActive, scheduler != nil {
            startDisplayLinkIfNeeded()
        } else {
            stopDisplayLink()
            if window == nil {
                clearSprites()
                #if os(iOS)
                needsMediaRebase = true
                #endif
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastBounds else { return }
        lastBounds = bounds.size
        #if os(iOS)
        scrollHost.frame = bounds
        #endif
        guard let timeline else { return }
        configure(
            timeline: timeline,
            preferences: preferences,
            baseFontSize: baseFontSize,
            reduceMotion: reduceMotion,
            isActive: isActive,
            playbackRate: playbackRate,
            mediaTime: mediaTimeProvider ?? { 0 }
        )
    }

    private func startDisplayLinkIfNeeded() {
        guard isActive, window != nil, preferences.enabled, scheduler != nil else { return }
        guard displayLink == nil else { return }
        #if os(iOS)
        guard canMoveIOSScroll, player?.timeControlStatus == .playing else { return }
        #endif
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        #if os(iOS)
        // This link admits and retires comments. Core Animation presents their
        // movement independently, including when the main thread misses a tick.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        #else
        // Prefer one update per 60 Hz refresh for moving text. The system can
        // step down with display mode, power or thermal conditions.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        #endif
        // Use `.common` so danmaku keeps moving while UIKit enters `.tracking`
        // during popup focus/scroll movement.
        link.add(to: .main, forMode: Self.displayLinkRunLoopMode)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        #if !os(iOS)
        clockSmoother.reset()
        #endif
    }

    @objc private func step(_ link: CADisplayLink) {
        guard isActive else { return }
        #if os(iOS)
        advanceIOSPlayback()
        #else
        let media = currentMediaTime()
        let smoothed = clockSmoother.advance(
            rawMediaTime: media,
            wallTime: link.targetTimestamp,
            playbackRate: playbackRate,
            active: playbackRate > 0 && preferences.enabled
        )
        if let frame = scheduler?.frame(at: smoothed) { apply(frame, at: smoothed) }
        #endif
    }

    #if !os(iOS)
    private var clockSmoother = MediaClockSmoother()
    #endif

    private func currentMediaTime() -> Double {
        let value = mediaTimeProvider?() ?? 0
        return value.isFinite ? max(0, value) : 0
    }

    #if os(iOS)
    func connect(to player: AVPlayer, isSeeking: Bool) {
        if self.player !== player {
            self.player = player
            timeControlObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.updateIOSPlaybackState()
                }
            }
        }
        if self.isSeeking, !isSeeking { needsMediaRebase = true }
        self.isSeeking = isSeeking
        observeIOSItem()
    }

    func disconnectPlayer() {
        timeControlObserver?.invalidate()
        timeControlObserver = nil
        if let timeJumpObserver { NotificationCenter.default.removeObserver(timeJumpObserver) }
        timeJumpObserver = nil
        observedItem = nil
        player = nil
        stopDisplayLink()
    }

    private func updateIOSPlaybackState() {
        guard window != nil, preferences.enabled, !isSeeking, scheduler != nil else { return }
        advanceIOSPlayback()
        if canMoveIOSScroll, player?.timeControlStatus == .playing {
            startDisplayLinkIfNeeded()
        } else {
            stopDisplayLink()
        }
    }

    private var canMoveIOSScroll: Bool {
        isActive && !isSeeking && isIOSWindowInForeground
    }

    private var isIOSWindowInForeground: Bool {
        guard let window else { return false }
        return window.windowScene?.activationState != .background
    }

    @objc private func iosSceneEnteredBackground(_ note: Notification) {
        guard let scene = window?.windowScene, note.object as? UIWindowScene === scene else { return }
        freezeIOSMotion()
        stopDisplayLink()
        needsMediaRebase = true
    }

    @objc private func iosSceneDidActivate(_ note: Notification) {
        guard let scene = window?.windowScene, note.object as? UIWindowScene === scene else { return }
        updateIOSPlaybackState()
    }

    private func observeIOSItem() {
        let item = player?.currentItem
        guard observedItem !== item || (item == nil && timeJumpObserver != nil) else { return }
        if let timeJumpObserver { NotificationCenter.default.removeObserver(timeJumpObserver) }
        timeJumpObserver = nil
        observedItem = item
        needsMediaRebase = true
        guard let item else { return }
        let itemID = ObjectIdentifier(item)
        timeJumpObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemTimeJumped, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let currentItem = self.player?.currentItem,
                      ObjectIdentifier(currentItem) == itemID else { return }
                self.needsMediaRebase = true
                self.advanceIOSPlayback()
            }
        }
    }

    private func advanceIOSPlayback() {
        guard isIOSWindowInForeground, preferences.enabled, !isSeeking, scheduler != nil else { return }
        observeIOSItem()
        let media = currentMediaTime()
        let rebase = needsMediaRebase
        let wasMoving = motionClock.rate > 0
        syncIOSMotion(to: media, force: rebase)
        let isMoving = motionClock.rate > 0
        let motionChanged = wasMoving != isMoving
        if rebase { scheduler?.invalidatePosition() }
        guard rebase || motionChanged || (isMoving && lastScheduledMediaTime != media) else { return }
        needsMediaRebase = false
        lastScheduledMediaTime = media
        if let frame = scheduler?.frame(at: media) { apply(frame, at: media, updateMotion: motionChanged) }
    }

    private func syncIOSMotion(to media: Double, force: Bool) {
        let rate: Double
        // The full-screen player has its own UIHostingController. Read the
        // real AVPlayer and window state here so the SwiftUI presentation
        // cannot leave a playing overlay frozen with a stale scene phase.
        if canMoveIOSScroll, let player, player.timeControlStatus == .playing {
            rate = player.currentItem?.timebase.map { CMTimebaseGetEffectiveRate($0) } ?? Double(player.rate)
        } else {
            rate = 0
        }
        updateIOSMotion(to: media, rate: rate, at: CACurrentMediaTime(), force: force)
    }

    private func freezeIOSMotion() {
        let now = CACurrentMediaTime()
        if motionClock.rate > 0 {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for sprite in sprites.values where sprite.superlayer === scrollHost.layer {
                if let position = sprite.presentation()?.position { sprite.position = position }
                sprite.removeAnimation(forKey: Self.motionAnimationKey)
            }
            CATransaction.commit()
        }
        updateIOSMotion(to: motionClock.mediaTime(at: now) ?? currentMediaTime(), rate: 0, at: now)
    }

    private func updateIOSMotion(to media: Double, rate: Double, at hostTime: Double, force: Bool = false) {
        guard motionClock.synchronize(mediaTime: media, hostTime: hostTime, rate: rate, force: force) else { return }
        let timingLayer = scrollHost.layer
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        timingLayer.beginTime = layer.convertTime(hostTime, from: nil)
        timingLayer.timeOffset = media
        timingLayer.speed = Float(motionClock.rate)
        CATransaction.commit()
    }

    private func animateIOSScroll(_ sprite: CALayer, placement: DanmakuPlacement, at media: Double) {
        sprite.bounds = CGRect(origin: .zero, size: placement.frame.size)
        guard motionClock.rate > 0 else {
            sprite.position = CGPoint(x: placement.frame.midX, y: placement.frame.midY)
            sprite.removeAnimation(forKey: Self.motionAnimationKey)
            return
        }
        // The animation's local time is the item's media time. Playback rate
        // changes affect the parent once, leaving every trajectory intact.
        let destination = -8 - placement.frame.width / 2
        sprite.position = CGPoint(x: destination, y: placement.frame.midY)
        let animation = CABasicAnimation(keyPath: "position.x")
        animation.fromValue = placement.frame.midX
        animation.toValue = destination
        animation.beginTime = media
        animation.duration = Double((placement.frame.midX - destination) / placement.scrollSpeed)
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.fillMode = .backwards
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        sprite.add(animation, forKey: Self.motionAnimationKey)
    }
    #endif

    private func apply(_ frame: DanmakuFrame, at mediaTime: Double, updateMotion: Bool = false) {
        #if os(iOS)
        let currentGen = scheduler?.activeGeneration ?? 0
        if !updateMotion, !frame.didReset, lastAppliedGeneration == currentGen,
           frame.placements.count == sprites.count {
            return
        }
        lastAppliedGeneration = currentGen
        #endif
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        visibleIDs.removeAll(keepingCapacity: true)
        for placement in frame.placements { visibleIDs.insert(placement.id) }
        for id in Array(sprites.keys) where !visibleIDs.contains(id) {
            recycleSprite(id)
        }

        for placement in frame.placements {
            let existing = sprites[placement.id]
            let sprite: CALayer
            if let existing {
                sprite = existing
                if renderedItems[placement.id] != placement.item {
                    applyBitmap(for: placement.item, size: placement.frame.size, to: sprite)
                    renderedItems[placement.id] = placement.item
                }
            } else {
                sprite = dequeueSprite()
                applyBitmap(for: placement.item, size: placement.frame.size, to: sprite)
                sprites[placement.id] = sprite
                renderedItems[placement.id] = placement.item
                if placement.mode == .scroll {
                    #if os(iOS)
                    scrollHost.layer.addSublayer(sprite)
                    #else
                    // Keep scrolling comments beneath fixed top/bottom comments
                    // without calling `bringSubviewToFront` on every frame.
                    layer.insertSublayer(sprite, at: 0)
                    #endif
                } else {
                    layer.addSublayer(sprite)
                }
            }
            if sprite.opacity != Float(placement.alpha) {
                sprite.opacity = Float(placement.alpha)
            }
            #if os(iOS)
            if placement.mode == .scroll {
                if existing == nil || updateMotion || frame.didReset {
                    animateIOSScroll(sprite, placement: placement, at: mediaTime)
                }
                continue
            }
            #endif
            if sprite.bounds.size != placement.frame.size {
                sprite.bounds = CGRect(origin: .zero, size: placement.frame.size)
            }
            let position = CGPoint(x: placement.frame.midX, y: placement.frame.midY)
            if sprite.position != position { sprite.position = position }
        }
    }

    private func refreshVisibleSprites() {
        bitmapCache.removeAllObjects()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (id, sprite) in sprites {
            guard let item = renderedItems[id], sprite.bounds.width > 0, sprite.bounds.height > 0 else { continue }
            applyBitmap(for: item, size: sprite.bounds.size, to: sprite)
        }
        CATransaction.commit()
    }

    private func clearSprites() {
        for id in Array(sprites.keys) { recycleSprite(id) }
        visibleIDs.removeAll(keepingCapacity: true)
        for sprite in spritePool { sprite.removeFromSuperlayer() }
        spritePool.removeAll()
        #if os(iOS)
        lastAppliedGeneration = .max
        #endif
    }

    private func dequeueSprite() -> CALayer {
        if let sprite = spritePool.popLast() { return sprite }
        let sprite = CALayer()
        sprite.contentsScale = displayScale
        sprite.contentsGravity = .left
        sprite.isOpaque = false
        return sprite
    }

    private func recycleSprite(_ id: String) {
        guard let sprite = sprites.removeValue(forKey: id) else { return }
        renderedItems.removeValue(forKey: id)
        #if os(iOS)
        sprite.removeAnimation(forKey: Self.motionAnimationKey)
        #endif
        sprite.removeFromSuperlayer()
        sprite.contents = nil
        if spritePool.count < 80 { spritePool.append(sprite) }
    }

    private var displayScale: CGFloat {
        if let scale = window?.screen.scale, scale > 0 { return scale }
        if traitCollection.displayScale > 0 { return traitCollection.displayScale }
        return 2
    }

    private func applyBitmap(for item: DanmakuItem, size: CGSize, to sprite: CALayer) {
        let scale = displayScale
        sprite.contentsScale = scale
        let colorKey = preferences.showsColor ? item.colorRGB : 0xFFFFFF
        let cacheKey = "\(styleSignature)|\(Int(scale.rounded()))|\(colorKey)|\(item.text)" as NSString
        if let cached = bitmapCache.object(forKey: cacheKey) {
            sprite.contents = cached
            return
        }
        if let rendered = renderBitmap(for: item, size: size, scale: scale) {
            let cost = rendered.bytesPerRow * rendered.height
            bitmapCache.setObject(rendered, forKey: cacheKey, cost: cost)
            sprite.contents = rendered
        } else {
            sprite.contents = nil
        }
    }

    private func renderBitmap(for item: DanmakuItem, size: CGSize, scale: CGFloat) -> CGImage? {
        let widthPt = max(2, ceil(size.width))
        let heightPt = max(2, ceil(size.height))
        let pxW = max(1, Int(ceil(widthPt * scale)))
        let pxH = max(1, Int(ceil(heightPt * scale)))
        let attr = attributedString(for: item, preferences: preferences)
        let line = CTLineCreateWithAttributedString(attr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }

        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(false)
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 1.5, color: UIColor.black.withAlphaComponent(0.92).cgColor)
        // Vertically center the glyph run inside `heightPt` in CoreGraphics bottom-up coordinates.
        let textHeight = ascent + descent
        let baselineY = max(descent + 1, (heightPt - textHeight) * 0.5 + descent)
        ctx.textPosition = CGPoint(x: 2, y: baselineY)
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }

    private func baseAttributes(for preferences: DanmakuPreferences, baseFontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        let signature = Self.styleSignature(preferences, baseFontSize: baseFontSize)
        if signature == cachedStyleSignature, !cachedBaseAttributes.isEmpty {
            return cachedBaseAttributes
        }
        let fontSize = baseFontSize * preferences.fontScale
        let uiFont = UIFont.systemFont(ofSize: fontSize, weight: danmakuFontWeight(preferences.fontWeight))
        let ctFont = CTFontCreateWithName(uiFont.fontName as CFString, fontSize, nil)
        let stroke = CGFloat(preferences.strokeWidth)
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): ctFont
        ]
        if stroke > 0 {
            attributes[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = UIColor.black.cgColor
            attributes[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = -(stroke / fontSize) * 100
        }
        cachedStyleSignature = signature
        cachedBaseAttributes = attributes
        return attributes
    }

    private func attributedString(for item: DanmakuItem, preferences: DanmakuPreferences) -> NSAttributedString {
        var attributes = baseAttributes(for: preferences, baseFontSize: baseFontSize)
        let color = preferences.showsColor ? Self.readableColor(item.colorRGB) : UIColor.white
        attributes[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = color.cgColor
        return NSAttributedString(string: item.text, attributes: attributes)
    }

    private static func styleSignature(_ preferences: DanmakuPreferences, baseFontSize: CGFloat) -> String {
        [
            String(format: "%.2f", baseFontSize),
            String(format: "%.3f", preferences.fontScale),
            String(format: "%.3f", preferences.strokeWidth),
            preferences.fontWeight.rawValue,
            preferences.lineSpacing.rawValue,
            String(preferences.showsColor)
        ].joined(separator: "|")
    }

    private static func readableColor(_ rgb: UInt32) -> UIColor {
        var red = CGFloat((rgb >> 16) & 0xFF) / 255
        var green = CGFloat((rgb >> 8) & 0xFF) / 255
        var blue = CGFloat(rgb & 0xFF) / 255
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        if luminance < 0.30 {
            red = red * 0.45 + 0.55
            green = green * 0.45 + 0.55
            blue = blue * 0.45 + 0.55
        }
        return UIColor(red: red, green: green, blue: blue, alpha: 1)
    }
}

/// Caches text metrics by style so a dense scene does not measure the same
/// string every frame. Metrics use lock-free CoreText typographic bounds
/// instead of UIKit text sizing, avoiding global text-storage lock stalls on seek.
private final class DanmakuTextMetricsCache {
    private var storage: [String: DanmakuTextMetrics] = [:]
    private var styleKey = ""
    private var cachedFont: CTFont?
    private var cachedLineHeight: CGFloat = 0
    private var cachedAscent: CGFloat = 0
    private var cachedDescent: CGFloat = 0
    private var cachedLeading: CGFloat = 0

    func metrics(for item: DanmakuItem, preferences: DanmakuPreferences, baseFontSize: CGFloat = 28) -> DanmakuTextMetrics {
        let fontSize = baseFontSize * preferences.fontScale
        let style = "\(fontSize)|\(preferences.fontWeight.rawValue)|\(preferences.strokeWidth)|\(preferences.lineSpacing.rawValue)"
        let key = "\(item.text)|\(style)"
        if let cached = storage[key] { return cached }

        if style != styleKey || cachedFont == nil {
            let uiFont = UIFont.systemFont(ofSize: fontSize, weight: danmakuFontWeight(preferences.fontWeight))
            let ctFont = CTFontCreateWithName(uiFont.fontName as CFString, fontSize, nil)
            let stroke = CGFloat(preferences.strokeWidth)
            styleKey = style
            cachedFont = ctFont
            cachedAscent = CTFontGetAscent(ctFont)
            cachedDescent = CTFontGetDescent(ctFont)
            cachedLeading = CTFontGetLeading(ctFont)
            cachedLineHeight = ceil(cachedAscent + cachedDescent + cachedLeading + CGFloat(preferences.lineSpacing.extraPadding) + stroke * 2)
        }

        guard let font = cachedFont else {
            return DanmakuTextMetrics(width: 1, height: 1, lineHeight: 1, fontSize: fontSize)
        }
        let stroke = CGFloat(preferences.strokeWidth)
        let attr = NSAttributedString(string: item.text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font
        ])
        let line = CTLineCreateWithAttributedString(attr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let rawWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let rawHeight = ascent + descent + max(0, leading)
        let metrics = DanmakuTextMetrics(
            width: ceil(rawWidth) + stroke * 2 + 6,
            height: ceil(max(rawHeight, cachedAscent + cachedDescent)) + stroke * 2 + 2,
            lineHeight: cachedLineHeight,
            fontSize: fontSize
        )
        if storage.count >= 3000 { storage.removeAll(keepingCapacity: true) }
        storage[key] = metrics
        return metrics
    }
}

private func danmakuFontWeight(_ weight: DanmakuPreferences.Weight) -> UIFont.Weight {
    switch weight {
    case .regular: return .regular
    case .medium: return .medium
    case .semibold: return .semibold
    case .bold: return .bold
    }
}
