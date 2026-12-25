#if os(iOS)
import SwiftUI
import DokiDanmaku
import DokiUI
import DokiPlayback

/// Cinema-grade slender seek bar:
/// - Upper row: Liquid Glass time capsule (+ optional leading accessory like "发弹幕") on the left,
///   trailing accessory (episode step / speed / episodes capsule group) on the right (fades out while scrubbing).
/// - Lower row: Full-width 4pt (6pt while scrubbing) 3-layer track (base, buffered, #FB7299 played) + spring-scaled handle,
///   with vertical-distance fine scrubbing (1.0x / 0.5x / 0.25x / 0.1x) and single commit seek on release.
struct IOSCinemaSeekBar<LeadingAccessory: View, TrailingAccessory: View>: View {
    let currentTime: Double
    let duration: Double
    let bufferedTime: Double
    var skipSegments: [SkipSegment] = []
    var energyCurve: DanmakuEnergyCurve = .empty
    var scrubPreviewImage: CGImage? = nil
    let isScrubbing: Bool
    let onScrubBegan: (Double) -> Void
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void
    var onScrubCancelled: () -> Void = {}
    @ViewBuilder let leadingAccessory: () -> LeadingAccessory
    @ViewBuilder let trailingAccessory: () -> TrailingAccessory

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    @State private var trackWidth: CGFloat = 0
    @State private var dragStart: (position: Double, translationX: CGFloat)?
    @State private var scrubPosition: Double = 0
    @State private var fineness: Double = 1.0
    @GestureState private var isDraggingGesture = false

    private var safeDuration: Double {
        max(duration, 1)
    }

    private var displayedTime: Double {
        let raw = dragStart != nil ? scrubPosition : currentTime
        return min(max(0, raw), safeDuration)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                timeCapsule
                if dragStart == nil {
                    leadingAccessory()
                        .transition(.opacity)
                }
                Spacer(minLength: 8)
                if dragStart == nil {
                    trailingAccessory()
                        .transition(.opacity)
                }
            }
            .frame(minHeight: 36)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: dragStart == nil)

            trackView
                .overlay(alignment: .topLeading) {
                    let held = dragStart != nil || isScrubbing
                    if held, let preview = scrubPreviewImage, trackWidth > 120, safeDuration > 0 {
                        let ratio = min(max(0, displayedTime / safeDuration), 1)
                        let thumbX = min(max(64, trackWidth * ratio), max(64, trackWidth - 64))
                        VStack(spacing: 4) {
                            Image(decorative: preview, scale: 1.0)
                                .resizable()
                                .aspectRatio(16 / 9, contentMode: .fill)
                                .frame(width: 128, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                                )
                            Text(Self.formatDuration(displayedTime))
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.75), in: Capsule())
                        }
                        .offset(x: thumbX - 64, y: -104)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("ios-scrub-preview-thumbnail")
                    }
                }
        }
        .sensoryFeedback(.selection, trigger: fineness)
    }

    private var timeCapsule: some View {
        HStack(spacing: 6) {
            Text("\(Self.formatDuration(displayedTime)) / \(Self.formatDuration(duration))")
            if let label = Self.fineLabel(for: fineness), dragStart != nil {
                Text("· \(label)")
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .fixedSize()
        .padding(.horizontal, 11)
        .frame(height: 36)
        .iosPlayerGlassSurface(in: Capsule(), interactive: false, reduceTransparency: reduceTransparency)
        .accessibilityHidden(true)
    }

    private var trackView: some View {
        let ratio = safeDuration > 0 ? min(max(0, displayedTime / safeDuration), 1) : 0
        let bufferedRatio = safeDuration > 0 ? min(max(ratio, bufferedTime / safeDuration), 1) : ratio
        let playedWidth = trackWidth * ratio
        let bufferedWidth = trackWidth * bufferedRatio
        let held = dragStart != nil || isScrubbing

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(.white.opacity(0.24))
                .frame(height: held ? 6 : 4)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: held)
                .background(alignment: .top) {
                    if !energyCurve.isEmpty && trackWidth > 12 {
                        DanmakuEnergyCurveShape(bins: energyCurve.bins)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.984, green: 0.447, blue: 0.600).opacity(0.48),
                                        Color(red: 0.984, green: 0.447, blue: 0.600).opacity(0.10),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(height: 14)
                            .offset(y: -14)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("ios-danmaku-energy-curve")
                    }
                }
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.45))
                        .frame(width: max(0, bufferedWidth))
                }
                .overlay(alignment: .leading) {
                    if duration > 0 && !skipSegments.isEmpty && trackWidth > 0 {
                        ForEach(skipSegments) { seg in
                            let startFrac = min(max(0, seg.startTime / safeDuration), 1)
                            let endFrac = min(max(startFrac, seg.endTime / safeDuration), 1)
                            let segWidth = max(2, trackWidth * CGFloat(endFrac - startFrac))
                            let color: Color = seg.kind == .outro
                                ? Color(red: 0.42, green: 0.78, blue: 1.0).opacity(0.75)
                                : Color(red: 1.0, green: 0.80, blue: 0.30).opacity(0.78)
                            Capsule()
                                .fill(color)
                                .frame(width: segWidth)
                                .offset(x: trackWidth * CGFloat(startFrac))
                        }
                    }
                }
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(IOSPalette.accent)
                        .frame(width: max(0, playedWidth))
                }

            Circle()
                .fill(.white)
                .frame(width: held ? 22 : 13, height: held ? 22 : 13)
                .shadow(color: .black.opacity(0.38), radius: 3, y: 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: held)
                .offset(x: min(max(0, playedWidth), max(0, trackWidth)) - (held ? 11 : 6.5))
        }
        .frame(maxWidth: .infinity, minHeight: 32)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { trackWidth = $0 }
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($isDraggingGesture) { _, state, _ in
                    state = true
                }
                .onChanged { gesture in
                    guard trackWidth > 0 else { return }
                    if dragStart == nil {
                        let initial = min(max(0, currentTime), safeDuration)
                        dragStart = (initial, gesture.translation.width)
                        scrubPosition = initial
                        fineness = 1.0
                        onScrubBegan(initial)
                    } else if let start = dragStart {
                        let multiplier = Self.fineMultiplier(verticalDistance: abs(gesture.translation.height))
                        if multiplier != fineness {
                            fineness = multiplier
                            dragStart = (scrubPosition, gesture.translation.width)
                        }
                        let base = dragStart ?? start
                        let dx = gesture.translation.width - base.translationX
                        let deltaSeconds = Double(dx / trackWidth) * safeDuration * fineness
                        let next = min(max(0, base.position + deltaSeconds), safeDuration)
                        scrubPosition = next
                        onScrubChanged(next)
                    }
                }
                .onEnded { gesture in
                    guard trackWidth > 0 else {
                        dragStart = nil
                        fineness = 1.0
                        onScrubCancelled()
                        return
                    }
                    let target: Double
                    if abs(gesture.translation.width) < 4 && abs(gesture.translation.height) < 4 {
                        let fraction = min(max(0, Double(gesture.location.x / trackWidth)), 1)
                        target = fraction * safeDuration
                    } else {
                        target = scrubPosition
                    }
                    dragStart = nil
                    fineness = 1.0
                    scrubPosition = target
                    onScrubEnded(target)
                }
        )
        .onChange(of: isDraggingGesture) { wasDragging, nowDragging in
            if wasDragging, !nowDragging, dragStart != nil {
                dragStart = nil
                fineness = 1.0
                onScrubCancelled()
            }
        }
        .accessibilityHidden(true)
        .overlay {
            Slider(
                value: Binding(
                    get: { displayedTime },
                    set: { newValue in
                        let clamped = min(max(0, newValue), safeDuration)
                        scrubPosition = clamped
                        onScrubEnded(clamped)
                    }
                ),
                in: 0...safeDuration
            )
            .opacity(0.015)
            .allowsHitTesting(false)
            .accessibilityIdentifier("ios-player-scrubber")
            .accessibilityLabel("播放进度")
        }
    }

    static func fineMultiplier(verticalDistance: CGFloat) -> Double {
        let distance = max(0, verticalDistance)
        if distance < 44 { return 1.0 }
        if distance < 96 { return 0.5 }
        if distance < 156 { return 0.25 }
        return 0.1
    }

    static func fineLabel(for multiplier: Double) -> String? {
        switch multiplier {
        case 0.5: "半速精调"
        case 0.25: "四分之一速"
        case 0.1: "精细微调"
        default: nil
        }
    }

    static func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(max(0, seconds).rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
#endif
