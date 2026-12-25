import SwiftUI
import DokiAppCore
import DokiUI

struct MacSubjectStillsSection: View {
    @Bindable var model: AppModel
    let subjectID: String
    let onSelect: (Int) -> Void

    var body: some View {
        let stills = model.subjectStills(for: subjectID)
        if !stills.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                MacShelfHeader(title: "剧照", badge: "\(stills.count)") {
                    if stills.count > 1 {
                        Button {
                            onSelect(0)
                        } label: {
                            MacShelfTrailingLabel(title: "全部 \(stills.count) 张")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("查看全部 \(stills.count) 张剧照")
                    }
                }

                MacHorizontalRail {
                    LazyHStack(alignment: .center, spacing: 14) {
                        ForEach(Array(stills.enumerated()), id: \.element.id) { index, still in
                            Button {
                                onSelect(index)
                            } label: {
                                MacSubjectStillCard(
                                    still: still,
                                    fixtureAsset: model.usesFixtures ? still.fixtureAsset : nil
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("剧照 \(index + 1)，共 \(stills.count) 张")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .accessibilityIdentifier("detail-stills-section")
        }
    }
}

private struct MacSubjectStillCard: View {
    let still: SubjectStill
    let fixtureAsset: String?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private static let width: CGFloat = 336
    private static let height: CGFloat = 189

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        DokiArtworkView(
            assetName: fixtureAsset,
            title: "",
            accentHex: "8BB8C8",
            remoteURL: fixtureAsset == nil ? still.thumbURL : nil,
            pixelLimit: 780
        )
        .frame(width: Self.width, height: Self.height)
        .overlay(alignment: .bottom) {
            if hovering {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.62), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 76)
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if hovering {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 9, weight: .bold))
                    Text("全屏查看")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.black.opacity(0.46), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.6)
                }
                .padding(10)
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                hovering
                    ? Color.white.opacity(scheme == .dark ? 0.55 : 0.85)
                    : MacDesignTokens.hairline(for: scheme),
                lineWidth: hovering ? 1.2 : 0.65
            )
        }
        .shadow(
            color: .black.opacity(hovering ? (scheme == .dark ? 0.42 : 0.16) : 0),
            radius: hovering ? 14 : 0,
            y: hovering ? 7 : 0
        )
        .scaleEffect(hovering && !reduceMotion ? 1.015 : 1)
        .animation(reduceMotion ? nil : MacMotion.micro, value: hovering)
        .onHover { hovering = $0 }
    }
}

struct MacSubjectStillViewer: View {
    @Bindable var model: AppModel
    let selection: SubjectStillViewerSelection

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var index: Int

    init(model: AppModel, selection: SubjectStillViewerSelection) {
        self.model = model
        self.selection = selection
        _index = State(initialValue: max(0, selection.index))
    }

    private var stills: [SubjectStill] { model.subjectStills(for: selection.subjectID) }
    private var safeIndex: Int {
        guard !stills.isEmpty else { return 0 }
        return min(max(index, 0), stills.count - 1)
    }
    private var currentStill: SubjectStill? {
        stills.indices.contains(safeIndex) ? stills[safeIndex] : nil
    }
    private var subjectTitle: String {
        model.subject(id: selection.subjectID)?.title ?? "作品剧照"
    }
    private var accent: Color { MacDesignTokens.accent(for: .dark) }

    private var chromeStyle: AnyShapeStyle {
        reduceTransparency
            ? AnyShapeStyle(Color.white.opacity(0.07))
            : AnyShapeStyle(.ultraThinMaterial)
    }

    var body: some View {
        ZStack {
            viewerBackdrop

            VStack(spacing: 0) {
                topBar
                stage
                if !stills.isEmpty {
                    filmstrip
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 16)
        }
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 960, idealWidth: 1180, minHeight: 620, idealHeight: 760)
        .background(Color(dokiHex: "0B0C0E"))
        .presentationBackground(Color(dokiHex: "0B0C0E"))
        .accessibilityIdentifier("detail-stills-viewer")
        .onAppear {
            if !stills.isEmpty {
                index = min(max(selection.index, 0), stills.count - 1)
            }
        }
        .onChange(of: stills.count) {
            if stills.isEmpty {
                index = 0
            } else {
                index = min(max(index, 0), stills.count - 1)
            }
        }
    }

    // MARK: - Backdrop

    private var viewerBackdrop: some View {
        ZStack {
            Color(dokiHex: "0B0C0E")

            if let still = currentStill {
                DokiBlurredArtworkView(
                    assetName: still.fixtureAsset,
                    title: subjectTitle,
                    accentHex: "8BB8C8",
                    remoteURL: still.fixtureAsset == nil ? still.thumbURL : nil,
                    pixelLimit: 160,
                    blurRadius: 46
                )
                .id(still.id)
                .scaleEffect(1.22)
                .opacity(0.66)
                .transition(.opacity)
            }

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.34), location: 0),
                    .init(color: .black.opacity(0.62), location: 0.5),
                    .init(color: .black.opacity(0.86), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.34), value: currentStill?.id)
    }

    // MARK: - Top Chrome

    private var topBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(subjectTitle)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("剧照")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.48))
            }

            Spacer(minLength: 12)

            Text(stills.isEmpty ? "0 / 0" : "\(safeIndex + 1) / \(stills.count)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.90))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.white.opacity(0.10), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.6)
                }
                .accessibilityIdentifier("detail-stills-position")

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.10), in: Circle())
                    .overlay {
                        Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.6)
                    }
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭剧照")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(chromeStyle, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.09), lineWidth: 0.6)
        }
        .padding(.bottom, 14)
    }

    // MARK: - Stage

    private var stage: some View {
        GeometryReader { geo in
            let availableWidth = max(1, geo.size.width - 128)
            let availableHeight = max(1, geo.size.height)
            let width = min(availableWidth, availableHeight * 16 / 9)
            let height = width * 9 / 16

            ZStack {
                if let still = currentStill {
                    DokiArtworkView(
                        assetName: still.fixtureAsset,
                        title: subjectTitle,
                        accentHex: "8BB8C8",
                        contentMode: .fit,
                        remoteURL: still.fixtureAsset == nil ? still.viewerURL : nil,
                        pixelLimit: 1280
                    )
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(.white.opacity(0.10), lineWidth: 0.7)
                    }
                    .shadow(color: .black.opacity(0.55), radius: 30, y: 18)
                    .accessibilityLabel("剧照 \(safeIndex + 1)，共 \(stills.count) 张")
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 42, weight: .light))
                        Text("剧照暂不可用")
                            .font(.headline)
                    }
                    .foregroundStyle(.white.opacity(0.55))
                }

                HStack {
                    navigationButton(
                        systemImage: "chevron.left",
                        label: "上一张剧照",
                        enabled: safeIndex > 0 && !stills.isEmpty
                    ) {
                        select(safeIndex - 1)
                    }
                    .keyboardShortcut(.leftArrow, modifiers: [])

                    Spacer(minLength: 0)

                    navigationButton(
                        systemImage: "chevron.right",
                        label: "下一张剧照",
                        enabled: !stills.isEmpty && safeIndex < stills.count - 1
                    ) {
                        select(safeIndex + 1)
                    }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                }
                .padding(.horizontal, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.bottom, 16)
    }

    private func navigationButton(
        systemImage: String,
        label: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(enabled ? .white : .white.opacity(0.25))
                .frame(width: 38, height: 38)
                .background(chromeStyle, in: Circle())
                .overlay {
                    Circle().strokeBorder(.white.opacity(enabled ? 0.14 : 0.05), lineWidth: 0.6)
                }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    // MARK: - Filmstrip

    private var filmstrip: some View {
        VStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 7) {
                        ForEach(Array(stills.enumerated()), id: \.element.id) { offset, still in
                            Button {
                                select(offset)
                            } label: {
                                DokiArtworkView(
                                    assetName: still.fixtureAsset,
                                    title: "",
                                    accentHex: "8BB8C8",
                                    remoteURL: still.fixtureAsset == nil ? still.thumbURL : nil,
                                    pixelLimit: 220
                                )
                                .frame(width: 92, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(
                                            offset == safeIndex ? accent : .white.opacity(0.08),
                                            lineWidth: offset == safeIndex ? 2 : 0.6
                                        )
                                }
                                .opacity(offset == safeIndex ? 1 : 0.50)
                            }
                            .buttonStyle(.plain)
                            .id(offset)
                            .accessibilityLabel("剧照 \(offset + 1)，共 \(stills.count) 张")
                            .accessibilityAddTraits(offset == safeIndex ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .frame(maxWidth: 980)
                .frame(height: 68)
                .background(chromeStyle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.white.opacity(0.08), lineWidth: 0.6)
                }
                .onAppear {
                    proxy.scrollTo(safeIndex, anchor: .center)
                }
                .onChange(of: safeIndex) { _, newValue in
                    if reduceMotion {
                        proxy.scrollTo(newValue, anchor: .center)
                    } else {
                        withAnimation(MacMotion.smooth) {
                            proxy.scrollTo(newValue, anchor: .center)
                        }
                    }
                }
            }

            Text("← → 切换 · Esc 关闭")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.42))
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    private func select(_ value: Int) {
        guard stills.indices.contains(value) else { return }
        if reduceMotion {
            index = value
        } else {
            withAnimation(MacMotion.smooth) {
                index = value
            }
        }
    }
}
