import SwiftUI
import DokiAppCore
import DokiUI

/// Immersive 16:9 TMDB still viewer. The image itself owns left/right paging
/// so the Siri Remote can browse without stepping through a button row first;
/// Down reaches the native system buttons.
struct DetailStillViewer: View {
    @Bindable var model: AppModel
    let selection: SubjectStillViewerSelection
    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @FocusState private var imageFocused: Bool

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
    private var current: SubjectStill? {
        guard stills.indices.contains(safeIndex) else { return nil }
        return stills[safeIndex]
    }

    var body: some View {
        ZStack {
            Color(dokiHex: "0B0C10").ignoresSafeArea()
            VStack(spacing: 22) {
                HStack(alignment: .firstTextBaseline) {
                    Text("剧照")
                        .font(.system(size: 34, weight: .semibold))
                        .accessibilityIdentifier("detail-stills-viewer")
                    Spacer()
                    Text(stills.isEmpty ? "0 / 0" : "\(safeIndex + 1) / \(stills.count)")
                        .font(.system(size: 21, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("detail-stills-position")
                }
                .foregroundStyle(.white)

                Group {
                    if let current {
                        GeometryReader { geo in
                            let width = min(geo.size.width, geo.size.height * 16 / 9)
                            DokiArtworkView(
                                assetName: current.fixtureAsset,
                                title: "",
                                accentHex: "8BB8C8",
                                contentMode: .fit,
                                remoteURL: current.fixtureAsset == nil ? current.viewerURL : nil,
                                pixelLimit: 1280
                            )
                            .frame(width: width, height: width * 9 / 16)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .focusable()
                            .focused($imageFocused)
                            .focusEffectDisabled(true)
                            .onMoveCommand { direction in
                                switch direction {
                                case .left: go(-1)
                                case .right: go(1)
                                default: break
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else {
                        VStack(spacing: 14) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 54, weight: .light))
                            Text("剧照暂不可用")
                                .font(.system(size: 24, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }

                HStack(spacing: 26) {
                    Button {
                        go(-1)
                    } label: {
                        Label("上一张", systemImage: "chevron.left")
                    }
                    .disabled(safeIndex <= 0 || stills.isEmpty)

                    Button("关闭") { dismiss() }

                    Button {
                        go(1)
                    } label: {
                        Label("下一张", systemImage: "chevron.right")
                    }
                    .disabled(stills.isEmpty || safeIndex >= stills.count - 1)
                }
                .font(.system(size: 22, weight: .semibold))
                .tint(.white)

                Text("左右键切换剧照 · Menu 返回作品详情")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .padding(.horizontal, 64)
            .padding(.vertical, 42)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { imageFocused = !stills.isEmpty }
        .onExitCommand { dismiss() }
    }

    private func go(_ delta: Int) {
        guard !stills.isEmpty else { return }
        index = min(max(safeIndex + delta, 0), stills.count - 1)
    }
}
