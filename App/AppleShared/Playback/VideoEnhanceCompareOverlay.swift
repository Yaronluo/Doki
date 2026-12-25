import SwiftUI
import DokiVideoEnhance

#if os(macOS) || os(iOS)
/// Minimal interactive A/B split-screen divider overlay for live super-resolution comparison.
/// Only the narrow vertical drag strip intercepts gestures; the rest of the video canvas passes through.
struct VideoEnhanceCompareOverlay: View {
    let preset: VideoEnhancementPreset
    let isHoldingOriginal: Bool
    let isSplitEnabled: Bool
    @Binding var splitPosition: Double
    let reduceTransparency: Bool

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let height = max(geo.size.height, 1)
            let x = width * min(max(splitPosition, 0.08), 0.92)

            ZStack {
                if isHoldingOriginal {
                    VStack {
                        HStack(spacing: 6) {
                            Image(systemName: "eye")
                                .font(.system(size: 11, weight: .semibold))
                            Text("原画对比中")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Capsule().fill(Color.black.opacity(reduceTransparency ? 0.88 : 0.66))
                        )
                        .overlay(
                            Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75)
                        )
                        .padding(.top, 74)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                } else if isSplitEnabled {
                    // Left / Right badge labels anchored cleanly on each side of the hairline
                    let badgeY = min(92, height * 0.22)
                    let leftWidth = max(0, x - 14)
                    let rightWidth = max(0, width - x - 14)

                    if leftWidth >= 76 {
                        badgePill(text: VideoEnhancementStore.shared.activeToolbarBadge, accent: true)
                            .frame(width: leftWidth, alignment: .trailing)
                            .position(x: leftWidth * 0.5, y: badgeY)
                            .allowsHitTesting(false)
                    }
                    if rightWidth >= 52 {
                        badgePill(text: "原画", accent: false)
                            .frame(width: rightWidth, alignment: .leading)
                            .position(x: x + 14 + rightWidth * 0.5, y: badgeY)
                            .allowsHitTesting(false)
                    }

                    // Vertical divider line + centered drag handle
                    ZStack {
                        Rectangle()
                            .fill(Color.white.opacity(0.72))
                            .frame(width: 1.5, height: height)
                            .shadow(color: .black.opacity(0.65), radius: 2)

                        Circle()
                            .fill(Color.black.opacity(reduceTransparency ? 0.90 : 0.68))
                            .frame(width: 34, height: 34)
                            .overlay(
                                Circle().strokeBorder(Color.white.opacity(0.72), lineWidth: 1.25)
                            )
                            .overlay(
                                Image(systemName: "arrow.left.and.right")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
                    }
                    .frame(width: 44, height: height)
                    .contentShape(Rectangle())
                    .position(x: x, y: height * 0.5)
                    .onTapGesture(count: 2) {
                        splitPosition = 0.5
                    }
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("doki-sr-compare-stage"))
                            .onChanged { value in
                                let fraction = value.location.x / width
                                splitPosition = min(max(fraction, 0.08), 0.92)
                            }
                    )
                    .accessibilityIdentifier("video-enhance-split-handle")
                    .accessibilityLabel("超分对比分割线")
                    .accessibilityValue("\(Int((splitPosition * 100).rounded()))%")
                }
            }
            .coordinateSpace(name: "doki-sr-compare-stage")
        }
    }

    private func badgePill(text: String, accent: Bool) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(accent ? Color(red: 0.984, green: 0.447, blue: 0.600) : .white.opacity(0.92))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(Color.black.opacity(reduceTransparency ? 0.90 : 0.68))
            )
            .overlay(
                Capsule().strokeBorder(
                    accent ? Color(red: 0.984, green: 0.447, blue: 0.600).opacity(0.55) : Color.white.opacity(0.22),
                    lineWidth: 0.75
                )
            )
    }
}
#endif
