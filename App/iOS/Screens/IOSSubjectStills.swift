import SwiftUI
import DokiAppCore
import DokiUI

struct IOSSubjectStillsRail: View {
    @Bindable var model: AppModel
    let subjectID: String
    let onSelect: (Int) -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let stills = model.subjectStills(for: subjectID)
        if !stills.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("剧照")
                        .font(.system(size: 19, weight: .semibold))
                    Text("共 \(stills.count) 张")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if stills.count > 1 {
                        Button {
                            onSelect(0)
                        } label: {
                            HStack(spacing: 4) {
                                Text("全部 \(stills.count) 张")
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("查看全部 \(stills.count) 张剧照")
                    }
                }
                .padding(.horizontal, 20)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(stills.enumerated()), id: \.element.id) { index, still in
                            Button {
                                onSelect(index)
                            } label: {
                                IOSSubjectStillCard(
                                    still: still,
                                    fixtureAsset: model.usesFixtures ? still.fixtureAsset : nil
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("剧照 \(index + 1)，共 \(stills.count) 张")
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .accessibilityIdentifier("detail-stills-rail")
            }
        }
    }
}

private struct IOSSubjectStillCard: View {
    let still: SubjectStill
    let fixtureAsset: String?

    @Environment(\.colorScheme) private var scheme

    private static let width: CGFloat = 300
    private static let height: CGFloat = 169

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        DokiArtworkView(
            assetName: fixtureAsset,
            title: "",
            accentHex: "8BB8C8",
            remoteURL: fixtureAsset == nil ? still.thumbURL : nil,
            pixelLimit: 780
        )
        .frame(width: Self.width, height: Self.height)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10),
                lineWidth: 0.6
            )
        }
    }
}

struct IOSSubjectStillViewer: View {
    @Bindable var model: AppModel
    let selection: SubjectStillViewerSelection

    @Environment(\.dismiss) private var dismiss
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

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if stills.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 46, weight: .light))
                    Text("剧照暂不可用")
                        .font(.headline)
                }
                .foregroundStyle(.secondary)
            } else {
                TabView(selection: $index) {
                    ForEach(Array(stills.enumerated()), id: \.element.id) { offset, still in
                        GeometryReader { geo in
                            let width = min(geo.size.width, geo.size.height * 16 / 9)
                            DokiArtworkView(
                                assetName: still.fixtureAsset,
                                title: "",
                                accentHex: "8BB8C8",
                                contentMode: .fit,
                                remoteURL: still.fixtureAsset == nil ? still.viewerURL : nil,
                                pixelLimit: 1280
                            )
                            .frame(width: width, height: width * 9 / 16)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .tag(offset)
                        .accessibilityLabel("剧照 \(offset + 1)，共 \(stills.count) 张")
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
            }

            VStack {
                HStack(alignment: .center, spacing: 12) {
                    Text(stills.isEmpty ? "0 / 0" : "\(safeIndex + 1) / \(stills.count)")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.46), in: Capsule())
                        .accessibilityIdentifier("detail-stills-position")

                    Spacer()

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(.black.opacity(0.46), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭剧照")
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Spacer()

                if stills.count > 1 {
                    Text("左右滑动切换剧照")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .padding(.bottom, 10)
                }
            }
        }
        .statusBarHidden(true)
        .onAppear {
            if !stills.isEmpty {
                index = min(max(selection.index, 0), stills.count - 1)
            }
        }
    }
}
