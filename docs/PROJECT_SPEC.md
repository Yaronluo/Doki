# Doki 项目规范（唯一有效功能、架构、UI 与验收规范）

> 最后修订：2027-01-02（`BROADCAST-SCHEDULE-ACCURACY-001` 落地三层权威放送日程融合——AniList `AiringSchedule` 单话精确时刻/话数/停播感知 + `bgmlist` 双端点 `onair`/当季 `archive` + Bangumi 兜底、北京时间自然日 `00:00` 归天、严格未开播过滤与三端话数/首播徽标及「本季即将开播」预告区 ADR-316；此前完成 `THREE-PLATFORM-BROADCAST-CHRONICLE-001` ADR-315、`MAC-SIDEBAR-TAB-CROSSFADE-001`、`STUDIO-LOGO-TMDB-WIKIDATA-001` ADR-313、`STUDIO-HERO-LOGO-SEAM-001` ADR-312 与 `DISCOVER-AI-CONTEXT-FIX-001` ADR-314）。工程与授权纪律见 [AGENTS](../AGENTS.md)，实时进度与未验缺口见 [CURRENT_STATE](handoff/CURRENT_STATE.md)，构建与测试命令见 [SETUP](SETUP.md)。历史方案与早期设计提案已归档在 [docs/archive/](README.md#只读历史归档按需追溯) 与 [HISTORY](HISTORY.md)，不作为现行指令。

<a id="scope"></a>

## 1. 产品与范围

- **目标平台与系统版本（ADR-271）**：面向开源发布，支持三端 Apple 原生客户端——**Apple TV（tvOS 26.0+，1080p & 4K HDR）**、**全系 iPhone（iOS 26.0+，自适应横竖屏与各屏幕尺寸，`402×874pt` 作为离屏快照基准画布）** 与 **Apple Silicon Mac（macOS 26.0+，`arm64`，自适应 `≥ 960×620pt` 窗口至全屏及外接显示器）**；全部目标基于最新正式版 **Xcode 27.3 / iOS 27.3 / tvOS 27.3 / macOS 27.3** SDK 构建验证。最低系统保持 **26.0**（三端核心界面深度依赖 Liquid Glass 与低延迟超分等 OS 26+ 原生 API，不维护旧系统分支）。**暂不适配 iPad 专属多栏布局（`TARGETED_DEVICE_FAMILY` 保持 `"1"`）、Intel Mac 与 1x 非 Retina 屏。**
- **独立运行定位**：三端均直接访问 Bangumi、TMDB（直连或自建 Cloudflare Relay）、弹弹play 开放网络与用户订阅的外部聚合片源，日常使用不依赖 Hub、NAS 或常驻后台。可选接入个人自建 `SyncServer` v4（`/v2/sync`）同步跨端播放进度、片源订阅链接与观影偏好。**全端已移除 Doki Connect（投屏走系统隔空播放 `AVRoutePickerView`）与发送弹幕功能。**
- **数据权威分工**：条目/分集身份、系列关系、用户评分/收藏/吐槽与追番同步以 **Bangumi** 为基准；视觉封面、无字横竖海报、分集剧照、厂牌 Logo 与中文简介/标语采用 **TMDB-First（ADR-262）**，IMDb 不直接接入。
- **平台特色能力**：
  - **Apple TV（tvOS）**：远距离遥控器焦点墙、AVKit 播放器（原生传输栏菜单 + Info 面板「章节 / 本集 / 选集」）、TopShelf 扩展、HLG 高光增强与 CoreText 精灵弹幕。
  - **iPhone（iOS）**：4+1 影院导航（含悬浮搜索球）、B 方案液态玻璃全屏播放器、MP4/去广告 HLS 离线缓存与弹幕快照、无头 `WKWebView` 隐式嗅探、含弹幕截图、桌面/锁屏 Widget、灵动岛与 `bgmlist` 开播提醒。
  - **Apple Silicon Mac（macOS）**：`NavigationSplitView`、全键盘流与右键菜单、`AVPlayerView` + 右侧 3-Tab 抽屉、带弹幕置顶悬浮小窗、菜单栏常驻助手、本地视频挂载弹幕、Spotlight 索引与实时动态主题溶色。
- **明确不做**：BT/PT、磁力、做种、服务端视频转码、ASS 烧录与发送弹幕。

<a id="architecture"></a>

## 2. 运行架构与代码归属

```text
tvOS / iOS / macOS 原生页面与播放器宿主
  → Packages/DokiAppCore（AppModel 家族、AICompanionModel、PlayerViewModel、Catalog/Discover/Sync/Offline 模型）
  → Packages/DokiCore（Bangumi / TMDB / 弹弹play / 维护源协议、匹配、SQLite WAL 缓存与 Outbox）
  → Packages/DokiAI（多主流模型 API 协议、SSE 流、动态模型发现与凭据脱敏）
  → Packages/DokiPlayback（状态机、检查点、HLS 去广告、并发 Range 与本地回环代理）
  → Packages/DokiDanmaku（调度器、轨道碰撞、去重折叠、简繁转换与媒体时钟平滑）
  → Packages/DokiUI（跨端视觉令牌、Metal 微晶格加载、影院厂牌画幕、影人斜向海报墙）
  → Packages/DokiVideoEnhance（AOT 预编译 Metal 函数常量特化、Winograd ArtCNN F16/F32、Apple ML SR / MetalFX / 硬件时域降噪、EDR/HLG 杜比视界 8.4 动态元数据与 BT.2390 HDR→SDR 映射）
```

| 位置 | 职责与边界 |
|---|---|
| `App/tvOS` + `App/TopShelf` | tvOS 客户端：焦点墙（`TVContentWall`）、AVKit 播放器（原生传输栏菜单与 Info 面板 Tab）、TopShelf 与音频会话协调 |
| `App/iOS` + `App/Widget` | iPhone 客户端：4+1 导航、深彩沉浸首页/详情/厂牌/影人专刊、B 方案液态玻璃播放器、离线包、Widget 与灵动岛 |
| `App/macOS` | macOS 桌面客户端：`NavigationSplitView`、`Settings`、`AVPlayerView` + 抽屉、悬浮小窗、菜单栏助手、本地挂弹幕与 Spotlight |
| `App/AppleShared` | iOS/macOS 共享适配层：Bangumi 图片路由、`DokiCelReveal.metal` 着色器、动态取色、`WKWebView` 嗅探、含弹幕截图、外挂字幕、Metal 画布与共享设置页 |
| `App/SharedResources` | 三端共用资源：Demo 媒体、共享图片与开源许可（不内置任何真实片源站点规则） |
| `Packages/DokiCore` | 平台中立模型、直连客户端、规则解析与匹配、弹幕取数/缓存、`DokiCatalogDB`/`DokiUserDB` SQLite WAL 与账号队列 |
| `Packages/DokiAI` | 平台中立多模型 AI 协议层（DeepSeek / OpenAI Responses / Claude / Gemini / 兼容网关 / Ollama / Apple 端侧）、SSE 流解析与连接诊断 |
| `Packages/DokiAppCore` | 跨端业务与播放状态机（零 UIKit/AppKit/SwiftUI 依赖），通过 `PlatformEnvironment` 注入平台能力 |
| `Packages/DokiPlayback` | 播放时间轴、检查点、自动连播、跳过片头片尾调度、HLS 去广告与本机回环媒体代理 |
| `Packages/DokiDanmaku` | 弹幕规范化、来源分桶/偏移、滚动/固定轨道调度、媒体时钟平滑与本地简繁转换 |
| `Packages/DokiUI` | 跨端共享 SwiftUI 视觉/动效底座（含 `DokiUITests` 主机单测） |
| `Packages/DokiVideoEnhance` | 原生 FP16 Metal 实时画质增强 v3（预编译 `.metallib`、函数常量零分支特化、`MTLBinaryArchive` 缓存、Winograd ArtCNN C4F16/C4F32、Apple 低延迟 ML / MetalFX / 时域降噪、协方差色度重建、去振铃、3 档去色带、EDR/HLG 杜比视界 8.4 动态元数据、BT.2390 HDR→SDR 映射、自动去黑边、软字幕解耦与分屏对比） |
| `SyncServer` | 可选轻量跨端进度/偏好同步服务端（Python 3 + SQLite WAL，`/v2/sync`），支持独立设备令牌与定时只读备份 |
| `scripts/cloudflare` | Cloudflare Worker 中继代签脚本（TMDB/弹弹play 代签 + Bangumi GET/`POST /v0/search/{subjects,persons,characters}` 边缘 SWR 缓存） |
| `Server` | 历史 Hub 参考代码，不作为任何端运行依赖 |

工程由 `project.yml` + XcodeGen 生成，严禁手改 `project.pbxproj`。全仓启用 Swift 6 与 `SWIFT_STRICT_CONCURRENCY: complete`。

<a id="contracts"></a>

## 3. 领域身份、直连接口与网络边界

- **实体分层与多源容灾（ADR-294）**：Bangumi `Subject`/`Episode`、纯 TMDB 条目（`tmdb-tv-*`/`tmdb-movie-*`）、片源直搜逃生条目（`direct-*`）、站点 `OnlineSourceSubject`/`OnlineSourceEpisode`、临时 `ResolvedAsset`、`PlaybackRoute`/会话与弹弹play 弹幕库 ID 严格分离；临时 CDN URL 永不充当稳定身份。客户端 `BangumiRoutePolicy` 内置全局熔断器（`closed`/`open`/`halfOpen`，连续失败后 0ms 快切备源，支持手动探活恢复）；Cloudflare Relay 对无凭据 `POST /v0/search/subjects` 规范化 JSON 哈希缓存并提供 7 天 `stale-if-error`；Bangumi 故障时放送页由 `bgmlist` 独立建表，搜索/热门/片库筛选/详情/分集/演职员/相似推荐由 TMDB 兜底（保留未映射 `tmdb-*` 条目并支持弹弹play 标题匹配与后续自动归并至 `bgm-*`），三端搜索页另提供「片源直搜」逃生入口；`SyncServer` v4 新增 `collection_state` 与 `watched_episode` 跨端同步，使追番与已看台账脱离 Bangumi 单点可用，Bangumi 恢复后由 Outbox 自动补写。
- **可选登录与冷启动（AUTH-OPTIONAL-001/002）**：新安装提供 Bangumi 登录（邮箱+验证码 / 个人令牌）与“暂不登录，继续使用”；已保存令牌冷启动直接展示本机内容并在后台校验，永不阻塞首屏；网络失败保留缓存身份，401/过期仅结束远端身份并在账号入口提示重登；显式退出/跳过清除本机令牌并作废在途任务。密码永不落盘。
- **账号隔离与本机优先**：播放历史按设备保存（未登录/退出后仍可续播与管理）；Bangumi 收藏、评分（1–10 分/半星）、短评（≤ 380 字）、标签、私密开关与分集已看按账号分区并通过持久 FIFO Outbox 合并写回；写入前读现有收藏保留未改字段，游客本机标记须用户确认后导入。
- **安全与隐私边界**：Bangumi 网络路线收口为纯 Swift 两档（云端加速完整 12s 超时 + 真实故障冷却 60s 回退官方直连 / 仅官方直连，已移除 Go ECH 与 `agm.lat` 公共镜像，ADR-301）；账号 `Authorization`/`Cookie` 仅发往 Bangumi 官方域或用户/内置可信加速根域，绝不转发给第三方片源站；服务连接检查为有界只读请求并按凭据 revision 隔离；重定向最多 3 跳且跨源丢弃凭据与签名头；官方直连模式严格不回退备选图床；日志与错误提示自动脱敏。
- **角色声优媒介隔离**：`/v0/characters/{id}/persons` 保留 `subject_type`，角色页「声优」只收动画/游戏配音、不混入真人电影演员；详情角色卡副标支持展示多位声优（最多 2 位加「等」）。角色页声优卡的作品数明确标示为本角色统计范围（「本角色 动画 7 部 · 游戏 2 部」/「本角色 动画 7 · 游戏 2」），避免被误读为声优生涯总作品数。
- **人物配音作品合并（ADR-278）**：人物页在 `/v0/persons/{id}/subjects`（Bangumi 仅返回制作人员/staff 条目，如主题歌演出、导演）基础上并发合并 `/v0/persons/{id}/characters` 中 `subject_type = 2` 的动画配音角色关系，按条目 ID 去重并以 `CreditStaffRoleHelper` 合并排序职务（如「主角 · 主题歌演出」）；角色查询失败不阻塞制作人员条目（公司该接口返回空数组，不按 `type == 2` 跳过，避免 Bangumi 误标为公司的个人声优如梅田修一朗丢失配音作品）；角色条目缺失的封面/年月/评分首屏按条目 ID 降序自动补全 48 部，下滑进入更早未补全条目时每批 24 部自动继续补全（iOS 时间轴/海报墙与 Mac 编年史/海报墙按可见未补全条目触发，tvOS 按焦点或加载控件触发；整批失败退避 16 秒后自动重试），并持久化缓存。
- **在追、追更与三层精确放送表语义（ADR-277 / ADR-307 / ADR-316）**：三端放送页「我的在追 / 只看在追」、日期在追粉点、海报/时刻表卡片「在追」标记、macOS 菜单栏追更排期与发现页「追更时刻表」仅统计当前处于**在看**状态的作品（Bangumi 收藏 `type = 3` 或本地 `.watching` override）；「想看 / 看过 / 搁置 / 抛弃」保留在片库台账与「想看清单有动静」中，不计入在追或个人追更；无在看作品时退化为全站放送 / 今日放送时刻。放送时刻与归日采用三层免费公开源融合：① **`bgmlist` 双端点合并（第一权威）**（`onair` + 当季及换季邻季 `archive/{YYYYqN}`，提供日本地上波正式 `begin`/`broadcast`/`end`，与详情页 Bangumi 保持严格一致，缓存键 `bgmlist-onair-v2`）；② **AniList GraphQL `AiringSchedule`（补缺与同日话数增强）**（免 Key，`-3d ~ +18d` 单话时间戳与话数，仅补全 `bgmlist` 未收录条目与长篇同日话数，不覆盖地上波首播日）；③ **Bangumi `/calendar` + `/v0/episodes` 兜底**（保留国漫/欧美番/经典长篇）。三端统一按**北京时间自然日 `00:00–23:59`** 重新归日（消除 Bangumi 过时星期与跨午夜串天），严格过滤首播日晚于目标日的未开播新番（并统一呈递页底「本季即将开播」预告区与时间线 `首播 · 第 1 话` / `第 N 话` 徽标），顶部横幅默认手动切换不自动轮播；针对换季完结滞后继续由 `CalendarCompletionPolicy` 保守剔除已完结作品并后台静默限流核对稀疏条目。
- **我的追番排序（ADR-281）**：三端「我的」页我的追番的「最近活动」在全部 / 在看 / 今日放送 / 想看 / 已看 / 搁置 / 抛弃七个分类一致生效，按「本机播放进度更新时间、Bangumi 收藏 `updated_at`、本机追番/标记已看操作时间」三者最新值降序；时间相同按今日放送优先，再按标题 `localizedStandardCompare` 与条目 ID 稳定兜底；「名称」按标题升序并以条目 ID 稳定兜底。本机操作时间按账号 scope 持久化，同步前即时生效。
- **我的追番空态（ADR-282）**：三端「我的追番」空态由共享 `AppModel.libraryEmptyStateSpec` 驱动图标、标题、说明与主/次操作：整库为空区分未登录（主操作登录 Bangumi，次操作片库找番）、登录失效（重新登录 Bangumi）与已登录无收藏（片库找番）；库非空时各分类给出独立原因与下一步——今日放送在日程已加载时显示「今天没有追番放送」并引导查看全站放送或回到全部追番，日程未加载或 `catalogError` 时显示「暂时无法确认今日放送」并提供重新加载；在看按有无想看引导想看清单或片库；想看引导片库；已看引导在看或全部；搁置与抛弃各自拥有独立空态（「没有搁置的番」/「没有抛弃的番」），引导回到全部并可在有在看时提示看看在看。iOS 主按钮为黑胶囊、次按钮为轻玻璃胶囊；macOS 使用原生 `.borderedProminent` / `.bordered`；tvOS 保持单焦点主操作并以顶部筛选条作为次入口。
- **我的追番分类（ADR-310）**：三端共享 `LibraryFilter` 拆分为 `全部 / 在看 / 今日放送 / 想看 / 已看 / 搁置 / 抛弃` 七个独立分类，`paused` 与 `dropped` 互不混入；`libraryCounts` 分项统计，卡片 `statusLine` 与状态标签分别显示「已搁置 / 搁置 · …」与「已抛弃 / 已抛弃 · …」；Mac 账号页「追番概览」分段条与瓦片、`--demo-large-library` 夹具（搁置 7 / 抛弃 3）及 AI `get_user_library`（`filter: dropped`、`counts.dropped`）同步对齐。
- **片库筛选契约（ADR-283）**：三端共享 `CatalogLibraryQuery` 与 `CatalogLibraryModel`；题材/形式/年份与季度/最低评分/最少评分人数分别下发 Bangumi 空关键词 `POST /v0/search/subjects` 的 `filter.tag` / `meta_tags` / `air_date` / `rating` / `rating_count`（检索窗口 1,000 条）。「最新」走 `/v0/subjects?sort=date`，只支持年份/季度；与题材、形式、最低评分、最少评分人数冲突时自动切回热度排序并显示明确提示。公开目录请求不携带账号凭据，Bangumi 未授权时忽略 `filter.nsfw` 且不返回 R18，因此分级内容只提供「仅安全内容（默认）」：请求恒发 `filter.nsfw=false`，旧缓存中的「包含全部内容 / 仅限 R18」归一化回安全策略，三端界面不再提供无法兑现的分级选项。「隐藏已追番」按实时账号收藏与本地追番 override 过滤已加载行（收藏同步与本地追番变化即时生效），快照写入与回放同样复筛；客户端过滤导致可见行不足一行时自动连续翻页（单批最多 10 页），仍有后续数据但当前可见为空时提供「继续加载」，不得显示不可恢复的假空态。
- **多实体统一搜索契约（ADR-302 / ADR-305）**：三端搜索页共享 `SearchScope`（`全部 / 番剧 / 厂牌 / 声优 / 制作人员 / 角色` 6 档）、`SearchEntityResult`、`EntitySearchMatcher` 与 `AppModel.searchForCurrentScope`；「全部」态并发检索 `POST /v0/search/subjects`、`POST /v0/search/persons` 与 `POST /v0/search/characters`（任一通道失败互不阻塞，且全通道均为空但任一通道报错时显式报错重试而不误报「找不到」；搜索请求不写入 30s 失败退避且客户端与 Cloudflare Relay 均不缓存空数组结果，简体人名自动补充日文新字体汉字兜底与声优非 career 兜底）。本地 20 家精选厂牌全部内置经核验的透明 Logo URL（所有任意 Bangumi 厂牌同步接入 `StudioLogoResolver` + TMDB 检索），并融合当季在播/热门/用户追番实时信号、按日轮换与手动「换一批」动态驱动「热门厂牌与影人」（扩充至 22 位验证创作者）。点击结果按 `curatedStudioID` / `type == 2` / `character` 自动直达厂牌殿堂（`.discoveryStudio` / `.studioPerson`）、影人专刊（`.credit(_, false)`）或角色档案（`.credit(_, true)`）。iPhone 端额外提供用户可选开关的 **AI 搜索**（默认关闭，搜索页顶栏一键切换并在设置页管理开关与 7 天本地缓存）：开启后在搜索结果页最顶端（Scope 栏正下方、普通搜索结果之上）独立呈现一行「AI 搜索结果」，覆盖中/日文声优名、外号/绰号、厂牌俗称与番剧描述语义扩展，且所有结果均与 Bangumi/精选真实条目实名校验落地、零编造 ID。`bgm-archive` 与 Cloudflare Relay 同步补齐 `characters_fts`、`/v0/search/characters`、简体↔日文汉字查询变体、空结果防缓存与人物搜索 `name_cn` 字段，客户端解码层采用逐条容错解析防止个别畸形 Bangumi 条目打断整页结果。

<a id="ui"></a>

## 4. Apple 原生 UI

### 4.1 原生原则与平台差异

- 优先复用各平台系统控件与容器（材质、焦点、勾选、自动隐藏、键盘与返回归系统宿主），不把系统叶控件套进自绘大卡片冒充原生菜单，不把普通内容卡全部玻璃化。
- tvOS、iOS（iPhone）、macOS（Apple Silicon）分别遵循本平台交互范式，不互搬布局，也不将 tvOS 特定控件规避规则外推到 iOS/macOS。

<a id="ui-navigation"></a>

### 4.2 tvOS（Apple TV）核心组件与布局

- **统一导航与焦点**：左上头像 + 可收起透色磨砂侧栏，按「搜索 / 发现 / 番剧库 / 日历 / 我的」五个内容目的地 + 分隔线后「设置」排列（原「追番」已并入「我的」）。各浏览页共用 `TVContentWall` / `TVFocusRoot` 公共焦点祖先与逻辑行列，弹层为独立焦点岛。
- **背景与色板（ADR-222）**：普通浏览统一深墨 `#0B0C10`（可选纯黑 OLED）/ 浅色画廊白 `#F2F3F6`；二级浏览页顶部铺局部氛围溶色 `TVAmbientHeaderBackdrop`；发现 Hero、作品预览与详情共用 `DokiHeroBackdrop`（右上清晰 16:9 横图向同作品模糊底平滑羽化，零硬切边）。
- **播放器（ADR-230 / ADR-264 / ADR-284）**：AVKit 公开控制层收敛为带当前值的原生 UIMenu 传输栏项（`选集` / `下一集` / `换源 · 当前线路` / `弹幕 · 开|关` / `画面 · 适应|填充` / `播放速度 · 1×` / `更多`，最多 7 项以保留系统音轨字幕钮；不提供独立「上一集」钮），不设自绘右侧抽屉或底部卡片弹层，菜单层级 ≤ 2 层且不使用 `UIDeferredMenuElement`；`换源` 复用与准备页一致的原生 `PlayerSourceMenu` + `UIButton.menu` 多级菜单（`重新查找`、`本集检测` 进度、按可用/检测中/待确认/未检测/不可用分组的站点子菜单、`选择作品`/`搜索更多作品`/`搜索词`/`本集线路`/频道分集/`沿用当前进度`），选线路后无缝保留旧流切换，切源中显示取消入口。方向下键在 AVKit Info 面板呈递三个统一自定义 Tab：「章节」（`skipCoordinator.plan.seekBarSegments` 驱动）+「本集」+「选集」（32pt 薄材质横滑轨、288×162 剧照卡、>24 话范围胶囊、聚焦白板反色 1.07×）；三者共用 1600pt 贴底磨砂暗玻卡片（32pt 圆角、细高光描边与阴影，减少透明度切实底），由 AVKit 宿主承载容器，SwiftUI 卡片在容器槽内底部对齐。「更多」收纳音频与同步、片头片尾、逐帧与 A-B 循环、睡眠定时、纯文字播放信息角标开关与系统 `NavigationStack + List` 诊断页；播放信息角标仅在传输栏可见且开启时置于左上角（21pt 等宽半粗 + 多层文字阴影，无底板）。无流准备/失败恢复使用统一 820pt 玻璃卡片与 `DirectSourceSelectionView` 原生 `UIButton.menu`。
- **厂牌与影人专刊（ADR-267 / ADR-268 / ADR-269 / ADR-272 / ADR-312 / ADR-313）**：厂牌页采用 `TVStudioProfileView` 全宽无遮挡剧照舞台（`.tvFullBleedCinema`，接入 `SubjectPosterColorExtractor` 实时主题溶色且 `allowPosterFallback: false` 严守 16:9 宽图优先）+ Hero 高清透明品牌原色厂牌徽标（由 TMDB 增强解析——含法律后缀剥离、`/tv/{id}` `networks`/`production_companies` 回灌与高频日厂别名表——及低频 Wikidata `P154` / Wikimedia Commons 透明 PNG 兜底供源，拦截 Bangumi 低清图、JPEG/人类实体/极小图并自动做暗底墨水与暗色提亮，低清/缺失回退 `STUDIO & PRODUCER` + `56pt` 编辑大标题锁排并自动去重拉丁副名，详情卡/搜索/社史同步 `maxUpscale` 上限）+ 单排 3 颗毛玻璃主按钮（`排序与筛选` / `编年史` / `社史与巡礼`）+ 底部露头「镇社代表作」；编年史模式下筛选按钮标题/激活态/重置逻辑不再计入排序，`TVStudioFilterSheet` 隐藏排序方式并显示固定年代顺序说明「按年份倒序 · 同年按评分」，切回海报墙恢复原排序；人物/角色页（[`CreditDetailView`](../App/tvOS/Screens/Subject/CreditDetailView.swift)）保持 `TVContentWall` 10-foot 左侧阅读区（`person-summary` `minX = 80`）+ 右侧羽化舞台骨架并与 Mac/iPhone 三端收齐：接入 `SubjectPosterColorExtractor` 实时主题溶色，多作影人（≥ 4 部）呈递 `560pt` 右侧羽化倾斜动态海报墙，少作角色（1–3 部，由共享 `DokiCreditStagePolicy` 判定）自动预热代表作并切换 4K 16:9 宽屏剧照舞台（`DokiHeroBackdrop`）；头图同行右侧以烟熏/霜白高对比度玻璃胶囊承接「高清肖像」（弹出共享 `DokiCreditPortraitViewer`）与多作「排序与筛选」（弹出 `TVCreditFilterSheet` 支持最新/人气/评分排序、仅看在追/已看与职务筛选，按一次下键仍直达配音声优/作品货架）；补齐拆行高亮追番统计、最多 3 枚轻透档案微标、统一「阅读完整档案」文案、作品副标追番状态兜底与 `DokiShelfBadgePill` 栏目计数胶囊。
- **tvOS 放送页《4K 今日头条剧幕 + 客厅时间轴放映带》（ADR-293 / ADR-315）**：[`CalendarView`](../App/tvOS/Screens/Calendar/CalendarView.swift)、[`TVBroadcastCinemaComponents`](../App/tvOS/Screens/Calendar/TVBroadcastCinemaComponents.swift) 与 [`CalendarDayTile`](../App/tvOS/Screens/Calendar/CalendarDayTile.swift) 完全运行于 `PosterPreviewWall` / `TVContentWall` 公共焦点体系下，接入常驻宝石深彩 `SharedFullPageThemeBackground` 与全幅无黑罩 4K `DokiHeroBackdrop`（随焦点实时切镜）；默认遥控器焦点锚定在 4K 剧幕下方的光学日期刻带（7/14 日胶囊 + 高对比度「全部/在追」与「7天/14天」），上下一键直达「今日放送精选 5 部」16:9 宽屏横滑带（锚定今日、4 档优先级选番，按 `Play/Pause` 直接开播）与按时段（`日间档 / 傍晚档 / 黄金档 / 深夜档 / 时刻待定`，含单枚去重 `NOW` 进度标）组织的编年史时间轴放映带，浅/深色与减少透明度全量高对比适配。
- **设置与筛选**：设置目的地沿用左说明 + 右 `SettingsPanel` 自绘分组行（10 个入口，含「AI 助手」）；番剧库保持单行动态副标页头（`CatalogScopeCaption`）+ 柔和焦点顶光 `TVAmbientHeaderBackdrop` + 系统原生 `UIMenu` 筛选/排序与 6 列海报墙（支持 `Play/Pause` 对焦直播与点选共享预览舞台）。
- **客厅 10-Foot AI 助手套件**：[`TVAISettingsView`](../App/tvOS/Screens/Settings/TVAISettingsView.swift) 提供云端/Ollama 供应商与模型配置、AI 聚合搜索、日文资料自动翻译与播放器微吐槽开关，并扩展 [`LocalWebRemoteServer`](../App/tvOS/Services/LocalWebRemoteServer.swift) 手机助手网页新增 `POST /api/ai-config` 实现扫码一键推送 API Key 免遥控器输入；[`SearchView`](../App/tvOS/Screens/Search/SearchView.swift) 在 Scope 行内置可聚焦「AI 联想」开关并在结果最顶插入原生横滑 `TVWallSection`「AI 搜索结果」；详情/阅读弹窗/影人/厂牌页接入 [`TVAIMetadataTranslateButton`](../App/tvOS/Components/TVAITranslationButton.swift) 与自动翻译；[`PlayerScreen`](../App/tvOS/Screens/Player/PlayerScreen.swift) 传输栏菜单新增微吐槽开关并在 AVKit Info 面板扩展第 4 Tab [`TVPlayerAIGuidePanel`](../App/tvOS/Screens/Player/TVPlayerAIGuidePanel.swift)「AI 导览」（4 项遥控器一键防剧透导览，免打字）与左下非焦点 `TVPlayerWatchAlongBubble`。

<a id="ui-content"></a>

### 4.3 iOS（iPhone）核心契约

- **4+1 影院导航**：`TabView` 含 `首页` / `放送` / `片库` / `我的` + 独立悬浮搜索球 `Tab(role: .search)`（`.tabBarMinimizeBehavior(.onScrollDown)`），卡片进详情采用 `.navigationTransition(.zoom)`。
- **常驻深彩沉浸页**：首页（[`IOSDiscoverView`](../App/iOS/Screens/IOSDiscoverView.swift)）、放送（[`IOSBroadcastView`](../App/iOS/Screens/IOSBroadcastView.swift)）、详情（[`IOSSubjectDetailView`](../App/iOS/Screens/IOSSubjectDetailView.swift)）、厂牌殿堂（[`IOSStudioProfileView`](../App/iOS/Screens/IOSStudioProfileView.swift)）与影人专刊（[`IOSDiscoveryDestinations`](../App/iOS/Screens/IOSDiscoveryDestinations.swift)）统一采用高饱和宝石级动态主题溶色画布、白色状态栏与 `.scrollEdgeEffectHidden(!showNavBarMaterial, for: .top)` 透明→磨砂粘性顶栏；片库/搜索/我的遵循系统浅/深色。影人/角色专刊对齐 Mac 端影院体验：多作影人（≥ 4 部）采用倾斜动态海报瀑布墙（横屏升级 `.wideFullBleedCentered`），少作角色（1–3 部，由共享 `DokiCreditStagePolicy` 判定）自动切换代表作 16:9 宽屏剧照柔焦舞台（无剧照退回 3 帧错位展陈）；支持点击带环境光晕与镜面描边的肖像弹出共享 `DokiCreditPortraitViewer` 高清赏析、主页面 `ViewThatFits` 居中轻透档案微标、单声优居中暗玻微胶囊（带 `›` 引导）、宝石深彩 `IOSCreditBioSheet`、右下角液态玻璃球角标/视图 `@AppStorage` 持久化与顶栏 `IOSAIToolbarButton`（接入 `AIPageContext.credit`）。厂牌页顶部采用外层归零纯 Alpha 羽化保护的重度柔焦品牌氛围画幕（`.portraitBrandMist`，由当前代表作 16:9 剧照重度柔焦取色，不出现可辨认裁切与底缘接缝）+ 高清透明品牌原色厂牌徽标（`heroLogoURLs` 放行 `image.tmdb.org` 与 Wikidata `P154` 兜底的 `upload.wikimedia.org` 透明 PNG、拦截低清 Bangumi 图并自动做暗底墨水提亮，低清/缺失回退编辑大标题锁排并自动去重拉丁副名）与统计，紧接原生 16:9「镇社代表作」横滑展卷（圆角卡片右侧露下一张 26pt、`viewAligned` 原生分页、w1280 清晰画幅、整卡直达作品详情、主题色胶囊页码点与 7.5s 慢速自动切页，减少动态效果/用户交互时停用自动），2 行导语与社史入口位于展卷下方并与旧代表作横轨合并去重；横屏切换为左品牌铭牌与简介 + 右 16:9 展卷双栏（ADR-275 / ADR-312 / ADR-313）。厂牌页编年史模式下右下角菜单以「编年史顺序 · 按年份倒序 · 同年按评分」替代排序方式，切回海报墙恢复原排序。
- **锁定 B 方案液态玻璃播放器（ADR-155 / ADR-289）**：[`IOSPlayerScreen`](../App/iOS/Player/IOSPlayerScreen.swift) 默认横屏全屏进入（纯黑影院画布，无竖屏冗余信息区），独立宿主强制深色外观（`overrideUserInterfaceStyle = .dark` + `.environment(\.colorScheme, .dark)`）修复浅色模式下液态玻璃与原生菜单发白；保留原版 B 方案布局（顶部返回/标题与右上单胶囊含 `IOSAirPlayButton` 等字重投屏及 `UIButton.menu` 换源/弹幕/更多、中部三钮快退/播放/快进、底部规格行 + `36pt` 对齐时间与播放控制胶囊 + 贴轨融合弹幕高能曲线的 [`IOSCinemaSeekBar`](../App/iOS/Player/IOSCinemaSeekBar.swift)）；选集在横屏下采用右侧悬浮深色液态玻璃抽屉 [`IOSPlayerEpisodesDrawer`](../App/iOS/Player/IOSPlayerEpisodesSheet.swift)（保留左侧播放画面，支持点左或右滑关闭），竖屏保持半屏 `.sheet(.medium, .large)`；保留手势（双指缩放、横滑 seek、左亮右音、长按 2× 加速）与 `IOSPlaybackWaitOverlay` 沉浸找源等待。
- **片库精修与原生筛选交互（ADR-295 / IOS-CATALOG-FILTER-MENUS-001 / TV-MAC-CATALOG-FILTER-MENUS-001）**：三端保持「标题 → 单行筛选条 → 直达海报墙」零增高骨架，筛选统一使用系统原生菜单列表（选中显示 ✓ 并立即生效）。iPhone [`IOSCatalogView`](../App/iOS/Screens/IOSCatalogView.swift) 采用轻盈径向顶部柔光 `IOSCatalogAmbientWash`、液态玻璃微图标筛选条（排序/形式/题材/时间含番季与年代分组子菜单/口碑含评分、人数与隐藏已追番）、带 `0.5pt` 内高光描边与追番状态微标的洁净海报卡，并在更多菜单提供原生 `3 列标准 / 2 列大海报` 密度切换；macOS [`MacCatalogView`](../App/macOS/Screens/MacCatalogView.swift) / [`MacCatalogInspector`](../App/macOS/Screens/MacCatalogInspector.swift) 采用同行动态副标 `CatalogScopeCaption`、微图标原生筛选条（随页头自然滚动不遮挡海报）与移除右上黑底评分贴片的洁净海报墙（`★ 评分 · 年份 · 题材` 收敛至图下，已移除侧边「快速预览」抽屉，点击海报直接进入详情）；tvOS 通过原生 `UIMenu` 筛选/排序并保持顶部可移除条件 chip 与年代分组（`CatalogLibraryYears.groups`）。
- **iPhone 放送页《竖版剧幕轮播 + 日期胶囊 + 编年史时间线》（ADR-290 / ADR-315）**：[`IOSBroadcastView`](../App/iOS/Screens/IOSBroadcastView.swift) 与 [`IOSBroadcastConsoleComponents`](../App/iOS/Screens/IOSBroadcastConsoleComponents.swift) 升级为常驻宝石深彩画布（复用 `IOSHeroPagerState` / `IOSHeroThemeBackground` / `IOSHeroArtworkBackground` 实时随焦点溶色，静止顶部零遮罩并复用发现页同款下滑 `.scrollEdgeEffectStyle(.soft, for: .top)` 柔边羽化），顶部为全幅 2:3 竖版「今日放送精选」轮播（纯 Alpha 底缘羽化无接缝、状态胶囊、透明 `DokiTitleArtwork` Logo、细框年份/题材/话数元信息、2 行中文简介、`Bangumi` 口碑胶囊与快捷操作，固定锚定今日不随下方切日跳变）；紧接内联暗玻 7 日胶囊条、`全部 / 在追 / 待播` 筛选胶囊与扁平化 `LazyVStack` 编年史时间线（左列纯 `HH:mm` 等宽时刻 + 跨天星期/「放送中」副标、暗玻作品卡、镜面海报、提醒铃铛与今日 `NOW` 光带）；已移除旧左上角日期按钮与扇形日期转盘，第二视角保留深彩「一周排片星盘」，无障碍减少动态效果/透明度全量降级。
- **移动专属能力**：MP4/去广告 HLS 离线缓存与弹幕快照、`DokiWidget` 桌面/锁屏小组件、`ActivityKit` 灵动岛、`bgmlist` 开播提醒、无头 `WKWebView` 嗅探与含弹幕截图合成。

### 4.4 macOS（Apple Silicon Mac）核心契约

- **原生桌面骨架与常驻宝石影院发现页（ADR-311）**：默认 `1200×780pt`（最小 `960×620pt`），`NavigationSplitView`（206pt 侧栏采用全站统一中性灰玻璃选中胶囊、双层 `.hierarchical` SF Symbols 图标与原生悬停符号微动效，含当前角色名助手入口、「今日放送」与账号胶囊）、`Settings` 8 标签页窗口（`⌘,`）、工具栏 `.searchable`（`⌘F`）、4/5/6 列自适应海报墙与悬停/右键菜单；滚动预算通过 `.dokiScrollActivity()` 在滚动期暂停非必要动效与预热。[`MacDiscoverView`](../App/macOS/Screens/MacDiscoverView.swift) 对齐 iPhone 发现页采用常驻宝石深彩溶色画布（`SharedFullPageThemeBackground` + `SubjectPosterColorExtractor`）与外层 macOS 26 `.backgroundExtensionEffect()` 全窗光影渗透；Hero 舞台升级为 72% 全视口高度（计入顶部安全区，`480–760pt`，首行货架紧接下方 14pt）、离屏 CoreImage 局部渐进景深柔焦（`MacHeroBackdropRenderer`，上 64% 保持锐利）、66% 起纯 alpha 羽化零接缝底缘、电影级结构化元数据行（`MacHeroMetadataRow`：细框年份徽标 + 中点分隔题材 + 竖线话数）与 13.5pt 宽呼吸感简介、一体式暗透口碑胶囊、双钮液态玻璃操作组、底部居中极简分页器 + 90ms 防抖悬停微缩预览（Hover Peek，配合触控板横滑与 `←`/`→` 切镜）及工具栏独立 AI 看板娘玻璃球；透明顶栏配合 `.scrollEdgeEffectStyle(.soft, for: .top)` 与下滑渐显 74pt 宝石主题色顶缘遮罩（`MacDiscoverScrolledTopFade`）避免浅色白条与滚出穿插；[`MacDiscoverCards`](../App/macOS/Screens/MacDiscoverCards.swift) 与 [`SharedDiscoverCurationComponents`](../App/AppleShared/Screens/SharedDiscoverCurationComponents.swift) 统一 `14pt`/`13pt` 镜面高光大圆角洁净卡片（移除海报右上黑底评分贴片、TOP 10 巨型数字对齐 iPhone 端前景浮雕溶色 + 统一微透纯白外描边压角样式、放送/想看轻透暗玻徽标与底部保护影、题材径向柔光展卡、影人内圈柔暗角头像与页底双胶囊收尾条），保持原生纯净横滑轨（不叠浮动翻页箭头钮）。
- **详情、影人与厂牌（ADR-267 / ADR-268 / ADR-269 / ADR-272）**：详情页采用常驻宝石深彩宽屏影院剧幕 + 两段落位加载；影人/角色专刊（[`MacCreditDetailView`](../App/macOS/Screens/MacCreditDetailView.swift)）同步升级为常驻宝石深彩影院画布并纳入 `MacDetailPane` 侧栏透色白名单（`.backgroundExtensionEffect()`）：多作影人（≥ 4 部）采用全幅宽屏倾斜动态海报瀑布墙（`DokiCreditCollageBackdrop` `.wideFullBleedCentered`），少作角色（1–3 部）自动切换代表作 16:9 宽屏剧照光学柔焦舞台（复用 `MacHeroBackdropRenderer`，无剧照时退回 3 帧大画幅错位展陈），配合中轴立体肖像（含环境光晕与点击弹出 `MacCreditPortraitViewer` 高清赏析）、轻透档案微标、居中暗玻声优微胶囊、黄金栏宽电影编年史与洁净镜面海报墙（少作单行居中）、暗彩典藏 `MacCreditBioSheet`、右下角 macOS 26 原生液态玻璃圆形菜单球（收束视图/排序/筛选）与顶栏 `MacAIToolbarButton`（接入 `AIPageContext.credit` 支持 `⌘J` 人物/角色上下文提问）；厂牌页（[`MacStudioProfileView`](../App/macOS/Screens/MacStudioProfileView.swift)）同步升级为常驻宝石深彩影院画布（ADR-312 / ADR-313）：接入 `SharedFullPageThemeBackground` 并纳入 `MacDetailPane` 侧栏透色白名单（`.discoveryStudio` / `.studioPerson` + `.backgroundExtensionEffect()`），Hero 复用 `MacHeroBackdropRenderer` 离屏 CoreImage 渐进景深柔焦与外层统一归零纯 Alpha 底缘 `.mask`（零横向分界线，仅用真实 16:9 宽图进 Hero 不再裁竖海报天空），顶栏采用透明柔光下滑遮罩 `MacStudioScrolledTopFade`；Hero 厂牌标题采用 `heroLogoURLs` 高清透明源准入（TMDB 增强解析 + 低频 Wikidata `P154` / Wikimedia Commons 透明 PNG 兜底）与品牌原色暗底适配（低清/缺失回退 `STUDIO & PRODUCER` + `42pt Heavy` 编辑锁排并自动去重拉丁副名），控件收束至工具栏原生 `Menu` + `Picker`（编年史模式下菜单切换为「筛选」并显示固定年代顺序说明、隐藏排序方式，海报墙/列表恢复原排序）；子页通过 `.macPreserveScrollOffset()` 在详情返回时保留视口与筛选。
- **macOS 放送页《宽屏剧幕轮播 + 居中黄金单列编年史》（ADR-292 / ADR-315）**：[`MacCalendarView`](../App/macOS/Screens/MacCalendarView.swift) 与 [`MacBroadcastDeskComponents`](../App/macOS/Screens/MacBroadcastDeskComponents.swift) 升级为常驻宝石深彩画布（`SharedFullPageThemeBackground` + `MacRootView` `.calendar` 侧栏 `.backgroundExtensionEffect()` 透色），彻底告别纯白底板；顶部为全幅 16:9 横向「今日放送精选」轮播（锚定今日最多 5 部，复用 `MacHeroBackdropRenderer` 渐进景深柔焦与纯 Alpha 羽化零接缝，与发现页一致无浮动左右箭头，复用 `MacHeroInputMonitor` 触控板双指横滑与居中分页 Hover Peek，配倒计时/在追微胶囊、透明 Logo、结构化元信息、口碑胶囊、2 行简介与液态玻璃播放/追番/详情按钮簇）；下方为居中黄金单列（`900pt`）7/14 日暗玻胶囊条、`全部 / 在追 / 待播` 胶囊与单遍 `BroadcastChronicleSnapshot` 驱动的扁平化 `LazyVStack` 编年史时间线（左列纯 `HH:mm` 等宽时刻 + 跨天星期/「放送中」副标 + `NOW` 光带 + 全宽暗玻作品卡、悬停播放与右键菜单，切日纯 GPU `0.20s` 轻移过渡零卡死）；工具栏原生 `Picker` 保留深彩暗玻重构版「一周排片矩」第二视角，配 `←`/`→`、`⌘1-7`、`T` 键盘流与 `.dokiScrollActivity()` 护栏。
- **桌面播放器与专属能力**：[`MacPlayerScreen`](../App/macOS/Player/MacPlayerScreen.swift) + `AVPlayerView`（`controlsStyle = .none`）+ 统一影院底栏 + 右侧 4-Tab 选集/换源/弹幕/AI 陪看抽屉（[`MacPlayerAICompanionDrawer`](../App/macOS/Player/MacPlayerAICompanionDrawer.swift) 支持超分截帧提问、同源番剧切片与左下 `MacPlayerWatchAlongBubble` 微吐槽，快捷键 `A`）+ 全键盘快捷键（空格/方向键长按 2×、逐帧、A-B 循环、`⌘I` 专业影音仪表盘、画质微调 `.popover`、外挂 `.srt/.vtt/.ass/.ssa`）；配套带弹幕置顶悬浮小窗、菜单栏常驻助手、本地视频挂载弹幕与 Spotlight 检索。
- **macOS AI 完整对等套件（与 iPhone 同源共享 `App/AppleShared/AI/`）**：侧边栏固定「看板娘」主视图（[`MacAIChatView`](../App/macOS/Screens/MacAIChatView.swift)，支持 Muse 单一时间线、`⌘F` 楼内搜索、软切新话题、66ms 热通道可折叠思考/工具区、GFM Markdown 与 9 类富卡片、`Enter`/`Shift+Enter`、`⌘V` 剪贴板粘贴与拖放图片、与 iPhone 1:1 对等的 5 项「快捷玩法」、[`MacAIPersonaSheet`](../App/macOS/Screens/MacAIPersonaSheet.swift) Bangumi 角色契约/JSON 导入导出与双人茶话会、居中紧凑悬浮液态玻璃上下文胶囊，以及 [`MacAIContextPickerSheet`](../App/macOS/Screens/MacAIContextPickerSheet.swift) / iOS [`IOSAIContextPickerSheet`](../App/iOS/Screens/IOSAIContextPickerSheet.swift) 海报画廊、厂牌徽章与内置 AI 聚合语义搜索上下文选择器，全局快捷键 `⌘⇧A`）；详情/厂牌/放送顶栏一键「问看板娘」（`⌘J`）在右侧滑出纯 GPU 悬浮液态玻璃上下文抽屉（关闭抽屉、退出播放器、切离主聊天或主视图开启新话题时自动清空页面上下文且统一时间线不自动复活历史关联，仅展开全屏时显式保留）；发现页顶栏打开同一抽屉时不携带 Hero 上下文，轮播切换不发布可见关联也不复活旧关联，仅可在抽屉内通过「关联作品或厂牌…」显式选择；[`MacSearchView`](../App/macOS/Screens/MacSearchView.swift) 顶栏提供「AI 搜索」开关与结果最顶端实名核验行；详情/厂牌/影人页全量接入日文资料与整季分集 AI 翻译胶囊。

### 4.5 共享加载动效与全站横图一致性

- **圆角微晶格拼合加载（ADR-263）**：[`DokiCelReveal.metal`](../App/AppleShared/Shaders/DokiCelReveal.metal) 提供 `dokiPrismLattice`、`dokiPrismWeaveReveal`、`dokiPrismLeave`、`dokiPrismMiniBadge` 4 组着色器，并由 `DokiAppActivityObserver` 驱动确保独立 `UIHostingController`/`NSHostingView` 中动画不冻结；`.layerEffect` 严格只施加于纯 SwiftUI 节点，绝不包裹 `UIViewRepresentable`/系统按钮；外观设置支持切换「晶格拼合 / 简约淡入」，减少动态效果自动降级。
- **全站横图一致性（ADR-259 / ADR-262）**：通过 `WideArtworkState`（`resolving`/`ready`/`mapFallback`/`unavailable`）保证三端发现黑马/特辑/厂牌/预览/详情共享同一 canonical TMDB 横图，禁止 `.resolving` 期用竖海报横裁或 Bangumi 封面替身。

### 4.6 每次 UI 任务交付检查

- 动代码前简述“场景 → 系统 API/复用文件 → 自定义范围”。
- 验证受影响入口的最终截图（动效看录屏抽帧），覆盖浅/深色、空/加载/失败/重试/取消、长标题/缺图与减少动态效果/透明度。
- 分别报告构建、单测、模拟器/本机与真机层级，不虚报未验项。

---

## 5. 在线源、自动播放与手动确认

### 5.1 规则与查询

- **纯外部多聚合订阅制（ADR-287）**：主仓库与开源安装包**零内置真实片源规则**，格式规范与打包脚本见 [Sources/OnlineRules/README.md](../Sources/OnlineRules/README.md)。三端支持添加/开关/刷新/删除多条公开 HTTPS 聚合链接（本地离线缓存，刷新失败保留旧缓存），支持 `doki://subscribe?url=...&name=...` 预览确认唤起、剪贴板自动识别与 `SyncServer` v4 `source_subscription` 跨端同步（仅同步链接元数据），并支持通过 `.local/build-config.json` 为任意构建档位（`personal` / `friends` / `public`）可选注入一条默认聚合链接（用户仍可随时停用或删除）。
- **宽容兼容解码**：`SourceRuleCatalog.decodeSubscription` 统一兼容 Doki 目录（`rules`）、Kazumi 番剧规则生态（原生 `libxml2` XPath 1.0 `kazumi-xpath`、`index.json` 规则仓并发展开、单条 JSON 与 `kazumi://` Base64）、Animeko / MajoSissi / CreamyCake 社区聚合包（`mediaSources` / `exportedMediaSourceDataList.mediaSources` / `configs` / `sources`、`id` → `stableID`、字符串 `"t0"`~`"t4"` 优先级）与苹果 CMS 聚合接口（TVBox `sites` `type: 1` / LibreTV `api_site`），涵盖 5 种原生解析工厂（`web-selector`、`kazumi-xpath`、`maccms-json-api`、`anime1-native`、`xifan-next-native`）；遇到 BT / 磁力 / RSS / Android jar 爬虫等非在线源或暂未适配格式时自动跳过并展示统计，绝不整包拒收；禁止规则包含鉴权密钥字段，URL 拒绝明文 HTTP、账密及令牌类参数。
- **零源空态引导**：当本地尚未添加任何片源规则时，三端播放准备页与设置页均明确提示并直达「片源订阅」入口。
- 搜索词按可命中率分层（短主体名 → 去标记全名 → 原名 → 别名/系列名），统一简繁/全半角/标点/季号归一化，并持久化「规则+条目」历史命中词；严格区分确定匹配、可能匹配、同名冲突与无结果。

### 5.2 自动选择与恢复

- 自动播放仅起播**确定匹配**或有效**人工记忆**；存在歧义/冲突或当前集未对应时停在手动选源入口并明确状态。
- 起播结合源健康度与分段媒体抽样；短片异常（`< 45s`）自动跨源切换；连续失败施加临时冷却但不永久静默删除用户启用的源。
- 跳过片头片尾统一经 `PlayerSkipActionDispatcher` 异步派发（ADR-260 / ADR-264）：按真实媒体时长校验片尾彩蛋目标（须距 EOF > 5s，否则降级下一话/结束），`finish()` 作废在途 seek 防止竞态覆写 `.ended`。

### 5.3 本集后台检测与原生换源

- 播中后台分批检测其余启用源并按集短期缓存；换源立即收起菜单并在顶部显示非阻塞 `SourceSwitchFeedback` 进度与取消入口，保留旧播放器直至新流就绪，失败无缝回退旧流。

### 5.4 手动记忆与切源

- 手动选源须逐级确认作品、线路与集数，记忆锚点包含规则、作品、线路身份与集数编号，并以 `source_policy` `binding:<subjectID>` 参与跨端同步。
- 播中换源默认沿用实时进度（可取消）；仅在同作品同正片且实际时长相容时继承秒数，否则系统确认「继续原线路 / 从头播放」。
- 进度写入按集隔离（1.5s 防抖，暂停/结束/关播放器/退后台强制落盘）；自动已看按用户配置的 `watchThresholdPercent`（`80% / 90% / 关闭`）且仅由媒体时钟自然前进触发；离结尾 ≤ 5s 下次从头播放。
- **继续观看 2.0（ADR-309）**：① 最小有效观看门槛 `min(30s, 时长 × 5%)`（跳过试源/误触/连播 2 秒噪音且不吞掉同番前一条有效记录）；② 连续性片尾进位 `max(90%, 时长 - 180s)` 自动推至下一已放送正片话（不破坏历史页 5s 断点恢复）；③ 按 `collectionStateChangedAt` / Bangumi `updated_at` 与 `position.updatedAt` 时间线裁决，刚标「已看/抛弃/搁置」立刻退场，已看番重新播放 ≥ 30s 自动进入「重温模式」保留进度并顺畅按集序推下一集；④ 冷启动内存无分集时同步回退本地 `DokiCatalogDB`，连载新集按 `max(lastWatchedAt, min(now, airDate))` 上浮并标「新剧集」（7 天内），放送当天缺精确时刻回退 `availability == .available`；⑤ 三端卡片统一用 `showsProgressBar` 隐藏下一集空轨道、`< 60s` 进度展示「已看 XX 秒」、`DokiEdgeProgressBar` 最小可见填充 `5%` 防圆角裁切，右键/长按菜单三端对齐「继续/下一集、从头播放、标记本集已看、查看详情、移出继续观看」，Mac 菜单栏统一走 `model.resume(item)`。

### 5.5 媒体传输限制

- 仅在源站需要自定义请求头或 HLS 去广告/分片修正时经本机回环 `MediaProxyServer` 转发（共享 `URLSession`、单连接独立写队列、有界缓冲与 4 并发 MP4 Range 传输）；直连可用时优先直连。
- 渐进 `.mp4` 起播初始缓冲 1s，首帧稳定播放 ≥ 3s 后升至 12s；HLS 删广告重写时保留 `#EXT-X-DISCONTINUITY` 并递增 `#EXT-X-DISCONTINUITY-SEQUENCE` 防止音频管线断声。

### 5.6 播放期防息屏与自动锁定

- 三端在本地视频起播准备、缓冲、seek 与播放期间不得因用户无操作而自动熄灭/锁定屏幕：macOS 显式开启 `AVPlayer.preventsDisplaySleepDuringVideoPlayback` 并持有 `ProcessInfo.beginActivity([.userInitiated, .idleDisplaySleepDisabled])`；iOS / tvOS 显式同步 `UIApplication.shared.isIdleTimerDisabled`（同时保持 `AVPlayer` 与 tvOS `AVSampleBufferDisplayLayer` 防息屏为真）。
- 暂停、播完、失败、取消、退出播放器后必须立即释放断言恢复正常系统息屏；iOS 画中画、退后台、AirPlay/外接投屏以及 macOS AirPlay 外投时允许本地屏幕休眠（macOS 外投仅保留防闲置系统休眠防投屏断流）；状态判定统一由共享 `PlaybackDisplaySleepPolicy` 驱动并受主机单测约束。

### 5.7 实时画质增强 v3、杜比视界/全景声与影音仪表盘（ADR-308）

- **编译与内核加速**：三端主目标预编译 [`DokiVideoEnhanceShaders.metal`](../Packages/DokiVideoEnhance/Sources/DokiVideoEnhance/Shaders/DokiVideoEnhanceShaders.metal) 至 `default.metallib`（`Bundle.main` 零启动编译，SPM 主机测试回退 `Bundle.module`），配合 10 项 `MTLFunctionConstantValues` 无分支特化管线缓存与 `MTLBinaryArchive` 磁盘持久化；MIT `ArtCNN`（`C4F16/DS` + `C4F32/DS` 48k 参数）采用行流式 / 3D Z 切片 Winograd $F(2\times 2, 3\times 3)$ 计算核与 tracked `MTLHeap` 显存复用；不启用 AI 插帧，绝不引入 GPL/AGPL 代码。
- **多引擎智能路由与画质能力**：预设含 `关闭` / `智能自动` / `轻锐清晰` / `动漫超分` / `老番修复` / `影院 / 3D 超分`；`智能自动` 按源分辨率、窗口倍率与设备热态自动分派 4K 直出 / `ArtCNN F32/F16` / `Metal 轻锐`；`影院 / 3D 超分` 路由 Apple `VTLowLatencySuperResolutionScaler`（OS 26+）与 `MTLFXSpatialScaler`；`老番修复` 在 macOS/iOS 26+ 真机自动叠加 `VTTemporalNoiseFilter` 硬件时域降噪；单 Pass 融合 5-tap 洁净室协方差色度重建、边缘门控抗振铃（De-Halo）、3 档梯度去色带 + 时域 R2 蓝噪声抖动、`赛璐璐胶片` 风格、零额外 Pass 手动画质微调与 GPU 场景切换/固定黑边自动检测裁切；`AVPlayerItemLegibleOutput` 解耦内封软字幕至 Metal 图层之上渲染，软字幕不再中断画质增强；支持每作品独立记住画质档案（纯本机）。
- **HDR / 杜比视界 8.4 与杜比全景声 / 空间音频**：真实解析 `CMFormatDescription`（`dvh1`/`dvhe`/`dvvC`/PQ/HLG/10-bit 与 `EC-3` JOC Atmos/5.1/7.1），不虚报硬件能力；tvOS 10-bit HLG P010 异步输出并经 OS 18+/26+ `VTHDRPerFrameMetadataGenerationSession(.dolbyVision)` 附加逐帧杜比视界 8.4 动态元数据，同时修复 tvOS `CADisplayLink.preferredFrameRateRange`、非 HDR 10-bit Display P3 色彩与 ArtCNN+HLG 去色带；SDR 屏幕播放原生 HDR 片源支持动态 BT.2390 色调映射。tvOS/iOS 音频会话启用 `setSupportsMultichannelContent(true)`，三端配置 `AVPlayerItem.allowedAudioSpatializationFormats`，检测到 Dolby Atmos / 5.1 / 7.1 时默认自动绕过 `MTAudioProcessingTap` 保护原生全景声与空间音频对象；2.0 音频 DSP 采用无阻塞 `OSAllocatedUnfairLock.withLockIfAvailable` 渲染，提供 `人声清晰` / `影院空间声场` / `音乐 / Live` / 双段 `深夜防炸耳` 与带 -50 dBFS 静音门限的 EBU R128 响度均衡。
- **三端专业影音仪表盘与外挂字幕**：macOS（`⌘I` / 更多菜单）与 iOS（更多菜单）提供 [`PlayerNerdStatsOverlay`](../App/AppleShared/Playback/PlayerNerdStatsOverlay.swift)，tvOS 在现有纯文字左上角 `TVPlayerPlaybackInfoHUD` 增补动态范围、增强引擎/输出管线、GPU 毫秒与全景声直通状态；[`ExternalSubtitleParser`](../Packages/DokiPlayback/Sources/DokiPlayback/ExternalSubtitleParser.swift) 扩展支持纯 Swift `.ass`/`.ssa` 对白提取（去特效标签与矢量绘图，转 `\N`/`\h`）。

---

## 6. 弹弹play 协议与媒体时钟

- 直连或经自建 Cloudflare Relay 代签访问弹弹play 开放接口（支持 302 域内 HTTPS 重定向且重定向不带签名头、403 时钟偏移校正与 429 冷却）；弹幕库与弹幕 ID 统一按十进制字符串处理避免精度损失。
- 匹配优先 Bangumi 映射与标题/季号/介质/集号精确规则，唯一确定自动确认，歧义保留手动匹配与改词重搜。
- 渲染层：`DanmakuScheduler` 由 `MediaClockSmoother` 驱动，支持来源分桶开关与逐来源偏移（±300s）、关键词/正则屏蔽（跨端 OR-Set 合并）、爆发重复折叠、本地简繁转换与防挡字幕区；iOS/tvOS/macOS 统一采用 CoreText 位图精灵缓存渲染。
- **全端不提供发送弹幕功能**；弹幕不可用或加载失败永不阻止视频起播。

---

## 7. 刷新、缓存、同步与图片

- **自动新鲜度调度（ContentFreshness）**：热播/详情 1h、推荐 12h（策展核心 6h / 厂牌 24h / 创作者 7d）、日历 6h 并跨天检查、账号/搜索 5m、人物 24h；前台唤醒与断网恢复自动刷新，仅失败时提供重试，不保留手动下拉刷新按钮。
- **TMDB-First 详情竞速与全局元信息（ADR-262）**：`DokiCatalogDB.subject_enrichments` 表冷启动首帧水合中文简介/标语；列表可视区 4 并发单飞轻量补全；详情页 `t = 0ms` 并行双发 Bangumi 与 TMDB，350ms 未返回先呈递临时可播分集，Bangumi 到达无感对账；Cloudflare Relay 为 Bangumi GET 提供分级边缘 SWR。
- **图片分档与缓存**：列表封面按设备倍率请求 `/r/400/` 或 `/r/600/`，详情大横幅按季从 TMDB `original` 无字池轮换，分集剧照与剧照货架统一 `w780`，厂牌 Logo 优先 TMDB 公司透明 wordmark（30 天缓存），按「TMDB 覆盖 → curated 静态 → Bangumi」候选链依次尝试；图片缺失/加载失败/低清时不显示任何文字 monogram 方块，厂牌页与 Bio Sheet 回退纯文字大标题（详情卡保持卡片名称文本）；图片下载分高优 Hero / 前景 / 后台预取三队列，缓存可清理且不影响进度/账号/映射表。
- **Local-First 四层同步（ADR-223）**：所有端「立即同步」统一调用 `syncAll()`：
  1. **Layer 1 · Bangumi 追番台账**：自动入库/推进在看/完结转看过、增量拉取分集状态与 400 自愈。
  2. **Layer 2 & 3 · SyncServer v4（`GET/POST /v2/sync`）**：本地 `DokiUserDB` SQLite WAL 按 Bangumi 账号分区且与服务器 URL 解耦（换服/开关同步不删本地历史，留存上限 2,000 条）；单次同步播放进度/墓碑、片源订阅链接（`source_subscription`）、片源绑定与自定义规则、弹幕匹配/单源偏移/按条 OR-Set 屏蔽词、播放习惯、搜索历史，以及 **AI 分层同步（ADR-306）**：非敏感 AI 偏好/人设（头像 ≤ 128 KB）/羁绊记忆/日文资料译文缓存（`ai_settings` / `ai_persona` / `ai_memory` / `ai_translation`）、主对话时间线与清空水位线（`ai_message` / `ai_timeline_meta`，剥离原图 base64、最近 300 条窗口、tvOS 默认关闭），以及**默认关闭的可选自建服务器 API Key 同步**（`ai_api_key`，分级风险告知、首次保存密钥询问一次、远端存在密钥时单行导入引导、客户端仅写 Keychain 不落盘明文、服务端删除同步覆写 `payload_json = '{}'`）；起播前并发 800ms 上限 `prePlayMicroSync`，冲突自动 rebase 重试。
  3. **Layer 4 · 纯设备本地**：外观、弹幕视觉参数、网络线路、离线包、缓存（含 AI 搜索热缓存与模型发现缓存）与默认状态下的凭据不跨端覆盖（仅在用户显式开启自建 SyncServer `syncAIAPIKeys` 时同步 AI API Key；本地 JSON 导出备份 `DokiBackupArchive` v3 永不导出 API Key）。

<a id="acceptance"></a>

## 8. 验收、证据与完成条件

- **风险分级验收（Schema 4）**：日常改动默认 `--mode targeted`（仅跑受影响包 `swift test` + 受影响端原入口定向用例）；纯结构拆分/构建/工具/文档改动使用 `--refactor`（跳过无意义的 UI 人工打卡，保留编译/单测/文档/opt-in 全检）；真正改动 UI 时只需 1 项按平台定制的 `visual` 审阅（涉及动效/实播时再补 `motion`/`playback`）；核心底座或阶段收口使用 `--full` 跑全量回归。
- **作用域指纹隔离**：`scripts/acceptance.py` 按 `tv` / `ios` / `mac` / `pkg:<Name>` / `scripts` 计算指纹（`tv` 包含共享图片路由与 Metal Shader，`DokiUI` 纳入依赖包测试），改单端不作废未受影响端证据，改 `.md` 交接不作废代码指纹。
- **Opt-in 实网同步与文档防腐**：`acceptance.py check` 自动串联 `check-docs.py`（含代码-文档事实对账、体积预算、废弃口径与隐私门禁）、`sync-opt-in-tests.py --check` 与 `git diff --check`；禁止跳过必测项或开启自动重试直到绿色。
- **Mac 无抢鼠标原则**：优先使用 `BrowseModelTests`（纯逻辑）+ `BrowseRenderingSnapshotTests`/`DetailAndStudioSnapshotTests`（后台离屏快照）+ **`cua-driver`（后台无前景交互/截屏/录屏，通过 `acceptance.py record-cua` 一等入账闭环）**；仅明确需要时才运行会接管真实鼠标的 `DokiMacUITests`。

| 证据层级 | 能证明 | 不能据此宣称 |
|---|---|---|
| 文档检查 (`check-docs.py`) | 链接、格式、摘要预算与无隐私泄露 | 编译、接口或实播通过 |
| 主机单测 (`swift test` / `unittest`) | 协议解析、并发状态机、同步合并与动效数学 | 站点存活、真实账号或 UI 布局正确 |
| 编译构建 (`build-app` / `generic`) | 对应平台目标编译链接通过 | 真机安装、UI 表现或实播通过 |
| 截图 / 离屏快照 | 静态排版、深浅色、缺图与文案截断 | 动效流畅度与真实网络稳定 |
| 限时录屏 / `cua-driver` 实操 | 真实交互流程、焦点/键盘流与过渡帧 | 所有设备与全部片源长期稳定 |
| 实网 / 实体机验收 | 当时设备、网络与样本的真实结果 | 全片库完整集或永久可用 |

<a id="work-plan"></a>

## 9. 当前待办与后续路线

| 事项 | 当前状态与下一步 |
|---|---|
| **实体机同步覆盖安装** | 实体 Apple TV 与实体 iPhone 待用户授权后按需重装最新补丁 |
| **M8 实体机综合联调** | 实体三端实网破盾、长播功耗、主屏 Widget 与灵动岛验收待用户决定开启时机 |
| **Mac UI 自动化签名** | 待 Apple Developer 协议生效后为 Debug 切换 Automatic 签名，消除 ad-hoc `SecurityAgent` 弹窗 |
| **共享核心持续解耦** | 视后续需求将 `AppModel.swift` 进一步拆分为独立 `@Observable` 子模型并评估包化 `App/AppleShared` |

<a id="references"></a>

## 10. 上游与许可证

- 官方接口：[Bangumi API](https://bangumi.github.io/api/)、[TMDB API](https://developer.themoviedb.org/docs/authentication-application)、[弹弹play 开放平台](https://doc.dandanplay.com/open/)、[bgmlist](https://bgmlist.com) 与 [bangumi-data](https://github.com/bangumi-data/bangumi-data)（CC BY 4.0，署名见 [NOTICE](../NOTICE.md)）。
- 第三方依赖（SwiftSoup、ArtCNN 权重/Shader 灵感等）按各自锁定文件与随包 LICENSE 单独核算，不将任何 GPL/AGPL 代码直接并入 Apple 客户端目标。
- 历史调研与旧版规范归档于 [HISTORY](HISTORY.md) 与 `docs/archive/`，不覆盖本文。
