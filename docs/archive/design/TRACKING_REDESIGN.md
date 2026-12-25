# 我的追番重设计提案（TRACKING-REDESIGN-001）

> 状态：**P0+P1 已实装，并在 tvOS 27.0 模拟器验证**（2026-11-09，TRACKING-REDESIGN-001）。P2「追更」分组未做。本文仍不替代 [PROJECT_SPEC](../../PROJECT_SPEC.md)；实装画面见[第 14 节](#implemented)，顶部示意图是设计阶段的 HTML 静态稿。
>
> 目标：把「我的追番」从“筛选药丸 + 两张海报”改成 tvOS 的**「下一话」追番台**：进入页面先回答“现在看什么”，再谈筛选与浏览。

> **实装偏差**：主卡最终放在分类条**上方**（进入焦点即主卡，且不被 UIKit 的首格焦点扫描抢走）；标题区 140 高、主卡 300、分类条 44、海报卡 230×345+56、行高 414。详见第 14 节。

![我的追番重设计示意：标题、分类、接着看主卡、带集数与进度的海报墙](assets/tracking-redesign/01-default.jpg)

## 1. 现状诊断

对照当前实现与实机截图（2 部追番、均未登录、未连接 Bangumi）：

| # | 现象 | 现在的实现/证据 | 影响 |
|---|---|---|---|
| 1 | 首屏约 60% 是空背景 | 只有「筛选行 + 海报行 + 底部说明」三段，内容不足一屏 | 页面像“加载到一半”，没有视觉重心 |
| 2 | 四个 260×68 大胶囊是最强视觉元素 | `LibraryView.swift` 的 `filters` 段，`size 260×68`、`spacing 55` | 次级控件压过内容；从第一项看到最后一项要横跨约 945pt |
| 3 | 一排计数都是 0 | 当前模拟器数据里两部番都是 `paused`（`doki.follow-overrides.v1`），而筛选只有 全部/追看中/今日更新/已完成 | 「追看中 0 / 今日 0 / 已完成 0」是数据真相，但页面没有「搁置」这个去处 |
| 4 | 卡片信息只有番名 + 细进度条 | [Cards.swift](../../../Packages/DokiUI/Sources/DokiUI/Cards.swift) 的 `DokiPosterTile` | 追番页最重要的“第几话 / 还剩多少 / 下一次什么时候”缺席 |
| 5 | 没有“接着看”入口 | 页面没有 hero 或主卡；只有按住卡片才出现「继续播放」菜单 | 最高频动作藏在长按菜单里 |
| 6 | 底部小字像系统日志 | `DemoNotice` 居中放在最后一屏段 | 账号/本机状态与页面主体脱节 |
| 7 | 标题与内容没对齐 | `PageHeader` 用 48pt 边距，墙内容用 64pt | 标题比海报左侧凸出 16pt |
| 8 | 背景与内容无关 | 本页 `usesCinematicBackdrop == false`，回退到默认色块 | 换番不换氛围，页面缺少“内容感” |

结论：问题不是“不好看”，而是**页面没有回答它该回答的问题**，且控件层级与 tvOS 的焦点驱动方式不匹配。

## 2. 目标与原则

1. **一屏内回答“现在看什么”**：有进度就续播，有今日更新就播本话，都没有就从第一话开始。
2. **焦点即内容**：焦点所在的番决定背景氛围；主卡保持稳定，避免浏览海报时上方内容上下跳。
3. **内容优先于控件**：分类条退为一行安静的文本胶囊；不再用 4 个大按钮占满一行。
4. **信息落在卡片上**：每张卡自带“第几话 / 已看几话 / 进度”，不要求先点进详情。
5. **保持现有原生骨架**：仍是 `TVContentWall` 的逻辑行、单一焦点祖先和系统菜单；不新增逐页延迟送焦点、手动滚动或第二套焦点。
6. **不编数据**：没有分集、没有放送时间就不显示，不用估算值填满 UI。

## 3. 参考拆解（animeko / izuko）

只读参考本地固定快照（见 [WORK_LOG](../../handoff/WORK_LOG.md) 的固定提交记录），SwiftUI/UIKit 独立实现，不复制 Kotlin 代码、素材或动画时序。

| 机制 | 参考位置 | 本方案的采用方式 |
|---|---|---|
| 顶部分类 + 数量 | animeko `app/shared/ui-subject/src/androidTv/.../TvCollectionScreen.kt`：`TabRow` + `counts`，进页焦点在当前分类，按上回分类 | **采用**：6 个紧凑胶囊 + 计数；分类只过滤主卡与海报墙 |
| 每个分类记住自己的网格位置 | animeko 同上：每 tab 独立 `LazyGridState`；izuko `TvCollectionPage.kt` 用 `rememberTvNativeGridPageState` | **P1 采用**：P0 先保证返回焦点，不承诺跨分类位置记忆 |
| 焦点驱动 hero | izuko `TvCollectionPage.kt`：聚焦卡片 → `heroItem` → backdrop + Logo + 下一集剧照 + 进度；低特效档滚动时先不换文字 | **采用其“焦点决定内容”原则**，但主卡是**可聚焦的续播卡**，而不是不可操作的背景舞台；保证“一眼可播” |
| 进度卡与集数行 | izuko `TvCollectionProgressTexts.kt`：封面角标是“没看几集”，卡片小字只写下一集时间；`tvProgressCardLine` 写“第 8 / 24 话” | **采用**：封面内“第 N 话 + 已看 X/Y 话 + 3pt 进度”，标题下不再叠第二行 |
| 追更分组 | izuko `TvCollectionProgressPane.kt`：有新集 / 想看开播 / 今天 / 本周 / 已追平 / 即将开播 | **P2 采用**，作为“追更”第二视图；P0 不做时间轴仪表盘 |
| 空态 | animeko `TvCollectionEmptyPlaceholder` | **采用**：整块内容区变成可聚焦空态舞台，而不是在顶部塞一行灰字 |
| 分类即状态 | animeko 手机 `CollectionPage` 的收藏分类 | **采用 Bangumi 五态**：在看 / 想看 / 已看 / 搁置（含抛弃） |
| 不采用 | Android TV `TabRow`/Material 外观、全屏 hero 取消卡片操作、把触摸页缩放成 TV 页 | 保持 tvOS 焦点、系统菜单与 Doki 现有卡片语言 |

## 4. 信息架构

一层页面，四段内容；分类只切换“主卡 + 海报墙”，不切走页面骨架。

```text
┌ 64 ─────────────────────────────────────────────────────────────── 1856 ┐
│ [头像 未登录]                                                            │
│ 我的追番                                                       48/56      │
│ 共 2 部 · 1 部在看 · 今日 0 部放送   [仅本机 · 未连接 Bangumi]           │
│                                                                          │
│ (全部 2) 在看 1  今日放送 0  想看 1  已看 0  搁置 0          44 高        │
│                                                                          │
│ ┌ 主卡 1792×300：接着看 ─────────────────────────────────────────────┐   │
│ │ 接着看 [在看] 周六放送 · 时间未公布 · 全 12 话     [16:9 剧照/横幅] │   │
│ │ 学生会也有洞！                                                     │   │
│ │ 第 3 话 · 社团活动开始前的十分钟                                    │   │
│ │ ████████░░░░  已看 2 / 12 话 · 08:12 / 23:40                       │   │
│ │ ▶ 继续观看   按住 查看详情                                          │   │
│ └────────────────────────────────────────────────────────────────────┘   │
│                                                                          │
│ [海报] [海报] [海报] [去发现]                                             │
│ 230×345  + 标题两行                                                       │
└──────────────────────────────────────────────────────────────────────────┘
```

### 4.1 分类语义

| 分类 | 过滤 | 计数 | 主卡类型 | 空态标题 |
|---|---|---|---|---|
| 全部 | 全部追番 | n | 最近续播 → 今日 → 第一部 | — |
| 在看 | `followState == .watching` | n | 最近续播 → 下一话 | 没有在看的番 |
| 今日放送 | 追番 ∩ 今日放送 | n | 今日可播的第一部 | 今天没有放送 |
| 想看 | `.planned` | n | 第一部 | 想看列表还是空的 |
| 已看 | `.completed` | n | 最近看完 → 第一部 | 还没有看完的番 |
| 搁置 | `.paused` + `.dropped` | n | 最近续播 → 第一部 | 没有搁置的番 |

- 计数只显示数字，不加“部”字，保持一行高度稳定。
- 分类顺序固定，不因计数为 0 隐藏，避免焦点位置跳动；0 的视觉重量靠 15pt/42% 白压住。
- 「抛弃」暂并入「搁置」，避免第七个分类；卡片菜单可改状态。

### 4.2 主卡选取规则

主卡是**当前分类的第一内容**，不是全页固定模块：

1. 有未看完的播放位置（`latestPosition`、非 `isNearEnd`、非手动已看）→ `接着看`，Select 直接续播。
2. 否则有下一话 → `下一话`，Select 从该话开始。
3. 「今日放送」优先取今日放送的条目（有可播集则优先）→ `今日放送`。
4. 「已看」取最近完成条目 → `重温`。
5. 分类为空 → 主卡变成空态舞台。

主卡与第一张海报允许是同一部番；不为“去重”把主卡换成次要内容。

### 4.3 海报墙

- 7 列 × 230×345，列距 30，行距 52；标题两行 20/24，卡片总高 404。
- 排序：最近活动（有播放位置按 `updatedAt`）→ 放送日 → 标题；「已看」按标题。
- 条目少于一屏时保持左对齐，行尾以「去发现」收尾；不用推荐内容硬填。
- 「去发现」只在「全部」且条目 < 7 时出现，Select 切到发现页，不冒充番剧卡。

## 5. 版面规格（1920×1080 逻辑点）

| 区域 | 位置/尺寸 | 说明 |
|---|---|---|
| 左边距/右边距 | 64 / 64 | 与墙 `horizontalInset` 一致；标题也从 64 起，去掉现在的 48 |
| 底部安全 | ≥ 40 | 海报标题最低到 1046 |
| 头像胶囊 | 64, 40，250×72 | 沿用现有 `TVNavigationOverlay`，不改系统焦点 |
| 标题 | 64, 118，48/56 bold | 只在根页出现；详情页不重复 |
| 摘要 | 64, 176，19/24 | 计数 + 本机/账号状态，单行，超出截断 |
| 主卡 | 64, 228，1792×300 | 圆角 20；左侧文字；右侧 16:9 图从 700 起，向左渐隐 |
| 分类条 | 64, 552，高 44 | 胶囊高 44、圆角 22、左右内边距 20、间距 10 |
| 海报墙 | 64, 644 起 | 230×345 海报 + 10 + 56 标题，行高 414；行距 52 |
| 主卡 → 分类 | 24 | 分类 → 海报墙 26（墙的 poster 段自带 40pt 偏移，用 -14 抵消） |

主卡内部（相对卡片）：

| 元素 | 位置 |
|---|---|
| 眉标行 | 48, 26：`接着看`（14/700，字距 2，粉）+ 状态胶囊 + 放送信息（14/500，50% 白） |
| 番名 | 46, 52，44/52 bold，单行省略 |
| 集数行 | 48, 112，21/500 |
| 进度条 | 48, 156，380×5，圆角 3，填充用该番 `accentHex` |
| 进度说明 | 48, 170，16/500，55% 白 |
| 主操作 | 46, 底部 28：44pt 白圆 + 黑色播放三角 + 19/600「继续观看」+ 14/400「按住 查看详情」 |

右侧图：焦点卡的横幅（`backdropURL`）→ 分集剧照（有则优先）→ 同图高斯模糊；左侧用 34% 宽渐变淡出到卡面，禁止硬边。

## 6. 组件规格

### 6.1 标题区

- 页面标题 48 bold，不用“DOKI + 本地状态”徽章；品牌只在发现页出现。
- 摘要一行：`共 N 部追番 · M 部在看 · 今日 K 部放送`；未登录时追加 26pt 高的 `仅本机 · 未连接 Bangumi` 小胶囊。
- 底部 `追番记录保存在本机…` 说明删除，信息已在摘要；不在屏幕底部再放系统日志式文案。

### 6.2 分类胶囊

- 高 44；选中：白 16% 填充、白字；未选中：透明、66% 白字；聚焦：白底黑字、3pt 白环（沿用现有 `control` 焦点语汇）。
- 计数与文字同一行，计数 15/600、42% 白；不用独立角标，避免每个胶囊都像通知。
- 只有一个焦点：分类行本身不接收 SwiftUI `FocusState`，仍由墙的行列导航驱动。

### 6.3 主卡

- 整卡是一个 `TVWallItem`，`poster == false`、`focusScale = 1`；焦点表现是 3pt 内描边 + 2% 提亮，不做 1.06 放大（1792 宽会越界）。
- Select = 续播/播放；按住 = `DokiActionPanel`：查看详情 / 继续观看 / 标记本话已看 / 调整分类。
- 集数、剩余时间、已看话数都来自真实数据；拿不到就不显示进度条，只留“全 N 话”。

### 6.4 海报卡

- 2:3 海报 230×345，圆角 14；底部 120 高黑 88% 渐变到透明。
- 图内左下：`第 3 话 · 已看 2 / 12 话` 15/600（第二段 62% 白）；图内底部 3pt 进度条。
- 图下：番名 20/24、600，两行；不再叠第二行小字（放送信息归主卡）。
- 焦点：整卡 1.06、3pt 白环、白色 8% 描边；文字随卡一起缩放（与现有墙一致）。
- 角标：`今日`（粉，13/800）只在今日放送条目；`已看完` 用现有勾；新集角标 P1。

### 6.5 行尾「去发现」

- 230×345，深色渐变 + 粉 14% 圆形 `+`；`去发现` 20/600，说明 13/400 45% 白。
- 只在「全部」且条目 < 7 时出现；不进入 `followedSubjects` 计数。
- 无内容时不显示（0 部追番直接进空库态）。

### 6.6 空态 / 加载 / 失败

- **分类空**：内容区变一块 1792×600 的可聚焦空态舞台（图标 64、标题 34/600、说明 20/500、操作胶囊「回到全部」），Select 回「全部」。不再顶部一行灰字。
- **空库（0 部）**：隐藏分类条与海报墙，只留标题 + 空态舞台（「还没有追番」+「去发现」）；可选「本季推荐」7 张海报（P1）。
- **加载**：只有冷启动无缓存时出现；主卡与 7 张卡用 4–6% 白骨架，不闪、不居中转圈（P1）。
- **失败**：账号收藏拉取失败且无本地缓存时，摘要下方加一行 18/500 的状态 + 「重试」胶囊；有本机缓存则继续显示，不遮内容。

## 7. 焦点与遥控

| 操作 | 行为 |
|---|---|
| 进入页面 | 焦点 = 主卡（空分类/空库时 = 空态舞台）；不再默认落在筛选项 |
| 上下 | 主卡 → 分类行 → 海报墙；主卡向上到侧栏（顶行出界），空分类时分类向上到空态舞台 |
| 左右 | 分类行内切换；海报墙按列移动；主卡行只有一张，左右到边界即出侧栏 |
| Select（主卡） | 续播 / 播放下一话 |
| Select（海报） | 打开详情（保持现状） |
| 按住 Select | 动作面板：查看详情 / 继续播放 / 标记本话已看 / 调整分类 |
| 返回 | 详情 → 根页（恢复原卡）；根页 → 侧栏（现有层级） |
| 播放/暂停键 | P1：对焦点卡直接续播，不改变 Select=详情的语义 |

- 焦点恢复：`libraryFocusID` 继续作为唯一恢复锚点；卡片 ID 沿用 `library-<subjectID>`，主卡用 `library-hero-<subjectID>`，空态用 `library-empty`。
- 切分类不把焦点抢进网格；返回详情恢复发起卡，不回到第一张。
- 不新增逐页 `requestFocus` 延迟、手动 `scrollTo` 或第二套 `FocusState`。

## 8. 视觉与动效

### 8.1 颜色/材质

| Token | 值 |
|---|---|
| 深色页底 | `#0B0F14`，内容卡 `#10141A` |
| 浅色页底 | `#E7EBF0`，内容卡白 70% |
| 主文字 | 深色白 / 浅色 `#111` |
| 次级 | 白 62%（深）/ 黑 55%（浅） |
| 三级 | 白 40% |
| 强调 | `#FB7299`（眉标、今日、去发现、NEW） |
| 进度 | 该番 `accentHex`（沿用 `DokiPosterTile` 现有规则） |
| 焦点环 | 白 3pt；海报阴影用 `accentHex` 12–16% |

- 页面主体不用 Material/glassEffect；只有现有头像胶囊和系统菜单保留材质。减少透明度时，背景用实色、主卡图保留但加实色遮罩。
- 背景：焦点番的 `backdropURL` 高斯模糊 46、放大 1.12、不透明度 55%，再叠 8%→88% 黑渐变；没有图时回退现有 `DokiAmbientBackground`。浅色模式用白 72% 遮罩，不压黑。

### 8.2 字号

| 用途 | 字号/字重 |
|---|---|
| 页面标题 | 48/700 |
| 摘要 | 19/500 |
| 分类 | 21/600，计数 15/600 |
| 主卡番名 | 44/700 |
| 主卡集数 | 21/500 |
| 卡名 | 20/600，行高 24 |
| 卡内集数 | 15/600 |
| 空态标题 | 34/600，说明 20/500 |

最小可读字号 14（只用于“按住查看详情”这类提示），10 英尺距离下正文不低于 19。

### 8.3 动效

- 焦点抬升：复用墙的 0.16s 系统协调动画；减少动态效果直接到位。
- 视口滚动：复用 0.30s spring 0.94。
- 背景交叉淡入：0.45s ease-in-out；切分类时主卡做 0.20s 透明度 + 8pt 上移，减少动态效果时不位移。
- 切换分类时分类行不移动；主卡始终 300，空态舞台从主卡同一 y 起、占 600 高，避免焦点行跳变。

## 9. 数据与模型

新增一个只读视图模型，避免在 `body` 里反复查表：

```swift
enum LibraryHeroKind { case resume, next, today, start, rewatch }

struct LibraryEntry: Identifiable {
    let subject: Subject
    let follow: Subject.FollowState
    let latest: PlaybackPosition?      // 已有：AppModel.latestPosition
    let nextEpisode: Episode?          // 已有：AppModel.nextEpisode
    let episodeCount: Int?             // totalEpisodes，未知为 nil
    let watchedCount: Int?             // 已知分集时才算
    let isToday: Bool
    let airLine: String?               // “周六 23:00”“周六放送”“时间未公布”
}

struct LibraryHero {
    let entry: LibraryEntry
    let kind: LibraryHeroKind
    let episode: Episode?
}
```

- 计数/主卡/排序都在 `AppModel` 的纯函数里（`libraryEntries()`、`libraryHero(for:)`、`libraryCounts`），执行一次供标题、分类、主卡、网格共用；网络与解析不进 View。
- 「已看 X / Y 话」只在分集已加载时显示；否则卡片只显示 `第 N 话` + 进度条 + `全 Y 话`。`catalogEpisodes` 未加载的条目不得猜数字。
- `airLine` 由 `weekday`（1=周日…7=周六）与 `broadcastTime` 推导；`broadcastTime == "时间未公布"` 时只写“周六放送”，不编时刻。
- 主卡取“最近播放位置”时过滤 `isNearEnd`、手动已看、远端已看；避免把看完的集再当续播。
- 排序依赖 `PlaybackPosition.updatedAt`；「今日」按放送时间升序，其余按最近活动降序，再按标题。

**P1 可选**：对首屏 7 部未加载分集的条目做有界预取（并发 3、单条 8s、成组缓存），让「已看 X/Y」尽量真实；失败继续用降级文案，不阻塞页面。

## 10. 实现映射

| 文件 | 改动 |
|---|---|
| `LibraryView.swift` | 重排三段：分类段（header=标题+摘要，items=6 胶囊）、主卡段、海报墙段；行尾「去发现」；空态段 |
| 新增 `App/tvOS/Screens/Library/LibraryHeader.swift` | 标题 + 摘要 + 本机状态胶囊，独立于全局 `PageHeader` |
| 新增 `App/tvOS/Screens/Library/LibraryHeroCard.swift` | 主卡（图/文字/进度/主操作），整卡一个焦点 |
| 新增 `Packages/DokiUI/Sources/DokiUI/TrackingTile.swift` | 230×345 海报卡 + 集数/进度/标题；复用 `DokiArtworkView`、`DokiProgressBar` |
| [AppModel.swift](../../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift) | `LibraryFilter` 增加 `.planned`、`.paused`；标题改为 在看/今日放送/想看/已看/搁置 |
| [AppModelActions.swift](../../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelActions.swift) | `filteredSubjects()` 覆盖新分类；`libraryEntries()`、`libraryHero(for:)`、`libraryCounts` |
| [RootTabView.swift](../../../App/tvOS/RootTabView.swift) | `usesCinematicBackdrop`/`activeSubject` 增加 `.library` 分支，背景取焦点番 |
| [TVContentWall.swift](../../../App/tvOS/Adapters/TVContentWall.swift) | 可选：`TVWallItem.primaryAction` 接播放/暂停键（P1）；其余用现有 `width`/`focusScale`/`menu` |
| [CatalogUITests.swift](../../../App/tvOSUITests/CatalogUITests.swift)、[SmokeUITests.swift](../../../App/tvOSUITests/SmokeUITests.swift)、[InteractionUITests.swift](../../../App/tvOSUITests/InteractionUITests.swift)、[NativeWallUITests.swift](../../../App/tvOSUITests/NativeWallUITests.swift) | 入口焦点从筛选项改为主卡；分类数量/顺序变化；新增主卡续播、空态、返回恢复断言 |
| `App/tvOSTests`（DokiTVTests）或 `DokiCoreTests` | `LibraryEntry`/主卡选取/排序/降级文案的纯函数测试 |

不改：`TVWallController` 的焦点/视口/边界机制、`TVNavigationOverlay`、播放器、系统菜单与表单。

## 11. 分阶段

| 阶段 | 范围 | 退出条件 | 风险 |
|---|---|---|---|
| **P0 版式与主卡** ✅ | 标题/摘要、6 分类、主卡（真实数据）、230×345 卡、焦点背景、行尾去发现 | 已实装并在模拟器查看深浅色/真实数据/2 部与 12 部 | 墙的行居中与 300 高主卡已用 `focusTop` 处理 |
| **P1 状态与语义** ◐ | 分类空态、排序、分集有界预取已做；空库文案已写但未清库实测；播放键续播、每分类位置记忆未做 | 分类空态已实测；登录/失败/重试未逐条走查 | 预取受 Bangumi 线路影响，失败时降级为短文案 |
| **P2 追更视图** ❌ | izuko 式「今天 / 本周 / 已追平 / 即将开播」分组行 | 本轮未做 | 需要真实放送时间与分组数据 |

P0 不引入新数据源、不改播放/同步逻辑；P1 才碰分集预取与播放键。

## 12. 验收清单

- [ ] 1920×1080：标题、分类、主卡、海报左缘都在 64；底部留白 ≥ 40；7 列不裁切。
- [ ] 焦点：进入在主卡；上/下/左/右按第 7 节；主卡 Select 直接起播；海报 Select 进详情；按住出动作面板；返回恢复原卡。
- [ ] 状态：0 / 1 / 2 / 40 部；六个分类各空/满；未登录与已连接 Bangumi；浅/深色；减少动态效果与透明度。
- [ ] 文案：缺分集不显示「已看 X/Y」；缺放送时间不编时刻；空态给出下一步，不是死胡同。
- [ ] 视觉：一次只出现一个焦点；分类选中与聚焦可区分；背景随焦点番变化且文字仍可读。
- [ ] 回归：`TVNavigationOverlay` 开合、详情返回、播放器/弹幕/历史页不受影响；相关 UI 测试更新并通过。
- [ ] 证据：本批所有入口最终截图 + 焦点/动效录屏 + 构建/测试输出，按仓库规则归档 `.local/artifacts/TRACKING-REDESIGN-001/`。

## 13. 已确认（本轮按推荐执行）

1. **默认焦点**：主卡。
2. **分类数量**：6 个（全部/在看/今日放送/想看/已看/搁置）。
3. **行尾「去发现」**：保留，仅「全部」且条目 < 7 时出现。
4. **范围**：P0+P1；P2 追更视图留待下一批。

---


<a id="implemented"></a>

## 14. 实装结果（2026-11-09，tvOS 27.0 模拟器）

![真实数据：2 部追番、均搁置、第 1 话 00:37](assets/tracking-redesign/02-implemented-dark.jpg)
![fixtures：12 部、6 个分类、今日 5 部](assets/tracking-redesign/03-implemented-fixtures.jpg)
![浅色模式：页面转浅、主卡保持深色图卡、焦点环转黑](assets/tracking-redesign/04-implemented-light.jpg)
![空分类：可聚焦空态舞台 + 回到全部](assets/tracking-redesign/05-implemented-empty.jpg)
![海报墙焦点：整卡 1.06 + 白环，主卡滚出上半屏](assets/tracking-redesign/06-implemented-grid-focus.jpg)

- 页面结构：标题/摘要（140）→ 主卡（1792×300）→ 6 分类（44）→ 海报墙（230×345+56，行高 414）；进入焦点在主卡。
- 真实数据：两部番都是 `paused`，所以「在看/今日放送/想看/已看」为 0、「搁置」为 2；主卡显示「接着看 · 第 1 话 · 00:37 / 23:40」；卡片显示「第 1 话 · 已看 0 / 12 话」（分集预取成功）。
- 分类：全部/在看/今日放送/想看/已看/搁置，计数来自同一份 `libraryCounts`；空分类是 300 高的可聚焦空态舞台，Select 回「全部」。
- 焦点：主卡 → 分类 → 海报墙；主卡向上出侧栏；侧栏关闭后回到发起项（`LibraryRedesignUITests` 覆盖）。
- 浅色：页面转浅、标题/分类用 `.primary`，主卡保持深色图卡，焦点环改黑；减少透明度：背景实色，卡片图像保留。
- 行尾「去发现」只在「全部」且条目 < 7 时出现。

**验证**（tvOS 27.0 模拟器 `A3FD875C`，DokiTV）：
- 单次 `verify` 8/8：`LibraryRedesignUITests` 2、`CatalogUITests` 2、`NativeWallUITests` 1、`SmokeUITests/testColoredBackgroundAndFocusedSegments` 1、`InteractionUITests/testLibrarySidebarRestoresFilterRatherThanOldCard` 1、`InfrastructureUITests/testBackClosesNavigationThenExitsFromLibrary` 1。
- `DokiTVTests` 107 项（14 项 opt-in 跳过）0 失败。
- 证据：`.local/artifacts/TRACKING-REDESIGN-001/`（`library8.xcresult`、`models.xcresult`、截图 13–15、XCUITest 附件）。

**已知边界**：
- 0 部追番的空库文案与「去发现」路径只做代码级检查，未清空数据实测。
- 播放/暂停键续播、每分类位置记忆、骨架加载、「本季推荐」未做。
- 全量旧 UI 套件未整套复跑；`SmokeUITests/testCalendarAndSettingsFocusedControls` 仍在等旧的 `settings-row-Doki Hub`，`InfrastructureUITests/testBackClosesShelfPreviewThenExits` 的 Discover 预览流程不在本批改动路径内，两者未通过，不计入本批。
- 实体机、完整 VoiceOver、真实 Bangumi 账号写回未验。

### 14.1 与提案的偏差

| 项 | 提案 | 实装 | 原因 |
|---|---|---|---|
| 主卡位置 | 分类条下方 | 分类条上方 | 从侧栏进入时，UIKit 的首格焦点扫描会抢走非首行 `focusID`；主卡放首行后进入焦点稳定，且“先续播”语义更强 |
| 标题区 | 154 | 140 | 给 1080 高度留出海报标题两行 |
| 海报行高 | 404 | 414 | 中文标题 2 行需要 56pt，20/24 会裁掉第二行 |
| 侧栏关闭 | `withAnimation` | 直接置 false + 自己的 spring | 从 UIKit 墙回调调用 `withAnimation` 时，SwiftUI 未在关闭后失效重算，页面 `active` 停在 false；改为直接赋值让墙体重新激活，面板动效由 overlay 自身的 `.animation(value:)` 负责 |
| 焦点回传 | 无 | `TVFocusRouter.restoreContentFocus()` | 侧栏关闭时显式把焦点交回内容墙，避免头像按钮成为落点 |

<a id="mock"></a>

## 附：示意图说明

- 1920×1080 HTML/CSS 静态稿，用于确认层级、尺寸与气质；**不是 App 截图**，未经过 tvOS 渲染、焦点系统与真实字体度量。
- 演示数据为“1 部在看 + 1 部想看”；当前模拟器真实数据是 2 部 `paused`，因此实装首屏的分类计数会是「在看 0 / 搁置 2」。
- 海报图来自当前模拟器截图的裁切；主卡横幅来自该条目的 TMDB `backdropURL`，仅用于示意，不代表已接入或已缓存。
- 素材与参考项目许可证边界见 [AGENTS](../../../AGENTS.md) 与 [PROJECT_SPEC](../../PROJECT_SPEC.md) 的许可证章节；本文未复制参考项目代码或素材。
