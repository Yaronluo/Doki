# 放送日历 tvOS 重设计提案（CALENDAR-REDESIGN-001）

> 状态：**已实装，模拟器验证**（2026-11-09）。fixture/UI 测试、日期/海报焦点恢复、浅/深/减少透明度截图与 bgmlist live 北京时间已通过；真实设备、完整旧 UI 套件、VoiceOver 未验。本文不替代 [PROJECT_SPEC](../../PROJECT_SPEC.md)。
>
> 输入：用户提供的 1656×930 页面截图（“放送日历”）、当前 [CalendarView.swift](../../../App/tvOS/Screens/Calendar/CalendarView.swift)、[TVContentWall.swift](../../../App/tvOS/Adapters/TVContentWall.swift)、[AppModel.swift](../../../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift) 中的日历状态，以及 [Izuko TV](https://github.com/GrahamZen/izuko-tv) 的电视海报墙/焦点预览和 [Animeko](https://github.com/open-ani/animeko) 的海报优先信息骨架。
>
> **2026-11-08 v2：具体时间已验证。** Bangumi 没有钟点，bgmlist（上游 bangumi-data）可以提供；本文的“不显示时刻 / 今天+6”部分已被 [CALENDAR_TIME_SOURCE](CALENDAR_TIME_SOURCE.md) 覆盖。v2 保留 `-2..+4` 七天窗口（今天居中），live 可显示北京时间；以下旧文保留为布局基础。
>
> 视觉示意（v2 时间版）：![带具体时间的放送日历](assets/calendar/01-proposal-times.png)
>
> 上两图是 HTML/CSS 设计示意，**不是模拟器截图**；日期、部数、评分、简介、时刻均为演示数据。实装截图见文末。实装使用根页共享环境色（截图里的青粉渐变不是另铺的背景），日期板/舞台/海报用深色内容面保证可读；旧版无时刻布局：![焦点舞台布局](assets/calendar/00-proposal-focus-stage.png)。

## 0. 一句话结论

把“日期 + 海报墙”改成电视上的**一屏节目单**：

**7 天日期轨 → 焦点驱动的今日舞台 → 一排可横移的今日海报。**

页面只有**两行可聚焦内容**（日期、海报）；舞台不抢焦点，只随焦点预览；只使用 bgmlist 按 Bangumi ID 精确匹配到的周播时刻，未匹配不伪造；一屏放完，不靠纵向滚动。

| 决定 | 方案 | 解决的问题 |
|---|---|---|
| 页面骨架 | 一屏、两行焦点：日期轨 + 海报列；中间是焦点舞台 | 电视上纵向滚动成本高；让“今天有什么、下一部看什么”一眼可见 |
| 日期轨 | **今天 -2..+4 共 7 天**，今天居中；每格星期 + 日期 + 部数；“今天/明天”只做小徽标 | 统一日期格式；保留昨天/前天给深夜档；不再靠相对词推算日期 |
| 舞台 | 1792×212 横向舞台：清晰海报 + 模糊背景 + 标题/元信息 + 最早/最晚 | 给 tvOS 电影感，同时不压缩海报列；聚焦即可预览 |
| 海报列 | 220×330 竖版海报单行，6–7 张可见，横向移动；标题 2 行 | 10-foot 可读；保留现有海报语言和 `DokiPosterTile` |
| 数据诚实 | Bangumi 给星期；bgmlist 按 Bangumi ID 补北京时间；未匹配/无可靠周播不显示时刻 | Bangumi 本身没有钟点；bgmlist 5/6 截图作品、75/114 当前日历有时刻，不伪造缺失项 |
| 壳层 | 保留左上头像 + 可收起侧栏和根页共享环境色；内容板用深色保证可读 | 不另加登录胶囊，不把移动/网页控件搬进电视 |

## 1. 现状诊断

### 1.1 截图直接可见的问题

1. **不是 10-foot 密度**：1656×930 里 6 张海报约 185×273，标题约 18–20px；在 1920×1080 电视、3 米观看距离上偏小，白色小字在粉/青背景上对比不足。
2. **日期格式混排**：截图实际是今天 11/8 周日，日期条是 `-2..+4` 窗口；“昨天/今天/明天”三格不显示日期，其他格才显示“11月10日 星期二”。这里没有重复日期，但用户必须自己推算今天几号，扫读成本高。
3. **日期像档案，数据却是按星期循环**：Bangumi calendar 的 `CatalogDay` 只有 `weekday + items`；`CatalogSubject`/`Subject` 没有可靠 airtime。换一个同星期的日期，内容相同。截图却用 7 个连续日期暗示“每天都有独立节目单”。
4. **没有决策信息**：只有海报和番名；没有“近 7 天”“具体时刻”“我的追番”“全 N 话”“评分”“已看/继续看”，也没有主推或下一步。它更像海报索引，不像放送日历。
5. **没有 tvOS 焦点叙事**：6 张卡等权平铺，没有初始焦点、选中态、预览态和返回路径；观众不知道按下去会发生什么。
6. **壳层对比**：左上“未登录”胶囊就是现有头像/侧栏入口；截图里的青粉是根页共享环境色，不是任意渐变。真正的问题是日期/标题在亮色环境上对比不足，需要深色内容板或压暗，而不是换掉共享背景。
7. **没有状态设计**：加载、空日、失败、离线、缺图、长标题都没有明确呈现；大面积右上空白没有承担信息。

### 1.2 代码层确认

| 事实 | 位置 | 影响 |
|---|---|---|
| 当前日历只有 42 行：日期行 + `grid: true` 的海报网格 | [CalendarView.swift](../../../App/tvOS/Screens/Calendar/CalendarView.swift) | 没有舞台、没有单行横向浏览、没有随焦点变化的预览 |
| 窗口是 `calendarDays(before: 2, after: 4)` | 同上，[DemoLibrary.swift](../../../Packages/DokiCore/Sources/DokiCore/DemoLibrary.swift) | 过去 2 天 + 今天 + 未来 4 天，不对称；截图的“11/6…11/12”正是这种滚动窗口 |
| `DokiDate.dayLabel` 对今天/明天/昨天返回中文相对词，其他返回“M月d日EEEE” | [Formatting.swift](../../../Packages/DokiCore/Sources/DokiCore/Formatting.swift) | 相对词和绝对日期混排，是截图重复的直接来源 |
| live `Subject.broadcastTime` 固定为“时间未公布” | [CatalogClient.swift](../../../Packages/DokiCore/Sources/DokiCore/CatalogClient.swift) | Bangumi 没有钟点；v2 由 bgmlist 补北京时间，见 [时间方案](CALENDAR_TIME_SOURCE.md) |
| `CatalogDay` 只有星期和条目 | 同上 | 页面本质是“本季星期表”，不是可回溯的日期档案 |
| 现有 UI 测试依赖 `calendar-day-*` 和 `calendar-<subject.id>` 标识 | [CatalogUITests.swift](../../../App/tvOSUITests/CatalogUITests.swift)、[SmokeUITests.swift](../../../App/tvOSUITests/SmokeUITests.swift) | 重设计必须保留这些 ID，避免把已有焦点/返回回归测试变成失效选择器 |

## 2. 设计目标

1. **10-foot 可读**：正文不小于 19–20pt，海报标题 24pt，日期 29pt，页面标题 58pt；任何重要文字不落在没有压暗的亮色海报上。
2. **一屏决策**：打开页面 1 秒内看懂“今天有 6 部、我追了 3 部、焦点这部是什么”；不需要纵向滚动才能看到舞台或海报列。
3. **焦点即预览**：方向键在日期和海报上移动时，舞台和背景即时更新；确认才进入详情。参考 Izuko TV 的“海报上按确认先看大图/简介”的电视习惯，但把两步预览压缩成焦点预览。
4. **日期诚实**：显示 `今天 -2..+4` 的真实日期，今天居中；每格都有星期+日期，保留昨天/前天给深夜档；不声称是历史档案。
5. **数据诚实**：只用 bgmlist 的可靠周播时刻；未匹配/无 `P7D`/已结束不显示，不猜当前集。
6. **Doki 一致**：保留现有壳、海报几何、焦点环、根页共享环境色和粉色强调；日期/舞台/海报用深色内容面，底部轻压暗；系统控件不重画。
7. **失败可恢复**：加载/空/失败/离线都有明确画面；后台刷新不清空已显示内容；图片加载保留上一张，不闪白。

**不做**：时间轴/时间格、日期翻页归档、顶部筛选胶囊组、第三个可聚焦舞台、自动轮播、额外网络请求、播放器/系统菜单改造。时间轴需要可靠 airtime，当前数据不满足；筛选会破坏两行焦点并增加电视操作成本，v1 不做。

## 3. 三个方向与取舍

| 方向 | 画面 | 优点 | 问题 | 结论 |
|---|---|---|---|---|
| **A. 焦点舞台（推荐）** | 日期轨 + 横向舞台 + 海报列 | 最像电视；焦点预览强；一屏完成决策；海报仍是主角 | 需要精确控制高度；舞台不能抢焦点 | **采用** |
| B. 周历七列 | 7 列，每列堆 3–4 张小海报，像电视节目表 | “日历”感最强；可一屏看整周 | 7 列会牺牲海报尺寸和标题；焦点在列内上下移动容易迷路；10-foot 下小字过多 | 以后可做“周视图”二级页面，不做首屏 |
| C. 时间轴 | 纵向时间刻度 + 当前时间线，像 Izuko 手机时间表 | 最像“节目单”；能表达“下一部几点” | v2 有 bgmlist 周播时刻，可做；但电视纵向滚动成本高，首版先用“卡片时刻 + 时间排序” | **v1 不做整页时间轴**；时间标签先上，二版再评估 |

选 A 的核心理由：**电视是“看”的设备，不是“填表”的设备**。首屏应该是一张可浏览的节目海报，而不是 7×N 的小格子；时间信息在数据不具备时不应成为主结构。

## 4. 推荐方案：一屏节目单

> v2 时间增量：日期窗口改 `-2..+4`；海报左下角加 18pt 时间胶囊；按时间排序；舞台加 `15:30 播出`；右侧统计改最早/最晚。布局尺寸仍以下表为基础，详见 [CALENDAR_TIME_SOURCE](CALENDAR_TIME_SOURCE.md)。

### 4.1 屏幕结构

![焦点舞台方案](assets/calendar/00-proposal-focus-stage.png)

> 实装截图（fixture 深色 / 浅色 / 焦点海报）：见文末“实装截图”。

```
┌ 左上头像（现有壳，48,40,250×72） ─────────────────────────────────────┐
│                                                                      │
│  DOKI                                                                │
│  放送日历                                     近 7 天 42 部 · 已追 8 部 │
│  今天 · 11月9日 周一 · 6 部放送                                         │
│                                                                      │
│  [周一 今天 11/9 6部] [周二 明天 11/10 5部] [周三 11/11 7部] … 7 格    │
│                                                                      │
│  ┌ 焦点舞台 1792×236 ──────────────────────────────────────────────┐  │
│  │ 清晰海报 156×234 │ 模糊背景 + 标题/元信息/简介 │ 今日/追番/评分 │  │
│  └──────────────────────────────────────────────────────────────────┘  │
│                                                                      │
│  [海报 236×354] [海报] [海报] [海报] [海报] [海报] … 横向             │
└──────────────────────────────────────────────────────────────────────┘
```

实装尺寸（1920×1080，`TVContentWall` 坐标系；模拟器 1920×1080）：

| 区域 | 高度 | 说明 |
|---|---:|---|
| 页面头（PageHeader） | 160 | DOKI 13 / 标题 58 / 副标题 22；trailing 近 7 天统计 + 时间状态 |
| 日期轨 | 96 | 7 格 222×96，gap 18；section spacing 10 |
| 焦点舞台 | 212 | 1792 宽，28 圆角；section header；140×210 清晰海报 |
| 海报列 | 396 | 220×330 海报 + 10 gap + 56 标题；`poster` 行，header 后 40 间距 |
| 底部 | — | `.ignoresSafeArea(.container, edges: .bottom)`；模拟器标题接近底边，真机 overscan 未验 |

舞台/海报的 section header 是同一个 header；`fixedViewport: true` 防止海报行聚焦时页面纵向滚动。

`TVContentWall` 计算：155（页头）+ 96（日期）+ 18（spacing）+ 236（舞台 header）+ 40（现有海报行 header 后的固定间距）+ 420（海报 cell） = 965；内容区高 990。使用 **`fixedViewport: true`**，纵向不滚动；内容全部可见。若实机因字体度量多出 10–20pt，优先减舞台到 220 或海报到 230×345，**不要**把页面改成纵向滚动。

### 4.2 页面头

- 继续用 [PageHeader](../../../App/tvOS/Components/AppComponents.swift)：`DOKI` 微标 + `放送日历` 58pt + 副标题 22pt；不新增顶栏、不加手动刷新按钮。
- 副标题随焦点日期变化：`今天 · 11月9日 周一 · 6 部放送`；焦点移到明天则 `明天 · 11月10日 周二 · 5 部放送`。这是唯一使用“今天/明天”的地方，日期条内不再重复。
- 右上 trailing：`近 7 天 42 部 · 已追 8 部`，18pt；数量按当前 7 天窗口去重统计。v2 在日期轨右侧加 `时间：北京时间`。
- 时钟/在线状态不放页面；侧栏与系统状态已有。刷新中只在 trailing 下方显示很小的“更新中…”，不阻塞、不清空。
- 账号入口仍是左上头像；未登录时头像文案为“未登录”，点击开侧栏。**不把登录胶囊带回内容区**。

### 4.3 日期轨

- 7 格：`今天 -2..+4`，今天在第 3 格（v2）。每格 222×96，gap 18，总宽 1662；右侧留 130 给 `时间：北京时间` 和视觉呼吸。
- 每格内容：
  - 第一行：星期（20pt）+ 可选小徽标（13pt）+ 右侧部数（15pt）。
  - 第二行：`11/9`（29pt，等宽数字感）。
  - 今天：格底 4pt 粉色短条 + `今天` 粉色徽标；明天：中性 `明天` 徽标；其余只有星期。
  - 当前选中日（焦点在别处时）：保留今天的粉条/徽标，焦点回到该格时才用整格反白。
- 为什么保留“昨天/前天”：深夜番 24:00–26:00 的放送日仍是前一天；用户凌晨打开时昨天的条目仍相关。v2 保留当前 `-2..+4`，不删过去两天。
- 时间化后，每个格仍只显示部数；最早/最晚时刻在舞台右侧统计，不把 222×96 日期格塞成三行。
- 为什么不用固定周一到周日：这是滚动 7 天窗口，不是周历；每天日期真实，跨周不产生“本周”歧义。
- 空日也保留格子（部数 0），可聚焦；舞台显示空态，不塞假卡。
- ID 保持 `calendar-day-<timestamp>`，供既有焦点/侧栏恢复测试使用。

焦点态（内容控件，不是系统按钮）：

| 状态 | 深色 | 浅色 |
|---|---|---|
| 静止 | 白 5.2% 填充 + 白 9.5% 描边；星期/日期 70–92% 白 | 黑 5% 填充 + 黑 10% 描边；文字黑 90% |
| 今天（未聚焦） | 白 9.5% 填充 + 粉 4pt 底条 + 粉徽标 | 黑 8% 填充 + 粉底条 + 粉徽标 |
| 聚焦 | 白 94% 填充，黑字；3pt 白环；轻微 1.02 缩放 | 近黑填充，白字；3pt 白环；1.02 缩放 |
| 不可用/加载 | 5% 填充，部数显示“—”；仍可聚焦 | 同左，黑字 55% |

### 4.4 焦点舞台（页面的“电视感”来源）

舞台是 **section header，不是可聚焦项**。它随焦点变化，但不增加第三个焦点停靠点；这样日期 → 海报的两行路径保持干净。

结构（1792×236，28 圆角，1px 白 13% 边框）：

1. **左侧清晰海报**：156×234（2:3），26,1，16 圆角；和海报列同一张图，保持识别。
2. **背景**：该作品 `backdropURL` 或 `posterURL` 放大 + 高斯模糊（半径约 26）+ 深色压暗（约 60%）；叠加左→右和底→上的渐变压暗。没有图时用 `DokiTheme.fallbackGradient(for:)` + 大标题，不空白。**这是内容背景，不是 `.ultraThinMaterial` 玻璃面板**；不把内容卡做成系统材质。
3. **文案区**（x≈210，宽约 1000）：
   - Kicker 17pt：`● 今天 · 周一档 · 6 部放送`（粉点只在今天亮）。
   - 标题 40pt：有作品 Logo 用 Logo（最大 440×76）；没有则标题 40pt、最多 2 行；不压到右侧统计。
   - 元信息 19pt：`2026 年 10 月 · 全 N 话 · ★ 评分` + `已追` 徽标；`15:30 播出` 放在标题下第一行，见 v2 时间字段。
   - 简介 19pt：最多 1–2 行，宽度约 960；长简介截断，详情页看全文。
   - 提示 15pt：焦点在日期时 `按 ↓ 浏览今日放送`；焦点在海报时 `按确认查看详情`；空日 `← → 换一天`。
4. **右侧统计**（x≈1470，宽 278，左侧 1px 分隔线）：
   - `6 部 今日放送`
   - `3 部 我的追番`
   - `8.6 Bangumi 评分`（无评分则隐藏这一行，不显示 `0.0`）

舞台随焦点切换的规则：

| 当前焦点 | 舞台显示 | 说明 |
|---|---|---|
| 日期格 | 该日“优先作品” | 优先：我的追番 → Bangumi 原始顺序第一；不虚构“编辑推荐” |
| 海报 | 该海报对应作品 | 海报列只属于当前日期，不会跨日 |
| 无焦点/首次进入 | 今天的优先作品 | 初始焦点在“今天”格，舞台已是今天内容 |
| 空日 | 空态：`这一天没有放送` + 换一天提示 | 不显示上一日残留海报 |
| 失败且无缓存 | 错误态：`放送表暂时不可用` + 自动重试说明 | 海报列出现一个可聚焦“重试”卡 |

**v2 时间字段**：舞台在标题下显示 `15:30 播出`（北京时间）；第二行保留年份/全 N 话/评分/已追；右侧统计改为 `今日条目 / 最早 / 最晚`。bgmlist 未匹配/无可靠周播时不显示时间；已结束特别篇不显示“今天 18:00”。不显示 `第 N 话`/`已播出`——bgmlist 是周播时钟，不是逐集发布保证。

动效与图片交接：

- 焦点变化时文案立即更新；背景图只在加载完成后交叉淡入（约 280ms），旧图保留到新图可用；快速横扫时后一次焦点胜出，取消过期加载。
- 不做自动轮播、Ken Burns、视差漂移；日历是工具页，动效只服务于焦点反馈。
- 减少动态效果：无缩放弹簧/交叉淡入，直接切换；减少透明度：舞台改实色深底，日期/海报表面改实色。

### 4.5 今日海报列

- 单行，非 grid；每张 236×354（2:3），gap 30；cell 高 420（海报 354 + 9 + 标题 56）。1792 宽下可见 6 张，第 7 张露边提示可横移。
- 复用 `DokiPosterTile` / `DokiArtworkView`，标题 24pt semibold、2 行、固定 56 高；焦点 1.06 缩放 + 3pt 白环 + 阴影，和发现页/追番页同一套海报语言。
- 右上角只放一个 `追` 小徽标；左下角放 18pt 时间胶囊（`15:30`，已完结为灰色 `已完结`）；按时间升序，未知/已完结排最后。不在海报上叠评分/集数/进度——这些交给舞台。
- 长标题 2 行截断；缺图走现有渐变占位；不因为缺图删条目（符合现有“缺图不删除”的规则）。
- 海报 cell 的 ID 保持 `calendar-<subject.id>`；现有 `calendar-bgm-*` / `calendar-demo-*` 测试继续可用。
- 横向滚动只靠焦点移动；不显示滚动条/页码；末卡不循环。

### 4.6 焦点与遥控路径

| 输入 | 位置 | 结果 |
|---|---|---|
| 首次进入 | 日期轨 | 焦点在“今天”格；舞台显示今天优先作品 |
| ← / → | 日期轨 | 移到相邻日期；日期立即选中，舞台与海报列更新；首格← / 末格→ 为边界（首格左开侧栏） |
| ↓ | 日期轨 | 进入海报列；优先恢复该日上次焦点，否则第一张 |
| ← / → | 海报列 | 移动一张；舞台更新；不换日期；边界不循环 |
| ↑ | 海报列 | 回到当前日期格（wall 记住列）；舞台回到该日优先作品 |
| Select | 日期轨 | 把焦点送到该日第一张海报（“进入这一天”）；若该日为空则不动/轻提示 |
| Select | 海报 | 进入作品详情；返回后恢复该海报焦点与舞台 |
| Menu | 根页 | 打开/关闭侧栏；详情内先返回详情 |
| 长按 | 任意 | v1 不加自定义上下文菜单；追番操作在详情/追番页 |

- 只有两个焦点行；舞台、统计、页面头、侧栏都不抢焦点。
- 侧栏打开再关闭必须恢复到原来的日期格或海报（现有 `CalendarFocusID` 机制）；`calendarFocusID` 在日期与海报之间切换时，舞台据此判断显示谁。
- `fixedViewport: true` 保证海报行聚焦时页面不纵向滚动，舞台和日期始终在屏。
- 日期格 Select 送焦点到海报的实现：设置 `calendarFocusID` 为第一张海报 ID，由 wall 的 `focusID` 机制恢复；若实测与 wall 的 restore 时序冲突，退回“Select 无动作、用 ↓ 进入”，不新增延迟送焦点逻辑（遵守 NAV-001）。

### 4.7 视觉 token

| 项 | 值 |
|---|---|
| 页面标题 | `DokiType.pageTitle` 58 bold |
| 副标题/正文 | 22 / 20–21 regular |
| 日期星期 / 日期 / 部数 | 20 medium / 29 semibold / 15 |
| 徽标 | 13 semibold，胶囊 |
| 舞台 kicker / 标题 / 元信息 / 简介 / 提示 | 17 / 40 / 19 / 19 / 15 |
| 舞台统计 | 数字 29 semibold，标签 15 |
| 海报标题 | 24 semibold，2 行 56 高 |
| 强调色 | `DokiTheme.accent` `#FB7299`；只用于今天、追、焦点提示，不做大面积渐变 |
| 背景 | 根页共享环境色（实际为青粉/内容色渐变）；日期板、舞台、海报是深色内容面 |
| 卡片表面 | 日期：白 5–10% 填充 + 1px 描边；**不用 Material 假装玻璃** |
| 圆角 | 舞台 28；日期 18；海报 16；徽标胶囊 |
| 焦点 | 3pt 白环 + 1.06 海报缩放；日期 1.02 + 反白；不用系统 plain 焦点底板 |
| 间距 | 页面左右 64；日期 gap 18；海报 gap 30；舞台与海报默认 40（可加 `posterGap` 缩到 20） |

浅色模式：根页仍是共享浅色环境；日期静止为白 72% / 黑字，聚焦近黑底白字；舞台仍是深色内容图 + 白字；海报标题近黑字 + 阴影。不把舞台改成白色卡片。

### 4.8 状态

| 状态 | 页面 | 焦点 |
|---|---|---|
| 冷启动加载、无缓存 | 页头正常；日期部数显示“—”；舞台深色骨架 + `正在读取放送表`；海报列 6 个骨架 | 今天格可聚焦；不进入空海报 |
| 有缓存、后台刷新 | 保留完整内容；trailing 下小字 `更新中…`；不清空、不闪白 | 保持当前焦点 |
| 空日 | 舞台：`这一天没有放送` + `← → 换一天`；海报列空 | 日期格仍可移动；↓ 无目标 |
| 失败、有缓存 | 保留上次内容；舞台底部一行 `离线 · 上次更新 21:04` | 正常浏览 |
| 失败、无缓存 | 舞台：`放送表暂时不可用` + `稍后自动重试`；海报列第一张为“重试”卡 | 下键到重试卡；Select 重新拉取 |
| 缺图 | 海报/舞台用 `fallbackGradient` + 番名；不空白、不删条目 | 正常 |
| 长标题 | 海报 2 行截断；舞台标题 2 行/Logo 限宽；提示不换行溢出 | 正常 |
| 评分缺失 | 舞台隐藏评分统计行；元信息不显示 `★ 0.0` | 正常 |
| 减少动态效果 | 无弹簧/交叉淡入；焦点状态直接更新 | 正常 |
| 减少透明度 | 舞台实色深底；日期/海报实色表面；保留 3pt 焦点环 | 正常 |

加载骨架不写假番名/假评分；空态不显示“重试”除非确实失败。自动刷新沿用现有 `refreshAfterActivation`，不新增手动刷新按钮。

### 4.9 可访问性

- 日期格 VoiceOver：`周一，11月9日，今天，6 部放送`；海报：`青之箱 第二季，已追，今日放送`；舞台作为静态组合，读标题/元信息/统计，不单独聚焦。
- 焦点顺序：日期轨 → 海报列；舞台不打断；侧栏打开时把内容 `accessibilityHidden`（现有壳已做）。
- 对比度：正文白 90% 对 #2A2E3D；次要文字不低于 62%；舞台文字只放在压暗区；不使用 40% 以下白字承载关键信息。
- 不只用颜色表达选中：反白填充 + 3pt 环 + 位置；今天有文字徽标，不只靠粉条。
- 支持粗体文本时不破坏 2 行标题/舞台标题；支持减少动态效果/透明度；不做自定义手势。

## 5. 数据与内容映射

> v2 使用 bgmlist 的 `broadcast` anchor（`R/<anchor>/P7D`）按 Bangumi ID 匹配；完整解析、时区、缓存和失败规则见 [CALENDAR_TIME_SOURCE](CALENDAR_TIME_SOURCE.md)。以下“不显示时刻”的条目按 v2 更新为“未匹配时不显示”。

### 5.1 live（Bangumi calendar）

- 日期窗口：`today ... today+6`，用 `Calendar.current` 的本地日界；`selectedCalendarDate` 归一化到 `startOfDay`。
- 每天条目：`catalogDays[weekday]` → `Subject`；按 Bangumi 原始顺序，展示时“我的追番优先、其余保持原序”；不按评分重排，避免每天顺序漂移。
- 部数：该日 `Subject` 去重计数；近 7 天总数去重计数。
- 我的追番：`followOverrides`/账号收藏集合与 `Subject.followState` 的现有判定；不要在视图里猜。
- 评分：`Subject.rating` 有值才显示；`totalEpisodes > 0` 才显示“全 N 话”。
- 时刻：v2 从 bgmlist 的 `R/<anchor>/P7D` 取，按 `sites.site == "bangumi"` 的 ID 精确匹配；换算成北京时间；未匹配/无可靠周播/已结束不显示。Bangumi 本身仍只有 `air_date/weekday`。
- 简介：`Subject.synopsis`，1–2 行；`暂无简介` 时不占一整行，可隐藏。

### 5.2 fixtures（模拟器/UI 测试）

- 用 `AiringEntry`：有 `Episode`、`airDate`、`availability`，可显示 `第 X 话 · HH:mm`、可播/计划。
- 日期窗口用 fixture 的 `referenceDate` 对齐，保证“今天”的 fixture 条目与 demo 日期一致。
- 空日/长标题/缺图可用现有 fixture 或 DEBUG 参数构造；不新增产品可见的调试按钮。

### 5.3 建议新增的模型辅助（不改业务协议）

- `CalendarDaySummary`：`date`、`weekday`、`subjects`、`followedCount`、`isToday`、`isEmpty`。
- `AppModel.calendarWindow`：live 用 `Date.now`，fixture 用 `library.referenceDate`；7 天。
- `AppModel.calendarDaySummaries`：一次计算，供日期轨/页头/舞台统计共用，避免 View 里反复过滤。
- `AppModel.calendarPrioritySubject(for:)`：追番优先，其次原序第一。
- `AppModel.calendarFocusedSubject`：根据 `calendarFocusID` 是日期还是海报返回对应 Subject。
- `AppModel.isCalendarFollowed(_:)`：复用现有 follow override/账号收藏判定。
- `AppModel.normalizeCalendarSelection()`：激活/跨日时，若 `selectedCalendarDate` 不在窗口内则回到今天；放在 `scenePhase == .active` 的现有刷新路径，不新增每页定时器。

时间层只新增 bgmlist 单请求 + 6h/48h 缓存（见 [时间方案](CALENDAR_TIME_SOURCE.md)）；不在每次焦点变化时拉详情/章节，不把 bgmlist 变成硬依赖。

## 6. 实施拆分（待确认后执行）

### Phase 1：结构与焦点（先能用）

1. `CalendarView.swift` 重写 sections：
   - `header`：`PageHeader(title: "放送日历", subtitle: dynamic)` + trailing 统计，`headerHeight: 155`。
   - `days`：7 个自定义 `TVWallItem`（222×96，gap 18），保留 `calendar-day-<timestamp>` ID；`focusScale: 1`，焦点态由内容绘制。
   - `stage+posters`：header 为 `CalendarFocusStage`（236 高）；poster 列 `DokiPosterTile` 236 宽 / cell 420 高；保留 `calendar-<subject.id>` ID；`fixedViewport: true`。
   - `onFocus`：日期 ID → `selectCalendarDay`；海报 ID → `calendarFocusID`；两者都更新舞台依据。
   - `onBoundary`：沿用 `model.wallBoundary`；首格左/日期上开侧栏。
2. 新组件（放 `App/tvOS/Screens/Calendar/`）：
   - `CalendarDayTile.swift`
   - `CalendarFocusStage.swift`
   - `CalendarStageBackdrop.swift`（如需独立模糊图；优先复用 `DokiArtworkView`/`PreparedBackdropImage`）
   - `CalendarPosterItem`（生成带 `追` 徽标的 `TVWallItem`；也可扩展现有 `.poster` helper 的 `badge` 参数）
   - 舞台标题若复用 `DokiTitleArtwork`，给它加一个默认 58 的 `fallbackSize` 参数（日历传 40），不改变现有调用；或舞台用本地标题视图，避免动共享组件。
3. `AppModel` 增加 5.3 的摘要/优先/追番辅助；`CalendarView` 不直接做业务过滤。
4. 时间层：`DirectBgmlistClient` + `BgmlistSchedule` 解析（只认 `P7D`）+ Bangumi ID 精确匹配 + 北京时间 + 6h/48h 缓存；海报左下角时间胶囊、舞台 `15:30 播出`、按时间排序。UI 测试用固定 fixture，实时 bgmlist 只做单独探针。
5. 先跑通：今天 → → 下一天 → ↓ 海报 → 舞台换 → Select 详情 → Menu 返回海报。截图暗色，检查一屏无纵向滚动。

### Phase 2：状态与视觉收尾

1. 加载骨架、空日、失败重试、离线缓存、缺图、长标题。
2. 浅色、减少动态效果、减少透明度、VoiceOver 标签。
3. 舞台图片交叉淡入/旧图保留；快速横扫取消过期加载。
4. 保存最终截图/录屏；更新 `CURRENT_STATE`/`WORK_LOG`，把最终 UI 规则回写 `PROJECT_SPEC` 的日历条目。

### Phase 3（可选，不在本次）

- v2 已加入周播时刻；当前集/逐集状态不做。Phase 3 再做“继续观看”、本地时间重排、时间轴/周视图。
- 周历/时间轴二级视图；筛选“只看追番”；Top Shelf/Up Next。都不进 v1。

### 测试与验证

- 保留既有 `calendar-day-*`、`calendar-demo-*`、`calendar-bgm-*` 选择器；`SmokeUITests` 的 `day.frame.height < 115` 仍成立（96）。
- 新增/更新 UI 测试：
  1. 初始焦点在日期格；右移后副标题/舞台标题变化。
  2. ↓ 进入海报；舞台标题与焦点海报一致；左右移动舞台跟随。
  3. Select 海报进详情，Menu 返回恢复该海报及舞台。
  4. 空日不显示上一日海报；失败有重试卡（可用 fixture/Debug 数据）。
  5. 浅色/减少透明度截图；日期/海报焦点环可见。
- 验证命令按 AGENTS：`xcodegen generate`（如新增文件）、纯编译用 `generic/platform=tvOS Simulator`；模拟器安装/UI 测试走 `scripts/tv-lane.sh verify`。证据放 `.local/artifacts/CALENDAR-REDESIGN-001/`，不重复复制截图。
- 真实 Bangumi 数据、真实图片、长标题、空/错、遥控器逐项走查；完整 UI 套件与真机按范围报告。

## 6.5 实装结果（2026-11-09）

已落地的文件（2026-11-11 TV-PAGES-IMPL-001 已修订普通态结构，现行规范以 PROJECT_SPEC 为准）：

- [CalendarView.swift](../../../App/tvOS/Screens/Calendar/CalendarView.swift)：七天日期轨、一行当日摘要、六列海报墙；普通态独立舞台与页面额外黑渐变已移除。
- [CalendarDayTile.swift](../../../App/tvOS/Screens/Calendar/CalendarDayTile.swift)：219×92 轻量日期格，“已选”与“当前焦点”分开表达，今天保留强调标/下划线。
- `CalendarFocusStage`：普通态 212 高舞台已删除；大图与简介统一交给共享作品预览。
- [CalendarTimesModel.swift](../../../Packages/DokiAppCore/Sources/DokiAppCore/CalendarTimesModel.swift)：bgmlist 6h/48h 缓存、Bangumi ID 映射、北京时间/跨星期、排序。
- [BgmlistSchedule.swift](../../../Packages/DokiCore/Sources/DokiCore/BgmlistSchedule.swift)：`R/<anchor>/P7D` 解析与 `DirectBgmlistClient`。
- `DokiPosterTile`：可选 18pt 时间胶囊；保留原海报几何与焦点环。

验证：

- DokiCore：**239 tests / 44 suites** 通过（含 6 项 bgmlist 解析/请求测试；live 测试单独开关）。
- live bgmlist：`items=114 airings=111`；与当前日历交集 75；截图显示 `10:00`、`周二 01:00` 等北京时间。
- 新 UI 测试 `CalendarTimesUITests` 通过：初始日期焦点 → ↓ 海报 → 卡片 accessibility label 含 `播出` → 右移换卡；两张附件截图。
- `CalendarTimesModelTests` 2 项通过：窗口/排序、北京时间与跨午夜星期。
- 已知未验：VoiceOver、完整旧 UI 套件、真实设备/overscan。减少透明度已重采通过；live 图片在 40 秒截图已加载。

**实装截图**：

- ![fixture dark](assets/calendar/02-implemented-dark.png)
- ![fixture light](assets/calendar/03-implemented-light.png)
- ![focused poster](assets/calendar/04-implemented-focus-dark.jpg)
- ![reduce transparency](assets/calendar/06-implemented-reduce-transparency.png)
- ![live bgmlist times](assets/calendar/05-implemented-live.png)

## 7. 验收清单

- [ ] 1920×1080 一屏内同时看到：页头、7 天日期、舞台、完整海报行（含标题），无纵向滚动。
- [x] 只有日期、海报两行焦点；舞台/页头/侧栏不抢焦点；初始焦点在“今天”（fixture/UI 测试）。
- [ ] 日期左右移动时副标题、舞台、海报列同步；无“明天/日期”重复。
- [x] 海报左右移动时舞台标题/背景跟随（UI 测试 attachments）；旧图保留到新图完成。
- [ ] Select 日期进海报、Select 海报进详情、Menu 返回恢复原焦点/舞台。
- [ ] v2：北京时间 15:30/16:00/20:30/22:30/22:45 正确；已完结特别篇不显示假时刻；未匹配条目无时间胶囊。
- [ ] v2：海报按时间升序；舞台显示 `15:30 播出`；跨星期样本显示 `周一 00:05 播出`，日期不漂移。
- [ ] 加载/空日/失败/离线/缺图/长标题/评分缺失均有明确画面（代码有路径；未逐状态截图验收）。
- [x] 深/浅色与减少透明度截图已通过；减少动态效果用于截图启动；3 米可读性仍需现场观看。VoiceOver 未验。
- [ ] 现有日历 UI 测试的 ID/路径不变；新增焦点/舞台/返回测试通过。
- [ ] 证据路径、截图数量、`CURRENT_STATE`/`WORK_LOG` 更新符合仓库规则。

## 8. 风险与待定

1. **高度风险**：155 + 96 + 18 + 236 + 40 + 420 = 965，内容区 990；换行/字体度量可能多 10–20pt。先按 `fixedViewport` 实装，若底部被裁，减舞台 236→220 或海报 236×354→230×345，**不要**改回纵向滚动。
2. **wall header 随焦点重建**：舞台是 header，焦点变化会触发 `sections` 重建。若实测发现 header 交叉淡入导致焦点抖动/重建 cell，把背景图/文案状态收进 `CalendarFocusStage` 的稳定 `@State`，不要在 `CalendarView` 外层换 `id`。
3. **Select 日期送焦点**：通过 `calendarFocusID` 强制 wall restore 可能与现有 restore 时序冲突；若冲突，保留“↓ 进入”，不新增延迟/手动 scroll（NAV-001 禁止）。
4. **“近 7 天”语义**：窗口是 `-2..+4`，不是固定周；页面标题保留“放送日历”，副标题不写“本周”。固定周视图另做 B 方向二级页。
5. **数据边界**：bgmlist 只补周播时刻，不替代 Bangumi 条目身份；未匹配/无可靠周播不显示；不判断“正在播出/第 N 话”。
6. **壳层确认**：保留现有头像/侧栏和根页共享环境色；日期板/舞台/海报用深色内容面，底部轻压暗。不另铺一层与内容无关的主题渐变；真机 overscan 需另验。
7. **深夜番窗口**：v2 已保留 `-2..+4`；跨星期用 bgmlist 的实际星期前缀（如 `周一 00:05 播出`），不能让日期和时刻互相矛盾。
8. **素材**：示意海报来自用户截图，仅内部对照；实装使用 Bangumi/TMDB 真实图片，不把示意图当验收截图。

## 9. 参考

- [Izuko TV](https://github.com/GrahamZen/izuko-tv)：Animeko 的 Android TV 第三方改版；README 的界面预览明确“探索、搜索、追番和新番时间表都是海报墙”，并说明“在海报上按确认，先看背景大图和简介，再按一次进详情页”。本方案借用其电视海报墙/焦点预览习惯，不搬 Android 布局。
- [Animeko](https://github.com/open-ani/animeko)：海报优先、大图背景、星期/条目为骨架；本方案保留信息骨架，换成 tvOS 一屏舞台。
- [Doki PROJECT_SPEC · Apple 原生 UI](../../PROJECT_SPEC.md#ui)：侧栏/内容墙/焦点复用、系统控件边界、交付检查。
- [Doki 当前 CalendarView](../../../App/tvOS/Screens/Calendar/CalendarView.swift)、[TVContentWall](../../../App/tvOS/Adapters/TVContentWall.swift)、[Formatting](../../../Packages/DokiCore/Sources/DokiCore/Formatting.swift)。
- [bgmlist](https://bgmlist.com) 的公开 on-air 接口；上游 [bangumi-data](https://github.com/bangumi-data/bangumi-data)（CC BY 4.0）。
- 用户提供的 1656×930 页面截图（未入库；仅用于本提案诊断）。
