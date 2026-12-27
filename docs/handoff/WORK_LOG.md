# 工作记录

> 仅保留近期活跃批次；更早历史（2026-10 至 2026-12-18）已归档至 [WORK_LOG-archive.md](../archive/WORK_LOG-archive.md)。

## 2026-12-27 · VIDEO-FREEZE-FIX-001 · 三端「画面定格但声音继续」系统性根治与自愈链路

- 需求与背景：用户反馈在 iPhone 端关闭画质增强播放部分片源时，偶发视频画面定格不动但声音正常继续变化、需要手动拉进度条才恢复；排查确认问题源于 iOS/macOS 无条件常驻挂载带 `kCVPixelBufferMetalCompatibilityKey` 的 `AVPlayerItemVideoOutput`、HLS 分片边界与去广告 PTS 解析偏差、现有 `SilentStallRescueTracker` 对“音频推进但视频停摆”盲区，以及开启画质增强时 `suppressesPlayerRendering` 缺少帧停更看门狗与 iOS 前后台保护。
- 核心改动：
  - **移除常驻 `AVPlayerItemVideoOutput` 副作用（[`IOSPlayerScreen.swift`](../../App/iOS/Player/IOSPlayerScreen.swift)、[`MacPlayerSupportViews.swift`](../../App/macOS/Player/MacPlayerSupportViews.swift)、[`PlaybackScreenshotComposer.swift`](../../App/AppleShared/Playback/PlaybackScreenshotComposer.swift)、[`IOSPlayerFrameBridge.swift`](../../App/iOS/Player/IOSPlayerFrameBridge.swift)、[`VideoEnhancementSession.swift`](../../Packages/DokiVideoEnhance/Sources/DokiVideoEnhance/VideoEnhancementSession.swift)）**：新增 `VideoEnhancementOutputRegistry.acquireVideoOutput` / `releaseTemporaryVideoOutput`，移除 iOS 与 macOS 播放就绪时的无条件挂载，改为仅在手动截图/AI 截帧时短暂按需挂载并在关闭画质增强时立即卸载，让默认播放与 tvOS 一样保持纯原生零拷贝 `AVPlayerLayer` 路径。
  - **零侵入「有声无画」自动监测与自愈（[`SilentStallDetector.swift`](../../Packages/DokiPlayback/Sources/DokiPlayback/SilentStallDetector.swift)、[`PlayerViewModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/PlayerViewModel.swift)）**：新增 `VideoFreezeRescueTracker`，零渲染侵入监测 `AVPlayerItemTrack.currentVideoFrameRate`（在观测到正常渲染帧率 ≥1 fps 后若音频时钟持续前进但视频帧率跌零 ≥2.5s，即便 `numberOfDroppedVideoFrames == 0` 也能捕获静默解码停摆），同时复用现有 1.5s `accessLog()` 轮询采样 `numberOfDroppedVideoFrames` 并结合新增 `errorLog` 与外部帧时钟硬信号；触发后自动执行正向容差原位微 Seek `refreshVideoPipeline()`（`+50ms`、`toleranceBefore = .zero`、`toleranceAfter = 0.5s`）刷新 VideoToolbox（带 20s 冷却与最多 2 次限流，PiP/后台/AirPlay 自动静默保护）；微 Seek 耗尽且当前代理命中去广告删段时自动关闭本线路去广告并原位重载一次；还原 1.0× 倍速使用 `.timeDomain` 默认路径，仅非 1.0× 启用 `.spectral`。
  - **HLS 过滤加固、画质增强帧看门狗与三端接线（[`HLSManifestFilter.swift`](../../Packages/DokiPlayback/Sources/DokiPlayback/HLSManifestFilter.swift)、[`VideoEnhancementSession.swift`](../../Packages/DokiVideoEnhance/Sources/DokiVideoEnhance/VideoEnhancementSession.swift)、[`MetalVideoCanvasView.swift`](../../App/AppleShared/Playback/MetalVideoCanvasView.swift)、[`MacPlayerScreen.swift`](../../App/macOS/Player/MacPlayerScreen.swift)、[`PlayerScreen.swift`](../../App/tvOS/Screens/Player/PlayerScreen.swift)）**：`extractFirstMPEGTSPTS` 优先解析视频流 PES（`0xE0...0xEF`）PTS；`VideoEnhancementSession` 新增 `VideoFrameFreshnessWatchdog`（≥1.2s 直接探测 `item.currentTime()`、≥2.0s 立即释放 `suppressesPlayerRendering` 退回原生层并回报 `PlayerViewModel`）；iOS 补齐 `scenePhase == .active`、PiP 状态同步、前后台通知暂停 Metal 与 `AVAudioSession.mediaServicesWereResetNotification` 恢复；三端均记录视频定格自愈诊断日志。
- 验证：
  - 共享包主机单测：`DokiAppCore` **285/285**、`DokiPlayback` **63/63**、`DokiVideoEnhance` **17/17**（合计 **365/365** 全绿，覆盖 `VideoFreezeRescueTracker` 实时帧率跌零与丢帧升级/冷却/去广告降级、视频 PES PTS 优先提取、`VideoFrameFreshnessWatchdog`、按需临时 `VideoOutput` 挂卸与 `refreshVideoPipeline` 安全空态）。
  - 三端定向单测与实看：iOS `DokiiOSTests/PlayModelTests` + `PlaybackIdleTimerTests` **9/9** + iPhone 17 模拟器关闭增强实播截图/5 秒录屏实看（fixture 演示源，画面流畅推进无定格）、macOS `DokiMacTests/PlayModelTests` **15/15**、tvOS `DokiTVTests/TVPlayerAudioAndPanelsTests` **9/9** 全绿。
  - 收口门禁：`acceptance.py check VIDEO-FREEZE-FIX-001`、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`local-cleanup.sh --check` 全绿。

## 2026-12-27 · MAC-AI-UI-POLISH-001 · macOS 端全站 AI 按钮与 Muse 风格看板娘聊天页视觉重设计

- 需求与背景：用户截图反馈 macOS 端搜索页「AI 搜索」按钮、看板娘主视图与详情页右侧 `.inspector` 抽屉样式简陋（双层套娃灰框、单色黑星星、窄栏 `DeepSeek...` 硬截断、满屏省略号与扁平灰输入框），并进一步指定聊天页对齐 Muse Mac 端（与 iOS `IOSAIChatView` 同源的居中悬浮头像名牌、渐进边缘羽化、极简哑光气泡与底部悬浮纯白单行胶囊输入框）。
- 核心改动：
  - **统一 macOS AI 设计组件（[`MacAIComponents.swift`](../../App/macOS/DesignSystem/MacAIComponents.swift)）**：新增 `MacAIStyle`（Muse 极简浅/深画布、无边框哑光气泡、悬浮胶囊阴影与聚焦态规范）、`MacAIStageBackdrop`、`MacAIEdgeBlurVeil`（顶/底渐进羽化遮罩）、`MacAIMuseAvatarMenu`（居中悬浮圆形头像 + 流式光晕 + 重叠纯白名牌胶囊 + 一站式人设/茶话会/模型菜单）、`MacAIFloatingGlassPill`、`MacAIToolbarButton`（原生玻璃工具栏看板娘圆形头像球/渐变星芒）、`MacAISearchToggleToolbarButton`（独立玻璃胶囊 + 头像微光环与高对比樱花开启态）、`MacAIHoverCircleButton` / `MacAIHoverCircleMenu` 与 `MacAIStarterPromptCard`。
  - **工具栏入口升级（[`MacSearchView.swift`](../../App/macOS/Screens/MacSearchView.swift)、[`MacSubjectDetailView.swift`](../../App/macOS/Screens/MacSubjectDetailView.swift)、[`MacStudioProfileView.swift`](../../App/macOS/Screens/MacStudioProfileView.swift)、[`MacCalendarView.swift`](../../App/macOS/Screens/MacCalendarView.swift)）**：搜索页「AI 搜索」拆为独立 `ToolbarItem` 并移除多余 `ToolbarSpacer(.flexible)`（消除卡在工具栏正中的割裂排版，左对齐与「搜索」标题呼应，空态隐藏多余的「列表/海报墙」视图切换器，仅在有检索词时按需展示）；详情/厂牌/放送页「问看板娘」统一替换为 `MacAIToolbarButton`。
  - **看板娘主视图与右侧 `.inspector` 抽屉 Muse 化重构与流畅度治理（[`MacAIChatView.swift`](../../App/macOS/Screens/MacAIChatView.swift)、[`MacRootView.swift`](../../App/macOS/MacRootView.swift)、[`MacSubjectDetailComponents.swift`](../../App/macOS/Screens/MacSubjectDetailComponents.swift)、[`MacSubjectDetailView.swift`](../../App/macOS/Screens/MacSubjectDetailView.swift)）**：主视图移除左上冗余工具栏药丸，配合 `.toolbarBackground(.hidden, for: .windowToolbar)` 与 `.scrollEdgeEffectHidden(true, for: .top)` 将居中悬浮 `MacAIMuseAvatarMenu` 无裁切融入透明标题栏，右上仅保留简洁原生玻璃动作；右侧 `.inspector` 抽屉贯通顶部安全区消除顶部异色带，展开时通过 `@Observable` `MacAICompanionHostState` 环境直注将详情/厂牌/放送页的 3 枚工具栏按钮自动迁回左侧内容区右上角原生 Liquid Glass `MacInColumnGlassActionBar`（与 `<` 返回键齐平，彻底清空右侧抽屉顶部）；对 `MacSubjectDetailView.measuredWidth` 与 `MacDetailPane.detailSize` 做 150ms 缩放防抖、去掉 `MacAIEdgeBlurVeil` 两层全宽 `.ultraThinMaterial` 离屏模糊并补齐抽屉历史消息次帧延迟挂载，根治点击 AI 头像展开抽屉时的每帧重建掉帧卡顿。对话流改为单角色去重复小头像、Muse 无边框哑光气泡、桌面端气泡右侧 Hover 轻操作条与居中时间戳；底部升级为浮在底雾之上的纯白单行胶囊输入框（左 `+` 菜单、右深度思考/樱花-紫罗兰渐变发送键）。
  - **全站次级 AI 控件对齐（[`MacPlayerAICompanionDrawer.swift`](../../App/macOS/Player/MacPlayerAICompanionDrawer.swift)、[`MacAIPersonaSheet.swift`](../../App/macOS/Screens/MacAIPersonaSheet.swift)、[`SharedAITranslationComponents.swift`](../../App/AppleShared/AI/SharedAITranslationComponents.swift)）**：播放器陪看快捷行升级为柔彩图标 Hover 卡片、角色契约卡片接入 `MacAIStyle` 阴影层次、macOS 翻译胶囊补齐 Hover 反馈。
- 验证：
  - macOS 单元测试与浅/深色快照：`DokiMacTests/AICompanionMacTests` **5/5** 全绿（`runs/xctest-1b30f97ecdbd.json`，实看浅/深色 Muse 对话流、396pt 抽屉与播放器陪看抽屉快照，fixture 数据）。
  - macOS 真实联网实图（`cua-driver` 后台驱动未带 `--demo-fixtures` 的 Debug `Doki.app`，`runs/cua-*.json`）：实看搜索页 AI 搜索关闭/开启双态、看板娘主视图居中无裁切悬浮头像+空态/输入态渐变发送键、详情页工具栏看板娘头像球与右侧 Muse 抽屉（实图迷你海报上下文卡+2 行完整快捷卡片）。
  - iOS 零回归：`DokiiOSTests/AICompanionIOSTests` **14/14** 全绿（`runs/xctest-275e23459a95.json`）。
  - 收口门禁与安装：`acceptance.py check MAC-AI-UI-POLISH-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿；已按用户授权构建并覆盖安装最新 `Personal` 优化版 `~/Applications/Doki.app`（`106M`）。

## 2026-12-27 · MAC-TV-AI-QA-001 · 真实 DeepSeek 全链路体验实测与 22 处 macOS / tvOS / 共享 AI 缺陷集中治理

- 需求与背景：用户安装 Mac 端后反馈多处界面与交互缺陷，并提供临时 DeepSeek API Key 要求对所有 AI 功能做真实端到端实测与集中修复。
- 实测定位与核心修复：
  - **macOS 原生设置与表单（[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)、[`MacAIPersonaSheet.swift`](../../App/macOS/Screens/MacAIPersonaSheet.swift)）**：移除 macOS 上触发系统「选取密码」AutoFill 弹窗的 `.textContentType(.password)`；在 macOS 分组 `Form` 改用 `LabeledContent` + 右侧圆角 `SecureField`/紧凑 `.controlSize(.small)` 按钮（消除左挤输入框与巨型全宽灰条按钮）；修复记忆与自定义人设表单的 `TextField` `prompt:` 占位符。
  - **macOS 主视图顶栏、侧边栏与原生 `.inspector`（[`MacRootView.swift`](../../App/macOS/MacRootView.swift)、[`MacAIChatView.swift`](../../App/macOS/Screens/MacAIChatView.swift)、[`MacSubjectDetailView.swift`](../../App/macOS/Screens/MacSubjectDetailView.swift)、[`MacStudioProfileView.swift`](../../App/macOS/Screens/MacStudioProfileView.swift)、[`MacCalendarView.swift`](../../App/macOS/Screens/MacCalendarView.swift)）**：主视图将人设/模型切换、搜索、新话题与设置收拢进原生 `.toolbar`（消除 52pt 空白双顶栏与模型胶囊多余留白）；侧边栏「看板娘」改用原生 `Label` + 主题色图标确保激活/非激活双态高对比；随页上下文抽屉由 `ZStack` 浮层升级为 `NavigationSplitView` 原生 `.inspector` 并压缩窄栏头部消除右边缘裁切、打开自动滚底；修复浅色模式抽屉误用播放器暗底 `.compact` Markdown 样式导致「白底白字不可见」的严重视觉缺陷；修复从看板娘跳进详情再点「问看板娘」跳回旧 Tab、全屏展开未清空 `mainChatPath`、切换侧栏残留旧抽屉、`⌘J` 未按当前页开抽屉、`Esc` 未关抽屉、`⌘V` 未绑定图片粘贴、中文输入法 IME `Enter` 选词误发送与 `⌘F` 轻搜索框大面积空白/摘要未居中命中词。
  - **macOS & tvOS AI 搜索（[`MacSearchView.swift`](../../App/macOS/Screens/MacSearchView.swift)、[`SearchView.swift`](../../App/tvOS/Screens/Search/SearchView.swift)）**：统一 AI 番剧与影人/厂牌卡高度（`264×96`）；当 AI 联想有核验结果而精确词条为 0 时，顶栏改显 `AI 联想 N 项` 并将巨型「没有找到相关结果」空态替换为轻提示条。
  - **macOS 播放器陪看（[`MacPlayerScreen.swift`](../../App/macOS/Player/MacPlayerScreen.swift)、[`MacPlayerAICompanionDrawer.swift`](../../App/macOS/Player/MacPlayerAICompanionDrawer.swift)）**：将 `activeDrawer != .ai` 纳入 `shortcutsEnabled` 彻底消除陪看打字触发 `a`/`f`/`d`/`s`/`m`/`space` 等播放器快捷键，并补齐中文 IME `hasMarkedText()` 防护。
  - **tvOS AI 精修（[`TVPlayerAIGuidePanel.swift`](../../App/tvOS/Screens/Player/TVPlayerAIGuidePanel.swift)、[`TVAISettingsView.swift`](../../App/tvOS/Screens/Settings/TVAISettingsView.swift)、[`LocalWebRemoteServer.swift`](../../App/tvOS/Services/LocalWebRemoteServer.swift)）**：切预设前先 `stopStreaming()`、补齐失败错误展示与 10-foot 聚焦白边缩放、设置页补展示 `modelDiscoveryError`、修正手机助手 HTML 重复章节编号（`4.` → `5.`）。
- 验证：
  - 真实联网 DeepSeek + `cua-driver` 端到端实测（`runs/cua-*.json`，真实数据）：实测通过设置测试连接（`119 ms`）、记忆写入、主视图深度思考+工具调用+京阿尼富卡片、`⌘F` 居中摘要、详情页整季 26 集与声优日文长简介 AI 翻译、AI 搜索「孤独摇滚女主声优」实名核验 3 项、原生 `.inspector` 浅色模式清晰正文与无遮挡排版、播放器实播《葬送的芙莉莲》第 1 话实时截帧看图识出老年辛美尔与芙莉莲、以及陪看输入 `afdsme test` 零快捷键误触。
  - 自动化回归：`DokiMacTests/AICompanionMacTests` **5/5**（新增 `MacAICompanionHostState` 路由防回退单测）、`DokiiOSTests/AICompanionIOSTests` **14/14**、`DokiTVTests/AICompanionTVTests` **3/3** 全绿。
  - 收口门禁与安装：`acceptance.py check MAC-TV-AI-QA-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿；并重新构建安装 `Personal` 优化版 `~/Applications/Doki.app`。

## 2026-12-26 · MAC-TV-AI-PARITY-001 · 全面参照 iPhone 端落地 macOS 100% 对等 AI 套件与 tvOS 客厅 10-foot AI 套件

- 需求与背景：在 iPhone 端 AI 能力已较完善的基础上，下沉 iOS/macOS 共用 AI UI 层以保持同源维护，在 macOS 端实现与 iPhone 端 100% 功能对等（并补齐桌面快捷键、剪贴板粘贴/拖放传图与右侧抽屉体验），在 tvOS 端按客厅 10-foot 遥控器体验精简落地高价值能力（扫码一键推密钥、日文资料翻译、AI 聚合搜索、播放器微吐槽与免打字 AI 导览）。
- 核心改动：
  - **共享 AI UI 下沉（`App/AppleShared/AI/`）**：新增 [`SharedAIPlatformBridge.swift`](../../App/AppleShared/AI/SharedAIPlatformBridge.swift)（跨平台剪贴板、`CGImage` JPEG 编解码与头像裁切、语义配色与共享组件）、[`SharedAIMarkdownView.swift`](../../App/AppleShared/AI/SharedAIMarkdownView.swift)、[`SharedAIProcessSection.swift`](../../App/AppleShared/AI/SharedAIProcessSection.swift)、[`SharedAIRichCards.swift`](../../App/AppleShared/AI/SharedAIRichCards.swift)（9 类富卡片）与 [`SharedAITranslationComponents.swift`](../../App/AppleShared/AI/SharedAITranslationComponents.swift)；[`IOSAIMarkdownView.swift`](../../App/iOS/Screens/IOSAIMarkdownView.swift)、[`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)、[`IOSAITranslationComponents.swift`](../../App/iOS/Screens/IOSAITranslationComponents.swift) 收敛为 `typealias` 保持 iOS 零回归；[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift) 放开 macOS 智能搜索配置并将羁绊记忆在 macOS 切为 `.sheet`。
  - **macOS 100% 对等 AI 套件**：[`MacSettingsView.swift`](../../App/macOS/Screens/MacSettingsView.swift) 新增第 8 标签页「看板娘」与 `.aiSettings` 路由；[`MacAIChatView.swift`](../../App/macOS/Screens/MacAIChatView.swift) 与 [`MacAIPersonaSheet.swift`](../../App/macOS/Screens/MacAIPersonaSheet.swift) 完整落地单一时间线、`⌘F` 轻搜索、软切新话题+撤销、66ms 流式思考/工具区、9 类富卡片、角色契约/JSON 导入导出、双人茶话会与 `Enter`/剪贴板粘贴/拖放图片；[`MacRootView.swift`](../../App/macOS/MacRootView.swift) 与 [`DokiMacApp.swift`](../../App/macOS/DokiMacApp.swift) 接入侧边栏「看板娘」主视图（`⌘⇧A`）与详情/厂牌/放送顶栏「问看板娘」（`⌘J`）触发的 396pt 右侧上下文抽屉；[`MacSearchView.swift`](../../App/macOS/Screens/MacSearchView.swift) 接入顶栏「AI 搜索」与顶部核验行；[`MacSubjectDetailView.swift`](../../App/macOS/Screens/MacSubjectDetailView.swift)、[`MacSubjectDetailComponents.swift`](../../App/macOS/Screens/MacSubjectDetailComponents.swift)、[`MacStudioProfileView.swift`](../../App/macOS/Screens/MacStudioProfileView.swift) 与 [`MacSecondaryPages.swift`](../../App/macOS/Screens/MacSecondaryPages.swift) 接入全站日文资料与整季分集批量翻译；[`MacPlayerAICompanionDrawer.swift`](../../App/macOS/Player/MacPlayerAICompanionDrawer.swift)、[`MacPlayerDrawers.swift`](../../App/macOS/Player/MacPlayerDrawers.swift)、[`MacPlayerChrome.swift`](../../App/macOS/Player/MacPlayerChrome.swift)、[`MacPlayerScreen.swift`](../../App/macOS/Player/MacPlayerScreen.swift) 与 [`PlaybackScreenshotComposer.swift`](../../App/AppleShared/Playback/PlaybackScreenshotComposer.swift) 扩展 4-Tab 陪看抽屉（`A`）、超分截帧提问与左下微吐槽气泡。
  - **tvOS 客厅 10-foot AI 套件**：[`TVAISettingsView.swift`](../../App/tvOS/Screens/Settings/TVAISettingsView.swift) 与 [`SettingsView.swift`](../../App/tvOS/Screens/Settings/SettingsView.swift) 新增自绘分组 AI 设置页，[`LocalWebRemoteServer.swift`](../../App/tvOS/Services/LocalWebRemoteServer.swift) 扩展 `POST /api/ai-config` 与手机端网页表单支持扫码一键推 API Key；[`TVAITranslationButton.swift`](../../App/tvOS/Components/TVAITranslationButton.swift) 接入 [`SubjectDetailView.swift`](../../App/tvOS/Screens/Subject/SubjectDetailView.swift)、[`DetailReadingSheet.swift`](../../App/tvOS/Screens/Subject/DetailReadingSheet.swift)、[`CreditDetailView.swift`](../../App/tvOS/Screens/Subject/CreditDetailView.swift) 与 [`TVStudioProfileView.swift`](../../App/tvOS/Screens/Discover/TVStudioProfileView.swift)；[`SearchView.swift`](../../App/tvOS/Screens/Search/SearchView.swift) Scope 栏新增可聚焦「AI 联想」与顶部横滑结果墙；[`TVPlayerAIGuidePanel.swift`](../../App/tvOS/Screens/Player/TVPlayerAIGuidePanel.swift) 与 [`PlayerScreen.swift`](../../App/tvOS/Screens/Player/PlayerScreen.swift) 扩展传输栏微吐槽开关、左下 10-foot 气泡及 AVKit Info 面板第 4 Tab「AI 导览」（4 项免打字预设问答）。
- 验证：
  - macOS 单元/离屏快照与真实联网实测：`DokiMacTests/AICompanionMacTests` + `BrowseModelTests` **19/19** 全绿（含浅/深色主视图、396pt 抽屉精修后、设置 Tab、播放器陪看抽屉+微吐槽快照实看，fixture 数据）；真实联网 Debug `Doki.app` 经 `cua-driver` 后台无抢鼠标实看看板娘主视图、详情页顶栏「问看板娘」+日文简介/11 集批量翻译胶囊、随页右侧上下文抽屉与搜索页顶栏「AI 搜索」开关（`runs/cua-df9131a1fe16.json`）。
  - iOS 零回归：`DokiiOSTests/AICompanionIOSTests` **14/14** 全绿（`runs/xctest-14392dd8f80b.json`）。
  - tvOS 单元/快照与实播验证：`DokiTVTests/AICompanionTVTests` + `TVPlayerAudioAndPanelsTests` **12/12** 全绿（`runs/xctest-04ce4daf8ae3.json`，实看浅/深色 AI 设置与播放器 AI 导览+微吐槽 10-foot 快照，fixture 数据），并在 tvOS Simulator 实播内置 `demo-subject-01` 第 1 话录屏核验（`tv-playback-verify.mp4`）。
  - 收口门禁：`acceptance.py check MAC-TV-AI-PARITY-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`scripts/local-cleanup.sh --check` 全绿；未执行 Git commit/push，未重装实体机与 `~/Applications/Doki.app`。

## 2026-12-26 · SEARCH-SPOTLIGHT-SCHEDULE-FIX-001 · 治理搜索「热门厂牌与影人」无图占位与首页「今日放送时刻」星期错位/重复角标/伪在追高亮

- 需求与背景：用户截图反馈两项视觉与数据异常：① 搜索页「热门厂牌与影人」中动态抓出的幕后制作人员（如「反田誠二」）因确实无照片显示灰色通用人头剪影，与旁侧透明厂牌 Logo 格格不入；② 首页「今日放送时刻」仅极少数番有时间（如 `01:00`），其余新番缺失时间且上下胶囊重复写着「今日放送」，其中某张卡片还突兀变为全套亮粉色并错标「今日在追」。
- 根因与核心改动（[`EntitySearch.swift`](../../Packages/DokiCore/Sources/DokiCore/EntitySearch.swift)、[`EntitySearchModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/EntitySearchModel.swift)、[`CatalogClient.swift`](../../Packages/DokiCore/Sources/DokiCore/CatalogClient.swift)、[`BangumiRoute.swift`](../../Packages/DokiCore/Sources/DokiCore/BangumiRoute.swift)、[`DiscoveryCuration.swift`](../../Packages/DokiCore/Sources/DokiCore/DiscoveryCuration.swift)、[`DiscoveryCurationModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/DiscoveryCurationModel.swift)、[`IOSSearchView.swift`](../../App/iOS/Screens/IOSSearchView.swift)、[`MacSearchView.swift`](../../App/macOS/Screens/MacSearchView.swift)、[`SearchView.swift`](../../App/tvOS/Screens/Search/SearchView.swift)、[`IOSDiscoverCurationCards.swift`](../../App/iOS/Screens/IOSDiscoverCurationCards.swift)、[`SharedDiscoverCurationComponents.swift`](../../App/AppleShared/Screens/SharedDiscoverCurationComponents.swift)、[`TVDiscoverCurationCards.swift`](../../App/tvOS/Screens/Discover/TVDiscoverCurationCards.swift)、[`DiscoverView.swift`](../../App/tvOS/Screens/Discover/DiscoverView.swift)）：
  - **搜索推荐位有图门禁 + Bangumi 占位图过滤 + 语义色首字徽章**：在 `CatalogSubject.approvedImage` 与 `BangumiRoutePolicy.imageURL` 统一过滤 Bangumi 内置占位图路径（`/img/no_icon*`、`/img/info_only*`，实测拦截 `反田誠二` 的粉色小电视 `TEXT ONLY` 图）；`EntitySearchModel` 与 `EntitySearchMatcher.featuredIdleEntities` 仅允许带真实头像/Logo 的动态条目进入「热门厂牌与影人」展示位（同时扩充 `searchSpotlightCreators` 22 人查找与 `curatedCreatorAvatars` 兜底）；新增 `SearchEntityResult.monogram` 并在 iOS/macOS/tvOS 搜索结果中将无头像人物的灰人剪影升级为职业语义色柔和圆形首字徽章。
  - **首页「今日放送时刻」星期编号修复、跨午夜解析与单/双胶囊治理**：修复 `DiscoveryCurationModel.discoverSchedule` 将 `catalogDays` 的 Apple 星期编号（`1=周日…7=周六`）直接传给期望 ISO 编号（`1=周一…7=周日`）的 `BgmlistAiring.shortLabel(for:)` 导致绝大多数当日新番退化为无时间、而跨午夜番反而撞号错判「今日已播」的 Bug，并显式传入 `sortMinutes`；收紧 `DiscoveryCuration.buildScheduleItems` 仅允许今日有明确时刻且未播出的条目成为 `isNext`（`下一部将播`），公共未追条目绝不显示「今日在追」；新增 `DiscoveryScheduleItem.hasDistinctTimeBadge`，无精确时刻卡片隐藏重复的顶部胶囊仅保留单一左下胶囊（`今日更新` / `在追 · 今日更新`），三端卡片移除未聚焦状态的突兀粗粉边框。
- 验证：
  - 主机单测（`acceptance.py test SEARCH-SPOTLIGHT-SCHEDULE-FIX-001 --host`）：`DokiAppCore` **284/284**、`DokiCore` **561/561**、`DokiPlayback` **59/59**、`DokiUI` **8/8**、`DokiDanmaku` **102/102**，合计 **1,014/1,014** 全绿（新增占位图过滤、推荐位无图门禁、中英文首字徽章、Apple→ISO 星期换算、跨午夜待播与无时间单胶囊单测）。
  - iOS 单元与真实联网视觉验收：`DokiiOSTests/IOSDesignSystemTests` **26/26**（`runs/xctest-9bc533f8627c.json`）；新增实网 opt-in 用例 `BrowseSmokeUITests/testLiveDiscoverScheduleAndSearchSpotlight`（`DOKI_LIVE_UI=1`，`runs/xctest-57e1a1bfb160.json`）**1/1** 通过，并实看 6 张真实联网终图（浅/深色首页「今日放送时刻」前段与晚间段恢复 `08:30`/`15:29`/`21:30`/`22:00`/`22:25` 真实时刻且无重复/伪在追/粗粉框；浅/深色搜索「热门厂牌与影人」全员真实 Logo/人像；搜索「反田誠二」渲染为柔和淡紫圆形「反」徽章）。
  - macOS 与 tvOS 复验：`DokiMacTests/BrowseModelTests` + `BrowseRenderingSnapshotTests` **30/30**（`runs/xctest-e46a960764d4.json`，含离屏快照实看，fixture 数据）；`DokiTVTests/CalendarTimesModelTests` **3/3**（`runs/xctest-6600b7326378.json`）。
  - 收口门禁：`acceptance.py check SEARCH-SPOTLIGHT-SCHEDULE-FIX-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿；已裁剪本任务旧 `.xcresult` 保留最新 2 份；未执行 Git commit/push，未重装实体机。

## 2026-12-26 · IOS-PLAYER-AI-DRAWER-REDESIGN-001 · 重设计 iPhone 播放器看板娘陪看抽屉（原生 Liquid Glass、单层顶栏、悬浮胶囊输入与一体横滑实体卡）

- 需求与背景：用户截图反馈横屏 iPhone 播放器内的看板娘陪看弹窗不好看，存在双层顶栏+红配绿快捷胶囊条占高过重、两条硬分割线腰斩滚动文字、材质发闷且不支持右滑关闭、以及附带实体卡片被拍扁为 4 根等宽无图纯文字灰条（占满半屏且不可交互）等问题。
- 核心改动（[`IOSPlayerAICompanionDrawer.swift`](../../App/iOS/Player/IOSPlayerAICompanionDrawer.swift)、[`IOSAIMarkdownView.swift`](../../App/iOS/Screens/IOSAIMarkdownView.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)、[`AICompanionWalkthroughUITests.swift`](../../App/iOSUITests/AICompanionWalkthroughUITests.swift)）：
  - **容器与材质统一**：横屏右浮窗改用与选集抽屉同款的 iOS 26 原生 `iosPlayerGlassSurface`（`24pt` 连续圆角、柔和阴影、降低透明度回退与向右拖拽关闭手势）；移除两道硬 `Divider`，消息滚动区加入 8pt 上下边缘渐隐羽化，且空态首次进入不再误滚底。
  - **单层顶栏 + 原生更多菜单**：顶栏接入 `32pt` 真实看板娘头像 `IOSAIAvatar`（流式激活 `IOSAIAvatarAuraRing`）、角色名+轻克制 `• 微吐槽` 微标与 `剧集 · 番名` 副标；右侧以原生 `Menu`（`ios-player-ai-more-menu`）收纳「陪看微吐槽」Toggle、「无剧透前情回顾」与「开启新陪看话题」，消除红配绿常驻工具栏并释放约 46pt 纵向正文视口；空态下展示「截帧问 AI / 前情回顾」双引导卡与快捷提问行。
  - **消息流与可折叠过程头**：紧凑 Markdown 正文升级至 `.subheadline` + `4pt` 行距提升横屏扫读清晰度；AI 回复改为柔和暗色半透卡片（带富卡片或较长回复与下方档案卡右侧齐平），接入可折叠 `IOSPlayerCompactProcessHeader` 合并思考内容与工具查询步骤；用户截帧支持点击弹出 `IOSAIImageLightboxView` 查看大图，双方消息补齐长按复制/追问上下文菜单。
  - **一体化紧凑实体卡带（`IOSPlayerCompactRichCards`）**：按影人/厂牌+代表作品融合为单张紧凑档案卡（顶部 32pt 圆形头像/厂牌标 + 底部横向轻滑 `168×63` 迷你海报带，自动置前其它代表作并为当前播放番剧标「正在看」），高度压缩近半；点击卡片弹出原生轻菜单，支持「无剧透安利 / 深入聊聊」「在看·想看·看过追番状态切换」与「复制名称」，全程不中断播放。
  - **悬浮胶囊输入栏**：去掉贴底矩形灰块，改用悬浮圆角胶囊输入栏，左侧内置 `viewfinder` 截帧快门按钮（保留 `ios-player-ai-capture-button`），截帧预览条悬浮于胶囊上方且支持点击放大。
- 验证：
  - iOS 单元与快照回归（`scripts/ios-lane.sh --task IOS-PLAYER-AI-DRAWER-REDESIGN-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`，`runs/xctest-b2f240e011e7.json`）：`DokiiOSTests/AICompanionIOSTests` **14/14** 全绿（新增 `testPlayerAICompanionDrawerRedesignSnapshots` 覆盖横屏空态、横屏多轮对话+折叠思考头+一体影人/横滑海报档案卡、横屏截帧预览+报错重试+降低透明度及竖屏 Sheet，共 4 组 fixture 渲染快照均已实看确认）。
  - 收口门禁：`acceptance.py check IOS-PLAYER-AI-DRAWER-REDESIGN-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿；已裁剪本任务多余 `.xcresult` 仅保留最新 2 份；未执行 Git commit/push，未重装实体 iPhone。

## 2026-12-26 · SEARCH-QUICK-EXPLORE-ROUTE-001 · 修复搜索页「热门探索」胶囊错走字面搜索并补齐年份/题材直达筛选条

- 需求与背景：用户截图反馈点击 iPhone 搜索页「热门探索」中的 `# 2026新番` 会进入搜索页并显示「没有找到相关结果」；排查定位 `IOSSearchView` 与 `MacSearchView` 的热门探索胶囊（含 macOS 空态推荐按钮）均直接调用 `triggerSearch(term)`，把 `"2026新番"` / `"奇幻"` 当作普通标题 `keyword` 提交给 Bangumi `/v0/search/subjects`，导致年份新番必然 0 结果、题材胶囊也仅命中标题含字条目而非真正的标签筛选。
- 核心改动（[`TagBrowseModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/TagBrowseModel.swift)、[`DiscoveryCurationModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/DiscoveryCurationModel.swift)、[`IOSSearchView.swift`](../../App/iOS/Screens/IOSSearchView.swift)、[`MacSearchView.swift`](../../App/macOS/Screens/MacSearchView.swift)）：
  - 在 `DokiAppCore` 新增共享结构化模型 `SearchQuickExploreItem`（`.year(Int)` / `.tag(String)`）与 `SearchBrowseShortcut`（解析手动输入的 `2026新番` / `2026年10月新番` / `今年新番` / 已知题材词 / `#自定义标签`，同时屏蔽裸年份与正常番名避免误触发），并在 `AppModel` 补齐 `openCatalogWithYear(_:season:sort:)`、`openQuickExplore(_:)` 与 `openSearchBrowseShortcut(_:)`。
  - iOS 与 macOS 搜索页「热门探索」全面改走 `model.openQuickExplore(item)`：题材项保留 `#` 前缀并在当前搜索 `NavigationStack` 内直达 `IOSTagBrowseView` / `MacTagBrowseView`（`filter.tag`）；年份项改用 `calendar` 图标视觉区分并直达片库年份筛选（`year: currentYear, sort: .heat`）；同步修复 macOS 空态下方 4 个快捷按钮此前点 `2026新番` 陷入空态死循环的问题。
  - iOS 与 macOS 搜索结果区顶部新增轻量「直达筛选」卡片（`search-browse-shortcut`）：用户手动在搜索框输入 `2026新番`、`2026年10月新番`、`奇幻`、`#公路片` 等词时，在不劫持原有字面搜索的前提下提供一键直达片库年份/季度筛选或标签专题页。
- 验证：
  - 主机单测（`acceptance.py test SEARCH-QUICK-EXPLORE-ROUTE-001 --host`，`runs/host-1803e96bffa7.json`）：`DokiAppCore` **282/282** 通过（新增 `quickExploreItemsRouteYearToCatalogAndTagToTagBrowse`、`searchBrowseShortcutResolvesYearsSeasonsAndTagsWithoutFalsePositives`、`openSearchBrowseShortcutRoutesSeasonAndTagProperly`）。
  - iOS 单元与真实联网终图验收：`DokiiOSTests/IOSDesignSystemTests` **26/26** 通过（`runs/xctest-5ce75156dfd5.json`）；在 iPhone 模拟器直接启动真实联网 Debug `Doki.app`（不带 `--demo-fixtures`）采集并实看 `ios-search-idle-{light,dark}.png`、`ios-search-shortcut-2026-{light,dark}.png` 与 `ios-search-shortcut-fantasy-light.png`（确认 `calendar` 2026新番与 `#` 题材视觉区分及浅/深色直达筛选条排版对比度清晰）。
  - macOS 单元与离屏快照验收：`DokiMacTests/BrowseModelTests` **14/14**（`runs/xctest-a257c1a46054.json`）与 `BrowseRenderingSnapshotTests/testMacSearchViewRendersIdleResultsLightDarkAndCompact` **1/1**（`runs/xctest-eb117a6003bf.json`，新增 `mac-search-shortcut-empty-dark.png`）全绿，已实看浅/深/窄窗/2026新番空态快照（fixture 数据；因本机另有 `~/Applications/Doki.app` 后台驻留导致隔离 Debug 实例未自动弹出主窗，故 macOS 终图以离屏快照为准，未触碰用户常驻进程）。
  - 收口门禁：`acceptance.py check SEARCH-QUICK-EXPLORE-ROUTE-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿；未执行 Git commit/push，未重装实体机与 `~/Applications/Doki.app`。

## 2026-12-26 · IOS-AI-SEARCH-RECALL-001 · 升级 iPhone AI 聚合搜索语义召回、空候选深度思考兜底与核验重试

- 需求与背景：用户实测在看板娘聊天（深度思考开启）问「小豆岛」能准确关联《擅长捉弄的高木同学》，但在搜索页开启 AI 聚合搜索输入「小豆岛」却返回未找到相关条目；排查定位主因为 `AISearchExpanderService` 提示词未覆盖圣地巡礼/地名/主题曲/名台词关联且过严要求「宁缺毋滥」、硬编码关闭思考无兜底、`groundAIExpansion` 静默吞掉 Bangumi 异常、搜索页回车未传 `revalidate: true`。
- 核心改动（[`AISearchExpanderService.swift`](../../Packages/DokiAI/Sources/DokiAI/AISearchExpanderService.swift)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AISearchModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AISearchModel.swift)、[`IOSSearchView.swift`](../../App/iOS/Screens/IOSSearchView.swift)）：
  - 升级 `AISearchExpanderService.systemPrompt`（`promptVersion = 2`）：声明 ACG 语境优先联想，覆盖圣地巡礼/取景地、主题曲/OP/ED/乐队、名台词/圈内梗/剧情、原作/声优/角色/厂牌，依托客户端 Bangumi 实名核验放宽过度保守约束。
  - 新增极速优先 + 空候选自动深度思考兜底（`thinkingEnabled: false` 返回空且模型支持思考时自动补跑一次 `thinkingEnabled: true`，正常词零延迟增量），本地缓存升级至 `doki.ai.searchCache.v2`。
  - `groundAIExpansion` 统计远端核验请求与失败计数，全部失败时显式置 `aiSearchError = "目录核验暂时失败，请稍后重试。"` 露出「重试」按钮，不再伪装为空结果。
  - iOS 搜索页新增 `handledAISearchID` 使键盘回车提交走 `revalidate: true, debounce: false` 强制重搜，并在 AI 搜索已完成且空态时于标题行右侧提供「重新联想」按钮（直走深度思考重搜）。
- 验证：
  - 主机单测（`acceptance.py test IOS-AI-SEARCH-RECALL-001 --host`）：`DokiAI` **35/35**、`DokiAppCore` **279/279**（新增思考兜底、核验全失败报错、`revalidate` 绕过缓存与圣地巡礼落地单测）。
  - 真实 DeepSeek + Bangumi 端到端实测（`DOKI_LIVE_AGENT_TEST=1` `liveAISearchPilgrimageAndAssociativeQueries`）：**5/5** 全绿（8.0 秒完成：「小豆岛」→《擅长捉弄的高木同学》、「大洗」→《少女与战车》、「秩父」→《我们仍未知道那天所看见的花的名字。》/《心灵想要大声呼喊。》、「红莲华」→《鬼灭之刃》、「兵库北」→花泽香菜）。
  - iOS 单元/快照回归（`runs/xctest-3b67b7e06ae2.json`）：`DokiiOSTests/AICompanionIOSTests` **13/13** 全绿，新增并实看 `ios-search-empty-ai-on-{light,dark}` 与 `ios-search-ai-top-row-{light,dark}` 浅/深色快照。
  - 收口门禁：`acceptance.py check IOS-AI-SEARCH-RECALL-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿（`scripts/local-cleanup.sh --check` 提示仓库历史 `.local/artifacts` 累计 7,559 MB 超 3,072 MB 预算，本次任务自身未超窗，可按需运行 `--apply` 清理旧 `.xcresult`）。

## 2026-12-26 · IOS-SEARCH-EMPTY-POLISH-001 · 移除搜索空态重复「片源直搜」行并优化 AI 聚合搜索引导

- 需求与背景：用户截图反馈两点：① 搜索空态已有「直搜已订阅片源」按钮，下方仍多出一条空闲的「片源直搜 / 直搜已订阅片源」重复行；② 空态副文案误写「切换下方分类范围」，且未开启 AI 搜索时缺少引导用户开启 AI 聚合搜索的提示。
- 核心改动（[`EntitySearch.swift`](../../Packages/DokiCore/Sources/DokiCore/EntitySearch.swift)、[`IOSSearchView.swift`](../../App/iOS/Screens/IOSSearchView.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）：
  - `directSourceResultsBlock` 改为仅在用户实际触发片源直搜（加载中/有结果/报错）时渲染，彻底消除空态重复行。
  - 修正共享空态描述「下方分类范围」→「上方分类范围」；iOS 搜索空态在 AI 未开启时按当前范围动态提示开启 AI 聚合搜索更准确，并提供一键「开启 AI 聚合搜索」主胶囊按钮；同步修正 AI 与常规均无结果时的提示文案。
- 验证：`DokiCore` `EntitySearchTests` **9/9**、iOS `DokiiOSTests/AICompanionIOSTests` **13/13**（`runs/xctest-4b94c682b4df.json`，新增 `ios-search-empty-ai-off-{light,dark}` 浅/深色空态快照实看通过），`acceptance.py check IOS-SEARCH-EMPTY-POLISH-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿。

## 2026-12-26 · IOS-SEARCH-AI-STUDIO-VA-001 · 声优搜索零假空治理、全厂牌透明 Logo 补全、动态热门厂牌影人与 iPhone 可选 AI 搜索顶行

- 需求与背景：用户反馈搜索页四项体验问题：① 搜索声优名（未拼错）时常误报「找不到」，过一会儿再搜又能查到；②「热门厂牌与影人」内容静态不变；③ 多数厂牌 Logo 缺失、退回默认两字文字块；④ 希望在 iPhone 端提供用户可自行开关的 AI 搜索（覆盖声优中/日文名、外号/称号、厂牌昵称与番剧描述语义检索），开启后在搜索结果页最顶端单开一行显示在普通搜索结果上方。
- 核心改动（[ADR-305](../architecture/DECISIONS.md)）：
  1. **声优搜索零假空与汉字兜底（[`ResourceCache.swift`](../../Packages/DokiCore/Sources/DokiCore/ResourceCache.swift)、[`CatalogClient.swift`](../../Packages/DokiCore/Sources/DokiCore/CatalogClient.swift)、[`SubjectSearch.swift`](../../Packages/DokiCore/Sources/DokiCore/SubjectSearch.swift)、[`EntitySearch.swift`](../../Packages/DokiCore/Sources/DokiCore/EntitySearch.swift)、[`EntitySearchModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/EntitySearchModel.swift)、[`server.py`](../../scripts/bgm-archive/server.py)、[`doki-relay-worker.js`](../../scripts/cloudflare/doki-relay-worker.js)、三端搜索页）**：搜索请求改传 `backoffOnError: false` 并通过 `shouldCache` 拒绝缓存空 `data: []` 页（Cloudflare Relay 同步 `BYPASS-EMPTY` / `no-store`）；三端 `.all` 态改为等待番剧与实体双通道完成后再判定空态，单通道 `persons` 失败显式报错重试而非误报「找不到」；新增 395 组简体→日文新字体汉字映射（如 `高桥李依→高橋李依`、`早见沙织→早見沙織`、`花泽香菜→花澤香菜`）供客户端空结果自动二次检索与 `bgm-archive` 同义检索，声优范围在 `career: ["seiyu"]` 为空时自动放宽一次查全量人物。
  2. **全厂牌透明 Logo 与动态热门厂牌影人（[`CuratedStudioLogo.swift`](../../Packages/DokiCore/Sources/DokiCore/CuratedStudioLogo.swift)、[`DiscoveryCuration.swift`](../../Packages/DokiCore/Sources/DokiCore/DiscoveryCuration.swift)、[`StudioLogoResolver.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/StudioLogoResolver.swift)、[`EntitySearch.swift`](../../Packages/DokiCore/Sources/DokiCore/EntitySearch.swift)、[`EntitySearchModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/EntitySearchModel.swift)）**：补齐全部 20 家精选厂牌经核验 JP TMDB 透明 PNG URL，新增 `DiscoveryStudio.tmdbQueryName` 避免以中文昵称查 TMDB，搜索页所有任意 Bangumi 厂牌均接入 `studioLogoCandidateURLs` + `resolveStudioLogos` 动态获取透明 Logo；「热门厂牌与影人」新增独立 22 位验证创作者池 `searchSpotlightCreators`（保持发现页 12 位 `creators` 不变），融合热门/当季/追番实时厂牌信号、按日轮换与 iOS/macOS 手动「换一批」按钮。
  3. **iPhone 专属可选 AI 搜索（[`AISearchExpanderService.swift`](../../Packages/DokiAI/Sources/DokiAI/AISearchExpanderService.swift)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AISearchModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AISearchModel.swift)、[`AppModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift)、[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)、[`IOSAIComponents.swift`](../../App/iOS/Screens/IOSAIComponents.swift)、[`IOSSearchView.swift`](../../App/iOS/Screens/IOSSearchView.swift)）**：默认关闭，搜索页顶栏统一为居中 `.inline` 并与全站 5 页 1:1 对齐采用独立 `44×44` 正圆液态玻璃契约头像开关 `IOSAISearchToggleToolbarButton`（`.sharedBackgroundVisibility(.hidden)` + `ToolbarSpacer(.fixed)`；有契约头像时与全站一致显示 `36pt` 圆形头像——关闭态柔和低饱和待机，开启态全彩头像+樱紫流光内环+圆框内收 `12pt` 樱紫星标徽章+检索呼吸环，零外圆裁切；无头像时回退同款 `18.5pt` 星标，并联动搜索框提示词「AI 聚合搜索已开启 · 外号、中文名、描述」；未配置 AI 时直达设置页），设置页新增「智能搜索」分区与 7 天 160 条本地缓存清理；采用快速无思考模式解析最多 4 条语义候选并并发向 Bangumi/精选条目实名核验落地（零编造 ID），以独立等高（76pt）横滑行置于结果页最顶端（Scope 条正下方、普通结果之上），字面无结果但 AI 有命中时改以单行柔和提示避免与上方结果冲突。
- 验证：
  - 主机与脚本全量（`python3 scripts/acceptance.py test IOS-SEARCH-AI-STUDIO-VA-001 --host`）：**1,037/1,037** 全绿（`DokiAI` 34/34、`DokiAppCore` 276/276、`DokiCore` 558/558、`DokiPlayback` 59/59、`DokiUI` 8/8、`scripts/tests` 102/102，含新增声优兜底/AI 落地/动态热门/简体汉字与 Relay 空结果防缓存单测）。
  - iOS 单元/快照与夹具交互（`runs/xctest-38e8a81ad72e.json`）：`DokiiOSTests/AICompanionIOSTests` **13/13** + `DokiiOSUITests/AICompanionWalkthroughUITests/testSearchAISwitchTopRowAndShuffleFixtures` **1/1** 全绿（覆盖契约头像开关两态与放大核查零裁切、默认星标开关两态、提示词联动与最顶端 AI 结果行）。
  - iOS 真实联网搜索 UI（`runs/xctest-31dfd8bb6fea.json`）：`DokiiOSUITests/BrowseSmokeUITests/testLiveSearchStudioLogosShuffleAndVoiceActor` **1/1** 全绿（真实联网验证统一顶栏圆钮、透明厂牌 Logo、换一批与简体搜「高桥李依」直出）。
  - macOS 与 tvOS 定向回归：`scripts/mac-lane.sh build-app` 成功、`DokiMacTests/BrowseModelTests` **13/13**（`runs/xctest-bf036a07c8fa.json`）；`DokiTVTests/StudioLogoRenderingTests` **4/4**（`runs/xctest-971c226f1c2d.json`）。
  - 终图实看：实看真联网浅/深色搜索空态、换一批与简体搜「高桥李依」图，及夹具浅/深色开启 AI 搜索顶行与设置页图，已记录 `acceptance.py review IOS-SEARCH-AI-STUDIO-VA-001 visual passed`。
  - 收口门禁：`acceptance.py check IOS-SEARCH-AI-STUDIO-VA-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿；`server.py` 与 `doki-relay-worker.js` 改动待用户授权后部署，未提交 Git。

## 2026-12-26 · IOS-AI-SEARCH-SCRIM-FIX-001 · 移除搜索浮层下方硬切分界线并清理摘要 Markdown 符号

- 需求与背景：用户截图指出展开轻搜索后顶栏正下方出现一条横穿屏幕的亮/灰分界线（源自 `IOS-AI-SEARCH-PERF-001` 添加的带 `.padding(.top, chatHeaderHeight)` 的灰色暗幕）。
- 核心改动（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)）：将搜索背景点击收起层恢复为 `Color.clear` 彻底消除上下硬切分界线，完整保留顶层独立浮层、状态隔离、零重影高对比实面浮卡与键盘防挤压优化；同步清理搜索结果摘要中的 `**`/`__`/`` ` `` 符号。
- 验证：iOS `AICompanionIOSTests` **12/12**、`testAIUnifiedTimelineSearchAndNewTopic` **1/1**（`runs/xctest-a97571245076.json`）与浅/深色终图实看全绿，`acceptance.py check`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿。

## 2026-12-26 · IOS-AI-SEARCH-PERF-001 · 消除 iOS 看板娘轻搜索展开与输入掉帧

- 需求与背景：用户实测新版单一主线轻搜索反馈「搜索框弹出来的时候有点掉帧」。
- 根因定位：1）`IOSAIChatInlineSearchPanel` 位于 `.safeAreaInset(edge: .top)` 内，动画期每帧改写 `ScrollView.contentInsets.top` 强制 30 条富卡片消息流逐帧重排并拉伸重算 `IOSAIEdgeBlurVeil` 高斯模糊；2）`80ms` 延迟拉起键盘在弹簧动画最高速阶段撞上底部 `floatingComposerBar` 键盘安全区重排；3）面板叠加第三层 `.regularMaterial` 动态模糊；4）`searchQuery` 挂在 `IOSAIChatView` 上导致每次键入重算整页 `body`。
- 核心改动（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)）：
  - 将 `IOSAIChatInlineSearchPanel` 移出 `.safeAreaInset(edge: .top)` 改为顶层 `ZStack(alignment: .top)` 独立浮层（锚定于一次性测量的 `chatHeaderHeight` 之下，下方点击轻暗幕即可收起），背后消息流与顶部模糊带零重排。
  - 将 `query` 与 `@FocusState` 下沉至 `IOSAIChatInlineSearchPanel` 内部隔离主视图 diff；移除第三层 `.regularMaterial`，经首轮看图消除半透文字重影后采用高对比实面浮卡 + 柔和轻暗幕（零动态模糊开销）。
  - 去掉 `80ms` 延迟改为 `.onAppear` 同步聚焦，同时搜索态隐藏底栏发消息框并对主内容区应用 `.ignoresSafeArea(.keyboard, edges: .bottom)` 彻底消除键盘安全区挤压。
- 验证：
  - iOS 单元测试与快照（`DokiiOSTests/AICompanionIOSTests`）：**12/12** 全绿。
  - iOS 交互 UITest（`DokiiOSUITests/AICompanionWalkthroughUITests/testAIUnifiedTimelineSearchAndNewTopic`）：**1/1** 浅/深色全绿（`runs/xctest-deb32b9f07ff.json`）。
  - 终图实看：实看浅/深色搜索浮层与模拟器交互命中图（夹具数据），确认零重影、高度贴合、底栏干净隐藏。
  - 收口门禁：`acceptance.py review` / `acceptance.py check IOS-AI-SEARCH-PERF-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿。

## 2026-12-26 · IOS-AI-UNIFIED-TIMELINE-001 · iOS 看板娘升级为 Muse 式全局单一主对话流与播放器同源切片

- 需求与背景：用户进一步审视私人助理产品范式，确认看板娘更适合类似 Muse 的「单一持续主对话流」（不区分多会话文件夹/历史列表），同时要求播放器陪看同源写入主时间线、在陪看抽屉内按当前番剧切片展示，全局共用一条主时间线（不同契约角色气泡各自标识）。
- 核心改动：
  - **消息模型扩展（[`AIMessageModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIMessageModels.swift)）**：新增 `AITopicDividerKind`（`newTopic` / `contextSwitch` / `playerWatchAlong`）及 `AIMessageRecord` 五项向后兼容可选字段（`topicDividerKind`、`resetsModelContext`、`contextSubjectID`、`contextEpisodeLabel`、`isPlayerMessage`），提供 `isTopicDivider` 与 `breaksModelContext` 语义属性，零破坏旧 JSON 解码。
  - **单一主线与软上下文引擎（[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AppModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift)）**：
    - `AppModel` 开启 `unifiedTimelineEnabled: true`，启动加载时自动把旧多会话按时间顺序零丢失合并进 `doki-main-timeline` 并在原会话间插入软分隔线。
    - `buildWorkingMessages` 严格从最近一条 `breaksModelContext == true` 分隔线之后截取历史发给大模型，既保留完整可回看时间线，又防止跨话题串台与 Token 浪费。
    - 新增 `stagePageContext`、`startNewTopic`（防重复堆叠）、`undoTrailingTopicDivider`、`deleteMessage`（自动清理冗余分隔线）、`playerMessages(forSubjectID:)` 与 `searchMessages(query:)`（覆盖正文、全部 9 类富卡片、发言角色与陪看集标）；`sendMessage` 自动在跨 4 小时/跨自然日、详情页换番或进入播放器陪看时落分隔线，同部番剧连播跨集插入 `resetsModelContext: false` 视觉小节标保持剧情连续。
    - `openPlayerConversation` / `leavePlayerConversation` 在单主线下不再另建/切换空白会话，退出播放器后陪看问答自然接在主时间线最底部。
  - **iOS 主聊天页、半屏入口与播放器陪看抽屉（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)、[`IOSPlayerAICompanionDrawer.swift`](../../App/iOS/Player/IOSPlayerAICompanionDrawer.swift)）**：
    - 移除多会话历史侧边栏抽屉；顶栏左上角换为 `44×44` 液态玻璃轻搜索钮，点击在顶栏下方原地展开自适应高度的 `IOSAIChatInlineSearchPanel`（≤ 3 条紧贴内容零留白），点选命中结果自动扩窗滚动至目标消息并触发 1.8 秒樱花色脉冲高光描边；右上角换为「开启新话题」（`plus.bubble`），原地落分隔线并附可撤销 `×` 与轻巧快捷话题胶囊；单条消息长按菜单补齐破坏性「删除」。
    - 详情/厂牌/放送半屏入口改调 `stagePageContext` 不再清空主时间线；播放器陪看抽屉改为读取 `ai.playerMessages(forSubjectID:)` 同源切片，渲染暗色集数小节胶囊并屏蔽主线无关日常消息，右上角改「开启新陪看话题」。
  - **测试与首轮看图精修（[`AICompanionModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/AICompanionModelTests.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)、[`AICompanionWalkthroughUITests.swift`](../../App/iOSUITests/AICompanionWalkthroughUITests.swift)）**：新增 `unifiedTimelineMigrationDividersPlayerSliceAndSearch` 主机单测、多组浅/深色单主线分隔线/轻搜索/播放器切片快照与 `testAIUnifiedTimelineSearchAndNewTopic` 端到端 UITest；首轮实看截图后修复陪看分隔胶囊被左右发丝线挤压截断（补 `.layoutPriority(1)`）与少量搜索结果下方留白（≤ 3 条改紧凑 `VStack`）。
- 验证：
  - 主机共享包（`python3 scripts/acceptance.py test IOS-AI-UNIFIED-TIMELINE-001 --host`）：`DokiAI` **33/33**、`DokiAppCore` **272/272** 全绿。
  - iOS 单元测试与快照（`DokiiOSTests/AICompanionIOSTests`）：**12/12** 全绿（`runs/xctest-c5864bfe6091.json`）。
  - iOS 交互 UITest（`DokiiOSUITests/AICompanionWalkthroughUITests/testAIUnifiedTimelineSearchAndNewTopic`）：**1/1** 浅/深色全绿（`runs/xctest-8aec83b18918.json`）。
  - macOS 构建（`scripts/mac-lane.sh build-app`）：**BUILD SUCCEEDED**。
  - 终图实看：实看浅/深色单一主线分隔线、轻搜索紧凑浮窗、真实模拟器浅/深色新话题+撤销+搜索跳转樱花脉冲高光及播放器同源切片 Markdown 截图（夹具数据），确认无截断、无多余空白、无无关主线泄露。
  - 收口门禁：`acceptance.py review` / `acceptance.py check IOS-AI-UNIFIED-TIMELINE-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿。

## 2026-12-26 · IOS-AI-HISTORY-DRAWER-001 · iOS 看板娘历史对话重设计为左侧滑出液态玻璃侧边栏

- 需求与背景：用户截图反馈点击看板娘聊天页左上角 `=` 按钮后，历史对话卡片却从屏幕最底部弹出半屏，空间因果割裂；且旧版 `.sheet` + `.insetGrouped` 存在顶栏与拖拽条拥挤、列表留白失衡、每行重复 36pt 头像制造噪音、整行浅粉选中底发脏、底部孤零零飘着「左滑可删除对话」补丁小字以及缺少搜索与重命名等问题。
- 方案确认与核心改动：
  - **持久化重命名接口（[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AICompanionModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/AICompanionModelTests.swift)）**：新增 `renameConversation(_ id: String, title:)`，折叠换行并裁剪首尾空白（上限 60 字）、拒绝空白标题与未知 ID、保持原时间顺序稳定不篡改 `updatedAt` 并落盘 SQLite；补齐持久化单测 `renameConversationBehaviorAndPersistence`。
  - **左侧滑出液态玻璃抽屉容器（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)）**：移除底部 `.sheet(isPresented: $showConversationsSheet)`，在 `IOSAIChatView` 容器内改用自适应宽度（`82%`，范围 `268–324pt`）左侧滑出抽屉 `IOSAIConversationsDrawer`，全屏与半屏上下文态统一可用无 sheet 套娃；主聊天层轻柔右移并叠加柔和遮罩，支持点击右侧遮罩、遮罩/顶底栏向左拖动收起与全屏态左边缘右滑拉出（手势避让 `List` 区域确保原生左滑删除零冲突），全面遵循 `dokiReduceMotion`、`dokiReduceTransparency` 与 `dokiPureBlackDark`。
  - **抽屉排版重设计（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)）**：
    - 顶栏改为胶囊搜索框（支持按对话标题与角色名实时过滤）+ 等高 `38×38` 玻璃新建圆钮（无对话时收为轻量标题 + 新建）。
    - 新增确定性时间分组工具 `IOSAIHistoryGrouping`（`今天` / `昨天` / `最近 7 天` / `更早` 与紧凑时间戳），改用通透 `List(.plain)` 消除顶部大留白。
    - 单角色场景去除每行重复 36pt 大头像，仅在历史跨多个契约角色时于副标按需显示 `14pt` 迷你头像与角色名；选中行改用 `12pt` 连续圆角霜面玻璃胶囊 + 内侧 `3×18pt` 樱花细竖条，且首轮看图后将分组头与选中/未选中标题左边缘像素级对齐。
    - 移除底部「左滑可删除对话」补丁文案，保留原生左滑红底删除（显式 `.tint(.red)`，无外层矩形套娃）并补齐长按 `.contextMenu`（重命名 / 删除）+ 原生 `.alert` 重命名弹窗；底部贴合安全区增加当前看板娘头像/名称/当前模型名 + 设置齿轮快捷锚点。
  - **快照与交互测试（[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)、[`AICompanionWalkthroughUITests.swift`](../../App/iOSUITests/AICompanionWalkthroughUITests.swift)）**：新增整页抽屉展开浅/深色、多角色、搜索命中、搜索无结果、大字号与空态快照，以及 `IOSAIHistoryGrouping` 分组与搜索过滤断言；更新左滑删除 UITest 精准定位 `ios-ai-history-row-*` 对话行（修复 `app.cells.firstMatch` 误中 26pt 分组头）并验证点击右侧遮罩 `ios-ai-drawer-scrim` 干净收起。
- 验证：
  - 主机共享包（`python3 scripts/acceptance.py test IOS-AI-HISTORY-DRAWER-001 --host`）：`DokiAppCore` **271/271** 全绿（首次运行出现 1 次无关 `StudioProfileModelTests` 熔断时序偶发失败，重跑全绿）。
  - iOS 单元测试与快照（`scripts/ios-lane.sh --task IOS-AI-HISTORY-DRAWER-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：**12/12** 全绿（首次运行暴露 `isDateInYesterday` 依赖系统实时时钟而非传入锚点 `now`，已根治为相对 `startOfYesterday` 比对后全绿）。
  - iOS 左滑删除与遮罩收起 UITest（`scripts/ios-lane.sh --task IOS-AI-HISTORY-DRAWER-001 verify --skip-opt-in -- -only-testing:DokiiOSUITests/AICompanionWalkthroughUITests/testAISwipeDeleteRevealsRedDestructiveActionWithoutOuterBox`）：**1/1** 深浅色全绿。
  - macOS 构建（`scripts/mac-lane.sh build-app`）：**BUILD SUCCEEDED**。
  - 终图实看：实看浅/深色全屏抽屉（单角色与多角色）、搜索命中/无结果、大字号、空态与真实模拟器浅/深色左滑红底删除截图（夹具数据），确认左侧贴合安全区、标题与分组头左缘严格对齐、左滑露出原生红底删除胶囊无外层套娃。
  - 收口门禁：`acceptance.py review` / `acceptance.py check IOS-AI-HISTORY-DRAWER-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`local-cleanup.sh --check` 全绿。

## 2026-12-26 · IOS-AI-STREAMING-UX-PERF-001 · 重构 iOS 看板娘流式思考/工具面板并根治掉帧与思考区消失跳动

- 需求与背景：用户截图反馈 iOS 看板娘生成阶段气泡内上下叠放两排三点与矛盾文案（「深度思考中 · 已完成 1 项查询」+「正在生成回复…」），且 Agent 页面普遍卡顿掉帧，尤其展开思考内容上下滑动时非常卡，思考内容还会不断消失重现。
- 根因定位：
  1. **双排三点与矛盾文案**：[IOSAIChatView.swift](../../App/iOS/Screens/IOSAIChatView.swift) 中思考过程披露区与正文空态占位分支同时命中，思考阶段同时渲染两套 `IOSAIThinkingPulseDots` + `IOSAIShimmerText`。
  2. **思考内容反复消失重现**：工具查询状态与 `processDisclosure` 互斥（`if let activeToolStatus ... else if hasProcessMetadata`），多轮工具调用期间每进一次工具就销毁整个思考区，返回后又瞬间重新展开，并因高度骤降误触发 `isOverscrolledPastBottom` 强拽滚动条。
  3. **页面掉帧与展开滑动卡顿**：流式期间 `IOSAIGlassStage` 在 `.thinMaterial` 底层持续跑 `repeatForever` 全屏渐变动画强迫每帧重算全屏高斯模糊；叠加 `IOSAIAvatarAuraRing` 离屏模糊、`IOSAIShimmerText` 双份排版遮罩；`AICompanionModel` 每 50ms 改写 `messages` 数组导致非懒加载 `VStack` 内 30 条历史行全量重算；展开思考区直接把巨型 `Text(reasoning).textSelection(.enabled)` 放进主 `ScrollView`，且 `onScrollGeometryChange` 以 1pt `offsetY` 逐像素触发并与 `reasoningContent.count` 自动追底抢滚动。
- 核心改动：
  - **独立流式热通道与多轮分段（[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)）**：新增独立 `@Observable` 对象 `AIActiveStreamState`，高频 66ms token 增量仅写入 `activeStream` 而不修改 `messages` 数组，仅在首段思考/正文、工具步进、每轮结束、停止/失败/完成等低频边界同步回写 `messages`（零丢字）；多轮思考间自动插入 `\n\n` 段落分隔。
  - **消除 GPU 过载与逐像素重绘（[`IOSAIComponents.swift`](../../App/iOS/Screens/IOSAIComponents.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSPlayerAICompanionDrawer.swift`](../../App/iOS/Player/IOSPlayerAICompanionDrawer.swift)）**：移除 `IOSAIGlassStage` 流式全屏模糊渐变动画与 `IOSAIAvatarAuraRing` 离屏模糊，将 `IOSAIShimmerText` 简化为轻量呼吸透明度、三连点收敛为克制的单脉冲指示点 `IOSAIProcessPulseDot`；聊天页与播放器陪看抽屉将 `onScrollGeometryChange` 改为离散桶（去除 `offsetY: Int`），流式行与自动追底观察者独立订阅 `ai.activeStream`，历史消息零重算。
  - **统一过程面板与独立丝滑思考滚动区（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)）**：合并为单一持久挂载的 `IOSAIProcessSection`（顶部永远仅一行克制状态头，正文未出前不重复画「正在生成回复…」，工具调用期间已展开的思考内容原地保留、步骤时间线追加活跃查询项）；展开思考区改为 `IOSAIReasoningScrollBox`（单 `ScrollView` + `onGeometryChange` 钳位最大高度 `210pt/260pt` + 按段落拆分渲染 + 流式期暂闭 `.textSelection` + 溢出顶部渐隐羽化，手指触碰立即交出滚动权且不扰动外层主列表）。
  - **回归测试与终图打磨（[`AICompanionModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/AICompanionModelTests.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）**：新增 `activeStreamHotChannelAndMultiRoundReasoning` 与 `testStreamingThinkingAndExpandedProcessSnapshots`（浅/深色覆盖思考折叠、展开思考+正在调工具、正文流式衔接三态）；首轮看图后补齐步骤与思考分隔线、溢出顶部渐隐羽化与纯工具态去冗余箭头并复验。
- 验证：
  - 主机共享包（`python3 scripts/acceptance.py test IOS-AI-STREAMING-UX-PERF-001 --host`）：`DokiAppCore` **270/270** 全绿。
  - iOS 模拟器（`scripts/ios-lane.sh --task IOS-AI-STREAMING-UX-PERF-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：**12/12** 全绿（含 8 组几何/像素滚动回归 + 6 张新增流式过程浅/深色快照，`runs/xctest-5c7acc7298e0.json`）。
  - macOS 构建（`scripts/mac-lane.sh build-app`）：**BUILD SUCCEEDED**。
  - 终图实看：实看 `ai-process-thinking-collapsed-{light,dark}`、`ai-process-thinking-expanded-with-tool-{light,dark}`、`ai-process-reply-streaming-{light,dark}`、`ai-motion-streaming-tea-party-light`、`ai-motion-reduce-motion-dark`、`ai-player-companion-drawer-dark`（夹具快照），确认单行状态头、步骤时间线+思考区并存、顶部羽化无刀切、浅/深色与减动态效果均清晰稳定。
  - 收口门禁：`acceptance.py review` / `acceptance.py check IOS-AI-STREAMING-UX-PERF-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`local-cleanup.sh --check` 全绿。

## 2026-12-26 · AI-AGENT-SYSTEM-OVERHAUL-001 · 看板娘工具路由、全量已看交集与一体档案卡系统治理

- 需求与背景：用户实测 DeepSeek 询问「丰崎爱生有哪些作品我看过」时，发现人物档案卡消失且同时出现「相关代表作」「相关作品」「追番清单」三个碎裂面板，要求对整个 AI 工具调用与输出/卡片链路做系统性审计与彻底重构，并用真实 DeepSeek 端到端验证多类场景。
- 根因定位：
  1. **日本新字体折叠缺失 + 父卡截断**：Bangumi 返回原名 `豊崎愛生`，ICU `Traditional-Simplified` 不转换 `豊→丰`，导致正文简体 `丰崎爱生` 未命中人物卡，叠加 `selectRelevantCards` 的 `relevanceTier` 未给命中子作品组的父 `.credit` 卡提权，人物卡掉入 Tier 1 被 `limit = 10` 截断丢弃。
  2. **人物/厂牌 × 已看台账交集能力空白**：`get_character_or_person` 与 `get_studio_works` 缺乏全量本地台账交集，迫使模型同时调用人物、追番清单与详情 3 个工具拼凑答案，且 `mergedSubject` 中 `.detail` 优先级高于 `.credit` 把代表作硬拆成第二个「相关作品」面板。
  3. **多工具盲取 `.first`、空参兜底与免检卡片后门**：7 个工具搜索名称时直接取第 1 条不做字面匹配校验；`selectRelevantCards` 对 `.detail`/`.catalog`/`.recommendation`/`.broadcast` 及专题卡缺乏正文接地剪枝，`.search` 全错未提及时反向兜底放出，且 `activePageContext` 与多轮历史卡片缺乏隔离与限窗。
- 核心改动：
  - **日文新字体归一化与数据模型（[`SubjectSearch.swift`](../../Packages/DokiCore/Sources/DokiCore/SubjectSearch.swift)、[`AIToolAndPersonaModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIToolAndPersonaModels.swift)）**：补齐高频日本新字体→简体映射表（`豊→丰`、`沢→泽`、`桜→樱`、`黒→黑`、`斉/斎→齐` 等）；为 `AICreditCardData`/`AIStudioCardData` 新增向后兼容 `aliases`、为 `AISubjectCardData` 新增 `listHeadline`；在 System Prompt 落地「最少必要调用」「工具排他边界」「专题工具按需触发」与「跨话题忽略当前浏览上下文」纪律。
  - **工具层全量交集与防盲取（[`AICompanionTools.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionTools.swift)）**：`get_character_or_person` 与 `get_studio_works` 全量比对本地追番台账返回 `watched_works`/`user_status` 并新增 `only_user_watched: Bool`；`get_user_library` 新增 `tags`/`min_user_rate`/`sort`；新增 `bestSubjectMatch`/`bestEntityMatch` 拒绝弱模糊无关结果；`get_taste_recommendations` 未匹配显式长氛围词时不再静默兜底为 `["日常","治愈"]`。
  - **统一卡片策展器与 iOS 一体档案卡（[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)）**：重构 `selectRelevantCards` 实现全类型正文接地剪枝、父人物/厂牌卡 Tier 0 置顶保护、`.credit`/`.studio` 归属优先于 `.detail`、多工具结果向主实体/唯一番剧面板收敛、专题卡自动抑制冗余零散番剧卡，并将 `[已展示卡片: ...]` 限窗为最近 2 轮助手消息；iOS 落地 `integratedCreditArchivePanel`/`integratedStudioArchivePanel`，将人物/厂牌头部 +「我看过的作品 / 代表作品」列表 + 底部「查看全部作品 ›」融为单张一体档案卡。
  - **12 场景单测、iOS 快照与实网 DeepSeek 验证（[`SubjectSearchTests.swift`](../../Packages/DokiCore/Tests/DokiCoreTests/SubjectSearchTests.swift)、[`AICompanionModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/AICompanionModelTests.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）**：新增 12 场景系统回归矩阵、一体档案卡浅/深色快照，并将 opt-in 实网 DeepSeek 评估扩展至 9 题（含「丰崎爱生有哪些作品我看过」、声优介绍、厂牌+跨轮追问、科幻/悬疑双筛选合并、今日放送、治愈推荐、联网查芙莉莲第二季、带无关旧页上下文纯闲聊）。
- 首次失败与修复：首轮主机测试暴露两处预期差异（`DokiAITests` 校验 Prompt 原文精确短语；`Bug #22` 桩数据用 `"非精选厂牌工作室"` 响应 `"测试声优"` 被新防盲取守卫拦截，以及 `deduplicatedAliases` 按新字体折叠后把 `"丰崎爱生"` 视为与 `"豊崎愛生"` 重复）；同步修正后全部通过。首看一体档案卡快照发现已看行副标里「已看」与下方粉色 `✓ 已看` 角标重复，随即精修并复验快照。
- 验证：
  - 主机共享包（`python3 scripts/acceptance.py test AI-AGENT-SYSTEM-OVERHAUL-001 --host`）：`DokiAI` **33/33**、`DokiAppCore` **269/269**、`DokiCore` **556/556**、`DokiPlayback` **59/59**、`DokiUI` **8/8**（共 **925/925** 全绿）。
  - iOS 模拟器（`scripts/ios-lane.sh --task AI-AGENT-SYSTEM-OVERHAUL-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：**11/11** 全绿（`runs/xctest-c8d6a270410b.json`）。
  - 真实 DeepSeek + Bangumi 端到端实测（`DOKI_LIVE_AGENT_TEST=1 swift test --package-path Packages/DokiAppCore -j 4 --no-parallel --filter liveAgentRealQuestionsEvaluation`）：**9/9** 全绿（41.6 秒，全部题目 `番剧分组 <= 1`；「丰崎爱生有哪些作品我看过」单次调用返回 `豊崎愛生` + 3 部已看作品一体卡；携带旧页面上下文纯闲聊 0 工具 0 卡片）。
  - macOS 构建（`scripts/mac-lane.sh build-app`）：**BUILD SUCCEEDED**。
  - 终图实看：实看 `ai-integrated-credit-archive-{light,dark}`（夹具快照，单张一体卡层次清晰、零重复「已看」文案）、`ai-credit-cards-order-light` 与 `ai-converged-search-cards-light`。
  - 收口门禁：`acceptance.py review` / `acceptance.py check AI-AGENT-SYSTEM-OVERHAUL-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 与 `local-cleanup.sh --check` 全绿。

## 2026-12-26 · IOS-AI-CHAT-SCROLL-OFFSET-001 · 根治 iOS 看板娘聊天页首次进入/切换对话消息上移空白

- 需求与背景：用户反馈进入 Agent 聊天界面时消息全部上移出视野，初始看到一片空白，必须手动滑动一下才会显示之前的聊天记录。
- 根因定位（iOS 27.3 模拟器与用户真实 4 条巨型富卡片对话复现）：
  1. **`LazyVStack` 异构行高估算失真（核心根因，100% 空白屏复现）**：`LazyVStack` + `.defaultScrollAnchor(.bottom, for: .initialOffset)` 在 45pt 短气泡与 1500pt+ 巨型富卡片回复（且尾部 2 条合并为单一 `VStack` 子节点）混排时，将上方未测量的短消息也按 ~1600pt 估算，使 4 条真实总高 `3891pt` 的对话被虚估成 `4876pt`，`contentOffset.y` 停在 `4105pt` 的空白尾区里把全部真实消息推至屏幕上方视野外；直接首进时也会偶发锚底失效停在顶部 `-144.33pt`。
  2. **跨会话复用 `ScrollView` 与动画事务内挂载**：未按会话 ID 重置 `ScrollView` 导致从长富卡片切到中等对话时 `contentSize` 虚高至 `1946pt`（真实 `512pt`）整屏空白；`deferInitialStream` 的 `withAnimation` 与外层 `.animation(..., value: chatContentPhase)` 引发几何插值与 `contentOffset.y > maxY` 过冲滞留。
  3. **`onScrollGeometryChange` 逐像素写 `@State`**：每 1pt 滚动均写 `@State distanceFromBottom` 触发帧内重复重绘与 `[Invalid Configuration]` 警告，且残留重复 `.task`。
- 核心改动（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）：
  - **确定性 `VStack` + 尾部窗口化**：将消息流从 `LazyVStack` 改为确定性 `VStack`（精确测量零虚估，杜绝空白尾区），超长对话默认展示最近 30 条并在顶部提供「查看更早的 N 条消息」按需展开（每步 +30，切会话重置），兼顾首进流畅度（Keychain/头像/Markdown 缓存与零滚动内 `.glassEffect` 保持不变）。
  - **会话级隔离 + 脱离动画挂载 + 几何回调锚底**：为 `ScrollViewReader` 绑定 `.id(scrollSessionID)`；移除外层 `Group` 的隐式动画与重复 `.task`，`deferInitialStream` 改为无动画挂载 + 独立 `isMessageStreamVisible` 透明度淡入；将底部 `22pt` 留白合入 `ai-chat-bottom`（`height: 34`），在 `onScrollGeometryChange` 首次收到该会话真实布局几何时完成精准锚底（短对话保持顶对齐）并在 `isOverscrolledPastBottom` 时无动画回正；用非响应式 `ChatScrollTracker` 仅在跨越 `120pt` 阈值时更新 `@State isAwayFromBottom`。
  - **回归测试与像素非空校验**：`AICompanionIOSTests/testFirstEntryScrollPositionAcrossConversationLengths` 覆盖 8 组场景（含精确还原真实 4 条 6 卡+8 卡对话的直接首进与从 2 条 401 失败对话切入、长→中会话切换、12 轮富卡片无延迟/6 轮短尾、短对话、空态→12 轮深色、半屏 `.medium` Sheet 深色），校验 `minY <= contentOffset.y <= maxY`、锚底精度、无估算膨胀以及视口中段像素边缘密度（防止空白屏逃逸）。
- 验证：
  - iOS 模拟器单测与快照（`scripts/ios-lane.sh --task IOS-AI-CHAT-SCROLL-OFFSET-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：**10/10** 全绿、零 `[Invalid Configuration]` 警告（`runs/xctest-8c85db9de789.json`）。
  - 主机共享包单测（`python3 scripts/acceptance.py test IOS-AI-CHAT-SCROLL-OFFSET-001 --host`）：`DokiAI` **33/33**、`DokiAppCore` **268/268** 全绿。
  - 终图实看：实看 `verify-real-4msg-huge-direct`、`verify-real-2failed-to-4huge`（两次均精准落在 `3120.33 / 3891.33`，修复前后者为整屏空白、前者卡死顶部）、`verify-switch-big-to-med`、`verify-empty-to-12rich-dark`、`verify-sheet-medium-12rich-dark` 夹具终图，并实装新版 `Doki.app` 至已启动 iPhone 17 模拟器直接启动 `--demo-open-ai-chat` 实看真实数据终图 `live-real-ai-chat.png`。
  - 收口门禁：`acceptance.py check IOS-AI-CHAT-SCROLL-OFFSET-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿。

## 2026-12-25 · IOS-AI-AGENT-QUALITY-001 · 系统修复看板娘 Agent 工具路由、试错卡片泄露与数据质量 8 项缺陷

- 需求与背景：用户真机反馈在明确给出角色名线索（如“人物的名字是樱大门和小什么”）时，AI 首轮仍把人名截断为「樱大」拿去搜番剧，且产出 6 部毫不相干的番剧卡片霸占回复顶部，正确答案卡片反而沉底并裸露内部搜索词「风纪委员 JK」，角色卡片亦缺少头像与出处信息。借此对整个 Agent 链路做全面审计并一次性落地 P0～P2 改造。
- 核心改动：
  - **P0 正文相关性对齐、轮次收敛与同 ID 升级（[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AIToolAndPersonaModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIToolAndPersonaModels.swift)）**：为 `AISubjectCardData` 新增 `originalTitle`、为 `AICreditCardData`/`AIStudioCardData` 新增 `isExploratory`（均向后兼容解码），并将 `AISubjectCardSection.detail.title` 统一为「相关作品」；移除 `startAssistantTurn` 提前拦截重复卡片 ID 的 `seenCardIDs` 使后期权威卡片可升级早期探索卡；重构 `selectRelevantCards` 接入 `SubjectSearch.key`（简繁/全半角/空格与标点折叠）判断正文命中，自动淘汰多轮试错中的未提及 `.search` 番剧卡与误命中早期角色/厂牌卡（含其孤儿代表作），同时保留被提及声优/厂牌的完整代表作组并支持 `.search`→`.detail` 与探索卡→完整档案卡的原地升级与按相关性重排。
  - **P1 强约束工具契约、路由纪律与数据完整度（[`AICompanionTools.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionTools.swift)、[`AIToolAndPersonaModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIToolAndPersonaModels.swift)、[`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)）**：① `search_anime_entities` 将 `scope` 设为必填并细化枚举描述，系统提示词新增「人名禁搜番剧」「模糊线索反查找番先走 `web_search` 再以 `get_subject_detail` 收束」铁律；② `runSearchEntities` 复用 `SubjectSearch.tier` 重排并结合 `EntitySearchMatcher.shouldPromoteEntities` 在实体强命中时实体置顶、过滤 `.none` 弱模糊番剧卡且向模型返回 `match_quality` 提示；③ 全部角色/影人头像统一经 `CatalogCredit.approvedCreditImage`（`http→https` + 跳过空串 + `large→medium→small` 回退）根治灰头像；④ `runGetSubjectDetail` 的 `main_characters` 补齐 `character_id`/`voice_actor_id`，`runGetCreditDetail` 角色卡副标展示「《作品名》 · CV 声优名」；⑤ `IOSAIRichCards` 在 `.search` 分组收敛为 1~2 部确认作品时显示干净的「相关作品」标题不再暴露内部搜索词。
  - **P2 并发提速与防呆去重（[`AICompanionTools.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionTools.swift)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)）**：`runSearchEntities`（`scope == .all`）与 `fetchEntities` 改 `async let` 并行检索，`runGetCastOverlap` 拆出 `loadCastOverlapItem` 以 `TaskGroup` 并发加载 5 位声优档案；`startAssistantTurn` 新增按规范化 `(toolName, sortedJSONArgs)` 的同轮只读工具调用去重缓存，防止模型重复空转。
- 首次失败与修复：首编暴露 Swift 6 严格并发两处诊断（`cleanSearchQuery` 需标 `nonisolated`、`runGetCastOverlap` 中 `TaskGroup` 需拆出 `@MainActor` 辅助方法），修复后编译全绿；另在运行 `DokiAppCore` 主机单测时发现既有 `reviewDraft` 用例漏设 `app.usesFixtures = true` 导致请求真实 Bangumi 网络超时，补齐夹具模式后全量通过。
- 验证：
  - 主机单测（`python3 scripts/acceptance.py test IOS-AI-AGENT-QUALITY-001 --host`）：`DokiAI` **33/33**、`DokiAppCore` **268/268**（新增多轮试错剪枝/升级/去重/Schema/HTTPS 头像与角色 ID 回归测试）。
  - iOS 模拟器单测与快照（`scripts/ios-lane.sh --task IOS-AI-AGENT-QUALITY-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：**9/9** 全绿（含新增 `testConvergedAnimeSearchAndCharacterCardSnapshots` 浅/深色快照）。
  - macOS 构建（`scripts/mac-lane.sh build-app`）：**BUILD SUCCEEDED**。
  - 终图实看：已实看 `ai-converged-search-cards-{light,dark}` 与 `ai-credit-cards-order-{light,dark}` 夹具快照（无关试错卡零泄露、干净「相关作品」标题、角色副标含作品与 CV、声优人物卡置顶与「查看更多作品」完好）。
  - 收口门禁：`acceptance.py check IOS-AI-AGENT-QUALITY-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 与 `local-cleanup.sh --check` 全绿。

## 2026-12-25 · IOS-AI-CARDS-PERF-001 · 修复 iOS 看板娘人物卡片顺序/代表作热度排序与点击头像进 AI 页延迟

- 需求与背景：用户实机反馈两点问题：① 搜索声优（如高桥李依）时人物档案卡被排在最底端、回答中混入毫不相干的「追番清单」、代表作仅按纯评分选且只有 3 部缺少「查看更多作品」入口；② 点击顶部头像进入 AI 页面有明显延迟感。
- 核心改动：
  - **富卡片数据结构与主从排序（[`AIToolAndPersonaModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIToolAndPersonaModels.swift)、[`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)）**：为 `AISubjectCardData` 新增向后兼容可选字段 `popularityCount` / `groupAction`（`AISubjectGroupAction`）/ `isBackgroundContext`，为 `AICreditCardData` 新增 `totalWorkCount`；`IOSAIRichCardsRail` 改按实体首出现顺序排布面板并保证人物/厂牌卡始终排在其代表作面板之前，同时在代表作/厂牌面板底部渲染原生「查看 XX 的全部 N 部作品 ›」动作行直达 `IOSCreditDetailView` / `IOSStudioProfileView`。
  - **代表作按主役与追番人数排序 + 背景追番去噪（[`AICompanionTools.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionTools.swift)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`CreditDetailModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/CreditDetailModel.swift)）**：`CreditWorksSort` 新增 `popularity`（「最多追番」，基于 `collected + watching + wish` 兜底 `ratingCount`），iOS/macOS 人物页自动继承；`runGetCreditDetail` 优化预选池（主役优先、复用地端已缓存并交替覆盖新老经典，富化上限扩至 42 部且调用 `mergeCatalog` 写回缓存），按主役权重 × 追番人数排序并做同系列续季去重，默认产出 5 部代表作卡片与角色/追番人数副标；`runGetUserLibrary` 为无 `query` 的泛化台账查询标注 `isBackgroundContext: true`，`selectRelevantCards` 在已有主体卡时自动抑制未被正文提及的背景追番卡，并将同 ID 重复 `.credit`/`.studio` 卡原地升级为更丰富元数据。
  - **消除点击头像进 AI 页延迟（[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSAIComponents.swift`](../../App/iOS/Screens/IOSAIComponents.swift)、[`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)、[`IOSAIMarkdownView.swift`](../../App/iOS/Screens/IOSAIMarkdownView.swift)）**：① `AICompanionModel` 内存缓存 Keychain 凭据消除单帧 12+ 次同步 `SecItemCopyMatching` IPC；② 为 `IOSAIAvatar` 自定义头像解码、`IOSAIMarkdownView` 块级 AST 与 `IOSAIMarkdownInlineRenderer` 行内 `AttributedString` 全部补齐 `NSCache`；③ 彻底移除滚动区内 `IOSAIPanel` 与每行播放钮的几十层嵌套 `.glassEffect` 离屏折射（改用与气泡一致的霜面微透卡片，仅悬浮顶/底栏保留 Liquid Glass）；④ 消息列表改由 `ScrollView` 直接承载 `LazyVStack` + `.defaultScrollAnchor(.bottom, for: .initialOffset)`（尾部 2 条合为稳定叶子防流式抖动），全屏入口启用两阶段直出（首帧即现玻璃舞台与顶/底栏、下一帧顺滑淡入尾部消息），实测 12 条含富卡片长对话首帧布局由 **609ms 骤降至 36ms（17× 提速，含首绘 85ms）**；⑤ `IOSRootView` 将全屏浮层与半屏上下文 Sheet 统一收进独立 `@Observable` 宿主 `IOSAIChatOverlayHost` 避免重算 5-Tab `TabView`，移除 `IOSAIToolbarButton` 冗余双按压 `ButtonStyle` 并收拢为单段 `0.30s` 轻快进场。
  - **顺手修复的视觉竞态**：实看首轮快照发现 `baselineMessageIDs` 在 `onAppear` 初始化会与子视图 `IOSAIMessageEntranceModifier` 形成竞态导致既有历史消息首帧 `opacity(0)`，改为 `IOSAIChatView.init` 同步初始化并让历史富卡片首帧直出后复验全绿。
- 验证：
  - 主机单测（`python3 scripts/acceptance.py test IOS-AI-CARDS-PERF-001 --host`）：`DokiAI` **33/33**、`DokiAppCore` **266/266**（含代表作排序/系列去重/背景追番过滤、Keychain 缓存计数与 `CreditWorksSort.popularity` 新单测）。
  - iOS 模拟器单测与快照（`scripts/ios-lane.sh --task IOS-AI-CARDS-PERF-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：**8/8** 全绿（含新增 `testCreditCardLeadsRepresentativeWorksWithSeeAllFooterSnapshots` 浅/深色快照）。
  - macOS 构建（`scripts/mac-lane.sh build-app`）：**BUILD SUCCEEDED**。
  - 终图实看：已实看 `ai-credit-cards-order-{light,dark}`、`ai-chat-glass-backdrop-light`、`ai-chat-glass-reduce-transparency-light`（夹具快照）及真实联网模拟器 `live-ai-overlay.png` / `live-credit-takahashi.png`。
  - 收口门禁：`acceptance.py check IOS-AI-CARDS-PERF-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 与 `local-cleanup.sh --check` 全绿。

## 2026-12-25 · PRIVACY-SANITIZE-001 · 开源发布前全仓 P0/P1 隐私脱敏与 check-docs 门禁加固

- 核心改动：脱敏 [`SyncServer/pull-backup.sh`](../../SyncServer/pull-backup.sh)（改环境变量）、[`SyncServer/doki-sync.service`](../../SyncServer/doki-sync.service)（`User=doki-sync`）、[`SyncServer/README.md`](../../SyncServer/README.md) 与 `Server/README.md`；清理代码与测试中的个人 Bangumi UID/昵称、本机路径、内网 IP 与个人域名（[`MacDebugTour.swift`](../../App/macOS/MacDebugTour.swift)、Mac/TV/Core/AppCore 测试与脚本）；全量脱敏活跃与归档日志（`DECISIONS.md`、`MULTIPLATFORM_PLAN.md`、`WORK_LOG.md`、`WORK_LOG-archive.md`、`DECISIONS-001-229.md`、`HISTORY.md`）中的个人域名、设备 UDID/名、端口与 VPS 运维细节；加固 [`scripts/check-docs.py`](../../scripts/check-docs.py) 对全部文档与源码/脚本拦截个人绝对路径、硬编码 SSH IP、UDID 与密钥前缀。
- 首次失败与修复：首轮跑 `DokiCore` 主机单测时 `ProgressSyncTests.clientFallsBackToSecondaryURLWhenPrimaryIsUnreachable` 暴露 `StubTransport` 仍匹配旧 `192.168.1.99`，同步更新至 `192.0.2.99` 后复跑全绿。
- 验证：`SyncServer` 13/13、`scripts/tests` 102/102（`runs/host-c4b5f3aaa9cb.json`）、`DokiCore` 556/556（`runs/host-db22522ce9d2.json`）、`DokiAppCore` 264/264（`runs/host-b622dc13c306.json`）、`DokiMacTests/BrowseModelTests` 13/13（`runs/xctest-8c3d42a00328.json`）、全仓 P0/P1 零残留复扫、`check-docs.py`（24 篇 Markdown + 全仓源码/脚本隐私门禁）与 `acceptance.py check PRIVACY-SANITIZE-001` 全绿。

## 2026-12-25 · DOCS-README-OPENSOURCE-001 · 面向开源发布完善中英文 GitHub README、MIT 协议与全真实数据三端截图

- 核心改动：
  - 新增根目录 [`LICENSE`](../../LICENSE)（MIT）与英文版 [`README.en.md`](../../README.en.md)，在中英文 README 顶部加入 `简体中文 · English` 互跳栏与 MIT License Badge。
  - 按用户反馈彻底移除全部演示夹具截图（`星海邮差` 播放器/调试对话/旧发现页），基于真实联网数据（**Bangumi + TMDB + 弹弹play**）重新采集并优化 23 张脱敏高清实机图至 `docs/assets/screenshots/`：Apple TV 4K 2×2（《葬送的芙莉莲》影院详情、京都动画厂牌殿堂、4K 放映大厅双态、番剧库焦点墙双态 + 折叠《紫罗兰永恒花园》详情）、Apple Silicon Mac 2×2 全双态（《葬送的芙莉莲》动态溶色详情、京都动画品牌溶色殿堂、广播导播台、番剧库 + Inspector 快检，左下角个人账号卡全部按主题色像素级脱敏为 `Doki 用户`）、iPhone 4 列 + 折叠精选（《葬送的芙莉莲》深彩影院详情、ON-AIR 放映台双态、番剧片库双态、干净对话流 AI 看板娘双态与京都动画厂牌画幕，统一 `09:41` 满电状态栏）。
- 验证：`python3 scripts/check-docs.py`、`python3 scripts/sync-opt-in-tests.py --check`、`git diff --check`、`scripts/local-cleanup.sh --check`、中英文 README 全部图片/链接/孤儿文件校验与 `python3 scripts/acceptance.py check DOCS-README-OPENSOURCE-001`（`verified`）全绿。

## 2026-12-25 · IOS-AI-MOTION-POLISH-001 · iOS 看板娘全链路 Apple 原生动画与跨页转场升级

- 需求与背景：用户反馈新增的 AI 看板娘交互页面缺乏丝滑动画与页面间连贯转场（全屏进出仅平淡淡入、半屏展开全屏先关闭再重开会闪回底层、卡片进详情与二级弹窗无共享元素 Zoom、思考与工具调用仅静态转圈、底栏与按钮缺乏按压反馈）。与用户对齐方案后，按「克制灵动的 Apple 原生味」一次性完整落地全链路动效，同时严守流式输出零抖动与 `dokiReduceMotion` 无障碍降级。
- 核心改动：
  - **统一动效 Token 与微交互基件（[`IOSAIComponents.swift`](../../App/iOS/Screens/IOSAIComponents.swift)）**：新增 `IOSAIMotion`（`snappy`/`smooth`/`stage`/`gesture` 四档弹簧预设、下拉关闭进度/阈值与交错延迟数学）、`IOSAIPressableStyle`（克制弹性按压 `ButtonStyle`）、`IOSAIAvatarAuraRing`（仅流式生成时激活的樱粉→鸢尾紫旋动呼吸环，静止 0 开销）、`IOSAIThinkingPulseDots` + `IOSAIShimmerText` + `IOSAIAnimatedToolStatusLabel`（呼吸三点+柔光扫字+多步骤工具垂直轮播）、`IOSAIMessageEntranceModifier` / `IOSAIStaggerEntranceModifier` / `IOSAIRichCardsEntranceModifier`、`IOSAIImageLightboxView`（双击缩放+下拉跟手关闭）与 `iosAISheetZoomSource` / `iosAISheetZoomDestination`；`IOSAIGlassStage` 增加流式极克制环境微呼吸；`IOSAIToolbarButton` 接入弹性按压与流式头像呼吸环。
  - **全屏进出、半屏无缝展开与跨页 Zoom（[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)、[`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)）**：全屏聊天打开时底层 `TabView` 轻微后退微缩（`0.964`）并随顶栏下拉关闭手势实时回弹，玻璃舞台以 `.topTrailing` 锚点弹簧铺开；半屏上下文 Sheet 点「全屏展开」改由同一 Sheet 原地弹簧拉升至 `.large` 并实时切换 `isContextSheet: aiContextSheetDetent == .medium`（补齐 `isPresentedInSheet` 顶部呼吸间距避开系统拖条），彻底消除先 dismiss 再 present 的底层闪回；为全屏与半屏聊天 `NavigationStack` 注入专属 `IOSZoomCoordinator` + `@Namespace`，在 `IOSAIRichCardsRail`（番剧行封面、系列入坑路线、班底羁绊作品）接入 `.matchedTransitionSource`，实现与首页一致的原生 `.navigationTransition(.zoom)` 进详情与弹回。
  - **对话流、二级弹窗 Zoom 与液态底栏（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)）**：历史对话/角色契约/模型选择与消息/已选大图全部接入 `.matchedTransitionSource` + `.navigationTransition(.zoom)`；顶栏支持下拉跟手关闭、角色切换弹簧切镜、茶话会第二角色小头像交叠滑出、空态问候与 4 条快捷问题交错入场；仅实时新发消息触发轻弹入场不干扰历史加载与流式字符追加；思考披露栏箭头改连续 `rotationEffect(180°)` + 弹簧展开，富卡片在流式收尾后带轻触感弹簧浮出；底栏右侧发送↔停止合并为单按钮原地 `.contentTransition(.symbolEffect(.replace))` 弹性形变，配合思考模式 `.symbolEffect(.bounce)` 与 `.sensoryFeedback`。
  - **契约库与播放器陪看抽屉（[`IOSAIPersonaSheet.swift`](../../App/iOS/Screens/IOSAIPersonaSheet.swift)、[`IOSPlayerAICompanionDrawer.swift`](../../App/iOS/Player/IOSPlayerAICompanionDrawer.swift)）**：角色契约库搜索态/列表态柔和切换、检索改用呼吸流光指示器、契约按钮三态形变配 `.success` 触感；播放器陪看抽屉补齐截帧快门闪光反馈+缩略图弹性展开、横屏唤起键盘折叠快捷条过渡、微吐槽胶囊符号替换与思考脉冲指示器。
  - **单测与快照覆盖（[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）**：新增 `testAIMotionMathAndAnimatedStreamingSnapshots`，校验 `IOSAIMotion` 数学边界并生成浅/深色茶话会流式工具轮播+头像呼吸环及 `.minimal` 减少动态效果降级态快照。
- 首次失败与修复：首编暴露新单测 `AIPersona` 构造参数 `customAvatarData` 顺序及 `dokiReduceMotion` 只读键问题，修正参数顺序并改用 `.environment(\.dokiVisualEffectsLevel, .minimal)` 后 7/7 全绿；实看首轮截图与用户真机反馈又收敛 3 处细节——① 半屏上下文 Sheet 拉满 `.large` 时 58pt 头像上沿略贴系统拖条，新增 `isPresentedInSheet` 增加顶部呼吸间距解决；② 底栏停止按钮移除多余 `GlassEffectContainer`+`glassEffectID` 嵌套改用单按钮原地符号替换；③ 根层移除挂在 `TabView` 上的 `.scaleEffect`/`.brightness` 与 `NavigationStack` 外壳 `.scale` 转场（避免 iOS 26 离屏合成层切掉 `TabView` 顶/底安全区外延而在浅色模式下露出上下白边），改为全出血 `IOSAIGlassStage` 锚定四边、仅前景内容执行弹簧缩放与跟手位移，实图复验四边 100% 零白边。
- 验证：
  - iOS 单元与快照（`scripts/ios-lane.sh --task IOS-AI-MOTION-POLISH-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：**7/7** 全绿（`runs/xctest-3e51ec2ba778.json` 与追修复跑通过）。
  - iOS 真实联网全链路 + 卡片 Zoom 返回 + 播放器陪看 UI 回归（`AICompanionWalkthroughUITests` 3 项用例：`testRealUserEndToEndWalkthroughLight`、`testAICardNavigationReturnsToCompanionAndContextClearSticks`、`testRealUserWalkthroughPlayerAndDarkMode`）：**3/3** 全绿（`runs/xctest-cf8681efba95.json`、`runs/xctest-1c5f207d93fc.json`、`runs/xctest-9644d19769dc.json`）。
  - 终图与录屏抽帧实看：实看浅/深色流式呼吸环与茶话会快照（`screens/snapshots-v2/ai-motion-streaming-tea-party-{light,dark}.png`）、降级态（`ai-motion-reduce-motion-dark.png`）、真实联网深色首页+浅色聊天零白边终图（`screens/edge-fix/live-discover-light-ai-chat.png`）、半屏无缝展开 `.large`（`screens/walkthrough/26..27`）及富卡片进详情返回与播放器截帧实图（`screens/edge-fix/50..52`、`screens/card-player/34..35`）。
  - 收口门禁：`acceptance.py check IOS-AI-MOTION-POLISH-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check` 与 `git diff --check` 全绿。

## 2026-12-25 · IOS-AI-ORB-GEMINI-001 · 全站 5 页看板娘入口升级为 Gemini 级 44pt 独立液态玻璃镜框圆钮

- 需求与背景：用户对比 Gemini 右上角圆形头像钮指出原 `26pt` 头像在 `44pt` 外圈中占比偏小（四周留 `9pt` 厚灰边）、且多按钮页把实心彩色头像与镂空图标挤在同一个合并胶囊里失衡，确认按「`44×44` 独立液态玻璃圆钮 + `36pt` 头像（`4pt` 细镜框环）+ `ToolbarSpacer(.fixed)` 独立拆分」方案升级全站 5 页。
- 核心改动：
  - **独立镜框圆钮（[`IOSAIComponents.swift`](../../App/iOS/Screens/IOSAIComponents.swift)）**：将 `IOSAIToolbarGlyph` 升级为 `IOSAIToolbarButton`（`44×44` 圆形 `.glassEffect(.regular.interactive(), in: Circle())`，减少透明度自动降级实底细描边圆钮），头像直径由 `26pt` 提升至 `36pt`（占比 82%，四周均匀 `4pt` 透亮镜框环 + `0.5pt` 细内描边），默认无头像态同步放大至 `18.5pt` 樱粉→薰衣草紫流光 `sparkles`。
  - **全站 5 页拆分独立圆钮**：[`IOSDiscoverView.swift`](../../App/iOS/Screens/IOSDiscoverView.swift)、[`IOSBroadcastView.swift`](../../App/iOS/Screens/IOSBroadcastView.swift)、[`IOSMyDokiView.swift`](../../App/iOS/Screens/IOSMyDokiView.swift)、[`IOSSubjectDetailView.swift`](../../App/iOS/Screens/IOSSubjectDetailView.swift) 与 [`IOSStudioProfileView.swift`](../../App/iOS/Screens/IOSStudioProfileView.swift) 统一将看板娘入口置于独立 `ToolbarItem(placement: .topBarTrailing)` + `.sharedBackgroundVisibility(.hidden)`，并在放送/我的/详情/厂牌中通过 `ToolbarSpacer(.fixed, placement: .topBarTrailing)` 与旁侧周视图/设置/`···` 拆成独立圆钮，保持既有 `accessibilityIdentifier` 与回调。
- 验证：
  - iOS 模拟器（`scripts/ios-lane.sh --task IOS-AI-ORB-GEMINI-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/BrowseModelTests -only-testing:DokiiOSTests/AICompanionIOSTests`）：**28/28** 全绿（`runs/xctest-93456a7c2e5e.json`）。
  - 终图实看：实看真实联网白底首页（`screens/live/live-discover-light.png`，`36pt` 头像配 `4pt` 细玻璃环透亮精致）与放送/我的/详情/厂牌双态快照（`ios-ai-btn-broadcast-{avatar,default}-light.png`、`ios-ai-btn-mydoki-avatar-light.png`、`ios-ai-btn-detail-avatar.png`、`ios-studio-profile-dark.png`，两颗独立 `44×44` 液态玻璃圆钮间距匀称、视觉重心平衡）。
  - 收口门禁：`acceptance.py check IOS-AI-ORB-GEMINI-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check` 与 `git diff --check` 全绿。

## 2026-12-25 · IOS-AI-BUTTON-UNIFY-001 · 全站 5 页统一紧凑纯图标看板娘入口

- 需求与背景：用户对比发现首页与放送等其余页面的 AI 入口样式不一致，确认按「全站统一纯图标样式（有头像显示圆形看板娘头像、默认显示樱紫流光星标，融入各页原生液态玻璃工具栏）」统一改造全部 5 个入口页面。
- 核心改动：
  - **共享纯图标组件（[`IOSAIComponents.swift`](../../App/iOS/Screens/IOSAIComponents.swift)）**：为 `IOSAIAvatar` 补 `.renderingMode(.original)` 防止自定义头像在原生导航栏中被单色模板化；新增 `IOSAIToolbarGlyph`（`28×28` + `.compositingGroup()`），有契约/自定义头像时呈现 `26pt` 原色圆形头像配细描边，默认看板娘呈现樱粉→薰衣草紫流光 `sparkles`（流式输出时支持呼吸脉动）。
  - **全站 5 页统一接入**：移除 [`IOSDiscoverView.swift`](../../App/iOS/Screens/IOSDiscoverView.swift) 单独的带文字胶囊，改用原生 `ToolbarItem(placement: .topBarTrailing)` + `IOSAIToolbarGlyph`；同步将 [`IOSBroadcastView.swift`](../../App/iOS/Screens/IOSBroadcastView.swift)、[`IOSMyDokiView.swift`](../../App/iOS/Screens/IOSMyDokiView.swift)、[`IOSSubjectDetailView.swift`](../../App/iOS/Screens/IOSSubjectDetailView.swift) 与 [`IOSStudioProfileView.swift`](../../App/iOS/Screens/IOSStudioProfileView.swift) 的右上角 AI 按钮替换为同一 `IOSAIToolbarGlyph`，保留全部既有 `accessibilityIdentifier` 与上下文回调。
  - **跨页双态快照（[`BrowseModelTests.swift`](../../App/iOSTests/BrowseModelTests.swift)）**：更新 `testIOSDiscoverChromeAndAIEntryButtonSnapshots` 覆盖首页、放送、我的、番剧详情在默认樱紫星标与契约头像双态下的原生工具栏渲染。
- 验证：
  - iOS 模拟器（`scripts/ios-lane.sh --task IOS-AI-BUTTON-UNIFY-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/BrowseModelTests -only-testing:DokiiOSTests/AICompanionIOSTests`）：**28/28** 全绿（`runs/xctest-558474555335.json`）。
  - 终图实看：实看真实联网浅色首页（`screens/live/live-discover-light.png`，纯白海报右上角原生液态玻璃圆钮+圆形头像）与全站 5 页默认樱紫星标/契约头像快照（`ios-ai-btn-discover-{default,avatar,scrolled}.png`、`ios-ai-btn-broadcast-{default,avatar}-light.png`、`ios-ai-btn-mydoki-{avatar-light,default-dark}.png`、`ios-ai-btn-detail-avatar.png`、`ios-studio-profile-dark.png`），确认 5 页视觉完全统一、色彩与液态玻璃融合自然。
  - 收口门禁：`acceptance.py check IOS-AI-BUTTON-UNIFY-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check` 与 `git diff --check` 全绿。

## 2026-12-25 · IOS-SWIPE-LIST-FIX-001 · 修复全站左滑删除纯白空块与 AI 列表双层套娃边框

- 需求与背景：用户真机反馈在「历史对话」Sheet 左滑删除时，删除键变成纯白无字方块，且激活行圆角胶囊外层还套了一层尖角矩形底框，要求排查成因并全面检查同类问题一并修复。
- 根因排查：
  1. **删除键纯白空块**：SwiftUI `.swipeActions` 中的 `Button(role: .destructive)` 会继承祖先 `.tint(Color.primary)`（深色下为纯白 `#FFFFFF`，与白色前景文字/图标完全融为纯白块；浅色下变黑而非系统破坏性红），波及历史对话、角色契约库、播放历史主列表/单集展开 Sheet、共享个人页历史及羁绊记忆管理全部 6 处 `.swipeActions`。
  2. **胶囊外层矩形套娃**：历史对话（`IOSAIConversationsSheet`）、角色契约库（`IOSAIPersonaSheet`）与选择模型（`IOSAIModelPickerSheet`）均在 `.insetGrouped` 列表已设置 `.listRowBackground(rowCardBackground)` 的前提下，又在行内嵌套了带 `.padding(.horizontal, 6).padding(.vertical, 3..5)` 的内层 `RoundedRectangle(cornerRadius: 16..18)`；静止时外圈露灰边，左滑时 UIKit 展开行矩形底直接露出一层尖角外框。
- 核心改动：
  - **统一满幅行高亮（[`IOSAIComponents.swift`](../../App/iOS/Screens/IOSAIComponents.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSAIPersonaSheet.swift`](../../App/iOS/Screens/IOSAIPersonaSheet.swift)）**：新增 `IOSAICardTone.rowBackground(isHighlighted:scheme:reduceTransparency:)` 将激活行樱粉微高亮直接合成到 `.listRowBackground`，彻底移除 `conversationRow`、`personaRow` 与 `modelRow` 内层嵌套圆角矩形与多余外边距，由 `.insetGrouped` 原生圆角统一裁剪。
  - **全站 6 处 `.swipeActions` 显式标红**：在 [`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)（历史对话）、[`IOSAIPersonaSheet.swift`](../../App/iOS/Screens/IOSAIPersonaSheet.swift)（角色契约库）、[`IOSPlaybackHistoryList.swift`](../../App/iOS/Screens/IOSPlaybackHistoryList.swift)（主列表与单集 Sheet）、[`SharedProfileView.swift`](../../App/AppleShared/Screens/SharedProfileView.swift) 与 [`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)（羁绊记忆）全部左滑删除按钮显式补齐 `.tint(.red)` 与 `Label("删除", systemImage: "trash")`。
  - **自动化左滑验证（[`AICompanionWalkthroughUITests.swift`](../../App/iOSUITests/AICompanionWalkthroughUITests.swift)）**：新增 `testAISwipeDeleteRevealsRedDestructiveActionWithoutOuterBox`，在深/浅色模式下实测对「历史对话」条目左滑露出删除键并截图校验。
- 验证：
  - iOS 模拟器（`scripts/ios-lane.sh --task IOS-SWIPE-LIST-FIX-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests -only-testing:DokiiOSUITests/AICompanionWalkthroughUITests/testAISwipeDeleteRevealsRedDestructiveActionWithoutOuterBox`）：**7/7** 全绿（`runs/xctest-400a2601ec39.json`）。
  - macOS 回归（`scripts/mac-lane.sh --task IOS-SWIPE-LIST-FIX-001 verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`）：**13/13** 全绿（`runs/xctest-78b154a5a70d.json`）。
  - 终图实看（fixture 模拟器左滑实图与单元快照）：核验 `60-dark-history-swiped.png`、`61-light-history-swiped.png`（深/浅色左滑均为原生亮红胶囊+白垃圾桶图标与「删除」文案，行卡片单层无外框套娃）及 `ai-persona-sheet-dark.png`、`ai-model-picker-sheet-dark.png`、`ai-chat-history-personas-light.png`（三页激活行均满幅贴合原生分组圆角）。
  - 收口门禁：`acceptance.py check IOS-SWIPE-LIST-FIX-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check` 与 `git diff --check` 全绿。

## 2026-12-25 · IOS-DISCOVER-CHROME-AI-001 · 移除 iOS 首页滚动矩形遮盖并重设计右上角看板娘 Liquid Glass 入口

- 需求与背景：用户反馈 iOS 首页向下滚动时出现的 `floatingTopBar`（自绘 `ultraThinMaterial` 矩形毛玻璃块 + 底部分割线）严重遮挡内容，要求移除或统一为其他页面的原生顶部效果；同时反馈首页 Hero 右上角的灰色圆形 AI 按钮样式生硬丑陋，要求重新设计。
- 核心改动：
  - **首页顶部栏与滚动边缘（[`IOSDiscoverView.swift`](../../App/iOS/Screens/IOSDiscoverView.swift)）**：彻底删除手绘 `floatingTopBar` 与 `IOSDiscoverTopBarVisibility`，对齐详情/厂牌/放送/片库/我的改用原生 `.toolbar(.visible, for: .navigationBar)` + `.toolbarBackground(.hidden, for: .navigationBar)` + `.toolbarColorScheme(.dark, for: .navigationBar)`，并在 `ScrollView` 上接入 `IOSDiscoverTopScrollEdgeModifier`（`.scrollEdgeEffectStyle(.soft, for: .top)` + `.scrollEdgeEffectHidden(!scroll.showScrollEdge, for: .top)`，带滞回阈值 `196/220pt`）：Hero 顶部保持 100% 全出血无空洞，下滚后由系统原生柔和边缘轻盈羽化，零矩形遮盖、零分割线，并天然消除推入/取消返回详情页时的导航栏显隐错位。
  - **右上角看板娘入口重设计（[`IOSDiscoverView.swift`](../../App/iOS/Screens/IOSDiscoverView.swift)）**：新建 `IOSDiscoverAIEntryButton` 并收拢至原生 `.toolbar { ToolbarItem(placement: .topBarTrailing) { ... }.sharedBackgroundVisibility(.hidden) }`，采用紧凑 `36pt` 高度 iOS 26 Liquid Glass 胶囊（`.glassEffect(.regular.interactive(), in: Capsule())`，减少透明度自动降级高对比暗底描边胶囊），从首屏 Hero 到下滚全程无缝常驻无跳变；默认内置看板娘展示樱粉→薰衣草紫流光 `sparkles` + `看板娘`，契约角色或上传自定义头像后自动展示 `26pt` 圆形 `IOSAIAvatar` + `看板娘`，保持 `ios-discover-open-ai-chat` 无障碍标识。
  - **测试同步与快照覆盖（[`BrowseModelTests.swift`](../../App/iOSTests/BrowseModelTests.swift)、[`ShellSmokeUITests.swift`](../../App/iOSUITests/ShellSmokeUITests.swift)）**：新增 `testIOSDiscoverChromeAndAIEntryButtonSnapshots` 覆盖纯白/暗色海报背景下的默认与头像态胶囊、减少透明度降级以及浅/深色宿主首页顶屏与下滚态；`ShellSmokeUITests` 改优先等待 `discover-root`。
- 首次失败与修复：首编捕获新增单测中 `AppModel` 无 `loadFixtureCatalog()` 及 `AIPersona` 参数名为 `workTitle`，修正后全量编过；首轮实看纯白底胶囊快照发现 `.tint(.black.opacity(0.24))` 与微光圆晕在亮底上偏灰、头像角标圆点在玻璃混合下发淡，随即精简为纯无染色 `.regular.interactive()` 液态玻璃、锐利樱紫流光星标与无角标纯净圆形头像，并在真实联网 App 的亮白/亮彩海报上二次实看通过。
- 验证：
  - iOS 模拟器单元+快照（`scripts/ios-lane.sh --task IOS-DISCOVER-CHROME-AI-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/BrowseModelTests -only-testing:DokiiOSTests/AICompanionIOSTests`）：**28/28** 全绿（`runs/xctest-512f010cb97f.json`）。
  - iOS 模拟器真实联网 UI 走查（`scripts/ios-lane.sh --task IOS-DISCOVER-CHROME-AI-001 verify --skip-opt-in -- -only-testing:DokiiOSUITests/AICompanionWalkthroughUITests/testRealUserWalkthroughDarkModeSurfaces`）：**1/1** 全绿（`runs/xctest-0fad3757345a.json`），验证真实首页点按 `ios-discover-open-ai-chat` 直达看板娘聊天页。
  - 终图实看：实看真实联网浅/深色首页（`screens/live/live-light-top-final.png`、`screens/live/live-dark-top-final.png`、`screens/live-ui/36-dark-discover.png`，分别覆盖契约头像态与默认星标态在白底/亮彩真实海报上的效果）与 fixture 快照（`screens/final-unit/ios-discover-ai-button-gallery.png`、`screens/final-unit/ios-discover-scrolled-{light,dark}-host.png`，验证下滚零矩形遮盖、原生柔和顶边与减少透明度降级）。
  - 收口门禁：`acceptance.py check IOS-DISCOVER-CHROME-AI-001`（`verified`）、`check-docs.py`、`sync-opt-in-tests.py --check` 与 `git diff --check` 全绿；本任务 `.xcresult` 保持 2 份上限（`local-cleanup.sh --check` 提示仓库历史 `.local/artifacts` 累计 3781 MB > 3072 MB 预算）。

## 2026-12-25 · IOS-TINT-CONSISTENCY-001 · 统一 iOS 非 TabView 浏览栈与自定外观菜单 `.tint`（保留设置页系统蓝）

- 需求与背景：用户对比发现从看板娘聊天页进入番剧详情页时「第 2 季 ⌄」切季菜单呈系统默认蓝色，而从首页直接进入为白色；根因是 `.tint(Color.primary)` 仅挂在 `TabView` 上，全屏/半屏 AI 聊天页与账号 Sheet 等独立 `NavigationStack` 均未继承该 `tint`，且页面内多处 `Menu` / `Link` 使用语义色 `.primary` / `.secondary` 而非显式 `tint`。按用户确认范围统一修复所有浏览页与自定外观菜单，并保持设置页维持系统默认蓝。
- 核心改动：
  - **浏览容器层（[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)）**：为全屏 AI 聊天 `NavigationStack`（`showAIChat`）、半屏 AI 上下文抽屉 `NavigationStack`（`showAIContextSheet`）与账号 Sheet `NavigationStack`（`showAccount`）补齐 `.tint(Color.primary)`；保持 `showSettings` 无覆盖，并在 `IOSAIChatView` 的 `showInlineSettings` 显式声明 `.tint(nil)` 以确保内联设置同样维持系统默认蓝。
  - **页面与控件自保护（[`IOSSubjectDetailView.swift`](../../App/iOS/Screens/IOSSubjectDetailView.swift)、[`IOSTagBrowseView.swift`](../../App/iOS/Screens/IOSTagBrowseView.swift)、[`IOSDiscoveryDestinations.swift`](../../App/iOS/Screens/IOSDiscoveryDestinations.swift)、[`IOSStudioProfileView.swift`](../../App/iOS/Screens/IOSStudioProfileView.swift)、[`IOSPlaybackHistoryList.swift`](../../App/iOS/Screens/IOSPlaybackHistoryList.swift)）**：为深色影院详情页（番剧/人物/厂牌）根视图补 `.tint(.white)`，为标签浏览/精选列表/播放历史及详情与播放历史附属 Sheet 补 `.tint(Color.primary)`；为切季 `Menu`、单集 `···` 菜单（含全部选集与播放历史展开 Sheet）、页底与人物简介 Bangumi `Link` 及标签页「形式 ⌄」筛选 `Menu` 补充显式 `.tint(...)`，确保即使经设置页子栈推入也不会回退为系统蓝。
  - **回归测试（[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）**：新增 `testDetailAndTagBrowseMaintainNeutralTintOutsideTabView`，在无父级 `TabView` `.tint` 的独立 `NavigationStack` 中渲染多季番剧详情（含「第 2 季 ⌄」与单集 `···`）、浅/深色标签浏览页与主设置页快照。
- 验证：
  - iOS 模拟器（`scripts/ios-lane.sh --wait --task IOS-TINT-CONSISTENCY-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests -only-testing:DokiiOSTests/BrowseModelTests/testIOSTagBrowseViewAndDetailTagRowRender`）：**7/7** 全绿（`runs/xctest-550f7389eaf9.json`）。
  - 视觉终图实看（fixture 快照）：核验 `tint-detail-season-menu-outside-tabview`（白字浅灰箭头「第 2 季 ⌄」、中性灰单集 `···`、纯白顶栏按钮）、`tint-tag-browse-outside-tabview-{light,dark}`（浅/深色「形式 ⌄」与顶栏按钮跟随主色）、`tint-settings-system-blue-light` / `ai-settings-light`（设置页保留系统默认蓝）及 AI 聊天浅/深色透底快照无回归。
  - 收口门禁：`acceptance.py check IOS-TINT-CONSISTENCY-001`、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 与 `local-cleanup.sh --check` 全绿。

## 2026-12-25 · AI-SPOILER-SHIELD-REMOVE-001 · 彻底移除看板娘防剧透（剧透盾）功能

- 需求与背景：用户明确要求删除看板娘防剧透（剧透盾）功能，避免在设置、角色库、聊天空态、上下文横幅、播放器陪看与工具返回中出现多余的防剧透限制与文案干扰。
- 核心改动：
  - **共享模型与 Prompt（[`AIToolAndPersonaModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIToolAndPersonaModels.swift)）**：删除 `AISpoilerShieldLevel`、`AISpoilerProgressHint`、`AIPersona.spoilerShieldLevel`、`AIPersonaTransferCard.spoilerShieldLevel` 与系统提示词中的全部剧透盾/红线规则；`AIPageContext` 横幅副标与快捷提问改为简洁自然的进度与安利文案（`Codable` 自动忽略旧本地/分享 JSON 中的 `spoilerShieldLevel` 字段，零迁移风险）。
  - **状态机与工具层（[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AICompanionTools.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionTools.swift)）**：删除 `defaultSpoilerShieldLevel`、`StorageKeys.defaultSpoilerShield`、`spoilerHints(...)` 与 `get_subject_detail` 中的分集标题/简介遮蔽及短评防剧透提示；`sendSpoilerFreeRecap` 精简更名为 `sendEpisodeRecap`。
  - **共享与 iOS UI（[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)、[`IOSAIPersonaSheet.swift`](../../App/iOS/Screens/IOSAIPersonaSheet.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSPlayerAICompanionDrawer.swift`](../../App/iOS/Player/IOSPlayerAICompanionDrawer.swift)）**：设置页分区改为「隐私与上下文」并删除默认剧透盾 Picker；角色编辑页分区改为「语气与性格」并删除剧透盾 Picker，角色副标改展示作品/声优/互动风格；聊天空态副标精简为纯模型名；播放器陪看抽屉去除顶栏「严防剧透」标签与提示/截帧文案中的防剧透限定。
  - **测试同步**：更新 [`DokiAITests.swift`](../../Packages/DokiAI/Tests/DokiAITests/DokiAITests.swift)（保留旧 JSON 含 `spoilerShieldLevel` 兼容解码验证）、[`AICompanionModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/AICompanionModelTests.swift) 与 [`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)。
- 验证：
  - 主机单测：`DokiAI` **33/33**（`runs/host-b0249f049146.json`）、`DokiAppCore` **264/264**（`runs/host-09ce420f9eb1.json`）。
  - iOS 模拟器：`AICompanionIOSTests` **5/5** + `AICompanionWalkthroughUITests/testAICardNavigationReturnsToCompanionAndContextClearSticks` **1/1** 全绿，实看空态、上下文横幅、角色契约库、设置页与播放器陪看终图（fixture 快照与模拟器实图）。
  - macOS 回归：`DokiMacTests/BrowseModelTests` **13/13**（`runs/xctest-fe16034f95a0.json`）。
  - 收口门禁：`acceptance.py check AI-SPOILER-SHIELD-REMOVE-001`、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿。

## 2026-12-25 · IOS-AI-CHAT-UX-TIDY-001 · iOS 看板娘聊天页菜单收拢、多模型搜索弹窗与交互去重

- 需求与背景：用户真机体验反馈顶栏弹窗中直接平铺模型在多模型供应商（如 GPT/OpenRouter/Ollama）下会不断拉长弹窗，要求把模型收进单独按钮并全面排查聊天页其余交互不合理点后按推荐方案一次性改造。
- 核心改动（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）：
  - **顶栏居中菜单收束（零拉长、零截断）**：主菜单固定为紧凑 5–6 项——`切换看板娘 ›`（二级子菜单，>8 位直接提示进入带搜索的「角色契约库…」）、`双人茶话会 ›`（移除 `.prefix(6)` 截断）、`创意玩法 ›`、`模型 · <当前模型>`（≤8 个模型二级子菜单勾切 + 刷新；>8 个模型弹出新建可搜索磨砂玻璃 Sheet `IOSAIModelPickerSheet`，支持按名称/ID 模糊搜索、展示思考/看图/联网能力与右上角刷新）、`深度思考 · 开/关`、`模型与 API 设置…`。
  - **左下 `+` 菜单去重**：移除与顶栏重复的深度思考、模型切换与 API 设置，专注「向对话发内容」（选择图片 + 5 项快捷玩法指令）。
  - **底部输入框右侧「思考 + 发送」并存不互斥**：右侧固定保留发送/停止主圆钮，支持深度思考时紧邻左侧常驻紧凑 `34pt` `🧠` 快捷开关（开启淡樱花粉圆底），打字时依然随时可见可切。
  - **AI 气泡顶部思考与工具查询合并**：合并原上下堆叠的 `reasoningDisclosure` 与易截断横滑工具条为单行可展开 `processDisclosure`（如 `已思考 · 完成 2 项查询 ⌄` / `已完成 1 项查询 ⌄`），展开后完整分行呈现全部工具记录与思考过程，永不截断。
  - **半屏左上角对齐与回底圆钮微调**：半屏上下文抽屉左上角由与居中头像重复的「切换角色」改为统一的 `=` 历史会话按钮；居中柔粉回底圆钮距输入框抬高至 `14pt` 并补细腻玻璃高光环边。
- 首次失败与修复：首编捕获新加测试 `AIModelDescriptor` 初始化参数顺序（`supportsNativeWebSearch` 需先于 `supportsThinking`），修正后一次编过并全绿。
- 验证：
  - iOS 模拟器（`scripts/ios-lane.sh --task IOS-AI-CHAT-UX-TIDY-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests -only-testing:DokiiOSUITests/AICompanionWalkthroughUITests/testAICardNavigationReturnsToCompanionAndContextClearSticks`）：**6/6** 全绿（`runs/xctest-a85fe3e48207.json`），实看新建 `ai-model-picker-sheet-{light,dark}`、底栏思考+发送共存、气泡顶部合并披露栏与半屏统一顶栏终图（fixture 快照与模拟器交互实图）。
  - 收口门禁：`acceptance.py check IOS-AI-CHAT-UX-TIDY-001`、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 全绿。

## 2026-12-25 · IOS-AI-CHAT-STYLE-001 · iOS 看板娘聊天页气泡样式重构（保留磨砂玻璃透底舞台）

- 需求与背景：用户希望将 iOS 看板娘聊天页升级为参考图的顶栏、气泡与极简单行输入框样式（不添加底部 Tab 栏），同时明确保留 Doki 原有的磨砂玻璃透底背景与既有美观元素，融合两者的视觉优点。
- 核心改动：
  - **磨砂玻璃舞台协调与边缘渐隐（[`IOSAIComponents.swift`](../../App/iOS/Screens/IOSAIComponents.swift)）**：完整保留 `IOSAIGlassStage` 磨砂玻璃透底背景与 `IOSAIPanel` 液态玻璃富卡片；新增 `IOSAIChatStyle`（柔和樱花粉用户气泡、带细腻高光描边的霜白/雾面玻璃 AI 气泡、居中樱花粉回底圆钮配色）与纯通透渐进 `.ultraThinMaterial` 羽化层 `IOSAIEdgeBlurVeil`（不叠加不透明色条，适配 `reduceTransparency` 与 `pureBlack`）。
  - **顶栏、消息气泡与单行胶囊输入框（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)）**：
    - 主滚动区改由 `.safeAreaInset(edge: .top)` 与 `.safeAreaInset(edge: .bottom)` 承载悬浮顶栏与底栏，消息自然从顶栏与底栏背后柔和虚化穿透。
    - 顶栏采用绝对居中 `ZStack`：左侧圆形玻璃按钮（`equal` 双横线打开历史会话，半屏上下文切角色）、正中央大圆形头像（全屏 58pt / 半屏 44pt）+ 紧贴文字宽度的下叠液态玻璃名字胶囊（点击保留原完整看板娘/茶话会/创意玩法/模型/思考/设置菜单）、右侧合并胶囊双按钮组（新建对话或全屏展开 + 关闭）。
    - 消息流按角色动态调整间距（同侧 10pt / 跨侧 18pt）；用户消息为樱花粉圆角气泡，AI 回复为霜白微透圆角气泡（单人模式隐去每条消息上方冗余小头像与名字，双人茶话会及切角色历史仍按发言人轻巧标注；历史非末条隐藏常驻底部复制小图标保留长按菜单）；回到底部按钮移至输入框正上方水平居中柔粉圆钮，并修复 `bottomDistance(geometry:)` 改用 `geo.visibleRect.maxY` 根治顶部 `safeAreaInset` 下重复扣减 inset 导致的误显示。
    - 底部输入框精简为单行自适应 Liquid Glass 胶囊（无底部 Tab 栏）：左侧 `+` 弹出原生 `Menu` 收拢相册选图（`.photosPicker(isPresented:)`）、深度思考开关、模型切换与 API 设置；右侧单图标位按状态切换「深度思考 / 樱花粉发送 / 停止生成」。
    - 空态去除与顶部居中大头像重复的第二个大头像，上下文横幅增加微润衬底防文字穿透重影。
  - **气泡内 Markdown 自适应（[`IOSAIMarkdownView.swift`](../../App/iOS/Screens/IOSAIMarkdownView.swift)）**：新增 `expandsToFullWidth`（气泡模式默认 `false`），短文本回复自然紧贴文字宽度，表格/代码块/分隔线自动撑满气泡；表格与代码块在霜白/深色玻璃气泡内保持清晰层级对比。
  - **测试更新（[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)、[`AICompanionWalkthroughUITests.swift`](../../App/iOSUITests/AICompanionWalkthroughUITests.swift)）**：新增带透底背景的浅/深色气泡节奏快照（`ai-chat-bubble-style-{light,dark}`），并更新卡片点击用例避开悬浮上下文横幅直接点击可见番剧卡片行。
- 首次失败与迭代修复：① 首轮实看快照发现居中名字胶囊被 `.frame(maxWidth: 164)` 拉宽、左上角自定义双横线偏淡、空态头像重复与历史气泡间复制图标打断节奏，随即逐一精修；② 端到端 UI 回归捕获顶部 `safeAreaInset` 引发 `bottomDistance` 重复扣减 inset（已在底部时误显粉色回底钮）及首行卡片位于悬浮横幅后方，修复公式并同步更新用例；③ 按用户最新反馈恢复 `IOSAIGlassStage` 磨砂玻璃透底与液态玻璃富卡片，并将 AI 气泡与顶/底边缘羽化专项调和为霜白微透玻璃与纯通透渐进模糊。
- 验证：
  - iOS 模拟器（`scripts/ios-lane.sh --task IOS-AI-CHAT-STYLE-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests -only-testing:DokiiOSUITests/AICompanionWalkthroughUITests/testAICardNavigationReturnsToCompanionAndContextClearSticks`）：**6/6** 全绿（`runs/xctest-fbce7b7fb3c9.json`），实看浅/深色磨砂透底气泡节奏、GFM 表格、富卡片、空态、半屏上下文、双人茶话会、大字/减少透明度及卡片跳转返回终图（fixture 快照与模拟器交互实图）。
  - 收口门禁：`acceptance.py check IOS-AI-CHAT-STYLE-001`、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`local-cleanup.sh --check` 全绿。

## 2026-12-25 · AI-MARKDOWN-FORMAT-001 · 看板娘回复 Markdown 渲染升级与手机端排版治理

- 需求与背景：用户截图反馈看板娘分类盘点回复中 GFM 表格（`| 作品 | 类型标签 | 评分 |` 与 `|---|---|---|`）原样裸露、在 iPhone 窄屏折行后杂乱难读。排查发现原 `IOSAIChatView` 内嵌 `AIMarkdownBodyView` 缺失表格、四级标题、分隔线、嵌套列表与合并引用支持，系统 `AttributedString(markdown:)` 在中文标点紧贴 `**加粗**` 时易漏解析，播放器陪看抽屉仅渲染纯文本，且 System Prompt 未约束手机竖屏避免宽列表格。
- 核心改动：
  - **纯 Swift 6 解析器（[`AIMarkdownParser.swift`](../../Packages/DokiAI/Sources/DokiAI/AIMarkdownParser.swift)）**：新增块级与行内解析 AST（`AIMarkdownBlock` / `AIMarkdownTableData` / `AIMarkdownInlineSpan`），完整支持 GFM 管道表格（含对齐、`\|` 转义、`<br>` 单元格换行、流式半截分隔行防闪烁与紧凑/数字列检测）、H1–H6 标题、水平分隔线、嵌套/有序/任务列表、连续多行合并引用与围栏代码块；自研中文标点安全行内解析（正确处理 `**《作品》**`/`**（主力）**` 并保护 `snake_case`、`3 * 4` 与单 `~` 副标题）。
  - **System Prompt 移动端排版引导（[`AIToolAndPersonaModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIToolAndPersonaModels.swift)）**：第 7 条补充手机竖屏排版纪律，引导多作品分类盘点优先采用「分类小标题 + 简洁项目列表」，尽量避免多列宽文本表格。
  - **共享 iOS 渲染组件（[`IOSAIMarkdownView.swift`](../../App/iOS/Screens/IOSAIMarkdownView.swift)）**：从 [`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift) 抽离并重写，提供 `.editorial`（全屏/半屏聊天）与 `.compact`（[`IOSPlayerAICompanionDrawer.swift`](../../App/iOS/Player/IOSPlayerAICompanionDrawer.swift) 暗色陪看抽屉）两档字号与配色；霜面玻璃表格按容器宽度显式计算列宽（窄表铺满卡片、3 列移动表智能收束免裁切、4+ 列宽表横滑、紧凑数字列右对齐等宽），代码块新增语言栏与一键复制按钮。
- 首次失败与修复：首次导出模拟器快照实看发现 SwiftUI `Grid` 在水平 `ScrollView` 中出现多行文本纵向重叠且窄表表头仅铺满半宽；随即改为基于 `onGeometryChange` 显式列宽的 `VStack`/`HStack` 表格排版并复跑快照，实看确认浅/深色表格、嵌套列表、分隔线、引用、行内代码与播放器抽屉表格/代码块均清晰对齐无重叠。
- 验证：
  - 主机单测（`acceptance.py test AI-MARKDOWN-FORMAT-001 --host`）：`DokiAI` **33/33**（`runs/host-1ca97a53a356.json`）、`DokiAppCore` **264/264**（`runs/host-db81dd514e69.json`）。
  - iOS 模拟器（`scripts/ios-lane.sh --task AI-MARKDOWN-FORMAT-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：**5/5**（`runs/xctest-a4a775dbb324.json`），实看 `ai-markdown-table-{light,dark}.png`、`ai-player-drawer-markdown-dark.png`、`ai-chat-conversation-{light,dark}.png` 与 `ai-chat-glass-reduce-transparency-light.png`（fixture 快照）。
  - macOS 增量编译（`scripts/mac-lane.sh build-app`）：通过。
  - 收口检查：`acceptance.py check`、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`local-cleanup.sh --check` 全绿。

## 2026-12-25 · AI-AGENT-AUDIT-FIX-001 · 看板娘 Agent 全栈 21 项审计缺陷一次性修复

- 需求与背景：对看板娘 Agent 全栈 4 个层级（`DokiAI` 协议与服务、`AICompanionModel` 与 `DokiUserDB`、`AICompanionTools` 工具与剧透/隐私、以及 iOS/共享 UI 与播放器陪看）进行逐行审计，核实出 21 项 P0/P1/P2 逻辑缺陷与 Bug，经用户确认后一次性全部修复并运行全套真实数据与三端回归测试。
- 核心改动：
  - **协议与安全层（`Packages/DokiAI`）**：`AIToolCallAccumulator` 追踪 `completedResponseItemIDs` 根治 OpenAI Responses API `function_call` 双发（HTTP 400 + 工具双执行）、修复 OpenAI 流式工具名拼接吞末片（如 `search_anime_entities` 末尾 `"s"`）并按 block index 累积 Anthropic `signature_delta`；`AIMessageModels` 排除 OpenAI 非思考模型（`gpt-4o`/`gpt-4.1`/`gpt-3.5`/`gpt-6.1-terra`）与 Gemini 旧模型（`1.5-*`/`2.0-flash`/`flash-8b`），`AIProviderClient` 移去 Anthropic 无签名 `thinking` 续轮块、兼容 HTTP 200 JSON 错误体/Ollama 字符串错误/Gemini 数组错误体、全协议支持多图 OCR/标题兜底、补齐 API Key 脱敏、剥离 Gemini `:streamGenerateContent` 路径并暴露 `isValidBaseURL`；`AIHTTPTransport` 增加 3 跳重定向守卫（禁明文降级、禁公网转内网 SSRF、跨源剥敏感头并拒跨源 POST 重放）且 `deinit` 仅释放自有 `URLSession`；`AISourceDiscoveryService` 保留 BT/RSS 负分惩罚、修复 `"bt"` 误罚 `subtitles`、补全 IPv6 内嵌 IPv4/NAT64/6to4/`fec0::/10` SSRF 防护、新增通用引用 URL 提取器并透传 `AIError.cancelled`；`AITranslationService` 对 ID 失配分片显式报错并支持多代码块围栏解析；`AIToolAndPersonaModels` 拦截 `allowProgressContext == false` 下的 `spoilerHints`、对齐 `promptSummary` `furthestValue` 与校验导入角色卡 `avatarURL`/空名；`AISSEParser` 修复首块 `<3` 字节 BOM 状态机；`.appleFoundation` 修正 `supportsToolCalling: false`。
  - **状态机与持久化（`AICompanionModel.swift` / `DokiUserDB.swift`）**：并行工具改结构化 `withTaskGroup` 并透传 `scope`（杜绝取消不传递与切号后 `save_user_memory` 写串账号）；修复茶话会搭档请求排除刚完成主回复并拦截空白搭档气泡；`buildWorkingMessages` 裁剪后推进至 `.user` 开头（防 Anthropic/Gemini 400）并杜绝 3+ 连续助手气泡叠套 `【A】【A】`；>200 KB 会话异步解码未完即发送/重试时同步水合；`defaultSpoilerShieldLevel` 实时同步未自定义内置看板娘；`retryLastMessage` 先检 `isActiveProviderReady` 再删尾消息；`selectPersona` 清茶话会自配对；`updateActiveProfile`/`saveAPIKey`/`clearAPIKey` 递增测连与模型拉取 generation；`leavePlayerConversation` 降级全部同番 `.player` 映射并支持传入 `fallbackContext` 保元数据；`addOrUpdateMemory` 按 ID 优先解析并去重；`prepareWatchAlongCues` `defer` 补 generation 守卫；`DokiUserDB` 拆分 WAL pragma 与建表校验，删会话/清空 AI 数据事务校验返回码并失败 `ROLLBACK`。
  - **工具与剧透/隐私层（`AICompanionTools.swift`）**：5 大目标番剧工具严格按 `subject_id -> query -> activePageContext`（含 `.player`）解析，消除在 A 番页查 B 番错返 A 番；`get_subject_detail` 改用 `mergeCatalog` 防覆写追番状态与 TMDB 封面，按剧透盾红线遮蔽未看集简介/标题并为观众短评附带防剧透提示；`spoilerHints(for:allowLibrary:)` 与 `get_broadcast_schedule` 严格受 `allowLibrary` 门控、统一本地时区并接入 `calendarAiringDisplay`；`get_character_or_person` 缺 `is_character` 返回明确歧义提示且 `is_character: false` 仅查非角色实体并补 `actors` 兜底；`browse_anime_catalog` 保留 `min_rating` 并在排除已看后翻页/仅放宽票数；统一跨工具卡片 ID 格式修复多轮去重；`get_series_roadmap` 反转反向关联标签并修正本地已看未入库状态；`get_cast_overlap` 改用 `encodeJSON` 防标题引号破坏 JSON；`get_taste_recommendations` 允许显式 `mood` 覆盖历史雷区；`verify_source_subscription_urls` 脱敏被拒 URL 并对齐 8 条上限；`enrichSubjectsWithRatings` 按 6 并发分批并优先高相关/新作；`aiEpisodeProgress` 未拉单集状态时回退 `accountCollectionEpStatus` 且第 0 集不抬高红线至第 1 集；`applySourceDoctorKeyword` 先水合未入内存番剧。
  - **iOS / 共享 UI 与播放器陪看**：`IOSRootView` 为全屏聊天、半屏 Sheet 与设置页各自注入正确的 `dokiOpenAIContext`；`IOSAIChatView` 单次消费 `initialPageContext` 防复活、按 `lastScrolledConversationID` 复位滚底状态、悬浮回底钮在顶部静止可见并取消订阅预览延迟任务；`IOSAIPersonaSheet` 改词重搜清空旧结果并单任务防抖、退出取消契约任务、清理临时导出文件；`IOSAIRichCards` 长按菜单按 `isFollowed` 判定勾选；`IOSAITranslationComponents` 与 `IOSSubjectDetailView` 全链路统一 TMDB 融合分集文案、失败分片可重试、内容摘要驱动自动翻译并补全集弹窗错误重试条；`IOSPlayerScreen` / `IOSPlayerAICompanionDrawer` 提升陪看会话生命周期消除旋转降级、关播放器停流清任务、切集清暂存帧、遮挡时暂停微吐槽消费、按需闭包读取 `clock.currentTime` 消除 4Hz 全树重绘，并补抽屉滚底/回底钮/紧凑富卡片/失败重试与诚实占位文案；`SharedAIMemoriesManagerView` 为 `HStack` 按钮补 `.buttonStyle(.borderless)` 修复点「取消编辑」误保存。
- 验证：
  - 主机全量（`acceptance.py test AI-AGENT-AUDIT-FIX-001 --host`）：`DokiAI` **31/31**（`runs/host-7b4d7edcbf0d.json`）、`DokiAppCore` **264/264**（`runs/host-88b18c65c6e5.json`）、`DokiCore` **556/556**（`runs/host-027e75f5194e.json`）、`DokiPlayback` **59/59**（`runs/host-56aea2b1f00e.json`）、`DokiUI` **8/8**（`runs/host-c542b763fb4d.json`），合计 **918/918** 全绿。
  - 真实数据实网 Agent 评估（`DOKI_LIVE_AGENT_TEST=1 swift test --package-path Packages/DokiAppCore --filter liveAgentRealQuestionsEvaluation`）：真实 DeepSeek (`deepseek-flash` + 思考模式) + 真实 Bangumi API + DeepSeek Search API **6/6** 全绿（含实时 bgmlist 放送时段输出）。
  - iOS 模拟器（`scripts/ios-lane.sh --task AI-AGENT-AUDIT-FIX-001 verify`）：`DokiiOSTests/AICompanionIOSTests` **4/4** + `DokiiOSUITests/AICompanionWalkthroughUITests` **4/4**（含真实联网深色态、浅色端到端、卡片导航返回与播放器陪看走查，`runs/xctest-8ecd9a8c3ce6.json`），实看 10 张终图与播放器陪看录屏。
  - macOS 回归（`scripts/mac-lane.sh --task AI-AGENT-AUDIT-FIX-001 verify`）：`DokiMacTests/BrowseModelTests` **13/13** 全绿（`runs/xctest-53c661a88211.json`）。
  - 收口门禁：`acceptance.py check`、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`local-cleanup.sh --check` 全绿。

## 2026-12-25 · AI-CHAT-NAV-STREAM-CARD-FIX-001 · iOS 看板娘独立导航栈、流式抗抽搐与卡片延迟呈现

- 需求与背景：用户反馈 iOS AI 聊天页存在三项体验缺陷：① 点番剧卡片进详情后按返回键会先闪现其他页面再回聊天页；② 流式输出期间上下滑动画面剧烈抽搐；③ 工具返回的番剧卡片/内容列表出现得比正文文字还快。
- 核心改动：
  - 独立导航栈（[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)）：为全屏聊天（`aiChatPath`）与半屏上下文 Sheet（`aiContextSheetPath`）各自配备原生 `NavigationStack`、`.iosBrowseDestinations(model: model)` 及独立 `dokiPushRoute` 环境注入，移除旧 `aiReturnAnchor` 隐藏聊天页借用 Tab 栈的绕路逻辑；新增轻量 `IOSAIClearNavigationBackground` 清空根导航容器不透明底色，在保留「玻璃浮岛」透底视觉的同时让卡片进详情与返回全程在聊天自身栈内原生 push/pop、零闪现底层 Tab；全屏聊天内或栈内详情起播不再强行关闭聊天栈。
  - 流式滚动抗抽搐（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSPlayerAICompanionDrawer.swift`](../../App/iOS/Player/IOSPlayerAICompanionDrawer.swift)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)）：引入 `.onScrollPhaseChange` + `isAutoFollowEnabled` 状态机，手指一上拉拖拽（`.interacting`）立即解除自动追底、`.interacting`/`.decelerating` 期间禁止程序化 `scrollTo`，仅在静止回底（`≤24pt`）、发新消息或点悬浮「回到底部」玻璃圆钮时恢复；`AICompanionModel` 流式文本/思考 delta 按 ~50ms 合批写入（首字立显、停止/切换/报错前同步 flush 零丢字），追底滚动按 90ms 节流且统一非冲突事务；消息列表改 `VStack` 并记录 `didInitialScrollToBottom` 防止从详情返回重置滚动位置；播放器陪看抽屉同步接入同套滚动保护。
  - 卡片呈现时序与工具状态（[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)）：补回并行工具执行前对 `activeToolStatus` 的 `friendlyToolStatus(for:)` 赋值；工具阶段仅更新 `toolStatusNotes`、不再提前将 `output.cards` 塞入 `richCards`，改为在正文流式完成（`.completed`）后一次性呈现；若用户中途停止且已有部分正文，或合成阶段异常但工具已产出有效卡片，仍保留已收集卡片并落库；UI 层同步加 `message.state != .streaming` 双重守卫。
- 验证：
  - 主机测试（`acceptance.py test --host`）：`DokiAI` **26/26**（`runs/host-a2752fc37a4d.json`）、`DokiAppCore` **261/261**（`runs/host-92fa28a3160e.json`，新增卡片延迟呈现/工具状态提示/50ms 合批不丢字及取消失败留卡单测）。
  - iOS 模拟器（`ios-lane.sh verify`）：`AICompanionIOSTests` **4/4**（含 `ai-chat-streaming-cards-deferred-light` 流式期零卡片快照，fixture）、`AICompanionWalkthroughUITests` **2/2**（`testAICardNavigationReturnsToCompanionAndContextClearSticks` fixture + `testRealUserWalkthroughDarkModeSurfaces` 真实联网深色态），并对返回动画录制 32s 视频按 10fps 逐帧实看确认零底层页面闪现且滚动位置保持。
  - macOS 回归（`mac-lane.sh verify`）：`DokiMacTests/BrowseModelTests` **13/13** 全绿。
  - `acceptance.py check`、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`local-cleanup.sh --check` 全绿。

## ## 2026-12-25 · AI-COMPANION-NAV-LOGIC-FIX-001 · iOS 看板娘返回恢复、导航统一与上下文/卡片/工具逻辑修复

- 需求与背景：用户反馈 iOS 从看板娘卡片进入番剧详情后返回落到首页根页而不是原看板娘，并指出上下文横幅、清除/新建对话、相关番剧卡片、播放语义、AI 工具过滤与剧透红线多处不符逻辑。
- 核心改动：
  - iOS 导航（[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSPlaybackHistoryList.swift`](../../App/iOS/Screens/IOSPlaybackHistoryList.swift)、[`IOSSubjectDetailView.swift`](../../App/iOS/Screens/IOSSubjectDetailView.swift)、[`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)）：`AIReturnAnchor` 记录启动页面 Tab/path/浮层形态，全屏聊天挂起保留状态、返回锚点 path 自动恢复；新增 `dokiPushRoute` 环境注入统一历史详情/设置表单/详情内续篇与系列 push；`openSubjectFromAnyTab` 在当前 Tab 栈追加不切 Tab；详情页离线 ID 先补拉元数据；设置类路由直达 Settings sheet；卡片按 `section`/`groupLabel` 独立分组、始终显示 chevron，播放键按 `subjectWatchAction` 禁用/重看并统一 `playSubjectFromAI` 语义。
  - DokiAI（[`AIToolAndPersonaModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIToolAndPersonaModels.swift)）：`AIPageContext.subject` 增加 `isFilm`/`furthestEpisode`/`watchedEpisodeCount`（默认参数兼容旧构造）；横幅改为「对话关联《…》」；`badgeTitle/badgeSubtitle/quickPrompts` 增加 `allowingProgress` 并隐藏全部进度信息；`AISpoilerProgressHint` 区分最高已看集与已看集数；`AISubjectCardData` 增加 `section`/`groupLabel`；系统提示词要求系列观看顺序用 `get_series_roadmap`。
  - DokiAppCore（[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AICompanionTools.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionTools.swift)、[`AppModelUpgrades.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelUpgrades.swift)）：新增 `clearPageContext()`，`createNewConversation(nil)` 清理旧会话映射；各工具卡片标注来源分组与查询条件；`hide_watched`/`exclude_watched`/口味推荐严格排除已看（空结果给提示）；`aiEpisodeProgress` 拆分已看集数与最高已看集并接入 `spoilerHints`/`get_subject_detail`；`playSubjectFromAI` 复用 `subjectWatchAction`。
- 验证：`DokiAI` **26/26**、`DokiAppCore` **259/259**、`DokiMacTests/BrowseModelTests` **13/13**、iOS `AICompanionIOSTests` 4/4 + `AICompanionWalkthroughUITests` 4/4（首轮 `testRealUserEndToEndWalkthroughLight` 在 `ios-open-settings` 出现一次瞬时未命中，同代码复跑及全量套件通过）；`DOKI_LIVE_AGENT_TEST=1` 真实 DeepSeek + Bangumi/DeepSeek Search 6/6 端到端通过；实看 iPhone 17 模拟器截图 `screens/50-…53-ai-*.png`（fixture）；`acceptance.py check` → `verified`。

## 2026-12-24 · AI-COMPANION-BUGFIX-001 · 看板娘 28 项全栈缺陷彻底修复

- 协议层（`DokiAI`）：修复 OpenAI 兼容流式 tool_calls 缺失 index 丢参/重复字母函数名拼接（#9）、OpenRouter/硅基流动/Kimi/自定义网关回传 reasoning_content（#10）、Anthropic signature_delta / redacted_thinking 解析与续轮回传（#11）、Gemini 强制思考 Pro 不再发 thinkingBudget:0 且 /models 能力推断与安全拦截提示（#12）、智谱/豆包/通义非思考模型不再误塞 thinking 参数（#13）、Responses API 补 reasoning.summary / input_image detail:high / 关闭思考降 effort / output_item.done 与 incomplete（#14）、手动模型 ID 能力推断（纯文本 Ollama 不再虚报看图/思考）、/models 过滤非对话模型、通义保留原生联网、OpenRouter 连接测试走 /key 校验、自定义 baseURL 去除重复 /chat/completions 后缀（#15）；片源发现按查询分预算、扫描 rules/sources 子目录并拒绝 github.com/.../tree/...（#25）；URLSessionAIHTTPTransport deinit 释放会话；英文单词集名可翻译且分集简介不再硬截断 240 字（#27）。
- 共享状态机与工具层（`DokiAppCore`）：`AIPageContext` 与对话隔离、切会话/清空不串上下文、播放器专用会话与退出后降级保留番剧上下文（#1）；合并连续用户消息保留全部图片（#2）；`get_subject_detail` 角色扩展到 24 位（#3）；过渡废话只清除本轮短过渡、不抹前轮正文（#4）；空回复/纯思考触顶转 `.failed` 可重试（#5）；历史按 24k 字符预算裁剪 + 大历史后台解码（#6）；卡片保持工具顺序不再重排（#7）；单轮多工具并行执行（#8）；「前情回顾」独立 `displayContent` 气泡文案并过滤 OP/ED 等特别篇（#18）；内置看板娘剧透盾按角色自身设置生效（#19）；关闭观看进度权限后 `promptSummary` 剥离已看集数/播放时间/在追数（#20）；播放器副标题改为「严禁剧透第 N 集及之后内容」（#21）；非精选厂牌/人物作品按真实评分补全再排序（#22）；`get_series_roadmap` 扩到 24 部并带 Bangumi 关联类型标签（#23）；`draft_bangumi_review` 定位不到番剧返回错误不再生成死卡片（#24）；切账号停止生成按旧 scope 落库、空幽灵气泡不入库、已删角色回退内置看板娘（#26）；翻译 `AIError.cancelled` 不再误报锁死、清缓存释放 `activeTranslationKeys`（#27）；茶话会第二角色接收完整历史/卡片/截图与说话人标签、完成回调先校验 generation 再落库；陪看微吐槽读取角色说话风格/称呼、加切账号 generation 守卫、支持带备注 JSON 数组解析并修正秒数进度夹到 95% 的问题（#28）。
- iOS UI（`App/iOS`）：全屏聊天底部加入渐隐遮罩并修正 `onScrollGeometryChange` safeArea 公式（#16）；消息截图改用 `IOSPlayerAttachmentImageCache` 缓存、显示来源标注、支持点击看大图、输入栏新增相册选图入口（#17）；播放器抽屉接入专用会话与 `visibleText`；短评卡片空 `subjectID` 禁用按钮。
- 验证：`DokiAI` 24/24、`DokiAppCore` 255/255、`DokiiOSTests/AICompanionIOSTests` 4/4（含快照实看）；`acceptance.py test --host`、`check` 全绿。

## 2026-12-24 · AI-AGENT-INTELLIGENCE-001 · 看板娘 Agent 协议、上下文记忆与工具箱全面重构

- 需求与背景：用户反馈看板娘 Agent（尤其搭配 DeepSeek 时）容易答非所问、回复质量不理想。排查发现六大结构性缺陷：System Prompt 缺少实时日期/季度锚点、历史消息丢弃上轮 `richCards` 导致跨轮指代失忆、常规对话无通用联网搜索能力、DeepSeek 工具循环最终轮直接清空 `tools` 违背协议、多个核心工具缺失（无厂牌代表作/按标签年份片库筛选/通用联网，详情缺少演职员/分集/观众短评）、`get_taste_recommendations` 误用标题关键词搜索冒充口味推荐。
- 核心改动：
  - `Packages/DokiAI`（[`AIMessageModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIMessageModels.swift)、[`AIProviderClient.swift`](../../Packages/DokiAI/Sources/DokiAI/AIProviderClient.swift)、[`AISourceDiscoveryService.swift`](../../Packages/DokiAI/Sources/DokiAI/AISourceDiscoveryService.swift)、[`AIToolAndPersonaModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIToolAndPersonaModels.swift)）：
    - `AICompletionRequest` 新增 `toolChoice`（全 4 协议支持 `"none"`），`deepseek_web_search` 补齐 `name` 字段；新增 `AIWebSearchResult` 与通用 `runGeneralWebSearch`（优先 DeepSeek `/v1/tools/search` 干净检索，无 `json github` 后缀污染，兜底隔离原生联网及 Tavily/SearXNG）。
    - `AIPersona.buildSystemPrompt` 注入实时日期/星期/放送季度锚点，重写「意图优先 + 工具路由 + 自我纠错 + 能力边界」纪律，优化剧透盾对非红线作品的主动追问策略。
  - `Packages/DokiAppCore`（[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AICompanionTools.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionTools.swift)）：
    - `maxToolRounds` 升至 `6`；构造历史 `workingMessages` 时自动注入 `[已展示卡片: ...]` 结构化锚点彻底根治跨轮指代失忆；最终汇总轮保留 `tools` 并传 `toolChoice: "none"`；跨多轮清除工具前短过渡废话，并对最终卡片按回复相关性去噪排序。
    - 新增 `get_studio_works`（优先 `DiscoveryCuration.studio` + `discoverySearch` 按评分/热度/最新排序）、`browse_anime_catalog`（支持标签/年份/形式/最低分/全站热播榜与票数降级兜底）、`web_search`（通用实时联网检索）。
    - 重写 `get_taste_recommendations`（氛围词映射 Bangumi 规范标签 + 融合个人口味画像/推荐池 + `discoverySearch` 高分排序，告别假标题搜索）；增强 `get_subject_detail`（默认带主要角色声优与制作班底，按需拉取远端分集与 Bangumi 观众短评）、`get_character_or_person`（支持直接传 `name` 与按评分排序代表作）、`get_broadcast_schedule`（支持 `scope: "week"` 整周排期并按在追+评分排序卡片）、`get_user_library`（支持 `query` 过滤并附带个人打分与标签）。
  - **多轮识图与截屏溯源修复**（[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AIProviderClient.swift`](../../Packages/DokiAI/Sources/DokiAI/AIProviderClient.swift)、[`IOSPlayerFrameBridge.swift`](../../App/iOS/Player/IOSPlayerFrameBridge.swift)）：修复追问轮把上轮用户图片附件剥离为 `nil` 导致模型称“看不到图片”的缺陷（改为保留最近 6 条内最多 2 张用户图片，超出窗口保留 `[此前发送过画面截屏：caption]` 文本锚点）；自动把 `image.caption`（真实作品名/集号/时间点）注入 Vision 请求文本，将截屏精度升为 `detail: "high"`，并在 System Prompt 加入防人设串联的识图认人纪律。
- 验证结果：
  - `python3 scripts/acceptance.py test AI-AGENT-INTELLIGENCE-001 --host`：`DokiAI` **17/17**（`runs/host-9262dd8de5e9.json`）、`DokiAppCore` **250/250**（`runs/host-ff82ef8a4f5c.json`）。
  - 真实 DeepSeek (`deepseek-flash` + 思考模式) + 真实 Bangumi API 6 题端到端实测（`DOKI_LIVE_AGENT_TEST=1 swift test --package-path Packages/DokiAppCore --filter liveAgentRealQuestionsEvaluation`）：厂牌高分代表作、跨轮指代追问声优与口碑、2025+ 科幻/悬疑高分片库筛选、今日日期与周四放送表、下班治愈日常推荐、芙莉莲第二季联网定档情报 **6/6 全部精准命中**。
  - `check-docs.py` / `sync-opt-in-tests.py --check` / `git diff --check` 全绿。

## 2026-12-24 · IOS-AI-GREETING-VARIANTS-001 · 聊天空态问候语改为多条随机

- 需求与背景：用户截图要求把聊天空态固定文案「我是平沢唯，随时陪你聊番」改成多条、随机出现。
- 核心改动：
  - [`IOSAIComponents.swift`](../../App/iOS/Screens/IOSAIComponents.swift) 新增 `IOSAIEmptyGreetings`：内置看板娘 10 条、角色契约 10 条带 `{name}` 占位模板，`random(for:)` 按当前角色渲染。
  - [`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift) 空态标题改用 `IOSAIEmptyStateGreeting` 子视图：创建时随机选一条并由 `@State` 保持（普通重绘不闪动），角色 id 或名字变化时重新抽；从非空对话回到空态时重新创建再抽；加 `ios-ai-empty-greeting` 标识。
  - [`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift) 新增 `testEmptyStateGreetingsOfferMultipleRandomVariants`：核对两类模板各 ≥8 且无重复、角色模板均含 `{name}`、80 次抽样至少 4 种且角色名正确渲染、不残留占位符。
- 验证结果：
  - `scripts/ios-lane.sh --task IOS-AI-GREETING-VARIANTS-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`：**4/4**（`runs/xctest-7a0cc03a9d49.json`）；快照实看到随机文案「平沢唯已就位，想聊点什么？」。
  - `acceptance.py check` / `check-docs.py` / `sync-opt-in-tests.py --check` / `git diff --check` 全绿。

## 2026-12-24 · IOS-AI-AVATAR-NAME-001 · AI 伴侣改名「看板娘」、圆形头像与自定义头像上传

- 需求与背景：用户要求把 AI 伴侣头像从圆角方形改回圆形，并支持用户从相册上传自定义头像；同时把「AI 伴侣」这个名字换掉。新名定为「看板娘」（沿用界面里已有的「我的看板娘」「角色契约」用语），全仓用户可见文案统一替换；内部标识与代码类名不变。
- 核心改动：
  - `DokiAI`：`AIPersona` 新增 `customAvatarData: Data?`（可选，旧 JSON 缺字段仍可解码）；系统提示词改为「原生二次元看板娘」；[`AIMessageModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIMessageModels.swift) / [`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift) 等处「设置 → AI 伴侣」错误文案改「设置 → 看板娘」；`DokiAITests` 新增 custom avatar Codable 与旧 payload 兼容测试。
  - [`IOSAIComponents.swift`](../../App/iOS/Screens/IOSAIComponents.swift)：`IOSAIAvatar` 改为圆形（顶部对齐取景不裁脸），优先级 `customAvatarData` → `avatarURL` → 占位；聊天 / 角色契约 / 历史 / 编辑器头像统一走该组件；角色契约搜索结果的 `entityAvatar` 同步改圆。
  - [`IOSAIPersonaSheet.swift`](../../App/iOS/Screens/IOSAIPersonaSheet.swift)：`IOSAIPersonaEditorSheet` 顶部新增「头像」分区（圆形预览 + `PhotosPicker` 选择照片 + 有自定义头像时「恢复默认头像」）；`preparedAvatarData` 将图片居中裁成方形、降采样到 512px、合成浅色底后 JPEG 0.82 编码存入 draft，保存人设时持久化。
  - 改名：iOS 设置标题「AI 伴侣」→「看板娘」、设置总览行「AI 伴侣」→「看板娘」、Discover/我的页无障碍标签、详情/放送/厂牌「问 AI 伴侣」→「问看板娘」、玩家抽屉提示、聊天空态标题「连接你的 AI 伴侣」→「连接你的看板娘」；UI 走查测试同步。
- 验证结果：
  - `python3 scripts/acceptance.py test IOS-AI-AVATAR-NAME-001 --host`：DokiAI **16/16**、DokiAppCore **248/248** 通过。
  - `scripts/ios-lane.sh --task IOS-AI-AVATAR-NAME-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests -only-testing:DokiiOSUITests/AICompanionWalkthroughUITests`：**6/6**（`runs/xctest-732d60110f10.json`）；新增 `ai-chat-custom-avatar-light` 快照验证自定义头像圆形裁切，实机走查「新建角色」编辑器可见「头像」分区。
  - `scripts/mac-lane.sh --task IOS-AI-AVATAR-NAME-001 verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`：**13/13**（`runs/xctest-28f06542b209.json`）。
  - `acceptance.py check` / `check-docs.py` / `sync-opt-in-tests.py --check` / `git diff --check` 全绿。

## 2026-12-24 · IOS-AI-SETTINGS-TIDY-001 · iOS AI 伴侣设置页排版整理

- 需求与背景：用户反馈 AI 伴侣设置页区块过多、长段脚注与默认 Form 白卡杂乱。将 iOS 侧（设置内 AI 伴侣入口、聊天内「模型与 API 设置…」）重组为 8 个清晰分区并改用玻璃 chrome；macOS 保持原生 Form 不变。
- 核心改动（[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)）：
  - 分区重排：模型（模型供应商 + 当前模型 + 刷新模型列表 + 深度思考/思考强度）；API 密钥与连接；联网寻源；隐私与剧透；陪看与记忆；资料翻译；自定义接口与模型（折叠）；数据与重置（移除主/Tavily API Key、清空对话与译文缓存集中于此）。供应商说明与能力胶囊从卡片移入「模型」脚注，模型发现错误也移脚注。
  - 文案精简：`默认开启思考模式` → `深度思考`、`刷新官方模型列表` → `刷新模型列表`、`截帧识屏前先预览确认` → `截帧前先确认`、`启用模型原生联网寻源` → `模型原生联网寻源`、`资料缺失中文时自动翻译` → `自动翻译日文资料` 等；缩短各分区脚注；连接/密钥反馈移入脚注。
  - iOS 新 chrome：`AISettingsPageChrome`（`scrollContentBackground(.hidden)` + `IOSAIGlassStage` + 隐藏导航栏背景）+ `AISettingsRowCard`（每行 `iOSAICardTone.row` 霜面底色，保留原生 Form 分组圆角、分隔线与控件）；`IOSAIChatView` 的 inline settings sheet 加 `.presentationBackground(.clear)` 让聊天透出；`SharedAIMemoriesManagerView` 同步玻璃 chrome 与霜面行。
  - 所有改动以 `#if os(iOS)` 包裹，macOS 的 modifier 为 no-op；既有 `settings-ai-root` / `ai-*` accessibility identifiers 全部保留。
- 验证结果：
  - `scripts/ios-lane.sh --task IOS-AI-SETTINGS-TIDY-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`：**3/3**（`runs/xctest-686a0e4da66f.json`）。
  - `... -only-testing:DokiiOSUITests/AICompanionWalkthroughUITests`：**3/3**（`runs/xctest-1af1434174df.json`）；模拟器浅/深色走查实看设置页 top/mid/bottom 与记忆管理页截图。
  - `scripts/mac-lane.sh build-app`：**BUILD SUCCEEDED**（共享文件 macOS 编译通过）。
  - `acceptance.py check` / `check-docs.py` / `sync-opt-in-tests.py --check` / `git diff --check` 全绿。

## 2026-12-24 · IOS-AI-MENU-TIDY-001 · iOS AI 聊天顶栏菜单文字排版整理

- 需求与背景：用户截图聊天顶栏菜单（看板娘 / 创意看番玩法 / 切换模型）条目有的带图标有的不带导致文字左缘错位，条目冗长（电子榨菜私人片单、模糊记忆寻番侦探、思考模式：已开启、切换模型 · DeepSeek），菜单需要滚动且观感不整洁。
- 核心改动（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift) 的 `headerPersonaAndModelMenu`）：
  - 所有条目统一 `Label` 图标列：看板娘选中 `checkmark`、未选 `person.crop.circle`；模型选中 `checkmark`、未选 `cpu`；子菜单标题「双人茶话会」加 `person.2` 图标，消除文字左缘错位。
  - 文案与分组精简：双角色茶话会 → 双人茶话会（子项：单人对话 / 伙伴名）；五个创意玩法（今日追更早报 / 月度宅力报告 / 电子榨菜片单 / 片荒猜番 / 记忆寻番）收进「创意玩法」子菜单；模型 section 改「模型 · DeepSeek」，条目去掉重复 provider 前缀（Flash (V4.1) / V4 Pro）；「深度思考 · 开/关」并入模型 section，去掉独立「推理模式」section；设置保持「模型与 API 设置…」。
  - 回调、disabled 态与 `ios-ai-model-menu` accessibility id 不变。
- 验证结果：
  - `scripts/ios-lane.sh --task IOS-AI-MENU-TIDY-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests -only-testing:DokiiOSUITests/AICompanionWalkthroughUITests`：**6/6**（`runs/xctest-43fe9e1920e0.json`）。
  - 实机走查截图 `walkthrough-screens/16-ai-chat-header-menu.png` 实看：菜单明显更短、无需滚动，图标与文字左缘对齐，模型名单行。
  - `acceptance.py check` / `check-docs.py` / `sync-opt-in-tests.py --check` / `git diff --check` 全绿。

## 2026-12-24 · IOS-AI-PERSONA-GLASS-001 · iOS AI 伴侣「角色契约」sheet 玻璃化改造

- 需求与背景：用户截图角色契约页仍为系统导航栏 + `.searchable` + insetGrouped 白卡；平沢唯等角色头像为居中裁切圆形只露出躯干，副标题单行截断，与聊天/历史页风格割裂。
- 核心改动：
  - [`IOSAIPersonaSheet.swift`](../../App/iOS/Screens/IOSAIPersonaSheet.swift) 去掉 `NavigationStack`，改用 `IOSAIGlassStage` 透明 sheet：自定义大标题头（角色契约 + 副标题 + 玻璃关闭/新增菜单按钮）、玻璃圆角搜索框（保留 320ms 防抖 `.task(id:)`、回车搜索与清除按钮）、Section 标题/说明统一排版。
  - 角色行：`IOSAIAvatar` 48pt 圆角方形顶部对齐（不再裁脸）、两行副标题（作品/CV/剧透盾）、当前看板娘浅主题色底与粉勾、默认标记文字化、44pt 微调按钮；保留切换、编辑、新建、导入、左滑删除（非内置）与原生自适应行高。
  - 搜索结果行：48pt 圆角顶部对齐角色头像 + 两行名称/副标题 + 契约/切换胶囊；加载/空/失败态统一霜面状态行；提示卡改双行图标 + 文案。
  - [`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift) 中 `showPersonaSheet` 加 `.presentationBackground(.clear)`；[`IOSAIComponents.swift`](../../App/iOS/Screens/IOSAIComponents.swift) 抽出 `IOSAICardTone.row(...)` 共享历史与角色两页的霜面行底色；角色契约根视图用 `.accessibilityElement(children: .contain)` 保持子控件 identifier 独立（`ios-ai-persona-sheet` / close / add-menu 不变）。
- 验证结果：
  - `scripts/ios-lane.sh --task IOS-AI-PERSONA-GLASS-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`：**3/3**（`runs/xctest-7571972e4527.json`）。
  - `scripts/ios-lane.sh --task IOS-AI-PERSONA-GLASS-001 verify --skip-opt-in -- -only-testing:DokiiOSUITests/AICompanionWalkthroughUITests`：**3/3**（`runs/xctest-591a52953322.json`）；模拟器浅/深色走查角色契约 sheet、新增菜单、编辑器打开/取消与关闭全部通过。
  - `acceptance.py check` / `check-docs.py` / `sync-opt-in-tests.py --check` / `git diff --check` 全绿；快照实看浅/深色 `ai-persona-sheet-*`。

## 2026-12-24 · IOS-AI-HISTORY-POLISH-001 · iOS AI 伴侣「历史对话」sheet 玻璃化排版精修

- 需求与背景：用户截图显示历史对话仍为系统 `.insetGrouped` 白卡列表，单行标题过度截断，与聊天页玻璃风格割裂。
- 核心改动（[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)）：
  - `IOSAIConversationsSheet` 去掉 `NavigationStack` / `navigationTitle`，改为 `IOSAIGlassStage` 透明 sheet（调用侧 `.presentationBackground(.clear)`）：自定义大标题头（「历史对话」+ 计数副标题 + 关闭/新建玻璃圆钮）。
  - 列表沿用原生 `List(.insetGrouped)` 保留左滑删除与自适应高度：行首 36pt 角色头像（`IOSAIAvatar`，无解析角色时回落圆角气泡图标）、标题最多两行、相对时间一行、当前对话浅主题色圆角高亮 + 勾选；卡片底改半透明霜面（减少透明度回退不透明 `IOSPalette.surface`），不再用撑满 sheet 的大玻璃面板；空态改粉晶气泡图标 + 文案；底部加「左滑可删除对话」提示。
  - [`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift) 新增 4 张历史 sheet 快照（浅/深色含角色头像、accessibility 大字号、空态）。
- 验证结果：
  - `scripts/ios-lane.sh --task IOS-AI-HISTORY-POLISH-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`：**3/3**（`runs/xctest-dd14436ffba1.json`）。
  - `scripts/ios-lane.sh --task IOS-AI-HISTORY-POLISH-001 verify --skip-opt-in -- -only-testing:DokiiOSUITests/AICompanionWalkthroughUITests`：**3/3**（`runs/xctest-4559598273ec.json`）；实机浅/深色走查 sheet 透底与空态终图实看。
  - `acceptance.py check` / `check-docs.py` / `sync-opt-in-tests.py --check` / `git diff --check` 全绿。

## 2026-12-24 · IOS-AI-CHAT-GLASS-001 · iOS AI 伴侣聊天页「玻璃浮岛」视觉重设计

- 需求与背景：用户反馈 iOS AI 聊天页纯白无层次、顶栏/消息/角色头像被居中圆形裁切、横向富卡片第二张被切半且卡内双胶囊按钮廉价、整体布局噪声大。确定方案：聊天改为透出当前页面的玻璃浮层，一屏只一层全屏材质 + 一张分组玻璃面板；头像改圆角方形顶部对齐；富卡片改单一面板纵向可长高行；正文不玻璃化。
- 核心改动：
  - 新增 `App/iOS/Screens/IOSAIComponents.swift`：`IOSAIGlassStage`（环境色垫底 + `.thinMaterial` 全屏采样当前页 + 轻对比度罩，减少透明度/纯黑回退不透明）、`IOSAIAvatar`（30/28/84pt 圆角方形、`imageAlignment: .top` 防头像裁切）、`IOSAIPanel` / `IOSAIPanelHeader` / `IOSAIPanelDivider` 统一 iOS 26 Liquid Glass 面板规则。
  - [`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)：移除 NavigationStack 原生 toolbar 与不透明底；自定义玻璃顶栏（历史 / 32pt 头像 + 角色 + 模型身份块 / 新建 + 关闭）；上下文横幅改玻璃；空态 96pt 头像 + 单一快捷提问面板；消息行去掉重复模型名、思考/工具状态去胶囊改素文字、复制/重生成收敛 44pt 图标按钮、用户气泡改主题色染色薄玻璃；输入栏改两行式玻璃浮岛（思考标签 + 模型名 + 发送/停止），移除不透明渐变底。
  - [`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)：删除固定宽横滑 rail，按类型成组为单一全宽玻璃面板（相关番剧 / 动画厂牌 / 角色与影人）；行可随动态字体长高，番剧行 52×76 海报 + 评分/年份/话数一行 + 单一玻璃圆形播放键，详情/想看等收进整行长按菜单与详情页；角色/影人图改 54×72 顶部对齐圆角图；片源候选/片源医生/路线图/声优羁绊/短评草稿/宅力报告统一面板语法，去掉嵌套框、小药丸与多余主题色，每面板最多一个主题色主按钮。
  - [`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)：全屏 AI 聊天由 `.fullScreenCover` 改为根 `ZStack` 最上层浮层（底层 TabView 继续渲染供材质采样；`.accessibilityElement(children: .contain)` + `.isModal` 隔离读屏，子控件保持自己的 accessibilityIdentifier），关闭后经 `onChange` 复用原 `handleModalSheetDismissed` 状态机；半屏速问 `.presentationBackground(.clear)` + `.presentationBackgroundInteraction(.enabled(upThrough: .large))`，sheet 也透出放送/详情页。
  - [`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)：新增 4 张玻璃重设计快照（彩色假想背景浅/深色、减少透明度、大号动态字体），既有 25 张快照全部重拍；`xcodegen generate` 同步新文件。
- 验证结果：
  - `scripts/ios-lane.sh --task IOS-AI-CHAT-GLASS-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests -only-testing:DokiiOSUITests/AICompanionWalkthroughUITests`：**6/6 全绿**（`runs/xctest-acca9df4693c.json`；3 单元 + 3 实机交互 walkthrough，含半屏速问、展开全屏、历史/角色菜单、键盘输入）。
  - 真实模拟器（iPhone 17，iOS 27.3）浅/深色 `--demo-open-ai-chat --demo-ai-sample-messages` 实看全屏浮层采样 Discover 首页、真实角色头像顶部对齐不再裁脸；walkthrough 截图实看放送/详情页半屏速问与空态终图；快照实看彩色背景浅/深色、减少透明度与 accessibility 大字号。
  - `DokiAI` / `DokiAppCore` 逻辑与接口未改。

## 2026-12-24 · AI-PET-REMOVE-001 · 按用户决定彻底移除屏幕小人（桌宠）功能

- 需求与背景：用户决定不再保留软件内屏幕小人/桌宠功能，要求全仓彻底清理，同时完整保留 AI 伴侣其余全部能力（多厂商对话、角色契约与茶话会、联网寻源与片源医生、资料日语翻译与缓存、播放器截帧识屏与陪看抽屉、羁绊记忆与创意玩法）。
- 核心改动：
  - 删除 `App/iOS/Pet/` 全部 5 个文件（`IOSPetImportEngine.swift`、`IOSPetManagerView.swift`、`IOSPetOverlayLayer.swift`、`IOSPetRenderers.swift`、`IOSPetZipExtractor.swift`）、`Packages/DokiAI/Sources/DokiAI/AIPetModels.swift`、`scripts/embed-personal-pets.py` 及 `.local/personal-pets/`。
  - 清理 [`project.yml`](../../project.yml)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift) 与 4 份测试文件内全部桌宠状态、入口与用例，重新生成 `Doki.xcodeproj`。
- 验证结果：全仓代码/脚本 `git grep` 确认零桌宠残留；`DokiAI` **15/15**、`DokiAppCore` **248/248**、iOS `AICompanionIOSTests` + `AICompanionWalkthroughUITests`、macOS `BrowseModelTests` **13/13** 及 `acceptance.py check` / `check-docs.py` / `sync-opt-in-tests.py --check` / `git diff --check` / `local-cleanup.sh --check` 全绿。

## 2026-12-24 · AI-COMPANION-QA-001 · AI 伴侣 6 阶段全量代码审计与 40+ 项真实 Bug 集中修复

- 需求与背景：用户要求先对 AI 伴侣全部功能做一次完整自测与排雷修复。通过四路对抗式源码审计与针对性回归用例编写，定位并修复覆盖协议层、持久化层、iOS 界面层、播放器陪看层与屏幕小人层的 40+ 项真实缺陷。
- 核心修复：
  1. **`DokiAI` 协议、安全与解析（[`AIProviderClient.swift`](../../Packages/DokiAI/Sources/DokiAI/AIProviderClient.swift)、[`AIMessageModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIMessageModels.swift)、[`AIProviderCatalog.swift`](../../Packages/DokiAI/Sources/DokiAI/AIProviderCatalog.swift)、[`AISSEParser.swift`](../../Packages/DokiAI/Sources/DokiAI/AISSEParser.swift)、[`AISourceDiscoveryService.swift`](../../Packages/DokiAI/Sources/DokiAI/AISourceDiscoveryService.swift)、[`AITranslationService.swift`](../../Packages/DokiAI/Sources/DokiAI/AITranslationService.swift)、`AIPetModels.swift` [已移除]）**：
     - DeepSeek 思考模式多轮工具调用回传 `reasoning_content` 消除 HTTP 400；Anthropic 与 Gemini 并行工具结果合并为单条 `user` 消息并补齐 Gemini `thoughtSignature` 与 `"args": null` 防 ObjC 崩溃；全协议支持纯文本模型离线 OCR 兜底及按厂商关闭思考。
     - SSE 解析器剥离 UTF-8 BOM、支持独立 `\r`、收到 `[DONE]`/`message_stop`/`response.completed` 即刻退出防长连接挂死 60s、识别 HTTP 200 流内报错、修复无 `index` 与重复 `function.name` 拼接损坏。
     - 加固 `AISourceURLSanitizer` SSRF 拦截（`inet_aton`/`inet_pton` 覆盖八进制/十六进制/整数 IPv4、IPv4-mapped IPv6、`fe80::`/`fc00::`、末尾点与 `*.localhost`）、先安全校验再做 GitHub raw 归一化并保留非 ASCII 编码、剥离中文标点、禁止 `customOpenAI` 对公网走明文 HTTP；修复自定义模型 ID 能力被硬置 `false` 的死代码。
     - `AITranslationLanguageDetector` 排除中文中点 `・`（`U+30FB`）误判日语；批量分集 JSON 解析剥离代码围栏、容错数字 ID 与旁白括号并支持分块回调；桌宠分类器改词元匹配防文件夹名误污染并过滤 `._*`；Live2D 清单支持 BOM/`./`/`../`/反斜杠且严防路径穿越。
  2. **`DokiCore` / `DokiAppCore` 状态机、SQLite 与工具（[`DokiUserDB.swift`](../../Packages/DokiCore/Sources/DokiCore/DokiUserDB.swift)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AICompanionTools.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionTools.swift)、[`AppModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift)、[`AccountModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AccountModel.swift)）**：
     - `DokiUserDB` 新增 `deleteAIMessage`、`rowid` 次排序防乱序及同步 `clearAllAITranslations` 消除清空译文缓存异步写读竞态；`translationCache` 标为 `@ObservationIgnored` 根除 `View.body` 状态变更警告。
     - `retryLastMessage()` 同步清理 SQLite 孤儿消息与茶话会全部尾随气泡；茶话会第二角色失败/取消只落到自身气泡不再污染已完成的主回复；多轮历史自动剔除失败残片、合并同角色并仅在当前轮附带 Base64 截图；账号切换实时通知 AI 刷新并清理茶话会/上下文；切厂商取消在途拉模型/测连防串写；片源医生校对 `sourceAuditKey` 防读错番剧，补齐隐私开关拦截与 `playSubjectFromAI` 异步补加载分集。
  3. **iOS 界面、播放器陪看与屏幕小人（[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)、[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)、[`IOSAIPersonaSheet.swift`](../../App/iOS/Screens/IOSAIPersonaSheet.swift)、[`IOSAITranslationComponents.swift`](../../App/iOS/Screens/IOSAITranslationComponents.swift)、[`IOSSubjectDetailView.swift`](../../App/iOS/Screens/IOSSubjectDetailView.swift)、[`IOSStudioProfileView.swift`](../../App/iOS/Screens/IOSStudioProfileView.swift)、[`IOSDiscoveryDestinations.swift`](../../App/iOS/Screens/IOSDiscoveryDestinations.swift)、[`IOSBroadcastView.swift`](../../App/iOS/Screens/IOSBroadcastView.swift)、[`IOSPlayerFrameBridge.swift`](../../App/iOS/Player/IOSPlayerFrameBridge.swift)、[`IOSPlayerAICompanionDrawer.swift`](../../App/iOS/Player/IOSPlayerAICompanionDrawer.swift)、[`IOSPlayerScreen.swift`](../../App/iOS/Player/IOSPlayerScreen.swift)、`IOSPetZipExtractor.swift` / `IOSPetImportEngine.swift` / `IOSPetRenderers.swift` / `IOSPetOverlayLayer.swift` [已移除]）**：
     - `IOSRootView` 改 `PendingRootModal` 状态机根治聊天跳设置/半屏扩全屏的 UIKit 弹窗死锁与播放永久卡死；修复 Subject 卡片追番态死代码、聊天流式防劫持手动上滑、订阅队列取消即停、短评回填重启补拉番剧、羁绊记忆可点编辑与显式删除、角色卡导入延迟防丢 Alert 与编辑实时更新导出 JSON、选集翻译与 TMDB 中文兼容及不挤压错误行。
     - 播放器截帧支持 HLS `AVPlayerItemVideoOutput` 兜底 + 8-bit SDR 色域 + `preferredTransform` 且不再误删共享 `AVPlayerItemVideoOutput`；缓存聊天缩略图告别主线程每 token 解码；抽屉草稿提升至播放器防旋屏丢失、开抽屉防自动隐藏控制栏、修补续播页 `currentEpisodeItem` 与陪看气泡防竞态。
     - 修复 Apple Vision 单图离线抠图死代码（归一化前按真实像素透明度判断）；修复 Live2D 点击回调死循环、切包刷新、CORS 响应头与 `reduceMotion`/`facingLeft`；ZIP 解压改为流式 `compression_stream_process` 支持 0 字节 deflate 与 Shift-JIS/GB18030 文件名；序列帧切包清缓存且后台降采样；小人浮层接入键盘高度避让防遮挡输入、修复横屏越界与 `@GestureState` 防手势取消卡死。
  4. **iPhone 17 模拟器用户视角 40 步实机交互验收与 8 项实操缺陷修复（新增 [`AICompanionWalkthroughUITests.swift`](../../App/iOSUITests/AICompanionWalkthroughUITests.swift)）**：
     - 实际在真网与演示播放器中逐项点击设置、保存密钥、添加记忆、开关屏幕小人、戳一戳/键盘输入/展开全屏/拖拽/长按、聊天页顶栏菜单/角色契约/新建角色/历史会话、放送与详情页半屏速问→全屏展开及横屏播放器截帧/陪看切换。
     - 现场抓出并修复 8 项静态快照难以暴露的真实缺陷：① `IOSRootView` 将小人浮层移至 `TabView` 外层 `ZStack` 修复 iOS 26 无障碍树屏蔽与 `.tint(Color.primary)` 渗漏染黑弹窗开关；② 桌宠浮层 `onAppear` 重置 `lastInteractionAt` 防切回主界面首帧误半藏，且轻点半藏态一步唤醒并直开迷你快捷对话；③ 迷你快捷卡改高对比 `.regularMaterial` 叠底防叠首页深色海报发灰、补齐 `.accessibilityElement(children: .contain)` 并将默认称呼「你」修正为自然问候「你好呀，…」；④ 放送/详情半屏速问抽屉改紧凑空态避免第二张快捷提问卡被底部输入框切半；⑤ 横屏播放器陪看抽屉收紧操作胶囊并加 `fixedSize` 消除「微吐槽：开」右缘截断；⑥ 角色编辑器「基本设定」改原生 `LabeledContent` 补齐预填「前辈」的字段标签，同步精修菜单/搜索栏换行与截断文案。
- 验证结果：
  - 主机包全量测试：`DokiAI` **16/16**、`DokiCore` **556/556**、`DokiAppCore` **249/249** 全绿（含新增 4 组综合回归测试）。
  - iOS 模拟器实操与单测：`AICompanionWalkthroughUITests` **3/3**（`runs/xctest-12f6da226d9e.json`，40 步浅/深色与横屏实操全过）+ `AICompanionIOSTests` **3/3** + 终轮复验 `runs/xctest-853c1079d5e9.json` **4/4** 全绿，30 张静态快照 + 40 张实机交互截屏全部人工实看确认。
  - macOS 回归验收（`scripts/mac-lane.sh --task AI-COMPANION-QA-001 verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`）：**13/13** 全绿（`runs/xctest-30b21a858241.json`）。
  - 门禁：`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 与 `local-cleanup.sh --check`（2996 MB / 3072 MB）全绿；待用户在实体机真网（含真实 DeepSeek API 密钥与外部桌宠包）下做最终体验验收。

## 2026-12-24 · AI-COMPANION-B6-001 · AI 伴侣 iOS 收官 Batch 6：软件内可开关桌宠（屏幕小人）与 4 大外部格式导入引擎

- 需求与背景：用户放行收官 Batch 6，按方案落地「仅限 Doki 软件内部活动、带明确多入口开关、全屏看番自动隐藏避让、自带零版权原创默认小精灵并支持 4 大外部格式导入（单图自动抠图 / 透明动图 / 社区像素与 Shimeji 序列帧 ZIP / Live2D `.model3.json` ZIP）」的 iOS 屏幕小人系统。
- 核心改动：
  1. **纯 Swift 桌宠模型与社区清单解析（`AIPetModels.swift` [已移除]、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`DokiAITests.swift`](../../Packages/DokiAI/Tests/DokiAITests/DokiAITests.swift)、[`AICompanionModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/AICompanionModelTests.swift)）**：新增 `AIPetDockMode`（`.bottomWalk` / `.sideEdge`）、`AIPetSizePreset`（精巧 58pt / 标准 74pt / 大号 92pt）、`AIPetFormat`、`AIPetMotionState`、`AIPetSpriteManifest`（支持经典 Shimeji `shime1..46` 编号、语义文件名 `idle/walk/sit/sleep/drag/cling` 与通用帧回退）、`AIPetLive2DManifest.parse`（纯 Swift 解析 `.model3.json` 相对路径、贴图、`HitAreas`、`Motions` 与内嵌 JS 运行时）、`AIPetPackage`（含内置原创 `dokiLatticeDefault`）与 `AIPetSettings`（默认关闭 `isEnabled: false`）；`AICompanionModel` 持久化配置与自定义形象列表并保护默认形象不可删、删当前激活项自动回退默认形象。
  2. **纯 Swift 零依赖 ZIP 解压与 4 大外部导入/渲染引擎（`IOSPetZipExtractor.swift` / `IOSPetImportEngine.swift` / `IOSPetRenderers.swift` [已移除]）**：基于 Apple `Compression` 实现防路径穿越且受条数/体积上限保护的纯 Swift ZIP 解压器；`IOSPetImportEngine` 将导入包存至本机 `Application Support/DokiPets/<petID>/`，按文件类型自动分流 ① `VNGenerateForegroundInstanceMaskRequest` 单图离线前景抠图（含原透明通道保留与降级回退）② `ImageIO` 多帧 GIF/APNG/WebP（上限 320px/60 帧）③ Shimeji/像素序列帧 ZIP（小尺寸像素图 `.interpolation(.none)` 锐利渲染）④ Live2D `.model3.json` ZIP；`IOSPetRenderers` 实现原创矢量「Doki 晶格小精灵」（呼吸/眨眼/漫步/坐下/打盹 `Zzz`/拖拽/戳一戳表情）及 4 引擎渲染（Live2D 使用按需创建、关闭即释放 0 MB 内存的离线透明 `WKWebView` + 自定义 `doki-pet://` `WKURLSchemeHandler`）。
  3. **非拦截悬浮桌宠层、原生管理页与 3 处显隐开关（`IOSPetOverlayLayer.swift` / `IOSPetManagerView.swift` [已移除]、[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）**：`IOSPetOverlayLayer` 挂载在 `IOSRootView` 根 `TabView` 之上，关闭或进入播放器/选源/AI 聊天/设置/账号时返回 `EmptyView()` 零开销避让；采用 `.offset` 精准命中边界保证底层页面滑动/点击 100% 穿透无卡顿；支持底部安全区漫步循环与左右侧边 5 秒闲置半隐藏吸附、拖拽换边/换轨、轻点戳一戳反应气泡与紧凑悬浮迷你快捷对话卡（可直发消息或一键展开全屏聊天），以及长按原生 `.contextMenu`（开关 3：切换停靠/换形象/管理导入/一键隐藏）；同步落地原生 `Form` 管理页 `IOSPetManagerView`（实时试戳预览舞台 + `PhotosPicker` + `.fileImporter` + 侧滑删除），并在设置页「屏幕小人（桌宠）」（开关 1）与 AI 聊天顶部菜单（开关 2）接通显隐开关；已通过 `xcodegen generate` 同步工程。
- 验证结果：
  - 主机与脚本单测（`acceptance.py test AI-COMPANION-B6-001 --host`）：`DokiAI` **14/14**、`DokiAppCore` **247/247**、`DokiCore` **556/556**、`DokiPlayback` **59/59**、`DokiDanmaku` **8/8**、`DokiUI` **102/102**，总计 **986/986** 全绿。
  - iOS 模拟器验收（`scripts/ios-lane.sh --task AI-COMPANION-B6-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：通过（`runs/xctest-ef6fd864dc66.json`），导出 30 张 fixture 终图至 `.local/artifacts/AI-COMPANION-B6-001/screens/ios-b6/`，已逐张实看桌宠管理页浅/深色、底部漫步迷你快捷对话浅/深色与侧边吸附气泡深色终图，晶格小精灵、毛玻璃浮卡、按钮对比度与安全边距全部清晰无截断。
  - macOS 兼容性核验（`scripts/mac-lane.sh --task AI-COMPANION-B6-001 verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`）：**13/13** 全绿（`runs/xctest-4e3a50c88546.json`）。
  - 待用户实测项：真机开启屏幕小人体验底层滑动不拦截、底部漫步与侧边 5 秒半隐藏、拖拽/戳一戳迷你快捷对话、进播放器自动隐藏退出恢复，以及从相册/文件导入单图（Vision 自动抠图）、透明 GIF、Shimeji ZIP 或 Live2D ZIP。

## 2026-12-24 · AI-COMPANION-B5-001 · AI 伴侣 iOS Batch 5：播放器截帧识屏陪看抽屉与全套二次元创意玩法

- 需求与背景：用户放行 Batch 5，在零破坏播放器手势/防息屏/弹幕隔离的前提下，落地「播放器内截帧识屏问看板娘、零剧透前情、陪看微吐槽气泡」以及「系列入坑路线图、声优/Staff 羁绊探测、电子榨菜私人片单、模糊记忆寻番、本地羁绊记忆、≤380 字 Bangumi 短评润色回填、每日追更早报/月度宅力报告/片荒猜番小游戏/双角色茶话会」。
- 核心改动：
  1. **全协议多模态看图、自动路由与新富卡片（[`AIMessageModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIMessageModels.swift)、[`AIToolAndPersonaModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIToolAndPersonaModels.swift)、[`AIProviderClient.swift`](../../Packages/DokiAI/Sources/DokiAI/AIProviderClient.swift)、[`DokiAITests.swift`](../../Packages/DokiAI/Tests/DokiAITests/DokiAITests.swift)）**：新增 `AIImageAttachment`、`AIMemoryRecord`、`AIWatchAlongCue` 与 `AIPageContext.player`；`AIProviderClient` 全量打通 DeepSeek/OpenAI 兼容（`image_url` Base64 + `deepseek-v4-pro` 自动路由至 `deepseek-flash` + 纯文本模型自动回退 OCR 文本）、OpenAI Responses（`input_image`）、Claude 5（Base64 `image` 块）与 Gemini 4（`inlineData`）；新增 4 组富卡片模型（`seriesRoadmap` / `castOverlap` / `reviewDraft` / `watchReport`）。
  2. **本地羁绊记忆、6 项创意工具、双角色茶话会与陪看微吐槽（[`DokiUserDB.swift`](../../Packages/DokiCore/Sources/DokiCore/DokiUserDB.swift)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AICompanionTools.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionTools.swift)、[`AICompanionModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/AICompanionModelTests.swift)）**：`DokiUserDB` 新增按账号隔离的 `ai_memories` WAL 表；`AICompanionModel` 落地记忆 CRUD 与提示词注入、多模态发图、双角色茶话会第二角色自动接话、零剧透前情提要与脱离弹幕的 3 节点陪看微吐槽生成；`AppModelAIToolExecutor` 新增 `get_series_roadmap`、`get_cast_overlap`（纯 Swift 本地已看台账交集零幻觉）、`get_taste_recommendations`（读 `InterestProfile`）、`save_user_memory`、`draft_bangumi_review`（硬性截断 ≤380 字）与 `get_watch_report`。
  3. **iOS 播放器陪看抽屉、Vision OCR 桥接、创意卡片与记忆管理（[`IOSPlayerFrameBridge.swift`](../../App/iOS/Player/IOSPlayerFrameBridge.swift)、[`IOSPlayerAICompanionDrawer.swift`](../../App/iOS/Player/IOSPlayerAICompanionDrawer.swift)、[`IOSPlayerScreen.swift`](../../App/iOS/Player/IOSPlayerScreen.swift)、[`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`SharedSubjectDetailView.swift`](../../App/AppleShared/Screens/SharedSubjectDetailView.swift)、[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）**：新增 `IOSPlayerFrameBridge`（无弹幕净帧抓取 + ≤1024px JPEG 压缩 + Apple Vision 日/中/英离线 OCR）；播放器顶栏加入 ✨ 唤出横屏右侧深色液态玻璃抽屉 / 竖屏半屏 Sheet（含截帧识屏及发送前预览条、零剧透前情、微吐槽开关）与顶部非遮挡 `IOSPlayerWatchAlongBubble`；聊天页新增 4 组创意富卡片、`SharedCollectionEditorSheet` 短评/评分/标签一键回填、「创意看番玩法」与「双角色茶话会」菜单，设置页新增 `SharedAIMemoriesManagerView`；通过 `xcodegen generate` 同步工程。
- 验证结果：
  - 主机与脚本单测（`acceptance.py test AI-COMPANION-B5-001 --host`）：`DokiAI` **13/13**、`DokiAppCore` **246/246**、`DokiCore` **556/556**、`DokiPlayback` **59/59**、`DokiDanmaku` **8/8**、`DokiUI` **102/102**，总计 **984/984** 全绿。
  - iOS 模拟器验收（`scripts/ios-lane.sh --task AI-COMPANION-B5-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：通过（`runs/xctest-98da0a65d1b1.json`），导出 25 张 fixture 终图至 `.local/artifacts/AI-COMPANION-B5-001/screens/ios-b5/`，已逐张实看系列入坑路线图/声优羁绊/Bangumi 短评草稿/茶话会浅深色终图、播放器深色液态玻璃陪看抽屉与本地羁绊记忆管理页终图，排版与对比度全部清晰无遮挡。
  - macOS 兼容性核验（`scripts/mac-lane.sh --task AI-COMPANION-B5-001 verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`）：**13/13** 全绿（`runs/xctest-d770790f385e.json`）。
  - 待用户实测项：真机/模拟器实播视频时打开陪看抽屉测试截帧发给 `deepseek-flash` 看图识屏、零剧透前情、微吐槽气泡、路线图/声优羁绊/短评回填与双角色茶话会，确认无明显 Bug 后放行收官 Batch 6。

## 2026-12-24 · AI-COMPANION-B4-001 · AI 伴侣 iOS Batch 4：全站资料文字日语 AI 翻译与永久本地译文缓存

- 需求与背景：用户放行 Batch 4，按方案聚焦 4 大资料文字区域（番剧简介/标语、整季分集标题与单集简介、角色/声优/制作人员档案、厂商/厂牌导语与社史，严守不碰字幕/弹幕/画面翻译），实现原生中文页零视觉噪音、整季单次 JSON 批量极速低价翻译与本地 SQLite 永久 0ms 缓存。
- 核心改动：
  1. **语种自检与术语感知翻译引擎（[`AITranslationService.swift`](../../Packages/DokiAI/Sources/DokiAI/AITranslationService.swift)、[`DokiAITests.swift`](../../Packages/DokiAI/Tests/DokiAITests/DokiAITests.swift)）**：新增 `AITranslationLanguageDetector`（基于 Unicode 假名/外文占比检测与 SHA-256 内容哈希，原生中文及含少量英文短词的中文条目恒返回 `false` 零多余控件）；新增 `AITranslationService` 支持单段资料翻译与单次最多 24 集的整季 JSON 批量分集翻译，自动注入 Bangumi 作品/角色/厂牌专有名词对照表，并强制 `thinkingEnabled: false`（DeepSeek 显式发送 `thinking: {"type": "disabled"}` 极速低价返回）。
  2. **永久本地译文缓存与子模型编排（[`DokiUserDB.swift`](../../Packages/DokiCore/Sources/DokiCore/DokiUserDB.swift)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AICompanionModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/AICompanionModelTests.swift)）**：`DokiUserDB` 新增设备级 `ai_translations(entity_type, entity_id, source_hash, translated_text, updated_at)` WAL 表（跨账号共享避免重复扣费）；`AICompanionModel` 落地 0ms 同步读缓存、原文/译文一键切换、整季分集批量翻译与单集复用、断网失败保留原文并透出就近错误、可选自动翻译偏好（默认关闭）及缓存条数/体积统计与一键清空。
  3. **iOS 4 大资料页内联落地与设置管理（[`IOSAITranslationComponents.swift`](../../App/iOS/Screens/IOSAITranslationComponents.swift)、[`IOSSubjectDetailView.swift`](../../App/iOS/Screens/IOSSubjectDetailView.swift)、[`IOSDiscoveryDestinations.swift`](../../App/iOS/Screens/IOSDiscoveryDestinations.swift)、[`IOSStudioProfileView.swift`](../../App/iOS/Screens/IOSStudioProfileView.swift)、[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）**：新增轻玻璃内联 `IOSAIMetadataTranslatePill` 与 `IOSAISeasonEpisodesTranslatePill` 并接入番剧详情与简介 Sheet、选集轨与全部选集 Sheet、角色/声优/制作人员详情与简介 Sheet、厂牌殿堂与社史 Bio Sheet；设置页新增「资料日语翻译」分区（自动翻译开关 + 缓存大小 + 清空确认）；通过 `xcodegen generate` 同步工程。
- 验证结果：
  - 主机与脚本单测（`acceptance.py test AI-COMPANION-B4-001 --host`）：`DokiAI` **12/12**、`DokiAppCore` **245/245**、`DokiCore` **556/556**、`DokiPlayback` **59/59**、`DokiDanmaku` **8/8**、`DokiUI` **102/102**，总计 **982/982** 全绿。
  - iOS 模拟器验收（`scripts/ios-lane.sh --task AI-COMPANION-B4-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：通过（`runs/xctest-f669ee97eed9.json`），导出 21 张 fixture 终图至 `.local/artifacts/AI-COMPANION-B4-001/screens/ios-b4/`，已逐张实看浅/深色下已译切回原文胶囊、整季分集批量翻译胶囊、未译日文社史胶囊与断网报错保留原文+就近重试终图，全部排版清晰无重叠。
  - macOS 兼容性核验（`scripts/mac-lane.sh --task AI-COMPANION-B4-001 verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`）：**13/13** 全绿（`runs/xctest-3d8815e69252.json`）。
  - 待用户实测项：使用 DeepSeek 真网测试日文番剧简介、整季日文分集名、日文角色/声优/厂牌档案的翻译速度、专有名词准确度、重开 App 0ms 秒显缓存及断网重试行为，确认无明显 Bug 后再开启 Batch 5。

## 2026-12-24 · AI-COMPANION-B3-001 · AI 伴侣 iOS Batch 3：双轨联网寻源、本地反幻觉校验、多选预览确认订阅与片源医生

- 需求与背景：用户放行 Batch 3，独立打通「AI 联网找片源 → 本地真实解码防幻觉预检 → 多选拉起标准确认页入库（绝不静默添加）→ 片源医生诊断与一键改词重搜」完整安全闭环，同时恪守主仓库零内置真实片源规则红线。
- 核心改动：
  1. **双轨联网寻源与反 SSRF/反敏感参数安全过滤（[`AISourceDiscoveryService.swift`](../../Packages/DokiAI/Sources/DokiAI/AISourceDiscoveryService.swift)、[`AIProviderClient.swift`](../../Packages/DokiAI/Sources/DokiAI/AIProviderClient.swift)、[`AIMessageModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIMessageModels.swift)、[`AIToolAndPersonaModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIToolAndPersonaModels.swift)、[`DokiAITests.swift`](../../Packages/DokiAI/Tests/DokiAITests/DokiAITests.swift)）**：新增 `AISourceURLSanitizer`（自动规范化 GitHub `blob`/`raw` 链接、拦截明文 HTTP、带凭据/Token 参数、`localhost`/私网 IP、静态媒体与裸仓库页）与 `AISourceDiscoveryService`（并发调度模型原生联网、可选 Tavily/SearXNG 与内置免配置 GitHub 公开仓检索，全程零硬编码真实站点）；`AIProviderClient` 落地隔离式原生联网（DeepSeek 优先 `/tools/search` 并回退隔离 `deepseek_web_search`，OpenAI Responses 支持 `web_search`，Anthropic/Gemini 严格与自定义函数隔离避免混传 400）；新增 `AISourceCandidateCardData` 与 `AISourceDoctorCardData` 富卡片模型。
  2. **本地 `SourceRuleCatalog` 实测校验工具与片源医生（[`AICompanionTools.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionTools.swift)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AICompanionModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/AICompanionModelTests.swift)）**：新增 3 项工具：`discover_source_subscriptions`、`verify_source_subscription_urls` 与 `diagnose_subject_sources`；所有候选链接强制经 `model.previewSourceSubscription`（底层 `SourceRuleCatalog.decodeSubscription` 与 Kazumi `index.json` 展开）实测拉取，仅向界面输出实测包含 ≥ 1 条当前平台可用在线源的候选卡片，绝不静默写入 `sourceSubscriptions`；片源医生读取真实 `sourceSubscriptions`、`onlineRules`、`episodeSourceChecks` 与 `sourceHealth`，按严重度输出诊断结论并自动生成去季数/副标题/别名/原名搜索词，配套 `AppModel.applySourceDoctorKeyword(_:for:)` 一键记住关键词并开播重搜；`AICompanionModel` 增补联网寻源配置与 Tavily Keychain 存取。
  3. **iOS 多选订阅候选卡、片源医生卡与联网寻源设置（[`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）**：聊天流内新增多选已校验订阅卡组（显示实测可用站点数、协议类型、来源与样本站名及「已订阅」状态），点击「预览并添加」按队列逐项弹起标准 `SourceSubscriptionImportSheet` 确认页（确认后立即持久化并触发 `SyncServer` `source_subscription` 同步）；新增片源医生诊断卡（一键改词重搜胶囊、`帮我找新片源` 与直达 `.sourceSubscription` 管理入口）；对话空态新增「帮我找在线片源」起手卡；设置页新增「联网寻源与校验」分区。
- 验证结果：
  - 主机与脚本单测（`acceptance.py test AI-COMPANION-B3-001 --host`）：`DokiAI` **10/10**、`DokiAppCore` **244/244**、`DokiCore` **556/556**、`DokiPlayback` **59/59**、`DokiDanmaku` **8/8**、`DokiUI` **102/102**，总计 **979/979** 全绿。
  - iOS 模拟器验收（`scripts/ios-lane.sh --task AI-COMPANION-B3-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：通过（`runs/xctest-333a02018b16.json`），导出 19 张 fixture 终图至 `.local/artifacts/AI-COMPANION-B3-001/screens/ios-b3/`，已实看多选已实测订阅卡浅/深色、独立片源医生诊断卡浅/深色、含「帮我找在线片源」的就绪空态深色与设置页浅色终图，全部排版清晰无截断重叠。
  - macOS 兼容性核验（`scripts/mac-lane.sh --task AI-COMPANION-B3-001 verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`）：**13/13** 全绿（`runs/xctest-1cb61738bf05.json`）。
  - 待用户实测项：用 DeepSeek 实网测试联网找聚合订阅、确认卡片弹出预览页入库并立即可播，以及片源医生诊断与一键改词重搜；确认无明显 Bug 后放行 Batch 4。

## 2026-12-24 · AI-COMPANION-B2-001 · AI 伴侣 iOS Batch 2：Bangumi 角色契约库、多协议查番工具、剧透盾、原生富卡片与半屏上下文速问

- 需求与背景：用户完成 Batch 1 的 DeepSeek 实测并对首版对话/设置页 UI 精修确认后，正式放行 6 批次规划中的 Batch 2——让 AI 伴侣真正扮演用户喜欢的番剧角色，原生调用 Doki 站内数据查番/查放送表/查追番进度并受剧透盾保护，在对话内输出可点原生富卡片，同时支持在番剧详情、厂牌殿堂与放送页一键唤起半屏上下文速问。
- 核心改动：
  1. **角色人设、剧透盾与 4 协议 Function Calling（[`AIToolAndPersonaModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIToolAndPersonaModels.swift)、[`AIMessageModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIMessageModels.swift)、[`AIProviderClient.swift`](../../Packages/DokiAI/Sources/DokiAI/AIProviderClient.swift)、[`DokiAITests.swift`](../../Packages/DokiAI/Tests/DokiAITests/DokiAITests.swift)）**：新增 `AIPersona`（含 `AIBanterIntensity`、`AISpoilerShieldLevel`、`buildSystemPrompt(pageContext:spoilerHints:)`）、JSON 便携导入导出模型 `AIPersonaTransferCard`、页面上下文 `AIPageContext`（`.subject`/`.studio`/`.broadcast`）与原生富卡片模型 `AIRichCard`（`.subject`/`.studio`/`.credit`）；`AIMessage` 向后兼容解码 `personaID`/`toolStatusNotes`/`richCards`；`AIProviderClient` 全量打通 OpenAI 兼容（含 DeepSeek 分片 `tool_calls` 流式拼接 `AIToolCallAccumulator`）、OpenAI Responses、Anthropic Claude 5 与 Google Gemini 4 的工具声明编码与工具调用流式解析。
  2. **人设持久化、5 项站内查番工具与多轮代理循环（[`DokiUserDB.swift`](../../Packages/DokiCore/Sources/DokiCore/DokiUserDB.swift)、[`AICompanionTools.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionTools.swift)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AppModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift)、[`AICompanionModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/AICompanionModelTests.swift)）**：`DokiUserDB` 新增按账号隔离的 `ai_personas` 表；新增 `AppModelAIToolExecutor` 实现 5 项工具（`search_anime_entities` / `get_subject_detail` / `get_broadcast_schedule` / `get_user_library` / `get_character_or_person`）、Bangumi 角色搜索与一键契约补全（通过 `CreditDetailModel` 拉取简介、声优与代表作）以及作品已看集数/页面上下文生成；`AICompanionModel` 新增人设 CRUD/JSON 导入导出、隐私与剧透盾设置项（`allowLibraryContext`/`allowProgressContext`/`defaultSpoilerShieldLevel`）及最多 4 轮的可取消多轮工具调用循环（含实时状态微标 `activeToolStatus` 与富卡片去重）。
  3. **iOS 角色契约库、原生富卡片、隐私设置与全站半屏速问入口（[`IOSAIPersonaSheet.swift`](../../App/iOS/Screens/IOSAIPersonaSheet.swift)、[`IOSAIRichCards.swift`](../../App/iOS/Screens/IOSAIRichCards.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)、[`IOSSubjectDetailView.swift`](../../App/iOS/Screens/IOSSubjectDetailView.swift)、[`IOSStudioProfileView.swift`](../../App/iOS/Screens/IOSStudioProfileView.swift)、[`IOSBroadcastView.swift`](../../App/iOS/Screens/IOSBroadcastView.swift)、[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)、[`AICompanionIOSTests.swift`](../../App/iOSTests/AICompanionIOSTests.swift)）**：新增 `.searchable` 角色契约库与自定义人设编辑器（支持系统 `ShareLink` 导出与 `.fileImporter` 导入 JSON 卡片）；聊天页顶部接入当前契约角色头像/人设切换、上下文剧透盾胶囊（如「正在看《…》 · 剧透盾护航至第 N 集」）、随页面动态切换的起手提问、工具调用进度胶囊与横向原生富卡片轨（番剧卡直达详情/播放/追番，厂牌/角色卡直达专页）；在番剧详情、厂牌殿堂与放送页顶栏右上角加入 ✨ 入口，拉起 `.presentationDetents([.medium, .large])` 半屏上下文对话抽屉并支持一键展开全屏；设置页新增「隐私与剧透保护」分区；已通过 `xcodegen generate` 同步工程。
- 验证结果：
  - 主机与脚本单测（`acceptance.py test AI-COMPANION-B2-001 --host`）：`DokiAI` **8/8**、`DokiAppCore` **242/242**、`DokiCore` **556/556**、`DokiPlayback` **59/59**、`DokiDanmaku` **8/8**、`DokiUI` **102/102**，总计 **975/975** 全绿。
  - iOS 模拟器验收（`scripts/ios-lane.sh --task AI-COMPANION-B2-001 verify --skip-opt-in -- -only-testing:DokiiOSTests/AICompanionIOSTests`）：通过（`runs/xctest-ba15539dbcf3.json`），导出 15 张 fixture 终图至 `.local/artifacts/AI-COMPANION-B2-001/screens/ios-b2/`，已逐张实看角色契约库浅/深色、带剧透盾/工具微标/番剧厂牌富卡片的对话页浅/深色、就绪态深色与含隐私设置的 AI 设置页浅色终图，全部排版清晰无截断重叠。
  - macOS 兼容性核验（`scripts/mac-lane.sh --task AI-COMPANION-B2-001 verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`）：**13/13** 全绿（`runs/xctest-f10f25f035ec.json`）。
  - 待用户实测项：使用 DeepSeek 真网测试 Bangumi 角色一键契约、多轮工具调用与富卡片跳转、剧透盾及详情/厂牌/放送页半屏速问，确认无明显 Bug 后再启动 Batch 3。

## 2026-12-23 · AI-COMPANION-B1-001 · AI 伴侣 iOS 首发 Batch 1：纯 Swift 6 `DokiAI` 底座、多主流模型配置与 DeepSeek 流式对话闭环

- 需求与背景：按用户批准的 6 批次 Stage-Gate 规划（v7），首期先落地 iOS 端 Batch 1 纯净 AI 底座与 DeepSeek 实测对话闭环（不越界提前做角色契约、查番工具、联网找源、资料翻译、播放器陪看或桌宠），待用户实测确认无明显 Bug 后再放行 Batch 2。
- 核心改动：
  1. **新建纯 Swift 6 共享包 `Packages/DokiAI`（[`Package.swift`](../../Packages/DokiAI/Package.swift)、[`AIProviderCatalog.swift`](../../Packages/DokiAI/Sources/DokiAI/AIProviderCatalog.swift)、[`AIMessageModels.swift`](../../Packages/DokiAI/Sources/DokiAI/AIMessageModels.swift)、[`AISSEParser.swift`](../../Packages/DokiAI/Sources/DokiAI/AISSEParser.swift)、[`AIHTTPTransport.swift`](../../Packages/DokiAI/Sources/DokiAI/AIHTTPTransport.swift)、[`AIProviderClient.swift`](../../Packages/DokiAI/Sources/DokiAI/AIProviderClient.swift)）**：零 UI 依赖，覆盖 2026 官网最新模型预设（DeepSeek `deepseek-flash` / `deepseek-v4-pro` 置顶首位，含顶层 `thinking` 开关与 `reasoning_content` SSE 流；OpenAI Responses API GPT-6；Anthropic Claude 5 Messages API 严格剥离已废弃 `temperature`/`top_p`/`top_k`；Google Gemini 4；Kimi K3.1；Qwen 3.7/3.8；GLM-5.4；Doubao-Seed-2.1；Grok 4.7；OpenRouter；硅基流动；Ollama；Apple `FoundationModels`；自定义 OpenAI 兼容端点）、`/models` 动态拉取、有界只读连接测试、云端 HTTPS 强制校验与报错自动脱敏。
  2. **本地账号隔离存储与独立子模型（[`DokiUserDB.swift`](../../Packages/DokiCore/Sources/DokiCore/DokiUserDB.swift)、[`AICompanionModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AICompanionModel.swift)、[`AppModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift)、[`AppModelTypes.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelTypes.swift)）**：`DokiUserDB` 新增 `ai_conversations` 与 `ai_messages` WAL 表按 `scope` 隔离；新建独立 `@MainActor @Observable` `AICompanionModel` 经 `AppModel.ai` 懒加载挂载，API Key 仅存本机系统 Keychain（永不写入 `UserDefaults` 或日志），支持 generation 竞态保护、停止生成保留已输出内容与失败重试。
  3. **iOS 首发设置与原生 Liquid Glass 对话剧场（[`SharedAISettingsView.swift`](../../App/AppleShared/Screens/SharedAISettingsView.swift)、[`SharedSettingsView.swift`](../../App/AppleShared/Screens/SharedSettingsView.swift)、[`SharedRouteDestination.swift`](../../App/AppleShared/Screens/SharedRouteDestination.swift)、[`IOSAIChatView.swift`](../../App/iOS/Screens/IOSAIChatView.swift)、[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)、[`IOSMyDokiView.swift`](../../App/iOS/Screens/IOSMyDokiView.swift)、[`IOSDiscoverView.swift`](../../App/iOS/Screens/IOSDiscoverView.swift)）**：设置页新增「AI 伴侣」分组（DeepSeek 首位预设、API Key 钥匙串存取、接口地址、模型选择+自定义 ID+`/models` 刷新、思考模式开关、测试连接、清空对话）；首页与「我的」顶栏接入 AI 伴侣入口，拉起原生液态玻璃独立对话页（多会话 Sheet、顶部模型与思考快捷 `Menu`、未配置引导态/就绪空态/Markdown 消息流/可折叠思考过程胶囊/停止与重试/长按复制）；更新 [`project.yml`](../../project.yml) 并以 XcodeGen 重生工程，在 [`scripts/acceptance.py`](../../scripts/acceptance.py) 注册 `DokiAI` 主机测试链。
- 验证结果：
  - 主机与脚本单测（`acceptance.py test AI-COMPANION-B1-001 --host`）：`DokiAI` **6/6**、`DokiAppCore` **240/240**（含新增 `AICompanionModelTests` 4 项）、`DokiCore` **556/556**、`DokiPlayback` **59/59**、`DokiDanmaku` **8/8**、`DokiUI` **102/102**，合计 **971/971** 全绿。
  - iOS 模拟器验收（`scripts/ios-lane.sh --task AI-COMPANION-B1-001 verify --skip-opt-in`）：`DokiiOSTests` 全量 **74/74** 通过（含新增 `AICompanionIOSTests`），实看导出 7 组 iOS 终图（设置浅/深色、未配置空态浅/深色、就绪空态深色、含思考块/Markdown/弱网报错重试对话浅/深色；fixture 渲染）。
  - macOS 兼容性核验（`scripts/mac-lane.sh --task AI-COMPANION-B1-001 verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`）：`DokiMac` 编译及 **13/13** 单测全绿，零破坏。
  - 待用户实测项：真机/模拟器填入 DeepSeek API Key 实网验收，确认无明显 Bug 后放行 Batch 2。

## 2026-12-23 · MULTI-ENTITY-SEARCH-001 · 三端搜索全面支持厂牌、声优、制作人员与角色多实体聚合检索（ADR-302）

- 需求与背景：三端已有完整的厂牌殿堂、影人专刊（声优/监督/制作人员）与角色档案，但搜索入口此前仅检索番剧条目（`POST /v0/search/subjects`），用户搜厂牌/声优/导演/角色名无法直达专页。按用户要求，三端与共享层（含归档源站与中继）一次做齐 6 档搜索（`全部 / 番剧 / 厂牌 / 声优 / 制作人员 / 角色`）。
- 核心改动：
  1. **归档源站与中继支持（[`ingest.py`](../../scripts/bgm-archive/ingest.py)、[`server.py`](../../scripts/bgm-archive/server.py)、[`doki-relay-worker.js`](../../scripts/cloudflare/doki-relay-worker.js)、[`test_bgm_archive.py`](../../scripts/tests/test_bgm_archive.py)、[`test_tmdb_relay.py`](../../scripts/tests/test_tmdb_relay.py)）**：`characters` 表新增 `aliases_text` 与 `characters_fts` FTS5 trigram 索引，`server.py` 新增 `POST /v0/search/characters`（带旧库无 FTS 滚动降级）并在 `POST /v0/search/persons` 透出 `name_cn`；Relay Worker 同步纳入 `/v0/search/characters` 规范化 POST 缓存与归档路由。
  2. **共享核心与状态编排（[`EntitySearch.swift`](../../Packages/DokiCore/Sources/DokiCore/EntitySearch.swift)、[`CatalogClient.swift`](../../Packages/DokiCore/Sources/DokiCore/CatalogClient.swift)、[`DiscoveryCuration.swift`](../../Packages/DokiCore/Sources/DokiCore/DiscoveryCuration.swift)、[`DemoLibrary.swift`](../../Packages/DokiCore/Sources/DokiCore/DemoLibrary.swift)、[`AppModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift)、[`EntitySearchModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/EntitySearchModel.swift)）**：实现 6 档 `SearchScope`、`SearchEntityResult`、`EntitySearchMatcher` 与 `AppModel.searchForCurrentScope`；「全部」态并发检索番剧、人物/厂牌与角色且互不阻塞；接入本地 20 家精选厂牌别名表与 12 位核心创作者 0ms 置顶命中和去重合并；根据匹配强度动态决定实体横轨是否置顶于番剧之上；为 Bangumi 人物/角色搜索页增加逐条容错解码，防 `"images": []` 等畸形字段导致整页失败；支持 `--demo-search-scope` 夹具测试参数。
  3. **三端搜索页原生升级（[`MacSearchView.swift`](../../App/macOS/Screens/MacSearchView.swift)、[`IOSSearchView.swift`](../../App/iOS/Screens/IOSSearchView.swift)、[`SearchView.swift`](../../App/tvOS/Screens/Search/SearchView.swift)、[`TVSearchHost.swift`](../../App/tvOS/Adapters/TVSearchHost.swift)）**：更新三端搜索提示文案与空态交错排布的「热门厂牌与影人」零请求直达轨；macOS 新增原生 `.segmented` Scope 栏、实体横轨与列表/网格双视图实体卡；iOS 新增带 `ScrollViewReader` 自动居中的液态玻璃 Scope 条与实体列表/网格；tvOS 在 `TVContentWall` 顶部新增原生焦点胶囊 Scope 行、实体横滑轨与实体焦点网格；点击实体卡片直达对应厂牌殿堂、影人专刊或角色档案。
- 验证结果：
  - 主机与脚本单测（`acceptance.py test MULTI-ENTITY-SEARCH-001 --host`）：`DokiCore` **556/556**、`DokiAppCore` **236/236**、`DokiPlayback` **59/59**、`DokiUI` **8/8**、`scripts/tests` **102/102**，总计 **961/961** 全绿（含新增 `EntitySearchTests`、`EntitySearchModelTests`、归档/中继字符搜索与 `name_cn` 用例）。
  - macOS 定向测试、离屏快照与真实联网验收：`DokiMacTests` **14/14** 通过（10 组深/浅/窄窗/厂牌/声优/角色/空态离屏快照全看）；`cua-driver` 后台真实联网启动 `Doki.app` 实看「京都」全部态聚合（角色 + 京都动画厂牌 + 番剧）、「京都」厂牌态、「花泽香菜」声优态（真实头像与 3,084 收藏）并实点直达花泽香菜影人专刊（497 部作品），以及「芙莉莲」全部态非阻塞展示。
  - iOS 模拟器验收：`DokiiOSTests` + `DokiiOSUITests`（含新增 `testMultiEntitySearchScopesLightAndDark` 与 `testSearchRedesignIdleResultsAndSwitch`）**28/28** 通过，实看浅/深色空态、Scope 切换、厂牌/角色结果及点击直达京都动画厂牌殿堂终图。
  - tvOS 模拟器验收：`DokiTVTests` + `DokiTVUITests/SearchRedesignUITests`（含新增 `testMultiEntitySearchScopesAndCards`）**4/4** 通过，实看浅/深色 6 档胶囊、京都动画厂牌卡、芙莉莲角色卡与空/报错重试终图。
  - 线上部署与本机安装：已按用户授权部署 `server.py` / `ingest.py` 至自建 VPS 归档源站并在线原子补齐 `108,737` 条角色的 `aliases_text` 与 `characters_fts` 索引，同步重部署 Cloudflare `doki-relay` Worker；实网验证 `Frieren`、`芙莉莲`、`后藤一里`、`平泽唯`、`京都动画`、`花泽香菜` 全部经归档源站返回 HTTP 200 及中文名/头像，并在 `cua-driver` 实网确认 macOS 角色态「芙莉莲」正常展示真实头像、原名与 1,063 收藏；已构建并安装最新 `Personal` 增量 `-O` 包至 `~/Applications/Doki.app`（`95M`）。未重装实体 iPhone / Apple TV。

## 2026-12-23 · MAC-ACCOUNT-REDESIGN-001 · 重构 macOS Bangumi 账号页为 Apple Account 原生分组卡片风并修复顶部渐变分层

- 需求与背景：用户反馈 macOS 端 Bangumi 账号页视觉松散丑陋且顶部存在明显色块分层。排查确认顶部 Hero `HStack` 在页面底层的 `MacAmbientHeaderBackdrop` 之上叠加了 `endRadius: 460` 且偏移 `(-24, -18)` 的局部粉红 `RadialGradient`，被容器边界硬裁剪成错位矩形块；同时页面缺乏原生卡片容器、表格前三行与头部重复、异常报错夹在细线行中缺少就近动作且 5 项统计数字无交互反馈。经用户选定方案 A 后实施重构。
- 核心改动：
  1. **消除双层渐变分层并重建 Apple Account 风格居中身份头（[`MacAccountView.swift`](../../App/macOS/Screens/MacAccountView.swift)）**：移除局部 `RadialGradient` 与 `MacAmbientHeaderBackdrop` 冲突，改用无缝原生 `MacDesignTokens.canvas`；顶部改为 76pt 居中圆形头像 + 昵称/`@username · Bangumi` + 语义状态胶囊；将「立即同步」与「打开主页」收口至原生窗口 `.toolbar` 并以 `ToolbarSpacer(.flexible)` 靠右对齐。
  2. **独立异常提醒条与就近修复入口**：授权失效或 Bangumi 拉取失败不再塞进键值行，改为独立柔和琥珀色圆角提示条，内联「重试」与「线路设置」（通过 `MacSettingsRouter` + `openSettings` 直达原生设置「服务」Tab）。
  3. **追番概览卡片与去重同步服务卡片**：新增「追番概览」白底/暗玻圆角卡，内置按在看/已看/想看/搁置比例着色的分段条及 5 枚带 hover 高亮的可点击统计瓦片；「同步服务」卡片删去昵称/用户名等复读行，采用 macOS System Settings 28×28 圆角语义图标行展示 Bangumi 收藏写回+当前线路与「线路」按钮、跨端进度与偏好+「设置」按钮、整行可展开的待同步队列明细及游客导入入口；底部改为原生居中红字「退出登录」卡片行与留存说明；未登录态同步统一为同语言圆角分组卡。
  4. **离屏多态快照覆盖（[`BrowseRenderingSnapshotTests.swift`](../../App/macOSTests/BrowseRenderingSnapshotTests.swift)）**：新增 `testMacAccountViewLightDarkErrorNarrowAndSignedOutSnapshots`，覆盖浅色/深色正常态、拉取异常态、680pt 窄窗与未登录双色共 6 组离屏快照。
- 验证结果：
  - `DokiMacTests` 定向单测与离屏快照（`scripts/mac-lane.sh --task MAC-ACCOUNT-REDESIGN-001 verify --skip-opt-in`）：`testMacAccountViewLightDarkErrorNarrowAndSignedOutSnapshots`、`testMacDesignTokensHistoryFilterSettingsTabsAndSecondaryViewsRender` 与 `ShellModelTests` 全部通过（**3/3**）；`scripts/mac-lane.sh build-app` 增量构建通过。
  - 真实联网实图验收：`cua-driver` 后台启动新编 Debug `Doki.app` 进入真实账号页并实图核查（`.local/artifacts/MAC-ACCOUNT-REDESIGN-001/cua-live-account-light.png`），确认顶部零分层、顶栏「立即同步 / 打开主页」靠右对齐、140 部真实收藏占比条与 5 格瓦片清晰完整、点击「线路」直达原生设置「服务」Tab；同步人工审阅全部 6 组离屏快照（深/浅/异常/680pt 窄窗/未登录双色）。暂未覆盖安装 `~/Applications/Doki.app`（待用户授权）。

## 2026-12-23 · SYNC-DIAGNOSTICS-FIX-001 · 修复 Bangumi 路线测速假绿灯、同步失败吞原因与三端同步诊断 9 项缺陷

- 需求与背景：用户反馈「测试线路」显示 `官方直连 · 279 ms` 正常但账号同步持续失败。实网抓包确认 Bangumi `api.bgm.tv` 源站正在回源超时，而固定探针 `/v0/subjects/2` 命中了 Cloudflare `cf-cache-status: HIT` 边缘缓存造成假健康；同时系统性排查出 9 项同类诊断与状态不一致缺陷，经用户确认一次性全部修复。
- 核心改动：
  1. **防 CDN/归档假绿灯的真回源路线测速（[`AppModelUpgrades.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelUpgrades.swift)）**：`testBangumiRoute()` 探针补发 `X-Doki-No-Cache: 1`；在用户已登录时补测带凭据动态端点 `/v0/me`，未登录但响应头命中 `cf-cache-status`/`x-doki-cache`/`x-doki-origin-source` 缓存或归档时补测 `?_probe=<ts>` 穿透回源，源站超时/5xx/401 时明确提示「仅目录缓存可达，但 Bangumi 源站请求超时，账号同步暂不可用」而不再误报全绿。
  2. **写回错误具体化与统一同步事实源（[`AppModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift)、[`AccountSyncModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AccountSyncModel.swift)、[`AccountModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AccountModel.swift)、[`UnifiedSyncModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/UnifiedSyncModel.swift)、[`AppModelProfile.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelProfile.swift)）**：将 `syncBusy`/`directSyncFailures` 升级为可观察属性并新增 `directSyncLastError`、`bangumiPendingSyncCount`（按 `activeAccountScope` 过滤）、`bangumiHasSyncFailure`、`bangumiHasAnySyncIssue`、`crossDeviceSyncStatusSummary`（同时暴露进度与偏好同步报错）及 `bangumiPendingIntentDisplays`（解析具体作品名、集号、失败原因与时间）；`flushSyncIntents()` 在 `syncStatus` 中拼出超时/HTTP 5xx/网络等具体原因；`syncAll()` 汇总与 `unifiedSyncOverviewValue` 纳入待同步与超时写回失败状态，杜绝误报「Bangumi 已同步」。
  3. **三端同步状态、队列明细与 tvOS 测试线路补齐（[`MacMenuBarExtra.swift`](../../App/macOS/MacMenuBarExtra.swift)、[`MacRootView.swift`](../../App/macOS/MacRootView.swift)、[`MacProfileView.swift`](../../App/macOS/Screens/MacProfileView.swift)、[`MacAccountView.swift`](../../App/macOS/Screens/MacAccountView.swift)、[`MacSettingsView.swift`](../../App/macOS/Screens/MacSettingsView.swift)、[`SharedAuthViews.swift`](../../App/AppleShared/Screens/SharedAuthViews.swift)、[`SharedProgressSyncSettingsView.swift`](../../App/AppleShared/Screens/SharedProgressSyncSettingsView.swift)、[`SharedExtendedSettingsViews.swift`](../../App/AppleShared/Screens/SharedExtendedSettingsViews.swift)、[`BangumiAuthView.swift`](../../App/tvOS/Screens/Profile/BangumiAuthView.swift)、[`BangumiRouteSettingsView.swift`](../../App/tvOS/Screens/Profile/BangumiRouteSettingsView.swift)、[`IntegrationSettingsView.swift`](../../App/tvOS/Screens/Profile/IntegrationSettingsView.swift)）**：Mac 菜单栏/侧栏/账号页/设置页及 iOS 账号与同步页统一改读 `bangumiPendingSyncCount`、`bangumiHasAnySyncIssue` 与 `crossDeviceSyncStatusSummary`，补显 `Bangumi 拉取失败` 橙色提示，并通过 `SettingsAdvancedDisclosure` 提供全行可点展开的待同步队列明细与单条「移除」按钮；tvOS 路由设置页补齐带取消保护的「测试线路」按钮与结果提示，tvOS 账号/同步页补齐待同步队列明细与告警态。
  4. **清理跨端硬编码文案与补齐回归单测（[`ServiceConnection.swift`](../../Packages/DokiCore/Sources/DokiCore/ServiceConnection.swift)、[`SettingsFixHostTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/SettingsFixHostTests.swift)、[`DetailAndStudioSnapshotTests.swift`](../../App/macOSTests/DetailAndStudioSnapshotTests.swift)）**：将共享包两处「请检查电视网络后重试」修正为「请检查网络连接后重试」；新增 4 组主机回归用例覆盖 CDN HIT 回源超时、已登录 `/v0/me` 超时、写回超时错误透出与跨账号队列隔离、偏好报错透出与中性网络提示，并扩展 macOS 菜单栏状态单测覆盖写回超时与拉取异常。
- 验证结果：
  - 共享包主机单测（`acceptance.py test SYNC-DIAGNOSTICS-FIX-001 --host`）：`DokiAppCore` **233/233**、`DokiCore` **549/549**、`DokiPlayback` **59/59**、`DokiUI` **8/8**，共 **849/849** 全绿。
  - 三端定向构建与单测：`DokiMacTests/DetailAndStudioSnapshotTests/testMacMenuBarExtraLogicAndLightDarkRendering`、`DokiiOSTests/IOSDesignSystemTests`、`DokiTVTests/BangumiAccessTests` + `DokiTVTests/SettingsRedesignModelTests`（**29/29**）全部通过。
  - 真实联网实图验收：`cua-driver` 后台启动真实联网 macOS Debug `Doki.app`，实测点击「服务 → 测试线路」准确识别并展示 `官方直连 · 仅目录缓存可达（206 ms），但 Bangumi 源站请求超时，账号同步暂不可用`，并在「账号」「同步」Tab 展开待同步队列核验真实番名/集号、失败原因、拉取失败提示与「移除」按钮（`.local/artifacts/SYNC-DIAGNOSTICS-FIX-001/screens/05-mac-services-route-tested.png`、`06-mac-account-queue-expanded.png`、`07-mac-sync-queue-expanded.png`）；已按用户授权构建覆盖安装最新 `Personal` 增量 `-O` 包至 `~/Applications/Doki.app`（`94M`）并启动，未重装实体 iPhone / Apple TV。

## 2026-12-23 · MAC-SETTINGS-FIX-001 · macOS 原生设置页 7 Tab 扁平重构、共享表单排版精修与 6 项功能 Bug 修复

- 需求与背景：用户反馈 macOS 设置页「服务与凭据」排版凌乱且存在功能异常（截图实证 `通用` Tab 保持高亮的同时标题栏显示 `服务与凭据` 且工具栏挤入 `<` 返回键，孤立左对齐测试按钮打断分组表单节奏）。
- 核心改动：
  1. **macOS 7 Tab 扁平原生 `Settings` 窗口（[`MacSettingsView.swift`](../../App/macOS/Screens/MacSettingsView.swift)、[`DokiMacApp.swift`](../../App/macOS/DokiMacApp.swift)、[`MacRootView.swift`](../../App/macOS/MacRootView.swift)、[`MacPlayerScreen.swift`](../../App/macOS/Player/MacPlayerScreen.swift)、[`MacMenuBarExtra.swift`](../../App/macOS/MacMenuBarExtra.swift)）**：彻底移除 `Settings { TabView }` 中全部内嵌 `NavigationStack` 与 `.sharedBrowseDestinations`，拆分为 7 个等宽两字平级 Tab（`通用 / 账号 / 服务 / 播放 / 弹幕 / 同步 / 存储`），次级登录/关于/许可改 `.sheet`，播放历史与离线缓存改为激活主窗口跳转；新增 `MacSettingsRouter` 使播放器无源入口直达「播放」Tab、菜单栏同步异常直达「同步」Tab，清理 `MacRootView` 失效双层 `.settings` 栈；窗口升级为 `640–740 × 540+` 可调高度；通用页补回「加载动效」并去除硬编码机型文案。
  2. **共享表单排版重整（[`SharedExtendedSettingsViews.swift`](../../App/AppleShared/Screens/SharedExtendedSettingsViews.swift)、[`SharedProgressSyncSettingsView.swift`](../../App/AppleShared/Screens/SharedProgressSyncSettingsView.swift)）**：新增 `showsNavigationTitle` 避免覆盖 macOS 设置窗标题；将 Bangumi「测试线路」、TMDB/弹弹play「测试连接」与存储缓存「清理」改为状态行右侧内联控件；各服务操作反馈移至所属 Section 内就近显示；macOS 订阅/站点优先级行拆分左侧文案与右侧操作+开关，弹幕与音频增益滑块改为单行右对齐标尺，高级 JSON 导入收入正规 `Section`。
  3. **6 项功能 Bug 修复（[`AppModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift)、[`AppModelUpgrades.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelUpgrades.swift)、[`SettingsFixHostTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/SettingsFixHostTests.swift)）**：① TMDB / 弹弹play「测试连接」检查中补全 `isChecking` 禁用态与进度指示；② 新增 `bangumiRouteRevision` 与可取消测速 `Task`，防切换策略/根域后旧慢响应覆写新状态（补主机单测 `staleBangumiRouteProbeDoesNotOverwriteNewerRoute`）；③ `.onAppear` 自动展开已覆写的 `tmdbRelayHost` 高级区并回填 `dandanID`；④ macOS 弹幕屏蔽关键词与正则规则补齐删除按钮与右键菜单；⑤ 同步页「测试连接」进度与结果就近展示在「服务器操作」区并统一草稿测试说明；⑥ 修正 `video-enhance-skip-unneeded` 标识错挂。
- 验证结果：
  - `DokiAppCore` 主机单测（`acceptance.py test MAC-SETTINGS-FIX-001 --host`）：**229/229** 全绿（含新增竞态回归用例）。
  - macOS 定向编译与离屏快照（`DokiMacTests/BrowseRenderingSnapshotTests`）：**2/2** 通过（覆盖 7 Tab 与 `MacSettingsRouter` 映射及服务折叠/展开快照）。
  - iOS 模拟器编译、单元与 UI 回归：`DokiiOSTests/BrowseModelTests`（**21/21**）、`DokiiOSTests/ShellModelTests`（**1/1**）及 `DokiiOSUITests/BrowseSmokeUITests/testIntegrationSettingsBuiltInServicesAndDisclosure`（深/浅色双态 **1/1**）全部通过。
  - 实图验收：`cua-driver` 后台启动真实联网 macOS Debug `Doki.app`，逐 Tab 实拍并人工审阅 7 个 Tab 浅色与「服务」深色终图（`.local/artifacts/MAC-SETTINGS-FIX-001/screens/`），实网点击验证 Bangumi 路线测速（`内置云端加速 · 360 ms`）、TMDB 鉴权通过（`上次通过于 18:20`）与弹弹play 检查中禁用态；同步审阅 iPhone 17 模拟器深/浅色「服务与凭据」终图。已按用户授权构建覆盖安装最新 `Personal` 增量 `-O` 包至 `~/Applications/Doki.app`（`93M`）并启动；注：`MacPlayerScreen.swift` 仅增加 1 行 `MacSettingsRouter.shared.select(.playback)` 未触及播放内核，未重装实体 iPhone / Apple TV。

## 2026-12-23 · BANGUMI-ROUTE-SIMPLIFY-001 · 彻底移除 Go ECH 与 `agm.lat` 公共镜像，收口为纯 Swift 两档 Bangumi 路线

- 需求与背景：用户反馈切到 ECH 会绕过自建云端加速与自建 VPS 归档源站，要求彻底移除 Go ECH 静态库与 `agm.lat` 公共镜像，并将 Bangumi 网络路线收口为极简两档（云端加速完整 12s 超时 + 故障回退官方 / 仅官方直连）。
- 核心改动（[ADR-301](../architecture/DECISIONS.md)）：
  1. **彻底移除 Go ECH 源码、构建脚本与静态库链接（[`project.yml`](../../project.yml)、[`BangumiArtworkRouting.swift`](../../App/AppleShared/Adapters/BangumiArtworkRouting.swift)）**：删除 `Native/ECH/`、`scripts/build-ech-library.sh`、`App/AppleShared/Adapters/ECHBridge.h`、`App/AppleShared/Adapters/ECHTransport.swift`、`Packages/DokiCore/Tests/DokiCoreTests/ECHRouteTests.swift` 及 `.local/ech/`，移除三端 `Build ECH transport` 脚本、`SWIFT_OBJC_BRIDGING_HEADER` 与 `-lDokiECH` 链接，以纯 Swift `BangumiArtworkRouting` + `URLSessionBangumiTransportFactory` 替代并重新运行 `xcodegen generate`。
  2. **两档纯 Swift 路由与防误冷却加固（[`BangumiRoute.swift`](../../Packages/DokiCore/Sources/DokiCore/BangumiRoute.swift)、[`PlatformEnvironment.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/PlatformEnvironment.swift)、[`AppModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift)、[`AppModelUpgrades.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelUpgrades.swift)、[`DokiBackupService.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/DokiBackupService.swift)）**：`BangumiRouteMode` 收口为 `.cloud` / `.official`，兼容迁移旧配置与备份中的 `auto`/`custom`/`encrypted`/`mirror`；取消并发抢跑与 3s 短探超时，云端加速全程使用 `12s` 超时；在实网自测中额外抓出并修复两处缺陷：① 私有带凭据请求（如 `/v0/me`）上游偶发 502 不再污染公开云端冷却，公开请求连续失败 2 次才触发 60s 冷却回退官方；② `testBangumiRoute()` 测速前重置冷却与熔断并 `bypassCircuit: true`，确保直探首选云端加速。保留 `lain.bangumi.lat`/`lain.agm.lat` 历史图床归一化兼容本地旧缓存；同步修复 [`scripts/tests/test_danmaku_relay.py`](../../scripts/tests/test_danmaku_relay.py) 滞后的 `__doki_cv=3` 缓存键与 `waitUntil` 断言。
  3. **三端设置页与测试同步（[`SharedExtendedSettingsViews.swift`](../../App/AppleShared/Screens/SharedExtendedSettingsViews.swift)、[`BangumiRouteSettingsView.swift`](../../App/tvOS/Screens/Profile/BangumiRouteSettingsView.swift)、[`AboutView.swift`](../../App/tvOS/Screens/Profile/AboutView.swift)、[`CatalogUITests.swift`](../../App/tvOSUITests/CatalogUITests.swift)）**：iOS/macOS 路由策略改为「云端加速 / 官方直连」并移除「故障排查覆盖」Picker；tvOS 路由页收口为两档，诊断页移除「ECH 连接」行；更新三端单测并同步 `scripts/tv-opt-in-tests.txt`、`scripts/acceptance.py`、`scripts/check-docs.py`、`docs/PROJECT_SPEC.md` 与 `docs/SETUP.md`。
- 验证结果：
  - 共享包与脚本全量主机单测（`acceptance.py test BANGUMI-ROUTE-SIMPLIFY-001 --host`）：`DokiCore` **549/549**、`DokiAppCore` **228/228**、`DokiPlayback` **59/59**、`DokiUI` **8/8**、`scripts/tests` **102/102**，共 **946/946** 全绿。
  - 三端纯 Swift 编译与定向回归：`DokiMacTests`（`ShellModelTests` + `BrowseModelTests` + 设置快照）**15/15**、`DokiiOSTests`（`ShellModelTests` + `BrowseModelTests`）**22/22**、`DokiTVTests`（`BangumiAccessTests` + `TVPagesModelTests` + `AppModelTests` 路由/图床用例）**27/27** 全部通过。
  - 界面实图与实网核验：`cua-driver` 后台启动真实联网 macOS Debug `Doki.app`，实看「服务与凭据 → Bangumi 网络路线」收起与展开终图并实点「测试线路」命中 **`内置云端加速 · 227 ms`**（`.local/artifacts/BANGUMI-ROUTE-SIMPLIFY-001/screens/mac-route-live-verified.png` / `mac-route-expanded.png`）；实看 iPhone 17 模拟器设置与 Apple TV 4K 模拟器诊断页终图（确认「资料线路：内置云端加速」且无 ECH 残留行）。已按用户授权构建覆盖安装最新 `Personal` 增量 `-O` 包至 `~/Applications/Doki.app`（去掉 Go 静态库后包体积由 `100M` 降至 `93M`）并启动；未重装实体 iPhone / Apple TV，未执行 Git 提交。

## 2026-12-23 · BANGUMI-RELAY-KV-FIX-001 · 解绑线上 `BGM_CACHE` KV 并修复 Worker L1 SWR KV 写节流失效缺陷

- 需求与背景：用户收到 Cloudflare 配额耗尽邮件。通过 Cloudflare GraphQL 与 KV API 排查确认：Workers 请求量正常（12-22 仅 11,804 / 100,000，0 报错），耗尽的是 **Workers KV 免费版每日 1,000 次写入上限**（12-22 写入 1,784 次，12-23 截至中午又写入 407 次）。根因为三项叠加：① 前批新绑定 `BGM_CACHE` KV 后已上线自建 VPS 归档源站；② 缓存键版本 `v1→v3` 触发全量重写；③ `doki-relay-worker.js` 在 L1 Edge Cache 命中后 `STALE-REVALIDATING` / `x-doki-no-cache` 刷新路径中 `kvEntry` 为 `null`，导致内容哈希与时间间隔节流完全失效，每次 L1 过期均无条件重复 `put`。
- 核心改动（按用户确认采用方案 A）：
  1. **跳过冗余 KV 与修复写节流（[`scripts/cloudflare/doki-relay-worker.js`](../../scripts/cloudflare/doki-relay-worker.js)）**：配置 `BGM_ARCHIVE_ORIGIN` 时直接由自建归档源站承接持久 L2 缓存，跳过 KV 读写；对未配置归档源站但绑定 KV 的场景，在 L1 响应头持久化 `x-doki-body-hash` 与 `x-doki-kv-written-at`（响应客户端前剥离）并通过 `extractKVMetaFromCached` 恢复节流元数据，同时在后台 SWR 刷新分支补齐 `x-doki-partial-images` 守卫。
  2. **线上解绑 KV 并重部署**：从本地 `.local/wrangler-doki-relay.jsonc` 移除 `kv_namespaces` 绑定并经 `wrangler deploy --keep-vars` 重新发布 `doki-relay` Worker（保留全部 Secrets 与环境变量）。
  3. **回归单测（[`scripts/tests/test_tmdb_relay.py`](../../scripts/tests/test_tmdb_relay.py)）**：新增 `test_bangumi_kv_write_throttle_survives_l1_stale_revalidation` 验证 L1 `STALE-REVALIDATING` 与强制刷新在正文未变时不重复写 KV，并扩展归档源站用例断言同时绑定 KV 时读写均为 0。
- 验证结果：
  - Python 单测（`scripts/tests/test_bgm_archive.py` + `scripts/tests/test_tmdb_relay.py`）：**21/21** 全绿。
  - 线上实网核验：Cloudflare Worker settings 确认已无 `kv_namespace` 绑定且全部 Secret 完好；实测线上 Bangumi 详情（`no-cache`）、POST 搜索与 TMDB 配置均返回 HTTP 200（`x-doki-origin-source=live-cache`/`archive`）；已按用户确认删除 `BGM_CACHE` KV 命名空间本体（剩余 KV 命名空间为 0）。

## 2026-12-22 · BANGUMI-ARCHIVE-PERF-001 · 自建 VPS 老番 Archive-First / Top-3000 封面预热与客户端防 ECH 抢占优化

- 需求与背景：用户实测自建 VPS 归档源站已明显提速，进一步提出两个优化诉求：① 压榨剩余延迟空间；② 修复「智能路由」频繁切走并锁死在 ECH 的问题。
- 核心改动（[ADR-300](../architecture/DECISIONS.md)）：
  1. **VPS 老番与人物 Archive-First（[`scripts/bgm-archive/server.py`](../../scripts/bgm-archive/server.py)）**：区分 180 天内新番/当季在播（1.0s 实时快试）与已完结老番及全部厂牌/人物/角色（冷命中直接 `< 5 ms` 读本地 `archive.db` + 后台异步刷 `live_cache`）；`/calendar` 首次超时即熔断 120s 避免重复等待。
  2. **Top 3,000 热门封面永久预热（[`scripts/bgm-archive/warm_images.py`](../../scripts/bgm-archive/warm_images.py)）**：新增低优先级 WAL 预热脚本并挂接至每周三 `doki-bgm-archive-ingest.service` 的 `ExecStartPost`，首轮已在线预热 `5,586` 张 `lain.bgm.tv` 封面/头像（`cache.db` 仅 `4.3 MB`）。
  3. **客户端防 ECH 抢占与设置页直达（[`BangumiRoute.swift`](../../Packages/DokiCore/Sources/DokiCore/BangumiRoute.swift)、[`BangumiRouteTests.swift`](../../Packages/DokiCore/Tests/DokiCoreTests/BangumiRouteTests.swift)、[`SharedExtendedSettingsViews.swift`](../../App/AppleShared/Screens/SharedExtendedSettingsViews.swift)）**：为云端加速/自建主线路引入 `customHedgeDelay = 2.2s` 与 60s 真实故障短冷却 `customSkipUntil`；健康主线路下 ECH 偶发赢下抢跑不再写入 30 分钟 `sticky`；修正 `retryable: false` 的登录 `302` 跳转不触发故障冷却；在设置页主路由策略直接露出「仅优先云端加速」选项。
- 验证结果：
  - Python 单测（`test_bgm_archive.py` + `test_tmdb_relay.py`）：**20/20** 全绿。
  - 共享包全量主机单测（`acceptance.py test BANGUMI-ARCHIVE-PERF-001 --host`）：`DokiCore` **564/564**、`DokiAppCore` **228/228**、`DokiPlayback` **59/59**、`DokiDanmaku` **101/101**、`DokiUI` **8/8**，共 **960/960** 全绿。
  - Mac 定向测试与安装包：`DokiMacTests/BrowseModelTests` 全绿；已按用户授权构建安装最新 `Personal` 增量 `-O` 包至 `~/Applications/Doki.app`（`100M`）并启动；VPS 端实测冷老番详情 `4.0 ms`、分集 `3.3 ms`，热封面全命中。未重装实体 iPhone/Apple TV。
  - **追修封面/头像完整性（上线复测）**：针对老番 `/characters`、`/persons` 及长列表冷命中因 `450 ms` 预算仅补全部分头像/封面且被 Cloudflare 长期缓存的问题，已调整 `/subjects/{id}/(characters|persons)` 走 1.2s 实时快试一次取齐全部头像（超时再退本地 Archive），提升单实体/列表补图预算并将超额 ID 送入后台续收；服务端对残缺补图响应输出 `X-Doki-Partial-Images: 1`，`doki-relay-worker.js` 据此限 30s 短缓存且不写入 KV（同步升缓存键至 `v3`）；`warm_images.py` 扩展 `--all-anime` 按年份批量收割全站动画封面并扩大人物/角色预热各至 1,500（线上已入库 `23,500+` 张仅占 `14.5 MB`，复测《偶像大师》29/29 角色头像、`jeki` 204/204 作品封面、番剧库翻页 24/24 全完整；单测 20/20 全绿）。

## 2026-12-22 · BANGUMI-ARCHIVE-ORIGIN-001 · 自建自建 VPS `bangumi/Archive` SQLite/FTS5 + 持久缓存混合源站部署

- 需求与背景：在完成方案一（ADR-298）并实测确认 Bangumi 官方源站自身在搜索、放送表与部分分集/厂牌接口仍频繁 15s 挂起后，用户授权在自建 ARM64 自建 VPS 上部署「`bangumi/Archive` 本地 SQLite/FTS5 + 无限容量磁盘缓存」兼容 `/v0/*` 源站，并要求零侵入现有服务、优先保障使用体验。
- 核心改动（[ADR-299](../architecture/DECISIONS.md)）：
  1. **归档建库与 Wiki/枚举解析（[`scripts/bgm-archive/wiki_parser.py`](../../scripts/bgm-archive/wiki_parser.py)、[`mappings.py`](../../scripts/bgm-archive/mappings.py)、[`ingest.py`](../../scripts/bgm-archive/ingest.py)）**：纯 Python 3 标准库流式读取官方 `bangumi/Archive` zip（不解压 2 GB 原始 JSONL），自动同步 `bangumi/common` 平台/关联/职员中文映射与 `bgmlist/bangumi-data` 当季在播表，构建只读 SQLite + FTS5 trigram 索引库并原子替换上线。
  2. **混合源站服务端（[`scripts/bgm-archive/server.py`](../../scripts/bgm-archive/server.py)）**：
     - `POST /v0/search/subjects`、`POST /v0/search/persons` 与 `GET /v0/subjects` 目录浏览直走本地 SQLite/FTS5（支持 1–2 字中文短词 `LIKE` 回退及全部 `tag`/`meta_tags`/`air_date`/`rating`/`rating_count`/`sort` 过滤）；
     - 详情、分集、演职员、厂牌/人物、`/calendar` 与 `/p1/*` 走分离式 WAL `cache.db` 无限持久 SWR → 东京 1.5–2.5s 快速直连试探（按桶 2 次失败熔断 120s）→ 瞬时回退本地 Archive + `bgmlist` 合成日历；
     - 内置 `lain.bgm.tv` 图片地址自动收割与 450ms 并发 302 补齐（超预算条目转后台续收）；强制 `X-Doki-Origin-Key` 鉴权（无密钥返 `404`）并硬拒绝所有私密用户路径。
  3. **Cloudflare Worker 智能回源与故障自动回退（[`scripts/cloudflare/doki-relay-worker.js`](../../scripts/cloudflare/doki-relay-worker.js)）**：为无凭据公共 API 请求新增可选 `BGM_ARCHIVE_ORIGIN` + `BGM_ARCHIVE_ORIGIN_KEY` 优先回源（`next.bgm.tv` 自动加 `/next` 前缀），VPS 不可达或重启时自动回退官方 `api.bgm.tv`/`next.bgm.tv`；带认证/会话请求始终直走官方源站。
  4. **新增单测**：[`scripts/tests/test_bgm_archive.py`](../../scripts/tests/test_bgm_archive.py)（8 项：Wiki 解析、YAML 映射、短词/FTS5/过滤/NSFW 搜索、厂牌作品与人物档案、详情/关联/分集/跨媒介演职员、图片收割、熔断器与密钥鉴权）与 [`scripts/tests/test_tmdb_relay.py`](../../scripts/tests/test_tmdb_relay.py)（新增 `test_bangumi_archive_origin_routes_public_falls_back_on_error_and_never_sees_auth`）。
- 线上部署与验证结果：
  - 单测：`python3 -m unittest scripts/tests/test_bgm_archive.py scripts/tests/test_tmdb_relay.py -v` 共 **20/20** 全绿。
  - 自建 VPS 部署（零改动 `既有服务`/`Caddyfile`/`doki-sync`）：已安装沙箱隔离 systemd 服务 `doki-bgm-archive.service`（`MemoryMax=512M`，监听 `127.0.0.1:8791`）与每周三自动更新定时器 `doki-bgm-archive-ingest.timer`（`Nice=15` + `IOSchedulingClass=idle`）；完整索引 `722,714` 条目（`31,656` 动画、`354,557` 分集、`106,480` 人物、`108,560` 角色、`86,361` 条目关联、`1,120,111` 演职关联、`142` 当季在播），`archive.db` 实占 **484 MB**、常驻内存 **66 MB**（剩余磁盘 103 GB / 可用内存 10 GiB）；复用 `cloudflared-doki` 内部路径接入并已部署 `doki-relay` Worker（`BGM_ARCHIVE_ORIGIN_KEY` 存为 Cloudflare Secret）。
  - 端到端实网实测（本机经 `doki-relay`）：厂牌 `48406`（204 部作品）、搜索（`芙莉莲` / 短词 `银魂` / 治愈高分筛选）、分集（28 话）、条目详情、关联（55 条）、7 日放送表、热榜 12 项接口 **100% HTTP 200（零 502、零超时）**；热 HTTP/2 耗时 `260 ms`（详情/分集）–`870 ms`（日历），无密钥直访返回 `404`，原有 `doki-sync` 鉴权正常；三端 App 零代码改动自动受益，未执行 Git 提交。

## 2026-12-22 · BANGUMI-ROUTE-TUNING-001 · Bangumi 加速线路持久化 KV 缓存、搜索/目录熔断隔离与同步重试加固（方案一）

- 需求与背景：用户反馈 Bangumi 再次频繁连接失败（如厂牌页作品列表报错、待同步队列积压且各加速/ECH/镜像线路延迟高），要求先落地「方案一」并吸收主流开源项目“持久化只读缓存 + 本地 Stale-First 减少实时打源站”共识，实测效果后再评估是否进入全站切 TMDB 主浏览的「方案二」。
- 实测根因定位：本机四线对比实测证实 Bangumi 源站自身在 `POST /v0/search/*`（5–15s 超时）与部分写回接口剧烈抖动；叠加 Cloudflare Relay 6s 硬超时误杀与单机房易失缓存、单一全局熔断器（2 次失败拉闸 60–180s 误杀已缓存的厂牌/详情页）、`.auto` 下 ECH 排在 `Official` 后且 `URLSession` 8s 超时打架、幂等写回不可重试及厂牌 `reloadWorks()` 漏传 `force: true`。
- 核心改动（[ADR-298](../architecture/DECISIONS.md)）：
  1. **Cloudflare Relay L1+L2 持久化 KV 缓存与超时修正（[`doki-relay-worker.js`](../../scripts/cloudflare/doki-relay-worker.js)、[`test_tmdb_relay.py`](../../scripts/tests/test_tmdb_relay.py)）**：新增可选 `env.BGM_CACHE` KV 持久层（30 天 TTL、内容哈希节流防写超额、L1 未命中回填与跨 POP `STALE` 兜底）；前台回源超时调至 `12_000 ms`（后台 SWR 保持 `8_000 ms`）；扩展 POST 规范化缓存覆盖 `/v0/search/persons`。
  2. **双桶熔断隔离、ECH 提前抢跑与超时对齐（[`BangumiRoute.swift`](../../Packages/DokiCore/Sources/DokiCore/BangumiRoute.swift)、`Native/ECH/main.go`）**：将 `POST /v0/search/*` 隔离至独立 `.search` 熔断桶防止误杀 `.catalog`；调优默认参数（`circuitFailureThreshold = 3`、`25s→90s`、`hedgeDelay = 0.6s`、`probeTimeout = 3s`、`requestTimeout = 12s`）；配置加速根域且支持 ECH 时按 `Relay → ECH → Official → Mirror` 顺序竞速；对齐 `URLSessionBangumiTransport` 为 `12s`/`20s` 与 Go ECH `ResponseHeaderTimeout = 15s`。
  3. **本地磁盘 Stale-First、幂等写回转移与厂牌重试修复（[`CatalogClient.swift`](../../Packages/DokiCore/Sources/DokiCore/CatalogClient.swift)、[`DirectBangumi.swift`](../../Packages/DokiCore/Sources/DokiCore/DirectBangumi.swift)、[`StudioProfileModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/StudioProfileModel.swift)）**：扩展 `allowsStaleWhileRevalidate` 覆盖 `/v0/persons/`、`/v0/characters/`、`/calendar`、`/p1/trending`、`/p1/subjects/` 与条目演职员/关联；允许 `PATCH`/`PUT` 及受 400/409 保护的集合 `POST` 在可信主站线路（Relay → ECH → Official）间自动转移；修复 `StudioProfileBrowseModel.reloadWorks()` 显式传 `force: true` 并在重试时同步恢复缺失档案。
  4. **新增回归单测**：`test_bangumi_kv_l2_cache_hit_backfill_stale_and_post_persons`、`searchCircuitIsolationPreservesCatalogReads`、`autoCustomECHOrderingAndWriteFailover`、`studioReloadWorksBypassesOpenCircuitAndRecovers`。
- 验证结果：
  - Relay Worker（`scripts/tests/test_tmdb_relay.py`）：**11/11** 全绿；Go ECH（`go test -C Native/ECH ./...`）：通过。
  - 共享包全量主机单测（`acceptance.py test BANGUMI-ROUTE-TUNING-001 --host`）：`DokiCore` **562/562**、`DokiAppCore` **228/228**、`DokiPlayback` **59/59**、`DokiDanmaku` **92/92**、`DokiUI` **8/8**，共 **949/949** 全绿。
  - macOS 定向单测（`scripts/mac-lane.sh --task BANGUMI-ROUTE-TUNING-001 verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`）：**13/13** 全绿。
  - 线上 Relay 部署与真网实测：已创建并绑定远端 KV 命名空间 `BGM_CACHE`，部署 `doki-relay`（`--keep-vars` 保留全部 Secret）；实测 `/v0/subjects/400602`、`/v0/persons/48406`、`/v0/persons/48406/subjects` 全 200（590–936 ms）且 KV 已持久写入；`cua-driver` 后台启动真实联网 Debug `Doki.app` 验证详情页 → 非预置厂牌（Passione 54 部作品）重试穿透恢复与二次切换本地磁盘 SWR 秒开（`.local/artifacts/BANGUMI-ROUTE-TUNING-001/live/09-passione-swr-instant.png`），同时日志如实观测到 Bangumi 源站自身 `POST /v0/search/*` 与部分 `PATCH` 写回仍偶发 12–15s 源站挂起（已验证不会再拖垮厂牌/详情浏览，SyncServer 同步 934 ms 正常）。已按用户确认构建安装 `Personal` 增量 `-O` 包至 `~/Applications/Doki.app`（`100M`）；未重装实体机。

## 2026-12-22 · IOS-ANIMATION-POLISH-001 · iPhone 端首页轮播转场修复与全端动画/滚动精修

- 需求与背景：用户反馈 iPhone 端首页顶部轮播图点击进详情与退出返回动画不丝滑、观感怪异且带抽搐感，要求排查全端其他动画问题并给出方案；经用户确认采用方案 A 并一次性落地方案 1–4。
- 核心改动（[ADR-297](../architecture/DECISIONS.md)）：
  1. **首页顶部轮播图改为标准原生 Push/Pop（[`IOSDiscoverView.swift`](../../App/iOS/Screens/IOSDiscoverView.swift)）**：移除 `IOSHeroArtworkBackground` 的 `.matchedTransitionSource`，点击 Hero 清理对应 `zoomCoordinator` 条目走原生推入/右滑跟手返回；保留 ADR-238 导航栏可见性并叠加 `.toolbarBackground(.hidden, for: .navigationBar)` 防止转场期系统栏背景闪烁；小海报/货架卡片继续保留 `.zoom`。
  2. **主线程同步海报缓存与详情首帧零闪烁（[`IOSDesignTokens.swift`](../../App/iOS/DesignSystem/IOSDesignTokens.swift)、[`IOSDiscoverView.swift`](../../App/iOS/Screens/IOSDiscoverView.swift)、[`IOSSubjectDetailView.swift`](../../App/iOS/Screens/IOSSubjectDetailView.swift)）**：新增 `@MainActor` `IOSHeroPosterCache`（上限 14 张）并在 `IOSHeroArtworkBackground`/`IOSDetailPosterBackdrop` 接入首帧同步命中，消除详情页顶图先空再异步 `0.30s` 二次淡入；同步收窄 `lowerState.showsLowerSections` 动画作用域至下半区独立 `LazyVStack`。
  3. **全端 Zoom 一致性修复与协调器加固（[`IOSComponents.swift`](../../App/iOS/DesignSystem/IOSComponents.swift)、[`IOSDiscoverCurationCards.swift`](../../App/iOS/Screens/IOSDiscoverCurationCards.swift)、[`IOSBroadcastConsoleComponents.swift`](../../App/iOS/Screens/IOSBroadcastConsoleComponents.swift)、[`IOSStudioProfileView.swift`](../../App/iOS/Screens/IOSStudioProfileView.swift)、[`IOSDiscoveryDestinations.swift`](../../App/iOS/Screens/IOSDiscoveryDestinations.swift)）**：`IOSZoomCoordinator` 升级为按 `subjectID` 隔离 + `1.5s` TTL 注册表，`OptionalZoomDestinationModifier` 在 `init` 同步捕获并在 `onAppear` 锁定源 ID；修复 `IOSStudioTimelineRow` 漏挂 `OptionalZoomSourceModifier` 的孤儿 Zoom Bug，统一 `IOSCreditTimelineRow` 海报源与厂牌 `signatureWorkCard` 22pt 整卡 Zoom；放送页 `IOSBroadcastOnAirStage.stageCard` 改为完整 24pt 圆角卡 Zoom，`IOSScheduleCard`/`IOSWishAlertCard`/`IOSBroadcastWeekBoard.weekPosterTile` 角标收进源容器。
  4. **滚动回弹性能与细节动画打磨（[`IOSStudioProfileView.swift`](../../App/iOS/Screens/IOSStudioProfileView.swift)、[`IOSDiscoveryDestinations.swift`](../../App/iOS/Screens/IOSDiscoveryDestinations.swift)、[`IOSBroadcastView.swift`](../../App/iOS/Screens/IOSBroadcastView.swift)、[`IOSBroadcastConsoleComponents.swift`](../../App/iOS/Screens/IOSBroadcastConsoleComponents.swift)）**：厂牌页与人物页下拉拉伸改用纯渲染层 `.visualEffect` + 离散 `Int` 档位 `onScrollGeometryChange` 消除 120Hz 整页重建；优化放送页扇形日期转盘点击收起锚点（`.leading`）与过渡节奏；补齐 3 处简介骨架 `reduceMotion` 守卫。
  5. **回归测试（[`IOSDesignSystemTests.swift`](../../App/iOSTests/IOSDesignSystemTests.swift)、[`BrowseSmokeUITests.swift`](../../App/iOSUITests/BrowseSmokeUITests.swift)）**：新增 `testIOSZoomCoordinatorSupportsPerSubjectRegistrationTTLAndClear` 与 `testIOSHeroPosterCacheSyncLookupAndCapacityEviction`；更新 `testCancelledZoomSwipeBackRestoresDetailNavBar` 同时覆盖首页 Hero 原生 Push/Pop 与 TOP 10 缩放卡片取消侧滑返回（深/浅色双态）。
- 验证结果：
  - `scripts/ios-lane.sh --task IOS-ANIMATION-POLISH-001 verify --skip-opt-in -- -only-testing:DokiiOSTests`：**72/72** 全绿（含 `IOSDesignSystemTests` **26/26**）。
  - `scripts/ios-lane.sh --task IOS-ANIMATION-POLISH-001 verify --skip-opt-in -- -only-testing:DokiiOSUITests/BrowseSmokeUITests/testCancelledZoomSwipeBackRestoresDetailNavBar`：深/浅色双态 **1/1** 全绿。
  - 视觉实看：审阅 12 张深/浅色 UI 回归图（`.local/artifacts/IOS-ANIMATION-POLISH-001/screens/ios-ui/`）与 4 张真实联网终图（`.local/artifacts/IOS-ANIMATION-POLISH-001/screens/ios-live/`：首页 Hero、详情页《葬送的芙莉莲》、浅色放送页、京都动画厂牌页），全部排版清晰、无空白闪帧/残影/导航栏溢出。
  - `acceptance.py check IOS-ANIMATION-POLISH-001`、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`scripts/local-cleanup.sh --check` 全绿；实体 iPhone 未重装，未执行 Git 提交。

## 2026-12-22 · MAC-PLAYER-POLISH-001 · macOS 播放器《影院浮岛 · 零遮字幕版》样式排版美化

- 需求与背景：紧接 `MAC-PLAYER-BUGFIX-001`（已提交推送 `f1a36de`），按用户确认落地 macOS 播放器样式排版美化方案（方案 A：影院浮岛 · 零遮字幕版），解决顶栏与交通灯错位压画面、底部居中弹幕胶囊直接遮挡硬字幕及底栏表面语言割裂问题。
- 核心改动（[ADR-296](../architecture/DECISIONS.md)）：
  1. **统一暗玻浮岛组件（[`MacPlayerChrome.swift`](../../App/macOS/Player/MacPlayerChrome.swift)）**：新增 `MacCinemaGlassGroup`、`MacCinemaGroupDivider`、`MacCinemaIslandButtonStyle`、`MacCinemaIslandMenuLabel`；`macCinemaGlass` 增加顶部至底部微高光渐变内描边；`MacAirPlayRoutePicker` 补齐统一圆形悬停态；`MacCinemaSeekBar` 精修为 `3.5pt→6pt` 细轨与柔和发光；`MacDanmakuInlineCapsule` 适配嵌入右浮岛并支持窄窗折叠文字；新增 `danmakuTopSafeInset(isFullScreen:)`（窗口 28pt / 全屏 0pt）并将窗口 `trafficLightLeadingInset` 调至 88pt。
  2. **顶栏单行共基线、双侧对称浮岛底栏与 4 段缓动 Scrim（[`MacPlayerScreen.swift`](../../App/macOS/Player/MacPlayerScreen.swift)、[`MacPlayerSupportViews.swift`](../../App/macOS/Player/MacPlayerSupportViews.swift)、[`MacPlaybackWaitOverlay.swift`](../../App/macOS/Player/MacPlaybackWaitOverlay.swift)）**：顶栏与等待页右上按钮均收拢为 `32pt` 单行 `.padding(.top, 2)`，严格与系统红黄绿交通灯共水平基线；底栏移除居中弹幕胶囊，改为左右等高 `36pt` 对称玻璃浮岛，正中 100% 留白给硬字幕；分级时间读数（当前 94% 白 / 斜杠 38% / 总时长 58%）；窗口模式弹幕增加 28pt 安全顶距；顶部 88pt / 底部 132pt 改用 4 段平滑黑幕 Scrim；窗口标题 `syncWindowTitle` 同步接入电影副标去重。
  3. **悬浮小窗与回归快照（[`MacFloatingPlayerController.swift`](../../App/macOS/Player/MacFloatingPlayerController.swift)、[`PlayModelTests.swift`](../../App/macOSTests/PlayModelTests.swift)）**：悬浮小窗顶部/底部悬浮条统一升级为 `MacCinemaGlassGroup` 胶囊；新增 `testMacPlayerFloatingIslandHUDRenderSnapshots` 离屏渲染标准 `1160×654`、最小窄窗 `760×460` 与减少透明度 3 组快照。
- 验证结果：
  - `scripts/mac-lane.sh --task MAC-PLAYER-POLISH-001 verify --skip-opt-in -- -only-testing:DokiMacTests/PlayModelTests`：**15/15** 全部通过（含 3 组离屏 HUD 快照）。
  - 真实桌面实播终图验收（`cua-driver` 后台无抢鼠标启动真实联网 Debug `Doki.app`）：从首页继续观看起播《你的名字。》正片（稀饭动漫 Next，`1:33:47` → `1:34:19`，`.local/artifacts/MAC-PLAYER-POLISH-001/live/live-yourname-playing*.png`），实图确认单行顶栏与红黄绿灯绝对共基线、顶部真实弹幕避开标题栏、底部原片硬字幕「哦 在找工作啊」零遮挡、缓冲期暂停图标与紧凑缓冲胶囊正常，首轮巡检同步顺手修正等待页顶栏高度与窗口标题去重并复测全绿。
  - `acceptance.py check MAC-PLAYER-POLISH-001`、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`scripts/local-cleanup.sh --check` 全绿；已按用户确认构建安装 `Personal` 增量 `-O` 包至 `~/Applications/Doki.app` 并交付实看。

## 2026-12-22 · MAC-PLAYER-BUGFIX-001 · macOS 播放器性能、状态机与交互 Bug 审计修复

- 需求与背景：用户附上 macOS 播放器截图，询问排版美化方案并要求检测修复播放器中的 Bug 与逻辑问题。本批先行修复 9 类确认的逻辑/性能/交互缺陷，样式大改方案待用户确认后单批推进。
- 核心改动：
  1. **性能隔离（[`MacPlayerSupportViews.swift`](../../App/macOS/Player/MacPlayerSupportViews.swift)、[`MacPlayerScreen.swift`](../../App/macOS/Player/MacPlayerScreen.swift)）**：新增 `MacExternalSubtitleObserver` 隔离外挂字幕对 `PlaybackClock.currentTime` 的 4Hz 订阅（防止 3655 行播放器根视图每秒全树重绘 4 次），并将 `DanmakuEnergyCurve.compute(...)` 缓存至 `@State` 按时间轴/时长键惰性重算。
  2. **键盘与窗口归属（[`MacPlayerScreen.swift`](../../App/macOS/Player/MacPlayerScreen.swift)）**：`keyMonitor` 增加 `event.window === playerWindow` 与 `!isFloatingMiniPlayer` 校验，消除主窗口/悬浮窗模式下劫持 `Space`/`→`/`V`/`Enter` 问题；监听 `NSWindow.didResignKeyNotification` 与打开抽屉时自动释放长按 2× 快进和 `V` 原画对比。
  3. **播放意图、缓冲与倍速同步（[`MacPlayerChrome.swift`](../../App/macOS/Player/MacPlayerChrome.swift)、[`MacPlayerScreen.swift`](../../App/macOS/Player/MacPlayerScreen.swift)）**：新增 `MacPlayerCinemaLogic.shouldShowPauseControl`（缓冲期 `playWhenReady == true` 显示暂停图标且可直接暂停）与 `shouldForceChromeVisible`（短暂缓冲不再强行弹出顶底完整 HUD 遮挡字幕）；`togglePlayPause` / `applySpeed` / `loadMedia` 统一走 `playerModel.applyPlaybackRate(...)`。
  4. **HUD 悬停、菜单锚点与进度条修正（[`MacPlayerChrome.swift`](../../App/macOS/Player/MacPlayerChrome.swift)、[`MacPlayerScreen.swift`](../../App/macOS/Player/MacPlayerScreen.swift)）**：拆分 `isHoveringTopBar`/`isHoveringBottomBar` 并在开抽屉/离窗时清零防止 HUD 永久不隐藏；`MacNativeMenuAnchor` 增加 `.below`/`.above` 修正非翻转坐标系下菜单遮挡按钮；`MacCinemaSeekBar` 补充 `duration > 0` 守卫、动态气泡半宽夹紧与圆点边界防溢出，并补接 `playerModel.setUserScrubbing` 及全渠道 `skipCoordinator.noteManualSeek`。
  5. **标题与悬浮窗同步（[`MacPlayerChrome.swift`](../../App/macOS/Player/MacPlayerChrome.swift)、[`MacPlayerWindowController.swift`](../../App/macOS/Player/MacPlayerWindowController.swift)、[`MacFloatingPlayerController.swift`](../../App/macOS/Player/MacFloatingPlayerController.swift)）**：剧场版副标去重（`你的名字。` + `正片 · 你的名字` → `正片`）；窗口/悬浮窗标题补传 `isMovie`；退出悬浮窗同步音量/静音状态；悬浮窗按钮改读响应式 `isFloatingMiniPlayer`；退出全屏同步交通灯可见性。
  6. **回归单测（[`PlayModelTests.swift`](../../App/macOSTests/PlayModelTests.swift)）**：补充 `shouldShowPauseControl`、`shouldForceChromeVisible`、`playerSubtitleLine`、`seekBarPreviewCenterX` 与 `seekBarThumbOffsetX` 断言。
- 验证结果：
  - `scripts/mac-lane.sh --task MAC-PLAYER-BUGFIX-001 verify --skip-opt-in -- -only-testing:DokiMacTests/PlayModelTests`：**14/14** 全部通过（含离屏快照与新增回归断言）。
  - `acceptance.py check MAC-PLAYER-BUGFIX-001`、`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`scripts/local-cleanup.sh --check` 全绿；未覆盖安装 `~/Applications/Doki.app`，未执行 Git 提交。

## 2026-12-22 · CATALOG-POLISH-001 · 三端番剧库/片库原骨架零增高视觉精修

- 需求与背景：用户确认保留原版番剧库/片库「标题 → 单行筛选条 → 直达海量海报墙」的高效扫番骨架，在其基础上做克制的视觉去噪、材质精修与零打扰快检优化。
- 核心改动（[ADR-295](../architecture/DECISIONS.md)）：
  1. **共享动态副标（[`CatalogScopeCaption.swift`](../../Packages/DokiCore/Sources/DokiCore/CatalogScopeCaption.swift)、[`CatalogScopeCaptionTests.swift`](../../Packages/DokiCore/Tests/DokiCoreTests/CatalogScopeCaptionTests.swift)）**：按筛选条件与 Bangumi 有界窗口输出单行同行副标（如 `热度排序 · 收录 1,000+ 部`）。
  2. **macOS 洁净海报墙与隐形快检（[`MacCatalogInspector.swift`](../../App/macOS/Screens/MacCatalogInspector.swift)、[`MacCatalogView.swift`](../../App/macOS/Screens/MacCatalogView.swift)）**：移除海报右上黑底评分贴片，图下统一 `★ 评分 · 年份 · 题材` 等宽数字排版 + `0.5pt` 镜面内描边与柔影；筛选条升级为微图标原生栏（自然随页头滚动，避免在透明标题栏下吸顶横切海报）；新增默认隐藏的原生 `.inspector` 快速预览（`Space`/悬停/右键触发）。
  3. **iOS 柔和顶光、液态玻璃筛选条与密度切换（[`IOSCatalogView.swift`](../../App/iOS/Screens/IOSCatalogView.swift)、[`IOSComponents.swift`](../../App/iOS/DesignSystem/IOSComponents.swift)、[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)）**：替换顶部厚重灰蓝底为轻盈径向 `IOSCatalogAmbientWash`；液态玻璃微图标筛选条（`.fixedSize` 防截断，自然随页头滚动）；`IOSCleanPosterCard` 增强 `0.5pt` 内描边、柔影与 `topTrailingBadge`；更多菜单支持 `3 列标准 / 2 列大海报` 切换。
  4. **tvOS 焦点柔和顶光与动态副标（[`CatalogView.swift`](../../App/tvOS/Screens/Catalog/CatalogView.swift)）**：保持原版清爽 6 列墙与点选共享预览，新增随焦点海报微变色的 `TVAmbientHeaderBackdrop`、动态页头副标与遥控器 `Play/Pause` 对焦直播。
- 验证结果：
  - 共享包主机单测（`acceptance.py test CATALOG-POLISH-001 --host`）：`DokiCore` **560/560**（含 `CatalogScopeCaptionTests` 3/3）、`DokiAppCore` **227/227**、`DokiPlayback` **59/59**、`DokiUI` **8/8**，共 **854/854** 全绿。
  - macOS：`DokiMacTests` 单元与 4 组离屏快照全过；经 `cua-driver` 后台截取真实联网 5 列海报墙与 `.inspector` 快速预览，首轮收紧标题顶距（`56→20pt`）后复拍通过并完成 `record-cua` 入账。
  - iOS：`DokiiOSTests` + `BrowseSmokeUITests` **3/3** 全过；首轮实图定位并修复首颗排序胶囊 `↑↓ 热度` 省略截断问题，复拍真网深/浅色实图全项通过。
  - tvOS：`CatalogLibraryModelTests` + `CatalogLibraryUITests` **16/16** 全过；真实联网 Apple TV 4K 深/浅色实图全项通过。已安装至本机 iOS/tvOS 模拟器，未覆盖 `~/Applications/Doki.app`、未重装实体设备、未执行 Git 提交。

## 2026-12-22 · BANGUMI-RESILIENCE-001 · Bangumi 去单点容灾全链路架构（阶段一至三一次性落地）

- 需求与背景：用户指出软件过度依赖 Bangumi，一旦 Bangumi 故障几乎所有功能受影响；要求一次性落地「全局熔断 + 边缘缓存 + 独立放送表 + 主键解耦与 TMDB 全链路兜底 + 片源直搜逃生 + SyncServer 独立追番同步与延迟归并」全套方案并充分测试。
- 核心改动（[ADR-294](../architecture/DECISIONS.md)）：
  1. **阶段一 · 全局熔断、Relay POST 缓存与 `bgmlist` 独立放送表（[`BangumiRoute.swift`](../../Packages/DokiCore/Sources/DokiCore/BangumiRoute.swift)、[`CatalogClient.swift`](../../Packages/DokiCore/Sources/DokiCore/CatalogClient.swift)、[`BgmlistSchedule.swift`](../../Packages/DokiCore/Sources/DokiCore/BgmlistSchedule.swift)、[`doki-relay-worker.js`](../../scripts/cloudflare/doki-relay-worker.js)）**：在 `BangumiRoutePolicy` 内置 `closed`/`open`/`halfOpen` 全局熔断器（连续 2 次全线路失败自动熔断 60s→180s，熔断期公共读 0ms 抛出 `BangumiRouteError.circuitOpen` 跳过网络，支持 `bypassCircuit` 手动探测复位）；`doki-relay-worker.js` 为无凭据 `POST /v0/search/subjects` 计算规范化 JSON SHA-256 合成 GET 键纳入 30 分钟新鲜期 + 7 天 `stale-if-error` SWR 缓存，并放行 TMDB `credits`/`aggregate_credits`；`BgmlistSchedule` 扩展解析完整中/日标题、别名与首播日期，Bangumi `/calendar` 失败或熔断时自动由 `bgmlist` 独立建表。
  2. **阶段二 · 多命名空间一等主键、TMDB 全链路兜底与片源直搜逃生（[`Subject.swift`](../../Packages/DokiCore/Sources/DokiCore/Subject.swift)、[`DirectTMDB.swift`](../../Packages/DokiCore/Sources/DokiCore/DirectTMDB.swift)、[`BangumiResilienceModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/BangumiResilienceModel.swift)、[`CatalogModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/CatalogModel.swift)、[`CatalogLibraryModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/CatalogLibraryModel.swift)、[`EpisodeResilienceModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/EpisodeResilienceModel.swift)、[`AppModelDanmaku.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelDanmaku.swift)、[`AppModelPlayback.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelPlayback.swift)）**：拆出 `Subject.isCatalogSubjectID`（覆盖 `bgm-*`/`tmdb-tv-*`/`tmdb-movie-*`/`direct-*`）、`tmdbIdentity`、`isDirectSourceOnly` 与 `isBangumiBacked`；TMDB 搜索与热门不再因反查不到 `bgmID` 而丢弃条目；`DirectTMDBClient` 新增 `discoverAnime(query:page:)`、直连 `fallbackDetail(mediaType:mediaID:)` 与 `detailSecondaryFallback`；片库筛选与详情/分集/剧照/弹幕/播放全链路兼容 `tmdb-*` 并在熔断时 0ms 直切 TMDB；新增 `searchDirectSources` / `loadDirectSourceEpisodes` / `openDirectSourceSearchResult` 与三端搜索页（[`IOSSearchView.swift`](../../App/iOS/Screens/IOSSearchView.swift)、[`MacSearchView.swift`](../../App/macOS/Screens/MacSearchView.swift)、[`SearchView.swift`](../../App/tvOS/Screens/Search/SearchView.swift)）的「直搜已订阅片源」与熔断态「重试 Bangumi」入口。
  3. **阶段三 · `SyncServer` 独立追番同步、延迟归并与详情二级降级（[`PreferenceSync.swift`](../../Packages/DokiCore/Sources/DokiCore/PreferenceSync.swift)、[`AccountSync.swift`](../../Packages/DokiCore/Sources/DokiCore/AccountSync.swift)、[`PreferenceSyncModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/PreferenceSyncModel.swift)、[`AppModelActions.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelActions.swift)、[`AccountSyncModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AccountSyncModel.swift)、[`SubjectRelatedModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/SubjectRelatedModel.swift)、[`SyncServer/server.py`](../../SyncServer/server.py)）**：`SyncServer` v4 与客户端新增 `collection_state` 与 `watched_episode` 独立跨端同步，Bangumi 远端写回降级为仅对 `isBangumiBacked` 条目异步补写；新增 `reconcileTMDBSubjectToBangumi` 在映射补齐后无缝迁移进度、追番、已看与源绑定；详情页制作公司/演职员/相似推荐在 Bangumi 不可用时自动降级 TMDB。
  4. **新增测试套件**：[`BangumiResilienceCoreTests.swift`](../../Packages/DokiCore/Tests/DokiCoreTests/BangumiResilienceCoreTests.swift)、[`BangumiResilienceModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/BangumiResilienceModelTests.swift)、[`test_tmdb_relay.py`](../../scripts/tests/test_tmdb_relay.py)（POST 规范化缓存与 502 stale-if-error + TMDB credits 路由）与 [`SyncServer/test_server.py`](../../SyncServer/test_server.py)（`collection_state`/`watched_episode` v2 同步）。
- 验证结果：
  - 共享包全量主机单测（`acceptance.py test BANGUMI-RESILIENCE-001 --host`）：`DokiCore` **557/557**、`DokiAppCore` **227/227**、`DokiPlayback` **59/59**、`DokiDanmaku` **91/91**、`DokiUI` **8/8**，共 **942/942** 全部通过。
  - Relay 与 SyncServer：`scripts/tests/test_tmdb_relay.py` **10/10**、`SyncServer/test_server.py` **13/13** 全部通过。
  - 三端编译与定向单测：`DokiMacTests` **60/60**（含离屏快照）、`DokiiOSTests` **70/70**、`DokiTVTests` 定向 7 套件（`BangumiAccessTests`/`CalendarTimesModelTests`/`CatalogLibraryModelTests`/`DanmakuModelTests`/`DiscoveryBrowseTests`/`ProgressSyncAppModelTests`/`TVPagesModelTests`）**71/71** 全绿；注：`DokiTVTests/AppModelTests` 全量中有 4 条旧用例因既有去内置片源与 `DiscoverFreshnessPolicy` 基线前置失败，与本批改动无关。
  - **零缓存冷启 Bangumi 断网实测与缺陷闭环**：在 `AppModel.swift` 新增 `#if DEBUG` 启动参数 `--debug-simulate-bangumi-down`（`DOKI_SIMULATE_BANGUMI_DOWN=1`）注入 `DebugUnavailableBangumiTransport`，对 iPhone 17 模拟器卸载清库后以真实线上 TMDB Relay + `bgmlist.com` 实跑首页/放送/片库/搜索四屏（`.local/artifacts/BANGUMI-RESILIENCE-001/ios-cold-outage-*.png` 与热缓存 `.local/artifacts/BANGUMI-RESILIENCE-001/ios-outage-*.png`）：
    1. 首轮冷启断网实图暴露两处真实 UI 缺陷：① `bgmlist` 冷启建表仅填充剧照/Logo，导致放送时间轴行卡与首页「今日放送时刻」竖版海报全黑占位；② `PublicArtworkMap` 一对多多季映射使冷启 TMDB 搜索对同一作品渲染 2 张完全重复卡片。
    2. 随即新增 `DirectTMDBClient.cardMetadata(mediaType:mediaID:)` 与 `hydrateMissingCardMetadataBatch` / `hydrateMissingCardMetadataFromTMDB` 为缺海报的 `bgmlist` 放送条目按 TMDB 补齐竖版海报、中文简介与评分，并修正 `searchCatalogTMDBFallback` 在冷启无缓存时每条 TMDB 命中仅出主映射防重（保留有缓存时的分季展示），补齐 `coldStartSearchDedupAndBgmlistPosterHydration` 单测并重编清库复拍，四屏终图全部无黑占位、无重复卡、降级提示与「重试 Bangumi」/「片源直搜」渲染完整。
  - 正常网络视觉实看：已实看 iOS（`.local/artifacts/BANGUMI-RESILIENCE-001/ios-search-live.png`）与 tvOS（`.local/artifacts/BANGUMI-RESILIENCE-001/tv-search-live.png`）真实联网搜索页终图及 macOS 离屏渲染快照（`DokiMacTests/BrowseRenderingSnapshotTests`）。
  - 线上部署与实网验证（用户确认）：已将 `doki-relay-worker.js` 部署至 Cloudflare Worker 并验证 `POST /v0/search/subjects` 键序无关规范化边缘缓存（`MISS` → 重排键序 `HIT`，`max-age=1800`）与 TMDB `/3/tv/209867/aggregate_credits`（HTTP 200）；已备份并升级重启自建 `SyncServer`，公网 `/healthz` 返回 HTTP 200（`version=4`）。暂未重装实体设备、未执行 Git 提交。

## 2026-12-21 · TV-BROADCAST-CINEMA-001 · tvOS 放送页重构为《4K 客厅放映大厅》（T1）

- 需求与背景：在完成 iPhone 端 ON-AIR 放映台 + 扇形日期转盘后，用户确认按推荐方案为 tvOS 独立设计适合客厅 3 米 4K 巨幕与 Siri Remote 方向键交互的放送页（不照搬手机端）。
- 核心改动（[ADR-293](../architecture/DECISIONS.md)）：
  1. **4K 客厅焦点舞台与 16:9 宽屏 ON-AIR 卡（[`TVBroadcastCinemaComponents.swift`](../../App/tvOS/Screens/Calendar/TVBroadcastCinemaComponents.swift)）**：新增 `TVBroadcastCinemaLogic`（日间/傍晚/黄金/深夜时段、实时倒计时、最多 8 部 16:9 精选 + 归档去重拆分、`NOW` 分界计算与焦点舞台选中逻辑）；实现 `TVBroadcastCinemaStageHeader`（时段/倒计时徽章、`DokiTitleArtwork` 透明大字标题、评分/话数/题材、2 行中文简介与高对比度播放键提示）与 `TVBroadcastWideCard`（420×312 16:9 宽屏卡，严格复用 `DokiLandscapeArtwork` / `WideArtworkState` 不硬裁竖图，带时刻/状态徽章、在追发光边与焦点视差阴影）。
  2. **全出血 4K 画幕与悬浮光学日期刻带（[`CalendarView.swift`](../../App/tvOS/Screens/Calendar/CalendarView.swift)、[`CalendarDayTile.swift`](../../App/tvOS/Screens/Calendar/CalendarDayTile.swift)）**：保持 `PosterPreviewWall` / `TVContentWall` 公共焦点宿主不变，未开共享预览时底层渲染 `DokiHeroBackdrop(clearHeight: 680)` 并随遥控器焦点实时切镜（下滚自动柔化）；顶部升级为单行悬浮光学玻璃 7/14 日胶囊（`180pt` × 7）+ 高对比度 `TVBroadcastRailActionPill`（「全部/在追」与「7天/14天」）；16:9 横滑带挂接 `TVWallCommand(title: "播放")` 实现 Siri Remote `Play/Pause` 键直接起播；浅色/减少透明度模式补齐日期胶囊、`时间：北京时间`、提示胶囊与 `NOW` 徽章高对比度衬底。
  3. **测试补充（[`CalendarTimesModelTests.swift`](../../App/tvOSTests/CalendarTimesModelTests.swift)）**：新增 `testTVBroadcastCinemaLogicDaypartsCountdownLineupAndStageSelection` 覆盖时段、倒计时、精选/归档去重拆分与焦点同步。
- 验证结果：
  - Apple TV 4K 模拟器（tvOS 27.3）：`DokiTVTests/CalendarTimesModelTests` **3/3**、`DokiTVUITests/CalendarRedesignUITests` **4/4**、`DokiTVUITests/CalendarTimesUITests` **1/1** 共 **8/8** 全绿。
  - 终图实看（`.local/artifacts/TV-BROADCAST-CINEMA-001/shots-live2/` 真实联网深/浅色 4K 终图 + `shots-fixture2/` 夹具深/浅/减少透明/聚焦/空态）：首轮复验定位并修复右侧 `全部/14天` 胶囊裁切、浅色/减少透明度辅助胶囊对比度偏低及重复 `⏯` emoji，二轮复拍 6 组终图全部通过；未提交 Git，未重装实体 Apple TV。

## 2026-12-21 · MAC-BROADCAST-DESK-001 · macOS 放送页重构为《广播导播台》（M1）

- 需求与背景：用户确认按推荐方案将 macOS 放送页重构为充分利用桌面宽屏、指针悬停、全键盘流与原生右侧 Inspector 抽屉的《广播导播台》。
- 核心改动（[ADR-292](../architecture/DECISIONS.md)）：
  1. **导播台纯逻辑与组件（[`MacBroadcastDeskComponents.swift`](../../App/macOS/Screens/MacBroadcastDeskComponents.swift)）**：新增 `MacBroadcastDeskLogic`（日间/傍晚/黄金/深夜时段、`06:00–05:59` 线性 24h 光轨投影、实时倒计时、`UP NEXT` 导播队列排序与 7/14 日一周全景矩阵）；实现 `MacBroadcastControlStrip`（7/14 日游标尺 + 线性刻度悬停交互 24h 光轨与实时 `NOW` 光柱）、`MacBroadcastOnAirStage`（62/38 非对称 16:9 宽银幕 ON-AIR 监视器 + `UP NEXT` 导播队列，`< 860pt` 自动堆叠）、`MacBroadcastDaypartCard`、`MacBroadcastWeekMatrix`（7×时段全景排片矩，展开 Inspector 缩窄时以 `.fixedSize(horizontal: true, vertical: false)` 完整横向滚动）与 `MacBroadcastInspectorPanel`。
  2. **主视图整合与键盘流（[`MacCalendarView.swift`](../../App/macOS/Screens/MacCalendarView.swift)）**：保留全部 `MacCalendarLogic` 既有接口与 `calendar-*` 辅助标识；接入 `MacAmbientHeaderBackdrop` 随当前监视番剧动态取色；工具栏原生 `Picker` 在「时段台」与「一周矩」间切换并挂载原生 `.inspector(isPresented:)` 放送快检抽屉；新增 `←`/`→`、`⌘1-7`、`T`、`Space` 全键盘快捷键，全程受 `.dokiScrollActivity()` 护栏保护。
  3. **测试补充（[`BrowseModelTests.swift`](../../App/macOSTests/BrowseModelTests.swift)、[`BrowseRenderingSnapshotTests.swift`](../../App/macOSTests/BrowseRenderingSnapshotTests.swift)）**：新增 `testMacBroadcastDeskLogicDaypartsHorizonCountdownCueStackAndMatrix`；离线快照扩展为 `light`、`dark`、`compact (960×620)`、`matrix-light` 与 `matrix-dark` 共 5 组。
- 验证结果：
  - 本机 macOS（`arm64`）：`DokiMacTests/BrowseModelTests` + `BrowseRenderingSnapshotTests/testMacCalendarViewRendersLightDarkCompactAndList` **14/14** 全绿。
  - 终图实看（`.local/artifacts/MAC-BROADCAST-DESK-001/shots-live/` `cua-driver` 后台真实联网时段台/一周矩/Inspector 终图 + `shots-offline/` 5 组离线快照）：首轮复验定位并修复 24h 光轨刻度线性对齐、ON-AIR 与队列卡片底部齐平、`+ 追番` 胶囊材质统一、一周矩 7 列对齐、浅色海报描边及展开 Inspector 时矩阵横向滚动裁切，全部修复复测通过；未提交 Git，未覆盖安装 `~/Applications/Doki.app`。

## 2026-12-21 · IOS-BROADCAST-FAN-DIAL-001 · iPhone 放送页精简正文并升级左上角扇形上下滑动日期转盘

- 需求与背景：用户要求在方案 A 基础上移除正文中的「24h 放送光轨」与内联「7 日日期栏」以释放首屏纵向空间，将日期切换收敛至左上角按钮，点击或长按后展开可上下滑动拨转的扇形日期栏。
- 核心改动（[ADR-291](../architecture/DECISIONS.md)）：
  1. **真光学玻璃放射扇形日期转盘（[`IOSBroadcastConsoleComponents.swift`](../../App/iOS/Screens/IOSBroadcastConsoleComponents.swift)）**：在 `IOSBroadcastLogic` 新增 `fanBladeLayout` 与 `snappedFanIndex` 纯逻辑；新增 `IOSBroadcastFanDateDial`，采用真实 `.ultraThinMaterial`/`.regularMaterial` 实时高斯折射裁剪出的纤细半月弧形玻璃底盘（配多段高光棱边、蚀刻刻度与 0° 粉色焦点指针）承载 7 枚倾斜 `.thinMaterial` 折射玻璃扇叶（边缘自然淡隐零裁切、聚焦态高对比内高光胶囊），通过 `highPriorityGesture` 实现 120Hz 1:1 零延迟跟手拖拽（拖拽期零 `AppModel` 重绘、棘轮触感 `.sensoryFeedback(.selection)`，松手瞬时弹性吸附提交，或点选任意扇叶直切收起）；同步为 `IOSBroadcastOnAirStage` 暗底上的 `DokiTitleArtwork` 固定 `.environment(\.colorScheme, .dark)` 修复浅色模式下深色 TitleLogo 衬光不足。
  2. **精简正文与左上角点击/长按入口（[`IOSBroadcastView.swift`](../../App/iOS/Screens/IOSBroadcastView.swift)）**：移除正文 24h 光轨与内联 7 日条，首屏直接在 ON-AIR 焦点舞台下方呈现筛选条与光纤时间轴及 NOW 标；在 `.topBarLeading` 新增单行防折行液态玻璃日期按钮（`calendar-date-trigger`，支持点击与长按 0.25s 展开扇形转盘）。
  3. **测试更新（[`IOSDesignSystemTests.swift`](../../App/iOSTests/IOSDesignSystemTests.swift)、[`BrowseSmokeUITests.swift`](../../App/iOSUITests/BrowseSmokeUITests.swift)）**：补齐扇叶角度/缩放/速度吸附单测；UI 回归校验 `calendar-date-trigger` 打开深/浅色扇形转盘、7 日扇叶选择与返今，以及一周排片星盘切换。
- 验证结果：
  - iPhone 17 模拟器（iOS 27.3）：`DokiiOSTests/IOSDesignSystemTests` **24/24** 与 `DokiiOSUITests/BrowseSmokeUITests/testBroadcastRedesignTimelineGridAndFilter` 全部通过。
  - 终图实看（`.local/artifacts/IOS-BROADCAST-FAN-DIAL-001/live-shots/` 真网深/浅色精简主屏与 `shots2/` 深/浅色展开态扇形转盘）：首轮定位并修复了右上角提示/关闭钮顶撞状态栏及扇叶靠近圆心重叠两处布局问题，复拍确认 7 枚扇叶无重叠放射排布、安全区与对比度全部达标，并已安装启动到本机 iPhone 模拟器；未提交 Git，未重装实体 iPhone。

## 2026-12-21 · IOS-BROADCAST-CONSOLE-001 · iPhone 放送页重构为《ON-AIR 放映频谱台》

- 需求与背景：用户反馈原 iPhone 放送页视觉偏平、类似普通待办列表且网格模式与片库同质化，要求发挥想象力打造独一无二、兼具高超动效与展现力的 iPhone 端放送页方案并落地验证。
- 核心改动（[ADR-290](../architecture/DECISIONS.md)）：
  1. **放送控制台纯逻辑与组件抽离（[`IOSBroadcastConsoleComponents.swift`](../../App/iOS/Screens/IOSBroadcastConsoleComponents.swift)）**：扩展 `IOSBroadcastLogic`（保持全部既有单测签名兼容），新增时段幕章分类（日间档/傍晚档/黄金档/深夜档/时刻待定）、`IOSBroadcastCountdownState` 实时倒计时状态、24h 光轨投影坐标 `IOSBroadcastHorizonNode`、多焦点候选排序 `spotlightCandidates` 与周历密度频谱高度算法；实现 `IOSBroadcastAmbientMesh`（浅/深色自适应 3×3 `MeshGradient` 动态溶色）、`IOSBroadcastOnAirStage`（16:9 `DokiLandscapeArtwork` + 柔焦回退悬浮海报、`DokiTitleArtwork`、`TimelineView` 等宽数字倒计时、已播直达播放/摇铃提醒、`.scrollTransition` 横滑切番）、`IOSBroadcastHorizonScrubber`（可拖拽调频并触发 `.sensoryFeedback(.selection)` 联动滚动）、`IOSBroadcastWeekSpectrumRail`（iOS 26 液态玻璃周历 + 7 日密度微光柱）、`IOSBroadcastNowHorizon`（呼吸玻璃 NOW 时间标）与 `IOSBroadcastWeekBoard`（第二视角「一周排片星盘」，今日优先泳道 + 在追前置 + 玻璃时刻角标）。
  2. **主页面编排与交互升级（[`IOSBroadcastView.swift`](../../App/iOS/Screens/IOSBroadcastView.swift)、[`IOSRootView.swift`](../../App/iOS/IOSRootView.swift)）**：接入 `ScrollViewReader` 实现 24h 光轨与顶栏「此刻」钮联动跳转；在追/临播项升级为溢色特写卡，其余项保持轻量影院行并施加 `.scrollTransition(.interactive)` 呼吸景深；新增「待播」筛选与提醒切换后带「撤销」的液态玻璃 Toast；支持手势横滑切天；在 `#if DEBUG` `IOSDebugLaunch` 补充 `--demo-tab calendar` 便于真网模拟直达核验。
  3. **测试补充（[`IOSDesignSystemTests.swift`](../../App/iOSTests/IOSDesignSystemTests.swift)、[`BrowseSmokeUITests.swift`](../../App/iOSUITests/BrowseSmokeUITests.swift)）**：新增 `testBroadcastConsoleDaypartsCountdownHorizonAndSpectrum` 覆盖时段、倒计时、光轨坐标、焦点排序与密度频谱；`testBroadcastRedesignTimelineGridAndFilter` 增补 ON-AIR 舞台、24h 光轨、滚动时间轴以及浅色 + 减少动态效果与一周排片星盘回归。
- 验证结果：
  - iPhone 17 模拟器（iOS 27.3）：`DokiiOSTests/IOSDesignSystemTests` **24/24** 全部通过；`DokiiOSUITests/BrowseSmokeUITests/testBroadcastRedesignTimelineGridAndFilter`（深色 + 浅色 + 减少动态效果 + 一周排片星盘 + 切天返今）全部通过。
  - 终图实看（`.local/artifacts/IOS-BROADCAST-CONSOLE-001/live-shots/` 真实联网 Bangumi + bgmlist + TMDB 深/浅色实图，以及 `shots3/` 夹具浅/深色与一周排片星盘实图）：首轮实图定位并修复了舞台底图 `.scaledToFill()` 未加几何边界裁切前景文字的 Bug，复拍确认真实 16:9 剧照与透明中文 TitleLogo、24h 光轨、NOW 呼吸标、液态玻璃周历频谱带及浅/深色对比度全部达标；未提交 Git，未重装实体 iPhone。

## 2026-12-21 · IOS-PLAYER-REDESIGN-001 · iPhone 播放器深色液态玻璃 Bug 修复与原版 B 方案细节对齐

- 需求与背景：用户要求保留原版 iPhone B 方案播放器样式与布局（不改造成侧边面板或重排控件位置），只修复真实显示/交互 Bug 并微调不合理对齐。定位到 5 项具体缺陷：浅色系统下独立宿主与菜单未强制暗色导致液态玻璃发白、`IOSPlayerGlassGroup` 容器直接套交互玻璃导致按压/弹菜单变形闪烁、裸 `AVRoutePickerView` 图标粗重不齐、弹幕高能曲线独立成行悬空约 `18pt` 且底栏时间胶囊 `34pt` 与右侧胶囊 `36pt` 不齐、顶栏状态胶囊 `36pt` 与 `40pt` 图标不等高及跳过浮层偏低。
- 核心改动（[ADR-289](../architecture/DECISIONS.md)）：
  1. **深色液态玻璃与胶囊容器修复（[`SharedPlaybackPresentation.swift`](../../App/AppleShared/Screens/SharedPlaybackPresentation.swift)、[`IOSPlayerChrome.swift`](../../App/iOS/Player/IOSPlayerChrome.swift)、[`IOSPlayerScreen.swift`](../../App/iOS/Player/IOSPlayerScreen.swift)）**：为播放器独立 `UIHostingController` 与 `HoldAwareMenuButton` 强制 `overrideUserInterfaceStyle = .dark`，SwiftUI 根视图补充 `.environment(\.colorScheme, .dark)`；`IOSPlayerGlassGroup` 改在 `.background` 绘制非交互暗色液态玻璃胶囊。
  2. **统一 AirPlay 图标与顶栏对齐（[`IOSPlayerChrome.swift`](../../App/iOS/Player/IOSPlayerChrome.swift)、[`IOSPlayerScreen.swift`](../../App/iOS/Player/IOSPlayerScreen.swift)）**：新增 `IOSAirPlayButton`（alpha `0.02` 原生 `AVRoutePickerView` + 按压圆形高亮反馈 + 等字重 `15pt semibold` `airplay.video`）；`IOSPlayerStatusBadge` 高度对齐为 `40pt`；顶栏内嵌图标支持横屏 `40pt` / 竖屏 `38pt`；清理返回按钮多余重复外框。
  3. **贴轨弹幕高能曲线与底栏对齐（[`IOSCinemaSeekBar.swift`](../../App/iOS/Player/IOSCinemaSeekBar.swift)、[`IOSPlayerScreen.swift`](../../App/iOS/Player/IOSPlayerScreen.swift)）**：将 `DanmakuEnergyCurveShape` 移入轨道 `.background(alignment: .top)` 紧贴进度条上沿消除悬空断层；时间胶囊对齐 `36pt` 并加 `.minimumScaleFactor(0.85)`；调整 `IOSSmartSkipFloatingObserver` 的 `bottomOffset` 避免遮挡底栏规格文字。
  4. **横屏右侧悬浮选集抽屉（[`IOSPlayerEpisodesSheet.swift`](../../App/iOS/Player/IOSPlayerEpisodesSheet.swift)、[`IOSPlayerScreen.swift`](../../App/iOS/Player/IOSPlayerScreen.swift)）**：横屏改由 `IOSPlayerEpisodesDrawer` 在右侧悬浮展示深色液态玻璃选集卡片（宽 `312~368pt`、圆角 `24pt`，左侧保留大半正在播放画面，支持点左侧画面或右滑关闭，内置原生排序 `Menu` 与单列剧照行），竖屏继续使用原生半屏 `.sheet(.medium, .large)`。
  5. **测试适配与稳定性微调（[`PlaySmokeUITests.swift`](../../App/iOSUITests/PlaySmokeUITests.swift)）**：更新 `testEpisodeSheetLayoutAndSelection` 校验横屏抽屉靠右不遮画面、点左侧遮罩关闭、竖屏半屏 Sheet 及最大字号模式。
- 验证结果：
  - iPhone 17 模拟器（iOS 27.3）：`DokiiOSTests/PlayModelTests` **8/8**、`DokiiOSUITests/DanmakuSmokeUITests` **2/2**、`DokiiOSUITests/PlaySmokeUITests` 定向核心用例（`testSpeedAndMoreMenusOutlastNormalChromeTimer`、`testSkipIntroZeroHidesEntryAndExactSecondsAreUsed`、`testEpisodeSheetLayoutAndSelection`、`testSideHoldFastForwardAndChromeExclusion`）全部通过。
  - 终图实看（夹具演示流 + 弹幕数据，导出于 `.local/artifacts/IOS-PLAYER-REDESIGN-001/restored-screens/`）：核验系统浅色/深色模式横屏控制栏、竖屏控制栏、原生「更多」与「弹幕」暗玻菜单、横屏右侧悬浮玻璃选集抽屉（`episodes-landscape-fixture.png`）与竖屏半屏 Sheet（`episodes-portrait-fixture.png`），确认全部 Bug 修复与选集不遮画面效果达标；未提交 Git，未重装实体 iPhone。

## 2026-12-21 · SOURCE-AUDIT-FIX-001 · 播放器内片源可用性自动检测全链路 Bug 修复

- 需求与背景：用户反馈播放器内片源可用性自动检测异常。排查发现四类联动根因：1）三端 `*SourceAuditClock` 每集只触发一次，播放中发生 seek/buffering 将 `sourceAuditMayUseNetwork` 置 `false` 后永不再翻回 `true`，导致后台 `scan()` 死锁在 `while !(await permit())` 永久卡在「检测中 / 等待检测」；tvOS 首帧不查缓冲即启扫且打开换源菜单未提权；2）Kazumi 规则未对齐 WebKit 预算与并发度、`checkPendingBatch` 硬编码 6s、`WebKitMediaResolverAdapter.Gate` 不可取消导致排队任务阻塞 `withThrowingTaskGroup` 拖垮全部站点；3）媒体探测超时丢弃已搜作品、`.timedOut` 被锁进 10 分钟终态缓存、首播竞速瞬态失败被 `seedChecksFromEpisodeDiscovery` 永久继承、`stopSourceAudit` 未清空旧集 `episodeSourceChecks`、实播确认前未启动检测导致状态停留 `.ready`；4）iOS/macOS/tvOS 菜单与抽屉关闭时未正确同步归还 `sourceAuditPriorityRequested` 与 `sourceAuditMayUseNetwork`。
- 核心改动：
  1. **WebKit 独立通道、预算与可取消串行锁（[`OnlineSource.swift`](../../Packages/DokiCore/Sources/DokiCore/OnlineSource.swift)、[`OnlinePlaybackCoordinator.swift`](../../Packages/DokiCore/Sources/DokiCore/OnlinePlaybackCoordinator.swift)、[`WebKitSourceSniffer.swift`](../../App/AppleShared/Playback/WebKitSourceSniffer.swift)）**：新增 `OnlineSourceRule.mayUseWebKit` 覆盖显式 `requiresWebKit` 与 Kazumi `useWebview != false`；`scan()` 将纯 HTTP 源（并发 3）与 WebKit 源（串行 1、28s 预算）分通道执行；`candidateResolveBudget` 与 `checkPendingBatch` 统一按 `mayUseWebKit` 给足 16s；外层超时保留已发现的 `matches` 与 `episodes`；`find()` 超时精确归类 `.timedOut`；`WebKitMediaResolverAdapter.Gate` 升级为基于 `withTaskCancellationHandler` 的协作式可取消队列。
  2. **检测状态机与生命周期收口（[`SourceAvailabilityModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/SourceAvailabilityModel.swift)、[`DirectPlaybackModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/DirectPlaybackModel.swift)）**：新增 `syncSourceAuditNetworkAccess`、`releaseSourceAuditPriority` 与精确的 `sourceAuditMatchesEpisode`；`stopSourceAudit` 同步清空 `episodeSourceChecks`；`seedChecksFromEpisodeDiscovery` 跳过首播竞速瞬态失败（`.timedOut`/`.rateLimited`/`.searchFailed`）；打开菜单提权或跨集恢复时自动补测超过 15s 冷却期的 `.timedOut`/`.rateLimited` 站点；`DirectPlaybackOrigin` 新增 `playbackConfirmed` 确保实播确认后正确标为 `.played`。
  3. **三端播放器接入修复（[`IOSPlayerScreen.swift`](../../App/iOS/Player/IOSPlayerScreen.swift)、[`MacPlayerScreen.swift`](../../App/macOS/Player/MacPlayerScreen.swift)、[`MacPlayerSupportViews.swift`](../../App/macOS/Player/MacPlayerSupportViews.swift)、[`PlayerScreen.swift`](../../App/tvOS/Screens/Player/PlayerScreen.swift)）**：三端 `*SourceAuditClock` 改为监听整秒播放进度与前向缓冲变化持续同步网络许可；tvOS 首帧改为按 `sourceAuditNetworkAllowed` 同步、点击「换源」立即提权启扫、修复切源暂停后误置 `sourceAuditPriorityRequested`；三端菜单/抽屉关闭统一调用 `releaseSourceAuditPriority`。
  4. **新增回归测试**：[`SourceAvailabilityTests.swift`](../../Packages/DokiCore/Tests/DokiCoreTests/SourceAvailabilityTests.swift)（Kazumi `mayUseWebKit` 分通道串行不阻塞 HTTP、探测超时保留作品与分集）、[`PlayerRecoveryAuditTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/PlayerRecoveryAuditTests.swift)（缓冲跌落恢复不死锁、`stopSourceAudit` 清理、提权释放与 `.timedOut` 补测、首播瞬态失败不锁定、实播确认 `.played`）、[`PlayModelTests.swift`](../../App/macOSTests/PlayModelTests.swift)（`testWebKitResolverGateHonorsCancellationWhileQueued`）。
- 验证结果：
  - 共享包主机测试：`DokiCore` **553/553**（`runs/host-45d1bb260d4d.json`）、`DokiAppCore` **222/222**（`runs/host-0d4a19b8de68.json`）、`DokiPlayback` **59/59**（`runs/host-77f9f7bc380c.json`）、`DokiUI` **7/7**（`runs/host-2547baed12cb.json`），共 **841/841** 全部通过。
  - 三端编译与定向测试：`DokiMacTests/PlayModelTests` **14/14**（`runs/xctest-b7ea3117ec2b.json`）、`DokiiOSTests/PlayModelTests` **8/8**（`runs/xctest-fafc83e6f448.json`）、`DokiTVTests/PlayerMenuLayoutTests` **13/13**（`runs/xctest-3de0170775a2.json`）全部通过。
  - Mac 真实联网 `cua-driver` 实测（`cua-audit-open-1.png`）：后台启动新版 `Doki.app` 独立实例点播真实番剧第 1 话（`1920×1080` 流畅起播+真实弹幕），起播约 10 秒后打开选源抽屉，后台已自动推进至 **19/20** 站点（**本集可用 7 站**含 `1080P`/`608P` 分辨率、检测中 1 站、待确认 2 站、不可用 10 站、0 站卡死在「等待检测」）；随后在执行二次 Seek 后 `cua-driver` daemon 退出未能采集二阶段截图（Seek/缓冲恢复由主机单测 `syncSourceAuditNetworkAccessRecoversAfterBufferingDropAndStopClearsChecks` 覆盖）。
  - 状态：`implemented_unverified`（主机全量、三端编译/定向单测及 Mac 真实联网起播自动检测已验证；iOS/tvOS 实机与真网长播待后续验收；未提交 Git，未重装实体设备）。

## 2026-12-21 · SOURCE-ECOSYSTEM-COMPAT-001 · 主流番剧源多生态原生兼容（Kazumi XPath + MajoSissi + TVBox/LibreTV MacCMS）

- 需求与背景：用户反馈此前仅兼容 Animeko 与 Doki 格式覆盖面过窄，要求把中文番剧圈常见聚合源全部打通。实测调研社区真实链接发现：`Predidit/KazumiRules` 使用 `index.json` + XPath JSON 规则、`MajoSissi/animeko-source/dist/online.json` 采用 `exportedMediaSourceDataList.mediaSources` 嵌套字典，公开资源站广泛使用 TVBox `sites`（`type: 1`）与 LibreTV `api_site` 格式。
- 核心改动（[ADR-288](../architecture/DECISIONS.md)）：
  1. **原生 `libxml2` Kazumi XPath 引擎（[`KazumiXPathSource.swift`](../../Packages/DokiCore/Sources/DokiCore/KazumiXPathSource.swift)、[`OnlineSource.swift`](../../Packages/DokiCore/Sources/DokiCore/OnlineSource.swift)）**：新增 `kazumi-xpath` v1 解析工厂（`HTML_PARSE_NONET` + Swift 6 严格并发安全释放），支持 GET/POST 搜索、多线路选集、HTML/iframe 直提与 iOS/macOS `WKWebView` 嗅探自动回退。
  2. **Kazumi `index.json` 规则仓自动展开 + `kazumi://` 导入 + MajoSissi / TVBox / LibreTV 解码（[`SourceRuleCatalog.swift`](../../Packages/DokiCore/Sources/DokiCore/SourceRuleCatalog.swift)、[`SourceAvailabilityModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/SourceAvailabilityModel.swift)）**：自动识别 Kazumi `index.json` 并按 4 并发拉取各 `<name>.json` 合并预览；支持 `kazumi://` Base64 单条导入、`MajoSissi` 嵌套解包、TVBox `sites` `type: 1`（自动跳过 `type: 3/4` Android jar 爬虫）及 LibreTV `api_site` 转换；同步更新三端设置文案提示。
- 验证结果：
  - 共享包主机测试：`DokiCore` **551/551**（`runs/host-acd78ff21684.json`）、`DokiAppCore` **220/220**（`runs/host-cdd0b2c28a02.json`）、`DokiPlayback` **59/59**、`DokiUI` **7/7**、`scripts/tests` **89/89** 全部通过。
  - 三端编译验证：macOS、iOS 模拟器与 tvOS 模拟器验证 `libxml2` 链接与全量编译通过；`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check` 通过。

## 2026-12-21 · SOURCE-SUBSCRIPTION-V2-001 · 片源彻底去内置化与 Animeko 兼容多聚合订阅制

- 需求与背景：用户指出原有 20 个片源直接随包内置并外露在源码/安装包中，要求改为像 Animeko 一样的外部聚合链接一键添加模式，同时彻底从主仓库与开源安装包剥离真实站点规则、支持在所有构建档位（`personal` / `friends` / `public`）经私密构建配置可选内嵌一条自己的聚合链接，并兼容网上常见的 Animeko 在线聚合链接（自动跳过 BT/RSS 不整包报错）。
- 核心改动（[ADR-287](../architecture/DECISIONS.md)）：
  1. **剥离内置片源与外部打包工具（[`project.yml`](../../project.yml)、[`scripts/build-source-catalog.py`](../../scripts/build-source-catalog.py)、[`scripts/check-docs.py`](../../scripts/check-docs.py)、[`Sources/OnlineRules/README.md`](../../Sources/OnlineRules/README.md)）**：将原有 20 条站点规则完整导出至 git 忽略的 `.local/exported-sources/doki-sources.json` 与 `.local/exported-sources/rules/`，删除主仓库 `Sources/OnlineRules/*.json`、`Candidates/` 与 `App/SharedResources/maintained-sources.json`，移除 `project.yml` 三端构建期自动生成步骤并重生成工程；`check-docs.py` 新增门禁阻止真实规则再次入库。
  2. **多订阅模型与 Animeko 宽容解码器（[`SourceRuleCatalog.swift`](../../Packages/DokiCore/Sources/DokiCore/SourceRuleCatalog.swift)、[`OnlineSource.swift`](../../Packages/DokiCore/Sources/DokiCore/OnlineSource.swift)、[`SourceAvailabilityModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/SourceAvailabilityModel.swift)）**：新增 `SourceSubscription` 多订阅列表（增删/开关/重命名/刷新/离线缓存/失败保留旧缓存）；`SourceRuleCatalog.decodeSubscription` 统一支持 Doki `rules`、Animeko `mediaSources`/`configs`/`sources`、顶层 `id` → `stableID`、字符串 `"t0"`~`"t4"` 优先级与苹果 CMS 接口，自动跳过 BT/RSS/Emby/Jellyfin 等非在线源及暂未适配项并输出精确 `skippedSummary`；`SourceSubscriptionURL` 放行 `?raw=1` 等正常参数同时拦截 HTTP、账密及令牌类参数。
  3. **全档位默认聚合链接注入 + 深链 + 跨端同步（[`BuiltInConfig.swift`](../../Packages/DokiCore/Sources/DokiCore/BuiltInConfig.swift)、[`scripts/embed-build-config.py`](../../scripts/embed-build-config.py)、[`TopShelfSnapshot.swift`](../../Packages/DokiCore/Sources/DokiCore/TopShelfSnapshot.swift)、[`PreferenceSync.swift`](../../Packages/DokiCore/Sources/DokiCore/PreferenceSync.swift)、[`PreferenceSyncModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/PreferenceSyncModel.swift)、[`DokiBackupService.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/DokiBackupService.swift)、[`SyncServer/server.py`](../../SyncServer/server.py)）**：`DokiBuiltInConfig` 支持在 `personal`/`friends`/`public` 全部档位注入 `defaultSourceSubscriptionURL`/`defaultSourceSubscriptionName`（用户删除后记住不强行恢复并提供一键还原）；新增 `doki://subscribe?url=...&name=...` 预览确认深链；`SyncServer` v4 与本地备份新增 `source_subscription` 类型同步。
  4. **三端原生 UI 与零源空态引导（[`SharedExtendedSettingsViews.swift`](../../App/AppleShared/Screens/SharedExtendedSettingsViews.swift)、[`SharedSessionShell.swift`](../../App/AppleShared/Screens/SharedSessionShell.swift)、[`SourceSettingsView.swift`](../../App/tvOS/Screens/Profile/SourceSettingsView.swift)、[`DokiTVApp.swift`](../../App/tvOS/DokiTVApp.swift)、[`DirectSourceSelectionView.swift`](../../App/tvOS/Screens/Profile/DirectSourceSelectionView.swift)、[`IOSPlaybackWaitOverlay.swift`](../../App/iOS/Player/IOSPlaybackWaitOverlay.swift)、[`MacPlaybackWaitOverlay.swift`](../../App/macOS/Player/MacPlaybackWaitOverlay.swift)）**：三端播放源设置页升级为多订阅管理与预览确认添加流（iOS/macOS 支持剪贴板 HTTPS 链接一键识别粘贴）；零片源起播展示明确空态与「前往添加片源订阅」直达按钮。
- 验证结果：
  - 脚本与服务端：`scripts/tests/test_embed_build_config.py` **6/6**、`SyncServer/test_server.py` **12/12** 全部通过。
  - 共享包主机测试：`DokiCore` **550/550**（`runs/host-90ea32fb3acf.json`）、`DokiAppCore` **219/219**（`runs/host-a25ea4810e76.json`）、`DokiPlayback` **59/59**（`runs/host-a0ff4fc8d99a.json`）、`DokiUI` **7/7**（`runs/host-0c08686bf00d.json`）、`scripts/tests` **89/89**（`runs/host-29e84cd299f7.json`）。
  - 三端编译、定向测试与包体检查：`DokiMacTests/PlayModelTests + ShellModelTests` **13/13** + 视觉快照（`runs/xctest-c20a6402fad1.json`、`runs/xctest-4f286aec6be7.json`）；`DokiiOSTests/PlayModelTests + ShellModelTests` **8/8** + 视觉快照（`runs/xctest-f9fc063f225b.json`、`runs/xctest-565a03bf63ad.json`）；`DokiTVTests/AppModelTests + PlayerPerformanceTests` **4/4** + 视觉快照（`runs/xctest-883d9c49fa8d.json`、`runs/xctest-264ecaf165be.json`）；验证三端编译出的 `.app` 均含 **0** 份内置 `maintained-sources.json`。
  - 视觉实看：导出并实看 macOS（浅色空态 / 深色多订阅 / 导入弹窗）、iPhone `402×874`（浅色空态 / 深色多订阅，实看发现窄屏跳过提示截断后已改为独立换行并复拍核验）与 Apple TV `1920×1080`（深色多订阅管理页）终图（夹具合成渲染数据）；未提交 Git，未重装实体设备。

## 2026-12-21 · BANGUMI-ECH-FIX-001 · Bangumi ECH 加密直连全链路修复与 HTTP/2 传输升级

- 需求与背景：用户反馈 Bangumi 网络路线的 ECH 加密直连疑似存在 Bug，要求全面排查并给出方案后全套（A+B+C+D）实施。经逐层代码审查与实网探测定位到四类核心问题：Go 层拒绝账号写操作与剥离登录 Cookie 导致严格 ECH / 粘性 ECH 追番写回与登录必挂；严格 ECH 对历史镜像图床 URL 静默泄露到明文 `URLSession` 且自动模式存在双层竞速与图片篡改全局 API 粘性路线；Go 层强制 HTTP/1.1 + 4 连接阻塞、串行死试 4 IP、60s 硬退避自锁、吞错误码与依赖外部 GitHub 仓库；Swift 桥接无界阻塞全局队列且测速 UA 不规范。
- 核心改动（[ADR-286](../architecture/DECISIONS.md)）：
  1. **Go ECH 传输层升级（`Native/ECH/main.go`、`Native/ECH/main_test.go`、`Native/ECH/README.md`）**：白名单精确放行官方收藏写操作（`POST/PATCH/PUT /v0/users/-/collections/*`）与网页登录（`POST bgm.tv/FollowTheRabbit`、`POST next.bgm.tv/demo/access-tokens`），仅对 `bgm.tv`/`next.bgm.tv` 保留 `Cookie`/`Set-Cookie` 并全局剥离 `Accept-Encoding`；启用 TLS 1.3 ECH + HTTP/2（`h2`）多路复用与 `MaxConnsPerHost: 16`；内置 10 个跨网段 Cloudflare Anycast IPv4 + DoH `ipv4hint` 动态补充并移除第三方 GitHub 依赖；实现健康 IP 优选、失败 IP 冷却与每批 3 IP 并发竞速拨号；DoH 缓存钳位 5–30 分钟、短指数退避（5s/15s/30s）、`ECHRejectionError` 即时刷新 DoH、精确错误码透传并导出 `DokiECHReset()`。
  2. **图片 ECH 隔离与防串线（[`BangumiRoute.swift`](../../Packages/DokiCore/Sources/DokiCore/BangumiRoute.swift)、[`ArtworkLoader.swift`](../../Packages/DokiUI/Sources/DokiUI/ArtworkLoader.swift)、[`ArtworkView.swift`](../../Packages/DokiUI/Sources/DokiUI/ArtworkView.swift)、`ECHTransport.swift`）**：单线路严格模式（`.encrypted`/`.official`）下 `alternateImageURL` 恒为 `nil` 并由 `strictPrimaryImageRouting` 阻止历史镜像原 URL 进入候选列表；新增 `DirectECHImageTransport` 直调 `NativeECHTransport.send` 消除双层竞速与 API sticky 串线，并在自动/自建模式下提供 `lain.bgm-tv.ech.invalid` 候选兜底。
  3. **Swift 桥接与设置收口（`ECHBridge.h`、`ECHTransport.swift`、[`PlatformEnvironment.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/PlatformEnvironment.swift)、[`AppModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift)、[`AppModelUpgrades.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelUpgrades.swift)、[`PhoneMacPlatformSupport.swift`](../../App/AppleShared/Adapters/PhoneMacPlatformSupport.swift)、[`TVPlatformEnvironment.swift`](../../App/tvOS/Adapters/TVPlatformEnvironment.swift)）**：`ECHRequestLimiter`（并发上限 16）+ 专用并发队列执行 CGo；精确中文错误提示；切换路由与 `testBangumiRoute()` 自动重置传输退避/连接池及 `ArtworkLoader.hostPreference`，测速改用 `DokiClientIdentity.catalogUserAgent`。
  4. **路由稳定性与重试加固（[`BangumiRoute.swift`](../../Packages/DokiCore/Sources/DokiCore/BangumiRoute.swift)、[`CatalogClient.swift`](../../Packages/DokiCore/Sources/DokiCore/CatalogClient.swift)、[`CatalogPeople.swift`](../../Packages/DokiCore/Sources/DokiCore/CatalogPeople.swift)、[`StudioProfileModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/StudioProfileModel.swift)、[`CreditDetailModel.swift`](../../Packages/DokiAppCore/Sources/DokiAppCore/CreditDetailModel.swift)、[`SharedExtendedSettingsViews.swift`](../../App/AppleShared/Screens/SharedExtendedSettingsViews.swift)）**：内置公共镜像由 301 跳转的 `bangumi.lat` 更新为 `agm.lat`（保留 `lain.bangumi.lat` 历史缓存兼容）；`sendHedged` 全部并发候选统一使用完整 `requestTimeout`（`10s`，顺序 `probeTimeout` 放宽至 `4s`），避免大响应（如芳文社 346 KB 作品集）被 3s 提前砍断；`429` 纳入换线重试；`personWorks`/`characterActors` 补全 `force`，厂牌页出错后点「重试」自动 `force: true` 穿透 `ResourceCache` 30 秒负缓存。
  5. **新增回归测试**：`Native/ECH/main_test.go`、`ECHRouteTests.swift`、[`BangumiRouteTests.swift`](../../Packages/DokiCore/Tests/DokiCoreTests/BangumiRouteTests.swift)（429 换线与 hedged 完整超时）、[`ArtworkRoutingTests.swift`](../../Packages/DokiUI/Tests/DokiUITests/ArtworkRoutingTests.swift)、[`SettingsFixHostTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/SettingsFixHostTests.swift) 与 [`StudioProfileModelTests.swift`](../../Packages/DokiAppCore/Tests/DokiAppCoreTests/StudioProfileModelTests.swift)（芳文社 429 后立即重试穿透负缓存）。
- 验证结果：
  - Go 侧：`go -C Native/ECH test -race -v ./...` 全部通过，`DOKI_LIVE_ECH=1 go -C Native/ECH test -race -v -run TestLiveECH ./...` 实网通过（subject / 封面图 / POST 搜索 / `bgm.tv/login`）。
  - 共享包主机测试：`DokiCore` **548/548**（`runs/host-ad93e23e09a2.json`）、`DokiAppCore` **217/217**（`runs/host-d948d217cbe0.json`）、`DokiPlayback` **59/59**（`runs/host-33ef5bf460af.json`）、`DokiUI` **7/7**（`runs/host-a8ba5e4ab667.json`）。
  - 三端编译与定向测试（含增量重编三端 `libDokiECH.a`）：Mac `DokiMacTests/ShellModelTests` 通过、iOS `DokiiOSTests/ShellModelTests` 通过（`runs/xctest-1863c984af06.json`）、tvOS `DokiTVTests/DirectTVIntegrationTests/testDirectModeIgnoresLegacyHubAndDoesNotUseFixtureForRealEpisode` 通过（`runs/xctest-47ef34b1f34e.json`）。
  - 实网严格 ECH 端到端集成测试：tvOS 模拟器 `DokiTVTests/DirectTVIntegrationTests/testLiveHomepageNetworkDiagnosis` **1/1** 通过（`runs/xctest-19632c97764e.json`，日历 7 天、热门 16 部、全部发现页货架均 200，并发响应 ~185–285 ms，`echAccepted=12`）。
  - 收口门禁：`check-docs.py`、`sync-opt-in-tests.py --check`、`git diff --check`、`local-cleanup.sh --check` 全部通过；`acceptance.py check BANGUMI-ECH-FIX-001` 全部必需项与三端/四包/实网测试均已通过，仅因一次将 `go test` 误传入 `--kind unittest` 解析器遗留 `runs/host-c0b08d929dfe.log` 报错（后续同命令以 `--kind command` 通过，见 `runs/host-274f4bf2cf68.json`）；未提交 Git，未重装实体设备。
