#if os(tvOS)
import AVKit
import SwiftUI
import UIKit
import DokiCore
import DokiPlayback
import DokiUI
import DokiAppCore

@MainActor
protocol TVPlayerInfoPanelHosting: AnyObject {
    var isPanelVisible: Bool { get }
    var isOnScreenInWindow: Bool { get }
}

extension TVPlayerInfoPanelHosting {
    var isInfoPanelPresentedOnScreen: Bool { isPanelVisible && isOnScreenInWindow }
}

/// Shared host behavior for AVKit Info-panel tabs. AVKit owns the host's frame
/// (a bottom-anchored content container in the safe area); each SwiftUI tab
/// bottom-aligns its own 1600pt frosted card inside that container.
class TVPlayerInfoPanelBaseHost<Content: View>: UIHostingController<Content>, TVPlayerInfoPanelHosting {
    var onAppear: (() -> Void)?
    var onDisappear: (() -> Void)?
    var onDetachedFromParent: (() -> Void)?
    private(set) var isPanelVisible = false
    private(set) var lastDisappearAt: ContinuousClock.Instant?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isPanelVisible = true
        onAppear?()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isPanelVisible = false
        lastDisappearAt = ContinuousClock.now
        onDisappear?()
    }

    override func willMove(toParent parent: UIViewController?) {
        super.willMove(toParent: parent)
        if parent == nil {
            onDetachedFromParent?()
        }
    }

    var isOnScreenInWindow: Bool {
        guard let window = view.window else { return false }
        let frameInWindow = view.convert(view.bounds, to: window)
        return frameInWindow.maxY > 0 && frameInWindow.minY < window.bounds.height - 80
    }

    func isInfoPanelContainerStillVisible(in controller: AVPlayerViewController) -> Bool {
        if isPanelVisible { return true }
        if isBeingDismissed || isMovingFromParent { return false }
        if controller.presentedViewController != nil { return true }
        var ancestor = parent
        while let current = ancestor, current !== controller {
            if current.isBeingDismissed || current.isMovingFromParent {
                return false
            }
            if let containerView = current.viewIfLoaded,
               containerView.window != nil,
               !containerView.isHidden,
               containerView.alpha > 0.01 {
                return true
            }
            ancestor = current.parent
        }
        return false
    }
}

/// Unified cinema frosted-glass card for 章节 / 本集 / 选集 tabs.
private struct TVPlayerInfoCardModifier: ViewModifier {
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    private let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)

    func body(content: Content) -> some View {
        content
            .background {
                if reduceTransparency {
                    shape.fill(Color(red: 0.09, green: 0.10, blue: 0.13).opacity(0.98))
                } else {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.08, green: 0.09, blue: 0.13).opacity(0.58),
                                Color(red: 0.04, green: 0.05, blue: 0.08).opacity(0.74)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(reduceTransparency ? 0.24 : 0.26),
                            Color.white.opacity(reduceTransparency ? 0.12 : 0.08)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
            }
            .clipShape(shape)
            .shadow(color: .black.opacity(0.40), radius: 24, y: 10)
    }
}

extension View {
    func tvPlayerInfoCard() -> some View {
        modifier(TVPlayerInfoCardModifier())
    }

    /// Bottom-aligns a fixed-size Info-panel card inside AVKit's content
    /// container while keeping a 10pt clearance above the bottom safe line.
    func tvPlayerInfoPanelSlot() -> some View {
        padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

final class PlayerEpisodeInfoPanelHost: TVPlayerInfoPanelBaseHost<PlayerEpisodeInfoPanel> {}

struct TVPlayerChapterItem: Identifiable, Hashable {
    let id: String
    let title: String
    let startTime: Double
    let endTime: Double
}

struct TVPlayerChaptersPanelData {
    let items: [TVPlayerChapterItem]
    let onSelect: (Double) -> Void
}

final class TVPlayerChaptersPanelHost: TVPlayerInfoPanelBaseHost<TVPlayerChaptersPanel> {}

struct TVPlayerChaptersPanel: View {
    let data: TVPlayerChaptersPanelData
    @FocusState private var focusedIndex: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Text("本集章节")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                Spacer(minLength: 12)
                Text("共 \(data.items.count) 章")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .padding(.horizontal, 28)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(Array(data.items.enumerated()), id: \.element.id) { index, item in
                        Button {
                            data.onSelect(item.startTime)
                        } label: {
                            chapterCard(item)
                        }
                        .buttonStyle(TVPlayerChapterCardButtonStyle())
                        .focused($focusedIndex, equals: index)
                        .accessibilityIdentifier("tv-chapter-card-\(item.id)")
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 8)
            }
            .frame(height: 128)
            .focusSection()
        }
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(width: 1_600, height: 200, alignment: .topLeading)
        .tvPlayerInfoCard()
        .tvPlayerInfoPanelSlot()
        .environment(\.colorScheme, .dark)
        .defaultFocus($focusedIndex, 0)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.chapters.panel")
    }

    private func chapterCard(_ item: TVPlayerChapterItem) -> some View {
        HStack(spacing: 14) {
            Image(systemName: chapterIcon(for: item.title))
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 23, weight: .semibold))
                    .lineLimit(1)
                Text(timeRangeText(for: item))
                    .font(.system(size: 17, weight: .medium).monospacedDigit())
                    .opacity(0.72)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .frame(width: 320, height: 104, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func chapterIcon(for title: String) -> String {
        if title.contains("片尾") { return "forward.end.fill" }
        if title.contains("前情") { return "arrow.uturn.backward.circle.fill" }
        return "play.fill"
    }

    private func timeRangeText(for item: TVPlayerChapterItem) -> String {
        "\(PlaybackProgressPolicy.displayTime(item.startTime)) – \(PlaybackProgressPolicy.displayTime(item.endTime))"
    }
}

private struct TVPlayerChapterCardButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.dokiReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        configuration.label
            .foregroundStyle(focused ? Color.black : Color.white)
            .background {
                shape.fill(focused ? Color.white : Color.white.opacity(0.10))
            }
            .overlay {
                shape.strokeBorder(
                    focused ? Color.clear : Color.white.opacity(0.16),
                    lineWidth: 1
                )
            }
            .scaleEffect(focused ? (configuration.isPressed ? 1.02 : 1.05) : 1)
            .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 12, y: 6)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: focused)
    }
}
#endif
