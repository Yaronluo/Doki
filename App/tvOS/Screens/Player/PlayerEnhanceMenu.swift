#if os(tvOS) || os(iOS)
import UIKit
import DokiVideoEnhance

/// Native `UIMenu` builder for real-time video super-resolution, shared by tvOS
/// (`PlayerMenuPresenter`) and iOS (`IOSPlayerScreen` B-plan `UIButton.menu`).
@MainActor
struct PlayerEnhanceMenu {
    let store: VideoEnhancementStore
    let platform: VideoEnhancementPlatform
    var keepsMenuPresented: Bool = true
    var includeSplitCompare: Bool = false
    var onChanged: () -> Void = {}
    var title: String = "画质"
    var includePictureControls: Bool = false
    var pictureFill: Bool = false
    var onTogglePicture: (() -> Void)? = nil

    func make() -> UIMenu {
        let iconName = store.hasAnyRequestedEnhancement ? "sparkles" : "wand.and.sparkles"
        let keepAttrs: UIMenuElement.Attributes = keepsMenuPresented ? [.keepsMenuPresented] : []

        let statusAction = UIAction(
            title: store.runtimeDecision.statusSummary,
            image: UIImage(systemName: store.runtimeDecision.isActive ? "checkmark.circle" : "info.circle"),
            identifier: .init("doki.player.enhance.status"),
            attributes: [.disabled]
        ) { _ in }

        let presetActions = VideoEnhancementPreset.allCases.map { preset in
            UIAction(
                title: preset.title,
                subtitle: preset.menuSubtitle(for: platform),
                identifier: .init("doki.player.enhance.preset.\(preset.rawValue)"),
                attributes: keepAttrs,
                state: store.preset == preset ? .on : .off
            ) { _ in
                store.preset = preset
                onChanged()
            }
        }
        let presetSection = UIMenu(
            title: "画质档位",
            identifier: .init("doki.player.enhance.presets"),
            options: .displayInline,
            children: presetActions
        )

        var children: [UIMenuElement] = [statusAction]
        if includePictureControls {
            let fitAction = UIAction(
                title: "适应屏幕",
                identifier: .init("doki.player.picture.fit"),
                attributes: keepAttrs,
                state: pictureFill ? .off : .on
            ) { _ in
                if pictureFill { onTogglePicture?() }
            }
            let fillAction = UIAction(
                title: "填充全屏",
                identifier: .init("doki.player.picture.fill"),
                attributes: keepAttrs,
                state: pictureFill ? .on : .off
            ) { _ in
                if !pictureFill { onTogglePicture?() }
            }
            children.append(UIMenu(
                title: "画面比例",
                subtitle: pictureFill ? "填充" : "适应",
                image: UIImage(systemName: "aspectratio"),
                identifier: .init("doki.player.enhance.picture"),
                children: [fitAction, fillAction]
            ))
        }
        children.append(presetSection)

        if store.hasAnyRequestedEnhancement {
            var compareItems: [UIMenuElement] = []
            if includeSplitCompare {
                compareItems.append(
                    UIAction(
                        title: "左右分屏对比",
                        subtitle: store.compareSplitEnabled ? "拖动分割线对比超分与原画" : nil,
                        image: UIImage(systemName: "rectangle.split.2x1"),
                        identifier: .init("doki.player.enhance.split"),
                        attributes: keepAttrs,
                        state: store.compareSplitEnabled ? .on : .off
                    ) { _ in
                        store.isHoldingOriginal = false
                        store.compareSplitEnabled.toggle()
                        onChanged()
                    }
                )
            }
            compareItems.append(
                UIAction(
                    title: "查看原画对比",
                    subtitle: store.isHoldingOriginal ? "当前显示未超分原画" : "临时切回原画确认差异",
                    image: UIImage(systemName: "eye"),
                    identifier: .init("doki.player.enhance.hold-original"),
                    attributes: keepAttrs,
                    state: store.isHoldingOriginal ? .on : .off
                ) { _ in
                    store.toggleHoldOriginal()
                    onChanged()
                }
            )
            children.append(
                UIMenu(
                    title: "画面对比",
                    identifier: .init("doki.player.enhance.compare"),
                    options: .displayInline,
                    children: compareItems
                )
            )
        }

        let debandAction = UIAction(
            title: "动漫去色带（Deband）",
            subtitle: store.debandingEnabled ? "平滑天空与渐变暗部梯纹" : nil,
            image: UIImage(systemName: "checkerboard.rectangle"),
            identifier: .init("doki.player.enhance.deband"),
            attributes: keepAttrs,
            state: store.debandingEnabled ? .on : .off
        ) { _ in
            store.debandingEnabled.toggle()
            onChanged()
        }

        let hdrSupported = store.isHDRDisplayAvailable
        let hdrOff = UIAction(
            title: "关闭（SDR 原生直出）",
            identifier: .init("doki.player.enhance.hdr.off"),
            attributes: keepAttrs,
            state: !store.sdrToHDR ? .on : .off
        ) { _ in
            store.sdrToHDR = false
            onChanged()
        }
        let hdrLevels = HDRStrength.allCases.map { strength in
            var attrs = keepAttrs
            if !hdrSupported { attrs.insert(.disabled) }
            return UIAction(
                title: strength.title,
                subtitle: hdrSupported ? strength.menuSubtitle(for: platform) : "当前屏幕无 HDR 余量",
                identifier: .init("doki.player.enhance.hdr.\(strength.rawValue)"),
                attributes: attrs,
                state: (store.sdrToHDR && store.hdrStrength == strength) ? .on : .off
            ) { _ in
                store.hdrStrength = strength
                store.sdrToHDR = true
                onChanged()
            }
        }
        let hdrTitle = platform == .tvOS ? "HDR 高光增强（HLG）" : "HDR 高光增强（EDR）"
        let hdrSubtitle: String = if !hdrSupported {
            "当前屏幕不支持"
        } else {
            store.sdrToHDR ? store.hdrStrength.title : "关闭"
        }
        let hdrMenu = UIMenu(
            title: hdrTitle,
            subtitle: hdrSubtitle,
            image: UIImage(systemName: "sun.max.fill"),
            identifier: .init("doki.player.enhance.hdr"),
            children: [hdrOff] + hdrLevels
        )

        let colorActions = VideoColorStyle.allCases.map { style in
            UIAction(
                title: style.title,
                subtitle: style.subtitle,
                identifier: .init("doki.player.enhance.color.\(style.rawValue)"),
                attributes: keepAttrs,
                state: store.colorStyle == style ? .on : .off
            ) { _ in
                store.colorStyle = style
                onChanged()
            }
        }
        let colorMenu = UIMenu(
            title: "色彩风格",
            subtitle: store.colorStyle.compactTitle,
            image: UIImage(systemName: "paintpalette"),
            identifier: .init("doki.player.enhance.color"),
            children: colorActions
        )

        children.append(
            UIMenu(
                title: "HDR 与色彩",
                identifier: .init("doki.player.enhance.post"),
                options: .displayInline,
                children: [hdrMenu, colorMenu, debandAction]
            )
        )

        let thermalGuardAction = UIAction(
            title: "自动温控与掉帧保护",
            subtitle: store.autoThermalProtection ? "过热或高负载时自动降档保流畅" : "已关闭，按所选档位全速运行",
            image: UIImage(systemName: store.autoThermalProtection ? "thermometer.medium" : "thermometer.medium.slash"),
            identifier: .init("doki.player.enhance.thermal-guard"),
            attributes: keepAttrs,
            state: store.autoThermalProtection ? .on : .off
        ) { _ in
            store.autoThermalProtection.toggle()
            onChanged()
        }
        children.append(
            UIMenu(
                title: "",
                identifier: .init("doki.player.enhance.advanced"),
                options: .displayInline,
                children: [thermalGuardAction]
            )
        )

        return UIMenu(
            title: title,
            image: UIImage(systemName: iconName),
            identifier: .init("doki.player.enhance"),
            children: children
        )
    }
}
#endif
