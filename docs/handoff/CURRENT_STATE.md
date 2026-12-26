# 当前状态（唯一实时事实摘要）

> 最后更新：2026-12-26（`IOS-PLAYER-AI-DRAWER-REDESIGN-001` 重设计 iPhone 播放器看板娘陪看抽屉（横屏右浮窗与竖屏 Sheet）：改用原生 Liquid Glass 容器材质与右滑关闭手势、精简为单层真实头像顶栏+原生「更多」菜单（收纳微吐槽开关/前情回顾/新话题，消除红配绿工具栏并释放 ~46pt 正文视口）、底部升级悬浮胶囊输入栏（内置截帧快门）、新增 8pt 上下渐隐羽化与可折叠思考/工具过程头，并将附带纯文字灰条重构为影人/厂牌融合横滑迷你海报档案卡（支持不中断播放的追问与追番轻操作）；`DokiiOSTests/AICompanionIOSTests` 14/14 与横/竖屏 4 组终图实看全绿）。本文件严格保持短摘要（≤ 250 行）、批次详文与命令证据见 [WORK_LOG](WORK_LOG.md)，更早历史见 [WORK_LOG-archive](../archive/WORK_LOG-archive.md)。

## 1. 三端与共享模块状态

| 目标 / 模块 | 定位与核心实现 | 当前验证层级 | 已知缺口 / 未验项 |
|---|---|---|---|
| **Apple TV (`DokiTV`，tvOS 26.0+)** | 独立 tvOS App（1080p/4K）；原生焦点墙 `TVContentWall`、4K 客厅放映大厅放送页（无黑罩焦点剧照舞台、悬浮光学日期刻带、16:9 ON-AIR 横滑带与 Play 键直播）、AVKit 播放器（带值原生传输栏菜单 + Info 面板「章节 / 本集 / 选集」Tab + 纯文字左上角播放信息角标）、TopShelf、CoreText 精灵弹幕、圆角微晶格加载、影院厂牌殿堂与人物编年史 | `verified`（模拟器单元/UI 回归 + 真实联网/夹具深浅色终图实看） | 实体 Apple TV 4K 尚未用最新构建重装；完整集长播与全站 VoiceOver 待验 |
| **iPhone (`DokiiOS`，iOS 26.0+)** | 独立 iPhone App（全系自适应，暂不含 iPad 多栏）；`TabView` + 触摸 B 方案深色液态玻璃播放器、ON-AIR 放映台放送页（动态溶色焦点舞台、左上角点击/长按展开的扇形上下滑动日期转盘、时段幕章光纤时间轴与一周排片星盘）、离线缓存+弹幕快照、无头 `WKWebView` 嗅探、Widget/灵动岛、深彩影院详情与厂牌柔焦品牌画幕/16:9 展卷、人物编年史 | `verified`（模拟器单元/UI 回归 + 真实联网与夹具浅/深色终图实看） | 实体 iPhone 未重装；M8 实体机实网/5G/灵动岛验收暂未开启 |
| **Apple Silicon Mac (`DokiMac`，macOS 26.0+)** | 原生桌面客户端（`arm64`）；`NavigationSplitView`、广播导播台放送页（动态溶色 62/38 ON-AIR 监视器 + UP NEXT 队列、24h 悬停光轨、时段台/一周排片矩双视图与原生右侧 `.inspector` 快检抽屉）、`Settings`、`AVPlayerView` + 右侧 3-Tab 抽屉、悬浮小窗、菜单栏助手、本地视频挂弹幕、Spotlight、动态主题溶色厂牌页 | `verified`（本机 `DokiMacTests` 单元/离线快照 + `cua-driver` 后台真实联网实图 + `Personal` 增量 `-O` 安装包 `~/Applications/Doki.app`） | ad-hoc Debug 跑 `DokiMacUITests` 仍偶发 `SecurityAgent`（日常以 `cua-driver` 闭环） |
| **共享包 (`Packages/`)** | `DokiCore`、`DokiAI`、`DokiPlayback`、`DokiDanmaku`、`DokiAppCore`、`DokiUI`、`DokiVideoEnhance`（7 个纯 Swift 包，含 `DokiAITests` 与 `DokiUITests`） | `verified`（主机 `swift test` 全量通过） | `AppModel.swift` 仍较庞大，后续可继续按域解耦子模型 |
| **外部片源订阅与服务** | 主仓库与开源安装包零内置真实片源（见 [Sources/OnlineRules/README.md](../../Sources/OnlineRules/README.md)）；三端多聚合 HTTPS 订阅（兼容 Doki / Animeko `mediaSources` / MacCMS，自动跳过 BT/RSS）、`doki://subscribe` 预览确认、全构建档位可选默认订阅注入；Bangumi 两档纯 Swift 路线（云端加速/官方直连）+ TMDB-First + 弹弹play + `SyncServer` v4（含 `source_subscription`） | `DokiCore`/`DokiAppCore`/`SyncServer`/三端构建与视觉快照均通过；安装包零内置规则已核验 | 尚未配置线上外部聚合链接进行端到端实网订阅拉取与实播验收；全端已移除 Doki Connect、Go ECH 与发送弹幕 |

## 2. 构建与平台基线（开源友好 + 无风扇限核）

- **系统与设备基线（ADR-271）**：三端最低系统统一 **`26.0`**（原生 Liquid Glass / Apple 低延迟超分 API），基于最新正式版 **Xcode 27.3 / iOS 27.3 / tvOS 27.3 / macOS 27.3** SDK 构建验证；支持全系 iPhone（iOS 26.0+）、Apple Silicon Mac（macOS 26.0+）与 Apple TV（tvOS 26.0+），本机已同步升级至 **iOS 27.3 / tvOS 27.3** 模拟器运行时；`project.yml` 已剥离硬编码 Team ID 改为 `.local/Signing.xcconfig` 可选注入，lane 脚本自动匹配最新可用模拟器。
- **Xcode / CLI 限核**：本机 Xcode 并发编译数已设为 `4`（`IDEBuildOperationMaxNumberOfConcurrentCompileTasks = 4`）；`tv-lane.sh` / `ios-lane.sh` / `mac-lane.sh` 共用 `scripts/lib/lane-common.sh`，默认 `-jobs ${DOKI_BUILD_JOBS:-4}`、`COMPILER_INDEX_STORE_ENABLE=NO` 且以 `nice -n 10` 降级编译优先级，避免无风扇 M2 过热卡顿（高配机型可覆盖 `DOKI_BUILD_JOBS`）。
- **配置分层**：[`project.yml`](../../project.yml) 已关闭未使用的 `ENABLE_PREVIEWS` / `ENABLE_DEBUG_DYLIB` / `SWIFT_EMIT_LOC_STRINGS`；`Personal` 改用 `SWIFT_COMPILATION_MODE: singlefile` + `dwarf`（增量 `-O`）；仅 `Release` 保留 `wholemodule` + `dwarf-with-dsym`；新增只编 App 的 `DokiMacApp` scheme；全仓已移除 Go ECH 静态库编译与链接，回归纯 Swift 构建，`Embed built-in relay configuration` 位于 `postCompileScripts`。
- **实网 Opt-in 管理**：三端均配有 `scripts/{tv,ios,mac}-opt-in-tests.txt` 并支持 `--skip-opt-in`，与代码中 `XCTSkipUnless` 保持同步校验。

## 3. 近期关键变更（近 12 批）

| 日期 | 任务 ID | 状态 | 一句话摘要 | 详情 |
|---|---|---|---|---|
| 2026-12-26 | `IOS-PLAYER-AI-DRAWER-REDESIGN-001` | `verified` | 重设计 iPhone 播放器看板娘陪看抽屉（横屏右浮窗与竖屏 Sheet）：改用 `iosPlayerGlassSurface` 原生 Liquid Glass 容器+右滑关闭手势、精简单层真实头像顶栏+原生 `⋯` 菜单（收纳微吐槽开关/前情回顾/新话题，移除红配绿双层 Chrome 释放 ~46pt 高度）、悬浮胶囊输入栏（左侧内置截帧快门）、8pt 上下羽化消息流+可折叠思考/工具过程头+`.subheadline` 紧凑 Markdown 排版，并将附带纯文字灰条升级为影人/厂牌融合横滑迷你海报档案卡（支持不中断播放的追问与追番状态轻操作）；`DokiiOSTests/AICompanionIOSTests` 14/14 与横/竖屏 4 组终图实看全绿 | [WORK_LOG](WORK_LOG.md) |
| 2026-12-26 | `SEARCH-QUICK-EXPLORE-ROUTE-001` | `verified` | 修复 iOS/macOS 搜索页「热门探索」标签点击走字面关键词搜索导致 `2026新番` 0 结果空态与题材结果错位：引入共享 `SearchQuickExploreItem`、`SearchBrowseShortcut` 与 `AppModel.openCatalogWithYear`/`openQuickExplore`/`openSearchBrowseShortcut`，题材胶囊（`# 奇幻` 等）在搜索导航栈内直达 `TagBrowseView`（`filter.tag`），年份胶囊（`calendar` 图标 `2026新番`）直达片库年份筛选并修复 macOS 空态死循环按钮；手动输入年份/季度新番或已知题材/`#标签` 时结果顶展示直达筛选条；`DokiAppCore` 282/282、iOS `IOSDesignSystemTests` 26/26、macOS `BrowseModelTests` 14/14 + `BrowseRenderingSnapshotTests` 1/1、iOS 真实联网浅/深色终图与 macOS 快照实看全绿 | [WORK_LOG](WORK_LOG.md) |
| 2026-12-26 | `IOS-AI-SEARCH-RECALL-001` | `verified` | 升级 iPhone AI 聚合搜索语义召回：Prompt 覆盖圣地巡礼/地名/主题曲/名台词/梗并默认二次元优先联想、极速空候选自动深度思考兜底、缓存升 `v2`、Bangumi 核验全失败报错可重试、iOS 搜索回车强制重搜且空态提供「重新联想」；`DokiAI` 35/35、`DokiAppCore` 279/279、真联网 DeepSeek+Bangumi 5/5（小豆岛/大洗/秩父/红莲华/兵库北）、iOS 13/13 与终图实看全绿 | [WORK_LOG](WORK_LOG.md) |
| 2026-12-26 | `IOS-SEARCH-EMPTY-POLISH-001` | `verified` | 移除 iOS 搜索空态中重复的空闲「片源直搜」行，修正「下方→上方分类范围」文案，并在未开启 AI 时提供引导说明与一键「开启 AI 聚合搜索」主胶囊；`EntitySearchTests` 9/9、iOS `AICompanionIOSTests` 13/13 与浅/深色终图实看全绿 | [WORK_LOG](WORK_LOG.md) |
| 2026-12-26 | `IOS-SEARCH-AI-STUDIO-VA-001` | `verified` | 根治搜索声优偶发「找不到」（禁 30s 失败退避、客户端与 Relay 均不缓存空搜索页、三端等待双通道完成再判空、395 组简体→日文汉字与声优非 career 兜底）、补齐全部 20 家精选与任意 Bangumi 厂牌透明 Logo、升级动态「热门厂牌与影人」与「换一批」，并新增 iPhone 端可选 AI 搜索（顶栏切换 + 设置页开关/缓存清理，结果页最顶端单开「AI 搜索结果」实名落地行）；主机 1,037/1,037、iOS 14/14 + 真联网 1/1、macOS 13/13、tvOS 4/4 与终图实看全绿 | [WORK_LOG](WORK_LOG.md) |
| 2026-12-26 | `IOS-AI-SEARCH-SCRIM-FIX-001` | `verified` | 移除搜索浮层下方的分段灰色暗幕彻底消除顶栏下方上下硬切分界线，并清理搜索结果摘要中的 Markdown 星号/反引号标记，同时保留顶层独立浮层与流畅性能优化；iOS 12/12 + UITest 1/1 与浅/深色终图实看全绿 | [WORK_LOG](WORK_LOG.md) |
| 2026-12-26 | `IOS-AI-SEARCH-PERF-001` | `verified` | 消除 iOS 看板娘轻搜索弹出与输入掉帧：搜索面板移出 `.safeAreaInset(edge: .top)` 改为顶层 `ZStack` 独立浮层（背后消息流与顶部模糊带零重排），`query`/`FocusState` 下沉至面板内部隔离主视图重算，去除第三层 `.regularMaterial` 改用零重影高对比实面浮卡 + 柔和轻暗幕，同步聚焦且搜索态屏蔽键盘对底栏/主列表挤压；iOS 12/12 + UITest 1/1 与浅/深色终图实看全绿 | [WORK_LOG](WORK_LOG.md) |
| 2026-12-26 | `IOS-AI-UNIFIED-TIMELINE-001` | `verified` | 将 iOS 看板娘升级为 Muse 式全局单一主对话流：移除多会话历史列表，左上角改为顶栏原地液态玻璃轻搜索（命中滚动直达+樱花脉冲高光）、右上角改为原地软切「新话题」分隔线（可撤销、跨 4 小时/跨日/换番自动落线截断模型上下文）、旧多会话零丢失自动合并迁移、支持单条消息长按删除；播放器陪看同源写入主时间线并在陪看抽屉按当前番剧切片展示（同番跨集不断上文）、详情半屏保留主时间线不清空；`DokiAI` 33/33、`DokiAppCore` 272/272、iOS 12/12 + UITest 1/1、macOS 构建与浅/深色终图实看全绿 | [WORK_LOG](WORK_LOG.md) |
| 2026-12-26 | `IOS-AI-HISTORY-DRAWER-001` | `verified` | 重设计 iOS 看板娘历史对话为左侧滑出液态玻璃侧边栏 `IOSAIConversationsDrawer`：解决点左上角 `=` 却从底部弹出半屏卡片的空间割裂与 `.insetGrouped` 排版杂乱（重复大头像、脏粉选中底、底部补丁文案）；新增实时搜索过滤、时间分组（今天/昨天/最近 7 天/更早）、多角色按需 14pt 微徽章、柔和圆角选中胶囊+3pt 樱花左竖条、原生左滑红底删除+长按重命名/删除（补齐持久化 `AICompanionModel.renameConversation`）与底部看板娘/模型/设置锚点；`DokiAppCore` 271/271、iOS 单元/快照 12/12 + 左滑删除 UITest 1/1、macOS 构建与浅/深色终图实看全绿 | [WORK_LOG](WORK_LOG.md) |
| 2026-12-26 | `IOS-AI-STREAMING-UX-PERF-001` | `verified` | 重构 iOS 看板娘流式思考/工具面板并消除页面掉帧与思考区消失跳动：在 `AICompanionModel` 新增独立 `@Observable` 热通道 `AIActiveStreamState`（66ms 节流只刷当前流式行、多轮思考 `\n\n` 分段），移除全屏玻璃流式模糊动画/头像离屏模糊/双份扫光遮罩与逐像素 `offsetY` 滚动监听；将思考与工具查询合并为持久挂载单头部 `IOSAIProcessSection`（消除双排三点与“深度思考中+正在生成回复”矛盾叠放、工具调用期间展开的思考内容原地保留不消失），思考展开区改用限高按段渲染+顶部羽化独立滚动 `IOSAIReasoningScrollBox` 并同步更新播放器陪看抽屉；`DokiAppCore` 主机 270/270、iOS `AICompanionIOSTests` 12/12、macOS 构建与浅/深色终图实看全绿 | [WORK_LOG](WORK_LOG.md) |
| 2026-12-26 | `AI-AGENT-SYSTEM-OVERHAUL-001` | `verified` | 系统性治理看板娘工具调用与卡片输出全链路：补齐 `SubjectSearch` 日文新字体↔简体折叠与人物/厂牌别名字段根治 `豊崎愛生` 等人物卡被截断；`get_character_or_person` 与 `get_studio_works` 新增全量追番台账精确交集与 `only_user_watched`，`get_user_library` 支持题材/个人评分/排序，全面消除盲取 `.first` 与空参兜底错卡；重构 `selectRelevantCards` 为全类型正文接地 + 单主模块收敛策展器（`.credit`/`.studio` 不再被 `.detail` 拆散、专题卡去重、历史卡片锚点限窗 2 轮），iOS 落地人物/厂牌一体档案卡；主机 925/925、iOS 11/11、真实 DeepSeek 9 场景端到端 9/9、macOS 构建与终图实看全绿 | [WORK_LOG](WORK_LOG.md) |
| 2026-12-26 | `IOS-AI-CHAT-SCROLL-OFFSET-001` | `verified` | 根治 iOS 看板娘聊天页首次进入或切换对话时消息全部上移、画面空白需滑动才显示的缺陷：`LazyVStack` 在 45pt 短气泡与 1500pt+ 巨型富卡片混排时虚估前序短消息高度导致 `contentSize` 膨胀 +1450pt 把全部内容推到视野外，改为确定性 `VStack` + 30 条尾部窗口化（顶部「查看更早消息」按需展开）、会话级 `.id(scrollSessionID)`、脱离动画事务挂载与首次几何回调精准锚底/过冲回正，并消除 `onScrollGeometryChange` 逐像素重绘；`AICompanionIOSTests` 10/10（8 组几何+视口像素非空断言）、`DokiAI` 33/33、`DokiAppCore` 268/268 与真实模拟器+夹具终图实看全绿 | [WORK_LOG](WORK_LOG.md) |

## 4. 下一步与明确缺口

1. **实体机覆盖重装**：待用户授权后按需重装实体 Apple TV 与实体 iPhone，并按需开启 M8 真机联调（实网破盾、长播、灵动岛/Widget）。
2. **Mac UI 自动化签名**：若需高频跑 `DokiMacUITests`，待 Apple Developer 协议生效后为 Debug 切换 Automatic 签名以消除 `SecurityAgent` 弹窗。
3. **共享层持续解耦**：后续可按需继续将 `AppModel.swift` 拆分为独立 `@Observable` 子模型并评估把 `App/AppleShared` 沉淀进 Swift Package。
