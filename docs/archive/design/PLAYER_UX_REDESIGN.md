# 播放器 UI/UX 重设计提案（PLAYER-UX-001）

> 状态：**P0/P1 已实装**。本文仍是设计说明，不替代 [PROJECT_SPEC](../../PROJECT_SPEC.md)。2026-11-06 已按本方案完成播放器 P0：移除常驻 HUD、作品 Logo 标题卡、8 个自定义项 + 系统音轨、剧集菜单、信息/说明 sheet、画面/速度动作、准备态隐藏传输栏（后续 PLAYER-INFO-002 已删除说明页；PLAYER-INFO-003 把本集卡片改为玻璃胶囊视觉、简介展开与默认焦点；PLAYER-INFO-004 曾试做播放器底部自定义浮层，用户 2026-11-07 要求回退，当前仍为 PLAYER-INFO-003 的 AVKit Info 面板方案）。P1 的下一集/选集原地快速路径、>12 集原生列表 sheet 与“失败后留在播放器手动换源”已完成；自动源列表、真实源/4K/PiP/VoiceOver 仍待续。前面设计图仍是示意，文末附实装截图与验证边界。

## 2026-11-07 · PLAYER-UI-006 重做准备/失败/结束面板

用户指出“准备播放”超时卡片（深色 24 圆角、橙色三角、30pt 粗圆体、深色胶囊按钮）和当前播放器卡片不是一套。重做：

- 共用 820 宽玻璃卡片：`.thinMaterial` + 10% 白 + 24% 白细边、30pt 圆角、40 padding，左对齐。
- 阶段小字 15、标题 34 semibold、说明 22（64% 白）；操作整行按钮 24 medium，静止 8% 白、聚焦白底黑字、14pt 圆角。
- 失败标题从阶段名改为“无法播放”，阶段名降为小字；去掉橙色三角、粗圆体和深色告警卡。
- 结束、准备中与“换源”提示统一为玻璃语言；准备中是同材质小卡。
- **真实模拟器画面**：
  - ![失败面板：玻璃卡片 + 整行重试按钮](assets/player-ux/31-implemented-failure-overlay.jpg)
- **验证**：`NativePlayerControlsUITests` 22/22 + `CatalogUITests/testFailedPlayerFocusesRetryAction` 1/1 = 23/23；失败面板用 DEBUG `--demo-force-failure` 固定复现，真实失败仍显示同类面板。

## 2026-11-07 · PLAYER-INFO-005 修复（上键关闭后再下键，卡片不再升到中间）

用户准确复现：下键打开（底部预览）→ 上键关闭 → 再下键，系统打开的是**整页 Info**，整组内容被垂直居中，卡片升到屏幕中间。

- **原因**：第一次下键是底部预览；上键关闭后 Info tab 仍处于选中/整页状态，第二次下键进入整页 Info（AVKit 宿主布局）。应用内容无法把整页压到底部：把宿主 preferredContentSize 撑高到 800 后，整页卡片仍居中，反而把“本集”tab 推到顶部。
- **修复**：`PlayerEpisodeInfoPanelHost` 覆写 `viewDidLayoutSubviews`，把卡片视图固定在父视图底部 56pt；`viewDidDisappear` 时清空 `customInfoViewControllers` 并在 0.35s 后重建“本集”tab（播放信息 sheet 清空时用 `suppressInfoRebuild` 跳过）。第二次下键重新走底部预览布局。
- **回归**：`testPlayerInfoReopenKeepsCardAtBottom` 精确执行 下→上→下，比较两次“从头播放”按钮的 Y，要求差值 ≤20；截图 29（第一次）/30（第二次）。
- **验证**：`NativePlayerControlsUITests` 21/21（305.4s）；19–22 截图更新为宿主沉底版本。
- **真实模拟器画面**：
  - ![第一次下键打开](assets/player-ux/29-implemented-reopen-first-open.jpg)
  - ![上键关闭后再下键，位置与第一次一致](assets/player-ux/30-implemented-reopen-second-open.jpg)

## 2026-11-07 · PLAYER-INFO-004 试验（底部自定义浮层，已回退）

> **已回退**：用户看到实际效果后要求改回；当前恢复 PLAYER-INFO-003 的 AVKit Info 面板、Down 打开、8 个工具项。以下保留为被否决的试验记录。

用户实测：连续按两次方向下键、第二次把焦点移到下方「下一集」时，AVKit Info 面板会把整组内容滚动居中，卡片升到屏幕中间；按钮还误做成常亮白底。用户选择 **B：播放器底部自定义浮层**（A 是把 Info 宿主撑满，会把“本集”tab 推到屏幕顶部）。

- **入口**：移除 `customInfoViewControllers` 的“本集”Info tab；工具栏新增「本集」（`rectangle.stack`），保留「播放信息」；8 个自定义项 + 系统音轨 = 9。
- **呈现**：`UIHostingController<PlayerEpisodeInfoOverlay>` 以 `.overFullScreen` 透明模态呈现；1600×300 卡片固定底部 56pt，视频透出，玻璃材质不变；默认焦点「从头播放」，下→下一集、左→简介、Select 展开、Menu 关闭；不再受 Info 面板滚动影响。
- **播放信息**：保留工具栏「播放信息」；剧集菜单不再重复。
- **按钮**：两个操作按钮平时磨砂半透明，聚焦才白底黑字；简介为轻量文字链。
- **真实模拟器画面**：
  - ![底部固定卡片，默认焦点在从头播放](assets/player-ux/24-implemented-bottom-card.jpg)
  - ![简介展开态](assets/player-ux/25-implemented-bottom-card-expanded.jpg)
  - ![减少透明度](assets/player-ux/26-implemented-bottom-card-reduce-transparency.jpg)
  - ![最后一集只留主按钮](assets/player-ux/27-implemented-bottom-card-last-episode.jpg)
  - ![9 个工具项（8 自定义 + 音轨）](assets/player-ux/28-implemented-toolbar-nine.jpg)
- **验证**：`NativePlayerControlsUITests` 20/20（319.7s）通过；含本集入口、默认焦点、下/左/Select 路径、Menu 关闭、最后一集、减少透明度和播放信息。自造 fixture/本地样片；真实源、完整集、4K、PiP/AirPlay/VoiceOver、实体机未验。

## 2026-11-06 · PLAYER-INFO-003 修订（覆盖 PLAYER-INFO-002 的本集卡片视觉）

用户反馈：本集卡片是深色实心大板，和播放器“本集”tab 的玻璃胶囊不是同一套样式；和图二的 B 站横向资料卡也不一致；右侧“从头播放/下一集”一大一小、下一集还塞副标题；简介只截三行且无法展开。本版只改卡片内容，AVKit 的 Info tab/面板材质/焦点/Menu 宿主不变。

- **卡片**：1600×300，图二式大圆角（半径 60pt），`.thinMaterial` + 14% 白叠加 + 1px 24% 白细边，和现有 `GlassCard`/`GlassActionButtonStyle` 同一套玻璃语言；不再用固定深灰实心填充。
- **布局**：左侧 330×186 16:9 剧照；中部作品名 31pt / 集数 16pt / 简介 16pt（行距 5、宽 800）/ 年份·时长 13pt；右侧 272×58 两个等宽等高胶囊，12pt 间距、垂直居中；静止为磨砂半透明白，聚焦才转白底黑字（图二那颗白按钮是聚焦态）；“简介”是底部右侧的轻量文字链，聚焦时才变成白色胶囊。
- **无下一集**：`canNext` 为 false 时不再渲染禁用的“下一集”按钮；单片/电影（`totalEpisodes` ≤ 1）只留“从头播放”并垂直居中，多集剧最后一集在按钮下加一行 13pt 的“已是最后一集”说明（不可聚焦）。
- **卡片位置**：卡片内容由 AVKit Info 面板宿主定位；模拟器里在底部，部分 tvOS/Info 全页模式会把整组垂直居中。应用内未强制定位（试过把宿主加高到 800 下推，结果把“本集”tab 推到屏幕顶部、卡片并未下移，已回退）；若要固定底部，需要改成自定义底部浮层并重做焦点/Menu。
- **简介可展开**：简介按钮以“简介⌄/收起⌃”在 2 行与 5 行之间切换；展开后追加“作品简介”段落（作品简介与分集简介不同时）。
- **默认焦点**：用 `.defaultFocus` 把首次进入的焦点放在“从头播放”，避免落在简介链接；方向下键进入面板后：下→下一集，左→简介，Select→展开，Menu→返回播放。
- **真实模拟器画面**：
  - ![本集玻璃卡片，默认焦点在从头播放](assets/player-ux/19-implemented-info-v3.jpg)
  - ![简介展开为 5 行并显示作品简介](assets/player-ux/20-implemented-info-v3-expanded.jpg)
  - ![减少透明度下的本集卡片](assets/player-ux/21-implemented-info-v3-reduce-transparency.jpg)
  - ![最后一集：隐藏“下一集”，只留“从头播放”并说明已是最后一集](assets/player-ux/22-implemented-info-v3-last-episode.jpg)
- **验证**：`NativePlayerControlsUITests` 20/20（286.4s）通过；新增 `testPlayerInfoPanelReduceTransparency`、`testPlayerInfoPanelLastEpisodeHidesNextAction`；本集用例断言默认焦点、下/左/Select 路径、展开后“收起”、最后一集隐藏下一集、Menu 返回。自造 fixture/本地样片；长标题/长简介、真实源/完整集/4K/PiP/AirPlay/VoiceOver/实体机未验。

## 2026-11-06 · PLAYER-INFO-002 修订（覆盖本文旧工具项/说明页）

用户给出 Bilibili 式横向资料卡参考并要求按该风格重做；首版原生 List/Form 被否决后，改为横向卡片。当前实装以本节和 [PROJECT_SPEC](../../PROJECT_SPEC.md#ui) 为准；下文 9 个圆钮、操作说明和旧 880×760 Form 保留为设计历史。

- **删除操作说明**：`PlayerHelpSheet`、`showPlayerHelp`、`onHelp` 与 transport bar“操作说明”圆钮全部移除；播放器工具项变为 7 个自定义项 + 系统音轨 = 8 项。
- **按下键“本集”面板**：使用 `AVPlayerViewController.customInfoViewControllers` + `UIHostingController`，内容为横向资料卡：16:9 剧照、作品名、集数、简介、“从头播放”“下一集”两个原生 `Button`。Info 面板的 tab、材质、焦点和 Menu 由 AVKit 宿主负责；不使用 `externalMetadata`/`infoViewActions`（模拟器方向下键无法打开内建 Info tab），也不新增自绘全屏控制栏。
- **播放信息**：保留 i 圆钮，改为 1500×360 横向卡片：左侧剧照、中部作品/集数/线路/弹幕/速度/画面、右侧大号时间/总时长/前方缓冲；固定列宽 + 单行截断，长集名不越出卡片。旧版 Form 的只读行不可聚焦且固定宽度导致底部被裁、长文本越界；新版不使用 Form/List 行。
- **叠层处理**：独立播放信息 sheet 打开时把 `customInfoViewControllers` 清空，关闭后恢复，避免“本集”tab 和 Form sheet 同时出现。
- **真实模拟器画面**：
  - ![按下键“本集”面板](assets/player-ux/17-implemented-down-info.jpg)
  - ![播放信息原生 Form](assets/player-ux/16-implemented-info-v2.jpg)
  - ![8 个工具项，无操作说明](assets/player-ux/18-implemented-toolbar-eight.jpg)
- **验证**：`NativePlayerControlsUITests` 全套（含新增按下键、Menu 返回、下一集动作、无自动弹面板）见 WORK_LOG；自造 fixture/本地样片，真实源/完整集/真机未验。方向键在模拟器 XCUIRemote 下能打开本集面板；真实遥控下滑与内建 Info 面板路径仍需补验。

日期：2026-11-05
范围：tvOS 播放器，AVKit 公开控制层
输入：用户提供的当前播放器截图（《学生会也有洞！》第 1 话）

## 0. 先给结论

| 决定 | 做法 | 解决的问题 |
|---|---|---|
| 工具栏 | **8 个自定义圆钮 + 系统音轨，共 9 个；取消“更多”**。3 个菜单是弹幕、换源、剧集；5 个直接动作是下一集、画面、播放速度、播放信息、操作说明 | 用户要“每个功能都单独出现”；实测 9 个圆钮可在 tvOS 27 同排显示，不需要 More 聚合 |
| 标题 | **A+：A 的“播放时干净”骨架 + 特殊作品 Logo 卡**。用 `DokiTitleArtwork`/`titleLogoURL` 显示真实番剧 Logo，下面接一行普通纯文字集数行；开场/切集/暂停出现，播放 4.5 秒后消失 | 标题不再是五行 HUD，也不是普通文字；有作品辨识度，且不常驻遮挡画面 |
| 状态 | 准备中不给暂停；换源、下一集留在播放器内完成；失败/结束用原生 alert/sheet | 修掉状态与控制不一致、切源/下一集退出播放器的问题 |

一句话：**标题用作品 Logo 做“专属标题”，工具栏把 8 个功能全部摊开，不再藏 More；播放时画面仍然干净。**

## 1. 现状诊断

![现状诊断：8 处问题](assets/player-ux/01-current-audit.png)

### 1.1 截图里直接可见的 8 个问题

1. **标题区 5 行堆叠**：`DOKI · 正在播放` 13pt、标题 40pt、集数 21pt、来源 15pt、时钟 15pt，4 种字号挤在左上；长标题被 `lineLimit(1)` + `minimumScaleFactor` 压小，字号不稳定。
2. **时钟/状态与系统栏重复**：左上 `00:00 / 23:40 · 正在准备视频` 和底部系统时间表达同一件事；亮天空背景下白字 50% 透明度几乎不可读。
3. **来源行与“换源”菜单重复**：天线图标容易被读成投屏；来源名在菜单里已经有，HUD 里再占一行只增加噪声。
4. **右上角“弹幕已加载”游离**：离弹幕按钮很远，只判断时间轴是否存在，不反映“显示中/已关闭/待匹配/加载失败”。
5. **工具区只有 4 个圆钮**：弹幕、换源、下一集、系统音轨。没有选集、播放信息、画面比例、操作说明；部分系统能力藏在信息面板里，不易发现。
6. **1px 进度线压在烧录广告字上**：已播/缓冲/可拖动区域难分辨；细线在亮色、花字背景上对比度不足。
7. **“正在准备视频”时仍显示暂停键**：控件状态与播放状态不一致；此时按暂停没有意义。
8. **底部 UI 与广告、系统栏争抢**：烧录广告不可控，但自绘标题/状态与系统栏之间没有明确安全区；底部内容容易互相盖住。

### 1.2 代码与交互层确认的问题

| 问题 | 位置/现象 | 影响 |
|---|---|---|
| 下一集退出播放器 | `PlayerScreen.playNext` 设置 `pendingSourceSelection` 后 `close()` | 用户点“下一集”先回到准备页，画面中断，像换了一个页面 |
| 失败恢复退出播放器 | `PlayerScreen.switchAfterFailure` 调用 `recoverDirectPlayback` 后 `close()` | 失败浮层上的“尝试其他线路”把播放器关掉，丢失当前画面和上下文 |
| 准备中仍可暂停 | `showsPlaybackControls` 只在 ended/failed 时为 false，`.preparing` 仍为 true | 系统栏显示暂停键，状态不真实 |
| 来源状态塞进标题栈 | `sourceMenu.status` 以 22pt 白字显示在左上，例如“请在换源菜单中确认作品” | 标题块被临时状态撑高、挤乱；状态应该在换源菜单或 toast 里 |
| 弹幕状态不完整 | `danmakuStatus` 只看 `timeline(for:) != nil` | 已关闭/未匹配/加载失败仍可能显示“已加载”；右上角状态与按钮脱节 |
| 时间在准备阶段就显示 | HUD 用 `displayTime(currentTime)/displayTime(duration)`，`duration` 来自 `durationHint` | 和系统时间重复；准备阶段的 00:00 没有信息价值 |
| 菜单打开时状态不刷新 | `transportBarCustomMenuItems` 通过 revision 重建；已展开的菜单不会实时刷新 | 改完设置需要重新打开才看到新状态；需要明确 toast 或关闭重开 |
| 菜单嵌套限制 | AVKit 头文件写明 `transportBarCustomMenuItems` 只支持 UIMenu/UIAction，且 nested UIMenu 不受支持；当前弹幕菜单的一层嵌套在 tvOS 27 实测可用 | 新方案不能再加深层级；一层是上限，升级系统有回归风险 |
| 底部不能加自绘压黑 | `playerScrims` 在 AVKit 视图之上；再加底部渐变会把系统栏一起压暗 | 底部对比度必须交给系统材质，不能在 ZStack 里补一条“黑条” |

### 1.3 根因

- **两个控制面**：左上自绘 HUD 负责“信息”，底部 AVKit 负责“操作”；信息不可点、操作又太少，用户自然觉得“工具栏不够”。
- **标题是常驻层**：常驻在视频上就一定会遇到亮场、花字、烧录广告；靠加大字号/加阴影只能缓解，不能稳定。
- **功能按“按钮”而不是按“任务”组织**：弹幕、换源、下一集各占一个圆钮，但选集、速度、画面、信息没有位置；用户明确要求不再用 More 聚合。
- **状态没有单一事实源**：HUD、系统栏、菜单各说一套；准备/暂停/失败/切源没有统一的转场规则。

## 2. 设计原则

1. **一个控制面**：播放/进度/时间/音轨/字幕/画中画归 AVKit；应用提供 8 个自定义项，但不新增第二条自绘控制栏。
2. **一个信息面**：同一时刻只出现一个标题。特殊 Logo 卡显示时关闭系统标题视图，避免上下两套。
3. **全部摊开，但按任务排序**：弹幕、换源、剧集、下一集、画面、速度、信息、说明。9 个是当前上限，不再加 More。
4. **画面优先**：播放中尽量干净；Logo 卡只在开场/切集/暂停出现，播放后自动消失。
5. **状态真实**：没有准备好就不给暂停；没有下一集就禁用“下一集”并提示，而不是让按钮消失。
6. **遥控器优先**：9 个圆钮按频率排序；每个聚焦时有明确标题；层级不超过两层。

## 3. 工具栏：9 个独立圆钮，取消“更多”

![工具栏重构：9 个独立圆钮](assets/player-ux/08-toolbar-map-nine.png)

### 3.1 先看实测容量

2026-11-05 在 tvOS 27.0 1080p 模拟器做了 DEBUG spike：在现有 3 个自定义项基础上加 5 个占位项，共 **8 个自定义项 + 系统音轨 = 9 个圆钮**，同排全部显示，没有溢出或折叠。`NativePlayerControlsUITests/testNativePlayerExposesCircularActionsAboveProgress` 1 项通过（6.629 秒），截图见 `assets/player-ux/09-spike-nine.jpg`（临时 spike 证据已按 3GB 预算清理）；spike 代码已还原，未保留产品改动。

![spike：9 个圆钮同排显示](assets/player-ux/09-spike-nine.jpg)

> 上图是 DEBUG 占位图标，不是最终设计；它证明容量，不证明最终图标/标题/焦点/回调。

### 3.2 最终 9 个圆钮

| # | 圆钮 | 类型 | 首屏/行为 | 备注 |
|---|---|---|---|---|
| 1 | 弹幕 | 菜单 | 显示/关闭；字号、透明度、速度、密度、区域、模式、描边、字重、彩色；偏移；匹配 | 现有菜单保留；状态进菜单标题 |
| 2 | 换源 | 菜单 | 当前线路 + 分辨率；本集可用/检测中/不可用；作品→线路→集数；重新检测 | 现有菜单保留；失败保留原视频 |
| 3 | 剧集 | 菜单 | 下一集、上一集、当前集勾选；≤12 集直接列出，>12 集原生 sheet | 下一集在菜单首行也保留 |
| 4 | 下一集 | 直接动作 | 一键下一集；没有下一集时禁用并 toast“已是最后一集” | 与剧集首行重复是刻意的快捷方式 |
| 5 | 画面 | 直接动作 | 适应/填充切换；图标反映当前状态；toast 确认 | 修改 `videoGravity`，不做假预设 |
| 6 | 播放速度 | 菜单 | 0.5×、0.75×、1×、1.25×、1.5×、2×；勾选当前 | 隐藏系统重复速度项（`speeds = []`） |
| 7 | 播放信息 | 直接动作 | 原生只读 sheet：线路、分辨率、缓冲、弹幕状态、会话 | 不伪造码率/画质 |
| 8 | 操作说明 | 直接动作 | 原生 sheet：遥控器按键/手势/返回规则 | 不是自绘帮助卡 |
| 9 | 音轨/字幕 | 系统 | 由 AVKit 提供；没有媒体选择组时不显示 | 不重复做一套 |

### 3.3 为什么是 9 个，为什么没有 More

- **用户明确要求全部单独出现**：More 会把“画面/信息/说明/速度”再次藏起来；9 个圆钮实测能同排显示，就按直接入口做。
- **9 个是当前上限建议**：再追加功能会挤压焦点路径和图标辨识度。未来要加，优先合并低频率项（例如“信息”和“说明”合并成一个说明页），而不是恢复 More，也不新增第二条自绘栏。
- **顺序按任务**：内容（弹幕/换源/剧集/下一集）→ 播放（画面/速度）→ 信息（信息/说明）→ 系统（音轨）。
- **下一集保留一键**：虽然剧集菜单首行也有下一集，但“下一集”是高频动作，保留独立圆钮；没有下一集时禁用，不消失。
- **速度自己管**：系统 `speeds` 默认会提供一套速度 UI，和自定义速度菜单重复；本方案将 `speeds` 设为空数组隐藏系统速度，只保留一个自定义菜单。
- **系统能力不重复**：音轨/字幕、播放/暂停、进度、时间、画中画仍归 AVKit；不加音量（电视/遥控器管）、不加全屏（tvOS 始终全屏）、不伪造画质选择。

### 3.4 每个按钮的内容边界

- **弹幕**：现有 `PlayerDanmakuMenu` 已覆盖启用、字号、不透明度、速度、密度、区域、模式、描边、字重、彩色、偏移、匹配；本方案只把状态收进菜单标题，不改匹配逻辑。
- **换源**：现有 `PlayerSourceMenu` 保留；菜单标题显示当前线路和分辨率，状态从 HUD 移到这里/toast。
- **剧集**：新增 `PlayerEpisodeMenu`；≤12 集用 UIMenu，>12 集用原生 `List` sheet（已实装，demo 24 集验证）。
- **画面**：两项直接切换；不做“拉伸/裁剪/16:9/4:3”等未验证预设。
- **播放速度**：自定义 `UIMenu`；设置 `speeds = []` 隐藏系统速度，避免两个入口。
- **播放信息/操作说明**：原生只读 sheet；不是自绘大卡，不阻塞播放。
- **音轨/字幕**：系统菜单；没有轨道时不显示，不伪造。

## 4. 标题：A 的骨架 + 特殊作品 Logo 卡

### 4.1 核心做法

![A+：特殊作品 Logo 标题卡](assets/player-ux/07-special-title.png)

- 使用 `DokiTitleArtwork(subject:)` 或 `subject.titleLogoURL` 显示**真实番剧 Logo**（透明 PNG），而不是普通文字标题；本例使用《学生会也有洞！》的中文 Logo。Logo 仅作设计示意，版权归原权利人；实际显示走 `DokiTitleArtwork` 的缓存与失败回退。
- Logo 位于左上安全区 + 56pt，宽约画面的 15–16%（1920 宽约 290–310pt），高度按 Logo 宽高比；不拉伸、不裁切。Logo 只是标题标记，不再做满屏大字。
- Logo 下面只接一行**普通纯文字**：`第 N 话 · 集标题`，20–21pt medium，白色 80%，可带轻阴影；不加粉色竖条、徽标、装饰线或第二行。只显示主标题，完整集标题进系统标题视图/剧集菜单。
- 显示时机：播放开始 4.5 秒、切集 4.5 秒、暂停时保持；恢复播放 2 秒后淡出。播放中其余时间画面干净。
- 系统标题视图：**默认关闭**（`transportBarIncludesTitleView = false`），避免 Logo 卡和底部文字标题同时出现；`externalMetadata` 仍然写入，供系统信息面板/无障碍使用。
- 背景：左上 0.55–0.65 的柔性渐变，Logo 加 black 0.45/blur 10/y 5 的投影，集数行加 black 0.55/blur 5 的文字阴影。
- 动效：Logo 0.98→1.0 轻微放大 + 淡入，集数行上移 4pt；减少动态效果时只做透明度。
- 无 Logo 时：用同一版式的**文字锁排**——36–40pt semibold 标题 + 同一行纯文字集数；不回到旧的五行 HUD，也不加装饰。

### 4.2 为什么不是纯系统标题

纯系统标题视图（`externalMetadata` + `transportBarIncludesTitleView`）最原生，但只有文字，没有番剧 Logo 的辨识度；用户明确要“特殊的标题”。因此保留 A 的“播放时干净、标题不常驻”骨架，把标题内容替换成作品 Logo 卡。若某个作品没有 Logo，或产品更偏好纯系统标题，可切到 A0：系统标题视图 + 无 Logo 卡；两者不要同时开。

### 4.3 字号、间距与对比度

| 元素 | 规格 | 备注 |
|---|---|---|
| 作品 Logo | 宽 15–16% 画面，宽高比保持 | 透明 PNG；无 Logo 用文字锁排 |
| 集数行 | `第 N 话 · 集标题` 20–21pt medium，白色 80% | 纯文字，一行；无竖条/徽标/装饰 |
| 集标题截断 | 一行尾部截断 | 完整标题进系统标题视图/菜单 |
| 左上边距 | 安全区 + 56pt 水平、44pt 垂直 | 沿用现有 safe area |
| 最大宽度 | 56% 画面（1920 宽约 1075pt） | 给右侧画面/焦点留空间 |
| 顶部渐变 | 0.55–0.65 → 0，约 420pt | 亮场可读；不压住系统栏 |
| Logo 投影 | black 0.45，blur 10，y 5 | 透明 Logo 与亮背景分离 |
| 集数行阴影 | black 0.55，blur 5，y 1 | 只用于文字 |

> 本文图片按 1656×930 输出，tvOS 实际以 pt 为准；图中字号只表达层级，不当作逐像素规格。

### 4.4 集标题格式化规则

1. 若集标题本身以 `第 N 话` 开头，去掉重复前缀，避免“第 1 话 · 第 1 话”。
2. 含 ` / ` 的多段标题：主行显示第一段，完整字符串写入系统标题视图/剧集菜单；不把两段都塞进 Logo 卡。
3. 空标题只显示“第 N 话”；不要用作品名顶替。
4. 季/Part 标只在数据里已有 `seasonBadge` 时显示，不推断。
5. 任何情况下不使用低于 0.85 的 `minimumScaleFactor`；优先一行 + 尾部截断。

## 5. 状态与转场

### 5.1 状态表

| 状态 | 画面 | 控件 | 文案/反馈 |
|---|---|---|---|
| 准备中 | 保留当前帧或黑场；系统加载指示 | 传输栏隐藏/禁用；返回可取消 | “正在准备视频…”；8 秒后追加“仍在准备，可返回换源” |
| 缓冲中 | 保留当前帧；系统加载指示 | 播放/暂停可用；换源可用 | 3 秒后轻提示“缓冲中…”；不弹大卡 |
| 播放中 | 干净画面；Logo 卡 4.5 秒后消失 | 系统栏自动隐藏；9 个圆钮 | 无持久状态文字 |
| 暂停 | 系统栏 + Logo 卡（若开启） | 全部可用 | Logo 卡保持；系统标题视图关闭，避免重复 |
| 拖动/seek | 系统预览帧、时间 | 系统 | 不叠自绘时间 |
| 切换线路 | 保留原画面；轻提示 | 换源菜单暂时收起 | “正在切换线路…”→“已切换 · 1080P”或“切换失败，已保留当前播放” |
| 下一集 | 保留原画面；原生 sheet/overlay | 剧集菜单 + 下一集圆钮 | “正在准备下一集…”；失败保留当前集并可重试 |
| 播完 | 系统结束态或简单原生浮层 | 下一集/重播/返回 | 不再用自绘黑色大卡 |
| 失败 | 失败帧或黑场；原生 alert/sheet | 重试/换源/返回 | 具体阶段与原因；保留原视频，不假装可播 |
| 弹幕加载/失败 | 视频不受影响 | 弹幕菜单 | 菜单状态 + 3 秒 toast；失败不阻塞视频 |
| AirPlay/画中画 | 系统接管 | 系统 | 隐藏 Logo 卡/弹幕；不承诺弹幕随行 |

### 5.2 换源、下一集、失败恢复：都留在播放器里

**换源**

> 下一集/选集已做快速路径：demo 直接换本地样片；真实源优先用该集的当前线路映射、精确绑定或手动记忆在播放器内解析，无可用记忆才回退准备页。换源失败恢复仍走准备页，以下“失败恢复”是待续目标。

1. 用户在“换源”菜单选线路。
2. 菜单收起，保留当前视频；显示轻量“正在切换线路…”（可取消）。
3. 解析成功后在同一 `AVPlayerViewController` 里替换 `AVPlayerItem`；默认从头，只有确认时间轴一致才沿用进度。
4. 解析失败保留原视频，toast 说明原因，菜单里可重试。
5. 常规换源路径已经保留播放器；需要修的是失败恢复路径（当前会 `close()`）。两条路径统一为“保留画面 + 原生换源菜单/sheet”。

**下一集**

1. “下一集”圆钮始终存在；没有下一集时禁用并 toast“已是最后一集”。“剧集”菜单首行同样显示下一集。
2. 选择后保留当前画面，原生 sheet/overlay 显示“正在准备下一集…”，可取消。
3. 成功后原地换集；失败保留当前集，提示可换源或重试。
4. 结尾 30 秒可用 `contextualActions` 出现“下一集”原生按钮（P1，可选），不替换常驻圆钮。

**失败恢复**

1. 失败浮层保留“重试/换源重试/返回”；不再调用 `close()`。
2. “换源重试”隐藏失败浮层、显示系统传输栏和“请用底部换源选择新的线路”提示；用户在原生换源菜单中选择新线，成功后原地加载，失败留在播放器可再试。
3. 这是手动换源恢复，不是自动弹出源列表；自动推荐列表仍未做。重试同线一次，再失败才建议换源；不在失败页伪造进度/时长。

### 5.3 弹幕与来源状态：从 HUD 移到菜单/toast

- 弹幕菜单标题：`弹幕 · 显示中` / `弹幕 · 已关闭` / `弹幕 · 待匹配` / `弹幕 · 加载失败`。
- 菜单 subtitle：`已加载 2,268 条 · 匹配：学生会也有洞！第 1 话`。
- 图标：开启用 `text.bubble.fill`，关闭用 `text.bubble`；加载完成 toast“弹幕 2,268 条已加载”，失败 toast“弹幕不可用，视频继续”。
- 来源菜单标题：`换源 · 肌咲动漫 1080P`；subtitle：`本集可用 6 · 检测中 2 · 不可用 2`。
- 查询中只在菜单里放禁用行“正在查询所选片源…”，不再用左上 22pt 大字。
- 所有 toast 3 秒自动消失，不抢焦点，不阻塞遥控器。

## 6. Bug 清单与修复优先级

| ID | 现象 | 根因/位置 | 修复 | 优先级 |
|---|---|---|---|---|
| B1 | 标题区多行、亮场不可读 | `PlayerScreen.chrome` 常驻 HUD | A+ Logo 卡；删时钟/来源/右上状态 | P0 |
| B2 | 准备中显示暂停 | `showsPlaybackControls` 在 `.preparing` 为 true | 首次呈现/可播放前隐藏传输栏，显示系统加载 | P0 |
| B3 | 来源状态撑乱标题 | `sourceMenu.status` 22pt 进 HUD | 移到换源菜单/toast | P0 |
| B4 | 右上“弹幕已加载”不反映开关 | `danmakuStatus` 只看 timeline | 菜单状态 + 图标 fill + toast | P1 |
| B5 | 下一集退出播放器 | `playNext` 后 `close()` | 已做快速路径：demo/当前线路映射/精确绑定/手动记忆原地换集；无记忆回退准备页 | P1（部分完成） |
| B6 | 失败恢复退出播放器 | `switchAfterFailure` 后 `close()` | 已改为隐藏浮层、显示传输栏和换源提示；用户在换源菜单手动选线；自动源列表未做 | P1（部分完成） |
| B7 | 集标题重复/斜杠 | `第 N 话 · episodeTitle` 直接拼接 | 去重前缀、拆 ` / `、最多一行 | P1 |
| B8 | 菜单打开时状态不刷新 | AVKit 菜单对象在打开时快照 | 状态变更后关闭重开；toast 补充反馈 | P1 |
| B9 | 没有下一集时按钮消失 | `onNext` 仅在存在时添加 | 下一集圆钮常驻，禁用 + toast；剧集菜单保留禁用行 | P1 |
| B10 | 结束/失败是自绘黑卡 | `endedOverlay`/`failureOverlay` | 原生 alert/sheet 或系统结束态 | P2 |
| B11 | 底部自绘压黑会盖系统栏 | `playerScrims` 在 AVKit 之上 | 不在底部加自绘渐变；交给系统材质 | P0 约束 |
| B12 | 截图中弹幕圆钮呈实心白，疑似默认焦点不在播放/暂停 | AVKit 焦点策略（待复现） | 验证默认焦点；必要时调整顺序，优先播放/暂停 | P1 待验 |
| B13 | 自定义菜单/图标的 VoiceOver 标签需逐项核对 | UIMenu/UIAction 标题是否完整（待验） | 每个菜单设 title；图标同时有文字标签 | P1 待验 |
| B14 | 9 个圆钮在小屏/长文语言下可能挤压 | 当前只在 1080p 中文环境实测 | 最终集合在 1080p/4K、浅/深色、减少透明度下复验；挤压时合并低频率项 | P1 待验 |
| B15 | Logo 卡与系统标题视图可能重复 | 两套标题同时开启 | 默认关闭 `transportBarIncludesTitleView`；只保留一个标题面 | P0 待验 |

## 7. 无障碍、性能与边界

- **对比度**：Logo 卡在纯白/亮天空帧上仍需可读；目标白字对背景 ≥ 4.5:1。用渐变 + 投影，不用半透明白字硬压。
- **VoiceOver**：Logo 卡合并朗读“作品名，第 N 话，集标题，正在播放/已暂停”；Logo 图 decorative；9 个圆钮每个都有完整 `UIMenu.title`/`UIAction.title`。
- **减少动态效果/透明度**：只做淡入淡出；减少透明度时用实色深底，不依赖模糊。
- **安全区**：自定义浮层使用 `AVPlayerViewController.unobscuredContentGuide`，不进入系统栏固定区域；Logo 卡与弹幕顶部安全区二选一，不能同时压住。
- **性能**：9 个菜单项只在 revision/状态变化时重建，不随时钟每秒刷新；Logo 每个 item/作品加载一次并缓存；toast 单状态，不新增视频层。
- **明确不做**：BT/PT、转码、ASS 烧录、私有 AVPlayer header、WebView 模拟网页源；不加音量/全屏假按钮；不在播放器里塞完整设置表单。
- **平台边界**：本提案按当前 tvOS/AVKit 实现。若目标是 Web/桌面自绘播放器，自绘进度栏可行，但那是另一个平台，不在本仓库首版范围。

## 8. 实施计划

### 8.1 阶段

| 阶段 | 内容 | 产出 | 预估 |
|---|---|---|---|
| 0. 能力验证 | 已完成：9 圆钮容量 spike；Logo 卡、系统标题关闭、`speeds=[]`、9 项焦点与信息/说明 sheet 已在模拟器实际看过 | 截图、焦点路径、spike 证据 | 已完成 |
| 1. P0 | 已完成（2026-11-06）：去 HUD 时钟/来源/右上状态；A+ Logo 卡；准备态控件；9 个圆钮与 5 个动作；剧集菜单；信息/说明 sheet；标题格式化 | 实装截图 + 11 项 UI 测试通过 | 已完成 |
| 2. P1 | 部分完成：下一集/选集原地快速路径、>12 集原生列表 sheet、失败后留在播放器手动换源；自动源列表、菜单状态刷新、默认焦点、VoiceOver 仍待 | 转场与状态回归 | 待续 |
| 3. P2 | 结尾 `contextualActions` 下一集；章节/OP-ED 标记（有可靠数据再做）；结束/失败原生呈现 | 可选增强 | 按数据决定 |

### 8.2 文件与 API

| 改动 | 文件 | 关键 API |
|---|---|---|
| 删除常驻 HUD，添加 Logo 卡/失败/结束浮层 | [PlayerScreen.swift](../../../App/tvOS/Screens/Player/PlayerScreen.swift) | SwiftUI overlay、`showsPlaybackControls`、`onExitCommand` |
| Logo 卡 | 新文件 `PlayerTitleCard.swift` | `DokiTitleArtwork`、`titleLogoURL`、`titleLogoAspect` |
| 9 个圆钮与动作 | 新文件 `PlayerToolbarActions.swift` | `transportBarCustomMenuItems`、`UIMenu`/`UIAction` |
| 系统标题/速度 | `PlayerViewControllerRepresentable` | `transportBarIncludesTitleView`、`speeds = []`、`externalMetadata` |
| 播放项元数据 | [PlayerViewModel.swift](../../../Packages/DokiAppCore/Sources/DokiAppCore/PlayerViewModel.swift) | `AVPlayerItem.externalMetadata`、`replaceCurrentItem` |
| 剧集菜单 | 新文件 `PlayerEpisodeMenu.swift` | `UIMenu`/`UIAction`、原生 sheet |
| 换源状态/标题 | [PlayerSourceMenu.swift](../../../App/tvOS/Screens/Player/PlayerSourceMenu.swift) | `UIMenu.title`、`UIAction.subtitle` |
| 弹幕状态/图标 | [PlayerDanmakuMenu.swift](../../../App/tvOS/Screens/Player/PlayerDanmakuMenu.swift) | `UIMenu.title`、`UIAction.state` |
| 测试 | [NativePlayerControlsUITests.swift](../../../App/tvOSUITests/NativePlayerControlsUITests.swift) | 9 个 cell、动作顺序、准备态、Logo 卡、亮场截图、VoiceOver |

### 8.3 验收矩阵（实施时执行）

- **画面**：1920×1080、tvOS 27 模拟器；亮天空/纯白帧、暗帧、长标题、无 Logo、无弹幕、弹幕已加载、换源中、下一集准备中、失败、结束、减少动态效果/透明度。
- **交互**：9 个 cell（8 个自定义 + 系统音轨）可达；每个菜单有标题/勾选/返回；默认焦点合理；换源/下一集不退出播放器；准备中无暂停；失败保留可操作入口。
- **功能**：Logo 卡真实显示且只有一个标题面；系统时间不重复；弹幕状态与开关一致；无下一集禁用；换源失败保留原视频；`speeds=[]` 后没有重复速度入口。
- **无障碍**：VoiceOver 朗读 Logo 卡/9 个圆钮；亮场对比度；减少动态效果只淡入淡出。
- **证据**：按项目规则用 `scripts/tv-lane.sh verify`；实装截图入 `docs/design/assets/player-ux/`，xcresult 已按 3GB 预算清理；build 成功不算验收。

## 9. 已确认与剩余

已确认并按此实装：

- A+：A 的“播放时干净”骨架 + 作品 Logo 卡；不常驻 HUD。
- Logo 约 300pt（1920 宽 15.6%），集数行只保留一行普通纯文字。
- 9 个圆钮：弹幕、换源、剧集、下一集、画面、播放速度、播放信息、操作说明、系统音轨；取消 More。
- 暂停时保持标题卡，播放 4.5 秒后淡出；系统标题视图关闭。

剩余 P1：

- 失败恢复改为手动换源，仍在播放器；自动推荐源列表未做。
- 真实源的下一集快速路径只在当前线路映射/精确绑定/手动记忆时生效；无记忆回退准备页。
- 真实源、完整集、4K、PIP/AirPlay、VoiceOver 与信息/说明 sheet 的最终视觉复核。
- 如果目标其实是 Web/桌面自绘播放器，本提案的 AVKit 约束不适用，需另出方案。

## 10. 依据与证据

- [PROJECT_SPEC 的 UI/播放约束](../../PROJECT_SPEC.md#ui)
- [Apple：AVPlayerViewController](https://developer.apple.com/documentation/avkit/avplayerviewcontroller)
- [Apple：transportBarCustomMenuItems](https://developer.apple.com/documentation/avkit/avplayerviewcontroller/transportbarcustommenuitems)
- [Apple：定制 tvOS 播放体验](https://developer.apple.com/documentation/avkit/customizing-the-tvos-playback-experience)
- 当前实现：[PlayerScreen.swift](../../../App/tvOS/Screens/Player/PlayerScreen.swift)、[PlayerSourceMenu.swift](../../../App/tvOS/Screens/Player/PlayerSourceMenu.swift)、[PlayerDanmakuMenu.swift](../../../App/tvOS/Screens/Player/PlayerDanmakuMenu.swift)、[PlayerViewModel.swift](../../../Packages/DokiAppCore/Sources/DokiAppCore/PlayerViewModel.swift)
- 容量 spike：`assets/player-ux/09-spike-nine.jpg`；2026-11-05，tvOS 27.0 1080p，1 项 UI 测试通过；spike 代码已还原，临时 xcresult/attachments 已按预算清理。
- 现有验收：[NativePlayerControlsUITests.swift](../../../App/tvOSUITests/NativePlayerControlsUITests.swift)

## 11. P0 实装预览与验证

![P0 实装：暂停态标题卡 + 9 个圆钮](assets/player-ux/10-implemented-paused.jpg)

![P0 实装：剧集菜单](assets/player-ux/11-implemented-episodes.jpg)

![P0 实装：播放信息 sheet](assets/player-ux/12-implemented-info.jpg)

![P0 实装：操作说明 sheet](assets/player-ux/13-implemented-help.jpg)

![P1 实装：下一集原地换集](assets/player-ux/14-implemented-next.jpg)

![P1 实装：>12 集原生列表 sheet](assets/player-ux/15-implemented-episode-sheet.jpg)

- 环境：tvOS 27.0 1080p 模拟器，A3FD875C；Xcode 27.2；demo subject/episode + 本地样片。
- 实装：移除常驻 HUD；`PlayerTitleCard`（Logo 300pt + 纯文字集数行）；AVKit 9 个圆钮；剧集菜单；播放信息/操作说明原生 sheet；画面切换；自定义速度菜单并隐藏系统 `speeds`；准备中隐藏传输栏。
- 验证：`NativePlayerControlsUITests` 13/13 通过（208.7s，2026-11-06 01:29，suite-final6；同次合并 `DokiTVTests` 共 95 项、81 通过、14 项 opt-in 跳过、0 失败）；包含暂停态标题/9 钮、剧集菜单、>12 集列表 sheet、下一集原地、信息/说明 sheet、换源菜单、弹幕菜单、准备失败等；实装截图见 `assets/player-ux/10-implemented-paused.jpg` 至 `15-implemented-episode-sheet.jpg`（xcresult 已按 3GB 预算清理）；同次合并 `DokiTVTests` 95 项总计（81 通过、14 opt-in 跳过、0 失败）。失败恢复改动无真实失败用例，只做了编译与既有套件回归，不标该路径已验证。
- 截图边界：暂停截图用 `--demo-player-real-title` 注入真实作品 Logo，视频是本地 demo 样片；剧集菜单截图走无 Logo 的文字回退。两者都不是真实源/完整集/真机验收。
- 未完成：失败恢复的自动源列表、系统信息面板元数据、真实源/完整集/真实失败、4K/PIP/AirPlay/VoiceOver、浅色/减少透明度逐项；信息/说明 sheet 已实装并截图，但只是系统默认材质/字号，未做逐项视觉打磨。保持 implemented_unverified。

> P0 已实装并截图；P1 仍是提案。容量 spike 只证明 9 个圆钮同排显示，不证明最终图标、Logo 卡、标题布局、焦点或回调。
