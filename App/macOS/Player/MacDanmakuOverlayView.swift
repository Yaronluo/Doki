#if os(macOS)
import SwiftUI
import AppKit
import CoreText
import QuartzCore
import DokiDanmaku

/// NSView + pre-rasterized `CALayer` bitmap pool for Air M2 (PROJECT_SPEC 4.9).
/// Renders stroked danmaku glyphs via CoreText (`CTLine`) into cached premultiplied
/// `CGImage` bitmaps instead of `CATextLayer(drawsAsynchronously = true)`, eliminating
/// macOS QuartzCore/CoreText backing-store deadlocks on seek/OP-ED skip and cutting
/// per-frame CPU overhead.
final class MacDanmakuOverlayView: NSView {
    override var isFlipped: Bool { true }

    private var displayLink: CADisplayLink?
    private var scheduler: DanmakuScheduler?
    private var timeline: DanmakuTimeline?
    private var preferences = DanmakuPreferences()
    private var reduceMotion = false
    private var playbackRate: Double = 1
    private var isActive = true
    private var mediaTimeProvider: (() -> Double)?
    private var layers: [String: CALayer] = [:]
    private var renderedItems: [String: DanmakuItem] = [:]
    private var visibleIDs: Set<String> = []
    private var layerPool: [CALayer] = []
    private var lastBounds: CGSize = .zero
    private var styleSignature = ""
    private var clockSmoother = MediaClockSmoother()
    private let metricsCache = MacDanmakuTextMetricsCache()
    private let bitmapCache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 400
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        if layer?.contentsScale != scale {
            layer?.contentsScale = scale
            bitmapCache.removeAllObjects()
            for sprite in layers.values { sprite.contentsScale = scale }
            for sprite in layerPool { sprite.contentsScale = scale }
            refreshVisible()
        }
    }

    func configure(
        timeline: DanmakuTimeline,
        preferences: DanmakuPreferences,
        reduceMotion: Bool,
        isActive: Bool,
        playbackRate: Double,
        mediaTime: @escaping () -> Double
    ) {
        let normalized = preferences.normalized()
        let nextStyle = Self.styleSignature(normalized)
        let styleChanged = nextStyle != styleSignature
        let unchanged = self.timeline?.instanceID == timeline.instanceID
            && self.preferences == normalized
            && self.reduceMotion == reduceMotion
            && self.playbackRate == playbackRate
            && self.isActive == isActive
            && scheduler?.viewport == bounds.size

        if self.playbackRate != playbackRate || self.isActive != isActive {
            clockSmoother.reset()
        }
        self.timeline = timeline
        self.preferences = normalized
        self.reduceMotion = reduceMotion
        self.playbackRate = playbackRate
        self.isActive = isActive
        self.mediaTimeProvider = mediaTime
        self.styleSignature = nextStyle

        guard normalized.enabled else {
            stopDisplayLink()
            clearLayers()
            isHidden = true
            return
        }
        isHidden = false
        guard bounds.width > 0, bounds.height > 0 else { return }

        if unchanged, scheduler != nil, (!isActive || displayLink != nil) { return }

        if scheduler == nil {
            scheduler = DanmakuScheduler(
                timeline: timeline,
                preferences: normalized,
                viewport: bounds.size,
                reduceMotion: reduceMotion,
                measure: { [metricsCache] item, preference in
                    metricsCache.metrics(for: item, preferences: preference)
                },
                playbackRate: playbackRate
            )
        } else if let frame = scheduler?.configure(
            timeline: timeline,
            preferences: normalized,
            viewport: bounds.size,
            reduceMotion: reduceMotion,
            at: currentMediaTime(),
            playbackRate: playbackRate
        ) {
            if styleChanged { refreshVisible() }
            apply(frame)
            if isActive { startDisplayLinkIfNeeded() } else { stopDisplayLink() }
            return
        }

        if let frame = scheduler?.frame(at: currentMediaTime()) { apply(frame) }
        if isActive { startDisplayLinkIfNeeded() } else { stopDisplayLink() }
    }

    func setOccluded(_ occluded: Bool) {
        if occluded {
            stopDisplayLink()
        } else if isActive, preferences.enabled {
            startDisplayLinkIfNeeded()
        }
    }

    override func layout() {
        super.layout()
        guard bounds.size != lastBounds else { return }
        lastBounds = bounds.size
        guard let timeline else { return }
        configure(
            timeline: timeline,
            preferences: preferences,
            reduceMotion: reduceMotion,
            isActive: isActive,
            playbackRate: playbackRate,
            mediaTime: mediaTimeProvider ?? { 0 }
        )
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        viewDidChangeBackingProperties()
        if window != nil, preferences.enabled, isActive, scheduler != nil {
            startDisplayLinkIfNeeded()
        } else {
            stopDisplayLink()
            if window == nil { clearLayers() }
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard isActive, window?.occlusionState.contains(.visible) == true,
              preferences.enabled, scheduler != nil else { return }
        guard displayLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(step(_:)))
        // Half the 60 Hz internal display refresh, within the fanless M2 cap.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        clockSmoother.reset()
    }

    @objc private func step(_ link: CADisplayLink) {
        guard isActive else { return }
        let media = currentMediaTime()
        let smoothed = clockSmoother.advance(
            rawMediaTime: media,
            wallTime: link.targetTimestamp,
            playbackRate: playbackRate,
            active: playbackRate > 0 && preferences.enabled
        )
        if let frame = scheduler?.frame(at: smoothed) { apply(frame) }
    }

    private func currentMediaTime() -> Double {
        let value = mediaTimeProvider?() ?? 0
        return value.isFinite ? max(0, value) : 0
    }

    private func apply(_ frame: DanmakuFrame) {
        visibleIDs.removeAll(keepingCapacity: true)
        for placement in frame.placements { visibleIDs.insert(placement.id) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for id in Array(layers.keys) where !visibleIDs.contains(id) {
            recycle(id)
        }
        for placement in frame.placements {
            let sprite: CALayer
            if let existing = layers[placement.id] {
                sprite = existing
                if renderedItems[placement.id] != placement.item {
                    applyBitmap(for: placement.item, size: placement.frame.size, to: sprite)
                    renderedItems[placement.id] = placement.item
                }
            } else {
                sprite = dequeue()
                applyBitmap(for: placement.item, size: placement.frame.size, to: sprite)
                layers[placement.id] = sprite
                renderedItems[placement.id] = placement.item
                if placement.mode == .scroll {
                    layer?.insertSublayer(sprite, at: 0)
                } else {
                    layer?.addSublayer(sprite)
                }
            }
            let opacity = Float(placement.alpha)
            if sprite.opacity != opacity { sprite.opacity = opacity }
            if sprite.bounds.size != placement.frame.size {
                sprite.frame = placement.frame
            } else {
                let position = CGPoint(x: placement.frame.midX, y: placement.frame.midY)
                if sprite.position != position { sprite.position = position }
            }
        }
        CATransaction.commit()
    }

    private func refreshVisible() {
        bitmapCache.removeAllObjects()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (id, sprite) in layers {
            guard let item = renderedItems[id] else { continue }
            applyBitmap(for: item, size: sprite.bounds.size, to: sprite)
        }
        CATransaction.commit()
    }

    private func clearLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for id in Array(layers.keys) { recycle(id) }
        CATransaction.commit()
        visibleIDs.removeAll(keepingCapacity: true)
        for sprite in layerPool { sprite.removeFromSuperlayer() }
        layerPool.removeAll()
    }

    private func dequeue() -> CALayer {
        if let sprite = layerPool.popLast() { return sprite }
        let sprite = CALayer()
        sprite.contentsScale = window?.backingScaleFactor ?? 2
        sprite.contentsGravity = .left
        sprite.isOpaque = false
        return sprite
    }

    private func recycle(_ id: String) {
        guard let sprite = layers.removeValue(forKey: id) else { return }
        renderedItems.removeValue(forKey: id)
        sprite.removeFromSuperlayer()
        sprite.contents = nil
        if layerPool.count < 80 { layerPool.append(sprite) }
    }

    private func applyBitmap(for item: DanmakuItem, size: CGSize, to layer: CALayer) {
        let scale = max(1, window?.backingScaleFactor ?? 2)
        layer.contentsScale = scale
        let colorKey = preferences.showsColor ? item.colorRGB : 0xFFFFFF
        let cacheKey = "\(styleSignature)|\(Int(scale))|\(colorKey)|\(item.text)" as NSString
        if let cached = bitmapCache.object(forKey: cacheKey) {
            layer.contents = cached
            return
        }
        if let rendered = renderBitmap(for: item, size: size, scale: scale) {
            let cost = rendered.bytesPerRow * rendered.height
            bitmapCache.setObject(rendered, forKey: cacheKey, cost: cost)
            layer.contents = rendered
        } else {
            layer.contents = nil
        }
    }

    private func renderBitmap(for item: DanmakuItem, size: CGSize, scale: CGFloat) -> CGImage? {
        let widthPt = max(2, ceil(size.width))
        let heightPt = max(2, ceil(size.height))
        let pxW = max(1, Int(ceil(widthPt * scale)))
        let pxH = max(1, Int(ceil(heightPt * scale)))
        let attr = attributed(for: item)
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
        // Vertically center the glyph run inside `heightPt` in CoreGraphics bottom-up coordinates.
        let textHeight = ascent + descent
        let baselineY = max(descent + 1, (heightPt - textHeight) * 0.5 + descent)
        ctx.textPosition = CGPoint(x: 2, y: baselineY)
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }

    private var cachedAttrSignature = ""
    private var cachedBaseAttrs: [NSAttributedString.Key: Any] = [:]

    private func baseAttributes() -> [NSAttributedString.Key: Any] {
        let sig = Self.styleSignature(preferences)
        if sig == cachedAttrSignature, !cachedBaseAttrs.isEmpty {
            return cachedBaseAttrs
        }
        let fontSize = 18 * preferences.fontScale
        let font = NSFont.systemFont(ofSize: fontSize, weight: macWeight(preferences.fontWeight))
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        let stroke = CGFloat(preferences.strokeWidth)
        if stroke > 0 {
            attributes[.strokeColor] = NSColor.black
            attributes[.strokeWidth] = -(stroke / fontSize) * 100
        }
        cachedAttrSignature = sig
        cachedBaseAttrs = attributes
        return attributes
    }

    private func attributed(for item: DanmakuItem) -> NSAttributedString {
        var attributes = baseAttributes()
        attributes[.foregroundColor] = preferences.showsColor ? Self.readableColor(item.colorRGB) : NSColor.white
        return NSAttributedString(string: item.text, attributes: attributes)
    }

    private static func styleSignature(_ preferences: DanmakuPreferences) -> String {
        [
            String(format: "%.3f", preferences.fontScale),
            String(format: "%.3f", preferences.strokeWidth),
            preferences.fontWeight.rawValue,
            preferences.lineSpacing.rawValue,
            String(preferences.showsColor),
        ].joined(separator: "|")
    }

    private static func readableColor(_ rgb: UInt32) -> NSColor {
        var red = CGFloat((rgb >> 16) & 0xFF) / 255
        var green = CGFloat((rgb >> 8) & 0xFF) / 255
        var blue = CGFloat(rgb & 0xFF) / 255
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        if luminance < 0.30 {
            red = red * 0.45 + 0.55
            green = green * 0.45 + 0.55
            blue = blue * 0.45 + 0.55
        }
        return NSColor(calibratedRed: red, green: green, blue: blue, alpha: 1)
    }
}

private func macWeight(_ weight: DanmakuPreferences.Weight) -> NSFont.Weight {
    switch weight {
    case .regular: return .regular
    case .medium: return .medium
    case .semibold: return .semibold
    case .bold: return .bold
    }
}

private final class MacDanmakuTextMetricsCache {
    private var storage: [String: DanmakuTextMetrics] = [:]
    private var cachedFontSig = ""
    private var cachedFont: NSFont?

    func metrics(for item: DanmakuItem, preferences: DanmakuPreferences) -> DanmakuTextMetrics {
        let fontSize = 18 * preferences.fontScale
        let key = "\(item.text)|\(fontSize)|\(preferences.fontWeight.rawValue)|\(preferences.strokeWidth)|\(preferences.lineSpacing.rawValue)"
        if let cached = storage[key] { return cached }
        let fontSig = "\(fontSize)|\(preferences.fontWeight.rawValue)"
        let font: NSFont
        if fontSig == cachedFontSig, let existing = cachedFont {
            font = existing
        } else {
            font = NSFont.systemFont(ofSize: fontSize, weight: macWeight(preferences.fontWeight))
            cachedFontSig = fontSig
            cachedFont = font
        }
        let stroke = CGFloat(preferences.strokeWidth)
        // Use lock-free CoreText `CTLineGetTypographicBounds` instead of AppKit's
        // `NSAttributedString.size()`, avoiding global text-storage lock stalls during skips.
        let attr = NSAttributedString(string: item.text, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let rawWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let rawHeight = ascent + descent + max(0, leading)
        let lineHeight = ceil((font.ascender - font.descender) + CGFloat(preferences.lineSpacing.extraPadding) + stroke * 2)
        let metrics = DanmakuTextMetrics(
            width: ceil(rawWidth) + stroke * 2 + 6,
            height: ceil(max(rawHeight, font.ascender - font.descender)) + stroke * 2 + 2,
            lineHeight: lineHeight,
            fontSize: fontSize
        )
        if storage.count >= 3000 { storage.removeAll(keepingCapacity: true) }
        storage[key] = metrics
        return metrics
    }
}

struct MacDanmakuOverlayHost: NSViewRepresentable {
    let timeline: DanmakuTimeline?
    let preferences: DanmakuPreferences
    let reduceMotion: Bool
    let isActive: Bool
    let playbackRate: Double
    let mediaTime: () -> Double

    func makeNSView(context: Context) -> MacDanmakuOverlayView {
        let view = MacDanmakuOverlayView(frame: .zero)
        context.coordinator.attach(view)
        return view
    }

    func updateNSView(_ nsView: MacDanmakuOverlayView, context: Context) {
        context.coordinator.attach(nsView)
        guard let timeline else {
            var off = preferences
            off.enabled = false
            nsView.configure(
                timeline: DanmakuTimeline(items: [], contentRevision: "empty"),
                preferences: off,
                reduceMotion: reduceMotion,
                isActive: false,
                playbackRate: playbackRate,
                mediaTime: mediaTime
            )
            return
        }
        nsView.configure(
            timeline: timeline,
            preferences: preferences,
            reduceMotion: reduceMotion,
            isActive: isActive,
            playbackRate: playbackRate,
            mediaTime: mediaTime
        )
        context.coordinator.refreshOcclusion()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        private weak var view: MacDanmakuOverlayView?
        private var observer: NSObjectProtocol?

        func attach(_ view: MacDanmakuOverlayView) {
            self.view = view
            if observer == nil {
                observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.didChangeOcclusionStateNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] note in
                    guard let self, let view = self.view, note.object as? NSWindow === view.window else { return }
                    self.refreshOcclusion()
                }
            }
            refreshOcclusion()
        }

        func refreshOcclusion() {
            guard let view else { return }
            let occluded = view.window?.occlusionState.contains(.visible) != true
            view.setOccluded(occluded)
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }
}
#endif
