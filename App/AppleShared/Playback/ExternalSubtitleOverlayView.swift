import SwiftUI
import DokiDanmaku

/// Renders local `.srt` / `.vtt` external subtitles cleanly above the video canvas.
public struct ExternalSubtitleOverlayView: View {
    public let text: String?
    public let bottomPadding: CGFloat
    public let fontSize: CGFloat

    public init(text: String?, bottomPadding: CGFloat = 46, fontSize: CGFloat = 20) {
        self.text = text
        self.bottomPadding = bottomPadding
        self.fontSize = fontSize
    }

    public var body: some View {
        if let text, !text.isEmpty {
            VStack {
                Spacer(minLength: 0)
                Text(text)
                    .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.9), radius: 2.5, x: 0, y: 1)
                    .shadow(color: .black.opacity(0.55), radius: 6, x: 0, y: 2)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, 28)
                    .padding(.bottom, bottomPadding)
            }
            .allowsHitTesting(false)
            .accessibilityIdentifier("player-external-subtitle-overlay")
        }
    }
}

/// Lightweight filled spline waveform rendered directly above iOS/macOS seek bars
/// to highlight danmaku high-energy moments.
public struct DanmakuEnergyCurveShape: Shape {
    public let bins: [Double]

    public init(bins: [Double]) {
        self.bins = bins
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        guard bins.count >= 2, rect.width > 2, rect.height > 2 else { return path }

        let baselineY = rect.maxY
        let stepX = rect.width / CGFloat(bins.count - 1)
        path.move(to: CGPoint(x: rect.minX, y: baselineY))

        var points: [CGPoint] = []
        points.reserveCapacity(bins.count)
        for (idx, value) in bins.enumerated() {
            let clamped = min(max(value, 0), 1)
            let x = rect.minX + CGFloat(idx) * stepX
            let y = baselineY - CGFloat(clamped) * (rect.height - 1.5)
            points.append(CGPoint(x: x, y: y))
        }

        if let first = points.first {
            path.addLine(to: first)
            for i in 1..<points.count {
                let prev = points[i - 1]
                let curr = points[i]
                let midX = (prev.x + curr.x) * 0.5
                path.addCurve(
                    to: curr,
                    control1: CGPoint(x: midX, y: prev.y),
                    control2: CGPoint(x: midX, y: curr.y)
                )
            }
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: baselineY))
        path.closeSubpath()
        return path
    }
}
