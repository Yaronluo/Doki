import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Appearance option list on its own settings page.
struct AppearanceSettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        SettingsPage(
            title: "外观",
            subtitle: "选择这台电视上的界面外观。"
        ) {
            SettingsPanel {
                SettingsGroup(footer: "跟随系统时使用 Apple TV 的外观设置。") {
                    ForEach(AppearanceMode.allCases) { mode in
                        SettingsChoiceRowButton(
                            title: mode.title,
                            selected: model.appearanceMode == mode,
                            identifier: "appearance-\(mode.rawValue)"
                        ) {
                            model.appearanceMode = mode
                        }
                    }
                }

                SettingsGroup(title: "OLED 与动效", footer: "极简模式或纯黑 OLED 背景有助于老型号 Apple TV 流畅浏览。") {
                    SettingsToggleRow(
                        title: "深色模式纯黑背景（OLED）",
                        isOn: $model.pureBlackDark,
                        identifier: "appearance-pure-black"
                    )
                    SettingsChoiceLink(
                        title: "视觉效果强度",
                        valueText: model.visualEffectsLevel.title,
                        options: DokiVisualEffectsLevel.allCases.map {
                            SettingsChoice(title: $0.title, value: $0)
                        },
                        selection: $model.visualEffectsLevel
                    )
                    SettingsChoiceLink(
                        title: "加载动效",
                        valueText: model.loadingAnimationStyle.title,
                        options: DokiLoadingAnimationStyle.allCases.map {
                            SettingsChoice(title: $0.title, value: $0)
                        },
                        selection: $model.loadingAnimationStyle
                    )
                }
            }
        }
    }
}
