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
    var subjectID: String? = nil
    var onOpenFineTune: (() -> Void)? = nil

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

        let debandActions = DebandStrength.allCases.map { strength in
            UIAction(
                title: strength.title,
                subtitle: strength.subtitle,
                identifier: .init("doki.player.enhance.deband.\(strength.rawValue)"),
                attributes: keepAttrs,
                state: store.debandStrength == strength ? .on : .off
            ) { _ in
                store.debandStrength = strength
                onChanged()
            }
        }
        let debandMenu = UIMenu(
            title: "动漫去色带（Deband）",
            subtitle: store.debandStrength.compactTitle,
            image: UIImage(systemName: "checkerboard.rectangle"),
            identifier: .init("doki.player.enhance.deband"),
            children: debandActions
        )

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
        var hdrChildren: [UIMenuElement] = [hdrOff] + hdrLevels
        if platform == .tvOS && hdrSupported {
            hdrChildren.append(
                UIAction(
                    title: "杜比视界 8.4 动态元数据",
                    subtitle: store.hdrDynamicMetadataEnabled ? "逐帧生成并附加 DV 8.4 动态映射" : "仅使用标准 BT.2020 HLG",
                    image: UIImage(systemName: "sparkles.tv"),
                    identifier: .init("doki.player.enhance.hdr.dv84"),
                    attributes: keepAttrs,
                    state: store.hdrDynamicMetadataEnabled ? .on : .off
                ) { _ in
                    store.hdrDynamicMetadataEnabled.toggle()
                    onChanged()
                }
            )
        }
        let hdrTitle = platform == .tvOS ? "HDR 高光增强（HLG / DV8.4）" : "HDR 高光增强（EDR）"
        let hdrSubtitle: String = if !hdrSupported {
            "当前屏幕不支持"
        } else if store.sdrToHDR {
            platform == .tvOS && store.hdrDynamicMetadataEnabled
                ? "\(store.hdrStrength.title) · DV8.4"
                : store.hdrStrength.title
        } else {
            "关闭"
        }
        let hdrMenu = UIMenu(
            title: hdrTitle,
            subtitle: hdrSubtitle,
            image: UIImage(systemName: "sun.max.fill"),
            identifier: .init("doki.player.enhance.hdr"),
            children: hdrChildren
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

        var postChildren: [UIMenuElement] = [hdrMenu, colorMenu, debandMenu]
        if let onOpenFineTune {
            postChildren.append(
                UIAction(
                    title: store.fineTune.isNeutral ? "画质与色彩微调…" : "画质与色彩微调（已自定义）",
                    image: UIImage(systemName: "slider.horizontal.3"),
                    identifier: .init("doki.player.enhance.finetune")
                ) { _ in
                    onOpenFineTune()
                }
            )
        }

        children.append(
            UIMenu(
                title: "HDR 与色彩",
                identifier: .init("doki.player.enhance.post"),
                options: .displayInline,
                children: postChildren
            )
        )

        let antiRingAction = UIAction(
            title: "边缘抗振铃 / 去白边",
            subtitle: store.antiRingingEnabled ? "抑制超分与锐化带来的边缘光晕" : "已关闭",
            image: UIImage(systemName: "lines.measurement.horizontal"),
            identifier: .init("doki.player.enhance.antiring"),
            attributes: keepAttrs,
            state: store.antiRingingEnabled ? .on : .off
        ) { _ in
            store.antiRingingEnabled.toggle()
            onChanged()
        }

        let autoCropAction = UIAction(
            title: "自动裁切影院黑边",
            subtitle: store.autoCropLetterbox ? "检测到上下/左右固定黑边时平滑铺满" : "保持原始画幅",
            image: UIImage(systemName: "crop"),
            identifier: .init("doki.player.enhance.autocrop"),
            attributes: keepAttrs,
            state: store.autoCropLetterbox ? .on : .off
        ) { _ in
            store.autoCropLetterbox.toggle()
            onChanged()
        }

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

        var advancedItems: [UIMenuElement] = [antiRingAction, autoCropAction, thermalGuardAction]
        if let subjectID, !subjectID.isEmpty {
            let hasSaved = store.hasSavedProfile(for: subjectID)
            advancedItems.append(
                UIAction(
                    title: hasSaved ? "清除本作品记忆画质" : "为本作品记住当前画质",
                    subtitle: hasSaved ? "已单独保存，点按恢复跟随全局" : "下次播放本作自动恢复此画质组合",
                    image: UIImage(systemName: hasSaved ? "bookmark.slash" : "bookmark"),
                    identifier: .init("doki.player.enhance.subject-profile"),
                    attributes: keepAttrs,
                    state: hasSaved ? .on : .off
                ) { _ in
                    if hasSaved {
                        store.clearSavedProfile(for: subjectID)
                    } else {
                        store.saveCurrentProfile(for: subjectID)
                    }
                    onChanged()
                }
            )
        }

        children.append(
            UIMenu(
                title: "",
                identifier: .init("doki.player.enhance.advanced"),
                options: .displayInline,
                children: advancedItems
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
