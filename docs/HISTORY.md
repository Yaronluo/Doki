# 历史档案（非实施规范）

> 2026-11-04 · DOCS-002。这里合并保存旧版本方案、专项调研、UI历次纠正、旧配置/验收、启动提示词及整理前CURRENT_STATE。原文中的“当前”“最新”“必须”“已完成”只描述当时语境，不构成现在的指令或验收结论。
>
> 日常开发只读 [AGENTS](../AGENTS.md)、[项目规范](PROJECT_SPEC.md)、[当前状态](handoff/CURRENT_STATE.md)，按需查[配置](SETUP.md)。本档案不要求通读。旧源路径保留在目录中便于追溯；旧Markdown链接已重定位到档案对应章节，代码块内的历史路径/命令原样保留，不应直接当作当前命令执行。

## 原文件目录

| 原文件 | 对应历史快照 |
|---|---|
| `docs/Doki-设计方案-v0.2.md` | [原文](#history-doki-v0-2-38594d7a) |
| `docs/Doki-设计方案-v0.3.md` | [原文](#history-doki-v0-3-8bccefcf) |
| `docs/Doki-设计方案-v0.4.md` | [原文](#history-doki-v0-4-207367d7) |
| `docs/design/APPLE_NATIVE_UI.md` | [原文](#history-apple-native-ui-df35de7f) |
| `docs/design/APPLE_NATIVE_UI_HISTORY.md` | [原文](#history-apple-native-ui-history-a64d0728) |
| `docs/development/ACCEPTANCE.md` | [原文](#history-acceptance-c762fd72) |
| `docs/development/API_CONTRACTS.md` | [原文](#history-api-contracts-0be506d5) |
| `docs/development/AUTOMATIC_PLAYBACK.md` | [原文](#history-automatic-playback-75563d14) |
| `docs/development/DISCOVERY_CONTENT.md` | [原文](#history-discovery-content-bb964b89) |
| `docs/development/INTEGRATIONS_SETUP.md` | [原文](#history-integrations-setup-fdd602ba) |
| `docs/development/IZUKO_INTEGRATION_PLAN.md` | [原文](#history-izuko-integration-plan-d51299d9) |
| `docs/development/MANUAL_SOURCE_MEMORY.md` | [原文](#history-manual-source-memory-331c226d) |
| `docs/development/NATIVE_WALL_MIGRATION.md` | [原文](#history-native-wall-migration-aec56666) |
| `docs/development/PLAYBACK_LATENCY_SELECTION.md` | [原文](#history-playback-latency-selection-261a6875) |
| `docs/development/PLAYBACK_SOURCE_REWORK.md` | [原文](#history-playback-source-rework-c3d0f244) |
| `docs/development/REFRESH_CACHE_SYNC.md` | [原文](#history-refresh-cache-sync-9e35544f) |
| `docs/development/ROADMAP.md` | [原文](#history-roadmap-e48e416b) |
| `docs/development/SETUP.md` | [原文](#history-setup-6b0234ab) |
| `docs/handoff/CURRENT_STATE.md` | [原文](#history-current-state-f2c2031a) |
| `docs/handoff/DEEPSEEK_TV_PROMPT.md` | [原文](#history-deepseek-tv-prompt-7c9e28c1) |
| `docs/handoff/HANDOFF.md` | [原文](#history-handoff-8fefdcec) |
| `docs/integrations/DANDANPLAY.md` | [原文](#history-dandanplay-28293843) |
| `docs/参考实现与数据源接入.md` | [原文](#history-document-20e3f645) |


<a id="history-doki-v0-2-38594d7a"></a>

## 原文件：docs/Doki-设计方案-v0.2.md

<a id="history-doki-v0-2-38594d7a--doki--mac--iphone--apple-tv-三端追番客户端设计方案"></a>
# Doki — Mac / iPhone / Apple TV 三端追番客户端设计方案

> **历史版本**：实施依据已更新为 [v0.4](HISTORY.md#history-doki-v0-4-207367d7)。本文件保留早期探索，其中的接口示例、平台结论、范围和工期不再作为开发承诺。

> 版本 v0.2 ｜ 2026-10-29 ｜ 目标平台：iOS 27（最低 26）、tvOS 27（最低 26）、macOS 27（最低 26）
> **v0.2 变更**：拆解 Animeko 与 izuko-tv 后重写了三块——§4 源模型（改为按条目查询 + 浏览/自动匹配分层）、§5 tvOS 骨架（从 Netflix 改成 Apple TV App，数值换成实测值）、新增 §13 参考实现拆解与许可证说明。
> 本方案中的平台结论均已在本机 Xcode 27.1 / iOS 27.1 SDK / tvOS 27.0 SDK / Swift 6.4 上核对，Bangumi 接口以线上 `dist.json` 为准。仍属假设的部分在 M0 用 spike 验证（见附录 A）。

---

<a id="history-doki-v0-2-38594d7a--0-一页结论"></a>
## 0. 一页结论

先说三个判断，它们决定了后面所有设计：

**① 真正的工程量不在 UI，而在「对齐」和「流」。**
Netflix 式的货架首页大概两周能做出八成像；而「Bangumi 条目/章节 ↔ TMDB 季/集 ↔ 源站的『第N集/S01E03/EP03』」的大规模对齐，以及「m3u8 代理在多设备并发下不崩」，才是决定这个产品能不能天天用的东西。方案里这两块是独立子系统，不是播放器的一个 if 分支。

**② Apple TV 逼着你必须做一个服务端。**
tvOS SDK 里**根本没有 WebKit.framework**（已核实）。也就是说，任何需要"打开网页 → 执行 JS → 嗅探出真实播放地址"的解析，在 Apple TV 上物理不可能。既然必须在服务端做，就顺势把三端都做成瘦客户端：客户端只负责「展示 + 播放 + 上报」，解析、缓存、对齐、字幕转换全在 Ubuntu 上。这反而让三端代码量大幅下降。

**③ 元数据用 Bangumi 做骨、TMDB 做皮，IMDb 只借 ID 和评分。**
IMDb 没有面向个人开发者的公开 API（只有面向研究的 TSV 数据集和一堆第三方转售 API，直接爬违反其 ToS，且图片有防盗链）。你要的"大横幅"实际来自 TMDB 的 `backdrop` + 透明 `logo`，它和 IMDb 共用 ID 体系，`/find?external_source=imdb_id` 就能互转。所以：**Bangumi 出中文标题/章节/收藏/评分，TMDB 出横幅/剧照/透明 Logo，IMDb 评分用 OMDb 补一个数字**。这个组合既合法又便宜（都免费）。

外加一条必须提前想清楚的：**这类应用进 App Store 的概率很低**（Guideline 5.2.3 明确禁止协助获取侵权内容）。方案给「双轨发布」：一条合规线（纯播放器 + 用户自备源），一条自用线（自签/TestFlight）。这个选择会反向影响产品形态，见 §11。

最后，§13 拆解了你给的两个开源项目（Animeko / izuko-tv）：借哪个数据模型、借哪些 UI 数值、为什么它们的代码一行都不能抄。**建议先读那一节**，它解释了本方案里一半的取舍。

---

<a id="history-doki-v0-2-38594d7a--1-需求拆解与硬约束"></a>
## 1. 需求拆解与硬约束

<a id="history-doki-v0-2-38594d7a--11-需求清单"></a>
### 1.1 需求清单

| # | 需求 | 归属 | 难度 |
|---|---|---|---|
| R1 | 三端原生，最新 iOS，Liquid Glass | 客户端 | 中 |
| R2 | 接入 Bangumi：登录、收藏、章节、评分、日历 | 服务端 + 客户端 | 中 |
| R3 | 接入 IMDb/TMDB：大横幅、Logo、剧照 | 服务端 | 低 |
| R4 | 线上播放源搜索 → 解析 → 播放 | 服务端（解析）+ 客户端（播放） | **高** |
| R5 | Netflix TV 端风格界面 | tvOS 为主 | 中 |
| R6 | Ubuntu 家用服务器 + WireGuard | 基础设施 | 中 |
| R7 | 跨端进度同步、追番日历、离线 | 服务端 + 客户端 | 中 |

<a id="history-doki-v0-2-38594d7a--12-平台事实核查已在本机-sdk-验证"></a>
### 1.2 平台事实核查（已在本机 SDK 验证）

| 事实 | 证据 | 对设计的直接影响 |
|---|---|---|
| `glassEffect(_:in:)` 从 iOS 26 / macOS 26 / **tvOS 26** / watchOS 26 起可用，`visionOS` 不可用 | SwiftUICore swiftinterface `@available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, *)` | 三端可以共用同一套玻璃修饰符，**Apple TV 也能用真玻璃**，不必做 tvOS 降级分支 |
| `Glass` 支持 `.regular` / `.clear` / `.identity`，可 `.tint()`、`.interactive()` | 同上 `public struct Glass` | 可做低对比度背景下的 `clear` 变体、可交互高光 |
| `GlassEffectContainer` / `glassEffectID` / `glassEffectTransition` 三端可用 | SwiftUICore | 可以做"控件聚合成一滴玻璃"的形变动画（iOS/macOS 上用于播放器 HUD 收起） |
| `.buttonStyle(.glass)` / `.glassProminent` 可用 | SwiftUI swiftinterface | 次 CTA 用 `glass`；`glassProminent` 留给面板/弹层里的强调操作 |
| `TabView.tabBarMinimizeBehavior(.onScrollDown)` | iOS 26+ | iPhone 首页下滑时 TabBar 收起，给海报让位 |
| `NavigationTransition.zoom(sourceID:in:)` + `matchedTransitionSource` | iOS/macOS 26+ | 海报 → 详情页的"生长"转场，Netflix 感的关键之一 |
| **tvOS SDK 无 WebKit.framework** | `ls AppleTVOS27.0.sdk/.../WebKit.framework` → 不存在 | **解析必须在服务端**；客户端不做任何 DOM/JS |
| `NEVPNManager` tvOS 17+ 存在，但家用自签应用拿不到 `packet-tunnel` entitlement | NetworkExtension 头文件 / entitlement 规则 | Apple TV **不要指望跑 WireGuard**；它待在家里走局域网即可 |
| Bangumi `access_token` 有效期 604800s（7 天），`refresh_token` 轮换 | 官方 How-to-Auth | **`client_secret` 绝不能进客户端**，必须服务端代换 token + 服务端定时刷新 |
| Bangumi 集数进度：`PATCH /v0/users/-/collections/{subject_id}/episodes`（批量）、`PUT /v0/users/-/collections/-/episodes/{episode_id}`（单集） | `dist.json` paths | 单集上报用 PUT，批量补录用 PATCH，别写反 |
| IMDb 无公开 API；TMDB 有 `/find` + `/tv/{id}/images` | — | 见 §3 |

<a id="history-doki-v0-2-38594d7a--13-不做什么防止范围爆炸"></a>
### 1.3 不做什么（防止范围爆炸）

- 不做弹幕（需要中心化弹幕池 + 高性能渲染，是另一个产品）
- 不做 BT/PT 下载（版权与复杂度双高；用「自有库 provider」替代，见 §4.2）
- 不做转码农场（只在必要时 `-c copy` 重封装，不做重编码）
- 不做社交/评论（Bangumi 已有，跳转即可）
- 不做 Android/Windows（先把三端做透）

---

<a id="history-doki-v0-2-38594d7a--2-总体架构"></a>
## 2. 总体架构

<a id="history-doki-v0-2-38594d7a--21-拓扑"></a>
### 2.1 拓扑

```
  iPhone / Mac ──────── WireGuard (10.10.0.0/24) ────────┐
  Apple TV   ──────── LAN (192.168.1.0/24) ──────────────┤
                                                         ▼
        Ubuntu 24.04  ·  "Doki Hub"          不对公网开放，无公网端口
          ├─ Caddy :443                TLS / 反代 / 限流
          ├─ doki-api                  Fastify：鉴权 / 同步 / 元数据聚合
          ├─ doki-worker               Playwright 解析 · ffmpeg 转封装 · 回写队列
          ├─ Postgres + Redis          状态 / 缓存 / 任务队列
          └─ /var/cache/doki           remux 分片与图片缓存
                                                         │
                                                         │ 出站 HTTPS
                                                         ▼
             api.bgm.tv          api.themoviedb.org          各播放源站
             元数据 / 收藏         横幅 / Logo              搜索 / 解析
```

**关键点：Hub 不出公网。** 只有 WireGuard 网段和局域网能访问。这既是安全边界，也省掉一整套鉴权/防刷/防 CC 的工作量。代价是：iPhone 在蜂窝网络下必须连上 WireGuard 才能用（元数据可以本地缓存兜底，见 §6.4）。

Apple TV 永远在家 → 走 LAN，不受 VPN 影响。这是刻意的拓扑选择：**别让电视依赖手机的热点或隧道**。

<a id="history-doki-v0-2-38594d7a--22-三种链路按代价排序"></a>
### 2.2 三种链路，按代价排序

| 链路 | 何时用 | 客户端拿到的 URL | 带宽成本 |
|---|---|---|---|
| `direct` | 源站直链无需 Referer/Cookie，且 CDN 允许 | 源站原始 m3u8 | 0（不经服务器） |
| `relay` | 源站校验 Referer/UA/Cookie，或需要重写分片 | `https://hub/s/{token}/master.m3u8` | 全程过家宽上行 |
| `remux` | 源是 MPEG-TS + AC3、或 iOS 不吃的封装 | `https://hub/s/{token}/master.m3u8`（服务端转封装后） | 全程过上行 + CPU |

解析器先探测，能 `direct` 就 `direct`——这直接决定了你在外面看番会不会卡。家宽 100Mbps 上行大约能撑 3 路 1080p relay，4K 基本只能 1 路。

<a id="history-doki-v0-2-38594d7a--23-技术选型"></a>
### 2.3 技术选型

| 层 | 选型 | 理由 |
|---|---|---|
| 客户端 | SwiftUI，单仓多 target，Swift 6 strict concurrency | Liquid Glass / 焦点引擎 / AVPlayer 都只有原生能吃满；React Native 在 tvOS 上等于放弃焦点系统 |
| 服务端 | Node 22 + TypeScript + Fastify + Zod + Drizzle | 解析器天然是 JS（Playwright 就在 Node 里），一套运行时省掉跨语言调试 |
| 抓取 | Playwright（Chromium）+ undici | 需要真浏览器处理加密/风控；undici 做流代理性能足够 |
| 队列 | BullMQ（Redis） | 搜索/解析/回写/预热都是后台任务，需要重试与并发控制 |
| 存储 | Postgres 16 + Redis 7 | 元数据/对齐/进度用 PG；热点缓存/锁/队列用 Redis |
| 媒体 | ffmpeg（仅 `-c copy`） | 只做重封装与字幕转换，不重编码 |
| 网关 | Caddy | 自动 TLS、反代、限流一行配置 |
| 隧道 | WireGuard（`wg-quick`）| 你已有；split tunnel 只放 10.10.0.0/24 + 192.168.1.0/24 |

> 备选：服务端也可以全 Go（流代理吞吐更好、单二进制部署更爽），但 provider 脚本要么退化到 goja（ES5.1，写现代 JS 会疼），要么额外起一个 Node 子进程。**一个人维护，就选一个运行时**——这是我的建议。

---

<a id="history-doki-v0-2-38594d7a--3-元数据层"></a>
## 3. 元数据层

<a id="history-doki-v0-2-38594d7a--31-三个数据源的职责边界"></a>
### 3.1 三个数据源的职责边界

| 数据 | 来源 | 说明 |
|---|---|---|
| 中文标题、别名、简介、标签 | Bangumi `/v0/subjects/{id}` | `name_cn` + `infobox` 里的别名，是搜索匹配的黄金数据 |
| 章节列表、放送日期、时长 | Bangumi `/v0/episodes?subject_id=` | 追番日历、进度回写的基准 |
| 收藏状态、评分、吐槽 | Bangumi 用户接口 | 唯一真源，客户端只读缓存 |
| 大横幅、剧照、透明 Logo、预告片 | TMDB `/tv/{id}/images` | `backdrop` 选 1920×1080，`logo` 选 `iso_639_1 in [zh, ja, en, null]` |
| IMDb ID / 评分 | TMDB `external_ids` / OMDb | 评分只显示数字徽章，不落库依赖 |
| 关联作品（续作/前作/同系列） | Bangumi `/v0/subjects/{id}/subjects` | 直接喂给「More like this」货架 |

图片规格（TMDB）：`w780` 用于货架，`w1280` 用于详情页头图，`original` 仅用于 Hero；`logo` 用 `original`（透明 PNG）。全部过 Hub 的图片代理做尺寸归一与磁盘缓存，避免客户端各自处理防盗链。

<a id="history-doki-v0-2-38594d7a--32-bangumi-接入"></a>
### 3.2 Bangumi 接入

**OAuth 走服务端代换（broker）**，因为 `client_secret` 不能下发，且 refresh_token 会轮换。

```
iPhone/Mac:  App ──ASWebAuthenticationSession──▶ bgm.tv/oauth/authorize?redirect_uri=doki://oauth/bgm
                  ◀── doki://oauth/bgm?code=xxx&state=yyy ──
             App ──POST /v1/auth/bgm/exchange {code,state}──▶ Hub
             Hub ──POST bgm.tv/oauth/access_token (client_secret)──▶ 存 token（加密）
                  ◀── {deviceToken} ──
tvOS:        电视显示 QR + 6 位码 ──▶ 手机 App 扫码 ──▶ 同样的 exchange ──▶ 发 deviceToken 给电视
```

tvOS 上 `ASWebAuthenticationSession` 虽然从 tvOS 16 起就有，但让用户拿遥控器输 Bangumi 密码是反人类设计。**统一走设备码**，顺便把"手机已登录，电视自动登录"做成卖点。

**缓存与限流**
- 元数据 TTL：条目详情 7d、章节 1d、日历 6h、用户收藏 5min、搜索 5min（负结果 10min）
- Hub 侧全局限速 ≤ 1 req/s 到 `api.bgm.tv`，带退避（429/5xx 指数退避 + 抖动）
- User-Agent 必须可识别：`Doki/0.1 (https://github.com/<you>/doki)`，这是 Bangumi 的硬要求
- 所有响应落 `raw jsonb`，方便日后改 schema 时回放

**写回（这是最容易做错的地方）**
- 单集进度：`PUT /v0/users/-/collections/-/episodes/{episode_id}` body `{"type": 2}`（2 = 看过）
- 批量补录：`PATCH /v0/users/-/collections/{subject_id}/episodes`，body 是 `{episode_id: type}` 的映射
- 收藏：`PATCH /v0/users/-/collections/{subject_id}`，`{type, rate, ep_status, comment, tags, private}`，字段全可选
- **幂等**：所有写操作进 `outbox` 表，带去重键（`user+ep+type`），失败指数退避，最多重试 8 次后进死信并在 UI 上提示「同步失败」

<a id="history-doki-v0-2-38594d7a--33-三方-id-对齐核心子系统之一"></a>
### 3.3 三方 ID 对齐（核心子系统之一）

```
Bangumi 条目 (subject, type=2, eps=12, date=2024-04)
        │
        ├─① infobox 里有 IMDb/TMDB 链接？→ 直接用
        ├─② TMDB /search/tv?query=name_cn&language=zh-CN&year=2024
        │     再用 name(日文) 搜一次，合并候选
        ├─③ 打分：标题相似度 0.45 + 年份 0.2 + 集数 0.15 + 语言 0.1 + 海报感知哈希 0.1
        └─④ score ≥ 0.75 自动绑定；0.55~0.75 标灰待确认；< 0.55 交给人工
```

**"季"的坑**：Bangumi 一个条目通常 = 一个 cour（12/13 集），而 TMDB 常把两季合成一个 show 的 S1/S2，也有反过来把 24 集拆两季的。所以映射不能只存 `tmdb_id`，必须存 `(tmdb_id, season, episode_offset, rule)`：

| 场景 | 规则 |
|---|---|
| 一一对应 | `rule=direct`, `season=S`, `offset=0` |
| Bangumi 24 集 ↔ TMDB S1+S2 | `rule=split`, `season=1`, `splitAt=12` |
| Bangumi 从第 13 集开始的续作 ↔ TMDB S2 | `rule=season`, `season=2` |
| TMDB 集数多出总集篇/OVA | `rule=filter`, 按 airdate 对齐 |
| 实在对不上 | `rule=manual` + 人工在后台点两下 |

**章节 ↔ 源站集数**是另一个维度：源站可能是「第05集」「EP05」「[05]」「S01E05」，也可能是纯播放列表顺序。解析时统一抽 `episodeIndex`，优先级：显式季集号 > 中文"第N集/话" > 方括号数字 > 列表序号。抽不出来就按列表序号，并降置信度。

> 建议把这个映射做成**可修正的**：详情页里长按某一集 → 「这一集对应的源不对」→ 手动指定。数据攒起来后，对齐准确率会从 80% 爬到 97%，这是长期护城河。

<a id="history-doki-v0-2-38594d7a--34-领域模型swift-侧共享"></a>
### 3.4 领域模型（Swift 侧共享）

```swift
public struct Subject: Identifiable, Hashable, Sendable {
    public let id: Int                 // bgm subject id
    public let title: String           // name_cn，空则退回 name
    public let originalTitle: String
    public let year: Int?
    public let episodeCount: Int
    public let summary: String
    public let score: Double?
    public let rank: Int?
    public let tags: [String]
    public let posterURL: URL?
    public let backdropURL: URL?       // 来自 TMDB
    public let logoURL: URL?           // 透明 logo，Hero 用
    public let imdbID: String?
    public let imdbRating: Double?
    public let collection: CollectionState?
    public let airWeekday: Int?        // 1...7
}

public struct Episode: Identifiable, Hashable, Sendable {
    public let id: Int                 // bgm episode id
    public let subjectID: Int
    public let sort: Double
    public let title: String
    public let airdate: Date?
    public let duration: Duration?
    public let kind: Kind              // .main / .special / .op / .ed
    public var watched: Bool
    public var progress: PlaybackProgress?
}
```

---

<a id="history-doki-v0-2-38594d7a--4-播放源子系统"></a>
## 4. 播放源子系统

<a id="history-doki-v0-2-38594d7a--41-为什么必须是服务端"></a>
### 4.1 为什么必须是服务端

| 需求 | 客户端能做吗 | 结论 |
|---|---|---|
| 打开源站页面、执行 JS、嗅探 m3u8 | iOS/macOS 可以（WKWebView），**tvOS 不行（无 WebKit）** | 服务端 |
| 给每个分片带 `Referer`/`Cookie` | AVPlayer 无法对 HLS 分片逐个设 header | 服务端代理 |
| 绕过 Cloudflare/JS 挑战 | 客户端做会被杀，且耗电 | 服务端 |
| 统一缓存、统一测速、统一健康度 | 三端各做一遍等于三倍 bug | 服务端 |

<a id="history-doki-v0-2-38594d7a--42-provider-协议插件化不是写死"></a>
### 4.2 Provider 协议（插件化，不是写死）

不要自己发明源格式。Animeko 已经把它迭代了两年、有完整的文档和订阅仓库，直接对齐它的 `MediaSource` 模型能省掉半年的试错（许可证约束见 §13：**照模型实现，不抄代码**）。

它的三个设计决定值得原样照搬：

**① 查询以「条目」为单位，不以「集」为单位。**

```ts
interface MediaSource {
  // 返回该条目在本源能拿到的全部资源：每集的单集资源、每条线路、合集
  fetch(subject: SubjectRef): Promise<Media[]>   // 不按当前集裁剪
  browse?(keyword: string): Promise<BrowseSubject[]>  // 手动查找用
}

interface Media {
  mediaId: string          // 跨查询稳定：下载去重、线路记忆都靠它
  episodeRange: Range      // 这条资源覆盖第几集到第几集，合集就是 [1, 12]
  channel?: string         // 线路：字幕组 / 语言 / 画质
  kind: 'hls' | 'mp4' | 'magnet' | 'file'
  url: string
  headers?: Record<string, string>
}
```

按集搜的话，切一集就要搜一次站、解析一次页面；按条目搜，**整季只搜一次**，切集只是换个 `mediaId`。这是首帧能不能做到 1 秒的分水岭。

**② 浏览是第一等公民，自动匹配是可选的第二层。**

- 列表规则只负责"把站点上的东西列出来"：搜索结果 → 条目页 → 线路列表 / 剧集列表 → 播放页 → 视频地址。
- 自动匹配再叠一层：名称过滤、集号正则、线路 tier。

把两者拆开的原因很实际：OVA、SP、总集篇、剧场版天生没有"第几集"，自动匹配再聪明也对不上，必须留一条手动选的路。这条手动路径在电视上尤其重要——它是唯一能救回"自动匹配全错"的兜底。

**③ 订阅文件可以直接吃 animeko-subs 的格式。**

```json
{
  "id": "acg.example",
  "factoryId": "web-selector",
  "version": 2,
  "clientVersions": ">=6.3.0",
  "arguments": {
    "name": "示例源",
    "iconUrl": "https://...",
    "searchConfig": {
      "searchUrl": "https://.../search?wd={keyword}",
      "requestInterval": 3000,
      "subjectFormatId": "json-path-indexed",
      "selectorSubjectFormatJsonPathIndexed": { "...": "..." }
    },
    "tier": 0,
    "channelTiers": { "简中": 0, "繁中": 1, "杜比": 6 }
  }
}
```

`channelTiers` 是这份格式里最被低估的东西：它给线路（字幕组 / 语言 / 画质）排了序，`简中 = 0` 优先、`杜比 = 6` 垫底。我们的自动选源直接用它的排序，不用自己猜"哪个字幕组好"。

四种实现（全部跑在服务端）：

| 类型 | 形态 | 典型来源 |
|---|---|---|
| `selector` | CSS 选择器 + 正则，抓 HTML | 大多数站点 |
| `json-api` | 请求模板（含 `{var}` 代入）+ JSONPath | SPA 站点，HTML 里没数据 |
| `rss` | RSS/Atom → 磁力/直链 | 动漫花园、蜜柑计划 |
| `library` | WebDAV / Emby / Jellyfin | 自有库（合规线的核心） |

**执行细节**：`selector` 用 Playwright 取 DOM 后跑选择器，`json-api` 用 undici 发模板请求 + JSONPath。两者都要套 `requestInterval` 节流——源站按 IP 限流，一季 12 集连发必然 403。再加 5% 的"怪源"用沙箱 JS 兜底（QuickJS，8s 超时，域名白名单），别让 95% 的常规源陪它一起复杂。

**为什么必须服务端执行**：tvOS 没有 WebKit，客户端连 DOM 都没有；而且 `requestInterval`、缓存、关键词链这些状态天生属于服务端。客户端只拿最终的 `Media[]`。

<a id="history-doki-v0-2-38594d7a--43-自动匹配与线路选择"></a>
### 4.3 自动匹配与线路选择

三步，每一步都要留人工兜底。

**第一步：名称过滤。**
用中文名、日文原名、罗马字各搜一次；都对不上时按"带季度标记的别名 → 由系列关系推出的基础名"回退。这里有个反直觉的坑：站点给续作起名往往以第一季为基础（「出包王女 第二季」），而 Bangumi 用官方译名（「更多 出包王女」），**只用官方名去搜必然零结果**。所以关键词链要按顺序试，并且把"这个关键词搜到过条目页"记进缓存——下次先试搜到过的，没搜到的不再浪费请求。

归一化规则：繁→简、全角→半角、去「第 N 季 / Season N / 第 N 期」、去掉年份后缀。

**第二步：集号对齐。**
优先级：`SxxExx` > 「第 N 集 / 话 / 話」> 方括号数字 > 列表序号。抽不出来就按列表序号并降置信度。合集资源的 `episodeRange` 是 `[1, N]`，单集是 `[n, n]`，两者要能共存——不然"合集"和"第 3 集"会打架。

**第三步：线路排序。**

```ts
rank = 0.40 * (1 - normalizedChannelTier)   // 来自订阅文件的 channelTiers
     + 0.20 * episodeConfidence             // 集号是解析出来的还是猜的
     + 0.15 * qualityScore                  // 1080p > 720p > 4K（家宽不够时降权）
     + 0.15 * providerHealth                // 滚动成功率
     + 0.10 * lastUsedBonus                 // 上次这条线路成功过
```

`channelTiers` 让"简中优先、杜比垫底"变成数据而不是代码，用户改订阅文件就能调排序。

**缓存**：源查询结果按 `(subjectId, providerId, keywordSet)` 存，TTL 6 小时；条目详情页打开时就后台预热（BullMQ 低优先级），点播放时命中率能到 85%+。切集不重新查询——只换 `mediaId`。

<a id="history-doki-v0-2-38594d7a--44-播放计划"></a>
### 4.4 播放计划

```json
{
  "episodeId": 1024,
  "subjectId": 253,
  "title": "第 5 话 你叫什么名字",
  "resumeAt": 312.5,
  "sources": [
    { "id": "st_9f3", "mode": "relay",  "url": "https://hub.home/s/st_9f3/master.m3u8",
      "mediaId": "girigiri:1123:3", "channel": "简中", "quality": "1080p",
      "episodeRange": [3, 3], "provider": "acg.example", "ttfbMs": 420 },
    { "id": "st_2b1", "mode": "direct", "url": "https://cdn.example/x/index.m3u8",
      "mediaId": "b:7781:0", "channel": "繁中", "quality": "720p",
      "episodeRange": [1, 12], "provider": "b.example", "ttfbMs": 180 }
  ],
  "subtitles": [
    { "lang": "zh-Hans", "label": "简中", "url": "https://hub.home/s/sub_88/zh.vtt", "format": "vtt" }
  ],
  "next": { "episodeId": 1025 }
}
```

客户端**按顺序尝试**，首个分片 TTFB > 2.5s 或 `AVPlayerItem.status == .failed` 就换下一个，最多 3 个。切换时保留播放位置，用户无感。

**一次点播的完整时序**（实现时照着这条链排查最快）：

```
1. tvOS 焦点落在「第 5 话」 → 点击
2. GET /v1/episodes/1024/play
3. Hub: 命中该条目的源结果（整季）？
   ├─ 是 → 直接挑线路并解析（~300ms）
   └─ 否 → 投递低优任务，返回 202 + 任务 id，客户端显示"正在寻找片源"
4. resolve 产出 stream（Playwright 3~8s），写 Redis，签 token
5. 返回 PlaybackPlan（≤3 个源，按健康度排序）
6. 客户端 AVPlayer 起播；同时上报 play_start（用于统计源质量）
7. 播放中每 5s 本地落盘，每 15s 批量上报
8. 播放到 80% 时预解析「下一集」，实现无缝连播
9. 进度 ≥ 90% → outbox → Bangumi PUT 单集已看
```

第 3 步的"有缓存直接给"很关键：**用户第二次点同一集，绝不能再等 8 秒**。

<a id="history-doki-v0-2-38594d7a--45-流代理最容易踩坑的地方"></a>
### 4.5 流代理（最容易踩坑的地方）

**签名**：`/s/{streamId}/{path}?sig=<HMAC(secret, streamId+exp)>`，TTL 6h，绑定设备。

**m3u8 重写**：
```
#EXTM3U
#EXT-X-KEY:METHOD=AES-128,URI="https://hub/s/st_9f3/key/0?sig=..."   ← 改写
#EXT-X-MAP:URI="https://hub/s/st_9f3/init/0.mp4?sig=..."             ← 改写
#EXTINF:9.009,
https://hub/s/st_9f3/seg/0.ts?sig=...                                 ← 改写
```
- token → upstream 的映射存 Redis（`streamId → {baseURL, headers, providerId}`），分片路径只在内存里拼接，**不落库**
- 支持 Range 透传（有些源用 byte-range 的多段 m3u8）
- `Content-Type` 归一化（源站经常把 m3u8 返回成 `text/plain`，AVPlayer 会拒播）
- 并发：单流最多 4 个分片并行，全局连接池按 provider 隔离，避免一个坏源拖垮全部

**重封装兜底**：当探测到 `MPEG-TS + AC3`（iOS/tvOS 不吃 AC3 于 HLS 的情况）或 `H.264 + MP3` 时，`ffmpeg -i <upstream> -c copy -f hls -hls_time 6 -hls_playlist_type event` 落盘到 `/var/cache/doki/remux/{streamId}`，边转边播。**只 copy 不重编码**，CPU 占用约 2~5%，一台 N100 也能扛 3 路。

**健康度**：每个 provider 记 `success/fail`、`ttfb_p50`、`stall_count`，滚动窗口 200 次。低于 0.6 自动降权，低于 0.3 自动禁用并发企业微信/Telegram 通知你（可选）。

<a id="history-doki-v0-2-38594d7a--46-字幕"></a>
### 4.6 字幕

| 输入 | 处理 | 输出 |
|---|---|---|
| `.vtt` / `.srt` | 直接转 VTT，编码统一 UTF-8 | 内嵌 or 外挂 |
| `.ass`（字幕组特效） | 服务端 `ffmpeg -i in.ass out.vtt`，保留对白与基础样式，丢特效 | 外挂 VTT |
| 需要特效 | 可选：`-vf subtitles=in.ass` 烧录（**只在用户显式开启时**，且只对单集） | 硬字幕 |
| 源内嵌字幕 | 用 `AVPlayerItem` 的 legible 轨道 | 原生 |

客户端渲染用**自绘 overlay**（`AVPlayerViewController.contentOverlayView` 里放 `CATextLayer` / CoreText），而不是依赖 `AVPlayerItemLegibleOutput`——理由：只有自绘才能控制字幕位置/描边/字号，且三端一致。代价：AirPlay / 画中画时 overlay 不跟随（这是已知取舍，接受）。

<a id="history-doki-v0-2-38594d7a--47-播放器实现"></a>
### 4.7 播放器实现

```swift
// 统一播放控制：三端一份，平台差异用 #if
@MainActor
final class PlaybackController: ObservableObject {
    private let player = AVPlayer()
    private var candidates: [PlaybackSource]
    private var currentIndex = 0
    private var timeObserver: Any?

    func start(plan: PlaybackPlan) async {
        candidates = plan.sources
        await tryPlay(at: 0, resumeAt: plan.resumeAt)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 5, preferredTimescale: 600), queue: .main
        ) { [weak self] t in self?.report(t) }
    }

    private func tryPlay(at index: Int, resumeAt: Double) async {
        guard index < candidates.count else { return failoverExhausted() }
        let src = candidates[index]
        // 注意：不要用私有的 AVURLAssetHTTPHeaderFieldsKey，需要 header 就走 relay
        let asset = AVURLAsset(url: src.url)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 15
        player.replaceCurrentItem(with: item)
        player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600))
        // 2.5s 内没起来就换源
        if await !waitForReady(item, timeout: .seconds(2.5)) {
            await tryPlay(at: index + 1, resumeAt: resumeAt)
        }
    }
}
```

平台差异：

| | iOS | tvOS | macOS |
|---|---|---|---|
| 容器 | `AVPlayerViewController`（inline ↔ fullscreen） | `AVPlayerViewController` | `AVPlayerView` |
| 控件 | 系统控件 + 自定义玻璃 HUD | **用系统传输条**（tvOS 26 已是 Liquid Glass），只加 `contentOverlayView` | 系统控件 + 菜单栏命令 |
| 手势/输入 | 双击左右快进、上下滑音量/亮度 | 焦点 + 遥控器（左右 10s、长按快进） | 键盘（空格、←→、↑↓、F） |
| 画中画 | `AVPictureInPictureController` | 不支持 | 支持 |
| 后台音频 | `AVAudioSession.playback` + `UIBackgroundModes: audio` | — | 支持 |
| Now Playing | `MPNowPlayingInfoCenter` + 远程命令 | — | `MPNowPlayingInfoCenter` |

**别忘了这两件事：**
1. `AVPlayerItem.externalMetadata` 塞标题/封面/简介，AirPlay 和锁屏才有东西显示。
2. tvOS 上 `AVDisplayManager` 开「匹配内容」才能输出 24p/HDR，否则会有 3:2 pulldown 的抖动。

<a id="history-doki-v0-2-38594d7a--48-离线下载"></a>
### 4.8 离线下载

- 仅对 **非 DRM** 的 HLS 有效，用 `AVAssetDownloadURLSession` + `AVAssetDownloadConfiguration`
- 走 relay 的源，下载 URL 同样带签名，过期则续签（下载队列里存 `streamId` 而非完整 URL）
- 存储：`Library/Caches/Downloads`，`isExcludedFromBackup = true`
- 配额：默认 20GB，超了按「最近最少看」淘汰
- 版权提示：下载的文件仅本机可播，App 内不做导出/分享入口

---

<a id="history-doki-v0-2-38594d7a--5-界面设计"></a>
## 5. 界面设计

<a id="history-doki-v0-2-38594d7a--51-设计原则玻璃穿在控制层不穿在内容上"></a>
### 5.1 设计原则：玻璃穿在控制层，不穿在内容上

Apple 自己的 HIG 说得很直白：Liquid Glass 属于**导航与控件层**，不属于内容。Netflix 的界面是纯平、纯黑、无 chrome 的——把海报做成毛玻璃会立刻变成"水果糖"，而且 tvOS 上每张卡都开玻璃会让 GPU 直接跪。

**玻璃预算：一个屏幕同时最多 3 层玻璃，且面积不超过屏幕 15%。**

设计 token（三端共用，写进 `DokiUI/Theme.swift`）：

| token | 深色 | 浅色 | 用途 |
|---|---|---|---|
| `page` | `#2C2C2E` | `#BFC4C7` | 页面底（不是纯黑/纯白，见 §5.3） |
| `surface` | `#1C1C1E` | `#FFFFFF` | 卡片、面板、列表行 |
| `textPrimary` | `#FFFFFF` @90% | `#000000` | 标题 |
| `textSecondary` | `#FFFFFF` @62% | `#000000` @60% | 元信息、副标题 |
| `accent` | **条目取色** | 同 | 主 CTA、进度条填充、焦点圆钮 |
| `glassFill` | `onSurface` @**10%** | 同 | 玻璃底，由 `glassEffect` 的 `tint` 给出 |
| `rPoster` / `rPill` | 16 / 32 | 同 | 圆角 |
| `shelfGap` / `rowGap` | 40 / 40 | 同 | 间距 |

**`accent` 不是品牌色**，是每部番从封面里提的：封面缩到 32×32 求主色 → 转 HSL → 把饱和度夹到 `0.45~0.70`、亮度夹到 `0.55~0.65`（保证在深色底上够亮、在浅色底上够深）。同一部番的海报在首页、详情页、播放器圆钮里是同一个色。

透明度不随手写，用一组固定阶梯（黄金分割比，视觉上等差感最好）：

```swift
enum Alpha { static let strong = 0.90; static let medium = 0.618
             static let base = 0.50;   static let weak = 0.382
             static let disabled = 0.12 }
```

> 不要用 `Material` + 自绘模糊去仿玻璃：一是不跟系统的折射/高光走，二是 tvOS 上自绘 blur 直接掉帧。只调 `glassEffect` 的 `tint` 与形状。

| 该用玻璃 | 不该用玻璃 |
|---|---|
| 顶部导航胶囊栏、TabBar | 海报卡、剧集卡 |
| 播放器 HUD、进度条、音量条 | 详情页背景 |
| 选集抽屉、设置面板、Toast | 列表行背景 |
| 悬浮的「继续观看」迷你条 | 任何需要读文字的密集区域 |

<a id="history-doki-v0-2-38594d7a--52-信息架构"></a>
### 5.2 信息架构

```
iPhone                          Mac                            Apple TV
├─ 首页 (推荐/继续看)            ├─ 侧边栏：首页/新番/收藏/搜索   ├─ 左图标栏：探索/搜索/追番/时间表/设置
├─ 新番日历                     ├─ 内容区：网格/货架             ├─ 首页：Hero 态 + 海报墙/货架
├─ 搜索                         ├─ 右侧 Inspector：详情/选集      ├─ 详情：剧照 + Logo + 选集/评论
└─ 我的 (Bangumi 账号/设置)      └─ 菜单栏 + 设置窗口             └─ 播放器
```

<a id="history-doki-v0-2-38594d7a--53-tvos骨架不是-netflix是-apple-tv-app"></a>
### 5.3 tvOS：骨架不是 Netflix，是 Apple TV App

先纠正我自己：上一版按 Netflix 写了「玻璃胶囊顶栏 + 圆角 Hero 卡」。看过 izuko-tv 的实测截图和源码后，它的骨架其实更接近 **Apple TV App + Prime Video**——Netflix 的影子只剩「横向货架」和「自动预览」两件事。这两种骨架的差别是根子上的：

| | Netflix 骨架 | Apple TV App 骨架（izuko 走这条） |
|---|---|---|
| 导航 | 顶部横向 tab | **左侧图标栏**，无文字标签 |
| 背景 | 圆角 Hero 卡 | **全出血剧照 + 羽化边缘**，压到页面底下 |
| 标题 | 文字排版 | **透明 Logo 位图**，可以很大 |
| 容器 | 卡片有底色/描边 | **零容器**，只有圆角和投影 |
| 焦点 | 放大 + 白框 | **只放大 + 投影，不画框** |
| 主色 | 品牌红 | **条目取色**（从封面提） |

所以下面这张规格表是**实测值**，不是拍脑袋：izuko 的 Android TV 画布是 960×540 dp，tvOS 是 1920×1080 pt，**正好 ×2**，可以逐项换算。

| 元素 | izuko (dp @960) | tvOS (pt @1920) | 说明 |
|---|---|---|---|
| 内容左缘 | 48 | 96 | 与详情页文字左缘对齐 |
| 卡片左出血 | 16 | 32 | 卡片可以滑到图标栏下面 |
| 页尾内边距 | 48 | 96 | |
| 侧栏收起宽 | 48 | 96 | 图标 32dp→64pt，居中 |
| 海报卡基准宽 | 112 | 224 | 最小 118dp→236pt，列数按内容宽算 |
| 封面比例 | 0.72 (w/h) | 0.72 | 不是 2:3，更瘦 |
| 卡片圆角 | 8 | 16 | |
| 列距 / 行距 | 20 / 20 | 40 / 40 | 注释直接写了「Apple 规范 40pt」 |
| 组标题到卡片 | 18 | 36 | |
| 番名行高 | 18sp × 2 行定高 | 36pt | 定高防跳版 |
| 副标题 | 11.5sp | 23pt | 正好是 tvOS Caption 2 |
| 聚焦缩放 | 1.12（无框）/ 1.10（带框） | 同 | |
| 聚焦动画 | 150 ms | 同 | 比手感直觉的 250ms 快很多 |
| 焦点框（需要时） | 1.75 | 3.5 | 他们的注释：Prime Video 4K 截图实测 7px |
| 进度条 | 高 3 / 底距 2 / 轨道 30% 白 | 6 / 4 / 30% | 填充色 = 条目取色 |
| 圆钮直径 | 32 / 48 | 64 / 96 | 聚焦时填充主色 80% |
| Hero 按钮 | 圆角 8、描边 0.5、内边距 14/8、图标 20、整体 ×0.9 | 16 / 1 / 28/16 / 40 | |
| Hero 文字底 | 268 | 536 | 首屏下半留给货架 |
| Hero 态货架顶 | 310 | 620 | |
| 页面底色（深） | rgb(44,44,46) | `#2C2C2E` | Apple TV App 的实测底色 |
| 页面底色（浅） | `#BFC4C7` | 同 | 见下面的浅色主题 |

<a id="history-doki-v0-2-38594d7a--效果预览"></a>
#### 效果预览

![tvOS 首页效果预览](assets/preview-tvos-home.png)

*1920×1080 pt 渲染，4K 输出。左图标栏与海报墙来自 izuko，按钮材质、徽章、圆角、字体与焦点态来自 Apple。*

「izuko 的骨架 + 苹果的皮肤」具体改了七处：

| izuko 原样 | 苹果化处理 | 理由 |
|---|---|---|
| 紫色实心 CTA | **Liquid Glass 染色胶囊**：blur 22 + 内侧 1px 高光 + 顶部渐层 | 玻璃是苹果的控件语言，染色保住"条目取色" |
| 灰底次按钮 | `.glass` 胶囊（blur 26 / 饱和 190%） | 与主按钮同一材质族，只差染色 |
| 8dp 圆角 | 16pt 连续圆角 | tvOS 的 squircle 观感 |
| 无徽章 | `4K / HDR / 全景声` 玻璃小徽章 | Apple TV App 的招牌信息层 |
| 纯文字番名 | SF Pro Display，字距 +1，96pt | 苹果的标题排版更紧、更满 |
| 只放大不画框 | **保留**：1.12 + 44px 投影 + 顶部 1px 高光 | tvOS 原生焦点就是这套，不该改 |
| 左图标栏 | **保留不动** | Apple TV App 用的是顶部 tab，这里刻意不跟——你要的是 izuko 的骨架 |

一句话：**骨架不苹果，材质和排版苹果。** 苹果的部分全部集中在"控件层"（按钮、徽章、焦点、字体、圆角），内容层（海报、剧照、番名）保持 izuko 的克制——这恰好也是 Liquid Glass 的设计约束（见 §5.1）。

线框版（标了尺寸，供实现对照）：

![tvOS 首页线框（Apple TV App 骨架）](assets/tvos-home-wireframe-v2.png)

*① 左侧图标栏 ② 羽化背景 + 透明 Logo ③ 条目取色的主 CTA ④ 2 行定高的番名块 ⑤ 只放大不画框的焦点态。*

<a id="history-doki-v0-2-38594d7a--hero-态唯一值得多花两周的地方"></a>
#### Hero 态：唯一值得多花两周的地方

izuko 的「hero 态」是整套 UI 里最贵的部分，也是最像 Apple TV 的地方：焦点落到某张卡上，整页背景换成那部番的剧照，标题浮上来，卡片淡下去。它的状态机值得照抄（参数是源码里的真实值）：

```
焦点落卡
  └─ 300ms 防抖（快速划卡不触发）
       ├─ 深色主题、未开模糊：整屏压黑 → 黑度 > 0.95 才让背景图淡入（防闪）
       ├─ 开了模糊背景：模糊层淡入 → 停稳后换成清晰图
       └─ 换内容时：按下即压暗，新内容到了再提亮（"按下即有反馈"）
按下确定
  ├─ 卡片淡没 + 整屏背景对焦变清晰
  ├─ 标题从 hero 样式切成详情页样式（浅色主题：黑字 → 白字压黑影）
  └─ 全部到位后才 push 详情页；返回时倒放
```

这套东西在 SwiftUI 里的近似实现：

```swift
// 背景层：羽化 + 压黑门槛
ZStack {
    Color.black.opacity(heroState.backdropOpacity)          // 先黑透
    AsyncImage(url: heroState.backdropURL) { $0.resizable().scaledToFill() }
        .opacity(heroState.contentAlpha)                     // 门开后淡入
        .blur(radius: settings.heroBlur ? 40 : 0)
        .overlay(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
}
.animation(.easeInOut(duration: 0.6), value: heroState.contentAlpha)
```

三个坑：
1. **压黑门槛**必须做。少了它，换图时会有一帧"半透明叠旧图"的闪。
2. **防抖 300ms** 必须做。遥控器连发时每次按键都换背景图，解码器会排队卡死。
3. **图要分级**：先出 `w780`，停稳 400ms 再换 `w1280`，否则每次换卡都卡一下。

<a id="history-doki-v0-2-38594d7a--浅色主题不是白色版深色"></a>
#### 浅色主题不是"白色版深色"

izuko 的浅色主题是一次独立设计：页面底 `#BFC4C7`（不是白），卡片往白走，正文纯黑、次要文字黑 60%，海报的彩度反过来成了主角。电视上大片纯白会刺眼，所以**底色是灰的、面板是白的**。这条规则对三端都成立。

```swift
extension Color {
    static let pageDark  = Color(hex: 0x2C2C2E)
    static let pageLight = Color(hex: 0xBFC4C7)
    static let panelLight = Color.white
}
```

<a id="history-doki-v0-2-38594d7a--焦点只放大不画框"></a>
#### 焦点：只放大，不画框

```swift
struct PosterCard: View {
    let subject: Subject
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AsyncImage(url: subject.posterURL) { $0.resizable().scaledToFill() }
                .frame(width: 224, height: 311)          // 224 / 0.72
                .clipShape(.rect(cornerRadius: 16))
            Text(subject.title)
                .font(.system(size: 36, weight: .regular))
                .lineLimit(2)
                .frame(height: 88, alignment: .top)      // 定高，换焦点不跳版
        }
        .scaleEffect(focused ? 1.12 : 1, anchor: .center)
        .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 28, y: 16)
        .animation(.easeOut(duration: 0.15), value: focused)
        .focusable()
        .focused($focused)
    }
}
```

> 两个反直觉的点：**150ms 不是 250ms**（快到像"贴手"），**不画焦点框**。加框是 Android TV 的习惯，Apple TV App 上根本没有；只有在"缩放表达不了焦点"的地方（文字行、列表项、圆钮）才用 1.75dp→3.5pt 的描边。

<a id="history-doki-v0-2-38594d7a--播放器-chrome-做成可配置"></a>
#### 播放器 chrome 做成可配置

izuko 的播放控制层是一行**圆钮**（跳过 90s、下一集、选集、字幕、音轨、倍速、画面比例、弹幕、下载……），中间夹分组竖线和弹性留白，顺序**用户可改**。这个设计对番剧特别合适——每个人要的按钮不一样，而 tvOS 的遥控器又只有那么几个键。

我们的版本定 6 个固定 + 4 个可选，不做无限自定义（维护成本）：

`[跳过 OP 90s] [下一集] ── [选集] [字幕] [音轨] ── [倍速] [画面比例] [源切换]* [弹幕]*`

<a id="history-doki-v0-2-38594d7a--top-shelf"></a>
#### Top Shelf

可选加分项：做一个 `TVServices` 扩展，把「继续观看」推到 Apple TV 主屏。成本约 1 天，但「打开电视就接着上次的位置继续看」很值。

<a id="history-doki-v0-2-38594d7a--54-iphone-与-mac同一套皮肤不同的骨架"></a>
### 5.4 iPhone 与 Mac：同一套皮肤，不同的骨架

![iPhone 与 Mac 的布局差异](assets/preview-iphone-mac.png)

三端不是"把 TV 界面缩小"，而是三个输入模型各写一层壳。先分清什么能共享：

| 层 | 共享？ | 说明 |
|---|---|---|
| 设计 token（颜色 / 圆角 / 透明度阶梯 / 取色算法） | ✅ 100% | 一份 `Theme.swift` |
| 组件（海报卡、徽章、玻璃按钮、进度条） | ✅ 参数化 | 尺寸由外部传入，不写死 |
| 数据 / 播放 / 缓存 / 同步 | ✅ 100% | 全在 `Packages/` 里 |
| 布局与导航 | ❌ 各写一套 | 见下表 |
| 动效 | ⚠️ 部分 | 时长与曲线共享，「聚焦放大」只有 tvOS 有 |

三个输入模型决定了三套骨架：

| | Apple TV（遥控器焦点） | iPhone（手指，无 hover） | Mac（指针 + 键盘） |
|---|---|---|---|
| 导航 | 左侧图标栏，常驻、可聚焦 | 底部浮动玻璃 TabBar（拇指区） | 侧边栏，带文字、可折叠 |
| 栅格 | 固定 1920×1080，7 列 | 390pt 宽，竖滚 + 横滑露 2.5 张 | 窗口任意宽，列数按容器算 |
| 标题 | 96pt 透明 Logo 位图 | 52pt 文字标题，最多两行 | 60pt，随窗口缩放 |
| 动作 | 2 个并排（主 CTA + 次 CTA） | 1 主按钮 + 1 圆钮 | 2 个并排 + 右键上下文菜单 |
| 焦点 / 悬停 | 1.12 缩放 + 投影 | 无焦点，只有按压态 | 1.035 缩放 + 播放入口浮现 |
| 玻璃位置 | 圆钮、徽章、播放器 HUD | TabBar、动作按钮 | 侧边栏、工具栏（系统材质） |
| 安全区 | 电视 overscan 60pt | 底部 34pt + 灵动岛 | 标题栏 52pt |
| 自动预览 | 焦点停留 600ms 播放 | **关掉**（流量/电量） | 悬停 800ms 静音播放 |

五条硬规则：

1. **字号不共享，比例共享。** TV 的 36pt 番名搬到 iPhone 是灾难；要共享的是"番名 : 副标题 = 18 : 11.5"这个比例关系。
2. **iPhone 没有焦点。** 所有依赖 focus 的动效（放大、预览、高光）必须重做成按压态，别指望 `hoverEffect` 能还原。
3. **Mac 没有固定栅格。** 列数必须 `floor((width - padding) / minCardWidth)`，否则窗口一缩就爆版。
4. **Mac 的玻璃由系统给。** 侧边栏 vibrancy、工具栏材质都是系统注入的，自己再叠 `glassEffect` 会打架——这也是为什么 Mac 上"玻璃预算"反而要更严。
5. **iPhone 的详情页靠转场建立空间感**（`matchedTransitionSource` + `.zoom`），TV 靠 hero 态，Mac 靠多窗口和 Inspector。三者解决的是同一个问题："我从哪来的，能回到哪去"。

一句话：**TV 是"被设计的"，iPhone 是"被握住的"，Mac 是"被操作的"。同一个世界观，三种身体。**

其余平台细节：

- **iPhone**：`.tabBarMinimizeBehavior(.onScrollDown)` 下滑收起 TabBar；播放竖屏 inline、横屏全屏；锁屏/灵动岛显示进度；搜索用 `.searchable` + Bangumi 建议（防抖 300ms）。
- **Mac**：`.windowStyle(.hiddenTitleBar)`，内容延伸到标题栏下；空格播放、←→ 10s、⌘F 搜索、`⌘,` 设置；`WindowGroup(for: Subject.ID.self)` 支持多窗口；PiP + 菜单栏「正在播放」可选。

<a id="history-doki-v0-2-38594d7a--56-玻璃代码范式三端共用"></a>
### 5.6 玻璃代码范式（三端共用）

```swift
/// 统一的玻璃容器：iOS/macOS 做形变聚合，tvOS 先用单层
struct GlassCluster<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        #if os(tvOS)
        content                      // tvOS: 先不做 union，M4 压测后再决定要不要开
        #else
        GlassEffectContainer(spacing: spacing) { content }
        #endif
    }
}

/// 播放器 HUD
struct PlayerHUD: View {
    var body: some View {
        GlassCluster(spacing: 14) {
            Button("上一集") {}.buttonStyle(.glass)
            Button("下一集") {}.buttonStyle(.glass)
            Button("选集")   {}.buttonStyle(.glassProminent)
        }
        .padding(14)
    }
}
```

<a id="history-doki-v0-2-38594d7a--57-性能预算"></a>
### 5.7 性能预算

| 指标 | 目标 | 手段 |
|---|---|---|
| 冷启动到首屏 | < 1.2s（有缓存）/ < 2.5s（无） | SwiftData 预热 + 图片磁盘缓存 + 骨架屏 |
| 货架滚动 | 稳定 60fps | `LazyHStack` + 图片解码降采样 + 预取 8 张 |
| 内存（tvOS） | < 300MB | 图片缓存上限 120MB，其余 LRU 淘汰 |
| 首帧时间 | < 1.5s（候选池命中） | 预解析下一集 + 预热连接 |
| 包体 | < 40MB | 无第三方大库；图片全走网络 |

---

<a id="history-doki-v0-2-38594d7a--6-同步"></a>
## 6. 同步

<a id="history-doki-v0-2-38594d7a--61-进度"></a>
### 6.1 进度

- 本地 **SwiftData 为即时真源**：每次暂停/退出/每 15s 落一次本地
- 上报：`POST /v1/progress`，批量、幂等（`(deviceId, episodeId, position, clientTs)`）
- 服务端合并：`serverSeq` 单调递增；同集冲突时取 `position` 较大者，但若 `|Δts| > 5min` 且 `position` 差异 > 60s，则以「最近播放的那台设备」为准
- 拉取：`GET /v1/sync?since={seq}`，返回变更集（进度、收藏、订阅源）

<a id="history-doki-v0-2-38594d7a--62-bangumi-回写"></a>
### 6.2 Bangumi 回写

- 触发条件：进度 ≥ 90% 或用户手动标记
- 走 `outbox`，失败重试，UI 上有「待同步 N 条」的角标
- `rate`/`comment` 只在用户显式操作时写，**绝不自动评分**

<a id="history-doki-v0-2-38594d7a--63-离线"></a>
### 6.3 离线

- 元数据：最近 30 天看过的条目全量缓存
- 播放：下载队列（§4.8）
- 弱网：`HubAvailability` 状态机 `lan → tunnel → offline`，offline 时首页降级为「我的下载 + 缓存」

<a id="history-doki-v0-2-38594d7a--64-隧道不可用时的降级"></a>
### 6.4 隧道不可用时的降级

用户在外面没开 WireGuard 是常态。客户端要能：
1. 秒开（缓存首页）
2. 明确提示「未连接家庭网络」+ 一键跳转 WireGuard App
3. 不把失败重试刷成红色报错墙

---

<a id="history-doki-v0-2-38594d7a--7-服务端工程"></a>
## 7. 服务端工程

<a id="history-doki-v0-2-38594d7a--71-目录"></a>
### 7.1 目录

```
server/
├─ src/
│  ├─ api/            # 路由、鉴权、SSE
│  ├─ domain/         # subject/episode/alignment/progress
│  ├─ providers/      # scraper/m3u/webdav/emby + 沙箱
│  ├─ stream/         # m3u8 重写、转发、remux
│  ├─ jobs/           # BullMQ 队列定义与 worker
│  ├─ integrations/   # bgm, tmdb, omdb
│  └─ db/             # drizzle schema + migrations
├─ deploy/
│  ├─ docker-compose.yml
│  ├─ Caddyfile
│  └─ wg0.conf.example
└─ test/fixtures/     # 录制下来的 HTML/JSON，做契约测试
```

<a id="history-doki-v0-2-38594d7a--72-api-契约"></a>
### 7.2 API 契约

| Method | Path | 说明 |
|---|---|---|
| GET | `/v1/bootstrap` | 启动配置、能力开关、Hub 版本 |
| GET | `/v1/home` | 货架（继续观看/本季新番/高分/相关系列） |
| GET | `/v1/calendar` | 本周放送 |
| GET | `/v1/subjects/{id}` | 聚合详情（bgm + tmdb） |
| GET | `/v1/subjects/{id}/episodes` | 章节 + 观看状态 |
| POST | `/v1/search` | `{q, type}` |
| POST | `/v1/subjects/{id}/sources:search` | 触发源搜索（异步任务） |
| GET | `/v1/episodes/{id}/play` | `PlaybackPlan` |
| GET | `/s/{streamId}/…` | 流代理（签名） |
| POST | `/v1/progress` | 批量进度 |
| GET | `/v1/sync?since=` | 增量同步 |
| POST | `/v1/auth/bgm/start` `/exchange` | OAuth broker |
| POST | `/v1/devices/pair` `/claim` | 电视配对 |
| GET | `/v1/admin/alignments` | 待确认的对齐（网页后台） |

约定：全部 JSON、`snake_case` 不用（统一 `camelCase`）、错误体 `{code, message, retryable}`、时间戳一律 ISO8601 UTC。

<a id="history-doki-v0-2-38594d7a--73-数据库"></a>
### 7.3 数据库

```sql
create table subject (
  bgm_id     int primary key,
  type       smallint not null,
  name       text not null,
  name_cn    text not null default '',
  year       smallint,
  eps        smallint,
  summary    text,
  cover_url  text,
  score      numeric(3,1),
  rank       int,
  tags       jsonb not null default '[]',
  infobox    jsonb not null default '[]',
  raw        jsonb not null,
  fetched_at timestamptz not null default now()
);

create table subject_external (
  bgm_id     int references subject(bgm_id) on delete cascade,
  provider   text not null,                 -- tmdb | imdb | tvdb | fanart
  ext_id     text not null,
  season     smallint,
  ep_offset  smallint not null default 0,   -- 集号偏移，处理 split cour
  rule       text,                          -- direct | split | season | filter | manual
  confidence real not null default 0,
  verified   boolean not null default false, -- 人工确认过
  primary key (bgm_id, provider)
);

create table episode (
  bgm_ep_id int primary key,
  bgm_id    int references subject(bgm_id) on delete cascade,
  kind      smallint not null,              -- 0本篇 1SP 2OP 3ED
  sort      numeric(6,2) not null,
  name      text, name_cn text,
  airdate   date,
  duration  text
);

create table episode_alignment (
  bgm_ep_id  int primary key references episode(bgm_ep_id) on delete cascade,
  season     smallint,
  episode    smallint,
  rule       text,                          -- direct | split | season | filter | manual
  confidence real
);

create table provider (
  id       text primary key,
  name     text not null,
  kind     text not null check (kind in ('scraper','m3u','webdav','emby')),
  manifest jsonb,
  enabled  boolean not null default true,
  health   real not null default 1
);

create table candidate (
  id          bigserial primary key,
  bgm_id      int references subject(bgm_id) on delete cascade,
  provider_id text references provider(id) on delete cascade,
  title       text, href text, quality text, subgroup text, lang text,
  score       real,
  first_seen  timestamptz default now(),
  last_ok     timestamptz
);

create table stream (
  id           text primary key,
  candidate_id bigint references candidate(id) on delete cascade,
  bgm_ep_id    int references episode(bgm_ep_id),
  kind         text,                        -- hls | mp4
  url          text,
  headers      jsonb,
  expires_at   timestamptz,
  created_at   timestamptz default now()
);

create table progress (
  user_id    uuid, bgm_ep_id int, position int, duration int,
  completed  boolean default false,
  updated_at timestamptz, device_id text,
  primary key (user_id, bgm_ep_id)
);

create table outbox (
  id       bigserial primary key,
  user_id  uuid, op text, payload jsonb,
  attempts int default 0,
  next_at  timestamptz default now(),
  done     boolean default false
);
```

<a id="history-doki-v0-2-38594d7a--74-部署"></a>
### 7.4 部署

```yaml
# deploy/docker-compose.yml
services:
  caddy:
    image: caddy:2
    ports: ["443:443"]
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
    depends_on: [api]

  api:
    build: { context: .., dockerfile: Dockerfile }
    environment:
      DATABASE_URL: postgres://doki:***@db:5432/doki
      REDIS_URL: redis://redis:6379
      BGM_CLIENT_SECRET: ${BGM_CLIENT_SECRET}
      TMDB_API_KEY: ${TMDB_API_KEY}
      STREAM_SIGNING_KEY: ${STREAM_SIGNING_KEY}
    volumes: [/var/cache/doki:/var/cache/doki]
    depends_on: [db, redis]

  worker:
    build: { context: .., dockerfile: Dockerfile.worker }   # 含 chromium + ffmpeg
    environment: { DATABASE_URL: ..., REDIS_URL: ... }
    shm_size: 1gb
    volumes: [/var/cache/doki:/var/cache/doki]

  db:
    image: postgres:16
    volumes: [pgdata:/var/lib/postgresql/data]
    environment: { POSTGRES_DB: doki, POSTGRES_USER: doki, POSTGRES_PASSWORD: *** }

  redis:
    image: redis:7-alpine
    command: redis-server --appendonly yes
```

Caddyfile：

```
hub.home.arpa {
    tls internal
    encode zstd gzip
    reverse_proxy /v1/* api:8080
    reverse_proxy /s/*  api:8080
    request_body { max_size 2MB }
}
```

> TLS 二选一：**A.** 自有域名 + DNS-01 ACME（推荐，`hub.example.com` 解析到 10.10.0.1，证书全平台信任，零配置）；**B.** Caddy `tls internal` + 手动装根证书到三端（省域名，但 iOS 里装描述文件很烦）。选 A。

WireGuard：

```ini
[Interface]
Address = 10.10.0.2/24
DNS = 10.10.0.1

[Peer]
PublicKey = <server>
Endpoint = <你家公网IP或DDNS>:51820
AllowedIPs = 10.10.0.0/24, 192.168.1.0/24   # split tunnel，只走内网
PersistentKeepalive = 25
```

`AllowedIPs` 只放内网，不要 `0.0.0.0/0`——否则你在外面看 YouTube 也绕回家，白白吃掉上行。

<a id="history-doki-v0-2-38594d7a--75-安全"></a>
### 7.5 安全

- 设备配对：电视显示 6 位码 → 已登录手机确认 → 发长生命周期 token（Keychain，`kSecAttrAccessibleAfterFirstUnlock`）
- Hub 只监听 `wg0` 和 `eth0`，不对公网开端口；SSH 只走密钥 + 仅 WireGuard
- Bangumi token 用 `libsodium` 加密存库，密钥从环境变量读
- 限流：按 deviceId 60 req/min，流代理按 stream 4 并发
- 备份：每晚 `pg_dump` + `restic` 到外接盘，保留 30 天

---

<a id="history-doki-v0-2-38594d7a--8-客户端工程"></a>
## 8. 客户端工程

<a id="history-doki-v0-2-38594d7a--81-仓库结构"></a>
### 8.1 仓库结构

```
Doki/
├─ Doki.xcodeproj
├─ App/
│  ├─ iOS/            # 入口 + TabView
│  ├─ tvOS/           # 入口 + 焦点/货架
│  ├─ macOS/          # 入口 + 侧边栏
│  └─ Shared/         # App 级装配、DI、路由
├─ Packages/
│  ├─ DokiCore/       # 模型、API client、缓存、同步
│  ├─ DokiUI/         # 设计系统：玻璃、卡片、货架
│  ├─ DokiPlayback/   # AVPlayer 封装、字幕 overlay、失败切换
│  └─ DokiTesting/    # 快照测试工具、fixtures
├─ Server/            # 见 §7
└─ docs/
```

三个 app target 只做「装配 + 平台特有导航」，所有业务在 Packages 里。这样 tvOS 单独演进 UI 不会污染 iOS。

<a id="history-doki-v0-2-38594d7a--82-并发与依赖"></a>
### 8.2 并发与依赖

- Swift 6 `strict concurrency`，`@MainActor` 只标注 UI，网络层用 `actor` + `async let`
- DI 用一个 30 行的 `Environment` 容器，不引第三方
- 网络：`URLSession` + `async/await` + 自写 `APIClient`（重试、ETag、超时分级）

<a id="history-doki-v0-2-38594d7a--83-缓存三层"></a>
### 8.3 缓存三层

| 层 | 内容 | 淘汰 |
|---|---|---|
| 内存 | 解码后的 `UIImage` | 120MB LRU |
| 磁盘 | 原图 + 元数据 JSON | 2GB / 30 天 |
| SwiftData | 条目、章节、进度、收藏 | 按条数 |

<a id="history-doki-v0-2-38594d7a--84-测试"></a>
### 8.4 测试

- **契约测试**：把 Bangumi/TMDB/源站的响应录成 fixture，CI 里回放，防止接口变更悄悄炸
- **解析器金测**：30 个已知 URL → 期望的 stream 类型/画质，改代码必须全绿
- **快照测试**：三端关键页面（首页/详情/播放器）`swift-snapshot-testing`
- **tvOS UI 测试**：XCUITest 模拟遥控器方向键，验证焦点顺序（这是 tvOS 最容易回归的地方）

---

<a id="history-doki-v0-2-38594d7a--9-里程碑"></a>
## 9. 里程碑

| 阶段 | 内容 | 工期（全职） | 验收标准 |
|---|---|---|---|
| M0 骨架 | 三端 target、Core 包、Bangumi 登录、MVP 首页 | 1 周 | 电视上能看到本周新番并登录成功 |
| M1 元数据 | TMDB 对齐、详情页、搜索、收藏 | 2 周 | 100 部番自动对齐率 ≥ 85% |
| M2 播放 | 单源端到端、relay 代理、进度上报 | 2 周 | Apple TV 播完一集，Bangumi 显示已看 |
| M3 多源 | 多 provider、打分、失败切换、字幕 | 2 周 | 任意一集 10s 内出画面，失败率 < 5% |
| M4 打磨 | 玻璃、动效、Mac 专属、离线 | 2 周 | 三端无明显卡顿，内存达标 |
| M5 分发 | macOS 公证、TestFlight、tvOS 自签 | 1 周 | 真机装机流程跑通 |

全职约 10 周，业余按 1.5~2 倍估。**M2 是分水岭**：跑通了，剩下都是体力活；跑不通，说明源选错了，及早换。

---

<a id="history-doki-v0-2-38594d7a--10-风险"></a>
## 10. 风险

| 风险 | 概率 | 影响 | 对策 |
|---|---|---|---|
| App Store 拒审（5.2.3） | 高 | 致命 | 双轨发布（§11）；上架版砍掉内置源，只留用户自填 |
| 源站集体失效 | 高 | 高 | 多 provider + 社区订阅 + 自有库兜底；健康度自动降权 |
| 家宽上行不够 | 中 | 高 | direct 优先；relay 限并发；4K 降 1080p |
| 版权投诉 | 中 | 高 | 不托管内容、不内置源、不做分享入口、仅个人使用 |
| Bangumi 限流/封 UA | 低 | 中 | 缓存 + 退避 + 合规 UA + 可切换镜像 |
| tvOS 自签 7 天过期 | 高 | 烦 | 付费开发者账号（1 年 profile）；或接受每周重签 |
| 字幕对不齐 | 中 | 中 | 允许手动偏移 ±0.5s，记住每源偏移 |
| 一人维护成本 | 高 | 中 | 严格砍范围（§1.3）；源解析尽量声明式 |

---

<a id="history-doki-v0-2-38594d7a--11-双轨发布必须现在决定"></a>
## 11. 双轨发布（必须现在决定）

| | A. 合规线 | B. 自用线 |
|---|---|---|
| 形态 | 「播放器 + 用户自备源」（m3u / WebDAV / Emby） | 内置聚合搜索 |
| 分发 | App Store / TestFlight | macOS 公证直发；iOS 自签；tvOS Xcode 自签 |
| 审核风险 | 中（参照 Infuse/VLC 的先例，可过） | 不可上架 |
| 用户体验 | 需要用户自己找源 | 开箱即用 |
| 法律风险 | 低 | 自担 |

**我的建议**：一套代码、两个 build configuration。`PROVIDER_MODE=user` 的构建不含任何内置源、不启用 Playwright、无自动匹配；`PROVIDER_MODE=personal` 的构建全开。这样你能同时拥有「可以发给朋友/上架的干净版本」和「自己爽的完整版」，而不是二选一。

---

<a id="history-doki-v0-2-38594d7a--12-待你拍板"></a>
## 12. 待你拍板

1. **发布路线**：先做 B（自用）再割 A，还是一开始就按 A 的约束写？（影响 provider 抽象要不要从第一天就存在）
2. **蜂窝网络体验**：能接受"外面必须开 VPN"，还是要在 VPS 上放一个只做流中转的 relay？（后者每月多 20~50 元，但外出体验质变）
3. **字幕**：接受"VTT 基础样式"（省事），还是要啃 ASS 特效（工作量 +2 周，且 tvOS 上只能烧录）？
4. **4K**：家宽上行多少？决定了 Hero 是放 1080p 还是 4K 源。
5. **是否多人**：只有你一个人用，还是要给家人开子账号？（影响 `user` 模型和收藏隔离）

---

<a id="history-doki-v0-2-38594d7a--13-参考实现拆解animeko-与-izuko-tv"></a>
## 13. 参考实现拆解：Animeko 与 izuko-tv

<a id="history-doki-v0-2-38594d7a--131-先说许可证能看不能抄"></a>
### 13.1 先说许可证：能看，不能抄

两个项目都是 **AGPL-3.0**。这不是"标个出处就行"的协议：

- AGPL 的传染性覆盖**网络服务**——把它的代码跑在服务端对外提供功能，就有义务把整个衍生作品以 AGPL 开源。
- AGPL/GPL 与 App Store 的分发条款长期被认为不兼容（Apple 附加的 DRM 与使用限制违反 GPL 的"不得增加额外限制"），VLC 当年就因此从 App Store 下架过。
- 所以：**读架构、读交互、读数值，然后自己实现。** 数据模型、布局参数、交互流程属于思想和事实，照着重写没问题；复制文件、改变量名，就是衍生作品。

顺带一句：如果你以后想把 Doki 开源，AGPL 是可选项——但要是主动选的，不能是被"参考"绑上去的。

<a id="history-doki-v0-2-38594d7a--132-animeko值钱的是数据层不是-ui"></a>
### 13.2 Animeko：值钱的是数据层，不是 UI

100% Kotlin/Compose Multiplatform，模块切得很干净：`app`（壳）/ `client`（核心 SDK）/ `datasource`（Bangumi、站点抓取）/ `danmaku` / `torrent`（anitorrent 原生库）。

它踩过、并且写进文档的四个坑，正好是 §4 要面对的：

| 它的设计 | 为什么重要 |
|---|---|
| `MediaSource.fetch(subject)` 一次返回整季 | 切集不重搜，首帧才可能做到 1 秒 |
| 浏览（browse）与自动匹配（autoMatch）分层 | OVA/SP 天生对不上集号，必须留手动路径 |
| `mediaId` 跨查询稳定 + `episodeRange` | 下载去重、线路记忆、合集/单集共存 |
| 订阅 JSON + 社区仓库（`clientVersions` / `tier` / `channelTiers`） | 源可以像播客订阅一样分发和排序 |

另外两个可选的借鉴：多播放内核（Android 上 ExoPlayer/VLC 双内核，对应我们的 AVPlayer + 服务端 remux 兜底）、弹幕云过滤（弹幕我们砍了，但"服务端过滤、客户端渲染"的分层可以留给字幕样式）。

**不借**：BitTorrent（他们做了磁力 + 缓存 + 做种，是另一个产品）、弹幕生态、PikPak 云离线——这些会把范围炸掉。

<a id="history-doki-v0-2-38594d7a--133-izuko-tvtv-ui-的教科书"></a>
### 13.3 izuko-tv：TV UI 的教科书

Animeko 的 Android TV 分支，多出 `app/shared/ui-tv`（354 个文件）和一层 TV 专属的原生视图。

**发现一：他们把海报墙用原生 View + RecyclerView 重写了。**
文件名直接写着 `TvNativeCardView` / `TvNativeCardAdapter` / `TvNativeStripView`，而 Compose 版的 `TvCards.kt` 还在，只服务小列表。这是个很硬的信号：**焦点 + 横向滚动 + 大列表回收，在声明式框架上撑不住**。

对我们的意义：tvOS 上先用 SwiftUI 是对的，但**第一版就要把「卡片视图」和「焦点/滚动逻辑」隔离**——因为迟早要换成 `UICollectionView`（tvOS 的焦点引擎本来就是 UIKit 的，换过去反而更顺）。这不是优化项，是架构预留。

**发现二：hero 态是一套状态机**，有 300ms 防抖、压黑门槛、分级加载（§5.3 给了完整时序）。它不是"加个模糊背景"，是十几层时序叠出来的。

**发现三：一堆可以直接抄走的数值。** 40pt 间距、60pt 安全边距、23pt 副标题（tvOS Caption 2）、1.12 缩放、150ms、1.75dp 焦点框（注释里写"Prime Video 4K 截图实测 7px"）、进度条 3dp/30% 轨道、圆钮聚焦填充 80%。

**发现四：他们把 TV 交互写成了设备测试**——`TvNativeCardFocusHoldTest`、`TvNativeHeroTextVibrancyTest`、`TvNativeRowEndKeysTest`。焦点系统的回归靠人眼测不出来，只能靠 UI 测试锁住。

<a id="history-doki-v0-2-38594d7a--134-借鉴清单按投入产出排"></a>
### 13.4 借鉴清单（按投入产出排）

| 优先级 | 借什么 | 落在哪 | 成本 |
|---|---|---|---|
| P0 | `MediaSource` 数据模型（条目级查询 / 浏览+自动匹配 / mediaId） | 服务端 §4 | 2 周 |
| P0 | 左图标栏 + 全出血羽化背景 + 透明 Logo | tvOS 首页与详情 | 1 周 |
| P0 | 只放大不画框的焦点态（1.12 / 150ms） | 三端 | 2 天 |
| P0 | 40pt 间距、60pt 边距、23pt 副标题、8dp→16pt 圆角 | 设计 token | 半天 |
| P1 | hero 态状态机 | tvOS 首页 | 2 周 |
| P1 | 条目取色 accent | 三端 | 3 天 |
| P1 | 浅色主题（#BFC4C7 底） | 三端 | 1 周 |
| P2 | 播放器圆钮行（6 固定 + 4 可选） | tvOS 播放器 | 1 周 |
| P2 | Top Shelf 扩展 | tvOS | 1 天 |

<a id="history-doki-v0-2-38594d7a--135-明确不借的"></a>
### 13.5 明确不借的

- Compose 代码（许可证 + 平台都不对）
- BitTorrent / 弹幕 / 云过滤 / PikPak（范围）
- 「无限自定义播放器控件」：他们做了整页 `TvPlayerChromeLayoutPage`，那是给折腾型用户准备的；我们固定 6 + 可选 4 就够，否则设置页会变成第二个产品
- 他们的源评测脚本（`datasource-eval`）：那套东西放服务端跑更合适

---

<a id="history-doki-v0-2-38594d7a--附录-am0-就该验证的-5-个-spike"></a>
## 附录 A：M0 就该验证的 5 个 spike

1. tvOS 上 `AVPlayerViewController` + 自绘字幕 overlay + 玻璃 HUD 同时存在时的帧率（用 4K 片子压测）
2. 服务端 m3u8 重写 → tvOS AVPlayer 起播（找一个需要 Referer 的真源）
3. Bangumi OAuth 在 tvOS 设备码流程下的完整体验
4. TMDB `/find` 对 20 部当季新番的命中率（决定对齐策略的自动化程度）
5. SwiftUI `LazyHStack` 在 300+ 卡片、遥控器连发下的帧率——撑不住就立刻切 `UICollectionView`

<a id="history-doki-v0-2-38594d7a--附录-b参考"></a>
## 附录 B：参考

- Liquid Glass：`SwiftUICore` swiftinterface（本机 SDK 实测），`glassEffect(_:in:)` iOS/macOS/tvOS/watchOS 26+
- Bangumi API：<https://bangumi.github.io/api/>（`dist.json`），OAuth 文档 `docs-raw/How-to-Auth.md`
- TMDB API：<https://developer.themoviedb.org/reference/intro/getting-started>
- App Store Review Guidelines 5.2.3：<https://developer.apple.com/app-store/review/guidelines/#software-requirements>
- HLS Authoring Specification：<https://developer.apple.com/documentation/http-live-streaming>
- Animeko（AGPL-3.0）：<https://github.com/open-ani/animeko>，其 `docs/contributing/code/media/media-source.md` 是源模型的权威说明
- izuko-tv（AGPL-3.0，Animeko 的 Android TV 分支）：<https://github.com/GrahamZen/izuko-tv>，重点看 `app/shared/ui-tv`
- Animeko 源订阅仓库：<https://github.com/creamycake-anime/animeko-subs>（`subs/web/t0/*.json` 就是订阅格式的实例）


<a id="history-doki-v0-3-8bccefcf"></a>

## 原文件：docs/Doki-设计方案-v0.3.md

<a id="history-doki-v0-3-8bccefcf--doki--三端追番客户端实施方案"></a>
# Doki — 三端追番客户端实施方案

> **历史版本**：当前实施依据为 [v0.4](HISTORY.md#history-doki-v0-4-207367d7)。用户最新要求采用独立 Apple 原生设计与 Liquid Glass，并将弹弹play弹幕纳入首版；本文件的旧视觉定位与范围不再生效。

> 版本 v0.3 · 2026-10-29 · 状态：实施基线，尚未进入代码实现。
> 平台：iPhone / Mac / Apple TV；最低系统暂定 iOS 26、macOS 26、tvOS 26，使用当前本机 Xcode 构建验证。
> 本文替代 v0.2 的实施决策。平台和上游接口结论附官方参考；真实源成功率、首帧速度、真机内存与工期均为待验证目标。
> 用户确认：以 izuko-tv 为主要界面与动效参考，在线源优先使用 MajoSissi/animeko-source。具体源码核对与接入要求见[参考实现与数据源接入](HISTORY.md#history-document-20e3f645)。

<a id="history-doki-v0-3-8bccefcf--0-产品目标与决策"></a>
## 0. 产品目标与决策

Doki 的首要体验是：找到正在追的番，播放正确的一集，在另一台设备继续，并正确更新 Bangumi 已看状态。

首版采用以下决策，后续按实际使用反馈调整：

| 项目 | 首版决定 |
|---|---|
| 使用者 | 单用户、多设备；表结构保留 `userId`，暂不开发家庭成员管理 |
| 分发 | 个人设备开发签名或具备相应资格的 Ad Hoc 安装；发布渠道单独验证 |
| 网络 | Apple TV 走家庭 LAN；外出的 iPhone/Mac 经已有 WireGuard 访问 Hub |
| 元数据 | Bangumi 为条目和章节基准；TMDB 作为可失败的图片增强 |
| 在线播放 | 适配指定 animeko-source 在线订阅快照，先启用其中 1～2 个验证通过的 provider，提供手动选择与修正 |
| 界面与动效 | izuko-tv 为主要参考；三端都完成原生界面，关键焦点/Hero/详情过渡纳入首版 |
| 播放器 | AVFoundation + AVKit 系统控件；优先原生字幕、画中画和 AirPlay |
| 编码 | 优先设备可原生播放的资源；允许按需重封装，首版不建设转码服务 |
| 交付顺序 | 先验证 Apple TV 播放；三端界面原型同时准备，关键动效随浏览页面交付，最后做真机性能打磨 |

**首版成功标准：三端稳定播放、正确续播、正确同步；背景图或自动匹配不可用时仍然能看。**

<a id="history-doki-v0-3-8bccefcf--1-范围与边界"></a>
## 1. 范围与边界

<a id="history-doki-v0-3-8bccefcf--11-首版必须交付"></a>
### 1.1 首版必须交付

1. 三端原生入口、共享模型与网络层。
2. Hub 连接、设备配对、Bangumi OAuth 登录和退出。
3. 条目搜索、章节、收藏、本周新番、继续观看。
4. 基本 TMDB TV/movie 关联、图片回退与署名。
5. 指定在线订阅的快照导入、兼容性检查与源管理；其中 1～2 个 provider 的条目级搜索、剧集列表、按集解析。
6. direct/relay 播放、手动选源、受控失败切换。
7. 本地检查点、跨端续播、Bangumi 已看回写及同步失败恢复。
8. 基础字幕选择、音轨选择、原生全屏与平台支持的画中画。
9. Hub 备份、结构化诊断日志与明确的错误状态。
10. 三端首页、搜索、日历、收藏、详情/选集、播放器和设置；参考 izuko-tv 的焦点、Hero、背景切换和详情进出动效，逐端验收。

<a id="history-doki-v0-3-8bccefcf--12-首版完成后再做"></a>
### 1.2 首版完成后再做

| 功能 | 启动条件 |
|---|---|
| 更多 provider / 其他订阅格式 | 指定快照的首批源已长期可用，兼容性测试集已经建立；不默认启用全部规则 |
| WebDAV / Jellyfin / Emby | 已出现稳定的自有库使用需求，并补齐凭据隔离与网络授权 |
| iPhone/Mac 离线下载 | 在线播放、签名续期和存储生命周期已验证；不承诺 tvOS 下载 |
| ASS 转基础字幕 | 出现实际样本需求，原生 VTT 路径保持可用 |
| 自动预告片、额外动效主题、条目取色、Top Shelf | 首版 izuko-tv 风格关键动效、基础焦点和播放体验已达标 |
| 多用户、公共发布版本 | 单独确定权限、账号、内容授权和分发要求 |

明确排除：BT/PT、磁力解析、RSS 磁力源、做种、弹幕、社交评论、DRM 绕过、ASS 烧录和视频重编码。IMDb/OMDb 评分不进入首版依赖。

<a id="history-doki-v0-3-8bccefcf--13-尚需实测的假设"></a>
### 1.3 尚需实测的假设

家宽上行、Ubuntu 硬件、真实源可用性、CDN 出口绑定、Apple TV 型号及签名安装条件尚未验证。进入 M0 时记录设备与网络清单；这些结果决定并发与画质上限，不能用固定“几路 4K”替代测量。

<a id="history-doki-v0-3-8bccefcf--2-架构与工程组织"></a>
## 2. 架构与工程组织

<a id="history-doki-v0-3-8bccefcf--21-数据流"></a>
### 2.1 数据流

```text
iPhone / Mac ── LAN 或已有 WireGuard ──┐
Apple TV ───────── LAN ───────────────┤
                                     ▼
                               Caddy / TLS
                                     │
                      Doki API（鉴权、查询、播放会话）
                         │          │           │
                     Postgres     Redis      媒体 relay
                         │          │           │
                         └──── Doki Worker ──────┘
                              受限出站网络
                               │       │
                        Bangumi/TMDB   源站/CDN
```

客户端保存离线可读的元数据和未确认事件；Hub 保存跨端状态、映射、外部服务凭据和任务。客户端不会执行源站脚本，也不会收到 Hub 持有的上游 Cookie。

网页 JS 解析放在 Worker，使 tvOS 无需 WebKit，并统一维护解析状态。纯 HTTP/JSON/HTML 解析优先使用轻量请求，只有已验证需要浏览器的源才启动 Playwright。Hub 不以“必能通过站点挑战”为能力承诺。

<a id="history-doki-v0-3-8bccefcf--22-技术选择"></a>
### 2.2 技术选择

| 层 | 方案 | 约束 |
|---|---|---|
| 客户端 | SwiftUI、多 app target、共享 Swift Packages | Swift 严格并发检查；平台导航和系统播放器容器分开 |
| 播放 | AVPlayer + AVKit | iOS/tvOS 用 AVPlayerViewController，macOS 用 AVPlayerView |
| 本地状态 | SwiftData + 图片磁盘缓存 | 未确认操作与可丢弃图片分开；tvOS 存储不可作为唯一副本 |
| API | TypeScript、Fastify、Zod | 同一份 schema 生成 OpenAPI；客户端用契约样本校验 |
| 数据库 | Postgres | 持久任务、进度、映射、同步游标与 outbox 的权威存储 |
| 后台任务 | Redis + BullMQ | 搜索、解析、预热；关键写回仍由持久 outbox 驱动 |
| 解析 | HTTP client + HTML parser；按需 Playwright | 每 provider 限并发和请求频率，浏览器隔离 |
| 媒体 | 流式 relay；按需 ffprobe/ffmpeg | 参数数组调用、超时及资源配额；只在确有必要时重封装 |
| 部署 | Docker Compose + Caddy | API、Worker 共用代码库，按进程职责部署 |

Node 选择实施时仍受支持的 LTS；Node、Playwright 浏览器、ffmpeg、数据库镜像固定版本或 digest 并记录。首版保持模块化单体，不拆微服务，不再增加 QuickJS 和第二套 provider 运行时。

<a id="history-doki-v0-3-8bccefcf--23-目录"></a>
### 2.3 目录

```text
Doki/
├─ README.md
├─ project.yml                   # XcodeGen；生成的工程不手工维护
├─ App/{iOS,macOS,tvOS,Shared}/
├─ Packages/
│  ├─ DokiCore/                  # 领域模型、API、本地状态、同步
│  ├─ DokiPlayback/              # 播放状态、平台适配、诊断
│  └─ DokiUI/                    # 语义颜色、卡片、货架和状态组件
├─ Server/
│  ├─ src/{api,domain,providers,media,jobs,integrations,db}/
│  ├─ test/fixtures/
│  └─ deploy/
└─ docs/
```

当前仓库只有设计资料；以上是后续工程目录，不表示已经实现。

<a id="history-doki-v0-3-8bccefcf--3-领域模型稳定资源与临时播放分开"></a>
## 3. 领域模型：稳定资源与临时播放分开

<a id="history-doki-v0-3-8bccefcf--31-核心实体"></a>
### 3.1 核心实体

| 实体 | 主键 / 关键字段 | 含义 |
|---|---|---|
| Subject | `bgmSubjectId` | Bangumi 条目，含类型、名称、别名、日期等 |
| Episode | `bgmEpisodeId`、`subjectId`、`kind`、`sort` | 章节身份使用 ID；显示集号不作为唯一键 |
| Provider | `providerId`、`implementationVersion` | 已接入的源及其能力、访问政策 |
| SourceSubject | `providerId + sourceSubjectKey` | 源站条目页，保存稳定定位信息 |
| SourceEpisode | `providerId + mediaId`、`sourceSubjectKey`、`channel` | 源站单集资源或线路；不以临时 CDN URL 作 ID |
| ResolvedAsset | `assetId`、`mediaId`、`expiresAt`、`networkBinding` | 某次解析结果，包含服务端请求上下文 |
| PlaybackSession | `sessionId`、`userId`、`deviceId`、`episodeId` | 本次观看，关联候选、切源、检查点与诊断 |

`SourceEpisode` 保存结构化季/集线索、原始标题、页面定位与解析器版本。带签名 URL、Cookie、UA 等放入短期 ResolvedAsset，默认不在客户端 API 或日志中暴露。

首版只播放已明确映射的单集 HLS/MP4。多集合集需要文件内条目或时间范围，单靠 `[1,12]` 不能定位第三集，因此暂不支持合集自动播放。

<a id="history-doki-v0-3-8bccefcf--32-provider-契约"></a>
### 3.2 Provider 契约

```ts
interface MediaProvider {
  search(query: SubjectQuery, ctx: RequestContext): Promise<SourceSubject[]>;
  listEpisodes(subject: SourceSubject, ctx: RequestContext): Promise<SourceEpisode[]>;
  resolve(episode: SourceEpisode, ctx: ResolveContext): Promise<ResolvedAsset>;
}

interface SubjectQuery {
  bgmSubjectId: number;
  titles: string[];
  mediaKind: 'series' | 'movie' | 'special';
  year?: number;
  seasonHint?: number;
}

interface ResolvedAsset {
  assetId: string;
  mediaId: string;
  upstreamUrl: string;                 // 仅 Hub 内部
  requestContextRef?: string;           // Cookie/header 的隔离存储引用
  expiresAt?: string;                  // 未知表示需要保守复验，不表示永不过期
  networkBinding: 'none' | 'hubEgress' | 'unknown';
  deliveryOptions: Array<'direct' | 'relay' | 'remux'>;
}
```

按条目搜索与列出整季，按需解析当前集。浏览与自动匹配共用相同接口，手动路径始终存在。缓存只避免重复发现资源；真正的起播时间还取决于解析、过期复验、首个分片和解码。

参考 Animeko 的条目级查询和稳定资源身份，内部仍使用上述统一契约。首版增加 animeko-source 订阅适配器，把选定在线规则转换为内部 provider；其他订阅格式后续扩展。未通过格式语义、规则回放和真实播放测试的条目不能标为可用。

<a id="history-doki-v0-3-8bccefcf--33-指定在线订阅的适配"></a>
### 3.3 指定在线订阅的适配

首选输入：[MajoSissi/animeko-source 的 online.json](https://github.com/MajoSissi/animeko-source/blob/main/dist/online.json)。仅读取在线订阅，不读取 `all.json` 和 `bt.json`。

2026-10-29 核对的快照含 63 条规则，均为 `factoryId=web-selector`、`version=2`；入口为 `exportedMediaSourceDataList.mediaSources`，规则未提供源 `id`。这表示配置存在，不表示 63 个站点均可播放。

- 实现结构解码、默认值和明确的兼容性诊断；不支持的格式保留为 disabled，并显示原因。
- 根据真实配置实现搜索模板、CSS/JSONPath、线路/集号、嵌套播放页面、视频 URL 匹配、Cookie/Referer/UA、节流和线路排序；正则与选择器按上游语义逐项回放。
- 为无上游 ID 的条目维护内部稳定身份注册表；规则内容变动不直接改变源身份，名称或域名变化不能按数组下标误绑定。
- 初次固定快照和摘要，默认只启用少量待测候选。更新先比较差异和访问域名，规则改动通过验证后再生效；保留可回滚快照，不覆盖手动偏好。
- 适配器在 Hub/Worker 执行，浏览器和媒体请求仍受 §8 出站政策约束；客户端只拿到内部资源和播放会话。

详细字段、快照版本及验收步骤见[接入说明](HISTORY.md#history-document-20e3f645)。

<a id="history-doki-v0-3-8bccefcf--34-缓存与任务"></a>
### 3.4 缓存与任务

| 内容 | 初始策略 | 失效条件 |
|---|---|---|
| 条目级源搜索 | 完结条目 6h；连载条目 30min | 用户刷新、provider 升级、负结果到期 |
| 已找到的线路/剧集页 | 独立于播放地址缓存 | 原页面变更、解析失败、人工修正 |
| ResolvedAsset | 尊重已知有效期并留安全余量；未知有效期短缓存 | 403/410、上下文或出口变化、显式刷新 |
| 下一集预解析 | 接近当前集结束时最多预热一集 | 离开播放、切换条目、队列拥堵时取消 |

同一用户、provider、资源、上下文的并发解析合并；失败只使受影响层失效。用户点击播放优先于搜索预热和图片增强，不把交互任务投到低优先级队列。

<a id="history-doki-v0-3-8bccefcf--4-条目与章节对齐"></a>
## 4. 条目与章节对齐

<a id="history-doki-v0-3-8bccefcf--41-两种映射分别维护"></a>
### 4.1 两种映射分别维护

1. **元数据映射**：Bangumi 条目/章节 ↔ TMDB TV season/episode 或 movie。
2. **播放映射**：Bangumi 章节 ↔ 某 provider 的 SourceEpisode。

两者独立：TMDB 匹配失败只影响图片，不阻止手动选源和播放；换播放源不会改变 Bangumi 章节身份。

<a id="history-doki-v0-3-8bccefcf--42-显式映射与修订"></a>
### 4.2 显式映射与修订

| 表 | 必要字段 / 约束 |
|---|---|
| external_binding | `id, subjectId, provider, mediaType, externalId, season?, provenance, confidence, verified, revision`；同一条目允许多个外部绑定 |
| episode_external_mapping | `id, bgmEpisodeId, bindingId, externalEpisodeId?, season?, episode?, revision`；显式表达跨季和 SP |
| subject_source_binding | `id, userId, subjectId, providerId, sourceSubjectKey, verified, revision` |
| episode_source_mapping | `id, userId, bgmEpisodeId, sourceEpisodeId, confidence, verified, revision`；同集允许多线路 |

修订保存生成方式、算法/解析器版本、操作者和原值。人工确认结果不能被后台自动任务覆盖；原资源失效时提示重新选择。映射到其他 Bangumi 章节属于修正身份，不能静默搬运已有观看记录。

<a id="history-doki-v0-3-8bccefcf--43-匹配策略"></a>
### 4.3 匹配策略

- 保留原始标题；归一化处理空格、全半角、可比较的繁简形式，同时把季、期、年份和 SP 标记提取为独立线索。
- 明确冲突的季度、作品形态作为拒绝条件，不靠标题高分抵消。
- TMDB 分开查询 TV/movie；`/find` 仅在已有外部 ID 时使用，不把其命中率当作标题搜索能力。
- 集号优先显式季集，其次明确集数文字；列表顺序只能作为低置信度建议。
- 不以一个拍定的加权分数直接开启全量自动绑定。先积累标注样本，再确定自动接受阈值；未达到阈值就让用户确认。
- 手动修正入口位于选集和源选择页面，Apple TV 可仅用遥控器完成。

初始样本至少覆盖 30 个条目，包括续作、分割放送、24 集跨季、SP/OVA、剧场版、不同译名。分别记录候选覆盖率、自动接受率和被接受结果的正确率，避免用“85% 对齐率”混合不同问题。

<a id="history-doki-v0-3-8bccefcf--5-播放闭环"></a>
## 5. 播放闭环

<a id="history-doki-v0-3-8bccefcf--51-创建播放会话"></a>
### 5.1 创建播放会话

```text
点击某一集
  → POST /v1/playback/sessions（episodeId、deviceId、可选手动源、expectedResumeRevision）
  → 校验配对、章节身份、映射与续播版本
  → 命中有效解析结果：201 + PlaybackPlan
  → 需要解析：202 + sessionId + statusUrl + retryAfterMs
  → 客户端前台轮询会话；取消或离开后停止轮询
  → Worker 完成后 ready；失败返回可解释错误及手动选择入口
```

创建接口要求 `Idempotency-Key`，网络重试不能产生重复会话。会话是单集、单设备的观看实例，切下一集创建新会话；同一会话内切源不改变 Bangumi 章节。首版用有上限的轮询，暂不引入 SSE；服务端任务超时后必须结束状态。

<a id="history-doki-v0-3-8bccefcf--52-客户端播放计划"></a>
### 5.2 客户端播放计划

```json
{
  "sessionId": "ps_example",
  "episodeId": 1024,
  "status": "ready",
  "resumeAtSeconds": 312.5,
  "resumeRevision": 18,
  "writeEpoch": 7,
  "source": {
    "sourceId": "se_example",
    "mode": "relay",
    "url": "https://hub.example.com/s/ps_example/manifest?exp=...&sig=...",
    "expiresAt": "2026-10-29T16:00:00Z"
  },
  "tracks": { "subtitleLanguages": ["zh-Hans"], "hasAlternateAudio": false },
  "capabilities": { "canSeek": true, "canAutoFailover": false }
}
```

返回当前选中的播放入口和可用能力，候选列表单独查询。计划声明与实际探测一致，不伪造画质、HDR、音轨或跨源时间轴兼容性。

<a id="history-doki-v0-3-8bccefcf--53-播放状态与失败处理"></a>
### 5.3 播放状态与失败处理

```text
idle → locating → resolving → preparing → playing
                                 │          ├→ paused / seeking / buffering
                                 │          └→ ended
                                 └────────────→ recovering → preparing / failed
任一非结束状态 → cancelled（取消待办工作并清理 observer）
```

- `readyToPlay`、实际显示首帧与持续播放分别观测；首帧计时从点击开始，而不是从拿到 URL 开始。
- 先等待 item 可用、执行并等待 seek 完成，再播放；seek 位置限制在有效时长内。
- 所有换源、换集和关闭动作取消旧异步任务，旧回调携带 session/generation，避免恢复已经离开的播放器。
- 区分解析超时、鉴权失效、首帧缓慢和播放中卡顿。初始交互解析预算 15s、已取得资源后的首帧观察预算 8s，均为可调整默认值；不采用固定 2.5s 一律判死。
- 明确过期优先重新解析当前资源一次；其次尝试备选，自动恢复最多两次。用户手动取消立即停止。
- 只有已验证同一剪辑版本或时间轴偏移时才自动保留位置切源。不同片头、删减或合辑资源要求确认，从最近检查点附近恢复；不承诺无感切换。
- 暂停、seek 完成、退出及播放结束即时记录本地检查点；播放中每 5s 更新，正常每 15s 批量上报。系统强杀前的最后几秒允许丢失，已确认事件不可丢失。

<a id="history-doki-v0-3-8bccefcf--54-direct--relay--remux"></a>
### 5.4 direct / relay / remux

| 模式 | 使用条件 | 失败后的处理 |
|---|---|---|
| direct | 无私有 header 依赖、编码可用；客户端所在网络已实际验证 | 出口绑定未知时先验证；403 等失败后经 Hub 重新判断 relay |
| relay | 需要源站请求上下文、上游 IP 绑定 Hub，或必须改写 HLS | Hub 保留上游上下文，客户端只持会话入口 |
| remux | 原编码可解码、封装需转换，且 seek/音轨/字幕路径已验证 | 条件不满足则返回不支持或换源 |

服务器探测成功不等于外网客户端可 direct。初次接入默认保守选择 relay；客户端成功样本再建立按网络环境区分的 direct 能力缓存。

重封装不改变视频/音频编码，无法修复不支持的 codec。AC-3 本身属于 Apple HLS 支持的多声道编码，不能只因出现 AC-3 就判定不兼容。具体按设备、编码 profile、容器和音轨组合实测。[参考 S4]

remux 为可选能力：M0 若 direct/relay 足以支撑目标源，不实现它。若确需启用，必须验证首播、任意位置 seek、断点恢复、取消清理和磁盘上限；简单追加 EVENT 分片的命令不能直接当作完整 VOD 方案。

<a id="history-doki-v0-3-8bccefcf--55-hls-relay-的最低契约"></a>
### 5.5 HLS relay 的最低契约

使用能解析 HLS 语义的处理方式，不能只用正则替换 `.ts` 后缀：

- 覆盖多码率与媒体 playlist、音轨/字幕 rendition、I-frame、KEY、MAP、相对 URI 与 query；保留源站签名参数。
- 正确处理 byte range、客户端 Range/If-Range、206/416、Content-Range、HEAD 和取消传播。
- 所有外部资源（含 key、字幕、重定向后的地址）走同一 provider 访问政策。
- 不支持的 LL-HLS、DRM 或特殊标签需明确拒绝或换源，不能静默产出损坏列表。
- 客户端只用服务端登记的 opaque resourceId；请求参数不能传任意上游 URL，也不能拼接任意相对路径。
- 签名覆盖 `sessionId + resourceId + exp + methodScope + tokenVersion`，验证会话所有者、授权设备/播放接收方及撤销状态。媒体 GET/HEAD 不同于管理 API 鉴权。
- URL 有效期、活动会话续期和已发出子资源 URL 的宽限期共同管理；正常完整一集和暂停恢复不能因固定短 TTL 中途失败。
- 播放接收方（如 AirPlay 设备）可能无法访问家庭域名；只能在接收方可达且权限成立时承诺 AirPlay。签名不能硬绑定手机源 IP。
- 流式转发、背压、断连取消、每源隔离连接池；初始限制 2 个活动播放会话，分片并发通过真机测量调整，不能按全部 HTTP 请求统一卡死。

<a id="history-doki-v0-3-8bccefcf--56-字幕与系统能力"></a>
### 5.6 字幕与系统能力

原生字幕优先：将 VTT 合入 HLS subtitle rendition，使用系统字幕和音轨选择。SRT 可转换为 UTF-8 VTT；ASS 后续仅转换对白，丢失排版/特效必须明确标注。暂不使用自绘 overlay 承担核心字幕。

| 平台 | 首版容器与操作 | 需要验证的能力 |
|---|---|---|
| iPhone | AVPlayerViewController、inline/全屏、系统操作 | 音频会话、后台恢复、PiP、锁屏元数据、AirPlay |
| Mac | AVPlayerView、空格播放、方向键 seek、全屏 | PiP、多窗口播放互斥、窗口关闭清理 |
| Apple TV | AVPlayerViewController、系统传输条、遥控器 | 焦点恢复、字幕、seek、PiP、内容匹配配置 |

tvOS 支持系统画中画，不能写为“不支持”；具体启动、恢复和前后台行为仍需真机验收。[参考 S3]

<a id="history-doki-v0-3-8bccefcf--6-观看状态与同步"></a>
## 6. 观看状态与同步

<a id="history-doki-v0-3-8bccefcf--61-权威与字段"></a>
### 6.1 权威与字段

| 状态 | 权威 | 说明 |
|---|---|---|
| 本机正在播放的位置 | 当前 AVPlayer + 本地持久检查点 | 网络不可用时仍即时更新 |
| 跨端续播位置 | Hub 接受的最新有效会话事件 | 按会话和版本裁决，不取最大 position |
| 最远观看位置 | Hub 按剪辑版本累计的 `furthestPosition` | 仅用于辅助统计，不用于强制 seek |
| 已看状态 | Hub 的有版本意图 + Bangumi 同步快照 | 区分本地待确认、上游已确认和冲突 |
| 收藏、评分、评论 | Bangumi 确认值 + Doki 待提交意图 | 读缓存可过期，UI 标出待同步 |

续播位置按 `(userId, bgmEpisodeId)` 保存当前会话、资源时间轴身份和 revision。不同源存在时间轴差异时记录源位置和经过验证的偏移，不能把任意源的秒数当作统一时间。

<a id="history-doki-v0-3-8bccefcf--62-事件模型"></a>
### 6.2 事件模型

```json
{
  "eventId": "uuid",
  "deviceId": "device_uuid",
  "sessionId": "ps_example",
  "deviceSeq": 42,
  "writeEpoch": 7,
  "baseRevision": 18,
  "episodeId": 1024,
  "kind": "seekCompleted",
  "positionSeconds": 305.5,
  "durationSeconds": 1440.0,
  "clientOccurredAt": "2026-10-29T14:00:00Z"
}
```

`eventId` 用于幂等，`deviceSeq` 在会话内递增；客户端时钟只做诊断，不作为全局排序依据。事件持久化、聚合状态变更、同步变更记录和必要 outbox 写入放在同一数据库事务中。

<a id="history-doki-v0-3-8bccefcf--63-冲突规则"></a>
### 6.3 冲突规则

1. 新会话取得该集的写入 epoch，并检查客户端见到的 resume revision。另一设备仍活跃或 revision 已改变时返回冲突，展示“继续这台设备 / 使用同步进度”，不能静默抢占。
2. 正常切换到另一台设备时，用户确认从同步位置继续，Hub 在事务中提升 epoch；旧设备此后只能保存自己的检查点，不能推进全局续播位置。
3. 同一有效 epoch 按 `deviceSeq` 接受新事件。旧序号或重复事件不再改变状态；seek 回退合法，即使位置变小也更新续播。
4. 离线产生的旧 epoch 事件重连后可保存为设备检查点，但不覆盖较新的全局会话。离线新会话先是本地 provisional 会话，重连时携带原 revision，冲突就让用户选择。
5. 手动重看、取消已看、重置进度提升对应状态版本，并使旧自动完成事件失效；旧设备重试不能把取消操作改回已看。
6. 同源重新播放会话可以继承检查点；换源只有时间轴已验证才自动继承秒数，其他情况请求确认。

首版按“单用户同一集一个有效写入会话”实现，不建设复杂的同时观看合并算法。用户仍可在旧设备播放，但界面明确其检查点当前未成为跨端续播位置。

<a id="history-doki-v0-3-8bccefcf--64-自动已看"></a>
### 6.4 自动已看

默认开启，可关闭。时长未知时不自动标记；用户主动操作始终优先。已确认的正常播完可触发自动已看；仅拖动到 90% 不触发。

客户端用连续播放区间合并统计有效观看覆盖，seek 跨越的区间不计入。初始自动判定要求非 seek 的自然播放达到全片 90% 之后，并且有效观看覆盖达到 80%；阈值作为产品策略单独测试。自然播放到结尾同样需要足够覆盖，避免一次跳到尾部误标。退出时丢失几个采样点不能改变明确的手动状态。

<a id="history-doki-v0-3-8bccefcf--65-outbox-与-bangumi-外部修改"></a>
### 6.5 Outbox 与 Bangumi 外部修改

- 写入键是 `(userId, entityType, entityId, fieldGroup)`；记录单调 `intentRevision` 和期望的最终状态，不用永久的 `user+ep+type` 去重键。
- 同一键按序执行，只允许一个在途请求。发送前重查当前意图；过期任务跳过，防止旧“已看”重试覆盖新的“未看”。
- 网络结果不明时重试设置型操作，但仍在同一键串行处理；不能让新旧 HTTP 请求并行覆盖。429 遵守 Retry-After，其他暂时错误退避并加抖动。
- 401 只触发一次串行 token 刷新再试；授权失效则暂停写回并提示重新登录，不无限重试。
- 达到失败阈值进入可恢复失败状态，保留意图和错误；用户可重试或丢弃，不能标为同步成功。
- 拉取 Bangumi 状态时，无本地待提交意图就接受上游变化；有待提交意图且与上次确认值冲突时，暂停该实体写回并提示保留哪一边。
- 外部接口未提供同等的版本条件写入保障，因此并发从 Bangumi 网站修改无法保证完全无冲突；在启动/前台恢复及写后复读时做对账，并明确该边界。
- 评分和评论仅由显式操作产生；首版不开发评论编辑。跨域镜像只用于配置允许的读取，不自动跨域重放写入或 token。

<a id="history-doki-v0-3-8bccefcf--66-增量同步游标"></a>
### 6.6 增量同步游标

`GET /v1/sync?cursor=...` 返回有上限的分页变更、删除 tombstone 和不透明游标。按用户隔离；初始快照与增量使用一致的水位。

不能只用并发事务里的数据库 sequence 充当“已提交先后顺序”：同一用户的状态写入通过锁定 `user_sync_clock` 行串行分配 revision，再在同一事务写入变更，避免晚提交的小序号被客户端跳过。游标过期返回 `SYNC_RESET_REQUIRED`，客户端重新取快照，但保留未确认本地事件。

<a id="history-doki-v0-3-8bccefcf--7-元数据登录与设备配对"></a>
## 7. 元数据、登录与设备配对

<a id="history-doki-v0-3-8bccefcf--71-bangumi"></a>
### 7.1 Bangumi

Hub 统一处理 OAuth 换取与刷新 token。`client_secret` 留在服务器，token 加密入库；refresh token 更新按账号串行执行并原子保存。过期时间以响应为准，提前刷新；不把“定时刷新”作为唯一恢复机制。[参考 S1]、[参考 S2]

登录流程：

1. 已登记设备向 Hub 创建一次性 OAuth transaction；绑定随机 state、发起设备和短期完成凭证。
2. iPhone/Mac 用 ASWebAuthenticationSession 打开授权页面。注册回调为用户设备可经 LAN/VPN 访问的 Hub HTTPS 回调；回调由用户代理访问，不要求 Hub 的 API 向公网开放。
3. Hub 验证 state、transaction 生命周期和设备绑定，收到 code 后及时换取 token。
4. 回到 App 的链接只用于唤醒和标识 transaction；App 带原始完成凭证向 Hub 查询结果，不在自定义 scheme URL 中传 access token 或长期设备 token。
5. Apple TV 通过已配对手机完成同一 Hub 用户的授权，不把设备配对码当作 Bangumi 提供的 OAuth device grant。

回调可达性、Bangumi 应用注册地址和 ASWebAuthenticationSession 的完成回调属于 M0/M1 实测项。Hub 失联时保留缓存和待确认操作，明确提示授权尚未完成。

已核对的写入契约：

```http
PUT /v0/users/-/collections/-/episodes/{episode_id}
Content-Type: application/json

{"type": 2}
```

```http
PATCH /v0/users/-/collections/{subject_id}/episodes
Content-Type: application/json

{"episode_id": [1, 2, 8], "type": 2}
```

批量接口的 `episode_id` 是数组，不是 `{episodeId: type}` 映射。收藏字段和章节状态枚举都从上游 OpenAPI 校验，不把内部枚举序号直接透传。[参考 S1]

<a id="history-doki-v0-3-8bccefcf--72-元数据可用性"></a>
### 7.2 元数据可用性

| 内容 | 初始 TTL | 失败行为 |
|---|---|---|
| Bangumi 条目 | 7d | 展示旧值并后台重验证 |
| 章节 | 连载 6h / 完结 1d | 保留已有列表，支持显式刷新 |
| 日历 | 6h | 展示缓存日期，避免伪装为实时 |
| 用户收藏 | 5min | 保留已确认值和待提交意图 |
| 搜索 | 5min；负结果更短 | 明确无结果/网络失败，不能混为同一缓存 |

识别性 User-Agent，客户端请求合并，服务端初始保守限速并按实际响应调整；429/5xx 退避。缓存 raw 响应仅用于必要的元数据回放，有保留期限；不记录包含授权信息的完整响应或请求。

TMDB 图片是可选增强：匹配失败用 Bangumi 海报与纯文字标题；没有 Logo 时保留原生文字，没有横幅时用稳定底色，不对整张海报做高成本模糊。图片按展示尺寸请求，Hero 不默认下载 original。

非商业 TMDB API 使用需按官方要求署名，关于页包含批准的 TMDB 标识和指定声明；未来商业化另行核对使用许可。[参考 S5]

<a id="history-doki-v0-3-8bccefcf--73-hub-身份与配对"></a>
### 7.3 Hub 身份与配对

- 首次所有者通过服务器本地生成的一次性 setup secret 登记，不能采用“首个访问者自动成为管理员”。开发阶段也不把测试 token 硬编码在 App。
- Apple TV 创建短期配对请求，显示 QR 和六位确认码；已授权设备显示目标设备名称并确认。
- 六位码只定位待批准请求，不独立授予访问权限；领取 token 还需电视持有的高熵秘密。配对短期过期，限制尝试次数，批准/领取均只能执行一次。
- 长期设备 token 可撤销、服务端只存摘要，客户端放 Keychain；token 生命周期和续期由 Hub 管理，不能硬编码为永不过期。
- 每个设备只访问同一 Hub 用户的数据；退出 Bangumi 授权与撤销设备是两个显式动作。解绑 Bangumi 会暂停未完成回写并提示处理，不能清除失败证据。

<a id="history-doki-v0-3-8bccefcf--8-网络部署与安全边界"></a>
## 8. 网络、部署与安全边界

<a id="history-doki-v0-3-8bccefcf--81-家庭访问"></a>
### 8.1 家庭访问

首版保留家庭 Hub，不新增 VPS 媒体中转。外出的设备需先连接已有 WireGuard；Hub API/媒体端口只允许 LAN/VPN 访问。WireGuard 自身 UDP 入口可能需要公网或路由器端口映射，因此不宣称“整套系统没有公网端口”。

推荐使用自有域名和 DNS-01 签发受信任证书；LAN 与 VPN DNS 将同一 Hub 域名解析到各自可达地址。DNS 服务、VPN 回程路由、重叠家庭网段、IPv6 和证书续期都列入部署验收。不要把仅 VPN 可达的 `10.x` 地址直接当作 Apple TV 的唯一地址。

只将实际家庭/VPN 子网加入 AllowedIPs；不在模板中假定所有家庭都用同一个 `192.168.1.0/24`。DNS-01 需要相应 Caddy DNS provider 模块；采用固定构建和最小权限 DNS 凭据。Caddy 内置 CA 是开发备选，三端信任部署验证后才可使用。

Docker 端口仅绑定需要的主机地址，并验证 IPv4/IPv6 和 Docker 防火墙行为；数据库、Redis、Worker 不发布到主机公网端口。Caddy 负责 TLS 和反向代理，API 自己执行管理接口限流，不假定标准 Caddy 自带 rate-limit 指令。

<a id="history-doki-v0-3-8bccefcf--82-provider-的出站控制"></a>
### 8.2 Provider 的出站控制

源站与订阅都按不可信输入处理。它们可能要求 Hub 访问任意 URL，而 Hub 位于家庭内网：

- 网络出口集中执行策略，对 HTTP、浏览器导航及子资源、WebSocket、媒体分片/密钥、图片、ffmpeg 请求一致生效。
- 默认只允许 HTTP(S) 与已批准域名/端口，阻止 loopback、私网、链路本地、云元数据及相关 IPv6/映射地址；每次 DNS 解析、连接和重定向后重新检查，防止重绑定和绕过。
- 使用强制出站代理/网络隔离约束浏览器与 ffmpeg；不能只检查最初传入的页面 URL。Worker 本身需要的 PG/Redis 访问和不可信浏览器网络分开。
- 自有库后续采用单独的地址、路径和凭据授权，只能访问明确批准的目标，不放开整个 LAN。
- Cookie/Authorization 只送往其允许的 origin，跨域重定向或 CDN 跳转不能盲目复制全部请求头。
- 禁止 `file:` 等本地协议、任意文件路径和 shell 字符串调用；执行子进程用固定程序和参数数组，并限制协议、运行时间、并发、CPU、内存和输出尺寸。
- Worker 以非 root 身份运行、无 Docker socket、只读基础文件系统，临时目录定额；只有明确需要的共享目录可写。

<a id="history-doki-v0-3-8bccefcf--83-数据与运维"></a>
### 8.3 数据与运维

Bangumi token、provider 凭据与流签名密钥分离管理。数据库备份配合密钥恢复方案；加密数据与其唯一解密密钥不能只存于同一份备份。日志脱敏 Cookie、Authorization、OAuth code 和带签名 query。

Postgres 为权威状态，Redis 丢失后可从持久任务和过期会话重建，不丢已确认进度与 outbox。API readiness 检查迁移和依赖；Worker 有心跳与超时任务回收。升级执行受控迁移，保留上一镜像与升级前备份，定期实际恢复一份备份验证。

<a id="history-doki-v0-3-8bccefcf--9-api-与存储契约"></a>
## 9. API 与存储契约

<a id="history-doki-v0-3-8bccefcf--91-api"></a>
### 9.1 API

JSON 使用 camelCase；时间为 UTC ISO8601；播放位置使用秒的浮点数。统一错误体：`{code, message, retryable, requestId, details?}`。`details` 只含可安全展示的上下文。

| 方法 | 路径 | 语义 |
|---|---|---|
| GET | `/v1/bootstrap` | Hub 版本、协议版本、能力和连接状态 |
| POST | `/v1/setup/claim` | 使用一次性本地 setup secret 登记所有者 |
| POST | `/v1/devices/pairings` | 创建短期配对请求 |
| GET | `/v1/devices/pairings/{id}` | 查看当前设备凭秘密可查询的配对状态 |
| POST | `/v1/devices/pairings/{id}/approve` | 已授权设备确认配对 |
| POST | `/v1/devices/pairings/{id}/claim` | 新设备持秘密领取 token |
| DELETE | `/v1/devices/{id}` | 撤销设备及其会话 |
| POST / GET | `/v1/auth/bgm/transactions`、`/{id}` | 发起授权、查询绑定的 transaction |
| GET | `/v1/auth/bgm/callback` | OAuth HTTPS 回调；仅按一次性 transaction 处理 |
| DELETE | `/v1/auth/bgm` | 解除 Bangumi 授权并暂停写回 |
| GET | `/v1/home`、`/v1/calendar` | 带缓存版本和更新时间的内容 |
| GET | `/v1/subjects/{id}`、`/{id}/episodes` | 聚合条目与章节，支持分页 |
| POST | `/v1/search` | 元数据搜索，不自动触发所有源解析 |
| POST | `/v1/source-searches` | 创建或复用条目级源搜索任务 |
| GET | `/v1/source-searches/{id}` | 查询候选和任务结果 |
| GET | `/v1/subjects/{id}/source-candidates` | 缓存的源条目、线路与映射建议 |
| PUT | `/v1/episodes/{id}/source-mappings/{sourceEpisodeId}` | 确认或修正映射，带 expected revision |
| PUT | `/v1/subjects/{id}/external-bindings/{bindingId}` | 确认 TMDB 候选；客户端生成 bindingId，带版本 |
| POST / GET | `/v1/playback/sessions`、`/{id}` | 创建会话、查询状态/计划 |
| POST | `/v1/playback/sessions/{id}/takeover` | 确认新的写入 epoch，带 expected revision |
| POST | `/v1/playback/sessions/{id}/source` | 请求切源或重新解析 |
| DELETE | `/v1/playback/sessions/{id}` | 关闭会话与解析任务；保留观看检查点 |
| POST | `/v1/progress/events` | 批量幂等事件；逐条返回 accepted/duplicate/conflict |
| PUT | `/v1/episodes/{id}/watch-state` | 显式已看、未看或重看意图，带版本 |
| PATCH | `/v1/subjects/{id}/collection` | 收藏/评分显式变更，带版本 |
| GET | `/v1/sync?cursor=...` | 用户隔离的分页增量及 tombstone |
| GET | `/v1/sync/issues` | 冲突、授权过期和失败写回 |
| POST | `/v1/sync/issues/{id}/resolve` | 选择保留状态、重试或丢弃 |
| GET / HEAD | `/s/{sessionId}/{resourceId}` | 签名媒体资源；独立流量和并发限制 |

创建/确认/切源/进度提交等可重试写请求均需幂等约束。202 返回状态 URL；409 返回最新 revision 和恢复选项；凭据不足、网络不可达、没有片源和上游暂时故障分别编码。读取接口不隐式创建 ffmpeg 或浏览器任务。

<a id="history-doki-v0-3-8bccefcf--92-最小持久表"></a>
### 9.2 最小持久表

| 分组 | 表与关键要求 |
|---|---|
| 身份 | `user, device, pairing, oauth_transaction, oauth_credential`；设备撤销、一次性凭证与过期索引 |
| 元数据 | `subject, episode, external_binding, episode_external_mapping`；外键与修订来源 |
| 源 | `provider, source_subject, source_episode, subject_source_binding, episode_source_mapping`；稳定复合唯一键 |
| 播放 | `playback_session, progress_event, device_checkpoint, episode_progress`；事件 UUID 唯一，session/seq 唯一 |
| 观看/收藏 | `watch_state, collection_intent, upstream_snapshot`；期望值、确认值与 revision 分开 |
| 同步 | `user_sync_clock, sync_change, outbox, sync_issue`；事务水位、tombstone、串行 intent key |
| 运维 | `job, provider_health`；持久任务引用和状态，不存敏感完整 URL 到健康记录 |

ResolvedAsset 和媒体资源映射是短期状态，默认 Redis 加 TTL；会话保留稳定资源引用以便重建。原始事件和已完成 outbox 制定保留期后归档，不无限增长。

先以这些实体生成真实迁移和约束，再用事务/并发测试验证；本方案不把省略关键约束的 SQL 草图当成生产 schema。

<a id="history-doki-v0-3-8bccefcf--10-三端界面"></a>
## 10. 三端界面

<a id="history-doki-v0-3-8bccefcf--101-共享视觉原则"></a>
### 10.1 共享视觉原则

以用户指定的 izuko-tv 作为主要视觉与动效参考，保留全出血背景、清晰主操作、横向货架、分段 Hero 和可逆详情过渡。系统导航与播放器控件结合平台操作方式适配；Liquid Glass 只用于适合的导航/操作层。正文、海报、章节行保持清楚且可读。关键动效是首版交付内容，不再统一推迟为静态背景。

![tvOS 首页视觉方向](assets/preview-tvos-home.png)

上图是已有的概念效果图，仍保留早期评分、徽章和图标导航示意；不代表 v0.3 的完整功能或真实播放能力，也不是性能验证结果。实施时按下表调整：

| 项目 | 实施要求 |
|---|---|
| 主操作 | 优先“继续观看 / 播放第 N 集”，文字来自真实章节和已确认检查点 |
| 侧栏 | 收起可用图标；聚焦/展开显示文字，所有入口有辅助功能标签 |
| Hero | 参考 izuko-tv 分离底色、背景、文字和货架的过渡；保留上一张成功图片直到新图可用，加载失败不闪空 |
| 缺图 | 缺横幅用稳定底色，缺 Logo 用正文标题，缺海报保留固定尺寸和条目名 |
| 能力徽章 | 4K/HDR/音轨等来自选中资源探测；未探测不显示能力保证 |
| 焦点 | 参考 izuko-tv 的缩放、抬升、文字亮度和过渡保持；与系统效果协调，避免重复放大，保证复杂海报上仍可识别 |
| 色彩 | 语义颜色，分别检查浅/深色对比；条目取色后置，并做对比度校验 |
| 动效 | 保留焦点、背景换图、Hero 和详情进出；立即响应输入，视觉过渡有上限且可取消，不等待网络图片才导航；支持减少动态效果与减少透明度 |
| 内容 | 简介、日期、评分、来源和失败提示保留；避免重复引导文案占据首屏 |

参考项目的 dp、sp 和 tvOS pt 不按固定乘数自动转换。首轮 tvOS 卡片宽度可从约 220pt 开始，在真机观看距离、字体、焦点放大裁剪和安全区域上调整；不把参考数值或黄金比例透明度设为硬规范。

<a id="history-doki-v0-3-8bccefcf--102-导航与操作"></a>
### 10.2 导航与操作

| 平台 | 页面结构 | 首版重点 |
|---|---|---|
| iPhone | 原生 TabView：首页 / 日历 / 搜索 / 我的 | 单手选集、明确横竖屏、收藏与源入口易找 |
| Mac | NavigationSplitView：侧栏 + 内容；详情自适应 | 键盘快捷键、窗口缩放、无悬浮大面板遮挡内容 |
| Apple TV | 可展开侧栏 + Hero/货架 + 详情/选集 + 系统播放器 | 遥控器可完成选择、修正、重试和返回 |

核心业务共享，平台导航和卡片密度独立。Mac 首版使用单播放窗口策略，避免多个窗口争抢同一播放会话；多窗口浏览后置。iPhone/TV 的容器代码不能直接套在 Mac 上。

<a id="history-doki-v0-3-8bccefcf--103-tvos-焦点"></a>
### 10.3 tvOS 焦点

焦点状态用稳定条目/章节 ID，不能绑定列表下标。记录“哪个货架、哪个条目”，返回时恢复；异步换图、分页加载、源搜索结果追加不得抢走焦点。

先用 SwiftUI 实现；将卡片呈现与焦点/滚动适配分开。300 张卡片、长按方向键、快速上下切行出现实测问题后，针对具体列表评估 UICollectionView。Android TV 的实现选择不作为 tvOS 必须更换框架的证据。

无背景图、文字过长、空收藏、没有片源、Hub 断开、同步失败都必须有可操作状态。首版包含可中断、可逆的 Hero 与详情过渡；自动预告片和整排自定义播放器控件后置。

<a id="history-doki-v0-3-8bccefcf--104-izuko-tv-动效交付清单"></a>
### 10.4 izuko-tv 动效交付清单

| 动效 | 首版要求 | 验收重点 |
|---|---|---|
| 卡片焦点 | 聚焦缩放/抬升、文字亮度变化；失焦可反向过渡 | 连续导航不跳动，系统效果不重复叠加 |
| Hero | 货架弱化、底色过渡、背景呈现、文字分段进入 | 快速切换取消过时任务，文字和背景始终对应同一条目 |
| 背景换图 | 旧图保持、新图淡入与清晰度升级 | 图片晚到不闪黑、不把新背景换回旧条目 |
| 详情进出 | 卡片/背景/标题在浏览页与详情页之间连续交接 | 转场中可取消，返回保持原卡片焦点外观和滚动位置 |
| 侧栏 | 焦点进入展开、文字和羽化底衬过渡 | 退出恢复原内容位置，浅/深色一致 |
| 三端改编 | TV 遥控器、iPhone 触控、Mac 鼠标/键盘分别触发 | 保留同一视觉语言，不把 TV 的悬停焦点行为机械套到触屏 |

先以[源码核对记录](HISTORY.md#history-document-20e3f645)里的时序作原型起点，再用真机录屏评估。减少动态效果时提供较短淡入或直接切换；缺少目标图片时采用有上限的降级，不依赖无限等待完成转场。

<a id="history-doki-v0-3-8bccefcf--105-缓存与断网体验"></a>
### 10.5 缓存与断网体验

启动先展示本地已成功加载的首页和继续观看；后台刷新不清空旧内容。内存图片按实际像素降采样和字节成本淘汰，缓存容量以真机测量调整。

本地未确认事件、设备身份与元数据缓存分开管理，清理图片不能删除进度。tvOS 缓存可能被系统清理，首次启动或缓存丢失必须能从 Hub 重建；不承诺不可恢复的离线观看记录。

连接状态表示为 `reachable / reconnecting / unavailable` 并附实际访问路径诊断，不能只根据 Wi-Fi 或 VPN 图标推断 Hub 可达。Hub 不可达时展示缓存、重试和家庭网络说明；不会自动尝试所有源或产生一屏错误弹窗。只有验证 WireGuard 的公开跳转能力后才加入快捷跳转，首版不依赖深链唤起它。

<a id="history-doki-v0-3-8bccefcf--11-里程碑与退出条件"></a>
## 11. 里程碑与退出条件

下列时间是单人全职的规划区间，不是已验证工期；真实源、设备安装或网络前提失败时先调整方案。M0 结束后根据测量结果重新估算。可复用的代码或 Agent 辅助不替代设备验收。

| 阶段 | 目标 / 内容 | 规划 | 必须通过的退出条件 |
|---|---|---|---|
| M0 播放验证 | 三端最小 target、最小 Hub；指定在线订阅的解码/身份注册；固定条目/映射；一个真实源的 direct/relay；临时开发设备凭据；验证浏览器访问隔离 | 约 1～2 周 | 订阅结构可导入、未知规则不误启用；Apple TV 真机完整播放一集，首/中/尾 seek、暂停恢复和重开续播；iPhone/Mac 同样本出画；记录 codec、字幕、网络、错误；受限 Worker 能实际解析目标源 |
| M1 账号与同步 | 安全配对、Bangumi OAuth、事件、写入 epoch、outbox、失败恢复；用基础详情承载 | 约 2 周 | 三端切换续播；回看不被推进；旧会话补报不覆盖；已看/取消已看正确；撤销设备后失去访问 |
| M2 浏览与动效 | 三端搜索、收藏、日历、首页与详情；TMDB TV/movie；显式映射；izuko-tv 风格焦点、Hero、背景换图和详情进出 | 约 2～3 周 | 三端完整界面与动效原型可录屏验收；无 TMDB/缺图仍可用；快速取消不串条目；同名续作/SP/剧场版可人工纠正 |
| M3 第二个源与恢复 | 第二个独立 provider；查询/解析缓存；过期复验、选源、受控切换；原生字幕 | 约 1～2 周 | 两个源各有真实样本；资源过期可恢复；不同时间轴不静默跳转；Redis 重启后不丢确认状态 |
| M4 三端验收 | 焦点、浅/深色、后台/前台、系统能力、网络降级、安装和备份恢复 | 约 2 周 | 首版验收矩阵通过，残余限制逐项记录；三端真机安装流程可重复 |

按指定订阅适配和关键动效的新范围，首版规划约 9～12 周，再预留 1～2 周处理源站、系统和部署差异；M0 后重估。三端界面与动效原型可独立于真实播放验证推进，生产集成仍按里程碑验收。未通过 M0 不批量扩源；不能因为先验证播放而把用户明确要求的动效全部删去。缺少 Apple TV 真机时只能交付模拟器阶段结果，不能宣称三端真机完成。

开发可以在某一端先完成链路，但每个涉及共享业务的里程碑都验证三端；不把 iPhone/Mac 的集成推迟到最后一次性补做。

<a id="history-doki-v0-3-8bccefcf--111-m0-当天的具体工作"></a>
### 11.1 M0 当天的具体工作

1. 记录 Apple TV/iPhone/Mac 型号、系统、Xcode/SDK、开发者签名条件和 Ubuntu 网络信息。
2. 固定指定 online.json 的版本，从中筛选候选与明确允许用于测试的样本，记录页面、编码/封装、字幕、有效期和 header 需求；敏感地址放本地配置。
3. 验证家庭域名在 LAN 与 VPN 的解析、证书、Hub 访问和必要的媒体吞吐。
4. 建立单源 `search/listEpisodes/resolve` 的最小实现，先手动绑定，验证 direct 与 relay。
5. 用系统播放器跑通真机播放、seek、关闭与重新打开；记录日志与截图。
6. 给出继续/更换源/调整能力的结论，再进入账号与完整同步实现。

<a id="history-doki-v0-3-8bccefcf--12-验证与观测"></a>
## 12. 验证与观测

<a id="history-doki-v0-3-8bccefcf--121-测试分层"></a>
### 12.1 测试分层

| 层级 | 必测内容 |
|---|---|
| 领域与事务 | 事件去重/乱序、epoch 抢占、主动回退、重看重置、旧自动已看、outbox 串行、并发提交水位与游标分页 |
| 上游契约 | Bangumi 单集/批量请求体、OAuth 错误恢复、TMDB TV/movie、分页与缺字段 |
| Provider 回放 | 指定订阅的解码、无 ID 身份保持、选择器/正则语义、更新回滚；脱敏 HTML/JSON、线路变化、缺集、不同季度和解析过期 |
| 媒体协议 | 多码率、独立音轨/VTT、AES-128 KEY、MAP、相对 URI/query、Range、重定向、取消、撤销和过期 |
| 安全边界 | 私网/IPv6/重绑定/重定向、浏览器子资源、跨域凭据、未知 resourceId、配对暴力尝试与重放 |
| 三端交互 | 播放/seek/退出/续播、选源修正、同步问题处理、浅深色、长标题与缺图 |
| tvOS 专项 | 300 张卡片、长按方向键、跨行、从详情/播放器返回、图片晚到、失焦恢复；Hero 反向中断、标题交接、返回卡片保持放大 |
| 部署恢复 | Redis 丢失、Worker 超时重启、数据库恢复、证书续期、设备撤销、LAN/VPN 切换 |

Fixture 测试验证已录制协议，不证明源站当前可用；另做少量真实源验收并标注时间、设备和网络，外部站点不稳定不作为普通单元测试的随机失败源。

<a id="history-doki-v0-3-8bccefcf--122-首版真机验收矩阵"></a>
### 12.2 首版真机验收矩阵

| 场景 | iPhone | Mac | Apple TV |
|---|---|---|---|
| 同一集起播、seek、暂停恢复、结束 | 必须 | 必须 | 必须 |
| 正常退出与重新进入续播 | 必须 | 必须 | 必须 |
| 从其他设备续播与主动回看 | 必须 | 必须 | 必须 |
| 手动选源/修正章节、失败后重试 | 必须 | 必须 | 仅遥控器完成 |
| 字幕/音轨、PiP 进入与恢复 | 支持的设备必测 | 支持的设备必测 | 支持的设备必测 |
| AirPlay | 发送/恢复与接收方可达性 | 支持的路径验证 | 按实际场景验证 |
| 外网 WireGuard | 必须 | 必须 | 首版按 LAN 验收 |
| Hub 断开、凭据过期、缺图 | 必须 | 必须 | 必须 |

<a id="history-doki-v0-3-8bccefcf--123-性能目标与统计口径"></a>
### 12.3 性能目标与统计口径

以下为初始目标，须记录基线和设备，M0/M4 后据实修订。单一最快样本不代表达标。

| 指标 | 初始目标 / 口径 |
|---|---|
| 缓存首页可交互 | 目标约 1.5s 内；不等待图片或 TMDB 成功 |
| 有效解析结果命中的首帧 | 目标 p50 ≤ 3s、p95 ≤ 8s；从点击到实际出画 |
| 冷搜索/浏览器解析首帧 | 单独统计，不与缓存命中混算；15s 解析预算后提供恢复操作 |
| 播放可靠性 | 记录完整集播放次数、卡顿时长、失败原因和恢复结果；首批小样本不宣称失败率 <5% |
| 货架交互 | 目标流畅 60fps；记录实际掉帧、输入延迟和峰值内存 |
| 媒体带宽 | 在已测上行扣除其他流量和协议余量后限并发；4K 仅在实测资源与设备允许时开放 |

日志统一携带 request/session/provider/resource/episode ID，阶段计时区分源搜索、解析、首个媒体响应、解码出画和恢复；不在日志里打印可复用的流链接或凭据。

<a id="history-doki-v0-3-8bccefcf--13-分发与参考项目"></a>
## 13. 分发与参考项目

首版按个人使用设计，先跑通三端安装、重签与更新。具体 profile 和有效期以实际账号与签名结果为准；不把固定“7 天/1 年”当作所有渠道通用规则。

TestFlight 同样受 App Review Guidelines 约束，不作为绕过审核的自用通道。未来公开分发时再确认内容授权、第三方服务条款、隐私说明和后端审核可达性；“用户自填源”也不是自动通过审核的保证。[参考 S6]

Provider 抽象从第一天存在，但首版不维护两套产品和两套 build configuration。未来公开版可通过明确的 capability 配置和内容政策限制 provider，而不是预先开发一套没有验证需求的发布分支。

Animeko 与 izuko-tv 用于理解条目级查询、稳定资源身份、手动浏览和 TV 交互。保留参考出处；引入代码、订阅、素材或依赖前逐项核对对应版本和文件的许可证，记录使用方式与义务。首版独立实现，不把“改写变量名”视为规避许可证的方法，也不把“AGPL 一行都不能用”或“布局数值全部可自由复制”当作法律结论。[参考 S7]

主要参考分工明确为：izuko-tv 负责界面与动效目标，Animeko 负责源执行与资源身份语义，MajoSissi/animeko-source 提供首选在线规则集合。后者是第三方规则聚合库，本次根目录未见 LICENSE，不能把其他参考项目的 AGPL 自动套用到它；公开打包/再分发前记录具体规则来源和授权情况。当前继续推进本地格式适配与验证设计。[参考 S8]

<a id="history-doki-v0-3-8bccefcf--14-相对-v02-的主要变更"></a>
## 14. 相对 v0.2 的主要变更

| 原方向 | v0.3 决策 |
|---|---|
| 首页与元数据完成后才验证播放 | M0 就验证 Apple TV 真实播放、seek 与恢复 |
| 首版包含离线、ASS、自绘字幕、双轨发布 | 首版聚焦在线播放、续播和同步，其他后置 |
| 资源身份和临时播放 URL 混合 | SourceEpisode / ResolvedAsset / PlaybackSession 分层 |
| 单个 season/offset/rule 表达全部映射 | 显式章节映射、多绑定、修订与人工确认优先 |
| 按最大 position 合并进度 | 有版本的会话事件、写入 epoch、检查点和冲突处理 |
| user+ep+type 作为长期写回去重键 | 有版本的最终意图、按实体串行 outbox |
| 2.5s 固定换源、跨源无感恢复 | 分阶段预算，有限恢复，时间轴兼容后才能自动继承位置 |
| AC-3 视为统一不兼容、remux 当作万能兜底 | 按实际 codec/container/device 探测；重封装不改编码 |
| tvOS 不支持 PiP、TestFlight 可作自用退路 | 修正平台能力和分发约束 |
| 订阅文件直接兼容、增加 QuickJS | 首版适配指定 online.json 的可验证规则，使用统一 provider 契约；不支持的格式明确禁用 |
| 固定倍数照搬 TV 尺寸、预判必换 UIKit | 原生组件起步，布局与框架选择由真机结果决定 |
| 内网可省去主要鉴权防护 | 保留设备权限、撤销、媒体签名和不可信源出站隔离 |

<a id="history-doki-v0-3-8bccefcf--附录参考与证据边界"></a>
## 附录：参考与证据边界

查阅日期：2026-10-29。接口与平台文档用于约束设计；源站、账号授权、家庭网络、完整三端行为仍需按里程碑实测。

- **S1**：[Bangumi OpenAPI dist.json](https://bangumi.github.io/api/dist.json)，本次读取的 schema 版本为 `2026-07-24`；实施时锁定契约样本并复核。
- **S2**：[Bangumi OAuth 文档](https://github.com/bangumi/api/blob/master/docs-raw/How-to-Auth.md)，授权 code、token 换取与刷新流程。
- **S3**：[Apple：tvOS 画中画](https://developer.apple.com/documentation/avkit/adopting-picture-in-picture-playback-in-tvos)；本机 tvOS 27.0 SDK 的 AVPlayerViewController.h 也声明 `allowsPictureInPicturePlayback` 从 tvOS 14 可用。
- **S4**：[Apple HLS Authoring Specification](https://developer.apple.com/streaming/hls-authoring-specification-for-apple-devices.html)，编码、容器、音轨、字幕与传输约束。
- **S5**：[TMDB FAQ](https://developer.themoviedb.org/docs/faq)，非商业使用、商业许可与署名要求。
- **S6**：[App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)，重点核对 §2.2、§5.2.2、§5.2.3。
- **S7**：[Animeko MediaSource](https://github.com/open-ani/animeko/blob/main/docs/contributing/code/media/media-source.md)、[izuko-tv](https://github.com/GrahamZen/izuko-tv)、[animeko-subs](https://github.com/creamycake-anime/animeko-subs)，作为架构与兼容性调查对象，不表示已有代码复用或订阅兼容。
- **S8**：[MajoSissi/animeko-source](https://github.com/MajoSissi/animeko-source)，用户指定的在线订阅集合；当次版本、字段和已读源码清单见[参考实现与数据源接入](HISTORY.md#history-document-20e3f645)。

[参考 S1]: https://bangumi.github.io/api/dist.json
[参考 S2]: https://github.com/bangumi/api/blob/master/docs-raw/How-to-Auth.md
[参考 S3]: https://developer.apple.com/documentation/avkit/adopting-picture-in-picture-playback-in-tvos
[参考 S4]: https://developer.apple.com/streaming/hls-authoring-specification-for-apple-devices.html
[参考 S5]: https://developer.themoviedb.org/docs/faq
[参考 S6]: https://developer.apple.com/app-store/review/guidelines/
[参考 S7]: https://github.com/open-ani/animeko/blob/main/docs/contributing/code/media/media-source.md
[参考 S8]: https://github.com/MajoSissi/animeko-source


<a id="history-doki-v0-4-207367d7"></a>

## 原文件：docs/Doki-设计方案-v0.4.md

<a id="history-doki-v0-4-207367d7--doki--apple-tv-首版实施方案"></a>
# Doki — Apple TV 首版实施方案

> UI-RULES-001（2026-11-04）：UI执行只遵循[当前原生规范](HISTORY.md#history-apple-native-ui-df35de7f)，统一约束所有模型；本方案旧章节中的界面草案不覆盖当前组件与呈现契约。历史批次保存在[设计历史](HISTORY.md#history-apple-native-ui-history-a64d0728)，不作为并行实施要求。

> 2026-11-03 ADR-047最新修订优先：用户要求电视独立运行，无必需Hub。电视直接承担账号/源解析/服务鉴权/弹幕与本地同步；下文Hub、配对、relay、数据库及跨设备秒数方案为迁移前实现/规划，不再作为本轮运行依赖。执行与验收调整见[独立接入方案](HISTORY.md#history-izuko-integration-plan-d51299d9)。当前已完成TV-DIRECT-001独立实现及局部真实接口/模拟器实播，详见CURRENT_STATE与WORK_LOG；不构建/安装实体机，不将短时播放等同完整首版验收。

> 版本 v0.4 · TV 首发修订 · 2026-10-29 · 状态：实施基线；已进入 tvOS 与 Hub 实现，真实状态见 CURRENT_STATE。
> 当前平台仅 Apple TV / tvOS，最低 tvOS 暂定 26；iPhone、Mac 客户端全部后置，不创建 target/UI 或验收门槛。Mac 可用作开发主机。
> 本文替代 v0.2/v0.3 的实施决策。平台和上游接口结论附官方参考；真实源成功率、首帧速度、真机内存与工期均为待验证目标。
> 最新要求：参考实现用于启发，Doki 独立设计 Apple 原生界面与克制的系统材质；弹幕使用弹弹play；用户已将首版明确收敛为独立tvOS，无必需Hub。开发约束和交接入口见 [AGENTS](../AGENTS.md) 与 [文档目录](README.md)。

<a id="history-doki-v0-4-207367d7--0-产品目标与决策"></a>
## 0. 产品目标与决策

2026-11-03 用户要求接入机制按 izuko 推进，补充[真实接入执行方案](HISTORY.md#history-izuko-integration-plan-d51299d9)与 ADR-046。按ADR-047/048恢复并实现弹弹play、独立tvOS与全量在线源；Android网页执行不直接移植，使用原生HTTP/HTML解析，服务凭据存设备Keychain。源码参考与真实联调结果继续分开记录。

Doki 的首要体验是：找到正在追的番，播放正确的一集，在本电视继续，并正确更新 Bangumi 已看状态；跨设备秒数同步另定方案。

首版采用以下决策，后续按实际使用反馈调整：

| 项目 | 首版决定 |
|---|---|
| 使用者 | 单用户、独立电视；历史服务端表结构保留 `userId`，暂不开发家庭成员管理 |
| 分发 | 个人设备开发签名或具备相应资格的 Ad Hoc 安装；发布渠道单独验证 |
| 网络 | Apple TV 直接访问公开服务和片源；电视原生登录与配置，不要求Hub或其他客户端 |
| 元数据 | Bangumi 为条目和章节基准；TMDB 作为可失败的图片增强 |
| 在线播放 | 全量接入指定 animeko-source 在线快照，保留全部源，广告不作停用条件；提供手动选择与修正，实播逐源验证 |
| 界面与动效 | Doki 独立 Apple 原生设计；首版只实现 tvOS 收起式磨砂导航、原生焦点/遥控器、系统播放器/菜单与已定内容布局 |
| 弹幕 | 弹弹play开放弹幕网络；电视直接签名、取数与缓存，原生宿主按媒体时钟渲染；读取与设置纳入首版 |
| 播放器 | AVFoundation + AVKit 系统控件；优先原生字幕、画中画和 AirPlay |
| 编码 | 优先设备可原生播放的资源；允许按需重封装，首版不建设转码服务 |
| 交付顺序 | TV工程与原型 → 原生账号/服务配置 → 全量源/实际播放 → 同步/图片/弹幕 → 恢复/TV验收 |

**首版成功标准：TV 完整原生界面与克制的系统材质、稳定播放、正确续播/同步和可用的弹弹play弹幕；背景图、自动匹配或弹幕暂时失效时视频仍可继续。**

<a id="history-doki-v0-4-207367d7--1-范围与边界"></a>
## 1. 范围与边界

<a id="history-doki-v0-4-207367d7--11-首版必须交付"></a>
### 1.1 首版必须交付

1. 单个 tvOS 原生入口、平台中立模型与网络层；不创建 iPhone/Mac target。
2. 电视原生Bangumi邮箱/密码/验证码登录、个人令牌导入与本机退出；凭据保存Keychain，退出不等于远程撤销令牌。2026-10-30 按用户要求优先邮箱/密码/验证码与自动个人令牌，OAuth 后置，见 ADR-012。
3. 条目搜索、章节、收藏、本周新番、继续观看。
4. 基本 TMDB TV/movie 关联、图片回退与署名。
5. 指定在线订阅的快照导入、兼容性检查与源管理；全量规则的条目级搜索、剧集列表与兼容静态页面按集解析，逐站失败明确说明。
6. direct/relay 播放、手动选源、受控失败切换。
7. 本地检查点、跨端续播、Bangumi 已看回写及同步失败恢复。
8. 基础字幕选择、音轨选择、原生全屏与平台支持的画中画。
9. Hub 备份、结构化诊断日志与明确的错误状态。
10. TV 发现、追番、日历、搜索、我的/设置、详情/选集和播放器；Doki 自己的收起式磨砂导航、平面控件与可中断动效，按 TV 遥控器与焦点验收。
11. 弹弹play弹幕观看、候选修正、密度/字号/透明度/区域与时间偏移；失效不影响视频。

<a id="history-doki-v0-4-207367d7--12-首版完成后再做"></a>
### 1.2 首版完成后再做

| 功能 | 启动条件 |
|---|---|
| iPhone / Mac 客户端 | TV 首版验证后单独启动，不创建空 target、页面或测试依赖 |
| 更多 provider / 其他订阅格式 | 指定online.json已全量保留；其他订阅格式另做兼容性测试，不将格式导入视为全源实播 |
| WebDAV / Jellyfin / Emby | 已出现稳定的自有库使用需求，并补齐凭据隔离与网络授权 |
| iPhone/Mac 离线下载 | 在线播放、签名续期和存储生命周期已验证；不承诺 tvOS 下载 |
| ASS 转基础字幕 | 出现实际样本需求，原生 VTT 路径保持可用 |
| 自动预告片、额外动效主题、条目取色、Top Shelf | 首版原生交互、系统材质、弹幕和播放体验已达标 |
| 多用户、公共发布版本 | 单独确定权限、账号、内容授权和分发要求 |

明确排除：BT/PT、磁力解析、RSS 磁力源、做种、社交写入（发表/回复/点赞；只读Bangumi吐槽按DETAIL-002纳入详情）、DRM 绕过、ASS 烧录和视频重编码。IMDb/OMDb 评分不进入首版依赖；发送弹幕后置，观看弹幕已纳入首版。

<a id="history-doki-v0-4-207367d7--13-尚需实测的假设"></a>
### 1.3 尚需实测的假设

家宽上行、Ubuntu 硬件、真实源可用性、CDN 出口绑定、Apple TV 型号及签名安装条件尚未验证。ENV-001 记录设备与网络清单，PLAY-001 验证播放链路；这些结果决定并发与画质上限，不能用固定“几路 4K”替代测量。

<a id="history-doki-v0-4-207367d7--2-架构与工程组织"></a>
## 2. 架构与工程组织

<a id="history-doki-v0-4-207367d7--21-数据流"></a>
### 2.1 数据流

```text
Apple TV ───────── LAN ───────────────┐
普通浏览器 ─────── LAN/VPN（设置/授权）─┤
                                     ▼
                               Caddy / TLS
                                     │
                      Doki API（鉴权、查询、播放会话）
                         │          │           │
                     Postgres     Redis      媒体 relay
                         │          │           │
                         └──── Doki Worker ──────┘
                              受限出站网络
                               │       │
                  Bangumi/TMDB/弹弹play   源站/CDN
```

客户端保存离线可读的元数据和未确认事件；Hub 保存跨端状态、映射、外部服务凭据和任务。客户端不会执行源站脚本，也不会收到 Hub 持有的上游 Cookie。

网页 JS 解析放在 Worker，使 tvOS 无需 WebKit，并统一维护解析状态。纯 HTTP/JSON/HTML 解析优先使用轻量请求，只有已验证需要浏览器的源才启动 Playwright。Hub 不以“必能通过站点挑战”为能力承诺。

<a id="history-doki-v0-4-207367d7--22-技术选择"></a>
### 2.2 技术选择

| 层 | 方案 | 约束 |
|---|---|---|
| 客户端 | SwiftUI、多 app target、共享 Swift Packages | Swift 严格并发检查；平台导航和系统播放器容器分开 |
| 播放 | AVPlayer + AVKit | 当前仅 tvOS AVPlayerViewController；其他平台播放器宿主后置 |
| 弹幕 | DokiDanmaku + 平台绘制宿主 | 媒体时钟、时间索引、有限轨道与复用图层；不挤占原生字幕 |
| 本地状态 | SwiftData + 图片磁盘缓存 | 未确认操作与可丢弃图片分开；tvOS 存储不可作为唯一副本 |
| API | TypeScript、Fastify、Zod | 同一份 schema 生成 OpenAPI；客户端用契约样本校验 |
| 数据库 | Postgres | 持久任务、进度、映射、同步游标与 outbox 的权威存储 |
| 后台任务 | Redis + BullMQ | 搜索、解析、预热；关键写回仍由持久 outbox 驱动 |
| 解析 | HTTP client + HTML parser；按需 Playwright | 每 provider 限并发和请求频率，浏览器隔离 |
| 媒体 | 流式 relay；按需 ffprobe/ffmpeg | 参数数组调用、超时及资源配额；只在确有必要时重封装 |
| 部署 | Docker Compose + Caddy | API、Worker 共用代码库，按进程职责部署 |

Node 选择实施时仍受支持的 LTS；Node、Playwright 浏览器、ffmpeg、数据库镜像固定版本或 digest 并记录。首版保持模块化单体，不拆微服务，不再增加 QuickJS 和第二套 provider 运行时。

<a id="history-doki-v0-4-207367d7--23-目录"></a>
### 2.3 目录

```text
Doki/
├─ README.md
├─ project.yml                   # XcodeGen；生成的工程不手工维护
├─ App/{tvOS,Shared}/             # 当前只创建 tvOS app
├─ Packages/
│  ├─ DokiCore/                  # 领域模型、API、本地状态、同步
│  ├─ DokiPlayback/              # 播放状态、平台适配、诊断
│  ├─ DokiUI/                    # 语义颜色、原生组件与状态视图
│  └─ DokiDanmaku/               # 弹幕模型、调度与平台绘制适配
├─ Server/
│  ├─ src/{api,domain,providers,media,jobs,integrations,db}/
│  ├─ test/fixtures/
│  └─ deploy/
└─ docs/
```

以上是目标工程目录；当前已建立 App/tvOS、Packages 与 Server，实际覆盖范围见 CURRENT_STATE，未列能力仍不表示已实现。

<a id="history-doki-v0-4-207367d7--3-领域模型稳定资源与临时播放分开"></a>
## 3. 领域模型：稳定资源与临时播放分开

<a id="history-doki-v0-4-207367d7--31-核心实体"></a>
### 3.1 核心实体

| 实体 | 主键 / 关键字段 | 含义 |
|---|---|---|
| Subject | `bgmSubjectId` | Bangumi 条目，含类型、名称、别名、日期等 |
| Episode | `bgmEpisodeId`、`subjectId`、`kind`、`sort` | 章节身份使用 ID；显示集号不作为唯一键 |
| Provider | `providerId`、`implementationVersion` | 已接入的源及其能力、访问政策 |
| SourceSubject | `providerId + sourceSubjectKey` | 源站条目页，保存稳定定位信息 |
| SourceEpisode | `providerId + mediaId`、`sourceSubjectKey`、`channel` | 源站单集资源或线路；不以临时 CDN URL 作 ID |
| ResolvedAsset | `assetId`、`mediaId`、`expiresAt`、`networkBinding` | 某次解析结果，包含服务端请求上下文 |
| PlaybackSession | `sessionId`、`userId`、`deviceId`、`episodeId` | 本次观看，关联候选、切源、检查点与诊断 |

`SourceEpisode` 保存结构化季/集线索、原始标题、页面定位与解析器版本。带签名 URL、Cookie、UA 等放入短期 ResolvedAsset，默认不在客户端 API 或日志中暴露。

首版只播放已明确映射的单集 HLS/MP4。多集合集需要文件内条目或时间范围，单靠 `[1,12]` 不能定位第三集，因此暂不支持合集自动播放。

<a id="history-doki-v0-4-207367d7--32-provider-契约"></a>
### 3.2 Provider 契约

```ts
interface MediaProvider {
  search(query: SubjectQuery, ctx: RequestContext): Promise<SourceSubject[]>;
  listEpisodes(subject: SourceSubject, ctx: RequestContext): Promise<SourceEpisode[]>;
  resolve(episode: SourceEpisode, ctx: ResolveContext): Promise<ResolvedAsset>;
}

interface SubjectQuery {
  bgmSubjectId: number;
  titles: string[];
  mediaKind: 'series' | 'movie' | 'special';
  year?: number;
  seasonHint?: number;
}

interface ResolvedAsset {
  assetId: string;
  mediaId: string;
  upstreamUrl: string;                 // 仅 Hub 内部
  requestContextRef?: string;           // Cookie/header 的隔离存储引用
  expiresAt?: string;                  // 未知表示需要保守复验，不表示永不过期
  networkBinding: 'none' | 'hubEgress' | 'unknown';
  deliveryOptions: Array<'direct' | 'relay' | 'remux'>;
}
```

按条目搜索与列出整季，按需解析当前集。浏览与自动匹配共用相同接口，手动路径始终存在。缓存只避免重复发现资源；真正的起播时间还取决于解析、过期复验、首个分片和解码。

参考 Animeko 的条目级查询和稳定资源身份，内部仍使用上述统一契约。首版增加 animeko-source 订阅适配器，把选定在线规则转换为内部 provider；其他订阅格式后续扩展。未通过格式语义、规则回放和真实播放测试的条目不能标为可用。

<a id="history-doki-v0-4-207367d7--33-指定在线订阅的适配"></a>
### 3.3 指定在线订阅的适配

首选输入：[MajoSissi/animeko-source 的 online.json](https://github.com/MajoSissi/animeko-source/blob/main/dist/online.json)。仅读取在线订阅，不读取 `all.json` 和 `bt.json`。

2026-10-29 核对的快照含 63 条规则，均为 `factoryId=web-selector`、`version=2`；入口为 `exportedMediaSourceDataList.mediaSources`，规则未提供源 `id`。这表示配置存在，不表示 63 个站点均可播放。

- 实现结构解码、默认值和明确的兼容性诊断；不支持的格式保留为 disabled，并显示原因。
- 根据真实配置实现搜索模板、CSS/JSONPath、线路/集号、嵌套播放页面、视频 URL 匹配、Cookie/Referer/UA、节流和线路排序；正则与选择器按上游语义逐项回放。
- 为无上游 ID 的条目维护内部稳定身份注册表；规则内容变动不直接改变源身份，名称或域名变化不能按数组下标误绑定。
- 初次固定快照和摘要，默认只启用少量待测候选。更新先比较差异和访问域名，规则改动通过验证后再生效；保留可回滚快照，不覆盖手动偏好。
- 适配器在 Hub/Worker 执行，浏览器和媒体请求仍受 §8 出站政策约束；客户端只拿到内部资源和播放会话。

详细字段、快照版本及验收步骤见[接入说明](HISTORY.md#history-document-20e3f645)。

<a id="history-doki-v0-4-207367d7--34-缓存与任务"></a>
### 3.4 缓存与任务

| 内容 | 初始策略 | 失效条件 |
|---|---|---|
| 条目级源搜索 | 完结条目 6h；连载条目 30min | 用户刷新、provider 升级、负结果到期 |
| 已找到的线路/剧集页 | 独立于播放地址缓存 | 原页面变更、解析失败、人工修正 |
| ResolvedAsset | 尊重已知有效期并留安全余量；未知有效期短缓存 | 403/410、上下文或出口变化、显式刷新 |
| 下一集预解析 | 接近当前集结束时最多预热一集 | 离开播放、切换条目、队列拥堵时取消 |

同一用户、provider、资源、上下文的并发解析合并；失败只使受影响层失效。用户点击播放优先于搜索预热和图片增强，不把交互任务投到低优先级队列。

<a id="history-doki-v0-4-207367d7--4-条目与章节对齐"></a>
## 4. 条目与章节对齐

<a id="history-doki-v0-4-207367d7--41-三种映射分别维护"></a>
### 4.1 三种映射分别维护

1. **元数据映射**：Bangumi 条目/章节 ↔ TMDB TV season/episode 或 movie。
2. **播放映射**：Bangumi 章节 ↔ 某 provider 的 SourceEpisode。
3. **弹幕映射**：Bangumi 章节 ↔ 弹弹play弹幕库；时间偏移按资源剪辑版本保存。

三者独立：TMDB 匹配失败只影响图片，不阻止手动选源和播放；换播放源不会改变 Bangumi 章节身份。

<a id="history-doki-v0-4-207367d7--42-显式映射与修订"></a>
### 4.2 显式映射与修订

| 表 | 必要字段 / 约束 |
|---|---|
| external_binding | `id, subjectId, provider, mediaType, externalId, season?, provenance, confidence, verified, revision`；同一条目允许多个外部绑定 |
| episode_external_mapping | `id, bgmEpisodeId, bindingId, externalEpisodeId?, season?, episode?, revision`；显式表达跨季和 SP |
| subject_source_binding | `id, userId, subjectId, providerId, sourceSubjectKey, verified, revision` |
| episode_source_mapping | `id, userId, bgmEpisodeId, sourceEpisodeId, confidence, verified, revision`；同集允许多线路 |

修订保存生成方式、算法/解析器版本、操作者和原值。人工确认结果不能被后台自动任务覆盖；原资源失效时提示重新选择。映射到其他 Bangumi 章节属于修正身份，不能静默搬运已有观看记录。

<a id="history-doki-v0-4-207367d7--43-匹配策略"></a>
### 4.3 匹配策略

- 保留原始标题；归一化处理空格、全半角、可比较的繁简形式，同时把季、期、年份和 SP 标记提取为独立线索。
- 明确冲突的季度、作品形态作为拒绝条件，不靠标题高分抵消。
- TMDB 分开查询 TV/movie；`/find` 仅在已有外部 ID 时使用，不把其命中率当作标题搜索能力。
- 集号优先显式季集，其次明确集数文字；列表顺序只能作为低置信度建议。
- 不以一个拍定的加权分数直接开启全量自动绑定。先积累标注样本，再确定自动接受阈值；未达到阈值就让用户确认。
- 手动修正入口位于选集和源选择页面，Apple TV 可仅用遥控器完成。

初始样本至少覆盖 30 个条目，包括续作、分割放送、24 集跨季、SP/OVA、剧场版、不同译名。分别记录候选覆盖率、自动接受率和被接受结果的正确率，避免用“85% 对齐率”混合不同问题。

<a id="history-doki-v0-4-207367d7--5-播放闭环"></a>
## 5. 播放闭环

<a id="history-doki-v0-4-207367d7--51-创建播放会话"></a>
### 5.1 创建播放会话

```text
点击某一集
  → POST /v1/playback/sessions（episodeId、deviceId、可选手动源、expectedResumeRevision）
  → 校验配对、章节身份、映射与续播版本
  → 命中有效解析结果：201 + PlaybackPlan
  → 需要解析：202 + sessionId + statusUrl + retryAfterMs
  → 客户端前台轮询会话；取消或离开后停止轮询
  → Worker 完成后 ready；失败返回可解释错误及手动选择入口
```

创建接口要求 `Idempotency-Key`，网络重试不能产生重复会话。会话是单集、单设备的观看实例，切下一集创建新会话；同一会话内切源不改变 Bangumi 章节。首版用有上限的轮询，暂不引入 SSE；服务端任务超时后必须结束状态。

<a id="history-doki-v0-4-207367d7--52-客户端播放计划"></a>
### 5.2 客户端播放计划

```json
{
  "sessionId": "ps_example",
  "episodeId": 1024,
  "status": "ready",
  "resumeAtSeconds": 312.5,
  "resumeRevision": 18,
  "writeEpoch": 7,
  "source": {
    "sourceId": "se_example",
    "mode": "relay",
    "url": "https://hub.example.com/s/ps_example/manifest?exp=...&sig=...",
    "expiresAt": "2026-10-29T16:00:00Z"
  },
  "tracks": { "subtitleLanguages": ["zh-Hans"], "hasAlternateAudio": false },
  "capabilities": { "canSeek": true, "canAutoFailover": false }
}
```

返回当前选中的播放入口和可用能力，候选列表单独查询。计划声明与实际探测一致，不伪造画质、HDR、音轨或跨源时间轴兼容性。

<a id="history-doki-v0-4-207367d7--53-播放状态与失败处理"></a>
### 5.3 播放状态与失败处理

```text
idle → locating → resolving → preparing → playing
                                 │          ├→ paused / seeking / buffering
                                 │          └→ ended
                                 └────────────→ recovering → preparing / failed
任一非结束状态 → cancelled（取消待办工作并清理 observer）
```

- `readyToPlay`、实际显示首帧与持续播放分别观测；首帧计时从点击开始，而不是从拿到 URL 开始。
- 先等待 item 可用、执行并等待 seek 完成，再播放；seek 位置限制在有效时长内。
- 所有换源、换集和关闭动作取消旧异步任务，旧回调携带 session/generation，避免恢复已经离开的播放器。
- 区分解析超时、鉴权失效、首帧缓慢和播放中卡顿。初始交互解析预算 15s、已取得资源后的首帧观察预算 8s，均为可调整默认值；不采用固定 2.5s 一律判死。
- 明确过期优先重新解析当前资源一次；其次尝试备选，自动恢复最多两次。用户手动取消立即停止。
- 只有已验证同一剪辑版本或时间轴偏移时才自动保留位置切源。不同片头、删减或合辑资源要求确认，从最近检查点附近恢复；不承诺无感切换。
- 暂停、seek 完成、退出及播放结束即时记录本地检查点；播放中每 5s 更新，正常每 15s 批量上报。系统强杀前的最后几秒允许丢失，已确认事件不可丢失。

<a id="history-doki-v0-4-207367d7--54-direct--relay--remux"></a>
### 5.4 direct / relay / remux

| 模式 | 使用条件 | 失败后的处理 |
|---|---|---|
| direct | 无私有 header 依赖、编码可用；客户端所在网络已实际验证 | 出口绑定未知时先验证；403 等失败后经 Hub 重新判断 relay |
| relay | 需要源站请求上下文、上游 IP 绑定 Hub，或必须改写 HLS | Hub 保留上游上下文，客户端只持会话入口 |
| remux | 原编码可解码、封装需转换，且 seek/音轨/字幕路径已验证 | 条件不满足则返回不支持或换源 |

服务器探测成功不等于外网客户端可 direct。初次接入默认保守选择 relay；客户端成功样本再建立按网络环境区分的 direct 能力缓存。

重封装不改变视频/音频编码，无法修复不支持的 codec。AC-3 本身属于 Apple HLS 支持的多声道编码，不能只因出现 AC-3 就判定不兼容。具体按设备、编码 profile、容器和音轨组合实测。[参考 S4]

remux 为可选能力：PLAY-001 若 direct/relay 足以支撑目标源，不实现它。若确需启用，必须验证首播、任意位置 seek、断点恢复、取消清理和磁盘上限；简单追加 EVENT 分片的命令不能直接当作完整 VOD 方案。

<a id="history-doki-v0-4-207367d7--55-hls-relay-的最低契约"></a>
### 5.5 HLS relay 的最低契约

使用能解析 HLS 语义的处理方式，不能只用正则替换 `.ts` 后缀：

- 覆盖多码率与媒体 playlist、音轨/字幕 rendition、I-frame、KEY、MAP、相对 URI 与 query；保留源站签名参数。
- 正确处理 byte range、客户端 Range/If-Range、206/416、Content-Range、HEAD 和取消传播。
- 所有外部资源（含 key、字幕、重定向后的地址）走同一 provider 访问政策。
- 不支持的 LL-HLS、DRM 或特殊标签需明确拒绝或换源，不能静默产出损坏列表。
- 客户端只用服务端登记的 opaque resourceId；请求参数不能传任意上游 URL，也不能拼接任意相对路径。
- 签名覆盖 `sessionId + resourceId + exp + methodScope + tokenVersion`，验证会话所有者、授权设备/播放接收方及撤销状态。媒体 GET/HEAD 不同于管理 API 鉴权。
- URL 有效期、活动会话续期和已发出子资源 URL 的宽限期共同管理；正常完整一集和暂停恢复不能因固定短 TTL 中途失败。
- 播放接收方（如 AirPlay 设备）可能无法访问家庭域名；只能在接收方可达且权限成立时承诺 AirPlay。签名不能硬绑定手机源 IP。
- 流式转发、背压、断连取消、每源隔离连接池；初始限制 2 个活动播放会话，分片并发通过真机测量调整，不能按全部 HTTP 请求统一卡死。

<a id="history-doki-v0-4-207367d7--56-字幕与系统能力"></a>
### 5.6 字幕与系统能力

原生字幕优先：将 VTT 合入 HLS subtitle rendition，使用系统字幕和音轨选择。SRT 可转换为 UTF-8 VTT；ASS 后续仅转换对白，丢失排版/特效必须明确标注。暂不使用自绘 overlay 承担核心字幕。

| 平台 | 首版容器与操作 | 需要验证的能力 |
|---|---|---|
| Apple TV | AVPlayerViewController、系统传输条、遥控器 | 焦点恢复、字幕、seek、PiP、内容匹配配置 |

tvOS 支持系统画中画，不能写为“不支持”；具体启动、恢复和前后台行为仍需真机验收。[参考 S3]

<a id="history-doki-v0-4-207367d7--57-弹弹play弹幕"></a>
### 5.7 弹弹play弹幕

弹幕作为播放旁路进入首版，技术细节以 [DANDANPLAY](HISTORY.md#history-dandanplay-28293843) 为准。由 Hub 保存 Doki 自己的应用凭据并按需取数/缓存，客户端在视频可见区域按 AVPlayer 媒体时间绘制；弹幕失败不延迟或中断视频。

先用上游 Bangumi 条目映射取得候选，再校验章节；缺失/错误时可手动搜索和修正。弹幕库编号与 Bangumi 章节编号分开，Hub JSON 用字符串处理弹幕 int64 ID。上游官方协议、应用认证、额度及 302 返回已核对，真实凭据和 TV 渲染尚未验证。[参考 S9]

首版支持滚动/顶部/底部弹幕、开关、密度、字号、透明度、区域和偏移；发送后置。pause/seek/倍速/切源/切集/后台恢复都需重新按媒体时钟定位。PiP/AirPlay 保留原生视频和字幕路径，不承诺携带自绘弹幕，不建设烧录服务。

<a id="history-doki-v0-4-207367d7--6-观看状态与同步"></a>
## 6. 观看状态与同步

<a id="history-doki-v0-4-207367d7--61-权威与字段"></a>
### 6.1 权威与字段

| 状态 | 权威 | 说明 |
|---|---|---|
| 本机正在播放的位置 | 当前 AVPlayer + 本地持久检查点 | 网络不可用时仍即时更新 |
| 跨端续播位置 | Hub 接受的最新有效会话事件 | 按会话和版本裁决，不取最大 position |
| 最远观看位置 | Hub 按剪辑版本累计的 `furthestPosition` | 仅用于辅助统计，不用于强制 seek |
| 已看状态 | Hub 的有版本意图 + Bangumi 同步快照 | 区分本地待确认、上游已确认和冲突 |
| 收藏、评分、评论 | Bangumi 确认值 + Doki 待提交意图 | 读缓存可过期，UI 标出待同步 |

续播位置按 `(userId, bgmEpisodeId)` 保存当前会话、资源时间轴身份和 revision。不同源存在时间轴差异时记录源位置和经过验证的偏移，不能把任意源的秒数当作统一时间。

<a id="history-doki-v0-4-207367d7--62-事件模型"></a>
### 6.2 事件模型

```json
{
  "eventId": "uuid",
  "deviceId": "device_uuid",
  "sessionId": "ps_example",
  "deviceSeq": 42,
  "writeEpoch": 7,
  "baseRevision": 18,
  "episodeId": 1024,
  "kind": "seekCompleted",
  "positionSeconds": 305.5,
  "durationSeconds": 1440.0,
  "clientOccurredAt": "2026-10-29T14:00:00Z"
}
```

`eventId` 用于幂等，`deviceSeq` 在会话内递增；客户端时钟只做诊断，不作为全局排序依据。事件持久化、聚合状态变更、同步变更记录和必要 outbox 写入放在同一数据库事务中。

<a id="history-doki-v0-4-207367d7--63-冲突规则"></a>
### 6.3 冲突规则

1. 新会话取得该集的写入 epoch，并检查客户端见到的 resume revision。另一设备仍活跃或 revision 已改变时返回冲突，展示“继续这台设备 / 使用同步进度”，不能静默抢占。
2. 正常切换到另一台设备时，用户确认从同步位置继续，Hub 在事务中提升 epoch；旧设备此后只能保存自己的检查点，不能推进全局续播位置。
3. 同一有效 epoch 按 `deviceSeq` 接受新事件。旧序号或重复事件不再改变状态；seek 回退合法，即使位置变小也更新续播。
4. 离线产生的旧 epoch 事件重连后可保存为设备检查点，但不覆盖较新的全局会话。离线新会话先是本地 provisional 会话，重连时携带原 revision，冲突就让用户选择。
5. 手动重看、取消已看、重置进度提升对应状态版本，并使旧自动完成事件失效；旧设备重试不能把取消操作改回已看。
6. 同源重新播放会话可以继承检查点；换源只有时间轴已验证才自动继承秒数，其他情况请求确认。

首版按“单用户同一集一个有效写入会话”实现，不建设复杂的同时观看合并算法。用户仍可在旧设备播放，但界面明确其检查点当前未成为跨端续播位置。

<a id="history-doki-v0-4-207367d7--64-自动已看"></a>
### 6.4 自动已看

默认开启，可关闭。时长未知时不自动标记；用户主动操作始终优先。已确认的正常播完可触发自动已看；仅拖动到 90% 不触发。

客户端用连续播放区间合并统计有效观看覆盖，seek 跨越的区间不计入。初始自动判定要求非 seek 的自然播放达到全片 90% 之后，并且有效观看覆盖达到 80%；阈值作为产品策略单独测试。自然播放到结尾同样需要足够覆盖，避免一次跳到尾部误标。退出时丢失几个采样点不能改变明确的手动状态。

<a id="history-doki-v0-4-207367d7--65-outbox-与-bangumi-外部修改"></a>
### 6.5 Outbox 与 Bangumi 外部修改

- 写入键是 `(userId, entityType, entityId, fieldGroup)`；记录单调 `intentRevision` 和期望的最终状态，不用永久的 `user+ep+type` 去重键。
- 同一键按序执行，只允许一个在途请求。发送前重查当前意图；过期任务跳过，防止旧“已看”重试覆盖新的“未看”。
- 网络结果不明时重试设置型操作，但仍在同一键串行处理；不能让新旧 HTTP 请求并行覆盖。429 遵守 Retry-After，其他暂时错误退避并加抖动。
- 401 只触发一次串行 token 刷新再试；授权失效则暂停写回并提示重新登录，不无限重试。
- 达到失败阈值进入可恢复失败状态，保留意图和错误；用户可重试或丢弃，不能标为同步成功。
- 拉取 Bangumi 状态时，无本地待提交意图就接受上游变化；有待提交意图且与上次确认值冲突时，暂停该实体写回并提示保留哪一边。
- 外部接口未提供同等的版本条件写入保障，因此并发从 Bangumi 网站修改无法保证完全无冲突；在启动/前台恢复及写后复读时做对账，并明确该边界。
- 评分和评论仅由显式操作产生；首版不开发评论编辑。跨域镜像只用于配置允许的读取，不自动跨域重放写入或 token。

<a id="history-doki-v0-4-207367d7--66-增量同步游标"></a>
### 6.6 增量同步游标

`GET /v1/sync?cursor=...` 返回有上限的分页变更、删除 tombstone 和不透明游标。按用户隔离；初始快照与增量使用一致的水位。

不能只用并发事务里的数据库 sequence 充当“已提交先后顺序”：同一用户的状态写入通过锁定 `user_sync_clock` 行串行分配 revision，再在同一事务写入变更，避免晚提交的小序号被客户端跳过。游标过期返回 `SYNC_RESET_REQUIRED`，客户端重新取快照，但保留未确认本地事件。

<a id="history-doki-v0-4-207367d7--7-元数据登录与设备配对"></a>
## 7. 元数据、登录与设备配对

<a id="history-doki-v0-4-207367d7--71-bangumi"></a>
### 7.1 Bangumi

Hub 统一处理 OAuth 换取与刷新 token。`client_secret` 留在服务器，token 加密入库；refresh token 更新按账号串行执行并原子保存。过期时间以响应为准，提前刷新；不把“定时刷新”作为唯一恢复机制。[参考 S1]、[参考 S2]

登录流程（TV 首版不依赖其他 Doki 客户端）：

1. TV 创建配对请求，显示 Hub 网页 QR/URL 与短码；领取秘密只保留在电视端。
2. 用户用普通手机或电脑浏览器打开 Hub；首次 owner 登记使用服务器本地生成的 setup secret，后续用 owner 会话批准配对。
3. TV 用自身高熵秘密领取设备 token。浏览器短码只用于定位待批准设备，不能独立授予权限。
4. owner 浏览器通过 Hub 页面启动 Bangumi OAuth transaction，绑定 state、账号和发起配对/设备上下文。
5. Bangumi 通过用户浏览器回调 Hub HTTPS 地址；Hub 验证 transaction 后换取并加密保存 token。浏览器显示成功，TV 轮询取得授权状态。
6. 回调 URL 不放长期设备 token，TV 不需要 WebKit、ASWebAuthenticationSession 或手机 App。完整授权/配对接口仍可供后续客户端复用。

回调可达性、Bangumi 应用注册地址、浏览器 owner 会话与电视配对状态属于 ENV-001/AUTH-001 实测项。Hub 失联时保留缓存和待确认操作，明确提示授权尚未完成。

已核对的写入契约：

```http
PUT /v0/users/-/collections/-/episodes/{episode_id}
Content-Type: application/json

{"type": 2}
```

```http
PATCH /v0/users/-/collections/{subject_id}/episodes
Content-Type: application/json

{"episode_id": [1, 2, 8], "type": 2}
```

批量接口的 `episode_id` 是数组，不是 `{episodeId: type}` 映射。收藏字段和章节状态枚举都从上游 OpenAPI 校验，不把内部枚举序号直接透传。[参考 S1]

<a id="history-doki-v0-4-207367d7--72-元数据可用性"></a>
### 7.2 元数据可用性

| 内容 | 初始 TTL | 失败行为 |
|---|---|---|
| Bangumi 条目 | 7d | 展示旧值并后台重验证 |
| 章节 | 连载 6h / 完结 1d | 保留已有列表，支持显式刷新 |
| 日历 | 6h | 展示缓存日期，避免伪装为实时 |
| 用户收藏 | 5min | 保留已确认值和待提交意图 |
| 搜索 | 5min；负结果更短 | 明确无结果/网络失败，不能混为同一缓存 |

识别性 User-Agent，客户端请求合并，服务端初始保守限速并按实际响应调整；429/5xx 退避。缓存 raw 响应仅用于必要的元数据回放，有保留期限；不记录包含授权信息的完整响应或请求。

TMDB 图片是可选增强：匹配失败用 Bangumi 海报与纯文字标题；没有 Logo 时保留原生文字，没有横幅时用稳定底色，不对整张海报做高成本模糊。图片按展示尺寸请求，Hero 不默认下载 original。

非商业 TMDB API 使用需按官方要求署名，关于页包含批准的 TMDB 标识和指定声明；未来商业化另行核对使用许可。[参考 S5]

<a id="history-doki-v0-4-207367d7--73-hub-身份与配对"></a>
### 7.3 Hub 身份与配对

- 首次所有者通过服务器本地生成的一次性 setup secret 登记，不能采用“首个访问者自动成为管理员”。开发阶段也不把测试 token 硬编码在 App。
- Apple TV 创建短期配对请求，显示 QR 和六位确认码；普通浏览器打开 Hub 的 /pair 页面，持有 owner 权限后显示设备名称并确认。
- 六位码只定位待批准请求，不独立授予访问权限；领取 token 还需电视持有的高熵秘密。配对短期过期，限制尝试次数，批准/领取均只能执行一次。owner 浏览器首次通过服务器本地 setup secret 建立会话，恢复入口用服务器本地一次性凭据；不依赖手机 App。
- 长期设备 token 可撤销、服务端只存摘要，客户端放 Keychain；token 生命周期和续期由 Hub 管理，不能硬编码为永不过期。
- 每个设备只访问同一 Hub 用户的数据；退出 Bangumi 授权与撤销设备是两个显式动作。解绑 Bangumi 会暂停未完成回写并提示处理，不能清除失败证据。

<a id="history-doki-v0-4-207367d7--8-网络部署与安全边界"></a>
## 8. 网络、部署与安全边界

<a id="history-doki-v0-4-207367d7--81-家庭访问"></a>
### 8.1 家庭访问

首版保留家庭 Hub，不新增 VPS 媒体中转。当前验收 TV 与辅助浏览器在 LAN 的访问；若已有 WireGuard，可用于管理访问，但外出客户端/VPN 体验不作为 TV 首版门槛。Hub API/媒体端口只允许配置的 LAN/VPN 访问。WireGuard 自身 UDP 入口可能需要公网或路由器端口映射，因此不宣称“整套系统没有公网端口”。

推荐使用自有域名和 DNS-01 签发受信任证书；LAN 与 VPN DNS 将同一 Hub 域名解析到各自可达地址。DNS、LAN 路由、IPv6 和证书续期列入部署验收；VPN 若启用，再验证回程路由和重叠网段。不要把仅 VPN 可达的 `10.x` 地址直接当作 Apple TV 的唯一地址。

只将实际家庭/VPN 子网加入 AllowedIPs；不在模板中假定所有家庭都用同一个 `192.168.1.0/24`。DNS-01 需要相应 Caddy DNS provider 模块；采用固定构建和最小权限 DNS 凭据。Caddy 内置 CA 是开发备选，TV 与辅助浏览器的信任部署验证后才可使用。

Docker 端口仅绑定需要的主机地址，并验证 IPv4/IPv6 和 Docker 防火墙行为；数据库、Redis、Worker 不发布到主机公网端口。Caddy 负责 TLS 和反向代理，API 自己执行管理接口限流，不假定标准 Caddy 自带 rate-limit 指令。

<a id="history-doki-v0-4-207367d7--82-provider-的出站控制"></a>
### 8.2 Provider 的出站控制

源站与订阅都按不可信输入处理。它们可能要求 Hub 访问任意 URL，而 Hub 位于家庭内网：

- 网络出口集中执行策略，对 HTTP、浏览器导航及子资源、WebSocket、媒体分片/密钥、图片、ffmpeg 请求一致生效。
- 默认只允许 HTTP(S) 与已批准域名/端口，阻止 loopback、私网、链路本地、云元数据及相关 IPv6/映射地址；每次 DNS 解析、连接和重定向后重新检查，防止重绑定和绕过。
- 使用强制出站代理/网络隔离约束浏览器与 ffmpeg；不能只检查最初传入的页面 URL。Worker 本身需要的 PG/Redis 访问和不可信浏览器网络分开。
- 自有库后续采用单独的地址、路径和凭据授权，只能访问明确批准的目标，不放开整个 LAN。
- Cookie/Authorization 只送往其允许的 origin，跨域重定向或 CDN 跳转不能盲目复制全部请求头。
- 禁止 `file:` 等本地协议、任意文件路径和 shell 字符串调用；执行子进程用固定程序和参数数组，并限制协议、运行时间、并发、CPU、内存和输出尺寸。
- Worker 以非 root 身份运行、无 Docker socket、只读基础文件系统，临时目录定额；只有明确需要的共享目录可写。

<a id="history-doki-v0-4-207367d7--83-数据与运维"></a>
### 8.3 数据与运维

Bangumi token、provider 凭据与流签名密钥分离管理。数据库备份配合密钥恢复方案；加密数据与其唯一解密密钥不能只存于同一份备份。日志脱敏 Cookie、Authorization、OAuth code 和带签名 query。

Postgres 为权威状态，Redis 丢失后可从持久任务和过期会话重建，不丢已确认进度与 outbox。API readiness 检查迁移和依赖；Worker 有心跳与超时任务回收。升级执行受控迁移，保留上一镜像与升级前备份，定期实际恢复一份备份验证。

<a id="history-doki-v0-4-207367d7--9-api-与存储契约"></a>
## 9. API 与存储契约

<a id="history-doki-v0-4-207367d7--91-api"></a>
### 9.1 API

JSON 使用 camelCase；时间为 UTC ISO8601；播放位置使用秒的浮点数。统一错误体：`{code, message, retryable, requestId, details?}`。`details` 只含可安全展示的上下文。

| 方法 | 路径 | 语义 |
|---|---|---|
| GET | `/v1/bootstrap` | Hub 版本、协议版本、能力和连接状态 |
| POST | `/v1/setup/claim` | 使用一次性本地 setup secret 登记所有者 |
| POST | `/v1/devices/pairings` | 创建短期配对请求 |
| GET | `/v1/devices/pairings/{id}` | 查看当前设备凭秘密可查询的配对状态 |
| POST | `/v1/devices/pairings/{id}/approve` | 已授权设备确认配对 |
| POST | `/v1/devices/pairings/{id}/claim` | 新设备持秘密领取 token |
| DELETE | `/v1/devices/{id}` | 撤销设备及其会话 |
| POST / GET | `/v1/auth/bgm/transactions`、`/{id}` | 发起授权、查询绑定的 transaction |
| GET | `/v1/auth/bgm/callback` | OAuth HTTPS 回调；仅按一次性 transaction 处理 |
| DELETE | `/v1/auth/bgm` | 解除 Bangumi 授权并暂停写回 |
| GET | `/v1/home`、`/v1/calendar` | 带缓存版本和更新时间的内容 |
| GET | `/v1/subjects/{id}`、`/{id}/episodes` | 聚合条目与章节，支持分页 |
| POST | `/v1/search` | 元数据搜索，不自动触发所有源解析 |
| POST | `/v1/source-searches` | 创建或复用条目级源搜索任务 |
| GET | `/v1/source-searches/{id}` | 查询候选和任务结果 |
| GET | `/v1/subjects/{id}/source-candidates` | 缓存的源条目、线路与映射建议 |
| PUT | `/v1/episodes/{id}/source-mappings/{sourceEpisodeId}` | 确认或修正映射，带 expected revision |
| PUT | `/v1/subjects/{id}/external-bindings/{bindingId}` | 确认 TMDB 候选；客户端生成 bindingId，带版本 |
| POST / GET | `/v1/playback/sessions`、`/{id}` | 创建会话、查询状态/计划 |
| POST | `/v1/playback/sessions/{id}/takeover` | 确认新的写入 epoch，带 expected revision |
| POST | `/v1/playback/sessions/{id}/source` | 请求切源或重新解析 |
| DELETE | `/v1/playback/sessions/{id}` | 关闭会话与解析任务；保留观看检查点 |
| POST | `/v1/progress/events` | 批量幂等事件；逐条返回 accepted/duplicate/conflict |
| PUT | `/v1/episodes/{id}/watch-state` | 显式已看、未看或重看意图，带版本 |
| PATCH | `/v1/subjects/{id}/collection` | 收藏/评分显式变更，带版本 |
| GET | `/v1/sync?cursor=...` | 用户隔离的分页增量及 tombstone |
| GET / PUT | `/v1/episodes/{id}/danmaku/mapping` | 读取/确认有版本的弹幕库映射 |
| POST | `/v1/episodes/{id}/danmaku/searches` | 用户按需搜索弹幕候选 |
| POST | `/v1/playback/sessions/{id}/danmaku/loads` | 依据当前映射创建有界弹幕加载任务 |
| GET | `/v1/danmaku/searches/{id}`、`/v1/danmaku/loads/{id}` | 候选/内容结果；状态与规范化 DTO 见接口草案 |
| PUT | `/v1/episodes/{id}/danmaku/timing` | 按 mediaId 保存时间偏移 |
| PATCH | `/v1/preferences/danmaku` | 版本化显示偏好 |
| GET | `/v1/sync/issues` | 冲突、授权过期和失败写回 |
| POST | `/v1/sync/issues/{id}/resolve` | 选择保留状态、重试或丢弃 |
| GET / HEAD | `/s/{sessionId}/{resourceId}` | 签名媒体资源；独立流量和并发限制 |

创建/确认/切源/进度提交等可重试写请求均需幂等约束。202 返回状态 URL；409 返回最新 revision 和恢复选项；凭据不足、网络不可达、没有片源和上游暂时故障分别编码。读取接口不隐式创建 ffmpeg 或浏览器任务。

<a id="history-doki-v0-4-207367d7--92-最小持久表"></a>
### 9.2 最小持久表

| 分组 | 表与关键要求 |
|---|---|
| 身份 | `user, device, pairing, oauth_transaction, oauth_credential`；设备撤销、一次性凭证与过期索引 |
| 元数据 | `subject, episode, external_binding, episode_external_mapping`；外键与修订来源 |
| 源 | `provider, source_subject, source_episode, subject_source_binding, episode_source_mapping`；稳定复合唯一键 |
| 播放 | `playback_session, progress_event, device_checkpoint, episode_progress`；事件 UUID 唯一，session/seq 唯一 |
| 观看/收藏 | `watch_state, collection_intent, upstream_snapshot`；期望值、确认值与 revision 分开 |
| 同步 | `user_sync_clock, sync_change, outbox, sync_issue`；事务水位、tombstone、串行 intent key |
| 弹幕 | `episode_danmaku_mapping, danmaku_timing, danmaku_preferences`；库 ID、资源剪辑偏移、用户/设备偏好分开 |
| 运维 | `job, provider_health`；持久任务引用和状态，不存敏感完整 URL 到健康记录 |

ResolvedAsset 和媒体资源映射是短期状态，默认 Redis 加 TTL；会话保留稳定资源引用以便重建。原始事件和已完成 outbox 制定保留期后归档，不无限增长。

先以这些实体生成真实迁移和约束，再用事务/并发测试验证；本方案不把省略关键约束的 SQL 草图当成生产 schema。

<a id="history-doki-v0-4-207367d7--10-tv-原生界面与独立设计"></a>
## 10. TV 原生界面与独立设计

页面、组件、材质与动效细节见 [APPLE_NATIVE_UI](HISTORY.md#history-apple-native-ui-df35de7f)。当前首版只实现其中的 TV 规格；iPhone/Mac 的历史规划属于后续参考，不生成页面或 target。

Doki 围绕“继续观看 → 今日放送/可播更新 → 追番记录”组织内容。tvOS 使用左上角头像与可收起的透色磨砂侧栏，发现、追番、日历、搜索、我的/设置保持各自焦点与滚动位置；详情/选集、源管理、弹幕设置与播放由遥控器完成。首次配对和登录可由普通浏览器辅助。

优先使用系统导航、焦点、播放器与面板。自定义导航使用系统 Material，操作按钮使用平面实色和清楚的焦点状态；内容卡与正文不整片玻璃化，不重复叠加系统材质。历史概念图不作为原生材质证据。[参考 S10]

参考项目只提供内容连续性与取消/恢复机制的启发；Doki 自己设计布局、比例与时序。焦点立即反馈，背景晚到不闪空，返回恢复原条目，动画不能依赖高清图加载完成才导航。减少动态效果/透明度时仍可读。

完整页面包括发现、追番、日历、搜索、我的/设置、详情/选集、系统播放器与源/弹幕设置。先用明确自造数据实现真实可操作原型，再接实际 Hub；占位按钮或静态概念图不算页面完成。

<a id="history-doki-v0-4-207367d7--11-开发顺序与交付门槛"></a>
## 11. 开发顺序与交付门槛

可执行任务、依赖、状态与证据要求以 [ROADMAP](HISTORY.md#history-roadmap-e48e416b) 为准。v0.3 的完整工期区间在范围变化后失效；先记录工程/Hub/源的基线，再排实际交付日期。

| 阶段 | 核心任务 | 退出条件 |
|---|---|---|
| 基础与 TV 原型 | ENV-001、APP-001、HUB-001、UI-001 | tvOS 真实工程可构建，完整导航与原生玻璃/页面原型可交互；配置缺失有准确状态 |
| 单源与身份 | SRC-001、PLAY-001、AUTH-001 | 单源 TV 真机完整播放、seek/恢复；Hub 网页辅助 OAuth/配对/撤销验证 |
| 内容、同步与弹幕 | SYNC-001、META-001、DAN-001/002/003 | TV 续播/旧事件正确；完整原生浏览；Doki 凭据真实取弹幕，TV 媒体时钟与手动匹配通过 |
| 恢复与交付 | SRC-002、OPS-001、QA-001 | 第二源恢复、订阅更新、部署/备份恢复，TV 浅深色/录屏/真实安装验收 |

UI 与弹幕渲染 fixture 可独立准备，不等待全部真实凭据。单源真机播放仍是批量扩源前门槛。缺少某平台真机时如实记录模拟器结果，真实设备验收保持未完成。

第一批已执行 ENV-001/APP-001/HUB-001 与 UI-001；随后做了 SRC-001/PLAY-001 的单源技术验证，但真实源内容安全未通过。结果见 CURRENT_STATE 与 WORK_LOG。

<a id="history-doki-v0-4-207367d7--12-验证与观测"></a>
## 12. 验证与观测

<a id="history-doki-v0-4-207367d7--121-测试分层"></a>
### 12.1 测试分层

| 层级 | 必测内容 |
|---|---|
| 领域与事务 | 事件去重/乱序、epoch 抢占、主动回退、重看重置、旧自动已看、outbox 串行、并发提交水位与游标分页 |
| 上游契约 | Bangumi 单集/批量请求体、OAuth 错误恢复、TMDB TV/movie、分页与缺字段 |
| Provider 回放 | 指定订阅的解码、无 ID 身份保持、选择器/正则语义、更新回滚；脱敏 HTML/JSON、线路变化、缺集、不同季度和解析过期 |
| 媒体协议 | 多码率、独立音轨/VTT、AES-128 KEY、MAP、相对 URI/query、Range、重定向、取消、撤销和过期 |
| 安全边界 | 私网/IPv6/重绑定/重定向、浏览器子资源、跨域凭据、未知 resourceId、配对暴力尝试与重放 |
| TV 交互 | 播放/seek/退出/续播、选源修正、同步问题处理、浅深色、长标题与缺图 |
| 弹幕 | int64、签名/302/额度、章节映射、时间偏移、暂停/seek/倍速/切集、密集渲染与字幕保留 |
| tvOS 专项 | 300 张卡片、长按方向键、跨行、从详情/播放器返回、图片晚到、失焦恢复；原生转场中断、标题连续性、返回焦点不跳动 |
| 部署恢复 | Redis 丢失、Worker 超时重启、数据库恢复、证书续期、设备撤销、LAN/VPN 切换 |

Fixture 测试验证已录制协议，不证明源站当前可用；另做少量真实源验收并标注时间、设备和网络，外部站点不稳定不作为普通单元测试的随机失败源。

<a id="history-doki-v0-4-207367d7--122-tv-首版验收矩阵"></a>
### 12.2 TV 首版验收矩阵

| 场景 | Apple TV / Hub 要求 |
|---|---|
| 起播、seek、暂停恢复、结束 | TV 实际设备验证，未具备真机时只记录模拟器阶段 |
| 正常退出/重开续播、主动回看 | TV + Hub 验证，旧事件用领域/协议 fixture 补充 |
| 手动选源、章节修正和失败恢复 | 遥控器可完成 |
| 字幕/音轨、PiP 和系统播放模式 | 支持的 TV 能力验证，不要求其他客户端 |
| Hub 配对/Bangumi 登录 | TV + 普通手机/电脑浏览器；不开发 Doki 手机/Mac App |
| Hub 断开、凭据过期、缺图 | TV 页面与恢复入口可用 |
| 弹幕匹配、偏移、媒体时钟和失败恢复 | TV 绘制与遥控器设置通过；弹幕失败不阻塞视频 |
| LAN/TLS/真实安装 | TV 与 Hub 路径；外出手机 VPN 不是首版门槛 |

<a id="history-doki-v0-4-207367d7--123-性能目标与统计口径"></a>
### 12.3 性能目标与统计口径

以下为初始目标，须记录基线和设备，PLAY-001/QA-001 后据实修订。单一最快样本不代表达标。

| 指标 | 初始目标 / 口径 |
|---|---|
| 缓存首页可交互 | 目标约 1.5s 内；不等待图片或 TMDB 成功 |
| 有效解析结果命中的首帧 | 目标 p50 ≤ 3s、p95 ≤ 8s；从点击到实际出画 |
| 冷搜索/浏览器解析首帧 | 单独统计，不与缓存命中混算；15s 解析预算后提供恢复操作 |
| 播放可靠性 | 记录完整集播放次数、卡顿时长、失败原因和恢复结果；首批小样本不宣称失败率 <5% |
| 货架交互 | 目标流畅 60fps；记录实际掉帧、输入延迟和峰值内存 |
| 弹幕渲染 | 同时记录视频帧率、弹幕数量、渲染成本和降密度行为；不以静态字幕图代替弹幕压力测试 |
| 媒体带宽 | 在已测上行扣除其他流量和协议余量后限并发；4K 仅在实测资源与设备允许时开放 |

日志统一携带 request/session/provider/resource/episode ID，阶段计时区分源搜索、解析、首个媒体响应、解码出画和恢复；不在日志里打印可复用的流链接或凭据。

<a id="history-doki-v0-4-207367d7--13-分发与参考项目"></a>
## 13. 分发与参考项目

首版按个人使用设计，先跑通 TV 安装、重签与更新。具体 profile 和有效期以实际账号与签名结果为准；不把固定“7 天/1 年”当作所有渠道通用规则。

TestFlight 同样受 App Review Guidelines 约束，不作为绕过审核的自用通道。未来公开分发时再确认内容授权、第三方服务条款、隐私说明和后端审核可达性；“用户自填源”也不是自动通过审核的保证。[参考 S6]

Provider 抽象从第一天存在，但首版不维护两套产品和两套 build configuration。未来公开版可通过明确的 capability 配置和内容政策限制 provider，而不是预先开发一套没有验证需求的发布分支。

Animeko 与 izuko-tv 用于理解条目级查询、稳定资源身份、手动浏览和 TV 交互。保留参考出处；引入代码、订阅、素材或依赖前逐项核对对应版本和文件的许可证，记录使用方式与义务。首版独立实现，不把“改写变量名”视为规避许可证的方法，也不把“AGPL 一行都不能用”或“布局数值全部可自由复制”当作法律结论。[参考 S7]

参考分工明确为：izuko-tv 提供交互机制的研究样本，Animeko 提供源执行与资源身份语义参考，MajoSissi/animeko-source 提供首选在线规则集合。Doki 的设计目标来自 Apple 原生规范和自己的观看流程，不以复刻任一库为目标。后者是第三方规则聚合库，本次根目录未见 LICENSE，不能把其他参考项目的 AGPL 自动套用到它；公开打包/再分发前记录具体规则来源和授权情况。当前继续推进本地格式适配与验证设计。[参考 S8]

<a id="history-doki-v0-4-207367d7--14-从历史方案到-v04-的主要变更"></a>
## 14. 从历史方案到 v0.4 的主要变更

| 原方向 | v0.4 决策 |
|---|---|
| 首页与元数据完成后才验证播放 | 基础工程与原型之后先通过 PLAY-001 真机播放、seek 与恢复，再批量扩源 |
| 首版包含离线、ASS、自绘字幕、双轨发布 | 在线播放、续播、同步与只读弹幕；离线/ASS/多轨发布后置 |
| 资源身份和临时播放 URL 混合 | SourceEpisode / ResolvedAsset / PlaybackSession 分层 |
| 单个 season/offset/rule 表达全部映射 | 显式章节映射、多绑定、修订与人工确认优先 |
| 按最大 position 合并进度 | 有版本的会话事件、写入 epoch、检查点和冲突处理 |
| user+ep+type 作为长期写回去重键 | 有版本的最终意图、按实体串行 outbox |
| 2.5s 固定换源、跨源无感恢复 | 分阶段预算，有限恢复，时间轴兼容后才能自动继承位置 |
| AC-3 视为统一不兼容、remux 当作万能兜底 | 按实际 codec/container/device 探测；重封装不改编码 |
| tvOS 不支持 PiP、TestFlight 可作自用退路 | 修正平台能力和分发约束 |
| 订阅文件直接兼容、增加 QuickJS | 首版适配指定 online.json 的可验证规则，使用统一 provider 契约；不支持的格式明确禁用 |
| 原样参考页面/动画、固定倍数照搬 TV 尺寸 | Doki 独立 Apple 原生设计，克制的系统材质；布局与框架选择由真机结果决定 |
| 不做弹幕 | 弹弹play观看弹幕纳入首版；发送后置，视频播放不依赖弹幕成功 |
| 单份方案承担全部交接 | AGENTS、设计规范、接入、决策、任务、契约、配置、状态与验收共同维护 |
| 内网可省去主要鉴权防护 | 保留设备权限、撤销、媒体签名和不可信源出站隔离 |

<a id="history-doki-v0-4-207367d7--附录参考与证据边界"></a>
## 附录：参考与证据边界

查阅日期：2026-10-29。接口与平台文档用于约束设计；源站、账号授权、家庭网络、完整 TV 行为仍需按里程碑实测。

- **S1**：[Bangumi OpenAPI dist.json](https://bangumi.github.io/api/dist.json)，本次读取的 schema 版本为 `2026-07-24`；实施时锁定契约样本并复核。
- **S2**：[Bangumi OAuth 文档](https://github.com/bangumi/api/blob/master/docs-raw/How-to-Auth.md)，授权 code、token 换取与刷新流程。
- **S3**：[Apple：tvOS 画中画](https://developer.apple.com/documentation/avkit/adopting-picture-in-picture-playback-in-tvos)；本机 tvOS 27.0 SDK 的 AVPlayerViewController.h 也声明 `allowsPictureInPicturePlayback` 从 tvOS 14 可用。
- **S4**：[Apple HLS Authoring Specification](https://developer.apple.com/streaming/hls-authoring-specification-for-apple-devices.html)，编码、容器、音轨、字幕与传输约束。
- **S5**：[TMDB FAQ](https://developer.themoviedb.org/docs/faq)，非商业使用、商业许可与署名要求。
- **S6**：[App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)，重点核对 §2.2、§5.2.2、§5.2.3。
- **S7**：[Animeko MediaSource](https://github.com/open-ani/animeko/blob/main/docs/contributing/code/media/media-source.md)、[izuko-tv](https://github.com/GrahamZen/izuko-tv)、[animeko-subs](https://github.com/creamycake-anime/animeko-subs)，作为架构与兼容性调查对象，不表示已有代码复用或订阅兼容。
- **S8**：[MajoSissi/animeko-source](https://github.com/MajoSissi/animeko-source)，用户指定的在线订阅集合；当次版本、字段和已读源码清单见[参考实现与数据源接入](HISTORY.md#history-document-20e3f645)。

- **S9**：[弹弹play开放网络](https://doc.dandanplay.com/open/)、[Swagger](https://api.dandanplay.net/swagger/v2/swagger.json)，接入事实与具体设计见 [DANDANPLAY](HISTORY.md#history-dandanplay-28293843)。
- **S10**：[Apple Materials](https://developer.apple.com/design/human-interface-guidelines/materials)、[Applying Liquid Glass](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)，原生材质与自定义控件设计依据。

[参考 S1]: https://bangumi.github.io/api/dist.json
[参考 S2]: https://github.com/bangumi/api/blob/master/docs-raw/How-to-Auth.md
[参考 S3]: https://developer.apple.com/documentation/avkit/adopting-picture-in-picture-playback-in-tvos
[参考 S4]: https://developer.apple.com/streaming/hls-authoring-specification-for-apple-devices.html
[参考 S5]: https://developer.themoviedb.org/docs/faq
[参考 S6]: https://developer.apple.com/app-store/review/guidelines/
[参考 S7]: https://github.com/open-ani/animeko/blob/main/docs/contributing/code/media/media-source.md
[参考 S8]: https://github.com/MajoSissi/animeko-source



[参考 S9]: https://doc.dandanplay.com/open/
[参考 S10]: https://developer.apple.com/design/human-interface-guidelines/materials

<a id="history-doki-v0-4-207367d7--2026-10-30-执行修订adr-012导航视觉已由-adr-013-取代"></a>
## 2026-10-30 执行修订（ADR-012，导航视觉已由 ADR-013 取代）

用户最新要求优先：顶部原生标签栏、移除侧栏、真实横幅铺满顶部并延伸至系统标签背后。账号优先 Hub 网页邮箱/密码/验证码登录和自动个人令牌，无需 OAuth 应用密钥；本文 §8 的 OAuth 刷新/回调作为后续可选方案。个人令牌不具 refresh token，失效需重登，本机解除不冒称上游撤销。公开图片对应表命中优先，无 token；搜索补图可选 TMDB token。弹弹play当前按用户要求暂缓，未申请审核。真实状态以 CURRENT_STATE 为准。

<a id="history-doki-v0-4-207367d7--2026-10-30-最新视觉修订adr-013"></a>
## 2026-10-30 最新视觉修订（ADR-013）

用户最新截图和明确纠正优先：不再使用顶部标签栏或自定义 Liquid Glass。左上角显示账号头像，展开为透色磨砂侧栏，白色圆角条表达焦点；移除自定义玻璃、透镜反光与大胶囊操作。保留 NavigationStack、系统焦点、搜索、AVKit 和可中断动画。发现页以 Bangumi 收藏热度轮播为首屏，继续观看在下方；热门读取失败不清空已显示目录。详情横幅仍来自独立图片增强，不能拿竖版封面冒充横幅。

<a id="history-doki-v0-4-207367d7--2026-10-30-视觉纠正adr-014"></a>
## 2026-10-30 视觉纠正（ADR-014）

用户最新三图修正 ADR-013 的视觉取值：普通背景使用蓝灰色基底和内容色扩散，导航使用通透大圆角 Material 与胶囊焦点条。普通按钮保持平面；自绘按钮不再使用会额外添加 tvOS 焦点底板的 `.plain`。这些修正不改变首版平台、数据或播放范围。


<a id="history-doki-v0-4-207367d7--2026-10-30--最新四图-ui-修订rework-006"></a>
## 2026-10-30 · 最新四图 UI 修订（REWORK-006）

当前背景始终保留彩色蓝灰磨砂，清晰封面仅在横幅区域与前景海报显示。货架 Hero 先按 izuko 的触发/焦点跟随/进出分轨时序对齐，后续再微调；tvOS 焦点、滚动和系统详情转场继续使用公开原生能力。首页与货架统一 Logo/文字标题，普通海报下方仅番名。此条覆盖上文笼统“时序仅参考”对本次货架横幅的约束，具体规则见 APPLE_NATIVE_UI 和 ADR-016；平台/Hub/播放边界不变。


<a id="history-doki-v0-4-207367d7--2026-10-30--两图继续纠正rework-007"></a>
## 2026-10-30 · 两图继续纠正（REWORK-007）

按最新反馈收紧清晰横幅范围，普通文字区/货架明确显示图片高斯模糊，不能以灰色羽化代替；保留蓝灰/内容色。货架 Hero 增加双向弹性展开、位置与文字运动，统一上下行焦点及列位置；焦点卡片明显整卡放大并保留完整白边。平台、数据和播放范围不变，设计/验收见 REWORK-007，取舍见 ADR-017。


<a id="history-doki-v0-4-207367d7--2026-11-01--net-003-tvos-ech-传输落地"></a>
## 2026-11-01 · NET-003 tvOS ECH 传输落地

公开 Bangumi 浏览在电视端加入 Go 标准库 TLS 1.3 ECH 平台适配层，自动模式官方优先并保留 ECH/自建/匿名镜像回落，新增不降级的仅 ECH 模式；图片与 API 共用线路策略。配置/地址刷新、取消、凭据隔离与旧设置任务隔离见 ADR-020 和 Native/ECH 说明。构建新增 Go 1.27+ 与随应用分发的标准库许可证，不创建其他平台客户端；Hub 账号路径与视频传输不变。主机/模拟器 ECHAccepted 与设备目标编译已分别验证，真机与大陆裸网仍待验收，当前状态见 CURRENT_STATE。


<a id="history-doki-v0-4-207367d7--2026-11-01--nav-001-焦点与视口控制替换"></a>
### 2026-11-01 · NAV-001 焦点与视口控制替换

用户要求整体替换现有方案，按 ADR-026 / [NAV-001](HISTORY.md#history-native-wall-migration-aec56666) 实施：发现、追番、日历、搜索、我的与详情共享 Swift/UIKit 原生内容容器，统一逻辑行列、视口停位、布局后落点与返回恢复。旧 SwiftUI 动态 spacer、并行 scrollTo 与固定等待任务退出当前基线。参考 izuko 原生容器机制，未打包 Android 实现；系统输入、设置面板、NavigationStack、AVKit 与既定背景视觉保留。首版平台、Hub 和真实播放/账号验收边界不变。


<a id="history-doki-v0-4-207367d7--2026-11-02--detail-003-详情补充"></a>
### 2026-11-02 · DETAIL-003 详情补充

完整封面首屏继续生效；下方选集、明确前传/续集系列、角色声优、制作、只读吐槽和更多推荐各预览最多12项，末卡持续右键进入全部原生网格。去掉独立全部/加载按钮，人物图完整适配、吐槽三行紧凑卡；系列关系与匿名条目推荐不引入社交写入或其他客户端范围，协议及证据见ADR-038/WORK_LOG。


<a id="history-apple-native-ui-df35de7f"></a>

## 原文件：docs/design/APPLE_NATIVE_UI.md

<a id="history-apple-native-ui-df35de7f--doki当前-apple-原生-ui-规范"></a>
# Doki：当前 Apple 原生 UI 规范

> 2026-11-04 · UI-RULES-001。本文只保留当前有效规则，适用于所有编码模型和开发者，包括 Codex 与 DeepSeek。历史讨论已移至 [APPLE_NATIVE_UI_HISTORY](HISTORY.md#history-apple-native-ui-history-a64d0728)，不是实施指令。实际完成程度仍以 [CURRENT_STATE](HISTORY.md#history-current-state-f2c2031a) 为准。

<a id="history-apple-native-ui-df35de7f--1-原生的定义与平台范围"></a>
## 1. 原生的定义与平台范围

- 用户要求“iOS/苹果原生风格”时，落实为当前平台的系统控件、呈现容器、材质、焦点及交互惯例。当前只开发独立 Apple TV / tvOS，不新增 iPhone/Mac target，不把 iPhone 底部栏、触摸布局或 Android TV 页面搬到电视。
- 先选择系统对应组件，再组织业务内容。使用 SwiftUI、圆角、SF Symbols、Material 或 glassEffect 本身，不能证明整张页面或菜单是原生呈现。
- 系统已经提供的播放器操作菜单、输入、选择、确认和表单，使用其公开组件。系统拥有菜单尺寸、材质、分组、勾选、焦点、自动隐藏与返回；不能在外面重新套一张自绘大面板。
- 内容封面、货架、详情信息层级、既有侧栏和弹幕可以按已确定的 Doki 需求自定义；这些能力不构成重画系统控件的理由。局部任务不自动授权重新设计全站。
- 用户给系统界面截图时，先识别对应系统组件和呈现场景；保留系统标准行为，不能只提取颜色/圆角或把“有原生List”当作整张自绘sheet已符合参考。

<a id="history-apple-native-ui-df35de7f--2-必须复用的组件与呈现方式"></a>
## 2. 必须复用的组件与呈现方式

| 场景 | 当前选择与复用入口 | 必须保持的行为 |
|---|---|---|
| 视频播放/进度/音轨/字幕/音频路由 | AVPlayerViewController；[PlayerScreen.swift](../App/tvOS/Screens/Player/PlayerScreen.swift) | 使用 AVKit 公开控制层、系统焦点和自动隐藏；不叠第二条自绘控制栏 |
| 播放器内换源菜单 | transportBarCustomMenuItems + UIMenu/UIAction；[PlayerSourceMenu.swift](../App/tvOS/Screens/Player/PlayerSourceMenu.swift) | AVKit绘制紧凑弹出菜单；切流保留播放器；支持的inline分组与选后收起边界按实际SDK核对 |
| 无媒体URL时的准备/首次手动/失败恢复 | [DirectSourceSelectionView.swift](../App/tvOS/Screens/Profile/DirectSourceSelectionView.swift)，复用PlayerSourceMenu | 左上片名/集数、中央系统进度或真实状态、右下原生UIButton玻璃菜单；不创建空AVPlayer冒充播放器，不恢复双栏介绍页 |
| 准备页菜单 | UIButton.Configuration.glass + UIMenu/UIAction、showsMenuAsPrimaryAction | 应用自有公开contextMenuInteraction可更新可见菜单；不外推为AVKit内菜单有相同生命周期 |
| 搜索与文本/凭据输入 | searchable、系统TextField/SecureField与电视键盘；[SearchView.swift](../App/tvOS/Screens/Search/SearchView.swift) | 系统输入/焦点/返回；不自画键盘或把输入框套成大型装饰面板 |
| 设置与选择/确认/阅读 | 适合任务的原生Form/Section/Picker/Toggle、菜单、alert/confirmationDialog或sheet；复用现有设置/阅读组件 | 短操作用菜单或确认，长表单/阅读才使用有界系统面板；不把所有场景强制改成同一种弹窗 |
| 内容页面与侧栏焦点 | [TVContentWall.swift](../App/tvOS/Adapters/TVContentWall.swift)、[TVFocusRoot.swift](../App/tvOS/Adapters/TVFocusRoot.swift)、[TVNavigationOverlay.swift](../App/tvOS/Components/TVNavigationOverlay.swift) | NAV-001公共祖先、逻辑行列与原生焦点协调；不增加每页延迟送焦点或手动scrollTo |

上述是实现约束与复用位置，不代表所有页面或实播场景已经验收。弹幕设置的完整参数需要表单时保留其原生sheet/Form用途，不因换源使用小菜单就把设置表单也塞进小菜单。

<a id="history-apple-native-ui-df35de7f--3-自定义边界与当前内容布局"></a>
## 3. 自定义边界与当前内容布局

- 主导航为左上头像与可收起的紧凑透色磨砂侧栏，包含账号与发现/追番/日历/搜索/我的五个目的地。沿用现有紧凑几何和单一账号头部，不恢复顶栏TabView、时间显示或手动刷新按钮。
- 普通内容背景保持蓝灰与内容色的实际高斯模糊；清晰横幅、前景海报保持清楚。侧栏开合不额外模糊/遮挡右侧横幅或改变普通背景材质。减少透明度用可读实色；系统菜单材质由系统管理。
- Liquid Glass使用有对应公开系统组件的场景；普通内容卡不全部玻璃化。不得用灰色遮罩/渐变假装高斯模糊或Liquid Glass；也不得以历史“禁用自绘玻璃”删除当前系统原生玻璃菜单。
- 发现页保留Bangumi热播八部、既有六固定货架与每栏最多12项预览；今日放送展示全量，缺图不删除条目；全量页/分页按既有数据策略。后台刷新保留已显示内容与成功图片，安全进入时发布新排序。
- 首页/货架预览共用标题与横幅组件；海报下只留番名。预览/详情返回恢复原卡；Logo缺失回退文字，不能阻塞导航。
- 详情沿用固定完整原封面与同构图模糊背景；只有前景资料/货架随公共容器滚动。底缘交叉、共享图片过渡沿用已实现组件，不恢复整幅压黑/灰条或旧封面随section滚动方案。资料与评分分栏，选集展示完整横排；其余资料栏最多12项，末卡保留查看全部及VoiceOver入口。
- 人物/角色/声优/作品导航、完整阅读、真实评分与只读吐槽保留。没有真实资料时显示缺失状态，不编造标签、评分、分集图或把整部封面当逐集剧照。
- 内容卡焦点复用公共容器的整卡缩放、明确描边和放大净空，不叠系统plain焦点底板。系统菜单/按钮保持系统焦点，不套自定义ButtonStyle、额外放大、描边或焦点遮罩。
- 动效复用当前可中断组件；减少动态效果直接更新。图片交接保持同一位图与构图，晚到图片/过期任务不切换当前业务目标。上键返回上一逻辑行，返回键依菜单→面板/详情→根页面的实际原生层级处理。
- 设置页不绘制仅用于关闭的重复完成/返回按钮；保存、重试、状态选择等业务动作保留。系统自带的返回/关闭控件不隐藏或重画。
- 设置/表单字号与间距使用所在平台的系统样式；自定义内容沿用DokiType和既有主题。不要从Android dp/sp机械换算，不用孤立固定尺寸改变整页密度。

<a id="history-apple-native-ui-df35de7f--4-播放与准备页的业务边界"></a>
## 4. 播放与准备页的业务边界

- 手动选源先确认作品、线路与集数；不以搜索首项、模糊匹配或唯一一集兜底。历史解析成功不等于当前集可播放；当前勾选必须对应正在播放的资源。
- 自动查询、人工确认、媒体解析和AVKit视频就绪分别反映真实状态，不用候选数量猜播放阶段。失败停止加载指示，保留可操作的重试/源选择。
- 人工选择先取消/作废自动任务；自动重试先清理人工菜单及其在途任务；离开取消准备。已取消的结果不能重开播放器或覆盖新选择。
- 换源继续使用原播放器，失败保留原播放。不同剪辑默认从头，明确确认时间轴一致后可沿用进度；保留人工位置记忆与下一集还原。
- 弹幕使用媒体时钟且不能替代字幕；参数/匹配修正使用适合复杂度的原生设置。网络、解析与持久化不放在View内；未配置/失败不阻止视频。

<a id="history-apple-native-ui-df35de7f--5-每次ui任务的执行规则"></a>
## 5. 每次UI任务的执行规则

1. 先读AGENTS、CURRENT_STATE及本文，再定位实际入口、所用容器与可复用组件。仅按需查历史，不从历史批次挑选另一套方向。
2. 在动代码前用不超过6行列出“场景→系统API/复用文件→必要自定义范围”，随后直接实施；常规原生复用无需逐项请求批准。
3. 修改系统组件/协议前核对实际SDK和Apple官方文档。公开能力不足时说明真实限制，保持可行的原生路径；不能静默换成自绘大面板或承诺不支持的嵌套/留屏行为。
4. 先完成一个入口及完整状态路径，再按同一实现覆盖本批相关入口。截图纠正涉及多页时逐一检查准备/手动/失败/播放器，避免只修第一张图。
5. 构建后实际打开模拟器，查看最终截图；涉及交互/动效时验证遥控器并检查限时录屏。工具无法查看画面时如实标注未验，不只用build或元素存在证明视觉符合要求。
6. 不符合组件契约或截图出现自绘替代系统菜单时，在本批修正；不能以“更好看/更像原生”的主观评价抵消用户指定的系统呈现方式。

<a id="history-apple-native-ui-df35de7f--6-ui交付检查"></a>
## 6. UI交付检查

- [ ] 记录实际使用的系统API、所属容器/宿主及复用文件；原生叶控件放在自绘大面板中不算原生菜单验收。
- [ ] 查看本批所有改动入口的最终截图，与用户参考比较信息层级、呈现位置、尺寸和状态；图片/测试数据来源明确。
- [ ] 遥控器可到达所有操作；焦点清楚且只有一套；选择、返回、快速重复操作及原焦点恢复正确。
- [ ] 检查加载、成功、空结果、失败、重试和取消；旧异步任务不接管新状态，不为了验证UI而削弱业务匹配。
- [ ] 浅/深色、长标题/缺图、减少动态效果/透明度与辅助功能按本批影响范围验证；真实系统设置与仅应用fixture开关分开报告。
- [ ] 报告构建/模型测试/截图/录屏/真实API/模拟器实播/真机各自结果；未验证项保持未验。固定字符串或类名检查不能替代画面与交互。
- [ ] 更新CURRENT_STATE和WORK_LOG，设计取舍变化记录DECISIONS；证据遵守仓库内路径、两份xcresult与3GB预算；规则文档变更本身不等于界面验收。

<a id="history-apple-native-ui-df35de7f--7-当前依据"></a>
## 7. 当前依据

- [Apple：tvOS播放体验](https://developer.apple.com/documentation/avkit/customizing-the-tvos-playback-experience)
- [Apple：播放器原生菜单](https://developer.apple.com/documentation/avkit/avplayerviewcontroller/transportbarcustommenuitems)
- [Apple：按钮原生菜单](https://developer.apple.com/documentation/uikit/uicontrol/showsmenuasprimaryaction)
- [Apple：系统玻璃按钮](https://developer.apple.com/documentation/uikit/uibutton/configuration-swift.struct/glass%28%29)
- 导航实现依据：[NAV-001](HISTORY.md#history-native-wall-migration-aec56666)。播放菜单依据：ADR-052/053；项目规则依据：ADR-054，见[DECISIONS](architecture/DECISIONS.md)。

历史说明仅用于追溯：[设计历史](HISTORY.md#history-apple-native-ui-history-a64d0728)。今后更新本规范相应条目，不在文件尾继续追加互相覆盖的有效设计方案。


<a id="history-apple-native-ui-history-a64d0728"></a>

## 原文件：docs/design/APPLE_NATIVE_UI_HISTORY.md

<a id="history-apple-native-ui-history-a64d0728--apple-ui-历史设计记录归档于-2026-11-04"></a>
# Apple UI 历史设计记录（归档于 2026-11-04）

> 本文件只保存当时的讨论、要求与实现记录，全文不作为当前实施指令。“最新”“必须”“覆盖”等措辞均属于当时语境。当前唯一有效 UI 规范为 [APPLE_NATIVE_UI](HISTORY.md#history-apple-native-ui-df35de7f)，功能状态看 [CURRENT_STATE](HISTORY.md#history-current-state-f2c2031a)。仅在需要解释某项决策的来源时查阅对应段落，不能将旧面板、旧Hub依赖或旧焦点方案重新带回实现。

以下保留归档前原文：

<a id="history-apple-native-ui-history-a64d0728--dokiapple-原生界面与系统材质"></a>
# Doki：Apple 原生界面与系统材质

> TV-DIRECT-001 / ADR-047/048：我的页面移除Hub入口，账号为电视原生安全输入与验证码/令牌导入，数据服务显示本机Keychain配置。真实播放弹出源名称筛选、作品/集号/线路确认及已保存映射重用；63条在线源全部保留，不按广告禁用。此批沿用NAV-001容器、原生输入/表单与AVKit，不改既有首页/详情视觉基线。


> 详情最新方向：DETAIL-003 在完整封面基础上采用完整人物图、紧凑吐槽、系列/推荐与十二项预览；末卡按住右键进入全部。DETAIL-002 完整封面首屏、底部资料、下键滚动到选集/人物/制作/只读吐槽；覆盖下文旧详情的首屏四卡与局部清晰横幅要求。

> 当前设计基线，随 [v0.4](HISTORY.md#history-doki-v0-4-207367d7) 生效。当前首版只做 tvOS 完整界面，iPhone/Mac 客户端不实施也不验收。

> 2026-11-01 最新交互方向：用户要求参考 izuko 源码整体替换焦点/视口方案，当前实现改为 [NAV-001 原生内容容器](HISTORY.md#history-native-wall-migration-aec56666)，见 ADR-026。下文 REWORK/FOCUS 的旧 SwiftUI spacer、手动 scrollTo 与固定等待时序作为历史，不能继续叠加；背景、侧栏材质、清晰封面和整卡焦点等视觉要求仍适用。

> 2026-11-03 INFRA-003：刷新按资源分别过期；冷启动轻量检查，后台返回不强刷。热播/推荐后台结果在下次安全进入时使用。根页面返回键回系统主屏幕，不打开侧栏；侧栏/预览/详情/播放器/面板先逐层返回。

<a id="history-apple-native-ui-history-a64d0728--1-设计立场"></a>
## 1. 设计立场

Doki 是一款围绕“今天看什么、上次看到哪、这一集是否看过”的个人追番工具。界面由观看任务组织，内容封面提供个性，Apple 系统组件提供熟悉的操作方式。

借鉴 izuko-tv 的内容连续性、旧图保持、可中断动画和返回位置记忆；重新设计导航、布局、信息密度和材质。验收目标是“像成熟的 Apple 原生应用”，不是与参考截图相似。

Doki 的三个具体取舍：

1. **热门与续播分层**：用户指定首屏为 Bangumi 热门轮播，下面保留继续观看与本季推荐。热门按收藏热度，不把评分排名称为热度。
2. **观看记录清楚**：追番列表区分今日更新、正在看、已完成；进度、收藏和弹幕属于各自清楚的操作入口。
3. **内容稳定，控件轻盈**：正文和海报保持实体可读，导航用低调系统磨砂材质，操作用平面控件；背景不跟随每一次无意悬停剧烈切换。

<a id="history-apple-native-ui-history-a64d0728--2-tv-首版导航与页面"></a>
## 2. TV 首版导航与页面

采用左上角头像与可收起的透色磨砂侧栏：**发现 / 追番 / 日历 / 搜索 / 我的**，为每个内容区保留焦点和滚动位置。需要设置时进入原生面板；不保留顶部标签栏，不把 iPhone 底部栏搬上电视。

| 页面 | 内容顺序 | 遥控器与焦点要求 |
|---|---|---|
| 发现 | Bangumi 热门轮播 → 继续观看 → 本季推荐 → 今日放送 | 首次默认落到有意义内容，横向货架可上下切换；返回恢复原卡片 |
| 追番 | 状态筛选 → 我的条目和下一集 | 筛选后稳定落点；已看/未看/正在播放状态清楚 |
| 日历 | 日期选择 → 对应放送条目 | 方向键切日与列表，返回不丢日期；计划放送与实际可播分开 |
| 搜索 | 系统搜索输入 → 结果分组 | 使用系统输入能力，错误/无结果可恢复，结果按稳定 ID 进入详情 |
| 我的/设置 | Hub 连接/授权 → 源 → 弹幕 → 关于 | 电视可查看状态与管理偏好；首次 owner/授权用浏览器辅助，不开发手机 App |
| 详情/选集 | 完整封面首屏、底部标题/简介/标签；下滚选集、角色声优、制作与只读吐槽 | 主操作清楚，剧集可选、源与弹幕匹配可修正；缺图不挡操作 |
| 播放 | 系统 AVPlayerViewController + 必要弹幕绘制层 | 播放/暂停/seek、字幕/音轨、选集、换源、弹幕设置均可用遥控器操作 |

未登录时不展示继续观看。登录后的继续观看采用横向内容块，普通条目采用竖版海报；不强行统一图片比例。热门最多轮播八部；导航展开、进入详情/播放、页面不活跃或横幅离开视口时暂停。减少动态效果/VoiceOver 时只手动切换。实际可播更新与计划放送分开；只有年月日的数据保留 date-only。

页面焦点以稳定条目/章节 ID 管理，异步加载和分页追加不抢焦点。缺图保留布局和文字，刷新保留旧内容直到新内容成功。大屏字体、可见行数和间距由真机观看距离验证，不按 Android dp/sp 固定换算。

<a id="history-apple-native-ui-history-a64d0728--3-当前平台边界"></a>
## 3. 当前平台边界

| 角色 | 首版工作 |
|---|---|
| Apple TV / tvOS | 唯一客户端目标：完整页面、播放器、弹幕、遥控器与焦点、安装验收 |
| Doki Hub | API/解析/relay/状态/凭据，以及配对与 OAuth 所需的轻量网页 |
| 普通手机/电脑浏览器 | 用户打开 Hub 网页辅助设置和授权；不是 Doki iPhone/Mac App |
| Mac 开发主机 | Xcode 构建/模拟器/工具，不能因此增加 macOS app target |
| 后续 iPhone/Mac 客户端 | 当前不创建 target、页面、适配层或测试门槛；只保留自然的平台中立模型/协议 |

<a id="history-apple-native-ui-history-a64d0728--4-材质与控件契约2026-10-30-用户纠正"></a>
## 4. 材质与控件契约（2026-10-30 用户纠正）

用户最新截图要求覆盖先前强制 Liquid Glass 的决定。自定义界面移除 `glassEffect`、GlassEffectContainer 和 glass 按钮；普通操作不添加透镜或重复焦点底板；导航按最新图二使用大圆角与胶囊焦点条。系统 AVKit、搜索输入和系统面板保留公开原生行为。

| 部位 | 当前决定 |
|---|---|
| 收起式导航 | 半透明轻磨砂 Material（保留背景轮廓），420pt 侧栏、44pt 圆角、白色胶囊焦点条；头像/昵称/时间在顶部 |
| 普通背景 | 蓝灰底与内容色扩散，去掉压黑渐变；磨砂全程铺底，文字区和货架后方持续保留；清晰图仅在右上横幅区域羽化显示，菜单不改变它 |
| 操作按钮 | 平面实色、短圆角；自绘控件使用自有 ButtonStyle + focusEffectDisabled，单一焦点形状，不叠系统 `.plain` 焦点底板 |
| 筛选与提示 | 低对比实体底色，不叠玻璃 |
| 海报、正文、章节、弹幕 | 以内容可读性为主，不套材质 |
| 减少透明度 | 实色侧栏与背景，保留相同布局和操作 |

向上/向左到内容边缘可呼出导航；向右离开侧栏收起，向下离开菜单底部也收起。侧栏内上下仍用于选择目的地；头像可直接选择打开。菜单出现时内容不可获得焦点，收起后恢复原内容；详情/播放器中的方向操作不被根导航抢走。

QA-003 逐页纠正：侧栏关闭应恢复最后所在的具体控件，包含追番筛选和日历日期，不能只记海报。非首页仅在根页面为头像预留顶部空间，NavigationStack 的全屏边界在 push/pop 中不变。各根页滚离顶部后收起头像胶囊，避免盖住滚动内容；方向边缘仍能呼出侧栏。搜索保留原生搜索输入，移除与正文重复且会被头像遮住的系统标题。货架既定分轨/400ms 交接时序保留，但新遥控器输入和离开页面必须取消旧恢复/转场任务。

FOCUS-002 修正：货架上下命令必须从接收该命令的原卡片计算邻行，不能在父容器里用可能已更新的 FocusState 再前进一次。至少连续三行验证每次只换一行并保持列位置，普通浏览和展开预览都要覆盖。普通浏览回到横幅时，即使没有运行中的预览动画，也必须完成焦点恢复，不能等待永远不变的动画轨道触发回调。

<a id="history-apple-native-ui-history-a64d0728--5-设计-token-与组件职责"></a>
## 5. 设计 token 与组件职责

以下是 Doki 的初始产品值，实施后按设备调整；不能把上游 Android dp/sp 乘二作为规格。

| 语义 | 初始规则 |
|---|---|
| 背景/表面 | 系统语义颜色，跟随浅/深色；禁止固定灰色遮罩覆盖所有页面 |
| 字体 | tvOS 系统文本样式与远距离层级；长标题可换行，辅助功能设置保持可读 |
| 主色 | 默认使用系统 tint，海报颜色承担内容个性；不自动染色所有控件 |
| 间距 | 以 4/8/12/16/24/32pt 为基础阶梯，按平台/内容变化 |
| 圆角 | 系统组件沿用系统形状；内容卡约 12～20pt 起步，非统一大胶囊 |
| 焦点目标 | 遥控器选择区域明确，聚焦放大不被裁切，不靠颜色单独提示 |
| 可读宽度 | TV 简介不铺满整屏，章节行和网格利用安全区域 |

建议组件职责：`PosterCard` 只画内容与选择态，`ContinueWatchingRow` 表达集名/续播/进度，`EpisodeRow` 分开已看与正在播放状态，`PlaybackOptionsSheet` 管理源/字幕/音轨/弹幕入口，`ConnectionStatusView` 只展示需要用户处理的连接问题。

页面没有明显故障时，不显示“命中缓存”“加载旧快照”等实现文案。读取旧内容立即可见，刷新成功平滑替换；必要的日期、来源、失败和重试保留。

<a id="history-apple-native-ui-history-a64d0728--6-doki-自己的动效语言"></a>
## 6. Doki 自己的动效语言

原则：**输入立即反馈，内容连续，操作可取消**。系统转场承担导航，少量自定义动效补充内容关系；货架横幅按下文 REWORK-006 的最新要求先对齐上游行为与时序。

| 行为 | Doki 方案 | 初始自定义预算 |
|---|---|---|
| 按压/选择 | 系统按钮反馈，必要时轻微缩放 | 约 100～160ms，不叠两次按压效果 |
| 页面进入/手势返回 | NavigationStack 等原生交互转场 | 系统控制，不强制定时导航 |
| 首页内容刷新 | 稳定身份、旧图保持、内容淡入 | 约 180～260ms |
| 详情图片连接 | 符合平台能力时使用系统匹配/zoom；不适合时正常 push | 不等待高清图或服务端请求完成 |
| 精选内容切换 | 用户选择后切换局部背景/标题，不全屏压黑 | 约 200～300ms，未选中目标不能晚到覆盖 |
| TV 焦点 | 以系统焦点为主，轻量抬升或标签强调 | 真机调校，恢复焦点时保持外观 |
| 导航展开/收起 | 从左上账号胶囊原位改变面板尺寸并淡入内容，可中断弹簧过渡 | 减少动态效果时直接更新 |

以上不是性能承诺。减少动态效果时切换为短淡入/直接更新；减少透明度和高对比度时保留系统可读性。动画状态按稳定条目 ID 与 generation 管理，取消旧请求/旧 completion。

不采用“按下后等整套背景变清晰再导航”的硬门槛。匹配转场的目标图不可用时，显示正常详情并异步补图。连续返回、快速切集和晚到图片都必须正确。

<a id="history-apple-native-ui-history-a64d0728--7-弹幕与-ios-控件风格"></a>
## 7. 弹幕与 iOS 控件风格

弹幕开关位于播放器可发现的菜单/操作入口，展开为原生 sheet/Form：开关、密度、字号、透明度、显示区域、时间偏移、重新选择弹幕库。主屏不堆多排圆钮或覆盖底部字幕。

首次使用弹幕默认关闭，用户开启后记住设备偏好；每一集的匹配与每一源的时间偏移分别保存。配置和网络失败在设置面板给出准确状态，不打断正常视频。TV 所有设置均可通过遥控器完成，原生播放控制不被弹幕面板抢走焦点。

<a id="history-apple-native-ui-history-a64d0728--8-页面交付与设计验收"></a>
## 8. 页面交付与设计验收

<a id="history-apple-native-ui-history-a64d0728--81-历史实现2026-10-30rework-001由-rework-003-取代"></a>
### 8.1 历史实现（2026-10-30，REWORK-001；由 REWORK-003 取代）

正常启动改为真实 Bangumi。普通番剧、搜索和日历统一竖版海报；局部预览和详情横幅仅使用独立背景图，TMDB 未配置时保持原比例海报。首页保留稳定身份，轻量焦点放大/按压与延后预览协调；导航使用原生 matched source / zoom，减少动态效果时关闭自定义缩放转场。返回原卡片在真实网络模拟器测试中通过。

控制层改为系统 `.glass` 按钮，玻璃与焦点由同一个控件管理，不手工给按钮外套另一个 interactive 玻璃；减少透明度时切回普通系统按钮/实色。内容不整片玻璃化。图片流读取/缩图不占主线程，保留成功图直到新图可用，同 URL 请求复用。海报固定标题区域，避免长短标题让同排封面上下错位。

浅/深色、真实海报、搜索、日历、详情与减少动态效果/透明度分支的模拟器截图位于 `.local/artifacts/REWORK-001/final-screens/`；导航录屏为同目录上级 `tvos-navigation.mp4`。Debug flags 只验证对应 UI 分支，不替代系统辅助功能或真机遥控器/帧率验收。TMDB 无真实 token，因此横幅的 live 画面未验收。fixture 仅在显式 `--demo-fixtures` 时用于测试，不再作为正常浏览资料。


1. 当前只为 TV 交付发现、追番、日历、搜索、我的/设置、详情/选集、播放器；示例数据清楚标注。
2. 每端至少检查浅/深色、长标题、缺图、空列表、网络失败、待同步和弹幕失败。
3. TV 检查焦点边缘、快速按键、远距离可读性、安全区域与系统辅助功能；iPhone/Mac 不作为本期门槛。
4. 提供截图判断层级、平面控件与磨砂导航，提供录屏判断中断、返回和图片替换。概念 HTML/PNG 不作为原生材质或真机性能证据。
5. 设计变更记录在 [DECISIONS](architecture/DECISIONS.md)，可验证状态写入 [CURRENT_STATE](HISTORY.md#history-current-state-f2c2031a)。

<a id="history-apple-native-ui-history-a64d0728--2026-10-30--rework-002-历史视觉要求已由-rework-003-取代"></a>
## 2026-10-30 · REWORK-002 历史视觉要求（已由 REWORK-003 取代）

用户明确指定顶部标签栏、保留系统元素、移除侧栏、横幅铺满整个顶端屏幕。此要求覆盖上文“局部背景”的旧实现描述。根层提供忽略安全区的真实横幅，原生 TabView 叠在其上；发现和详情不再嵌套独立边框横幅。六列竖版海报、标题 Logo、真实评分分布参考 izuko 层级，SwiftUI 独立实现。内容渐变只用于可读性，不代替系统玻璃；按钮和标签保留真实系统材质。浅深色与遥控返回有模拟器证据；真机与完整辅助功能验收仍未完成。

<a id="history-apple-native-ui-history-a64d0728--2026-10-30--rework-003-历史实现背景导航由-rework-004-修正"></a>
## 2026-10-30 · REWORK-003 历史实现（背景/导航由 REWORK-004 修正）

左上角头像、收起式透色磨砂侧栏、平面操作按钮与 Bangumi 收藏热度轮播。当前自定义 UI 不调用 Liquid Glass API；没有复制参考图片或参考项目代码。旧批次中的顶部标签/玻璃控件说明只记录历史，不再作为验收目标。最新验证边界见 CURRENT_STATE。

<a id="history-apple-native-ui-history-a64d0728--2026-10-30--rework-004-视觉纠正背景连续性由-rework-006-更新"></a>
## 2026-10-30 · REWORK-004 视觉纠正（背景连续性由 REWORK-006 更新）

用户再次提供三图：蓝灰色与彩色晕染的磨砂背景、通透的大圆角导航与胶囊选中条、禁止焦点双层白色底板。背景先扩散原始内容色，不再把带近黑渐变的横幅拿去磨砂；导航展开时仅侧栏自身使用磨砂材质；右侧横幅、文字、海报保持清晰，不施加全屏 blur、蒙层或遮挡。侧栏内混合轻磨砂与原始背景，避免完全磨成不透明色块。导航布局和普通操作控件分工，不重新给普通按钮套 Liquid Glass。筛选、日期、设置行、弹幕选项和源选择统一去掉 `.plain` 系统焦点底板；焦点状态下检查实际尺寸与截图，不能只验未聚焦状态。


<a id="history-apple-native-ui-history-a64d0728--2026-10-30--rework-005-首页与预览交互预览细节由-rework-006-更新"></a>
## 2026-10-30 · REWORK-005 首页与预览交互（预览细节由 REWORK-006 更新）

用户最新五图要求覆盖此前“首次选择海报后替换顶部横幅并滚回顶部”的行为：

- 首页保持独立热门轮播；左侧标题/评分/集数/日期/简介，只有一个平面胶囊“立即播放”按钮；下方居中页点，不显示左右箭头或操作教学。右键可手动切换，VoiceOver 保留可调节动作，左键边缘继续呼出导航。未登录不展示继续观看。
- 竖版海报按货架排列。首次选择在所属货架上方展开该条目的大幅预览，当前海报保持焦点；热门条目身份不变。再次选择进入详情，返回恢复该海报；菜单键先收起预览。预览只用真实独立横幅，缺图回退到背景与正文，不拉伸竖图。
- 左上角显示头像和昵称胶囊；没有账号显示“未登录”。菜单材质围绕胶囊左上起点展开/收回，不再从屏幕左边滑入。进入下方货架后隐藏胶囊，上/左内容边缘仍能呼出；右侧内容不模糊。减少动态效果时直接更新布局，减少透明度时使用同样形状的实色面板。
- 清理热门来源标签、目录数量、浏览页装饰副标题和操作教学，保留实际失败/重试、无可用源、登录配对步骤与来源署名。开发 fixture 仍明确标注。

当前实现与模拟器证据见 CURRENT_STATE / WORK_LOG；未将真机、实播或真实账号作为本批次完成事实。


<a id="history-apple-native-ui-history-a64d0728--2026-10-30--rework-006-持续磨砂与-izuko-货架横幅"></a>
## 2026-10-30 · REWORK-006 持续磨砂与 izuko 货架横幅

用户最新四图优先于旧“时序只参考”约束：当前先对齐 izuko 货架 Hero 的行为与分轨时序，再按后续反馈调整。独立 SwiftUI 实现，不移植 Android 源码或打包参考素材。

- 彩色蓝灰磨砂持续铺在整页底下，文字区与货架背景不因滚动、预览、菜单开合切成清晰原图；右上横幅及前景海报清晰。减少透明度仍遵守系统辅助功能的实色回退。
- 第一次确认进入固定屏幕上方的 Hero，聚焦行停在简介下方，上方行淡出，卡片番名随上方轨道淡出；Hero 中方向键换卡会跟随焦点更新横幅/Logo，无需再次确认预览。再次确认后卡片和简介 200ms 淡出，400ms 交接系统详情转场；返回倒放并在淡入后恢复原海报焦点，再返回收起。
- 不压黑的磨砂模式：上方行 150ms；随后背景 400ms，文字在背景起步 100ms 后进入 300ms；退出文字 150ms、背景 250ms，再恢复上方行 250ms。各轨线性、按剩余距离折算，反向从采样的当前值继续；减少动态效果直接到位。焦点行滚动继续使用 tvOS 原生 ScrollView，详情继续使用系统转场，不据此声称与 Android 逐帧一致。
- 首页和货架 Hero 都使用 DokiTitleArtwork：有真实 Logo 时显示 Logo，缺图使用同一文字样式；卡片下方只显示番名，不显示评分、年份或类型。章节/放送专用信息仍留在相应业务组件。

证据和真实验证边界见 CURRENT_STATE / WORK_LOG。


<a id="history-apple-native-ui-history-a64d0728--2026-10-30--rework-007-高斯背景连续展开与明确焦点"></a>
## 2026-10-30 · REWORK-007 高斯背景、连续展开与明确焦点

用户指出 REWORK-006 的清晰背景仍铺得过大、灰色羽化不能体现高斯模糊，展开/关闭和上键换行也不满足要求。本节覆盖上一批对应细节，首版平台仍只 tvOS。

- 文字区和货架后方显示内容图片的真实高斯模糊（48pt、放大边缘避免露底），保留内容色和蓝灰亮度，移除洗灰的 Material/灰色叠层。缺独立横幅时可用海报取模糊颜色；海报绝不作为清晰横幅。清晰横幅限制为右上区域：左侧约 44% 不叠清晰图片，首页高度上限 740pt、货架 Hero 530pt，向下过渡到纯模糊背景。减少透明度仍为蓝灰实体回退。
- 展开空间是所有货架共享的单一持久节点，0↔450pt 双向弹簧改变高度；动画事务覆盖货架父层，货架滚动与空间采用同一弹簧（response 0.62、damping 0.88），不瞬间插入/删除大块空白。文字叠加 28pt 连续进入/退出，横幅带轻微缩放与位移；背景/文字淡入继续独立分轨，减少动态效果关闭这些额外运动。
- 上下方向命令在发现页滚动容器统一处理，横向由系统原生焦点一次移动一张卡。Hero 内上下按行、保留列位置；先让上一行恢复可见，再交接原生焦点。第一行上键收起 Hero，以 ScrollPosition 的绝对顶部位置回到首页，懒加载头部重新可见后更新播放按钮的焦点身份，再用 tvOS 原生焦点范围/resetFocus 交接；交接期间旧货架不抢回焦点。左边缘仍呼出导航，详情返回仍恢复原条目；异步焦点请求可取消。
- 所有 FocusableCard 以稳定 FocusState ID 驱动整卡 1.15 倍放大、10pt 抬升、白色 3.5pt 海报描边，焦点弹簧 response 0.38/damping 0.78。详情转场来源放在缩放层内，避免扩大后的图、白边和标题被原始边界裁掉；货架增加顶部留白容纳放大。

模拟器截图和录屏只验证对应交互；真机帧率、观看距离和完整辅助功能仍待验证。


<a id="history-apple-native-ui-history-a64d0728--2026-11-01--net-003-线路设置"></a>
## 2026-11-01 · NET-003 线路设置

数据服务的 Bangumi 原生 Picker 新增“仅 ECH”，自动模式保留多线路回落。诊断增加“ECH 已确认连接”计数，来自实际 TLS 握手；普通浏览页面不添加网络实现文案。仅 ECH 不可用时保留旧内容并提供原重试/线路设置入口。导航、焦点、材质和动效规则不变；Hub 账号与播放器继续各自路径。


<a id="history-apple-native-ui-history-a64d0728--2026-11-01--nav-001-焦点与视口整体替换"></a>
## 2026-11-01 · NAV-001 焦点与视口整体替换

采用 ADR-026 / [原生容器迁移说明](HISTORY.md#history-native-wall-migration-aec56666)：六个内容页面共享逻辑行列、布局后落点、可中断停位与菜单/详情恢复。移除每页 FocusState + 手工 scrollTo + 延迟任务的竞争。原生焦点卡保持 1.15 倍与白边，文字/海报清晰，普通背景持续真实磨砂。

首页首屏播放与热门轮播、一次确认展开预览/再确认进入详情、预览内换卡与上行返回继续保留；进入详情使用 tvOS 原生导航，旧 200/400ms 人工等待不再是新容器规范。返回不先清空卡片再重建。菜单不改变右侧素材材质；原生输入框、上下文菜单、确认面板与 AVKit 的交互不复制 Android。

验收必须包含多行真实目录、快速反向、横向翻页后跨行、系统搜索和面板交接及录屏；旧单行 fixture 与 build 成功不足以关闭任务。真机手感/辅助功能/性能仍单列。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--home-008-用户截图纠正"></a>
## 2026-11-02 · HOME-008 用户截图纠正

本节覆盖此前对应首页行为：背景持续使用同一完整横图的高斯模糊；右上横幅按完整横图比例适配局部区域，不再从全屏放大图裁出局部。缺真实横图时保留模糊背景，不将海报拉成清晰横幅。

- “立即播放”保留用户指定文案，但确认进入该番剧详情；左键留在按钮，右键换热门，上键/菜单键或头像仍可打开导航。
- 用户后续选择“Bangumi 首页正在热播”，由 HOME-009 覆盖原默认范围：读取官网 `next.bgm.tv/p1/trending/subjects?type=2` 顺序，过滤非动画/NSFW、去重后取前六部；无 Hub 与 Hub 同一策略。不得回退为近一年开播或全站收藏人数搜索。刷新失败保留同来源旧榜单。
- 导航收起/展开用同一个系统 ultraThinMaterial 表面，固定菜单内容尺寸，通过外层尺寸、圆角和裁切连续揭示；减少动态效果直接切换。不保留隐藏菜单参与焦点。
- 预览退出必须恢复页点等非操作标题区域，即使卡片坐标没有变化；原生容器布局缓存必须包含预览状态。海报区域预留 40pt 的放大净空，标题不与 1.15 倍海报相交。
- Logo 使用图片缓存即时读取、热门换卡前预热；真实条目首次可等待最多 1.2 秒后回退文字，缺图不会长期空白。慢网络超过预算仍可能先显示文字再补 Logo，不能承诺所有网络下无变化。普通封面失败最多三次加载，任务取消即停止，保留已有成功图片。

模拟器证据与未验证范围见 CURRENT_STATE / WORK_LOG。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--home-010-统一横幅与导航连按修正"></a>
## 2026-11-02 · HOME-010 统一横幅与导航连按修正

用户最新四图覆盖 HOME-008 的播放按钮左键停留与旧货架 530pt 横图规则。首页与货架预览统一为图一的同一完整横图尺寸/比例/左右融合及 740pt 清晰层高度，不因预览状态压缩横图。货架文字/海报位置继续表达预览模式，不回退旧滚动占位方案。

“立即播放”上左/右分别切上一部/下一部、首尾环绕，清晰封面带方向位移及淡入淡出，焦点仍留按钮；上键/菜单键打开导航。减少动态效果直接换图。货架左边缘继续打开导航，已打开后连续左键不离开当前菜单项。

导航头像/昵称只绘制一个持久节点，开合中坐标和字号固定，不再交叉淡入两个账号头部。材质面板连续改变尺寸与圆角，菜单正文淡入，原生可聚焦容器保持最终几何，不把待聚焦行裁在动画中的小胶囊内。收起时立即移除菜单控件，不让出场节点继续收输入。

菜单复用 TVContentWall 的逻辑行列、布局后落点与公共祖先；展开首落当前目的地（发现页即发现），菜单左边缘原地保持，右边缘或底部下键关闭。公共焦点祖先在菜单活跃时优先菜单，拒绝内容页晚到的恢复请求，避免切页/连按时焦点回到背后。系统搜索、面板和播放器继续原生路径。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--home-011-紧凑侧栏与移除时间"></a>
## 2026-11-02 · HOME-011 紧凑侧栏与移除时间

用户指出侧栏过大，随后明确要求移除时间。展开宽度360pt（此前420），高度由72pt账号行、20pt间隔、五个64pt菜单行、10pt行距和20pt底部留白计算，共472pt；不再接近整屏高度。菜单文字25pt、图标22pt、选中胶囊328×64pt，展开圆角32pt。时间与周期刷新节点移除，头部仅头像和昵称；单一头像绘制、菜单会话身份和原生焦点方案保留。

紧凑几何下公共焦点祖先分别记住内容和导航目标：导航活动时优先导航，关闭时保留原内容目的地，即使它已完成一次焦点交接。避免释放导航时将根目标清空，导致跨页回原卡片偶发无焦点。这里不增加定时恢复。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--disc-001-发现页栏目"></a>
## 2026-11-02 · DISC-001 发现页栏目

发现正文改为六固定栏目和两组周专题，取代同一季度列表拆三行。保留独立官网热播、现有横幅尺寸和背景材质。每栏最多十二张海报及行尾“查看全部”；缺内容隐藏，不重复填充。预览显示一行入选理由与必要的前作提示，海报下仅番名。继续观看有真实记录时额外展示。栏目列表采用公共 TVContentWall 网格，原生 Form/Picker 筛选题材、年份和评分；空结果可回到筛选放宽条件。货架预览、网格/详情返回仍使用 NAV-001 原生焦点，后台替换延后到回首页主按钮。详细资格见 [内容规范](HISTORY.md#history-discovery-content-bb964b89)。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--disc-002-预览留白与行尾长按入口"></a>
## 2026-11-02 · DISC-002 预览留白与行尾长按入口

用户圈图纠正覆盖 DISC-001 的行尾整张入口卡：预览横幅出现时隐藏当前栏目标题，退出时恢复；原生内容容器只在预览模式按屏幕底部停位，保留 34pt 的焦点外框净空与两行番名空间。发现页内容延伸到下方安全区，避免 tvOS 的额外底部安全区把货架抬高；不改变其他页面的容器尺寸。

“查看全部”不占海报卡位，也不成为新的焦点目标。最后一张海报聚焦时，其右侧显示小圆环/箭头和入口名称；连续按住右键约 0.84 秒（0.12 秒手势识别 + 0.72 秒填充）后进入栏目列表。短按或提前松开取消进度，不能累积多次短按；松开有短暂回退和箭头回弹，填满后轻微向右放大淡出，交给系统导航。改变焦点、菜单、页面离开或进入后台会取消过期动作；回列表前记住最后一张海报，返回仍落原海报。

右键按压使用 UIKit 公开 UILongPressGestureRecognizer.allowedPressTypes，不再另写方向移动；所有卡片方向仍由 NAV-001 公共祖先/逻辑行列控制。减少动态效果保留进度信息，关闭额外位移/回弹。最后一张海报提供“查看全部”辅助功能自定义操作，避免依赖长按；真机与完整 VoiceOver 另验收。普通页面、系统搜索/面板与 AVKit 行为保持现有规则。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--disc-003-今日放送双封面筛图已由disc-004取消"></a>
## 2026-11-02 · DISC-003 今日放送双封面（筛图已由DISC-004取消）

今日放送进入发现页前补全并验证竖版海报与独立横图，两者缺一或方向错误都不进该栏及全部列表；补全失败时显示已有合格内容，整栏无合格内容则隐藏。保留当前预览、底部停位、末卡长按与原生筛选，图片检查使用既有加载缓存，不在View内发网络请求。原始放送日历保留资料完整性，规则详见 [发现内容规范](HISTORY.md#history-discovery-content-bb964b89)。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--disc-004-小幅放大连续动效与完整目录"></a>
## 2026-11-02 · DISC-004 小幅放大、连续动效与完整目录

本节覆盖旧1.15倍焦点及“全部列表=精选池”的规则。原生海报整卡放大改为1.06倍，保持清楚3pt白边与更轻阴影；底部停位按新倍数计算，保留34pt净空。视口弹簧约0.30s/0.94阻尼，快速反向从当前presentation几何接续；无几何变化的分页追加等待当前动画完成布局，不抢焦点，不新增定时送焦点。托管海报按Subject版本/焦点复用，换横幅先准备图片再淡入、方向位移28pt。减少动态效果保留原直接更新路径。

普通“查看全部”进入“全部动画”公开目录，向下自动续页；保留原生题材/年份/评分筛选、加载/错误重试和详情返回。今日放送首页货架与完整列表均展示全部当天条目，不限12部；缺图用正常占位，补图仅作尽力增强，不阻止条目出现。加载行不挤掉新页：若用户正在加载行持焦点，追加成功后由公共祖先落到第一张新卡。没有固定24/80条的全部列表上限。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--disc-005-栏目与粉色默认背景"></a>
## 2026-11-02 · DISC-005 栏目与粉色默认背景

本节覆盖DISC-004对应范围：普通栏每行12部，跨栏先避重复、再从本栏补足；今日放送展示完整当天条目并移除查看全部动作。其他栏目“查看全部”显示当前栏目标题与其全部相关作品，包含首页12部，继续使用NAV-001网格与原卡返回。无筛选按钮、计数/说明文字、加载按钮；最后一行显示加载动画，接近末两行自动续页，失败才提供重试。

无已触发的真实横幅时，普通背景显示原创蓝灰底、青色/粉色及浅杏色晕染图形并施加64pt真实高斯模糊，不借用上次番剧图或把竖图当横幅背景。激活首页/货架/详情横图后显示既有内容图磨砂及清晰横幅；导航不改变背景材质，减少透明度保留蓝灰实色。全局紫色强调改为B站粉`#FB7299`，包含系统tint；不改变番剧原图。官网热播扩为8部，横幅增加真实在追人数（Bangumi在看），未知省略，不伪造数据。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--disc-006-整行续页事实与双向背景过渡"></a>
## 2026-11-02 · DISC-006 整行续页、事实与双向背景过渡

本节覆盖DISC-005分页发布及背景瞬切行为。普通栏目列表每批至少两完整行，列数与共享原生网格一致；加载期间先缓冲零散结果，足行后整体追加。来源total或1000条原始搜索窗口结束时停止，不再拆日期续接；最后一行允许不足并取消加载动画。失败保留缓冲/旧列表，重试同一失败页；不复制海报凑行。

预览粉色数据行显示该作品实际评分人数/排名或在看人数，不显示“200～4999”筛选区间或通用评价；无数据省略，已有旧缓存也即时使用真实字段。关于和追番的来源/账号说明与实际模式一致。

默认背景和真实番剧磨砂双向0.45秒交叉淡入淡出，图片就绪才转入内容；退出保留旧内容层直到出场完成。清晰封面保留现有小幅位移并同步淡出，不把sharp层因subject=nil瞬间删除。连续开关/换卡取消过期加载；减少动态效果直接切换，减少透明度实色回退。公共原生焦点/系统面板行为不变。

DISC-006追加：用户圈图要求简介收窄并多换行；货架预览简介宽度590pt，最多6行（有前作提示5行），自然换行，使用原文，不改海报底部停位。预览会刷新公开条目详情，避免长期使用搜索页较旧的统计，失败保留之前报告值。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--disc-007-番剧间换图连续性"></a>
## 2026-11-02 · DISC-007 番剧间换图连续性

番剧A→B与默认↔番剧是两种过渡。内容换图不得用两层SwiftUI身份同时出入场露出底色；已解码的新图叠在当前可见画面上0.35秒淡入，清晰层保留28pt方向位移。原生持久图片表面支持在当前混合帧上反向接续，旧完成回调不能清理新画面。图片还未就绪时保留旧图；明确缺图/退出才进入默认的0.45秒淡化。减少动态效果直接更新，普通按钮/原生焦点/简介和海报几何保持既有规则。必须分别录屏验收内容换图、快速反向与默认往返，不能只用焦点断言或截图证明动画。

<a id="history-apple-native-ui-history-a64d0728--2026-11-02--detail-001-历史详情与大图选集首屏由detail-002替代"></a>
## 2026-11-02 · DETAIL-001 历史详情与大图选集（首屏由DETAIL-002替代）

用户要求详情更整洁、每话独立封面、移除无效按钮/提示，并强调外观与连续动画。仅 tvOS + 必要 Hub，沿用 NAV-001 公共焦点容器，不恢复旧 spacer/延迟送焦点。

- 首屏：左侧限定宽度的 Logo、评分/年份/类型/总话数、两行简介、最多三个标签；右侧保留清晰横幅，普通背景仍为持续磨砂。去掉评分柱图、收藏/在看/想看统计和“资料已连接”文案；评分统计放原生阅读面板。
- 操作：有真实可播放能力才提供播放/续播；当前真实目录没有可用源，所以只保留追番和有内容的“更多”，点击章节时准确说明不可播放。演示片仅在明确 fixture 模式下播放。移除章节列表、选择章节、播放源、页面返回和独立已看按钮；遥控器返回保持原生路径。
- 选集：一行四张完整 384×216 的 16:9 图，下面分两行放集号/集名；卡总高 304pt，间距 32pt，边缘可以露出下一张以提示横向浏览。有记录才显示进度，已看使用小勾；缺图保留固定几何与大号集数，不复用番剧横幅冒充分集图。当前沿用正篇章节，特别篇分组/多季选择未新增。
- 动效：章节由统一 UIKit 容器使用焦点协调器整卡缩放到 1.045 倍，图片描边/阴影短过渡；同一章节内容 revision 不重复重建。沿用可中断的视口弹簧和已成功图片保持/新图淡入；减少动态效果直接到位。长按为本集详情/弹幕匹配/已看菜单，VoiceOver 提供对应自定义操作；短按直接尝试播放。
- 简介移到可选择的阅读预览；全文在原生滚动面板按有限长度段落阅读。角色/制作人员各自横排；无数据不占整块空间。图片关联修正仅在实际有候选时显示于“更多”。

实际证据与限制见 CURRENT_STATE；self-made fixture 图片只验证布局，不作为真实分集图或实播证明。

<a id="history-apple-native-ui-history-a64d0728--2026-11-02--detail-002-完整封面首屏与下滚资料"></a>
## 2026-11-02 · DETAIL-002 完整封面首屏与下滚资料

用户明确否定 DETAIL-001 的紧凑首屏，最新要求覆盖它的首屏四卡与左侧信息布局。当前详情采用独立的完整封面舞台：

- 第一屏以横向大封面完整适配屏幕，不再套发现页的右上局部清晰/左侧磨砂布局；没有横图时只使用真实竖图居中适配，不拉伸或猜分集图片。标题Logo、评分/年份/类型/总话数、两行简介、最多六个标签与少量有效操作集中于底部安全区域。底部可读性渐变不是磨砂，最后一小段过渡到下方持续高斯背景。
- 首屏不露出选集。按下通过 NAV-001 公共原生容器连续滚动到选集，再向下到角色与声优、制作人员和 Bangumi 吐槽；上键返回上一行，回到首行恢复完整封面。选集/人物/吐槽使用公共容器的每节视觉停位（160pt），避免留下被切断的封面文字；不是各页 scrollTo 或延迟送焦点。
- 完整封面是第一内容 section 的非交互背景，与标题和操作共用同一滚动位移；它不会固定悬在后续页面上。根层在详情关闭局部清晰层，仅提供持续内容磨砂。普通首页/货架背景与菜单材质规则不变。
- 每话图片、图片失败回退、原生章节菜单与阅读面板沿用 DETAIL-001；真实分集图仍取决于本地Hub的TMDB配置，不把整部封面填到每话卡里。
- 吐槽为只读收藏短评，位于制作人员之后；三张左右的横向卡显示头像/昵称、有效评分、正文摘要、日期，选择后原生全文阅读，关闭恢复原条。靠近末端自动读取下一页，仍有实际可操作的更多/失败重试入口；空成功不画空架，失败不清空已展示评论。没有发表、回复或点赞入口。

证据与未验证项以 CURRENT_STATE / WORK_LOG 为准；真实Bangumi读取、self-made布局数据、Hub mock和真机分别记录。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--detail-003-十二项详情货架"></a>
## 2026-11-02 · DETAIL-003 十二项详情货架

- 保留完整大封面首屏。下方依次为选集、系列与多季（存在两部以上）、角色与声优、制作人员、Bangumi吐槽、更多推荐；空成功不留空架。
- 每栏预览最多12项；移除“全部N位”“更多吐槽”等独立加载按钮。统一使用发现页的末卡右键长按进度圆环与原生导航栈，短按不误入、返回恢复原末卡；VoiceOver保留“查看全部”操作。
- 全部页沿用TVContentWall网格和原生焦点，靠近尾部自动读取后续页，只有非聚焦加载指示/失败文本。失败保留旧内容和原游标，下键或重新进入重试，不创建焦点/视口延迟方案。
- 人物/公司图片190×238pt，以fit完整适配，不再裁切头脚/Logo；字段无效时选择有效中/小图，真正缺图使用轻量人像占位。人物姓名、职责/声优在图下。
- 吐槽416×216pt，正文最多三行、头像34pt、弱化底色，选择后仍打开原生全文阅读面板。
- 系列仅遍历明确的动画前传/续集关系，不按标题猜季数；按播出日期排序。推荐保留Bangumi返回顺序、排除当前番和已识别系列、去重并过滤非动画/NSFW。


<a id="history-apple-native-ui-history-a64d0728--2026-11-02--detail-004-最新详情及弹窗纠正"></a>
## 2026-11-02 · DETAIL-004 最新详情及弹窗纠正

本节覆盖DETAIL-003的选集12项预览、人物fit卡和窄高默认sheet。选集直接展示完整横排，无查看全部；其他资料栏维持12项与末卡长按。人物卡改紧凑方图fill，完整图片放人物页；角色/声优/制作人员可进入简介与关联动画，并逐层返回原卡。完整封面首屏资料和操作下移38pt，保持选集位于首屏之外。

预览右上封面使用原生图片几何动画扩展成详情完整封面，返回反向，减少动态效果直接切换；只移动图片，不把整页缩放当图片交接。沿用统一焦点公共祖先，不添加等待送焦点或手动滚动。短操作菜单统一整行白色焦点与内容适配面板，短评采用宽阅读布局、按正文适配高度；长文与表单使用有界阅读空间，覆盖所有应用sheet入口。保留原生sheet关闭/焦点恢复、系统输入、AVKit面板。追番状态为五种本机状态，不能暗示已写回Bangumi。


<a id="history-apple-native-ui-history-a64d0728--2026-11-03--detail-005-七图视觉纠正"></a>
## 2026-11-03 · DETAIL-005 七图视觉纠正

本节覆盖DETAIL-004对应视觉方案。封面交接只保留一张清晰位图，源矩形、左/下缘羽化和信息明暗一起变形；期间隐藏导航页面的重复图片/文字及头像，抑制该次发现页详情的系统push/pop，完成后交还页面。全屏几何忽略安全区，不出现向内缩进的硬边矩形；原生焦点/返回仍由NAV-001与NavigationStack拥有，减少动态效果直接导航。独立绘制，不引入上游Android实现。

详情静止首屏不把底部擦成灰色磨砂横条。向下导航时准备宽渐隐带，将封面底部与同图持续高斯背景衔接；下滚先准备渐隐，上滚等待公共容器实际停位完成回调，再0.15秒恢复原图；不增加焦点等待/手动滚动。右下显示真实Bangumi评分、评分人数和1～10分分布；无统计时不编造图表。

人物页图片/姓名/简介明确左对齐，完整阅读入口置于姓名简介下方，属于同一原生可选资料行；不另留漂浮在左侧的独立按钮。人物卡聚焦整卡白底、黑色姓名职责、3pt外框、阴影和1.065倍协调缩放，失焦恢复，角色/制作/声优共用；不使用白图上的低对比细描边作为唯一反馈。


<a id="history-apple-native-ui-history-a64d0728--2026-11-03--detail-006-原封面与遥控器返回"></a>
## 2026-11-03 · DETAIL-006 原封面与遥控器返回

最新三图覆盖DETAIL-005的底部渐隐策略：详情封面始终直接显示完整原图，不增加整幅压暗、底缘透明遮罩或跟随焦点/视口状态切换的磨砂条。下滚时完整封面随第一section自然离开，后续仍为普通高斯背景；不再给共享容器添加视觉落位回调。预览交接仅将源左/下缘羽化过渡到完全不透明的目标，不增加压暗副本。

资料与评分改为真正的左右分栏；左侧Logo/两行简介/标签限定宽度，右侧紧凑分布图与分数人数成组，存在统计时不重复显示小分数。文字使用投影、标签及按钮只使用局部背景，不能重新叠成整屏遮罩；操作下方保留88pt安全空间。

应用阅读面板、设置页及自绘播放器不再绘制只用于关闭的完成/返回/关闭按钮，遥控器返回走原生sheet/navigation或播放器既有exit路径。保存、配对、重试、重播、状态选择和取消已有匹配等改变状态的操作保留；不修改系统输入、AVKit的原生按钮。简介等阅读面板按内容有界计算高度，长文仍分段原生滚动，短文不再保留大块空白。


<a id="history-apple-native-ui-history-a64d0728--2026-11-03--detail-007-固定详情背景"></a>
## 2026-11-03 · DETAIL-007 固定详情背景

本节替代DETAIL-002/005/006关于封面随section滚走、停位后恢复遮罩的规则；DETAIL-006左右资料/评分和关闭按钮清理保留。

清晰封面属于固定全屏背景，只有资料、操作及后续货架由NAV-001原生容器移动。底缘从72%高度自然降低清晰图不透明度，底部保留12%；下层为同一位图、同一视口fit构图的真实高斯模糊，不使用灰黑渐变盖图或整幅压暗。内容背景持续保留图像色彩。竖图不裁切，模糊层也按相同fit矩形合成，不在两层之间另行缩放/平移。

公共容器既有onViewport在目标变化时触发背景交叉，向下450ms、向上340ms，不等待滚动停位；中断从原生presentation透明度接续。进入人物或阅读面板不会重启背景。减少动态效果直接更新；减少透明度使用实色底，布局/导航不变。背景没有独立焦点、滚动器、延时送焦点或完成等待。

清晰与模糊使用一次成功解码结果，先在有界640px视口画布准备高斯图，成功后原子发布两层。失败保留已有成功图片；完全无图时保留默认磨砂和全部操作。首页/货架图片交接仍只移动一张清晰图，目标羽化与详情一致，下方同图模糊同步淡入/返回淡出，避免交接结束跳色。模拟器录屏和真机结论分开记录。


<a id="history-apple-native-ui-history-a64d0728--infra-001--2026-11-03--刷新与缓存管理"></a>
## INFRA-001 · 2026-11-03 · 刷新与缓存管理

侧栏增加刷新本页，发现页另有推荐换一批；不复用系统播放/返回键长按。刷新保留原内容与稳定焦点，正在浏览时延后推荐/热门排序替换；失败时显示旧资料提示。详情更多面板可刷新资料。搜索空查询提供最近20条和原生管理面板。

我的增加缓存与同步，采用原生Form/Picker/确认面板，遥控器焦点由原生Cell负责；缓存清理不动进度、账号、人工修正或待同步事件。备份只处理普通设置。沿用NAV-001、持续磨砂与减少效果规则，不新增页面滚动器或延迟送焦点。实现范围见[INFRA-001](HISTORY.md#history-refresh-cache-sync-9e35544f)。


<a id="history-apple-native-ui-history-a64d0728--infra-002--2026-11-03--全自动刷新"></a>
## INFRA-002 · 2026-11-03 · 全自动刷新

用户最新截图否定侧栏两颗手动按钮，覆盖INFRA-001的相关入口：导航恢复仅账号与五个目的地，高度随行数收回；移除详情、账号、设置的手动资料刷新及发现/日历/搜索的整页重取按钮。配对重连、播放失败恢复、分页失败恢复和明确同步冲突选择保持各自业务语义。

冷启动和后台回到前台主动更新当前资料，绕过刷新时间戳与数据缓存；账号状态一并更新，已打开的条目详情按需更新。平时按新鲜度、跨天和网络恢复自动处理；失败后的冷却重试不受旧成功时间戳挡住。全部继续保留已显示内容、成功图片和NAV-001稳定焦点，不靠用户点刷新恢复。


<a id="history-apple-native-ui-history-a64d0728--infra-003--2026-11-03--数据新鲜度与系统返回"></a>
## INFRA-003 · 2026-11-03 · 数据新鲜度与系统返回

覆盖INFRA-002的“每次回前台强刷”和固定分钟扫描：按热播1小时/推荐12小时/日历6小时/账号5分钟/详情1小时分别更新，前台按到期与重试时刻唤醒。旧画面保持，后台新热播和栏目先保存，下一次安全进入发现页使用；返回详情/横幅焦点时不触发待发布列表替换。

根级onExitCommand只在侧栏打开时注册收起动作；关闭时为nil，让tvOS处理Menu/返回键回主屏幕，不退出进程。货架预览先收起；详情、播放器和系统面板仍按原层级返回；导航由头像或方向边界进入。不得用exit、私有API或手动终止应用代替系统行为。


<a id="history-apple-native-ui-history-a64d0728--2026-11-03--play-auto-001-自动准备与人工修正"></a>
## 2026-11-03 · PLAY-AUTO-001 自动准备与人工修正

真实条目点播放/续播/选集默认显示有界原生准备面板：当前找源/解析进度、失败说明和手动选择入口。准备完成由系统sheet关闭后进入AVKit；返回取消当前任务，不添加延迟导航/送焦点。手动入口仍可筛选全部源、核对作品与集号。播放器提供换源、下一集；失败先有限自动恢复，耗尽后可重试/尝试其他线路/手动修正。结束页的下一集由用户选择，不强制连播。普通材质、减少效果和NAV-001原生导航保持，未增加其他平台UI。

<a id="history-apple-native-ui-history-a64d0728--2026-11-03--ui-src-001-播放器与选源页重做"></a>
## 2026-11-03 · UI-SRC-001 播放器与选源页重做

用户截图指出播放器、自动准备和手动选源三页没有 tvOS 风格、排版散乱。本批只改 tvOS 视觉与焦点结构，不改变播放/源逻辑。

- 播放器：保留 AVKit 原生底部控制，不再自绘第二条底部控制栏。自定义层只保留顶部：`DOKI · 正在播放`、40pt 标题、集名、时间/状态；右上为源/弹幕状态和 84×68 的“弹幕 / 换源 / 下一集”操作按钮。时间文本单独保留 `player-clock` 标识，状态另起文本，避免暂停时标签变化影响媒体时钟断言。移除胶囊徽标与“按方向键…”教学文案。
- 自动准备：1280×820 面板内居中排版；标题、集名、三阶段指示（查询片源 / 解析线路 / 准备视频）、当前线路卡、候选前 3 条、手动/上次手动/重试/取消动作。候选为空时只显示查询进度，不铺空列表。
- 手动选源：改为“片源 → 作品 → 剧集”三步，顶部步骤指示；左侧 360pt 栏放当前线路、上次手动线路、记住/继续进度与已确认线路，右侧是两列片源卡或作品卡、三列剧集卡。去掉纵向堆叠的黑色胶囊按钮和系统 Toggle 大粉色条，改用带焦点描边的整卡/勾选行。
- 证据：`.local/artifacts/UI-SRC-001/player-final2.png`、`auto-student-2.png`、`manual-student-2.png`。仅模拟器截图；真实源、真机、完整辅助功能与观看距离未验收。广告水印属于视频画面，不是自绘 UI，未在本批去除。

<a id="history-apple-native-ui-history-a64d0728--2026-11-03--ui-src-002-ios-玻璃与高斯模糊重做"></a>
## 2026-11-03 · UI-SRC-002 iOS 玻璃与高斯模糊重做

用户明确要求“iOS 风格：高斯模糊背景、液态玻璃”，覆盖 UI-SRC-001 的平面控件方向。仅 tvOS；使用 SwiftUI 公开 `glassEffect`（tvOS 26+），不引入私有材质或参考项目代码。

- 背景：`GlassBackdrop` 读取当前条目的真实横图，做 52pt 高斯模糊、饱和度增强、粉色/蓝色光斑与暗角；sheet 使用 `.presentationBackground(.clear)`，让模糊图透出。顶层再压一条顶部暗渐变保证标题可读。
- 卡片：`GlassCard` 使用 `.regular` Liquid Glass + 白色 tint、内高光渐变与 0.22 白色描边；选源卡、作品卡、剧集卡、当前线路、上次手动、候选线路统一为玻璃卡。
- 按钮：`GlassActionButtonStyle` 使用 `.glassEffect(.regular.tint(...).interactive())`，焦点为白色 2pt 描边、1.035 倍缩放和粉色 tint；不再使用黑底胶囊或系统 `.plain` 焦点底板。
- 选源页：顶部步骤指示改为玻璃胶囊；筛选/搜索/集号输入放进 `GlassField`；左侧栏与右侧卡片都在同一张模糊背景上。
- 播放器：右上源/弹幕状态为小玻璃胶囊；弹幕/换源/下一集按钮使用玻璃 action 样式，保留 AVKit 原生底部控制。
- 自动准备：当前线路与动作按钮使用玻璃卡/玻璃按钮；三阶段指示保持文字+圆形，不再加实色底板。
- 证据：`.local/artifacts/UI-SRC-002/manual-bright.png`、`auto-bright.png`、`player-final3.png`。仅模拟器截图与两张非实网 UI 测试；真机、真实源、VoiceOver/减少透明度/浅色模式未验收，广告水印属于视频内容。

<a id="history-apple-native-ui-history-a64d0728--2026-11-03--ui-src-003-按-izuko-播放器选源面板重做"></a>
## 2026-11-03 · UI-SRC-003 按 izuko 播放器/选源面板重做

用户要求“看看 izuko 是咋设计这三个地方的，按照它的设计来”，覆盖 UI-SRC-002 的 iOS 玻璃方向。只读固定 izuko 提交的 Compose 设计，独立 SwiftUI 实现，不复制 AGPL 代码。

- 播放器（izuko `TvPlayerControlsOverlay` / `TvPlayerTopInfo` / `TvPillShell`）：左侧顶部改为大标题 + 集号 + 数据源名 + 时间/状态，右侧为系统时钟、弹幕状态和白色胶囊行（弹幕/换源/下一集）；胶囊未聚焦白 14%、聚焦白底黑字、1.03 倍缩放。AVKit 原生底部控制保留，这是与 izuko 自绘进度条唯一的刻意差异。
- 选源页（izuko `TvSourcePanelView` / `TvSourcePanelStyle`）：去掉彩色玻璃与模糊插画，改为覆盖在内容上的黑色半透明面板；标题缩小为 34pt，顶部步骤胶囊，左侧当前线路/上次手动/记住/继续进度，右侧片源/作品/剧集改为**单列行**（黑 38%、圆角 10、白描边 12%，聚焦白底黑字）；输入框黑 35%、胶囊按钮白 14%。
- 自动准备（izuko 播放器加载层）：黑色半透明面板 + 大标题 + 集名 + 三阶段指示 + 当前源行 + 玻璃前动作胶囊（黑白两档），不再使用彩色模糊卡片。
- 证据：`.local/artifacts/UI-SRC-003/player-izuko.png`、`manual-izuko.png`、`auto-prep2.png`。仅模拟器与局部真实源起播画面；真机、完整集、浅色/减少透明度/VoiceOver 未验收，视频内广告水印不属于 UI。

> UI-SRC-002 的 iOS 玻璃/高斯模糊方向由本条覆盖，仅保留为历史。UI-SRC-001 的平面方向同样为历史。

<a id="history-apple-native-ui-history-a64d0728--2026-11-03--ui-src-004-高斯模糊--霜面玻璃保留-izuko-排版"></a>
## 2026-11-03 · UI-SRC-004 高斯模糊 + 霜面玻璃（保留 izuko 排版）

用户最终要求“高斯模糊背景外加一些玻璃效果，反正就是要 tvOS 的样式”。本批保留 UI-SRC-003 的 izuko 紧凑布局，把黑色实底换成 tvOS 风格的模糊插画背景 + 霜面材质。

- 背景：当前条目横图做 46pt 高斯模糊、轻微饱和与暗角，sheet 透明；标题区再压一条暗渐变。没有高饱和彩色光斑，避免抢内容。
- 面板/行：`.thinMaterial` 霜面 + 黑色 16–22% 加深层 + 白 14–16% 细描边；卡片圆角 14，源/作品/剧集行圆角 10。聚焦仍是纯白底黑字，与 tvOS 焦点一致。
- 按钮：`.thinMaterial` 胶囊，未聚焦白字 + 白 18% 边；聚焦白底黑字、1.03 缩放。播放器右上胶囊同样材质。
- 布局：继续沿用 izuko 的紧凑标题、步骤胶囊、单列源/媒体行、左侧当前线路/手动记忆栏；没有回到两列大卡片。
- 整页模糊：sheet 仍是 1280×820，因此只在 sheet 内部放模糊底时，上下留白仍是清晰页面。`RootTabView` 在 `sourceSelection != nil` 时对根内容加 `blur(radius: 26)`（带减少动态效果判断），sheet 内外都由模糊层承接；sheet 自身继续保留薄材质行。
- 证据：`.local/artifacts/UI-SRC-004/player-thin.png`、`manual-rootblur.png`、`auto-rootblur.png`。仅模拟器截图；真机、完整集、浅色/减少透明度/VoiceOver 未验收，视频广告水印属于画面。

> UI-SRC-003 的黑色实底方向由本条覆盖，UI-SRC-001/002 同样为历史。

<a id="history-apple-native-ui-history-a64d0728--2026-11-03--ui-src-005-选源面板全屏化去掉卡片上下边界"></a>
## 2026-11-03 · UI-SRC-005 选源面板全屏化（去掉卡片上下边界）

用户用红框指出：即使给根页面加了 blur，1280×820 的 sheet 仍有自己的上下边缘，视觉上还是“中间一张卡片、上下另一套”。根因是模糊背景仍被固定在 sheet 内部；外层 blur 只能让卡片外的页面变糊，不能消除卡片边界。

- `RootTabView` 的 source selection 由 `.sheet` 改为 `.fullScreenCover`，去掉 `.dokiFormPresentation()` 的 1280×820 frame；`GlassBackdrop` 直接铺满 1920×1080，不再有 sheet 上下边缘。
- 手动选源内容限制在 1360pt 内容宽度居中；标题/侧栏/单列源行沿用 izuko 排版，行仍是 `.thinMaterial` + 暗层 + 白描边。
- 自动准备也全屏：模糊底铺满，内容居中，当前源行/胶囊按钮保留。
- 已验证：DEBUG 自动准备从全屏面板 dismiss 后能继续 present 播放器（`auto-to-player.png`，进入准备视频状态）。
- 证据：`.local/artifacts/UI-SRC-005/manual-narrow.png`、`auto-full2.png`、`auto-to-player.png`、`player-thin.png`。仅模拟器；真机、完整集、浅色/减少透明度/VoiceOver 未验收。

<a id="history-apple-native-ui-history-a64d0728--2026-11-03--ui-src-006-播放器操作移到进度条上方"></a>
## 2026-11-03 · UI-SRC-006 播放器操作移到进度条上方

用户截图指出播放器操作按钮在右上角不符合 izuko/电视习惯。izuko 的 `TvPlayerPillsRow` 位于进度条上方、左对齐；Doki 之前把同一组按钮放在右上。

- 播放器顶部只保留标题/集号/数据源/时间/状态与右上时钟、弹幕状态。
- 弹幕/换源/下一集改为底部左对齐胶囊行，位于 AVKit 原生进度条上方；为原生控制层预留 150pt 底部内边距，避免暂停时与原生进度/时间行重叠。
- 增加底部渐变 scrim，保证亮画面上的胶囊可读；胶囊仍是霜面材质、聚焦白底黑字。
- 与 izuko 的差异：izuko 用自绘进度条，胶囊距进度条约 16pt；Doki 保留 AVKit 原生底部控制，所以胶囊必须让出整条原生控制区，间距更大。
- 证据：`.local/artifacts/UI-SRC-006/player-pills-bottom.png`。仅模拟器；真机、完整集、弹幕/字幕叠加未验收。

<a id="history-apple-native-ui-history-a64d0728--2026-11-04--ui-src-007-播放器改用-avkit-原生控件"></a>
## 2026-11-04 · UI-SRC-007 播放器改用 AVKit 原生控件

用户给出 tvOS 系统播放器截图（底部细进度条、时间、右下白色圆形音频按钮），要求使用这种原生控件样式。上一版自绘胶囊再像也不是系统控件。

- 删除自绘的底部胶囊行、右上时钟/操作按钮和底部 scrim；播放进度、时间、音频路由、字幕/音轨都交给 `AVPlayerViewController` 原生控件。
- 弹幕 / 换源 / 下一集改用公开的 `AVPlayerViewController.contextualActions`（tvOS 15+）：系统在控制层出现时把它们渲染在进度条上方，使用系统胶囊、焦点、按压与自动隐藏；不再由 SwiftUI 自绘。
- 顶部只保留非交互的作品名/集名/数据源和时间状态文本；`player-clock` 仍作为无障碍标识保留，`弹幕已加载` 状态仍显示。
- 控制层收起时，自定义动作随系统一起隐藏，右下只留下系统音频路由按钮；这与截图里的 tvOS 控件一致。
- 证据：`.local/artifacts/UI-SRC-007/player-native-actions.png`（控制层出现，系统 contextual actions 在进度条上方）、`player-native-final.png`（控制层收起，右下系统音频按钮）。仅模拟器；真机、完整集、遥控器逐项操作未验收。

<a id="history-apple-native-ui-history-a64d0728--2026-11-04--ui-src-008-原生圆形操作按钮"></a>
## 2026-11-04 · UI-SRC-008 原生圆形操作按钮

UI-SRC-007 先用了 `contextualActions`：系统把它渲染成带文字的胶囊，而且控制层收起后消失，和用户给的“白色圆形按钮”不一致。

- 改用 `AVPlayerViewController.transportBarCustomMenuItems`（tvOS 15+）放入三个 `UIAction`：弹幕/换源/下一集。AVKit 自己把它们渲染成 **66×66 原生圆形按钮**，排在进度条上方右侧，与系统音频路由圆钮同一行；不使用任何 SwiftUI 自绘按钮。
- 控制层出现时是“弹幕 / 换源 / 下一集 / 音频”四个圆钮，下面是系统进度条和时间；控制层收起后随系统隐藏。
- 新增 `App/tvOSUITests/NativePlayerControlsUITests.swift`：断言这三个 native cells 存在并截图；模拟器实测通过。
- 证据：`.local/artifacts/UI-SRC-007/player-native-2s.png`（四个圆钮 + 系统进度条），测试结果 `NativePlayerControlsUITests` 通过。

<a id="history-apple-native-ui-history-a64d0728--2026-11-04--ui-src-009-播放器内换源--精简源列表"></a>
## 2026-11-04 · UI-SRC-009 播放器内换源 + 精简源列表

用户指出两件事：换源不应退出播放器；手动源页内容太多，应按可播放性分组，不可用行放底部并压黑。

- 播放器内换源：`PlayerSourcePicker` 作为 `.sheet` 浮在正在播放的 `PlayerScreen` 上（760×520、ultraThinMaterial、圆角 24），视频继续留在后面。选择片源后调用 `resolveInlineSource` 解析当前集，`PlayerScreen` 用 `activeRoute` 在原 `AVPlayer` 内 `load` 新地址，不 dismiss 播放器。
- 精简源列表：删除当前线路/上次手动/记住/继续进度/步骤器/作品/剧集编辑等侧栏与向导；只保留“筛选 + 分组源列表”。可播放（当前线路或最近成功）在最上，未测试居中，不可用（不支持/停用/熔断/连续失败）在最后；不可用行黑底、低对比文字、不可聚焦。
- 初始手动选源也使用同一 `SourceListPicker` 全屏列表；自动准备页仍保留候选/当前线路，以便自动搜索失败时手动选源。
- 代价：手动源页不再支持修正作品名/集号，按当前 Bangumi 作品名和集号自动匹配；匹配不到时错误显示在该源行下方。
- 证据：`.local/artifacts/UI-SRC-008/inline-picker2.png`（播放器内小玻璃换源）、`manual-lean.png`（精简源列表）。`NativePlayerControlsUITests` 两个测试通过（原生圆钮、播放器内 picker）。


<a id="history-apple-native-ui-history-a64d0728--2026-11-04--ui-src-010-换源确认与准备状态"></a>
## 2026-11-04 · UI-SRC-010 换源确认与准备状态

覆盖 UI-SRC-009 的小面板与自动匹配兜底：播放器上方使用 1420×840 宽幅原生双栏列表，左侧源目录，右侧站点作品与按线路分组的剧集；作品名可编辑，确认后解析。普通字号至少22pt、源行27pt、面板标题42pt，原生List负责焦点与滚动。无重复关闭按钮，遥控器返回恢复播放器。历史成功不表示当前集可播；近期失败仍能手动重试。跨源进度默认从头，用户确认时间轴一致才沿用。

准备页使用左右作品/状态分栏、单一进度指示与原生手动/失败重试按钮；不以候选存在推测解析阶段、不用旧绑定假装当前正在连接的资源。失败不转圈；切手动作废自动查询结果。无嵌套页面滚动、延迟送焦点或自绘播放器控件。减少透明度为蓝灰实色，普通模式延续真实高斯背景和系统材质。


<a id="history-apple-native-ui-history-a64d0728--2026-11-04--ui-src-011-播放器换源必须使用系统弹出菜单"></a>
## 2026-11-04 · UI-SRC-011 播放器换源必须使用系统弹出菜单

用户以AVKit音频菜单截图纠正UI-SRC-010：播放器内换源使用真正的 `transportBarCustomMenuItems` / `UIMenu` / `UIAction`，由系统绘制450pt级紧凑面板、透色视频材质、分组、白色焦点条与当前资源勾选。删除1420×840自绘换源sheet及其背景/描边/进度按钮；首次播放的独立人工修正页不冒充播放器菜单。

AVKit公开菜单支持一层displayInline分组，片源/作品/线路按阶段更换内容，选择后遵循原生收起行为；顶部显示查询与下一步确认提示，再打开换源可继续。返回键先收起原生菜单，保持视频；不模拟方向事件、不靠延时重开菜单、不修改系统层级。状态勾选对应当前播放资源，跨源进度选择用原生菜单状态。材质和减少效果交给系统。详见[Apple AVKit说明](https://developer.apple.com/documentation/avkit/avplayerviewcontroller/transportbarcustommenuitems)。


<a id="history-apple-native-ui-history-a64d0728--2026-11-04--ui-src-012-准备页也统一原生菜单"></a>
## 2026-11-04 · UI-SRC-012 准备页也统一原生菜单

覆盖UI-SRC-010双栏准备页，以及UI-SRC-011仍保留的首次播放双栏修正页：左上仅片名与集数，中央仅系统进度指示/当前状态；删除DOKI介绍、说明段落、查询计数和粉色动作。右下“片源”为UIKit原生玻璃按钮，选项、失败重试、人工作品/线路/集数均在系统UIMenu中，不重新打开大面板。原生按钮/菜单有独立焦点、勾选与材质，普通页继续实际高斯背景，减少透明度使用既有蓝灰实色背景。

尚无媒体URL时不创建空AVPlayer冒充系统播放器；等待信息是应用状态，操作菜单使用系统控件。应用拥有UIButton与公开contextMenuInteraction，因此可使用keepsMenuPresented/updateVisibleMenu承接查询结果；不将该能力外推为AVKit内的任意菜单连续留屏。菜单关闭时UIKit处理返回；无菜单时返回取消准备页。选择手动先取消自动查找，重试自动先清理人工查询，避免旧结果接管播放。


<a id="history-apple-native-ui-history-a64d0728--归档的根规则视觉批次原文"></a>
## 归档的根规则视觉批次原文

以下原文原位迁出AGENTS，当前规则已在有效UI规范合并：

- 2026-10-30 用户最新三图纠正：普通背景为蓝灰色和彩色晕染磨砂，不能压成近黑；导航为通透大圆角侧栏与白色胶囊选中条，普通操作继续平面控件。磨砂限于导航面板和普通页面背景，打开菜单不得模糊/遮挡右侧横幅、文字或海报。自绘按钮不得再套 tvOS `.plain` 系统焦点底板，避免重复胶囊、放大遮字。保留系统播放器/输入/面板的原生行为，不以模糊或渐变冒充材质。
- 2026-10-30 最新四图纠正：普通背景磨砂持续开启，只有横幅封面和前景海报保持清晰；菜单不改变背景材质。货架标题复用首页 Logo/文字组件，海报底部只留番名。当前货架横幅的触发、换卡、返回与分轨时序先对齐 izuko，再微调；其他页面仍独立设计，不引入 Android 平台实现。
- 2026-10-30 追加两图纠正：文字区和货架背景必须能看出真实高斯模糊，不能用灰色羽化盖住清晰原图；横幅展开/收起增加连续位移与弹性动效，遥控器上键返回上一行；卡片焦点需要明显整卡放大与清晰描边，不能被转场来源裁剪。


<a id="history-apple-native-ui-history-a64d0728--归档的旧rework视觉验收条目"></a>
## 归档的旧REWORK视觉验收条目

从ACCEPTANCE迁出，以下未勾选项是旧计划，不是当前验收条件：

<a id="history-apple-native-ui-history-a64d0728--rework-004-焦点与背景专项"></a>
### REWORK-004 焦点与背景专项

- [ ] 深色普通背景有蓝灰亮度与内容色，发现页滚离横幅后不变成黑底。
- [ ] 透色大圆角导航、胶囊焦点条与原有上/左呼出、右/下离开行为一致；磨砂仅覆盖侧栏，右侧横幅/文字/海报无额外模糊或蒙层。
- [ ] 筛选、日期、设置行、弹幕与源选择聚焦时只有一套焦点形状，无额外白色胶囊遮字；检查相邻项边界与浅/深色。


<a id="history-apple-native-ui-history-a64d0728--rework-005-首页与货架专项"></a>
### REWORK-005 首页与货架专项

- [ ] 首页只有“立即播放”，未登录没有继续观看；页点居中，无来源标签/数量/左右箭头教学。
- [ ] 首次选择在当前货架上方预览，不改变热门身份；焦点保留原海报，再次选择详情及返回正确，菜单键收起预览。
- [ ] 头像昵称胶囊原位展开/收回；下方隐藏后左边缘仍能呼出；连续快速方向键可中断，不影响右侧清晰度。
- [ ] 浅/深色、减少动态效果/透明度分别检查；真实横幅与缺图都有可读回退。模拟器证据不代替真机遥控器/帧率或实播。


<a id="history-apple-native-ui-history-a64d0728--rework-006-持续磨砂与-hero-专项"></a>
### REWORK-006 持续磨砂与 Hero 专项

- [ ] 首页、货架与详情文字区持续磨砂，清晰横幅限右上区域；菜单开合不改变背景；浅深色/减少透明度分别检查。
- [ ] 首次确认按上方行/背景/文字三轨呈现，焦点行在简介下方，上方旧行文字不可残留；中途返回能反向结束，不进入详情。
- [ ] Hero 内换焦点直接换横幅/Logo；再确认进详情、返回保留 Hero 与原焦点，再返回恢复货架。
- [ ] 首页与 Hero 标题同一 Logo/缺图回退组件；普通海报下方只有番名。
- [ ] 截图、模拟器录屏和 Android 对照录屏分开记录；未做逐帧对照不得声称动画完全一致，真机性能仍需独立验收。


<a id="history-apple-native-ui-history-a64d0728--rework-007-高斯位移动画与焦点专项"></a>
### REWORK-007 高斯、位移动画与焦点专项

- [ ] 正常首页文字区真实高斯模糊，清晰封面仅在右上；货架后方无清晰轮廓或灰圈，缺横幅不丢模糊底色。
- [ ] 展开、收起有连续货架位移、文字位移与淡入淡出；录屏中没有单帧插入/删除整块占位；中途反向可用。
- [ ] Hero 内上下能切到上一/下一行并保留列；第一行上键回首页；左右换卡、左边缘导航、详情返回正确。
- [ ] 聚焦卡片比相邻卡片明显变大（几何验收至少 10%）、整张图和完整白边可见；放大不遮字、不被转场或货架裁掉。
- [ ] 浅深色、减少动态效果/透明度、真图/缺图分别记录；模拟器不代替真机性能验收。



<a id="history-acceptance-c762fd72"></a>

## 原文件：docs/development/ACCEPTANCE.md

<a id="history-acceptance-c762fd72--首版验收与证据清单"></a>
# 首版验收与证据清单

> 2026-11-03 ADR-047最新修订优先：用户要求电视独立运行，无必需Hub。电视直接承担账号/源解析/服务鉴权/弹幕与本地同步；下文Hub、配对、relay、数据库及跨设备秒数方案为迁移前实现/规划，不再作为本轮运行依赖。执行与验收调整见[独立接入方案](HISTORY.md#history-izuko-integration-plan-d51299d9)。当前已完成TV-DIRECT-001独立实现及局部真实接口/模拟器实播，详见CURRENT_STATE与WORK_LOG；不构建/安装实体机，不将短时播放等同完整首版验收。

> 当前清单按ADR-047只验收独立tvOS客户端，旧Hub条目属历史范围；iPhone/Mac 客户端后置。未勾选代表尚未验证。当前实际结果见 [CURRENT_STATE](HISTORY.md#history-current-state-f2c2031a)。局部 build、fixture 或模拟器结果不自动勾选首版验收项。

<a id="history-acceptance-c762fd72--0-每批ui变更的原生呈现验收"></a>
## 0. 每批UI变更的原生呈现验收

以下适用于Codex、DeepSeek和其他开发者。只验本批影响范围，不将局部通过等同首版关闭；未执行的项目保持未验。

- [ ] 动手前给出场景对应的系统API、复用文件及必要自定义边界，实际实现与[唯一有效UI规范](HISTORY.md#history-apple-native-ui-df35de7f)一致。
- [ ] 原生控件及其呈现宿主均符合场景；没有以自绘sheet/圆角Material卡片替代播放器菜单，没有只凭使用List/按钮就判原生菜单合格。
- [ ] 在模拟器实际打开并查看本批所有相关入口最终截图，比较用户参考的层级、位置、密度、尺寸及焦点，记录截图路径。工具不能看图时标未验。
- [ ] 遥控器可达、选择、菜单关闭、页面返回与焦点恢复通过；没有重复焦点底板、额外放大或自绘关闭按钮。
- [ ] 加载/成功/空/失败/重试/取消可恢复，人工选择废弃自动任务，旧结果不接管播放；系统限制按当前SDK核对并报告。
- [ ] 浅/深色、长标题/缺图、减少效果与辅助功能按本批影响范围记录；应用fixture开关和真实系统设置分开报告。
- [ ] 动效检查使用限时录屏；build、元素存在、模型自评、截图和实播证据分别报告，不相互替代。纯规则文档修改只验文档，不虚增UI通过项。

<a id="history-acceptance-c762fd72--1-工程与界面"></a>
## 1. 工程与界面

- [ ] 仅 tvOS 工程可重复生成、构建和启动；没有额外 iPhone/Mac target，命令、scheme、destination 和签名方式已记录。
- [ ] tvOS 收起式侧栏/原生焦点、遥控器选集/源/弹幕操作和返回恢复可用。
- [ ] TV 完整发现、追番、日历、搜索、我的/设置、详情/选集和播放器，不止占位入口。
- [ ] 左上角头像/收起式透色磨砂导航与白色焦点条；系统菜单/玻璃按钮按当前原生组件契约，普通内容不全部玻璃化。
- [ ] 边缘方向呼出、侧栏切换/收起、内容焦点恢复；热门自动/手动轮播、暂停/恢复、离线保留与辅助功能分支可用。
- [ ] 浅/深色、长标题/缺图、空列表、动态字体、减少透明度/动态效果与高对比度均可用。
- [ ] 快速进入/返回、刷新晚到图片、重复选择不会串条目、闪空或抢焦点；录屏证明中断行为。
- [ ] 内容布局符合Doki当前规范；用户明确给出的系统菜单/控件参考须匹配相应原生组件与呈现，不能以主观美化替代。
- [ ] 非首集打开操作/匹配面板后仍作用于原章节；焦点离开卡片不改变业务目标；快速返回/切页取消旧焦点和详情转场任务。
- [ ] 发现页至少三条连续货架，普通/展开模式一次 Up/Down 只换一行并保持列，反复往返不丢焦点；未展开预览时从首行 Up 能恢复横幅焦点。
- [ ] 搜索改词后分页从新关键词第一页开始；清空关键词重置分页，空页终止“载入更多”；稀疏目录刷新保留已加载资料。

<a id="history-acceptance-c762fd72--2-播放源与状态"></a>
## 2. 播放、源与状态

- [ ] 固定正确章节映射，真实单源完成一集；TV 的设备、系统、编码/封装与网络都记录。
- [ ] 首/中/尾 seek、暂停/继续、退出重开续播、后台/前台恢复正确。
- [ ] direct 与 relay 的失败阶段可区分；过期地址可复验，切源次数有界，取消后旧任务不恢复播放器。
- [ ] 不同剪辑源不静默按相同秒数续播，手动修正路径可操作。
- [ ] 订阅更新保持内部源 ID、手动偏好和映射；不兼容条目禁用并解释原因，快照可回滚。
- [ ] 原生字幕/音轨可切换；PiP/AirPlay 在可用设备和网络验证恢复，未测能力有明确边界。

<a id="history-acceptance-c762fd72--3-登录与同步"></a>
## 3. 登录与同步

- [ ] 所有者一次性登记、电视配对批准/领取不可重放，六位码不独立授予访问权限。
- [ ] Hub 轻量网页允许普通浏览器辅助配对和邮箱/密码/验证码登录，无需另一 Doki App 或 OAuth 应用密钥；LAN/VPN 可达、CSRF/一次性凭证验证、App/日志无上游 token；真实账号完整链路通过。
- [ ] token 刷新串行并原子保存；授权失效暂停回写，设备撤销使其会话失效。
- [ ] 主动回看允许进度变小；旧 epoch/乱序/重复事件不覆盖新会话。
- [ ] 手动取消已看之后，旧自动完成和旧 outbox 重试不把它改回。
- [ ] 手动已看/未看参与本机续播选择；演示进度重置不删除真实记录，fixture 测试的本地配置与正常使用隔离。
- [ ] Bangumi 登录过期与设备配对失效按错误码分别处理；解绑期间旧收藏响应返回状态冲突，不清除仍有效的设备配对。
- [ ] 事务回滚、并发提交与同步分页不丢变更；游标过期重建快照保留未确认事件。
- [ ] Bangumi 真实单集 PUT 与批量 PATCH 契约通过；失败/冲突可重试或选择保留状态。

<a id="history-acceptance-c762fd72--4-弹弹play与渲染"></a>
## 4. 弹弹play与渲染

- [ ] Doki 自己的 AppId/AppSecret 已配置；未配置、403、额度和业务错误分别展示，未借用参考项目凭据。
- [ ] 签名测试区分 SHA256 二进制 Base64、HMAC 和 hex；Path 不含 query；日志脱敏。
- [ ] 302 加速域名与重定向有限，鉴权头不泄露到未批准 origin。
- [ ] Bangumi 条目映射失败/错误时可手动选正确弹幕库；源剪辑偏移独立存储。
- [ ] int64 ID 不经过 JS 浮点精度损失；非法 p、未知模式、重复 cid、超大文本被受控处理。
- [ ] 滚动/顶部/底部、开关、密度、字号、透明度、区域、偏移在 TV 均可用遥控器操作。
- [ ] pause、seek、倍速、切集、切源、后台返回与窗口尺寸变化后按媒体时间重新定位，不补跑墙钟积压。
- [ ] 弹幕避让黑边、字幕和系统控件；密集时有确定性降密度，记录帧率和峰值内存。
- [ ] 弹幕服务超时/无数据/未配置时视频正常起播，已有内容不被错误清空。
- [ ] PiP/AirPlay 不带自绘弹幕的边界准确，正常播放恢复后重新定位；没有引入烧录。
- [ ] README 与关于页有“弹弹play开放弹幕网络”和官网来源，TMDB 署名符合当次要求。

<a id="history-acceptance-c762fd72--5-部署与恢复"></a>
## 5. 部署与恢复

- [ ] LAN 域名/TLS/DNS/实际媒体吞吐验证；VPN 若启用再验证其路由和重叠网段；未把 Hub API 开到公网。
- [ ] provider/浏览器/媒体/图片所有出站走同一政策；私网、IPv6、DNS 变化和重定向绕过测试通过。
- [ ] API/Worker readiness、超时回收、进程重启与断连取消正确。
- [ ] 数据库/密钥恢复实际演练，Redis 丢失不丢已确认进度与 outbox。
- [ ] 用户实际设备安装/更新可重复，卸载与数据清理范围明确；未承诺未经验证的签名有效期。

<a id="history-acceptance-c762fd72--6-证据粒度"></a>
## 6. 证据粒度

| 证据类型 | 可以证明 | 不能据此宣称 |
|---|---|---|
| 文档检查 | 链接/表格/示例结构有效 | 工程可运行、API 可用 |
| Fixture/领域测试 | 固定输入和特定并发场景正确 | 源站当前存活、账号授权成功 |
| Build | 目标配置通过编译/链接 | 真机可安装或完整播放 |
| 截图 | 当前画面/层级/材质表现 | 动画可中断、持续帧率达标 |
| 录屏/性能记录 | 指定设备场景的交互、动画和时间轴 | 所有设备/所有源全部可用 |
| 真实 API/完整集播放 | 当时账号、源、设备和网络上的结果 | 外部站点长期稳定或大样本成功率 |

证据建议保存在被忽略的 `.local/artifacts/<任务ID>/<日期>/`，交接文档写文件位置与摘要，不提交含 Cookie、账号标识或带签名 URL 的原始日志。需要版本化的 fixture 必须自造或脱敏且来源允许。

<a id="history-acceptance-c762fd72--7-验证记录模板"></a>
## 7. 验证记录模板

```text
任务 ID / 实现版本：
时间 / 操作者：
平台 / 设备 / OS / SDK：
网络 / Hub / provider 版本（脱敏）：
实际命令或操作步骤：
预期结果 / 实际结果：
证据文件与必要指标：
未验证项 / 已知限制 / 下一步：
状态：not_started / in_progress / implemented_unverified / verified / blocked
```

首版关闭 QA-001 前逐项记录实际结果；某能力不支持时写明经过验证的产品边界，不能直接删去需求或把空白格当作通过。

> 旧REWORK视觉验收条目已归档至[设计历史](HISTORY.md#history-apple-native-ui-history-a64d0728)；当前使用本文原生UI验收和[有效规范](HISTORY.md#history-apple-native-ui-df35de7f)，不恢复旧放大比例/面板。

<a id="history-acceptance-c762fd72--5-网络与公开数据"></a>
## 5. 网络与公开数据

- [ ] 无 Hub 时官方连接失败可切镜像/自建；4xx 不误判为线路故障；带账号凭证的请求不经过第三方镜像。
- [ ] 图床随当前线路映射，切换线路后旧快照图片可重新加载；失败保留旧图。
- [ ] Apple TV 真机与大陆网络记录首屏回落耗时、镜像延迟和失败恢复；不以本机透明代理结果代替。


<a id="history-acceptance-c762fd72--net-002-网络补充验收"></a>
## NET-002 网络补充验收

- [ ] 大陆实际 Apple TV 网络：分开记录 Bangumi 官方/镜像的首屏与回落时间，包含冷启动、缓存启动与重复样本；不得用主机代理样本替代。
- [ ] TMDB 两图床任一失败时仍能显示横幅/Logo；快照旧域名继续可读，失败保留已显示图片；Hub 与 API 凭据请求不受图片路由影响。
- [ ] 映射表 CDN 不可用/返回 HTML/落后表时回落；本地过期表不等待刷新，失败不清空；同一轮多条目只下载一次。

以上实现及局部测试状态见 CURRENT_STATE / WORK_LOG；未将模拟器或 fixture 结果扩大为真机、裸网或统计性能验收。


<a id="history-acceptance-c762fd72--net-003-ech-补充验收"></a>
## NET-003 ECH 补充验收

- [ ] 大陆真实 Apple TV：分别记录自动与仅 ECH 的冷/热启动、首次配置下载、封面和搜索；记录网络、系统、样本与失败恢复。
- [ ] 仅 ECH 必须确认 TLS ECHAccepted；配置不可用/被拒/超时不降级，自动模式可回落；不把普通代理成功记为 ECH 成功。
- [ ] 配置合并下载、刷新/失败退避、已验证 retry config、地址清单异常/不可用、取消与设置切换的旧任务隔离均有证据。
- [ ] 镜像无账号凭据，ECH 真实域名验证、重定向/Cookie/代理认证隔离；图片路由在 View 首次请求前安装，TMDB/Hub/播放器不受影响。

当前主机/模拟器与构建结果见 CURRENT_STATE / WORK_LOG；本轮不勾选真机/大陆裸网项。


<a id="history-acceptance-c762fd72--nav-001-原生焦点视口替换验收"></a>
## NAV-001 原生焦点/视口替换验收

- [ ] 五个根页及详情使用同一原生内容容器，方向回调只消费一次；没有旧 spacer/scrollTo/定时送焦点同时介入。
- [ ] 三行普通/展开模式逐行往返，短行夹列；横向翻页后跨行保持可见列；快速反向/持续按住不丢焦点。
- [ ] 侧栏关闭、切页后返回、详情返回到来源卡片；日期/筛选恢复具体控件；普通首行返回横幅再下移到首卡。
- [ ] 系统搜索键盘、章节操作、外观选择与海报上下文菜单可进入/返回；弹窗期间章节身份正确。
- [ ] 浅深色、减少动态效果/透明度、真图/缺图分别记录；卡片整卡放大、描边和屏幕边界检查通过。
- [ ] 有限时录屏证明运动连续性；模拟器结果不替代真机遥控器/触控板、VoiceOver、性能或真实播放验收。

当前分阶段结果见 CURRENT_STATE / WORK_LOG；上面保留真机综合验收门槛，不以局部模拟器结果统一勾选。


<a id="history-acceptance-c762fd72--disc-001-发现页内容验收"></a>
## DISC-001 发现页内容验收

- [ ] 上海季度跨月/跨年、未播过滤、少量评分置信度、完结正篇日期、动画系列/前作与跨栏去重有领域测试。
- [ ] 六固定栏目和两周专题数据独立；普通行最多十二部、过薄隐藏；官网热播来源和顺序保留。
- [ ] 一次预览展示理由/前作、再确认进详情；八行连续上下、横向行尾全部列表、筛选/空结果和返回恢复有 tvOS 模拟器证据。
- [ ] 浅深色、减少动态效果/透明度、缓存恢复和浏览期间替换隔离分别记录。
- [ ] 直读真实接口与 Hub SafeFetcher 出站独立记录；候选池有限、标签不完整和缺关系不能保证绝对系列独立等边界明确。
- [ ] 真机远距离阅读、遥控器手感、VoiceOver 和性能单独验收；内容浏览不证明播放可用或真实账号同步。

本批模拟器与网络证据见 CURRENT_STATE / WORK_LOG；保留真机综合门槛。


<a id="history-acceptance-c762fd72--disc-002-预览与行尾入口"></a>
## DISC-002 预览与行尾入口

- [ ] 预览横幅时当前栏目标题隐藏，简介不重叠；关闭预览恢复标题。海报行靠近屏幕底部，整卡放大与两行番名不裁切。
- [ ] 没有独立“查看全部”大卡片；末卡连续右键长按圆环填满进入列表，松开取消且短按不累积。
- [ ] 上下/左键、菜单、离开页面与后台取消旧动作；完成只进入一次，列表返回恢复原末卡。
- [ ] 浅/深色及减少动态效果/透明度保留可读性和可取消进度，辅助功能直接操作仍可用。
- [ ] 模拟器截图、限时录屏与操作结果分别记录，Apple TV 真机长按/触控板/VoiceOver 另验收。


<a id="history-acceptance-c762fd72--disc-003-今日放送双图历史disc-004已取消展示门槛"></a>
## DISC-003 今日放送双图（历史；DISC-004已取消展示门槛）

- [ ] 两张封面实际解码且尺寸/方向合格；无图、错误方向、图片失效不作为新合格条目发布。
- [ ] 首页与该栏全部列表使用相同门槛；旧快照未验证行不漏出，换URL不能沿用旧证明，成功记录可恢复。
- [ ] 元数据先补图、瞬时失败保留同地址成功图；浏览时不抢焦点；不删除日历、收藏与进度。
- [ ] 真实下载/解码与tvOS列表/预览/返回分开记录；真机/Hub网络/播放不因本批图片检查成为已验收。


<a id="history-acceptance-c762fd72--disc-004-完整目录缩放与动效列表范围由disc-005覆盖"></a>
## DISC-004 完整目录、缩放与动效（列表范围由DISC-005覆盖）

- [ ] 原生焦点1.06倍、白边清楚，预览底部不裁切；快速反向与追加分页不跳到旧动画终点。
- [ ] 普通全部列表读取完整公开动画目录，向下自动加载超过首页候选；排名后有日期/年份续接，去重及安全过滤不破坏游标。
- [ ] 筛选作用于数据源，旧回复不能覆盖新筛选；错误保留已加载内容并可重试同offset；后续页详情返回保持原卡。
- [ ] 今日首页货架与全部列表均包含所有当天条目、包括缺图/无评分，超过12部也完整显示；补图失败不阻止展示。
- [ ] 真实分页/深offset、模拟器第三页/缺图/浅色减少效果和限时动效录屏分开记录，真机性能/遥控器另验收。


<a id="history-acceptance-c762fd72--disc-005-栏目范围与默认视觉"></a>
## DISC-005 栏目范围与默认视觉

- [ ] 普通发现栏各12部真实合格作品；今日超过12部/缺图也全部显示，末卡右键长按不出现全部列表。
- [ ] 查看全部保持原栏目标题/日期/题材/评分人数/系列/完结条件，包含首页12部；不混入无关目录，不受首页池数量限制。
- [ ] 搜索1000窗口连续分割，无安全过滤游标偏移；同页错误重试、过期回复与离页取消保留列表。
- [ ] 删除筛选、计数/说明/加载按钮，底部仅动画自动加载，后续页详情返回原卡；失败重试仍可操作。
- [ ] 普通页面无已激活横幅时使用原创默认高斯背景；激活/退出横幅切换正确，菜单不影响材质。
- [ ] 紫色强调统一#FB7299，官网轮播八部，显示真实在看人数；浅深色/减少效果与模拟器截图/限时录屏分开记录，真机另验。


<a id="history-acceptance-c762fd72--disc-006-有界整行批次与事实动画"></a>
## DISC-006 有界整行批次与事实动画

- [ ] 按原生实际列数每批至少两行、未结束不显示新残行；零散/重复/不合格结果继续缓冲。
- [ ] 上游结束或1000原始结果限制时停止、最终残行不填假数据；失败保留旧行/缓冲并重试失败页，离页旧回复无效。
- [ ] 预览使用当前真实评分人数/排名/在看，未知省略；旧reason不再显示门槛区间/通用评价。其他来源与账号状态文案按实际模式判断。
- [ ] 默认↔番剧背景连续双向交叉淡化，旧层完成退出，晚到图片/连续换卡不能覆盖当前意图；减少动态效果/透明度正确。
- [ ] 领域/模型、真实API样本、tvOS截图与限时录屏分别有证据，真机手感/性能不因模拟器通过而关闭。


<a id="history-acceptance-c762fd72--disc-007-横幅内容换图回归"></a>
## DISC-007 横幅内容换图回归

- [ ] 首页轮播/货架预览A↔B的新图叠入期间旧画面保持，不能出现页面底色闪帧或占位图。
- [ ] 连续快速反向从当前混合画面接续，旧回调不删除新画面，快照有界并释放。
- [ ] 待补横图不触发默认退出，确知缺图/退出才淡回默认；减少效果与旧详情/焦点返回正常。
- [ ] 固定素材前后录屏与图像采样分别记录；网络图片/真机性能不因模拟器fixture通过而关闭。


<a id="history-acceptance-c762fd72--detail-001-历史详情专项首屏由detail-002替代分集图门槛保留"></a>
## DETAIL-001 历史详情专项（首屏由DETAIL-002替代，分集图门槛保留）

以下为完整关闭门槛，模拟器/fixture/真实API结果分别见CURRENT_STATE和WORK_LOG，不自动代表真机通过。

- [ ] 真实番剧首屏四张完整16:9独立分集图和卡名；Logo/短简介/操作有统一对齐，缺图不跳尺寸、不重复使用整部横幅。
- [ ] 真实TMDB凭据由Hub取图；按Bangumi章节ID/明确季集映射绑定，跨季、偏移、缺图、歧义和失败回退有证据。
- [ ] 遥控器快速左右/反向、上下区域、长按/阅读/更多、无源弹窗和播放器返回不丢原集，焦点放大不裁切；录屏与真机手感分别记录。
- [ ] 浅深色、减少动态效果/透明度、远距离阅读和完整VoiceOver检查；没有技术提示、重复入口或无实际内容的操作。

当前真实分集图与Apple TV真机未验；特别篇分组/多季选择未增加，不纳入已完成能力。


<a id="history-acceptance-c762fd72--detail-002-完整封面与吐槽专项"></a>
## DETAIL-002 完整封面与吐槽专项

- [ ] 首屏完整大封面、底部Logo/资料/两行简介/标签/有效操作，不露选集；缺图不伪造，不裁掉封面左右或拉伸竖图。
- [ ] 下键连续滚到选集/角色声优/制作/吐槽，上键逐行返回且恢复完整封面；快速反向、面板关闭、详情返回原卡和减少效果录屏分别记录。
- [ ] 真实匿名吐槽、昵称/评分/日期/全文与关闭后原条恢复；短页游标/去重/旧页/失败保留有测试，分页与更多/重试可用，没有写入或虚构评论。
- [ ] 浅深色与减少效果、远距离阅读/完整VoiceOver/Apple TV真机手感/帧率独立验收；模拟器或self-made场景不代替完整首版通过。


<a id="history-acceptance-c762fd72--detail-003-详情货架整理专项"></a>
## DETAIL-003 详情货架整理专项

状态`implemented_unverified`，仅tvOS + 必要Hub。验收：完整人物/公司图片不裁头脚；六类详情货架最多12项，最右短按不进入、持续右键进入全部网格，返回原卡；人物静态卡同样支持全部手势；紧凑吐槽三行/全文返回；系列与推荐真实资料分开验证。全量页自动续页、失败保留游标、来源切换与系列防环由领域/模型测试覆盖。模拟器录像证明对应交互，不证明Apple TV真机帧率、完整VoiceOver或真实实播。真实缺失图片及未配置的分集剧照不得用fixture冒充已解决。命令、实际结果与证据见WORK_LOG最新批次。


<a id="history-acceptance-c762fd72--detail-004-专项验收补充"></a>
## DETAIL-004 专项验收补充

模拟器阶段已验：选集第13话直接横向到达、其他货架全部页返回、五种本机状态持久化、短操作面板/长文关闭恢复原卡、浅色减少动态与透明度、真实角色→声优→关联动画→详情逐层返回、预览封面到详情往返。封面需要限时录屏检查图片扩展和完成后文字正常显示，不能只用焦点测试宣称动画通过。验证记录在WORK_LOG的DETAIL-004批次，截图/原生动画复录在`.local/artifacts/DETAIL-004/`。真机遥控器/帧率/完整辅助功能、所有播放器表单实播操作、Hub实网与真实视频播放未验收。


<a id="history-acceptance-c762fd72--detail-005-专项验收补充"></a>
## DETAIL-005 专项验收补充

七图纠正验收：进入/返回中不得出现双套封面和标题、内缩硬矩形；动态源羽化与全屏落位连续，减少动态效果正常导航；静止底缘原图保留，下滚时封面与磨砂不能形成高对比横向分界。评分图只用真实1～10分人数；人物短简介仍靠左，入口与正文对齐，关联作品往返保持焦点；角色/制作人员在浅深色和缺图下都有整卡放大、白底/黑字与边框反馈。截图只证明布局；动效须检查DETAIL-005录屏及精确时间采样，真机帧率与手感独立验收。


<a id="history-acceptance-c762fd72--detail-006-专项验收补充"></a>
## DETAIL-006 专项验收补充

本批覆盖DETAIL-005的详情底部渐隐要求，详情原图不可再随焦点或滚动恢复添加遮罩。模拟器已验证完整首屏、连续上下/横向往返、预览封面进出、浅色减少效果、真实公开评分、人物阅读与关联作品、简介/吐槽/无片源提示的遥控器返回；设置页关于/Hub返回与本地自造视频暂停恢复退出也通过。阅读面板不得出现纯关闭的完成按钮；保留真正改变状态的操作和系统AVKit行为。10个不同场景通过，最初设置用例在进入设置前的账号/菜单焦点假设已修正并复跑，记录见WORK_LOG。证据`.local/artifacts/DETAIL-006/`；截图证明布局，180秒硬上限录屏及精确时间采样只证明对应模拟器动效，不代表真机遥控器/帧率、完整辅助功能或真实源播放通过。


<a id="history-acceptance-c762fd72--detail-007--固定背景衔接"></a>
## DETAIL-007 · 固定背景衔接

- 首屏清晰封面、底缘自然柔化透出同图高斯，无灰黑横带、整幅压暗或滚动矩形底边；选集、角色与制作人员背景构图连续。
- 下翻450ms、返回340ms；连续快速反向从当前可见状态接续，不等待停位后切换。必须经tv-record.sh限时录屏并精确采样检查，截图和build不证明动效。
- 浅/深色、减少动态效果与透明度、缺图/实际图片请求失败仍能上下导航；进入/返回详情与阅读面板恢复原卡。
- 首页/货架清晰图交接与详情终点的构图和羽化一致；同图模糊准备完成才发布，失败保留成功图。tvOS模拟器与Apple TV真机分开报告。


<a id="history-acceptance-c762fd72--play-auto-001--自动播放验收"></a>
## PLAY-AUTO-001 · 自动播放验收

- 从真实详情点播放，自动查询/解析并进入AVKit；手动入口可取消自动请求后保留全量源选择；返回不被旧任务重新打开。
- 领域回放覆盖错季/错集排除、同名歧义、失败候选后续尝试、记忆映射下一集、取消/期限、慢站不阻塞、Cookie隔离、接口取流及规则命名提取。
- 播放失败同线重解、有限换资源及排除项传递；跨源不继承未确认时间轴。真实完整集/多站/真机仍需后续分别验收。

证据与实际完成项以CURRENT_STATE/WORK_LOG为准；不以回放测试或构建升级实播结论。


<a id="history-api-contracts-0be506d5"></a>

## 原文件：docs/development/API_CONTRACTS.md

<a id="history-api-contracts-0be506d5--内部-api-契约草案"></a>
# 内部 API 契约草案

> 2026-11-03 ADR-047最新修订优先：用户要求电视独立运行，无必需Hub。电视直接承担账号/源解析/服务鉴权/弹幕与本地同步；下文Hub、配对、relay、数据库及跨设备秒数方案为迁移前实现/规划，不再作为本轮运行依赖。执行与验收调整见[独立接入方案](HISTORY.md#history-izuko-integration-plan-d51299d9)。当前仅模拟器联调，不构建/安装实体机；尚无新增功能验证。

> Hub 已有本地可运行的 Fastify/Zod 骨架，但尚未部署；现有 system、公开 Bangumi 元数据、可选 TMDB 横幅、浏览器 owner 登录/电视配对、账号只读导入、开发真实源预览与签名 relay 路由。本文固定跨模块语义与新增弹幕 DTO；未实现路由仍不能宣称可调用。已完成 Zod → OpenAPI 生成，并保存脱敏契约样本。

<a id="history-api-contracts-0be506d5--当前独立客户端接口tv-direct-001"></a>
## 当前独立客户端接口（TV-DIRECT-001）

运行时不请求Hub：DokiCore的DirectBangumiLogin/DirectBangumiClient、DirectTMDBClient、DirectDanmakuClient与OnlineSourceClient分别直连对应服务；DirectHTTP负责有界响应、禁止自动凭据重定向与源请求边界。账号只访问api.bgm.tv/bgm.tv/next.bgm.tv，API凭据不传给源站或公共镜像。下文Hub REST与PostgreSQL契约保留为历史服务端代码参考，非电视运行条件。

SourceRule/SourceSubject/SourceEpisode保持稳定身份；DirectResolvedAsset只持临时播放地址和媒体类型，TV的PlaybackRoute以Bangumi章节与资源身份保存检查点。确认的作品/章节映射、资源偏移、观看记录与缓存分开。Source请求支持HTTP/HTTPS和公开端口，不携带账号Authorization/Cookie；原生播放器不使用私有header key。

Bangumi收藏先PATCH变更，明确不存在时POST创建，避免无意重置其他字段；章节PUT提交绝对已看/未看值。本地队列按账号隔离FIFO，成功确认只移除对应事件；队列revision是本机意图顺序，不冒称Bangumi提供服务端CAS。旧会话/旧读取不能覆盖新意图，真实写回须用户自行登录指定范围验收。

弹幕库ID/cid以原生Int64解码再规范化为十进制字符串；正片优先用episodeNumber定位，S/C编号与正片区分，禁止从含“第1话”的特别篇标题中误配。候选需核对或人工确认；媒体时钟、暂停/seek/倍速与偏移沿用DokiDanmaku，视频不等待弹幕。源兼容性与实播分开，错误不包含秘密或原始签名媒体URL。

<a id="history-api-contracts-0be506d5--1-通用规则"></a>
## 1. 通用规则

- JSON camelCase；时间戳用 UTC ISO8601；仅含年月日的放送日期保留 YYYY-MM-DD，不混为时间戳。位置/偏移使用有限数值的秒，拒绝 NaN、Infinity 和无意义负进度。
- Bangumi 标识明确命名 `bgmSubjectId` / `bgmEpisodeId`；`/v1/episodes/{id}` 中的 id 指 Bangumi 章节。
- 设备、会话、事件、provider、media 使用稳定字符串；弹弹play的 int64 库 ID / cid 在 Hub API 中必须是十进制字符串，不能先以 JS Number 解码再转回字符串。
- 所有用户接口按已配对设备校验所有者。客户端 deviceId/userId 不能替代服务端鉴权。
- 写入使用独立 `Idempotency-Key` 或不可重复的 eventId；版本化修改带 expectedRevision；409 返回当前版本与可恢复选择。
- GET 不隐式创建无界搜索/浏览器任务；异步操作 202 返回任务与 statusUrl，限制轮询、总时长和重试。
- 分页返回 nextCursor / hasMore，游标与用户、查询、快照绑定；有界列表和内容响应不能省略截断状态。

统一错误：

```json
{
  "code": "DEPENDENCY_NOT_CONFIGURED",
  "message": "弹幕服务尚未配置",
  "retryable": false,
  "requestId": "req_example",
  "details": { "dependency": "dandanplay" }
}
```

网络不可达、配置缺失、没有候选、上游业务失败、额度限制、内容过期和映射冲突分别编码。服务器保留脱敏诊断，用户消息不包含 Secret、请求签名或原始上游带 token URL。

<a id="history-api-contracts-0be506d5--2-启动能力"></a>
## 2. 启动能力

当前仅 TV + Hub。已实现 `GET /`、`POST /setup`、`POST /pair`、`GET /auth/bgm/captcha`、`POST /auth/bgm/login`、`POST /auth/bgm/unlink` 浏览器表单。owner 用 HttpOnly/SameSite 会话、CSRF/同源校验和一次性 setup nonce；本机登记或配置 HUB_SETUP_SECRET 后登记。网页登录不依赖 OAuth 应用密钥，密码/Cookie 不持久化。OAuth start/callback 尚未实现。

设备 JSON 接口已生成于 Server/openapi.json：`POST /v1/devices/pairings` 返回 id/code/secret/有效期；`GET /v1/devices/pairings/{id}` 和 `POST .../{id}/claim` 使用 `Authorization: Pairing <secret>`，领取一次性；`GET /v1/account`、`GET /v1/account/collections?offset=0` 使用设备 Bearer token，不返回上游 token。账号收藏只读，未实现写回。

设备凭据失效与 Bangumi 上游凭据失效均可能返回 HTTP 401，但客户端必须区分错误码：`HUB_AUTH_REQUIRED` 要求重新配对；`BGM_SESSION_EXPIRED` 要求在 Hub 浏览器重新登录，不能清除电视设备 token。未知上游错误码不能触发设备解绑。收藏响应在读完上游 body 后复验账号 credential revision；解绑/更换账号期间的旧读取及无当前绑定的读取返回 `409 ACCOUNT_CHANGED`，要求刷新账号状态，不能以设备鉴权失败处理。

`GET /v1/bootstrap` 的能力表示可用状态，不把“界面存在”当作服务可用：

```json
{
  "apiVersion": "1",
  "capabilities": {
    "bangumi": { "state": "notConfigured" },
    "tmdb": { "state": "notConfigured" },
    "danmaku": { "state": "notConfigured", "provider": "dandanplay" }
  }
}
```

依赖状态为 `ready / notConfigured / unavailable`，与单次加载状态分开。端点实现前该 JSON 只是契约样本，不是当前响应。

<a id="history-api-contracts-0be506d5--3-播放与进度"></a>
## 3. 播放与进度

播放会话按稳定 Bangumi 章节创建。所有变更验证 sessionId、generation 和设备权限；SourceEpisode 定位不含临时 CDN URL。返回写入 epoch、resumeRevision、原生轨道能力和当前播放入口，参见 [主方案 §5](HISTORY.md#history-doki-v0-4-207367d7--5-播放闭环)。

进度事件使用 eventId、sessionId、deviceSeq、writeEpoch、baseRevision、kind、positionSeconds、durationSeconds；服务器裁决 accepted/duplicate/conflict。客户端发生 seekCompleted 可以更新更小的位置，不能被“取最大值”合并掉。

映射/收藏/已看更新与 outbox 使用各自版本；未经确认的低置信度匹配不能直接播放。所有反复可重试动作都规定幂等键生命周期，不按整个账号永久去重。

<a id="history-api-contracts-0be506d5--4-弹幕接口"></a>
## 4. 弹幕接口

| 方法 | 路径 | 输入/返回约束 |
|---|---|---|
| GET | `/v1/episodes/{id}/danmaku/mapping` | 返回 unbound/candidate/confirmed 和 revision；不默认触发上游搜索 |
| POST | `/v1/episodes/{id}/danmaku/searches` | 用户发起搜索；202 或复用结果，带 Idempotency-Key |
| GET | `/v1/danmaku/searches/{id}` | running/ready/failed，候选带作品与章节依据，不默认选择第一项 |
| PUT | `/v1/episodes/{id}/danmaku/mapping` | `danmakuEpisodeId, expectedRevision`；校验候选身份，保存人工确认来源 |
| POST | `/v1/playback/sessions/{id}/danmaku/loads` | 用当前章节/映射版本和 withRelated/chConvert 创建有界加载，202 或已就绪结果 |
| GET | `/v1/danmaku/loads/{id}` | 状态或规范化内容；带 contentRevision、映射/时间轴身份和截断标志 |
| PUT | `/v1/episodes/{id}/danmaku/timing` | `mediaId, offsetSeconds, expectedRevision`，校验归属和有限范围 |
| PATCH | `/v1/preferences/danmaku` | 设备偏好与 expectedRevision；本地可即时应用，服务端确认后同步 |

候选确认示例：

```json
{
  "danmakuEpisodeId": "123450001",
  "expectedRevision": 0
}
```

规范化内容示例，数值与文本均为自造数据：

```json
{
  "loadId": "dl_example",
  "status": "ready",
  "bgmEpisodeId": 1024,
  "danmakuEpisodeId": "123450001",
  "mappingRevision": 1,
  "contentRevision": "dc_example",
  "mediaId": "media_example",
  "offsetSeconds": 0.5,
  "truncated": false,
  "items": [
    {
      "id": "9223372036854775806",
      "timeSeconds": 12.34,
      "mode": "scroll",
      "colorRgb": 16777215,
      "text": "这是一条自造的测试弹幕"
    }
  ]
}
```

客户端 generation 属于当前本地播放器实例。响应回来时先检查 session/episode/mapping/media 身份，再插入时间索引；不同身份的旧结果可入缓存，但不能绘制。偏移正值表示晚显示。

Hub 对响应体解压前后大小、规范化条数和文本长度设上限；触发限制时返回可解释的 truncated/失败状态，而不是无声截断后报告全量成功。首版不要求跨窗口实时直播式弹幕增量推送。

<a id="history-api-contracts-0be506d5--5-契约建立顺序"></a>
## 5. 契约建立顺序

HUB-001 先落地错误、鉴权上下文、幂等和配置 schema；PLAY-001 落会话/资源；SYNC-001 落 revision 与事件；DAN-001 落弹幕 DTO。每次生成 OpenAPI 后用 fixture 核对 Swift 解码和未识别字段策略。

实际字段变更先改 schema，再更新本文/主方案和样本，不能为保持旧草案字面不变而让实现错误。生效的契约版本和迁移需要进入 [DECISIONS](architecture/DECISIONS.md) 与交接记录。

<a id="history-api-contracts-0be506d5--6-开发真实源预览与签名-relay2026-10-30"></a>
## 6. 开发真实源预览与签名 relay（2026-10-30）

> 只在本机 `NODE_ENV != production` 注册。它不是 Bangumi 绑定的 `PlaybackSession`，没有 `bgmEpisodeId`、epoch、revision 或 outbox 语义；不得作为首版正式接口或生产源开关。真实源内容当前还有单独的内容安全阻断（见 CURRENT_STATE）。

<a id="history-api-contracts-0be506d5--61-post-v1devsource-preview"></a>
### 6.1 `POST /v1/dev/source-preview`

请求：

```json
{
  "query": "示例标题",
  "episodeNumber": 1,
  "channel": "线路1"
}
```

`channel` 与 `episodeNumber` 可选；实现只启用固定的 `yinghua` provider，不接受任意 URL。响应为短期 Hub relay 计划，`source.url` 是 Hub 签名地址，不是上游 URL：

```json
{
  "sessionId": "ps_example",
  "status": "ready",
  "provider": { "id": "yinghua", "name": "樱花动漫" },
  "subject": { "name": "示例标题", "sourceSubjectKey": "yinghua:subject:example" },
  "episode": {
    "number": 1,
    "title": "第1集",
    "channel": "线路1",
    "mediaId": "yinghua:subject:example:channel:0:episode:1:example"
  },
  "source": {
    "mode": "relay",
    "url": "https://hub.example.com/s/ps_example/resource_example?exp=1893456000&sig=example-only",
    "expiresAt": "2026-10-30T12:00:00.000Z"
  },
  "tracks": { "subtitleLanguages": [], "hasAlternateAudio": false },
  "capabilities": { "canSeek": true, "canAutoFailover": false },
  "durationHintSeconds": 1440,
  "provenance": {
    "ruleCommit": "d2f58217e6614c2e279d6f461e278d665c2b234b",
    "snapshotSha256": "7e54969e4d8de3535242927af3c27e09a8e8d47f65ab9649a84a2163c975535c",
    "verifiedAt": "2026-10-30T10:00:00.000Z"
  }
}
```

错误沿用统一错误体：无匹配条目/章节 404，规则或媒体地址不支持 422，出站阻断或上游失败 502；不把上游带签名 URL、Cookie 或凭据写入日志/响应。

<a id="history-api-contracts-0be506d5--62-gethead-ssessionidresourceid"></a>
### 6.2 `GET|HEAD /s/{sessionId}/{resourceId}`

- `exp` 为 Unix 秒，`sig` 为 `HMAC-SHA256(sessionId:resourceId:exp:method)` 的 base64url；不匹配/过期返回 403，未知资源 404。
- master/media playlist 返回 `application/vnd.apple.mpegurl` 并重写子资源 URI；分片支持 Range/HEAD、206 与 `Content-Range`。
- 资源只能由已创建 session 注册，客户端不能传任意上游 URL；当前 session 在内存，TTL 2 小时，重启即失效。
- Hub 的 SafeFetcher 对每次请求/重定向重新检查 scheme、端口、凭据、DNS/IP 和跨域敏感头；本机 198.18/15 透明代理只能通过本地 `OUTBOUND_ALLOW_BENCHMARK_NETWORK=1` 放行，生产禁止。
- 真实请求证据：preview 200（约 4.94s）；master/variant/segment 200/200/206；坏签名 403；见 CURRENT_STATE/WORK_LOG。该技术链路通过不解除真实源内容安全阻断。

`Server/openapi.json` 已生成并登记 `/v1/dev/source-preview` 与 `/s/{sessionId}/{resourceId}`，标签为 `development`；正式播放、进度和弹幕路由仍只有 schema，没有可调用路径。

<a id="history-api-contracts-0be506d5--8-rework-001-已实现的匿名目录接口"></a>
## 8. REWORK-001 已实现的匿名目录接口

以下接口已实现并本地真实 HTTP 探测；不依赖账号，不授予用户状态或源执行权限：

| 方法 | 路径 | 返回 |
|---|---|---|
| GET | `/v1/popular` | `CatalogPage`；匿名 `next.bgm.tv/p1/trending/subjects?type=2` 首页热门顺序，过滤非动画/NSFW、去重后前八部，再补 v0 详情；15 分钟缓存，独立失败不阻塞首页 |
| GET | `/v1/home` | `calendar, picks, updatedAt`；picks 使用上海时区完整季度日期范围与已开播上限的匿名 heat 搜索；更新时间是 Hub 响应时间，不冒充上游更新时间 |
| GET | `/v1/catalog/browse` | `sort=rank/date, year?, offset=0..9999, limit=1..100`（默认24）；固定官方动画目录。返回CatalogBrowsePage，内容排除NSFW/非动画，`sourceIDs`保留原始分页ID、`sourceYear`保留末项年份，以正确推进/分年续接；不受首页80/24候选池限制 |
| POST | `/v1/discover/search` | `DiscoveryQuery`：空keyword、heat/score/rank、固定type=[2]/nsfw=false、最多3个日期/评分/评分人数比较及单题材；query `offset=0..999, limit=1..80`（默认80）。返回`DiscoveryPage`，含安全正文及原始`sourceIDs`。24小时缓存按筛选/offset/limit隔离；Core按栏目资格续页，DISC-006以同查询total/最多1000原始结果结束，不再拆日期窗口 |
| GET | `/v1/subjects/:id/relations` | `CatalogRelations`：id/type/relation/name/name_cn；固定读取 Bangumi 动画/其他媒介关联，24 小时缓存；客户端只用动画关系编排 |
| GET | `/v1/calendar` | Bangumi 周放送计划，星期 1～7 为周一～周日 |
| GET | `/v1/subjects/{id}` | 公开条目资料 |
| GET | `/v1/subjects/{id}/episodes?offset=0` | `total, data, limit, offset`；100/页，type=0 |
| GET | `/v1/subjects/{id}/characters` | 角色与声优记录 |
| GET | `/v1/subjects/{id}/persons` | 制作人员与职务记录，可有同人员多个职务 |
| POST | `/v1/search` | 输入 `keyword, offset`；24/页动画搜索，排除 nsfw |
| GET | `/v1/subjects/{id}/artwork` | `state, candidates, selected`；TMDB 未配返回 `notConfigured` |
| GET | `/v1/subjects/{id}/comments?offset=0` | 匿名只读Bangumi吐槽：`total, data[{id,user,rate,comment,updatedAt}]`，固定20条/页 |
| GET | `/v1/subjects/{id}/episode-artwork` | 可失败的正篇剧照增强：`state, data[{bgmEpisodeId, stillURL}]`，无凭据 `notConfigured` |
| GET | `/v1/artwork/tmdb-still/{filename}` | 固定 TMDB w780 图片代理，不接收任意 URL/凭据 |
| GET | `/v1/artwork/tmdb/{filename}` | 固定官方图片 origin 的有界横幅代理，不接收任意 URL 或客户端 Authorization |

目录内容作为 Bangumi 公共字段的受校验透传，**这一小组是 camelCase 规则的显式例外**：保留 `name_cn / total_episodes / air_date` 等上游拼写，以便匿名直读与 Hub 模式使用同一平台中立 decoder。图像字段允许实际观察到的 null；有值时仍由客户端批准图片 origin。`artwork` 则是 Doki 自己的 camelCase DTO，movie 与 TV ID 必须携带 `mediaType` 区分。

只有标题/年份匹配且候选唯一时才给自动 `selected`；未知/多义候选需 TV 手动选择。手选绑定暂存本机，不能当作正式 revision 化 Hub 映射。TMDB 凭据只送固定官方 API origin，图片不带 Bearer，API 不允许重定向。上游失败/畸形返回可重试 502；搜索输入校验为 400。缓存上限 256 条，公开目录调用有每 IP 速率限制。

`bootstrap.capabilities.bangumi` 保持原有账号能力语义，不能用它否定匿名读取；TMDB 静态配置状态也不等于成功取图，应读取 artwork 的单次状态。账号写回、同步/outbox 与生产级身份管理仍未实现；不能把浏览器登录、配对和只读接口看成已完成 AUTH/SYNC 全部任务。


DISC-001：元数据公开只读路径（含 discover）每 IP 每分钟上限 300 次，以覆盖有界的动画关联/完结补全；不改变账号、视频源或媒体出站权限。Zod 生成的 [OpenAPI](../Server/openapi.json) 为实际接口契约；选片规则和列表池边界见 [发现内容规范](HISTORY.md#history-discovery-content-bb964b89)。


<a id="history-api-contracts-0be506d5--detail-001--分集剧照增强"></a>
### DETAIL-001 · 分集剧照增强

`episode-artwork` 已实现于本地 Hub，Zod/OpenAPI 与 Swift decoder 同步；成功返回 `ready` 和最多 1000 个按 Bangumi 章节 ID 关联的相对路径，缺少映射/图片为 `noMatch`，上游失败为 `unavailable`。无本地 TMDB 读取令牌为 `notConfigured`，不阻塞章节与播放。只接受对应表明确的整数正篇季集映射，最多四季；不默认第一季、不按数组下标合并、不把横幅当作分集图。特别篇、电影/合集剧照匹配当前未增加。

客户端只在配置 Hub 后读取此接口，无 Hub 时保持可浏览和固定尺寸缺图回退；真实 token 仅保留在 Hub 本地秘密配置中。图片代理只接受合法文件名，经固定官方图片 origin 获取 w780 图片，保留重定向/DNS/大小/类型检查，绝不向图片请求发送 TMDB Bearer。该返回仅代表图片元数据，不代表视频可播。


<a id="history-api-contracts-0be506d5--detail-002--匿名只读吐槽"></a>
### DETAIL-002 · 匿名只读吐槽

Hub `/v1/subjects/{id}/comments?offset=0` 已实现并生成OpenAPI；直读走固定 `https://next.bgm.tv/p1/subjects/{id}/comments?limit=20&offset=...`。offset为0～10000整数，条目ID须正数，不接收任意上游URL。Hub缓存5分钟、有既有每IP目录限流；API错误不缓存为空成功。发送匿名请求，不转发设备Authorization、Cookie或任何TMDB令牌。

`user`仅保留 `username/nickname/avatar`，`rate=0`不显示评分，`updatedAt`为上游Unix秒；头像只经批准的Bangumi图片线路。客户端按稳定吐槽ID去重，按请求20条推进游标（上游可能跳过已删除用户，data短页并不等于末页）；错误保留内容/游标，线路或Hub变更不混入旧回复。支持展示与全文读取，没有发表/回复/点赞路由。


<a id="history-api-contracts-0be506d5--detail-003--系列与条目推荐"></a>
### DETAIL-003 · 系列与条目推荐

- 系列复用`GET /v1/subjects/{id}/relations`及条目详情。只遍历type=2且关系为前传/续集/续篇/前篇/后篇的明确边；去重防环，成功后才出队，NSFW/非动画节点不进入系列或继续扩散。初次最多12个节点，全部页按批继续，不伪造季编号。
- 新增匿名只读`GET /v1/subjects/{id}/recommendations?offset=0`，固定上游`https://next.bgm.tv/p1/subjects/{id}/recs?limit=10&offset=...`。正数ID，offset为0～10000整数；Zod/OpenAPI的RecommendationPage保留total和data[].subject的最小展示字段，去掉sim/count等不用的字段。Hub缓存1小时，失败不记为空成功，无Cookie/Bearer、沿用出站政策/零重定向。
- 官方next响应nameCN转为统一条目name_cn。客户端按请求窗口10递增游标，不以可见安全条数推进；过期offset不覆盖当前列表。Hub/线路身份与请求revision保护读取结果，失败保留列表与原游标。源切换不展示旧来源关联栏。
- 详情预览最多12项；所有全量页统一原生网格，靠近末端继续读取，不暴露加载按钮。该限制不改变其他页面的今日放送完整列表规则。


<a id="history-api-contracts-0be506d5--detail-004-人物与角色公开读取"></a>
### DETAIL-004 人物与角色公开读取

已实现的Hub只读路径：`GET /v1/persons/{id}`、`GET /v1/characters/{id}`返回`id/name/summary/images`；两者的`/subjects`返回关联作品数组（`id/type/name/name_cn/image/staff`）；`GET /v1/characters/{id}/persons`返回声优资料数组。ID须为正整数且不超过2147483647。固定Bangumi官方上游、匿名请求、不附账号凭据、共享现有出站校验和限流；一小时缓存，异常响应不缓存。客户端只展示动画作品，作品与声优分别按条目ID/人物ID去重。精确Zod生成契约见`Server/openapi.json`。Hub路由mock及类型检查通过，Hub实网出站未新验收。


<a id="history-api-contracts-0be506d5--infra-001-已实现的明确意图与设置备份"></a>
### INFRA-001 已实现的明确意图与设置备份

- `POST /v1/account/actions`：设备认证；事件UUID、binding（账号ID:凭据revision）、entity（subject/episode:ID）、expectedRevision十进制字符串及value。主体收藏值1～5，章节已看0/1；事务幂等接受，冲突409，不等同上游确认。
- `GET /v1/account/sync?binding=…&cursor=0`：最多100条已提交变更、下一cursor、hasMore及当前pending/failed写回状态。游标按用户事务串行分配，不返回别的绑定资料。
- `POST /v1/account/retry`：显式重试当前绑定的上游失败项；不跨绑定重放。
- `GET/PUT /v1/account/settings-backup`：严格普通设置白名单，未知字段及凭据URL拒绝。Hub网页下载/导入复用owner会话与CSRF。

精确schema由`Server/src/contracts/account-actions.ts`生成至`Server/openapi.json`。以上仅为明确收藏/已看同步子集，不能据此声称上文播放epoch、跨设备续播或完整SYNC-001已实现。见[实现与恢复边界](HISTORY.md#history-refresh-cache-sync-9e35544f)。


<a id="history-automatic-playback-75563d14"></a>

## 原文件：docs/development/AUTOMATIC_PLAYBACK.md

<a id="history-automatic-playback-75563d14--play-auto-001--电视本地自动播放调度"></a>
# PLAY-AUTO-001 · 电视本地自动播放调度

> 2026-11-03 实现更新：已落地订阅缓存/镜像并行、搜索节流与页内请求拆分、并发 10/总预算 20 秒/最多 4 个候选并行解析；手动选择新增按线路位置还原的记忆、换源保留进度与显式还原/清除（见 [手动选源、换源与还原](HISTORY.md#history-manual-source-memory-331c226d)）；已补充本地媒体代理与 HLS/请求头、候选线路面板、源健康度/熔断、逐源启用与空页结构未命中冷却。分阶段自动选择（5s/15s）与 JSON API/规则源/多订阅/网盘仍未实施，本文其余预算与限制已按当前代码更新。

2026-11-03 用户授权按已核对的 izuko 找源/选源/解析流程修改 Doki。仅独立 tvOS；不新增 Hub、其他客户端或浏览器后台。实现状态和实测结果以 CURRENT_STATE / WORK_LOG 为准。

<a id="history-automatic-playback-75563d14--用户流程"></a>
## 用户流程

详情播放、续播和选集统一进入自动准备面板。先使用本集已确认绑定，或同一 Bangumi 作品的最近作品/线路映射；取得本集新地址。失败后查询其他在线规则，收到准确候选即解析，不等待所有站点。面板始终可切到手动选择；返回取消当前查询，过期任务不能再次打开播放器。

只自动选择规范化中/原文标题精确匹配且站内页面唯一的作品；保留季度数字，不删除“第二季”等信息。同名多页面和模糊名称进入手动修正，不猜作品。章节按规则集号过滤，不用列表下标。用户修正过集号时，同作品下一集可沿用已确认编号差和原线路；若无法唯一找到则按当前 Bangumi 集号重新找源。相同资源才继承秒数，换资源从头开始。

播放器提供换源和下一集；结束页提供下一集，不强制自动连播。播放失败先重新解析同线路一次，再排除该资源找其他候选；自动跨资源恢复最多两次，之后保留重试、其他线路和手动选择。排除项随本次恢复链传递，不永久停用站点。暂停、退出、seek 与原有检查点/弹幕路径继续工作。

<a id="history-automatic-playback-75563d14--调度与数据边界"></a>
## 调度与数据边界

- 业务层 `OnlinePlaybackCoordinator` 不依赖 SwiftUI。每次找源总预算20秒，记忆线路6秒、每站查询8秒、单次解析6秒；查询并发10，最多尝试16个候选，同一规则的候选最多 6 个并行解析；取消沿子任务传播。
- 默认按“最近成功源 → tier 低 → 有接口取流 → 要求媒体 Referer 的源靠后”排序；全部订阅规则仍保留、可手动选择，不因广告过滤。预算内未查询的源不标记不可用。
- 优先复用同作品章节列表（进程内最多20页、TTL10分钟）与关键词搜索结果（60 条、TTL15分钟）。只缓存稳定章节/搜索结果，不缓存短期媒体 URL。每次播放和媒体重试重新解析。
- 源规则读取 `matchVideoUrl`、`cookies` 和 `resolveVideo`。静态 video/player 配置与字面 URL 受匹配规则检查；支持命名 `v` 捕获及相对 video URL。接口取流支持 GET/POST、页面命名变量、结构 JSONPath/正则取地址；失败可回落静态解析。
- Cookie 仅用于该源站 HTTP 会话，按源、域、路径、Secure 和过期时间限制，不发送到嵌套异站/媒体 CDN。源 HTTP 不接受账号 Authorization/Cookie；只有源适配层显式注入自己的 Cookie。接口自定义请求头仅允许 Content-Type/Accept/User-Agent/Referer。
- 媒体探针支持有限重定向、HLS 清单和 MP4/无扩展名内容类型检测，每个请求仍经过公开地址检查。解析结果携带 UA/Referer；播放器在存在这些头时启动 `127.0.0.1` 媒体代理，转发播放列表/分片/密钥并改写 HLS URI；不使用私有 header key。
- 源面板显示当前线路、上次手动线路与已找到候选；点候选只播这一次并清除手动记忆。每个源可单独启停；连续失败 2 次熔断 10 分钟，熔断源不参与自动搜索。
- 开播后拿到片长时与 Bangumi 集时长比较，低于 0.4 倍或高于 2.5 倍判为错集，直接换源而不是重试同线。

<a id="history-automatic-playback-75563d14--手动记忆与还原"></a>
## 手动记忆与还原

手动选择在“记住这条线路”开启时写入 `ManualSourceMemory`：源、站点条目、线路下标/名称、集在站点线路里的位置、播放时的 Bangumi 集号。下一集先于自动匹配尝试回放：按线路内位置 `k + (t - p)` 找目标项，不比较站点集号；线路按“下标+名称”匹配；越界保留记忆，空页/线路消失才失效；连续解析失败冷却 10 分钟；写回用 revision CAS。自动选择只写本集绑定和自动偏好，不覆盖手动记忆。换源时可在手动面板选择“继续当前进度”，不同线路默认从头；手动面板提供“使用上次手动线路/清除手动记忆”。

<a id="history-automatic-playback-75563d14--仍不具备的能力"></a>
## 仍不具备的能力

tvOS 无公开 WebView，本实现不执行网页 DOM/挑战或任意外部脚本。需要这些能力、媒体 Cookie/DRM 或额外解码器的线路仍可能失败。媒体代理把整段响应读入内存（上限 128 MiB），大体积 MP4 可能被拒绝；代理地址为回环地址，AirPlay 接收端无法回连，外放时可能失败。源列表导入、静态解析、接口回放、模拟器实播和完整集/真机验收分别记录。AVPlayer 子资源不受本层逐个 DNS pinning，不扩张既有出站保证。

<a id="history-automatic-playback-75563d14--参考与实现方式"></a>
## 参考与实现方式

固定 izuko `b77f8688f28836681514ecd6363bb7945a1f3bfd`：

- [MediaAutoSelector](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/media/selector/MediaAutoSelector.kt)：记忆源、候选、等待期限与直连优先。
- [SelectorMediaSourceEngine](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/mediasource/web/SelectorMediaSourceEngine.kt)：匹配、请求头及接口取流语义。
- [AndroidWebMediaResolver](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/androidMain/kotlin/domain/media/resolver/AndroidWebMediaResolver.kt)：先直连、再浏览器嗅探；后者不搬到 tvOS。

研究机制后独立实现 Swift，没有复制 AGPL Kotlin 或引入上游依赖。订阅保持用户指定 MajoSissi online.json；参考版本的默认订阅不同，不自动替换用户订阅。


<a id="history-discovery-content-bb964b89"></a>

## 原文件：docs/development/DISCOVERY_CONTENT.md

<a id="history-discovery-content-bb964b89--disc-001--发现页内容编排"></a>
# DISC-001 · 发现页内容编排

2026-11-02 用户批准：六个固定栏目、两组周轮换专题，独立官网热播横幅保留。仅 tvOS + 必要 Hub；按 ADR-029，DokiCore 持有唯一选片规则，Hub 提供有边界的匿名资料读取。

<a id="history-discovery-content-bb964b89--栏目与资格"></a>
## 栏目与资格

| 栏目 | 候选范围和质量规则 | 补充条件 |
|---|---|---|
| 本季值得追 | 上海时区完整季度起止，且已开播；按收藏热度召回，再综合贝叶斯评分、在看人数与日内稳定扰动 | 50 人以下保留探索机会；已有 50 人评价且低于 6 分不入选 |
| 今日放送 | 首页读取当天完整日历，无查看全部入口 | DISC-004允许缺图、无评分并显示占位，不限12部；现有补图仅作尽力增强 |
| 近期完结佳作 | 近一年开播、≥6.8 分、≥200 人评分 | 正篇 1…N 完整且每话日期有效、早于今天；数量未知/未来日期/缺话均不能证明完结；首版限制 N≤100 |
| 经典补番 | 五年以上、≥7.5 分、≥3000 人评分 | 有动画前传者让位给系列入口；不以原作漫画/游戏关系合并动画系列 |
| 动画电影 | 剧场版候选、≥7 分、≥500 人评分，且已上映 | 必须核对平台为电影；有动画前传时提示，不承诺“无前传记录”等于绝对独立 |
| 值得被看见 | ≥7.2 分、200～4999 人评分 | 预览显示该条目的实际评分人数/排名，不把门槛区间当成作品数据 |
| 两组本周专题 | 搞笑、悬疑、治愈、科幻、原创、青春六种题材轮换；≥7 分、≥500 人评分 | 两个主题始终不同；按上海周一切换；标题和题材规则固定一周 |

普通推荐仅接受 TV/WEB/OVA，电影单独成栏；过滤 NSFW、非动画、PV/CM/广告、总集篇、音乐视频、特典、特别篇、番外篇标签和明确总集篇名称。标签依赖上游标注，不能保证穷尽所有误标。

评分可信度采用 `(score × votes + 6.8 × 300) / (votes + 300)`，避免极少评分冲到榜首。日内扰动由日期和 Bangumi ID 的稳定哈希产生；专题用周序号，无随机洗牌。

<a id="history-discovery-content-bb964b89--数量系列和详情入口"></a>
## 数量、系列和详情入口

DISC-005：首页普通栏各展示12部真实合格作品；逐页召回并补关联/完结证据，取得至少24部合格候选或来源结束后发布。先选跨栏未出现作品，数量不足时从本栏合格候选补足，不拿其他类型充数、不重复同栏作品。源确实不足时保留真实数量；不伪造番剧。今日放送完整展示（含缺图/无评分），不提供查看全部入口。今日有1部即可展示，普通栏少于4部仍隐藏。

每栏按动画前传、续集/续篇、番外、总集篇、不同演绎/版本关系组成系列，系列内最多一部；经典额外排除需要前传的入口。关联获取失败的候选不伪装成独立作品。跨栏优先不重复，当前栏为补齐12部可复用其他栏出现的合格作品；同一栏仍按系列取一部。顶部官网热播顺序独立，不参与重排。

首选海报展开预览，再次选择进入详情；预览显示真实评分人数/排名（未知则省略）和来源明确的前作提示，海报下只留番名。按 DISC-002，普通栏在最后一张海报继续按住右键，由圆环进度进入该栏“查看全部”的统一原生 TVContentWall 网格（提前松开取消，辅助功能可直接调用）；今日没有该动作。DISC-005覆盖DISC-004的全站目录解释：列表标题与栏目一致，首批保留首页12部，后续只追加符合本栏目日期、评分人数、题材、平台、系列及完结证据的条目，不局限首页候选池。移除筛选、计数、无用提示和加载按钮，列表底部仅加载动画、接近末两行自动续页；空页继续按同栏范围扫描，失败保留列表并提供重试。预览模式隐藏当前栏目标题，海报行贴近底部并保留焦点/番名净空。网格返回与详情返回记住来源。其他页面系统面板继续使用原生 Form/Picker。

继续观看有真实本地检查点和章节资料时额外展示，不要求 Bangumi 登录；同条目只留最新可续播章节，手动已看优先。仅保存最多十二个近期检查点关联的章节资料，不新增同步或可用视频源承诺。历史演示种子不会冒充匿名真实记录。

<a id="history-discovery-content-bb964b89--缓存与失败"></a>
## 缓存与失败

栏目快照版本独立于旧首页目录。普通栏目每天更新；主题每周轮换。启动先恢复旧栏目/海报和真实资料，后台两栏并发、每栏最多三个补全请求；仅首次检查点保存续播元数据，不跟随每秒进度反复写整份目录。Hub 搜索/关联缓存 24 小时，季度日期进入缓存键；直读关联缓存上限 512 条。

刷新失败保留原栏目并显示重试；成功栏目独立替换。用户正在货架或子页面时先暂存新快照，回到首页播放按钮后再发布，避免删除当前焦点；暂存快照仍可落盘。空或过薄栏目不会用其他榜单充数。日历日期变化重新取当天行，不把昨天日历当今天。

<a id="history-discovery-content-bb964b89--接口与验证边界"></a>
## 接口与验证边界

上游参考：[Bangumi 官方 OpenAPI](https://raw.githubusercontent.com/bangumi/api/master/open-api/v0.yaml)，条目搜索为实验接口；`POST /v0/search/subjects` 使用明确日期/评分/人数/单题材筛选，关联读取 `GET /v0/subjects/{id}/subjects`，章节只读正篇。Hub 的对应 Zod/OpenAPI 契约见 [API_CONTRACTS](HISTORY.md#history-api-contracts-0be506d5)。没有依赖、秘密配置、数据库迁移或其他客户端新增。

离线领域规则、协议回放、直读真实网络、Hub SafeFetcher 真实出站、模拟器 UI 与真机播放分开记录，结果见 [CURRENT_STATE](HISTORY.md#history-current-state-f2c2031a) 和 [WORK_LOG](handoff/WORK_LOG.md)。真实账号、Apple TV 真机、大陆裸网、播放与个性推荐不因本批内容浏览而成为已验收。


<a id="history-discovery-content-bb964b89--disc-003--今日放送双封面门槛2026-11-02筛图规则已由-disc-004-取消"></a>
## DISC-003 · 今日放送双封面门槛（2026-11-02；筛图规则已由 DISC-004 取消）

用户要求发现页每日放送必须同时有竖向和横向封面。新增 DailyArtworkProof，只有两张图实际下载、解码、尺寸与方向通过才记录：海报至少150×200且宽高比0.45～0.9，横图至少400×225且宽高比1.3～2.8；同一URL不充当两种封面。不能只看图片字段非空：这次真实数据中有两张“封面”实际为横图。

优先沿用已选择图片、Bangumi完整条目补稀疏海报、现有Bangumi→TMDB对应表/已配置Hub补真实横图，不扩大到猜测别季图片。每日最多三个条目并发验证，两张图使用既有图片线路与缓存；不等待不必要Logo预热。验证结果按两张URL精确对应，独立保存在发现快照（旧快照可读，但未验证的旧每日行先过滤），地址换了即失效；6小时内同地址复用成功结果，临时网络错误保留原地址曾成功的结果；上限256项。用户最新DISC-004取消首页和全部列表的筛图门槛，两处均展示全部当天条目，允许缺图；验证记录仅供图片增强复用。放送日历、收藏与进度资料保留。

发布继续遵守DISC-001：浏览时暂存新行，回首页主按钮后再替换。缺图条目保留元数据，以后有真实图片可在刷新时重新纳入；不把目前缺图片等同于永远无图。无令牌公开映射不含TMDB竖图路径，不能保证每一部都能自动补齐。本轮探索Bangumi候选封面列表接口返回匿名401，没有加入产品或增加账号请求。


<a id="history-discovery-content-bb964b89--disc-004--完整目录分页与克制焦点历史栏目范围由disc-005覆盖"></a>
## DISC-004 · 完整目录分页与克制焦点（历史；栏目范围由DISC-005覆盖）

用户纠正“查看全部”应读取Bangumi全量可公开浏览的动画条目，持续向下加载；今日放送首页与全部列表包含所有当天作品，即使缺竖图/横图。此要求覆盖此前“全部列表限定精选池/要求双图”的规定，并取消今日首页12部上限与双图门槛；其他首页推荐栏仍保留预选规则。

普通入口统一为“全部动画”：先读官方`GET /v0/subjects?type=2&sort=rank`分页，再按date目录和年份分区续接未排名条目，按Bangumi ID去重；每页24条，接近末两行预取下一页。搜索接口实测最多1000条，全局目录offset最大9999，因此不以搜索代替全目录，也不把达到某个数量当作自然结束；跨窗口用年份分区读取。排名/日期计数与站点可访问范围由上游决定，不等于已全量离线抓取。用户年份筛选传到源，题材/最低评分按完整源逐页筛；稀疏筛选每次最多扫描三页，可继续向下加载。

Hub `GET /v1/catalog/browse`固定官方来源、Zod参数校验，隐藏NSFW/非动画响应内容，同时返回只含原始ID和末条年份的分页元数据，避免安全过滤导致offset少走、重复或错误结束。直读与Hub共享Core游标，后台回复有generation/取消校验。网络错误保留已载入内容并可重试原offset，筛选变更拒绝旧结果。长列表保留原生视口附近宿主，追加不重置焦点；若焦点停在加载行，成功后落到第一张新卡。

焦点整卡由1.15倍改为1.06倍，白边3pt、较轻阴影。原生视口转向采样当前presentation几何再接新spring，缩短到0.30s并提高阻尼；追加数据不会截断当前滚动。相同海报版本/焦点不重建托管内容，邻卡限量预热横幅/Logo；清晰横幅等下一张图片就绪后再连续切换，方向位移80→28pt，保留持续真实磨砂与原生焦点/导航。


<a id="history-discovery-content-bb964b89--disc-005--栏目范围分页默认背景与热播八部分页行为由disc-006修订"></a>
## DISC-005 · 栏目范围分页、默认背景与热播八部（分页行为由DISC-006修订）

普通列表沿用DiscoveryPolicy的完整栏目查询，每页24条、最多三个并发补全。Core游标固定打开时的栏目日期/周专题；DISC-006覆盖原分区续接：普通栏目只读取当前查询可返回的最多1000个原始结果，不再拆日期窗口持续抓取；按上游total与原始数量结束。Hub `/v1/discover/search?offset=0..999&limit=1..80`（默认80）保留原始sourceIDs以推进游标；安全正文照常排除NSFW/非动画。错误不提交游标，离页/Hub切换拒绝旧回复。未执行全库抓取，也不承诺上游数据无缺漏。

官网热播直读和Hub统一取前8个安全、去重条目，保留官网顺序；横幅评分旁显示Bangumi `collection.doing` 实际人数，缺失不编造。全局强调色改为B站粉 `#FB7299`。未激活真实横幅时，使用本地代码原创的蓝灰/青/粉/浅杏色图形，经64pt高斯模糊作为默认背景；无新远程资产/依赖。减少透明度使用原蓝灰实色回退。首页/预览/详情激活真实横图时保留当前图片磨砂与清晰前景，菜单不改变材质。


<a id="history-discovery-content-bb964b89--disc-006--整行批次真实条目数据与背景动画2026-11-02"></a>
## DISC-006 · 整行批次、真实条目数据与背景动画（2026-11-02）

查看全部按TVContentWall实际网格列数（当前1080p模拟器为6列）暂存新结果；一批至少两行，非末批只追加完整行。稀疏筛选/系列去重可能需要多次请求才能补足，正在攒行的条目不提前形成孤立卡片。失败保留已显示内容、已完成页的缓冲与下一失败页游标；重试接着补齐，离页拒绝旧回复。上游total/1000原始结果窗口结束时公布剩余真实条目，允许最后一行不满并移除加载动画，不复制或伪造条目。保留首页已有12部；布局列数来自与原生容器共用的计算。

普通预览不再显示固定筛选区间或“口碑值得留意”等通用评语；改用当前Subject实际的Bangumi评分人数、正数排名，排名缺失时可用实际在看人数。没有资料就省略，不给估算值；旧缓存中的reason也不会覆盖当前真实字段。题材/资格仍由真实元数据、关联与正篇日期规则判断。关于页按真实/fixture模式说明资料来源，不称缓存数据“实时”；追番说明按是否读取账号收藏显示状态，未实现写回就不声称同步成功。显式fixture只用于测试，保持演示标记。

默认磨砂底层持续存在；激活且图片准备成功后，真实内容磨砂在0.45秒内交叉淡入并让默认底淡出，退出反向淡回。清晰横幅也保留出场节点直到自身淡出/位移完成，不随输入nil直接移除。新输入取消旧加载，减少动态效果直接切换，减少透明度仍使用实色。动画不控制焦点/视口，不增加旧spacer或定时送焦点。

DISC-006追加：预览可刷新条目详情统计，模型以Hub/id在5分钟内复用，失败不造数。简介只改布局：590pt、6行/有前作5行，自然换行显示原文，不改内容。


<a id="history-integrations-setup-fdd602ba"></a>

## 原文件：docs/development/INTEGRATIONS_SETUP.md

<a id="history-integrations-setup-fdd602ba--电视独立接入与本地开发配置"></a>
# 电视独立接入与本地开发配置

> 2026-11-03 · TV-DIRECT-001 / ADR-047/048。日常使用只运行 tvOS App；不启动 Hub、数据库或常驻电脑。用户已填写服务凭据，真实状态见 [CURRENT_STATE](HISTORY.md#history-current-state-f2c2031a)。本轮仅模拟器，不构建/安装实体机。

<a id="history-integrations-setup-fdd602ba--服务与凭据"></a>
## 服务与凭据

| 服务 | 当前使用方式 | 配置 |
|---|---|---|
| Bangumi 公开资料 | 电视直接访问，沿用官方/ECH/自建/匿名镜像线路 | 不需要密钥 |
| Bangumi 账号 | 电视原生邮箱/密码/图片验证码登录，自动生成个人令牌；也可导入自己的令牌 | 账号由用户在电视界面自行输入，密码不保存，不进入.env或聊天 |
| 图片对应表与图片 CDN | 公开对应表优先，命中横幅/Logo不需要token | 不需要密钥 |
| TMDB 搜索/分集图 | 电视直接向官方API发送Bearer token | `TMDB_READ_ACCESS_TOKEN`，填token原文，不加Bearer前缀 |
| 弹弹play | 电视直接签名、按需匹配/取数与缓存，媒体时钟绘制 | `DANDANPLAY_APP_ID` / `DANDANPLAY_APP_SECRET` |
| 在线源 | 全量读取MajoSissi online.json，保留全部在线源；支持三种搜索格式、线路/章节、静态解析及AVKit | 不需要额外通用API key，广告不作为禁用条件 |

凭据申请入口：[TMDB](https://www.themoviedb.org/settings/api)、[弹弹play开发者中心](https://dev.dandanplay.com/)；当前网页登录不依赖Bangumi OAuth应用、回调域名或额外服务器。应用凭据在客户端不能承诺不可提取，当前按用户自用场景实施。

<a id="history-integrations-setup-fdd602ba--模拟器构建和配置"></a>
## 模拟器构建和配置

现有 `.env` 仅为开发主机秘密输入，不整份打包、打印、提交或复制到电视。普通使用也可以在电视“我的 → 数据服务与配置 → 配置服务凭据”通过原生安全输入控件填写，保存到设备Keychain；留空保留已有值。

```sh
xcodegen generate
xcodebuild -project Doki.xcodeproj -scheme DokiTV \
  -destination 'platform=tvOS Simulator,id=A3FD875C-F0DC-4BCE-880D-C4F6680D3C97' \
  -derivedDataPath .local/DerivedData CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- build-for-testing
xcrun simctl install A3FD875C-F0DC-4BCE-880D-C4F6680D3C97 \
  .local/DerivedData/Build/Products/Debug-appletvsimulator/Doki.app
python3 scripts/provision-tv-simulator.py A3FD875C-F0DC-4BCE-880D-C4F6680D3C97
xcrun simctl launch A3FD875C-F0DC-4BCE-880D-C4F6680D3C97 com.doki.tv
```

模拟器必须保留ad-hoc签名与Simulator专用application-identifier/keychain组；`CODE_SIGNING_ALLOWED=NO`会造成真实Keychain的-34018权限失败，不能用明文文件冒充安全保存。模拟器权限仅由project.yml按SDK配置，未建立或验证实体机签名。配置脚本校验tvOS模拟器UDID，只复制上述三个API字段到模式0600的中转文件；正常启动成功导入Keychain后删除，不包含数据库、Hub密钥或Bangumi密码。导入失败会明确显示原因。

当前开发主机透明代理可能将公网解析为198.18/15。仅该调试网络可用 `SIMCTL_CHILD_DOKI_ALLOW_BENCHMARK_DNS=1` 前缀启动；测试可传 `DOKI_ALLOW_BENCHMARK_DNS=1`。这不是系统DNS或Surge配置变更，Release不接受此例外；普通网络不要设置。私网、loopback与IPv6本地地址仍拒绝。当前是解析前地址检查，未宣称连接级DNS pinning或AVPlayer全部子资源隔离完成。

<a id="history-integrations-setup-fdd602ba--电视操作"></a>
## 电视操作

1. “我的 → Bangumi账号”：电视原生登录或个人令牌导入；登录后读取追番。退出清除本机登录，官网令牌可在Bangumi官网撤销；不冒称本地退出已撤销上游令牌。
2. 选择番剧/章节并播放：筛选片源名称，选择订阅中任一源，核对作品和片源集号，再选择线路。确认的章节映射会保存，下次可以重用并复验。切到未验证时间轴从头播放，同一资源可恢复秒数。
3. 播放失败可重新解析同一章节；更换线路时重新核对。完整浏览器、验证码挑战、无法原生传递的媒体headers或不支持格式，会明确返回不兼容，不代播演示片。
4. 开启弹幕后按需匹配，在详情/播放器里确认章节、搜索其他作品、取消匹配或调偏移。正片编号与S/C特别篇分开，偏移按资源保存；弹幕失败不阻塞视频。PiP/AirPlay不承诺携带自绘弹幕。
5. 观看位置、本机意图队列与可清理资料/图片分开。账号切换隔离追番、已看、续播和旧队列；旧回调不能覆盖新播放会话。收藏/已看直接写回Bangumi并退避重试；真实写回需用户自行登录验收，不把本机队列确认当作实网证据。
6. “缓存与同步”的设置备份在本机，不包含凭据或观看记录。跨设备秒数续播未实施，不依赖隐藏云后台。

<a id="history-integrations-setup-fdd602ba--验证边界与来源"></a>
## 验证边界与来源

`python3 scripts/probe-direct-services.py`只读取本机凭据并向固定官方接口发出最小请求，输出脱敏HTTP/业务状态，不输出密钥。Core离线测试、主机真实请求、模拟器原生客户端取数、模拟器实播与实体机完整播放分别记录于WORK_LOG。

HTML解析依赖固定SwiftSoup 2.14.3（MIT），许可证随App打包；规则与图片来源/许可分别记录，不假定聚合库统一授权覆盖全部资源。官方协议依据：[Bangumi OpenAPI](https://bangumi.github.io/api/)、[TMDB认证](https://developer.themoviedb.org/docs/authentication-application)、[弹弹play](https://doc.dandanplay.com/open/)。完整执行与限制见[独立接入方案](HISTORY.md#history-izuko-integration-plan-d51299d9)。

EPISODE-ART-001：分集图同时读取公开对应表的`tv/id`与`tv/id/season/n`来源，按明确季集映射加载；新集可按同季唯一编号/日期锚点补齐。无对应、无剧照或核对不通过继续显示数字占位。当前《学生会也有洞！》前5集已完成真实模拟器下载、解码与显示，其他作品不据此升级验收。


<a id="history-izuko-integration-plan-d51299d9"></a>

## 原文件：docs/development/IZUKO_INTEGRATION_PLAN.md

<a id="history-izuko-integration-plan-d51299d9--按-izuko-机制推进电视独立接入"></a>
# 按 izuko 机制推进电视独立接入

> 2026-11-03 最新修订（ADR-047/048）：用户明确要求使用时完全在电视上完成、不依赖 Hub；此前 tvOS + 必需 Hub 方案由本版覆盖。用户已填本地凭据，开发脚本只读取三个白名单字段用于模拟器Keychain，未打印秘密值。已实施电视独立登录/同步、凭据、图片、全量源规则、播放与弹幕；当前验证范围见 CURRENT_STATE，暂不构建/安装实体机。

2026-11-03追加PLAY-AUTO-001 / ADR-050：[自动播放调度](HISTORY.md#history-automatic-playback-75563d14)。真实条目默认自动找源，人工选源改为修正入口；补候选筛选、作品线路复用、接口取流/规则匹配及有限恢复。下文TV-DIRECT-001的手动入口描述属于前一批状态；浏览器和任意媒体请求头限制继续存在。

<a id="history-izuko-integration-plan-d51299d9--1-当前产品目标"></a>
## 1. 当前产品目标

Doki 作为独立 tvOS App 运行：Mac 只用于开发、构建和模拟器，观看时不需要 Mac/NAS/云服务器。电视直接访问 Bangumi、TMDB、弹弹play及选定视频源，不将后台改名后继续作为外部依赖。现有 Server 代码保留为历史研究/回放材料，不要求启动、迁移数据库、配对或部署。首版仍不新增其他平台客户端。

登录、图片、源搜索、解析、续播/明确意图同步和弹幕继续参考 izuko 固定版本 b77f8688f28836681514ecd6363bb7945a1f3bfd；NAV-001 与 AVKit 保留。平台执行方式改为 Swift 业务包与 tvOS 适配层；不移植 Android WebView、Chromium或私有WebKit。

<a id="history-izuko-integration-plan-d51299d9--2-能力迁移与真实限制"></a>
## 2. 能力迁移与真实限制

| 能力 | 电视独立方案 | 当前与验收边界 |
|---|---|---|
| 公开资料/搜索/日历 | 沿用已有无 Hub 的 Bangumi 读取、线路与缓存 | 已有局部实网/模拟器证据，不因换方案升级验收 |
| Bangumi 登录 | 原生表单展示官网验证码，电视通过 HTTP 登录并生成个人令牌；个人令牌导入为备用。凭据进 Keychain，不持久保存密码 | Swift适配与官方线路凭据隔离已实现，合成协议/Keychain测试通过；真实账号登录待用户自行操作验证。无需运行 Hub 网页或输入 Hub 配对码 |
| 收藏/已看 | 电视直接调用 Bangumi；本地队列、账号绑定隔离、修订与失败重试 | 迁移已有明确意图规则，不依赖 PostgreSQL/outbox 服务进程；真实写回前明确测试条目/操作 |
| 图片 | 公开对应表优先，缺失时直接用自有 TMDB token；明确季集映射、日期/集名校验与人工修正 | 映射命中横幅无需 token；电视TMDB搜索/映射与明确映射分集图代码已实现，实网搜索已通过；全部分集图仍待验收 |
| 源订阅 | 电视下载指定 online.json，检查 factory/version，维护稳定源身份/快照与差异更新 | 全量保留在线源，不因广告停用；规则兼容不等于站点实播通过，浏览器依赖等限制逐源说明 |
| 源解析 | URLSession/SwiftSoup/有界JSON路径解析；原生video/player配置/URL解码及最多三层受控静态iframe，限制资源与可调用能力 | tvOS 无公开 WebView。JavaScriptCore 不提供浏览器 DOM/网页网络栈，不能假装成网页嗅探；依赖完整浏览器、不可用挑战或不支持媒体协议的源标记不兼容 |
| 播放 | 优先使用可被 AVPlayer 公开接口直接消费的 HLS/MP4；稳定章节与临时地址分离，过期重新解析 | 不使用私有 header key。已支持HTTP/HTTPS与公开端口源、三种搜索格式及受控静态iframe解析；需要任意自定义媒体 headers/远端 relay 的源单列待验证，不当作无条件可播；确需本机资源适配时先做公开能力原型，不预承诺通用 HLS relay |
| 续播 | 电视保存检查点、暂停/seek/退出及定期更新，旧任务隔离；切源时间轴校验 | 主动回退可降低进度、手动未看优先；单电视续播纳入本轮。跨设备秒数同步不再假定有 Hub，也不冒称 Bangumi 提供该能力；如将来需要，另定系统云同步方案 |
| 弹幕 | 电视直接签名、匹配、按需取数/缓存；人工映射优先，可信 AniDB/Bangumi 线索校验，媒体时钟绘制 | 不需要用户登录弹弹play账号；自有凭据签名与真实取数已通过局部模拟器验证，302/int64有协议测试，配额/完整联调仍待验收。seek/暂停/倍速/切源切集清理，失败不阻塞视频，发送仍后置 |

苹果官方 Web views 设计说明列明 tvOS 不支持 WebView；本机 appletvos SDK 本批只读核对 WebKit.framework 缺失、JavaScriptCore.framework 存在。这不证明任何源或脚本已在电视运行。需要解码器/浏览器/重编码才能播放的候选不扩大到首版，不以偷偷增加云解析服务满足“无 Hub”。

<a id="history-izuko-integration-plan-d51299d9--3-执行顺序与完成条件"></a>
## 3. 执行顺序与完成条件

沿用现有任务 ID，但原表中依赖 Hub 部署/配对/持久数据库的运行门槛由 ADR-047 替代；既有 Hub verified 只代表历史服务端实现。

| 批次 / 任务 | 工作 | 模拟器阶段退出条件 |
|---|---|---|
| 第一批：AUTH-001、META-001、DAN-001准备 | 增加电视端凭据配置适配、Keychain 与服务直连；迁移登录与签名协议，隔离公开镜像和带凭据请求 | 无 Hub 启动路径；原生登录/令牌导入与真实服务最小请求分别验证，秘密不出日志 |
| 第二批：SRC-001、PLAY-001 | 源规则执行、搜索/线路/章节、HTTP解析、AVKit直播放与过期恢复 | 无Hub时从条目找到正确章节并实际播放；seek/暂停/退出续播；全量规则可选择，实播按具体源分别报告 |
| 第三批：SYNC-001、META-001 | 电视直接收藏/已看同步队列、断网恢复、账号切换隔离、补图/分集匹配 | 主动回看、手动未看、旧队列隔离与真实写回分别验证，不清空已有图片 |
| 第四批：DAN-001/002/003 | 自有应用真实匹配/取数与媒体时钟、手动修正、偏移和显示设置 | 真实视频正确章节的弹幕、seek/倍速/暂停/切集，以及失败不阻塞视频 |
| 第五批：SRC-002、QA-001；OPS-001调整 | 全量源失败恢复、应用生命周期/存储恢复和无服务器完整流程；原Hub部署/数据库恢复后置 | 仅在电视模拟器验证，不构建/安装实体机；实体机完整集、网络与性能验收继续明确未完成 |

纯电视方案需要验证电视自身网络对各站点的可达性；不自动修改系统代理/Surge。tvOS本地存储可能受系统回收，缓存与用户意图分开，不能承诺应用删除/设备重置后仍保有未上传的秒数记录。真实接口、模拟器播放和真机完整播放分开报告；暂不安排实体机构建/安装，不以模拟器结果关闭真机验收。

<a id="history-izuko-integration-plan-d51299d9--4-凭据与用户需要提供的内容"></a>
## 4. 凭据与用户需要提供的内容

用户已称本机 .env 中 TMDB_READ_ACCESS_TOKEN、DANDANPLAY_APP_ID、DANDANPLAY_APP_SECRET 均已填写；无需重填或发到聊天。现有 .env 是开发主机的秘密输入，tvOS App 不会自动读取它。已实现本地开发配置/受控导入到模拟器 Keychain 的流程，不能把整份 .env（含数据库和签名密钥）打包进 App，不修改或打印已有密钥。只允许明确白名单的服务凭据进入私有开发安装流程。

长期凭据在设备Keychain使用可用的数据保护能力；应用运行所需的AppSecret在客户端不能承诺绝对保密。当前为用户自用凭据；如未来公开分发，单独核对服务商对客户端接入、配额及凭据分发的要求，不能声称编译进安装包就安全，也不擅自新增后台。

现在不再需要提供 Hub 主机、LAN HTTPS 地址、域名、数据库、服务器或设备配对信息；不需要申请新的 Bangumi OAuth 应用。需要真实账号验证时用户在电视原生表单/本地令牌入口自行操作，不向聊天提供密码。常看番剧/集数可选用于验收。实体机型号/签名信息留待用户日后要求真机阶段再收集。

已有Hub网页及BGM OAuth配置说明保留作历史，不是当前登录/运行要求。缺少密钥、凭据无效、真实接口失败与无数据分别显示；填写完成不升级为真实接口verified。

<a id="history-izuko-integration-plan-d51299d9--5-固定参考与协议依据"></a>
## 5. 固定参考与协议依据

- 登录：[BangumiWebLogin.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/session/auth/BangumiWebLogin.kt)。
- 图片：[TmdbImageService.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/data/network/TmdbImageService.kt)、[TmdbEpisodeMatcher.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/data/network/TmdbEpisodeMatcher.kt)。
- 订阅/视频：[BundledSubscriptions.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/mediasource/subscription/BundledSubscriptions.kt)、[AndroidWebMediaResolver.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/androidMain/kotlin/domain/media/resolver/AndroidWebMediaResolver.kt)；Doki 指定输入为 [MajoSissi online.json](https://github.com/MajoSissi/animeko-source/blob/main/dist/online.json)。
- 同步：[EpisodeCollectionSyncer.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/data/repository/episode/EpisodeCollectionSyncer.kt)。Doki 的 epoch/版本冲突规则沿用 v0.4，不宣称上游已经实现相同裁决。
- 弹幕：[DandanplayDanmakuProvider.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/danmaku/dandanplay/src/commonMain/kotlin/DandanplayDanmakuProvider.kt)、[构建凭据注入](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/.github/workflows/fork-release.yml#L108-L122)。
- 2026-11-03 本批复核官方 [TMDB Bearer 认证](https://developer.themoviedb.org/docs/authentication-application)、[弹弹play应用申请与签名](https://doc.dandanplay.com/open/)；详细时钟/ID/匹配要求沿用 [DANDANPLAY](HISTORY.md#history-dandanplay-28293843)，接口实现边界沿用 [API_CONTRACTS](HISTORY.md#history-api-contracts-0be506d5)，验收沿用 [ACCEPTANCE](HISTORY.md#history-acceptance-c762fd72)。


<a id="history-manual-source-memory-331c226d"></a>

## 原文件：docs/development/MANUAL_SOURCE_MEMORY.md

<a id="history-manual-source-memory-331c226d--src-003c--手动选源换源与还原方案"></a>
# SRC-003C · 手动选源、换源与还原方案

> 状态：`implemented_unverified`（2026-11-03 首版）。已实现手动记忆模型/存储、按线路位置还原、自动不覆盖手动记忆、选源页的当前/上次手动/候选三组、“记住/还原/清除”、换源继续进度与来源标记；播放器内独立还原面板、真实源手选与实播仍未完成。未移植 Compose/Android 代码，未做实播验证。

> 2026-11-04 UI-SRC-010 更新：播放器内原生双栏面板已实现，手动源→确认作品→确认线路/剧集；不再采用首项/单集自动兜底。确认写入手动线路位置记忆，下集沿用现有位置还原。跨源从头播放，可显式选择沿用时间轴。原页的三组、记住/清除按钮为历史UI，不再作为当前入口描述；独立清除/临时不记住入口待恢复，不声称已具备。参见 CURRENT_STATE 与 ADR-051。真实源手选/实播与真机仍未验收。

> 2026-11-04 UI-SRC-011 进一步覆盖播放器内双栏面板：按用户音频菜单截图改为AVKit原生弹出菜单，分步确认源/作品/剧集。系统选择动作收起后继续视频，下一步从换源菜单进入；首次播放完整人工修正页保持独立。手动记忆/进度策略保持ADR-051，表现边界见ADR-052与CURRENT_STATE。

> 2026-11-04 UI-SRC-012：首次播放的双栏人工修正页也已替换，准备/手动/失败恢复共用UIKit原生选项菜单，确认作品/线路/集数并保留手动位置记忆；等待页仅片名/集数与状态。应用自有按钮可更新显示中的菜单，播放器内AVKit菜单仍按ADR-052报告选后收起行为。旧筛选输入与双栏列表不再是当前入口。

<a id="history-manual-source-memory-331c226d--实现进度2026-11-03"></a>
## 实现进度（2026-11-03）

| 批次 | 状态 | 说明 |
|---|---|---|
| A 模型与迁移 | `implemented_unverified` | `ManualSourceMemory`、`DirectSourceBinding.provenance`、`doki.manual-memory.v1` / `doki.remember-manual.v1`；旧绑定仍可解码为自动来源。独立 `EpisodeBinding` / `SubjectAutoPreference` 类型未拆，暂由现有绑定与 `preferredOnlineRules` 承担 |
| B 还原算法 | `implemented_unverified` | 线路下标+名称、位置映射、CAS、失效删除、失败冷却；Core 测试覆盖 |
| C 手动换源面板 | `implemented_unverified` | 手动面板有当前线路、上次手动、候选三组；记住/恢复/清除、继续进度；点自动候选会清除手动记忆。播放器内独立面板未拆，入口仍是选源页 |
| D 与自动/时延整合 | `implemented_unverified` | 自动找源先试手动记忆，自动不写手动记忆；回放当前串行在自动之前，未做 1.2 秒并行优先级窗口 |
| E 测试与验收 | `in_progress` | Core 133、tvOS 模型 60（7 skip）、Playback 8 通过；模拟器 UI 与真实源手选未验 |

<a id="history-manual-source-memory-331c226d--0-先对齐手动还原指什么"></a>
## 0. 先对齐“手动还原”指什么

本文把它拆成三件可独立验收的事，覆盖常见理解：

1. **手动选过的线路，下一集自动还原**：用户手动找到某个源/线路/第 N 项并播放，下一集优先按同一线路的“下一项”继续，而不是重新自动匹配。
2. **播放中手动换源，还原当前进度**：用户从源面板换到另一条线路，若时间轴可确认，继续当前秒数；不同剪辑则从头播，并明确告知。
3. **一键还原上次手动线路 / 清除记忆回到自动**：自动选择选错或想回手动线路时，不需要重新搜索；清除后下一集回到自动选择。

如果你说的“手动还原”是恢复默认数据源、撤销删除订阅或恢复备份，那不是本文范围，告诉我再单独出方案。

<a id="history-manual-source-memory-331c226d--1-izuko-是怎么做的"></a>
## 1. izuko 是怎么做的

<a id="history-manual-source-memory-331c226d--11-手动查找与记忆写入"></a>
### 1.1 手动查找与记忆写入

- 手动查找由 `ManualBrowseState`（`ui-mediaselect/.../manual/ManualBrowseState.kt`）管理：选源 → 搜索条目 → 打开线路 → 点某一项播放。
- 点播放时 `createMedia(...)` 把“站点上的第 `episodeIndex` 项”当作当前集 `episodeInfo.sort` 生成资源；同时构造 `ManualBrowseMemory`：
  - `mediaSourceId`、`BrowseSubject`（条目名/地址）、`channelIndex`、`channelName`、`episodeIndex`、`playedAsSort`。
- 只有“记住选择”开着才写记忆；关着时 `selectTemporarily(media)` 只播这一次，不写记忆（`EpisodeViewModel.playBrowsedMedia`）。
- “记住选择”默认开启；关掉会删除该条目已有记忆，避免下一集还按旧记忆回放（`EpisodeViewModel` 的 `onRememberSelectionChange`）。

<a id="history-manual-source-memory-331c226d--12-记忆的存储与并发"></a>
### 1.2 记忆的存储与并发

`ManualBrowseMemoryRepository` 按 Bangumi `subjectId` 存一条记忆，提供：

- `set` / `remove`；
- `setIf(expected, memory)` / `removeIf(expected)`：只有当前记忆仍等于读到的旧值时才写/删。

这是为了处理“回放读记忆 → 请求条目页 → 写回”期间用户又手动“播放并记住”了新线路：旧回放不能覆盖新选择。

<a id="history-manual-source-memory-331c226d--13-下一集怎么还原"></a>
### 1.3 下一集怎么还原

`ReplayBrowseMemoryUseCase` 在自动匹配之前执行（`AutoSelectExtension`）：

1. 已有选择（用户已经手选）→ 不碰，交给选择器。
2. 取该条目记忆；没有 → 自动匹配。
3. 找到记忆里的源，且该源仍启用、支持浏览；否则 → 自动匹配（不删记忆，源可能只是临时禁用）。
4. `browseSubject(memory.subject)` 取线路；空/超时（15 秒）→ 自动匹配。
5. 线路：先按下标 + 名称匹配，再按名称找；都找不到才认为记忆结构性失效，`removeIf` 删除，避免每集都白请求一次。
6. **按位置映射集**：上次把第 `k` 项当作第 `p` 集播放，这次第 `t` 集取第 `k + (t - p)` 项；要求同为普通集或同一种特别篇，且差为整数。**不拿站点集号与 Bangumi 集号比较**，因为站点可能从 0 编、从总集数编、续季从 1 编、OVA 接在正片后面。
7. 命中 → `createMedia` → `select`（正式选择，写偏好）→ CAS 更新记忆里的 `episodeIndex` / `playedAsSort`。
8. 越界 → 不删记忆，交给自动匹配（站点之后可能更新）。
9. 超时/网络/解析失败 → 静默回落自动匹配，不弹验证码；空条目页的记忆会记 10 分钟“结构性未命中”，避免每集重复付一次请求。

<a id="history-manual-source-memory-331c226d--14-手动选择与自动选择的边界"></a>
### 1.4 手动选择与自动选择的边界

- 手动查找点播放且记住 → 写浏览记忆。
- 在普通选源面板点一个候选（不是手动查找）→ `MediaSelectorState.onUserSelect = { forgetBrowseMemory() }`，清除浏览记忆；下一次回到自动匹配。
- 自动选择/播放失败换源不会写浏览记忆，也不会覆盖它。
- 记忆只是“优先尝试”，不是永久偏好；失败就回自动，不阻塞播放。

<a id="history-manual-source-memory-331c226d--15-换源时怎么保留进度"></a>
### 1.5 换源时怎么保留进度

- `LoadMediaOnSelectExtension` 在选中资源变化时调用 `playerSession.loadMedia(media, ..., startPositionMillis)`。
- `startPositionMillis` 来自 `RememberPlayProgressExtension`：如果换的是同一集（`loadedEpisodeId == episodeId`），用 `lastPlayed` 记录的当前播放位置；否则用该集的续播位置。
- 所以 izuko 手动换源默认能接着当前秒数播；它没有 Doki 这种“时间轴未验证就从头”的额外门槛。

<a id="history-manual-source-memory-331c226d--16-tv-端表现"></a>
### 1.6 TV 端表现

- TV 选源面板有“手动查找”一栏（`TvSourceRailKeys.MANUAL`），打开时按需搜索；手动点一集后交给宿主选择器并写记忆。
- 没有单独的“还原手动线路”按钮：下一集自动回放记忆；用户也可以再进手动查找重新选。

<a id="history-manual-source-memory-331c226d--2-doki-现在差在哪"></a>
## 2. Doki 现在差在哪

| 能力 | izuko | Doki 当前 | 后果 |
|---|---|---|---|
| 手动/自动记忆分离 | 浏览记忆只由手动查找写入；自动不覆盖 | `sourceBindings` / `subjectSourceBindings` 由自动和手动共同写入，没有来源标记 | 自动选择会把用户手动选的线路覆盖掉 |
| 记住开关 | 有，默认开；关掉清记忆 | 没有；每次选择都写 | 用户无法“只这一次手动”或回到自动 |
| 集号映射 | 按线路内位置 `k + (t-p)`，不比集号 | `binding.episode.number + (targetSort - bgmSort)`，按站点集号线性外推 | 站点集号与 Bangumi 不一致时下一集找不到或找错 |
| 线路身份 | `channelIndex + channelName` | 只存 `episode.channel` 字符串 | 线路顺序变化/同名线路时无法还原 |
| 结构性失效 | 空页/线路消失才删；越界保留；10 分钟未命中缓存 | 无；每次重试都发请求 | 死记忆每集都拖慢首播 |
| 并发写 | `setIf` / `removeIf` CAS | 直接覆盖字典 | 回放请求期间用户手选会被旧结果覆盖 |
| 手动换源进度 | 同一集沿用当前播放位置 | `recoverDirectPlayback` 固定 `startAt: 0` | 换源从头开始，用户丢失进度 |
| 换源入口 | 源面板直接选候选/手动查找 | 播放器“换源”进入完整手动搜索流程 | 换一次源要重新搜索，慢且打断 |
| 还原/清除 | 下一集自动回放；自动面板点选清记忆 | 无显式还原、无清除、无来源标识 | 选错了只能再手动找一次 |

关键代码位置：

- [DirectPlaybackModel.swift:14](../Packages/DokiAppCore/Sources/DokiAppCore/DirectPlaybackModel.swift#L14)（绑定结构）、[:25](../Packages/DokiAppCore/Sources/DokiAppCore/DirectPlaybackModel.swift#L25)（自动找源复用）、[:65](../Packages/DokiAppCore/Sources/DokiAppCore/DirectPlaybackModel.swift#L65)（换源 `startAt: 0`）、[:106](../Packages/DokiAppCore/Sources/DokiAppCore/DirectPlaybackModel.swift#L106)（写入绑定）。
- [AppModel.swift:922](../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift#L922)（进入手动准备面板）。

<a id="history-manual-source-memory-331c226d--3-doki-方案"></a>
## 3. Doki 方案

<a id="history-manual-source-memory-331c226d--31-数据模型"></a>
### 3.1 数据模型

```swift
struct ManualSourceMemory: Codable, Sendable {
    let subjectID: String              // bgm-xxx
    let ruleID: String                 // 当前规则 id
    let ruleHost: String               // 规则改名/换 id 时的回退识别
    let ruleName: String
    let subject: OnlineSourceSubject   // 站点条目（name/url/sourceID）
    let channelIndex: Int
    let channelName: String?
    let episodeIndex: Int              // 站点线路里的第几项
    let playedAsSort: Double           // 这一项被当作 Bangumi 第几集播放
    let updatedAt: Date
    var consecutiveFailures: Int
    var unavailableUntil: Date?
}

struct EpisodeBinding: Codable, Sendable {
    let episodeID: String              // Bangumi 章节 id
    let bgmEpisodeID: Int
    let ruleID: String
    let subject: OnlineSourceSubject
    let episode: OnlineSourceEpisode
    let mediaID: String
    let provenance: Provenance         // auto / manual / memoryRestore / autoRecovery / manualTemporary
    let updatedAt: Date
}

struct SubjectAutoPreference: Codable, Sendable {
    let subjectID: String
    let ruleID: String
    let channel: String?
    let lastSuccessAt: Date
}
```

- 手动记忆与自动偏好**分开存**：自动选择只更新 `EpisodeBinding`（provenance = auto）和 `SubjectAutoPreference`，绝不动 `ManualSourceMemory`。
- `EpisodeBinding` 用于本集重解/续播/失败恢复；`ManualSourceMemory` 用于下一集还原与显式“还原上次手动线路”。
- 旧 `DirectSourceBinding` / `DirectSubjectSourceBinding` 保留解码一版，迁移为 `EpisodeBinding`（provenance = auto）；不自动猜哪条是手动记忆，用户可用新的“记住当前线路”动作升级。

<a id="history-manual-source-memory-331c226d--32-什么时候写记忆"></a>
### 3.2 什么时候写记忆

| 操作 | 写 `ManualSourceMemory` | 写 `EpisodeBinding` |
|---|---|---|
| 手动查找点播放，“记住选择”开 | 是（覆盖） | 是，provenance = manual |
| 手动查找点播放，“记住选择”关 | 否 | 是，provenance = manualTemporary |
| 输入自动候选并播放 | 否 | 是，provenance = auto |
| 在源面板点一个自动候选 | 否，并清除该条目旧记忆（同 izuko `onUserSelect`） | 是，provenance = manual |
| 记忆还原成功 | CAS 更新 index/playedAsSort | 是，provenance = memoryRestore |
| 播放失败自动换源 | 否 | 是，provenance = autoRecovery |
| 用户点“清除手动记忆” | 删除 | 不变 |

“记住选择”默认开；关掉时删除该条目记忆，避免下一集继续按旧记忆回放。开关状态持久化。

Doki 的 `OnlineSourceEpisode` 是扁平数组，只带 `channel` 字符串；手动点播放时按当前条目页里线路的**出现顺序**计算 `channelIndex`，线路名为空时用序号占位。同一线路的多个同名项仍按数组顺序保留，不能用集号或 URL 反推下标。

<a id="history-manual-source-memory-331c226d--33-还原算法下一集--显式还原共用"></a>
### 3.3 还原算法（下一集 / 显式还原共用）

```text
replay(subjectID, targetEpisode):
  guard 当前没有用户刚做出的选择
  memory = memoryStore[subjectID]; 没有 → miss
  guard memory.unavailableUntil 未到
  rule = 当前规则里 id == memory.ruleID
         或 host+name 匹配的规则（处理订阅改名/换 id）
  guard rule 存在、启用、supported
  pages = episodes(memory.subject, rule)  // 10 分钟缓存，3 秒超时
  guard pages 非空
  channels = 按出现顺序分组(pages, by: channel)
  channel = channels[safe: memory.channelIndex] where name == memory.channelName
            ?? channels.first where name == memory.channelName
            ?? { removeIf(unchanged); return miss }
  offset = target.sort - memory.playedAsSort
  guard 两者都是普通集 && offset 是整数
  index = memory.episodeIndex + Int(offset)
  episode = channel.episodes[safe: index] ?? { return miss } // 越界保留记忆
  candidate = Candidate(rule, memory.subject, episode)
  asset = resolve(candidate, timeout: 3.5s)
  on success:
      select(candidate, asset, provenance: memoryRestore)
      memoryStore.setIf(expected: memory, updated: memory + index/playedAsSort/channel)
      return hit
  on failure:
      memory.consecutiveFailures += 1
      if >= 2: memory.unavailableUntil = now + 10min
      保留记忆，return miss
```

关键点：

- **不比集号**：只按线路内位置映射；`episode.number` 只用于展示/诊断，不参与“是不是这一集”的判断。
- **线路身份**：`channelIndex + channelName` 双重匹配；顺序变化时按名字找；都找不到才认为结构性失效。
- **CAS 写回**：从读记忆到写回之间可能隔一次条目页请求；用户在这期间手动选了新线路，旧回放不能覆盖。写回时比较 `revision`（或整个结构相等），不等就放弃写。
- **结构性失效才删**：条目页为空、线路消失；越界、超时、解析失败不删记忆。
- **冷却**：连续 2 次解析失败 → 10 分钟内不再自动回放，但显式“还原”仍可手动触发；避免每集先失败一次再自动。
- **超时**：还原最多 3.5 秒；超时直接走自动，不阻塞首播。
- **不弹验证码**：还原只做静默尝试，失败交给正常搜索/手动入口。

<a id="history-manual-source-memory-331c226d--34-与自动选择并行"></a>
### 3.4 与自动选择并行

为了不拖慢首播，还原和自动快车道**同时开始**：

```text
t=0    开始 replay（1 次条目页 + 1 次解析）
t=0    开始自动快车道
t<1s   replay 成功 → 选它（手动意图优先），暂停自动
t=1s   自动已有可播候选、replay 还没回 → 等 replay 到 1.2s
t=1.2s replay 仍没回 → 先播自动候选；replay 结果之后只作为“上次手动线路可用”提示，不自动打断
```

- 如果 replay 命中但解析较慢，自动候选已经在播，不自动切换；面板里显示“上次手动线路可用”，用户一键还原。
- 如果 replay 失败，自动选择正常继续；健康度记录这次源级失败。
- 用户已经手选/已经起播时，replay 取消，不覆盖当前选择。

<a id="history-manual-source-memory-331c226d--35-手动换源与进度还原"></a>
### 3.5 手动换源与进度还原

播放器“换源”不再进入完整手动搜索，而是打开新的 `SourcePanel`：

1. **当前播放卡**：源/线路/集号/“当前”。
2. **上次手动线路卡**：如果存在记忆且当前不是它，显示“还原上次手动线路”。
3. **候选列表**：来自当前搜索会话的候选，逐条显示源/线路/tier/集号/状态；选中即换源，不再搜索。
4. **手动查找入口**：保留现有的完整搜索，作为兜底。
5. **清除手动记忆**：只清记忆，不影响当前播放。

换源时的进度策略：

| 情况 | 默认行为 |
|---|---|
| 同一规则 + 同一线路 + 同一站点集 | 从当前秒数继续 |
| 不同规则/线路，新资源时长与 Bangumi 集时长差 ≤ 2 秒（或 ≤ 0.5%） | 从当前秒数继续，提示“已按同一时间轴继续” |
| 时长差超过阈值 / 时长未知 | 从头播放，提示“不同剪辑/未验证，已从头播放” |
| 用户明确点“继续当前进度” | 即使未验证也从当前秒数尝试；失败/明显错位时再从头 |
| 用户明确点“从头播放” | 从 0 开始 |

实现上把 `DirectSourceSelection.startAt` 扩展为：

```swift
enum ResumePolicy {
    case sameTimelineOnly   // 默认：只有验证同时间轴才继承
    case always(Double)     // 用户明确要继续
    case never              // 用户明确从头
}
```

`presentDirectAsset` 据此计算起播位置；换源面板同时显示“从头播放”和“继续当前进度”两个动作，默认动作按上表。

<a id="history-manual-source-memory-331c226d--36-显式还原上次手动线路"></a>
### 3.6 显式“还原上次手动线路”

- 入口：播放器源面板的“上次手动线路”卡；仅当存在记忆且当前绑定 provenance 不是 `memoryRestore` 时显示。
- 行为：对**当前集**执行 3.3 的 replay；成功则换源（按 3.5 的进度策略），provenance = memoryRestore；失败显示阶段原因（源不可用/条目页空/线路消失/解析失败），保留当前播放。
- 如果当前已经是记忆还原的线路，按钮变为“已是手动线路”，不重复请求。
- 清除记忆后按钮消失；下一集自动选择。

<a id="history-manual-source-memory-331c226d--37-下一集与记忆更新"></a>
### 3.7 下一集与记忆更新

- 记忆还原成功后，把 `episodeIndex` 更新为本次命中的下标，`playedAsSort` 更新为当前 Bangumi 集号；下一集继续按位置 +1。
- 自动选择成功不更新手动记忆；下一集仍先尝试手动记忆。
- 站点新增/删除集导致位置变化：按位置映射可能错位；如果目标集时长与 Bangumi 差太多，播放后的时长核对（依赖 SRC-003/PLAY-002）会排除并换源，同时把该记忆标记为“需人工确认”（`unavailableUntil` 10 分钟），避免连续错。
- 用户手动修正集号后，记忆的 `playedAsSort` 以修正值为准；只对同作品生效。

<a id="history-manual-source-memory-331c226d--38-迁移与兼容"></a>
### 3.8 迁移与兼容

- 读取旧 `doki.source.bindings.v1` / `doki.source.subject-bindings.v1`，转成 `EpisodeBinding`（provenance = auto）；旧数据没有来源信息，不猜手动。
- 新增 `doki.manual-memory.v1` / `doki.episode-bindings.v2`；写新格式后保留旧键一个版本，回滚可读。
- 旧 `preferredOnlineRules` 继续作为自动排序的偏好，不升级为手动记忆；用户想固定线路时点“记住当前线路”。

<a id="history-manual-source-memory-331c226d--39-ui-文案与状态"></a>
### 3.9 UI 文案与状态

| 状态 | 显示 |
|---|---|
| 自动选择中 | “正在自动选择” |
| 自动选中 | 徽标“自动” |
| 手动查找选中 | 徽标“手动” |
| 记忆还原 | 徽标“记忆还原” + “上次手动线路” |
| 自动失败恢复 | 徽标“自动恢复” |
| 记忆不可用 | “上次手动线路暂不可用，已自动选择” |
| 已记住 | “已记住这条线路，下一集继续使用” |
| 清除 | “已清除手动记忆，下一集回到自动选择” |

<a id="history-manual-source-memory-331c226d--4-代码落点"></a>
## 4. 代码落点

新增 `Packages/DokiSources`（或先放 DokiCore，视 SRC-003 的包拆分进度）：

| 类型/文件 | 职责 |
|---|---|
| `ManualSourceMemory.swift` | 记忆模型、Codable、版本 |
| `ManualMemoryStore.swift` | 按 subject 读写、CAS、冷却、磁盘 |
| `ManualReplay.swift` | 3.3 的还原算法、线路/位置映射、超时 |
| `EpisodeBindingStore.swift` | 本集绑定、provenance、迁移 |
| `SourcePanelModel.swift` | 当前/记忆/候选三组状态与动作 |
| `ResumePolicy.swift` | 时间轴判定与起播位置 |

改造：

- [DirectPlaybackModel.swift](../Packages/DokiAppCore/Sources/DokiAppCore/DirectPlaybackModel.swift)：自动找源不再读写 `subjectSourceBindings`；接入 `ManualReplay`；`recoverDirectPlayback` 传入当前 `currentTime` 和 `ResumePolicy`。
- [AppModel.swift](../Packages/DokiAppCore/Sources/DokiAppCore/AppModel.swift)：播放器换源时捕获 `PlayerViewModel.currentTime`；源面板动作绑定。
- [PlayerScreen.swift](../App/tvOS/Screens/Player/PlayerScreen.swift)：源面板入口；换源确认/进度选择；记忆徽标。
- [DirectSourceSelectionView.swift](../App/tvOS/Screens/Profile/DirectSourceSelectionView.swift)：加“记住选择”开关、清除记忆、当前记忆展示。
- [PlayerViewModel.swift](../Packages/DokiAppCore/Sources/DokiAppCore/PlayerViewModel.swift)：起播位置、时长核对、换源时暂停/恢复。

<a id="history-manual-source-memory-331c226d--5-分批与验收"></a>
## 5. 分批与验收

| 批次 | 内容 | 预计 | DoD |
|---|---|---|---|
| A 模型与迁移 | `ManualSourceMemory` / `EpisodeBinding` / 旧数据迁移 / 存储 | 0.5～1 天 | 旧绑定可读；新格式可回滚；单测覆盖 |
| B 还原算法 | 位置映射、线路匹配、CAS、结构失效、冷却 | 1～1.5 天 | fixture：手动选第 5 项→下一集命中第 6 项；集号不一致仍命中；线路改名/顺序变化可回退 |
| C 手动换源面板 | 当前/记忆/候选三组、进度策略、清除/还原 | 1～2 天 | 播放中换源可继续进度；不同剪辑从头有提示；不需要重新搜索 |
| D 与自动/时延会话整合 | replay 与快车道并行、优先级窗口、失败回落 | 0.5～1 天 | replay 命中 < 1.5s；失败不阻塞首播；自动不覆盖手动记忆 |
| E 测试与验收 | 单测、fixture、模拟器 UI、真实源手选 | 1 天 | 手动选源/下一集/换源/清除全链路通过；真机单列 |

总计约 4～6 个开发日。

<a id="history-manual-source-memory-331c226d--51-测试"></a>
### 5.1 测试

- 单元：位置映射（普通集、SP 不混、整数差、越界）；线路 index+name；CAS；结构失效 TTL；冷却；旧格式迁移。
- 集成（本地 fixture）：手动选第 1 项 → 下一集第 2 项；站点从 0 编/总集数编仍按位置；线路顺序变化；源被禁用再启用；回放期间用户手选不被覆盖；自动候选点选清记忆；关“记住选择”清记忆。
- 模拟器 UI：手动选源 → 下一集自动还原 → 换源保留进度 → 清除记忆 → 自动选择；浅色/减少效果、遥控器返回。
- 真实源：选 2～3 个实际可用源，手选一集并验证下一集、换源、清除；证据与模拟器分开记录。

<a id="history-manual-source-memory-331c226d--52-验收指标"></a>
### 5.2 验收指标

- 下一集手动记忆还原成功（有缓存）p50 < 1.5 秒；
- 还原失败不阻塞首播：自动候选可按 SRC-003 的预算起播；
- 手动换源同时间轴继续，位置误差 < 2 秒；
- 不同剪辑明确从头，不出现“继续到错误位置”；
- 自动选择连续 3 次不覆盖手动记忆；
- 清除记忆后下一集不再先试手动线路。

<a id="history-manual-source-memory-331c226d--6-风险与取舍"></a>
## 6. 风险与取舍

| 风险 | 影响 | 处理 |
|---|---|---|
| 站点线路顺序变化 | 记忆指向错误项 | index + name 双匹配；名称找不到就回退，不硬套下标 |
| 站点新增/删除集 | 位置偏移 | 播放后时长核对；错集标记冷却；用户可清除记忆 |
| 订阅改名/换 id | 记忆找不到源 | `ruleHost + ruleName` 回退匹配 |
| 时间轴判定不准 | 换源后错位 | 默认只对已验证时间轴继承；明确提供“从头播放”；时长核对兜底 |
| 自动/手动记忆混淆 | 用户觉得“被改回去” | provenance 徽标；自动不写手动记忆；显式清除/还原 |
| 旧数据无法区分来源 | 迁移后没有手动记忆 | 迁移为 auto；提供“记住当前线路”一键升级，不冒充已有手动记忆 |
| 回放与用户操作竞争 | 旧结果覆盖新选择 | CAS + 已选中即取消 replay |

<a id="history-manual-source-memory-331c226d--7-需要确认"></a>
## 7. 需要确认

1. 本文对“手动还原”的三层理解是否对？如果你只指其中一层，我按那一层缩小范围。
2. “记住选择”默认开是否合适？还是默认只对本次有效、用户显式打开才记住？
3. 换源默认策略：同时间轴才继承（保守）还是默认继承、错位再从头（更接近 izuko）？我建议保守 + 明确按钮。
4. 手动记忆保留多久/多少条？建议每作品 1 条、90 天未用清理。


<a id="history-native-wall-migration-aec56666"></a>

## 原文件：docs/development/NATIVE_WALL_MIGRATION.md

<a id="history-native-wall-migration-aec56666--nav-001--原生焦点与视口容器替换"></a>
# NAV-001 · 原生焦点与视口容器替换

日期：2026-11-01。范围：仅 tvOS。状态以 [CURRENT_STATE](HISTORY.md#history-current-state-f2c2031a) 与 [WORK_LOG](handoff/WORK_LOG.md) 的实际验收记录为准。

<a id="history-native-wall-migration-aec56666--源码结论"></a>
## 源码结论

按用户“看 izuko 源码，整体替换方案，不再逐个修补”的要求，重新读取 [izuko-tv](https://github.com/GrahamZen/izuko-tv) 当前 main 返回的提交 `b77f8688f28836681514ecd6363bb7945a1f3bfd`（提交日期 2026-10-30）。

| 文件 | 实际机制 | Doki 对应实现 |
|---|---|---|
| [TvNativeRowWallView.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/tv/nativeview/TvNativeRowWallView.kt) | 原生容器管理逻辑行列、可见列、待落点与滚动停位；布局后解决 pending；方向事件不再交给另一层重复计算 | TVWallNavigation + TVWallController；布局完成后由公共焦点祖先请求更新 |
| [TvNativeGridPageView.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/tv/nativeview/TvNativeGridPageView.kt) | 网格与货架共享 Hero 舞台，原生视图管理焦点与布局 | 发现、追番、日历、搜索、我的、详情共享同一个 TVContentWall；表单与系统面板保留原生路径 |
| [TvNativeExploreList.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/tv/nativeview/TvNativeExploreList.kt) / [TvNativeStripView.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/tv/nativeview/TvNativeStripView.kt) | 行与横向停位分开记录；临近视口绑定；按需显露卡片 | 按当前布局计算各行左列与停位；仅保留附近及持焦点的原生宿主，逻辑 ID 不随回收改变 |
| [TvNativeHeroStage.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/tv/nativeview/TvNativeHeroStage.kt) / [TvNativeWallFocus.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/tv/nativeview/TvNativeWallFocus.kt) | 展示状态与焦点、业务导航分离，返回保持选中外观 | 预览 ID 与真实焦点分开；展开不插入滚动占位；详情走原生 NavigationStack，源卡片保留外观 |

这些源文件依赖 Kotlin、android.view 与 Android 列表/动画设施，不能直接加入 tvOS target。仓库元数据与实际 [LICENSE.txt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/LICENSE.txt) 均为 AGPLv3。本批独立编写 Swift/UIKit 容器，没有将上游 Kotlin、资源或 Android 运行库打包进 Doki；下载供研究的文件只在忽略的本地证据目录。

<a id="history-native-wall-migration-aec56666--替换边界"></a>
## 替换边界

- 根层仅挂载当前目的地的 NavigationStack。路径与最后聚焦 ID 保存在 AppModel；离开目的地的视图不参与焦点搜索。
- TVFocusRootController 是侧栏、搜索和内容的公共原生焦点祖先。根据 Apple 的 [requestFocusUpdate 文档](https://developer.apple.com/documentation/uikit/uifocussystem/requestfocusupdate(to:))，目标本身尚未包含焦点时，请求不会生效；公共祖先按 pending 目标给出 preferredFocusEnvironments。
- 方向输入只在 UIKit 的 shouldUpdateFocus 与无候选时的 movementDidFail 中计算一次。Responder 的 pressesBegan 不再移动焦点；系统可能已先移动，重复处理会再走一行。pending 已存在时不再处理同一失败通知。
- 内容的可操作状态同时读取 SwiftUI isEnabled 环境，侧栏禁用/启用会直接更新原生容器。不能把菜单打开时捕获的 active 布尔值当作之后的当前状态。
- 海报之间上下移动保留可见列；筛选、日期、操作按钮与海报区域之间移动恢复目标区域自己的位置。短行落最后一张，首尾不环绕。
- 展开预览调整原生布局停位；不再给 LazyVStack 插入动态 spacer，也不同时让 ScrollView 自动滚动与手动 scrollTo 竞争。卡片缩放与位移动画可从当前位置中断，减少动态效果时直接到位。
- 回到原页面由原生出现、布局、焦点事件完成 pending，不再使用 120/450/550/650ms 的焦点恢复任务。自动轮播的 8 秒计时属于内容行为，仍保留。
- 长列表的视图保留范围为视口附近及当前持焦点/目的地卡片，顺序由稳定 ID 指定。绘制层级变化不改变辅助功能阅读顺序。
- 输入框、确认框、配置表单、播放与 AVKit 继续使用系统组件；本批没有改 Hub、源协议或媒体解析。

<a id="history-native-wall-migration-aec56666--验收原则"></a>
## 验收原则

至少覆盖三行普通与展开模式、横向离屏后上下保列、快速连续方向输入、侧栏与页面切换、四个入口的详情返回、日期/筛选、章节弹窗身份、搜索系统键盘、浅深色与减少动态效果。截图用于布局，限时录屏用于动作连续性。模拟器通过不能代替 Apple TV 真机、触控板手感、VoiceOver 或性能验收，也不代表可用视频源或真实账号已验收。

本批替代旧货架焦点/滚动控制与固定等待时序；此前 REWORK/FOCUS 批次的证据仍是历史记录，不能作为这套容器的验收。


<a id="history-playback-latency-selection-261a6875"></a>

## 原文件：docs/development/PLAYBACK_LATENCY_SELECTION.md

<a id="history-playback-latency-selection-261a6875--src-003--首帧时延与选源决策专项方案"></a>
# SRC-003 · 首帧时延与选源决策专项方案

> 状态：`in_progress`（2026-11-03 首版已落地部分）。本文是 [源管线与播放重构方案](HISTORY.md#history-playback-source-rework-c3d0f244) 的专项补充，只解决两件事：**从点播放到出画面太慢**、**选到的源不对/不稳定**。已实现订阅缓存/镜像并行、搜索节流拆分、并发 10/总预算 20 秒/单规则候选并行解析、搜索缓存与规则 tier 排序；完整健康度/熔断、分阶段升级窗口、三组候选面板和本地媒体代理仍待实施。所有时间目标仍是待测指标，不是已达成结果。

<a id="history-playback-latency-selection-261a6875--实现进度2026-11-03"></a>
## 实现进度（2026-11-03）

| 项 | 状态 | 说明 |
|---|---|---|
| 订阅不阻塞播放 | `implemented_unverified` | 启动读缓存；缓存存在时播放不拉网络；无缓存时原地址+镜像并行，3.5 秒/镜像 |
| 节流拆分 | `implemented_unverified` | `requestInterval` 只作用于搜索；同一规则页内 250ms；Core pacing 测试 |
| 并发/预算 | `implemented_unverified` | 总预算 20 秒、并发 10、每站 8 秒、记忆线路 6 秒、最多 16 候选、前 4 并行解析 |
| 搜索缓存 | `implemented_unverified` | 60 条、15 分钟；章节页缓存保持 20 页/10 分钟 |
| 规则排序 | `implemented_unverified` | 最近成功 → tier → 有接口取流 → 要求 Referer 靠后 → health score |
| 候选面板/逐源状态 | `implemented_unverified` | 当前线路、上次手动、候选三组；逐源查询中/已返回/失败；点候选只播一次并清手动记忆 |
| 逐源启停 | `implemented_unverified` | 设置页开关持久化；自动搜索/记忆只使用启用源 |
| 候选排序/健康度/熔断 | `implemented_unverified` | 源 health 持久化、score 排序、连续 2 次失败熔断 10 分钟；跨源候选仍按到达/解析先后，未做完整评分 |
| 分阶段升级/8 秒手动兜底 | `in_progress` | 手动入口与候选面板常驻；没有 5s/15s 精确/模糊阶段，也没有起播前 500ms 升级窗口 |
| 本地媒体代理 | `implemented_unverified` | 回环代理 + HLS 改写 + UA/Referer；Cookie 仍只发源站；整段读入内存上限 128MiB；AVPlayer 实播未验 |

<a id="history-playback-latency-selection-261a6875--0-结论"></a>
## 0. 结论

当前慢，不是“源站都慢”，而是四个可以改的实现问题：

1. **首次播放被订阅更新阻塞**：`loadOnlineRules()` 即使磁盘有缓存，也会 `await` 一次 `raw.githubusercontent.com` 拉取；该域名在当前网络超时，Doki 的 URLSession 配置为 15 秒请求/25 秒资源，用户在这段时间看不到任何找源动作。见 [OnlineSource.swift:80](../Packages/DokiCore/Sources/DokiCore/OnlineSource.swift#L80) 与 [DirectPlaybackModel.swift:84](../Packages/DokiAppCore/Sources/DokiAppCore/DirectPlaybackModel.swift#L84)。
2. **节流加在了每一个页面上**：`OnlineSourceClient.page()` 对同一 host 的每次请求都按 `requestInterval`（默认 3000ms）排队。一条规则通常是“搜索页 → 条目页 → 播放页”三次请求，等于至少 6 秒；快照里 38 条显式写 3000ms，22 条未写（Doki 默认也是 3000ms），2 条 1233ms，1 条 5000ms。见 [OnlineSource.swift:86](../Packages/DokiCore/Sources/DokiCore/OnlineSource.swift#L86)。
3. **全局预算和并发不匹配**：63 条规则、4 并发、45 秒总预算、每站 10 秒、最多 8 个候选。按每条 6～9 秒算，45 秒只够试 20 条左右，其余源从未上场。见 [OnlinePlaybackCoordinator.swift:39](../Packages/DokiCore/Sources/DokiCore/OnlinePlaybackCoordinator.swift#L39)、[:94](../Packages/DokiCore/Sources/DokiCore/OnlinePlaybackCoordinator.swift#L94)、[:108](../Packages/DokiCore/Sources/DokiCore/OnlinePlaybackCoordinator.swift#L108)。
4. **没有缓存、没有健康度、没有预编译**：搜索页不缓存、失败不记忆、正则每次现编译、DNS 每次现查；下一次播放或下一集仍从头试同样的慢源。见 [OnlinePlaybackCoordinator.swift:116](../Packages/DokiCore/Sources/DokiCore/OnlinePlaybackCoordinator.swift#L116)、[OnlineSource.swift:255](../Packages/DokiCore/Sources/DokiCore/OnlineSource.swift#L255) 与 [DirectHTTP.swift:33](../Packages/DokiCore/Sources/DokiCore/DirectHTTP.swift#L33)。

选源差，也不是“规则不够多”，而是决策顺序不对：

- 候选按**到达顺序**解析，谁先返回谁赢，没有 tier、清晰度、字幕、健康度、延迟的比较；
- 只按“上次用过的源”排序，没有按源的实际成功率/耗时排序；
- 标题只认完全相等，同名多页直接放弃，别名/季/集号偏移都不认；
- 没有失败熔断，死源每次播放都要再等一遍；
- 没有“先播起来、更好候选到达再升级”的窗口，也没有“已起播不自动换”的稳定策略。

**方案**：把“找源”从一次阻塞调用改成**常驻目录 + 流式搜索会话 + 候选排序 + 健康度/熔断 + 分阶段决策**。目标预算：目录就绪不阻塞播放；记忆线路首帧 p50 < 2.5 秒；首个精确候选 p50 < 2.5 秒、p90 < 5 秒；首帧 p50 < 5 秒、p90 < 8 秒；8 秒没有候选就允许手动，不再让用户干等 45 秒。

<a id="history-playback-latency-selection-261a6875--1-现在的时间花在哪"></a>
## 1. 现在的时间花在哪

以一条普通 `web-selector` 规则、站点响应 300～600ms 估算：

| 阶段 | 当前做法 | 估算耗时 | 问题 |
|---|---|---|---|
| 订阅 | 首次播放 `await` 拉取，无镜像 | 0～25 秒 | 阻塞整个找源；失败后无源 |
| 搜索 | 1 次 GET，按 host 排队 | 0.3～0.6 秒 + 最多 3 秒等待 | 节流也管搜索 |
| 条目页 | 1 次 GET，同一 host 再排队 | 0.3～0.6 秒 + 3 秒等待 | 页面间不该等 3 秒 |
| 播放页/接口 | 1 次 GET，再排队 | 0.3～0.6 秒 + 3 秒等待 | 同上 |
| 媒体探针 | GET/HEAD，带 UA | 0.2～0.5 秒 | 无 Range 快速判定 |
| 合计 | 串行 3～4 次请求 | **约 6～9 秒/源** | 4 并发时 45 秒只够 20 条左右 |

如果把节流改成“只作用于搜索请求，同一规则内的页面请求间隔 150～300ms”，单源可降到 **1.5～2.5 秒**；再把并发提到 10～12、并行解析前 3 个候选，首候选的期望时间可以压到 2～3 秒。

<a id="history-playback-latency-selection-261a6875--2-时延方案"></a>
## 2. 时延方案

<a id="history-playback-latency-selection-261a6875--21-目录与订阅不阻塞播放"></a>
### 2.1 目录与订阅不阻塞播放

- **启动时读盘**：App 启动同步读取上次成功解析的目录快照（规则 + 健康度 + 搜索/剧集缓存索引），只做 JSON 解码，不做网络；目录在后台编译。
- **内置兜底**：首次安装没有快照时，使用 App 内置的订阅快照（可先打包当前 `online.json`，后续替换成精选源），保证“第一次播放也有源可用”。
- **后台刷新**：启动后异步刷新订阅；原地址 1.5 秒不返回就并行请求第一个镜像（hedged request），谁先返回合法 schema 用谁；整体 5 秒上限。刷新失败保留旧目录，只更新“上次更新失败”状态。
- **播放不再等订阅**：`automaticallyFindPlayback` 只使用当前目录；目录为空且无内置快照时，才显示“正在准备源”并最多等 5 秒，不再走 15/25 秒的默认超时。
- **订阅刷新 single-flight**：播放页、设置页、源面板可能同时触发刷新；用一个共享 Task 去重，后到者只等同一个结果，避免同时拉两份。
- **规则编译一次**：订阅更新时解码为强类型规则、预编译集号/视频正则、记录能力（是否需要 Referer/Cookie、是否有 `resolveVideo`、是否只支持浏览），播放时不再做 JSON 解码和正则编译。
- **DNS 缓存**：`PublicNetworkPolicy` 的解析结果按 host 缓存 60 秒；重定向到新 host 再解析；失败不缓存。

验收：断网冷启动，有快照时 500ms 内进入找源；无快照时 5 秒内给出明确错误和“手动选择/稍后重试”。

<a id="history-playback-latency-selection-261a6875--22-请求模型"></a>
### 2.2 请求模型

- **按请求类型设超时**：搜索 3 秒、条目页 3 秒、剧集页 3 秒、解析 4 秒、媒体探针 2 秒；连接超时 2.5 秒；每个请求可取消，父任务取消沿子任务传播。
- **节流只作用于搜索**：同一 host 的连续“搜索”请求按规则 `requestInterval` 排队；同一规则内的“条目页/剧集页/播放页”只保留 150～300ms 的最小间隔，避免被站点判为突发；同一 host 最多 2 个并发。
- **会话复用**：所有源请求共用一个 `URLSession`（`waitsForConnectivity = false`，`httpMaximumConnectionsPerHost = 4`，请求 4 秒/资源 8 秒），HTTP/2 复用连接；不要按规则或请求新建 client。
- **HTML 解析离开主线程，也离开客户端 actor**：页面大小上限 1.5 MiB；当前 `OnlineSourceClient` 是 actor，`search/episodes` 的同步 HTML 解析会把多个源的解析串行化（网络 await 可以交错，解析不能）。把解析改成 `nonisolated` 纯函数或独立 parser actor，CPU 并发限制在 4；只 select 需要的节点，不在主线程做正则和 JSON 解析。
- **媒体判定用 Range**：先 `GET Range: bytes=0-1` 读首字节，失败再 `HEAD`；`#EXTM3U`、`ftyp`、TS 同步字节直接判定；不再因 `content-type: application/octet-stream` 误杀。

<a id="history-playback-latency-selection-261a6875--23-并发与快车道"></a>
### 2.3 并发与快车道

把“4 个 worker 拉 63 条规则”改成两层：

```text
点播放
  ├─ 0ms：记忆线路（本集绑定/同作品映射）→ 直接重取剧集页 + 解析
  ├─ 0ms：快车道 top K=10（按 tier/健康度/延迟排序）并发查询
  ├─ 候选到达：立刻排序，前 3 个并行解析
  ├─ 2.5s：还没有可播候选 → 放宽到别名/模糊
  ├─ 5s：仍没有 → 继续后台查，界面显示进度
  ├─ 8s：仍没有 → 展示手动选择，后台最多再查 12s
  └─ 起播后：暂停其余源；保留候选供换源
```

- **快车道 K=10**：来源是“最近成功过的源 + tier 0/1 + 健康度高 + 延迟低”；K 可配置。
- **后台全量**：剩余源并发 10～12，结果流式进入会话；一旦已有可播候选，后台只用于“升级”和源面板，不再阻塞起播。
- **全局无 45 秒墙**：只有阶段目标（2.5s/5s/8s）和后台截止（20s）；用户返回立即取消。
- **不要 63 个同时打**：快车道 10 + 后台 12，按 host 限 2；既快又不把电视网络打满。
- **结果流**：`SourceSearchSession` 以 `AsyncStream<Event>` 发出 `sourceStarted/sourceFinished/candidateDiscovered/candidateResolved/failed/finished`，UI 逐条显示，不再只有一个“正在查找”。

验收：本地 fixture 下，10 条快车道源在 4 秒内全部返回；单条源 3 次页面请求总耗时 < 1.5 秒（不含站点本身延迟）。

会话伪代码（实现时按这个顺序，不要求字面一致）：

```text
start(request) -> AsyncStream<Event>
  1. 读目录快照与记忆绑定；绑定命中先在后台 revalidate
  2. fast = rank(启用源, 健康度/tier/延迟)[0..<10]
  3. fast 每条一个 task：search -> 选条目 -> episodes -> candidates
  4. 每批候选到达：emit(candidates)；对 top 3 并行 resolve
  5. 第一个 resolve 成功：若在升级窗口内且分数更高则替换；否则 emit(playable)
  6. 到 2.5s/5s/8s 逐级放宽；8s emit(manualAvailable)，后台继续到 20s
  7. 起播/取消/换源：cancel 会话，保留候选与健康度
```

<a id="history-playback-latency-selection-261a6875--24-缓存"></a>
### 2.4 缓存

| 缓存 | Key | TTL | 作用 |
|---|---|---|---|
| 搜索页结果 | `ruleID + 规范化关键词` | 15 分钟 | 下一集/重试不再搜同一词 |
| 条目剧集列表 | `ruleID + 条目 URL` | 10 分钟 | 切集复用；当前只有 20 页/600 秒 |
| 负缓存 | 同上 + `empty` | 5 分钟 | 死源/无结果不反复打 |
| 规则编译结果 | `ruleID + 订阅 revision` | 进程内 | 不再每次解码/编译正则 |
| 源健康度 | `ruleID` | 7 天滑窗 | 排序、熔断、快车道 |
| 目录快照 | 全局 | 启动读盘 | 首播不等订阅 |

- 缓存写磁盘，限制总大小（如 2 MiB）并按 LRU 淘汰；订阅 revision 变化时清空该订阅的搜索/剧集缓存。
- 负缓存只影响自动模式，手动选择仍可强制重查。

<a id="history-playback-latency-selection-261a6875--25-目标预算"></a>
### 2.5 目标预算

| 指标 | 目标（待测） |
|---|---|
| 冷启动目录就绪（有快照） | p95 < 500ms |
| 冷启动目录就绪（无快照，内置兜底） | p95 < 1s |
| 记忆线路首帧 | p50 < 2.5s |
| 首个精确候选 | p50 < 2.5s，p90 < 5s |
| 首帧 | p50 < 5s，p90 < 8s |
| 手动面板可用 | 8s 内 |
| 快车道 10 源查询完成 | < 4s |
| 单源三页请求（本地 fixture） | < 1.5s |

这些是设计目标，实施后用固定样本和日志测，不拿单次模拟器结果当结论。

**先要速度的三个快赢**（都在 B 批，不动排序算法也能明显改善）：

1. 订阅拉取移出播放路径：播放只读缓存/内置快照，刷新在后台做，带镜像和 5 秒上限；
2. 节流拆分：`requestInterval` 只作用于搜索请求，同一规则的条目/剧集/播放页只留 150～300ms；
3. 并发与预算：快车道 10、后台 12，按阶段目标替代 45 秒全局墙和 8 候选上限。

<a id="history-playback-latency-selection-261a6875--3-选源方案"></a>
## 3. 选源方案

<a id="history-playback-latency-selection-261a6875--31-候选模型"></a>
### 3.1 候选模型

```swift
struct SourceCandidate: Sendable {
    let ruleID: String
    let ruleName: String
    let sourceTier: Int          // 0 最好；默认 2
    let subject: OnlineSourceSubject
    let episode: OnlineSourceEpisode
    let channel: String
    let match: MatchKind         // exact / alias / fuzzy
    let episodeMatch: EpisodeMatch // sortExact / epMapped / offset / fuzzy
    let quality: QualityHint     // 1080p / 720p / unknown（只做 tie-break）
    let discoveredAt: Date
}
```

<a id="history-playback-latency-selection-261a6875--32-硬过滤不进入候选"></a>
### 3.2 硬过滤（不进入候选）

- 规则未启用、`supported == false`、缺少必要解析能力（例如只有 WebView 才能取流，而当前没有该能力）；
- 明确是别的季/剧场版/OVA/真人版，而当前要正片；
- 集号对不上且无法用 `ep`/季内偏移解释；
- 本次会话已失败/已拉黑，或源熔断打开；
- 需要登录/验证码且没有可用凭据。

硬过滤只做“确定不对”的排除，不用模糊规则误杀；拿不准的保留为 fuzzy，不自动播。

<a id="history-playback-latency-selection-261a6875--33-排序"></a>
### 3.3 排序

先按匹配质量分组，再在组内打分：

```text
matchRank: exact 0 < alias 1 < fuzzy 2
score = 0.50 * health + 0.30 * tierScore + 0.20 * quality
tierScore = 1 - min(tier, 5) / 5
health = 0.6 * successRate + 0.4 * speedScore
successRate = (successes + 1) / (attempts + 2)   // Laplace，冷启动 0.5
speedScore = 1 / (1 + resolveMsEMA / 3000)
```

- 同分时：延迟低的优先；再同分按最近成功时间。
- `quality` 只在规则/线路名能解析出 1080/720 时计入（1080=1，720=0.6，未知=0.5）；未知不惩罚，避免把没有标清晰度的好源排到最后。
- 用户手动选过的源/线路，本作品内优先；跨作品只作为健康度的一部分，不强行套用。
- 精确匹配永远优先于模糊；tier 0 的模糊不能压过 tier 3 的精确。

排序是纯函数，单独测试；输入固定候选集，输出顺序必须稳定。

<a id="history-playback-latency-selection-261a6875--34-分阶段选择与升级"></a>
### 3.4 分阶段选择与升级

- **0～2.5 秒**：只接受记忆线路、tier 0/1 的精确候选；命中就解析。若目录里根本没有启用的 tier 0/1 源，直接跳过这条限制，不空等。
- **2.5～5 秒**：接受任意精确候选。
- **5～8 秒**：接受别名/模糊候选（仍按分数排序）。
- **8 秒**：显示手动面板；后台继续，用户可随时选。
- **起播前升级窗口**：当前最佳候选解析成功后，等 500ms 看是否有更高分候选也解析成功；有就换更高分，没有就播。最多换一次，避免反复。
- **起播后**：不自动换源；只有播放失败、时长明显不符、用户手动换源时才切。切源保留“同时间轴才继承秒数”的规则。

<a id="history-playback-latency-selection-261a6875--35-并行解析"></a>
### 3.5 并行解析

- 候选按分数排序，前 3 个并行 `resolve`；第一个成功且分数在最高组内就采用。
- 最高分候选如果 500ms 内没返回，先接受次高分；最高分随后返回也不再打断已起播的播放（记入候选列表供换源）。
- 解析失败按阶段记录：页面取不到 / 没有视频地址 / 需要浏览器 / 媒体探针失败 / 403/404；不同阶段用不同退避，不一律重试。

<a id="history-playback-latency-selection-261a6875--36-健康度与熔断"></a>
### 3.6 健康度与熔断

每个源持久化：

```text
attempts / successes / failures / consecutiveFailures
searchMsEMA / resolveMsEMA
lastSuccessAt / lastFailureAt / lastFailureStage
circuitOpenUntil
```

- 成功：`successes += 1`，`consecutiveFailures = 0`，更新 EMA。
- 失败：`failures += 1`，`consecutiveFailures += 1`；连续 3 次失败，或连续 2 次是 403/404/解析失败，或近 5 次失败 ≥3 且无成功 → 熔断 10 分钟。
- 失败按阶段计数：搜索/条目页的网络或 HTTP 失败算源级；单部作品的集号不匹配、单条线路解析失败不算源级连续失败，除非同一阶段跨 3 部作品都失败。避免一部片子的特殊情况把整个源熔断。
- 熔断期不进入快车道；手动选择仍可尝试；10 分钟后半开放一条探测。
- 健康度只作为排序和快车道依据，不永久禁用源，也不删除订阅规则。
- 冷启动默认 `health = 0.5`、`speedScore = 0.5`，避免新源永远排最后。

<a id="history-playback-latency-selection-261a6875--37-失败换源与时长核对"></a>
### 3.7 失败、换源与时长核对

- 解析失败：同候选重试一次（仅超时/5xx；403/404/410 不重试），再换下一个候选。
- 播放失败：拉黑当前 `mediaId`，按分数换下一个；同一源有别的线路时先试同源；最多自动换 2 次，之后保留手动。
- 起播后拿到时长：与 Bangumi 集时长比较，小于 0.4 倍或大于 2.5 倍判为错集；只排除当前候选，同源其它同名线路仍可尝试（同名的 TV 版与剧场版可能在不同页面），避免把正确线路一起误杀。
- 每次失败写健康度与阶段，下一集不再先试这个死源。

<a id="history-playback-latency-selection-261a6875--38-记忆与下一集"></a>
### 3.8 记忆与下一集

- 每个作品记住：上次成功的源、线路、`sort`/`ep` 的编号差、最近一次成功时间。
- 下一集优先用同一源/线路，按编号差映射集号；剧集页缓存命中时直接解析，目标 < 2 秒。
- 映射不唯一（集号变化、线路消失）时回到正常搜索，不猜。
- 用户手动改过集号后，记忆该修正，但只对同作品生效。

<a id="history-playback-latency-selection-261a6875--39-ui-状态"></a>
### 3.9 UI 状态

- “正在准备源”→“正在查询 8 个源”→“已找到 3 个候选，正在解析”→“正在缓冲”→起播。
- 候选列表逐条出现，显示源名、线路、tier、集号、状态；用户可立即选，不必等自动决策。
- 8 秒无候选：显示“已查询 N 个源，可手动选择/继续等待”，后台继续。
- 失败项显示阶段（订阅/名字/集号/解析/播放），不再只有“暂时没有找到可用线路”。

<a id="history-playback-latency-selection-261a6875--4-代码落点"></a>
## 4. 代码落点

建议新增 `Packages/DokiSources`：

| 文件/类型 | 职责 |
|---|---|
| `SourceCatalog.swift` | 订阅快照、规则解码/编译、revision、内置 curated |
| `SourceHTTPClient.swift` | 共享 URLSession、DNS 缓存、搜索节流、按阶段超时 |
| `SourceSearchSession.swift` | 会话 actor、快车道/后台、事件流、取消 |
| `CandidateRanker.swift` | 纯函数排序与分组 |
| `SourceHealthStore.swift` | 健康度/熔断、磁盘持久化 |
| `SearchCache.swift` | 搜索/剧集/负缓存、LRU |
| `MediaResolver.swift` | 直连接口/HTML/嵌套/媒体探针（边界见主方案 4.5） |

改造现有：

- [OnlineSource.swift](../Packages/DokiCore/Sources/DokiCore/OnlineSource.swift)：把 `page()` 的节流拆成“搜索节流”和“页内最小间隔”；预编译正则；媒体探针 Range；供 `SourceHTTPClient` 复用。
- [OnlinePlaybackCoordinator.swift](../Packages/DokiCore/Sources/DokiCore/OnlinePlaybackCoordinator.swift)：由“45 秒批处理”改为 `SourceSearchSession` 的适配层，保留现有候选解析和排除逻辑，去掉全局墙/固定 4 并发/8 候选上限。
- [DirectPlaybackModel.swift](../Packages/DokiAppCore/Sources/DokiAppCore/DirectPlaybackModel.swift)：启动预加载目录；播放只读目录；订阅刷新后台化。
- [PlayerViewModel.swift](../Packages/DokiAppCore/Sources/DokiAppCore/PlayerViewModel.swift)：首帧预算、失败阶段、代理 URL、时长核对。
- `AppModel`：订阅 `SourceSearchSession` 事件，逐条更新 UI；起播/取消/换源与会话生命周期绑定。

<a id="history-playback-latency-selection-261a6875--5-分批实施"></a>
## 5. 分批实施

| 批次 | 内容 | 预计 | DoD |
|---|---|---|---|
| A 度量 | 每阶段 signpost/日志：订阅、搜索、条目、剧集、解析、探针、首帧；固定 12 部样本 | 0.5 天 | 有一份脱敏基线，知道时间花在哪 |
| B 启动与请求 | 目录读盘/内置快照/后台刷新/镜像；节流拆分；DNS/正则缓存；URLSession 调参 | 1～2 天 | 首播不再等订阅；单源三页请求 < 1.5s（fixture）；冷启动有源 |
| C 会话与快车道 | `SourceSearchSession`、快车道 K=10、后台 12、阶段目标、前 3 并行解析、取消 | 2～3 天 | 首候选 p50 < 2.5s；10 源快车道 < 4s；8s 手动可用 |
| D 排序与健康 | `CandidateRanker`、健康度/熔断、升级窗口、失败换源、时长核对 | 1.5～2 天 | 固定 20 部样本中排序前 1 命中 ≥95%；死源按 3.6 的规则熔断后不再拖慢快车道 |
| E UI 与验收 | 逐条候选、阶段文案、手动面板、模拟器/真机录屏、文档 | 1～2 天 | 漏斗与选源指标达标；模拟器完整集；真机单列 |

总计约 6～9 个开发日，不含真实站点规则维护。B 和 C 可以并行拆分，但 C 依赖 B 的请求层。

<a id="history-playback-latency-selection-261a6875--6-验收"></a>
## 6. 验收

<a id="history-playback-latency-selection-261a6875--61-时延漏斗"></a>
### 6.1 时延漏斗

固定 12 部（新番/老番/长番/剧场版/别名多/冷门），在模拟器与真机分别记录：

1. 目录就绪时间（有/无快照、订阅通/不通）；
2. 首个候选时间（精确/别名/模糊）；
3. 首个可解析候选时间；
4. 首帧时间；
5. 失败阶段分布；
6. 每源请求数、耗时、重试次数。

目标见 2.5；未达标的项写清原因，不用单次最好成绩代替 p50/p90。

<a id="history-playback-latency-selection-261a6875--62-选源质量"></a>
### 6.2 选源质量

- 20 部样本，人工核对“自动选中的源/线路/集号”是否正确；
- 错季、剧场版、OVA 误选必须为 0；
- 同分候选的排序稳定性测试（纯函数）；
- 手动改选后下一集是否按记忆命中；
- 死源熔断后是否不再进入快车道；
- 播放失败后是否在 2 秒内换到下一个候选。

<a id="history-playback-latency-selection-261a6875--63-回归"></a>
### 6.3 回归

- 现有 Core/Playback/Danmaku/tvOS 模型与 UI 测试不退化；
- 订阅更新、规则改名、缓存失效、取消/返回、下一集、续播；
- 代理未启用时的直连回退；
- 代理 + HLS + Referer/Cookie 的本地 fixture 集成测试。

<a id="history-playback-latency-selection-261a6875--7-风险与取舍"></a>
## 7. 风险与取舍

| 风险 | 影响 | 处理 |
|---|---|---|
| 并发 10～12 个源被站点限流 | 部分源返回 429/验证码 | 每 host 限 2；搜索节流仍保留；429 退避并熔断，不风暴重试 |
| 健康度冷启动不准 | 新源/少样本源排序靠后 | 默认 0.5；手动选过的源本作品优先；样本足够后再提高权重 |
| tier 不可靠 | 高 tier 死源压过健康源 | 健康度权重 0.5；tier 只占 0.3；熔断直接移出快车道 |
| 升级窗口导致起播多等 500ms | 首帧略慢 | 只在“已有可播候选且更高分候选在解析”时等；没有更高分候选立即播 |
| 代理/AirPlay 限制 | 带鉴权头的线路无法 AirPlay | 外放时提示并提供直连回退；不承诺 |
| 站点改版 | 规则失效、延迟升高 | 健康度+阶段日志暴露；精选源流水线定期验证 |
| 63 源全量仍很多 | 后台流量/内存 | 后台只查一次、选中即暂停、负缓存、熔断；不无限重试 |

<a id="history-playback-latency-selection-261a6875--8-需要确认"></a>
## 8. 需要确认

1. 快车道默认 K=10、后台并发 12，是否接受？电视网络差时可降到 6/8。
2. “8 秒没有候选就出手动面板、后台继续”是否符合你的预期？还是希望更早（5 秒）？
3. 起播前是否允许 500ms 的“等更高分候选”窗口？追求最快就设 0。
4. 首批固定样本用哪 12 部？需要你给常看的作品，才能让指标贴近真实使用。


<a id="history-playback-source-rework-c3d0f244"></a>

## 原文件：docs/development/PLAYBACK_SOURCE_REWORK.md

<a id="history-playback-source-rework-c3d0f244--src-003--play-002--播放源管线重构方案"></a>
# SRC-003 / PLAY-002 · 播放源管线重构方案

> 状态：`in_progress`（本文最初为方案；2026-11-03 已落地订阅缓存/镜像、节流拆分、并发/预算调整、手动记忆与换源进度，见 [手动选源、换源与还原](HISTORY.md#history-manual-source-memory-331c226d) 与 [首帧时延与选源决策](HISTORY.md#history-playback-latency-selection-261a6875) 的实现进度）。本地媒体代理与 HLS 改写、候选线路面板、源健康度/熔断、逐源启停与空页冷却已落地；多订阅/实例、JSON API/规则源目录、网盘/BT 与分阶段自动选择仍未实施。调研对象为 izuko-tv 固定提交 `b77f8688f28836681514ecd6363bb7945a1f3bfd`（Animeko 的 fork）与 Doki 当时提交 `2d01c50`。文中的 izuko 行为均指该提交；Doki 行为指当前工作区代码。真实站点连通性只代表 2026-11-03 本机网络，不等于 Apple TV 或用户网络。

<a id="history-playback-source-rework-c3d0f244--0-结论"></a>
## 0. 结论

当前播放不是“某一条规则写错”，而是源管线缺了三层：

1. **源目录层**：只有一个 `raw.githubusercontent.com` 订阅地址，没有镜像回退，没有多订阅，没有数据源实例的启用/顺序/最近状态。当前网络直连该域名超时，而 `gh-proxy.com`、`gh-proxy.org`、`ghfast.top` 均能取到同一份 `online.json`；冷启动或清缓存后就是 0 条规则。
2. **匹配层**：自动模式只接受“规范化标题完全相等 + 集号完全相等”，没有别名、季/系列、回退关键词、条目标题过滤和集号偏移；规则里的 `filterBySubjectName`、`filterByEpisodeSort`、`searchUseSubjectNamesCount`、`preferShorterName`、`tier` 全部没有生效。站点把标题写成别名、写成“第二季”、或集号从 0/总集数编时，候选直接为 0。
3. **传输层**：解析出的视频地址只带 UA，不带 Referer/Cookie；没有 HLS 代理，播放列表、分片、密钥都无法补请求头；解析阶段用扩展名和 `HEAD` 内容类型做硬门槛；要求 Referer 的源被显式拒绝。结果是“搜得到、也解析出了地址，但 AVPlayer 起不来”。

再加上调度：63 条规则、并发 4、总预算 45 秒、每站 10 秒、最多解析 8 个候选。按每条规则“搜索 + 开条目页 + 解析”计，45 秒内通常只能试到十几到二十几条源，其余源根本没被查询。izuko 的做法是**条目级一次查询、所有源并发交结果、候选一到就选**，不是“先串行试完再选”。

**方案核心**：按 izuko 的分层重建 `源目录 → 条目级查询与匹配 → 候选选择 → 解析 → 媒体传输 → 播放会话`；tvOS 不能照搬 WebView 嗅探，用**本机回环媒体代理 + 直连接口/HTML/受限 JS 解析**替代，明确标注“需要浏览器”的源，不假装全量可播。

<a id="history-playback-source-rework-c3d0f244--1-izuko-的源从哪里来"></a>
## 1. izuko 的源从哪里来

<a id="history-playback-source-rework-c3d0f244--11-启动时写入的默认订阅"></a>
### 1.1 启动时写入的默认订阅

`BundledSubscriptions`（`app/shared/app-data/.../subscription/BundledSubscriptions.kt`）：

- 自带订阅 URL：`https://raw.githubusercontent.com/weixianweide/sources/main/subscription.json`。
- 启动时 `reconcile` 只做一次：本地没有这个 URL 就补上；同时删掉 `retiredUrls`（`sub.creamycake.org/v1/css1.json`）及其带来的数据源，并写入标记，之后用户自己加回或删掉都不再动。
- 仓库默认订阅还包含 `https://sub.creamycake.org/v1/bt1.json`（BT），所以新装用户最终是 **1 个 BT 订阅 + 1 个自带的在线源订阅**；另外默认实例里还有蜜柑与 dmhy 两个 BT 源。对“在线网页源”来说，真正来自自带订阅。
- 该自带订阅当前有 16 条数据源：6 条网盘分享搜索、1 条网盘、5 条 `web-selector`、2 条规则源、1 条 JSON API、1 条 RSS。也就是说 izuko 的默认在线源里，纯网页抓取只占一部分，其余靠不同 factory。

<a id="history-playback-source-rework-c3d0f244--12-订阅文件格式"></a>
### 1.2 订阅文件格式

`SubscriptionUpdateData`（同目录）只做兼容性扩展：

- 新格式：`{ schemaVersion, name, description, websiteUrl, iconUrl, mediaSources: [...] }`，当前 `schemaVersion = 2`。
- 旧格式仍接受：`{ exportedMediaSourceDataList: { mediaSources: [...] } }` 和 `{ mediaSources: [...] }`。
- 单条数据源是 `ExportedMediaSourceData`：`factoryId`、`version`、`arguments`，可选 `id`、`tags`。
- 每个 factory 有独立 codec 解码 `arguments`；解不出来的条目**保留本地旧配置**，只计入 `unsupportedMediaSourceCount`，不会让整个订阅失败。

<a id="history-playback-source-rework-c3d0f244--13-订阅更新"></a>
### 1.3 订阅更新

`MediaSourceSubscriptionUpdater`：

- 默认更新周期 1 小时；失败后按 15 秒、30 秒、1 分、5 分、15 分退避，成功后恢复到 1 小时。
- 下载在仓库事务之外，应用差异在事务之内；订阅在下载期间被禁用时不会应用过期响应。
- 差异按 `id` 对应，没有 `id` 才按 `name`；`SubscriptionRenames` 把同类型、同站点的一删一增配成改名，原地更新。新增的排在最后；用户调过的顺序默认保留，只有设置项 `restoreSubscriptionOrder` 打开时才恢复订阅顺序。
- 更新失败会记录错误与 `requiresNewerApp`，旧源继续可用。

`MediaSourceSubscriptionRequesterImpl`：

- 订阅只走直连，不经过应用后端。
- GitHub 上的地址先请求原地址，失败后依次尝试 `GitHubDownloadMirrors` 里的加速镜像，每个镜像限时 15 秒；镜像清单随仓库根目录 `github-download-mirrors.json` 更新，内置 `gh.xxooo.cf`、`gh-proxy.com`、`gh-proxy.org`、`ghfast.top`。
- 订阅地址也可以直接是 AniBaka 规则库，下载后转换成规则源。

<a id="history-playback-source-rework-c3d0f244--14-实例化与生命周期"></a>
### 1.4 实例化与生命周期

`MediaSourceManagerImpl`（`app/shared/app-data/.../media/fetch/MediaSourceManager.kt`）：

- 注册的 factory：蜜柑、RSS、Jellyfin、Emby、Ikaros、直连 API、三种网盘、Selector、JSON API、规则源。
- 持久化的 `MediaSourceSave` 恢复成 `MediaSourceInstance`，带启用状态、配置、订阅归属和订阅内 id。
- Web 源共享 cookie jar、按 host 对齐 UA，HTTP 侧与浏览器身份一致。
- 播放页用 `MediaSourceManager.createFetchFetchSession(...)` 建条目级查询会话；会话冻结当时的源快照，源列表变化不会偷偷重建正在播的查询。

<a id="history-playback-source-rework-c3d0f244--15-小结"></a>
### 1.5 小结

izuko 的“源”不是写在代码里的数组，而是 **可远程更新、可多订阅、可持久化的数据源实例**；订阅只是下发配置的通道，真正执行的是各 factory 的 `MediaSource`。

<a id="history-playback-source-rework-c3d0f244--2-izuko-怎么从条目到播放"></a>
## 2. izuko 怎么从条目到播放

<a id="history-playback-source-rework-c3d0f244--21-请求以条目为单位"></a>
### 2.1 请求：以条目为单位

`MediaFetchRequest.create(...)` 带：

- 条目名、全部名字、当前集 `sort`/`ep`、全部剧集（集号、播出日期、时长）；
- 回退搜索关键词（带季号的别名、系列关系推出的基础名）；
- `nameHints`：条目服务上的全部名字、港台译名、系列名、同系列其他作品名、拆分季信息。

数据源一次查询返回**整个条目**的资源（每集、每条线路、合集），不按当前集裁剪；按当前集筛选是选择器的事。这样切集只重建选择器，同一查询可以复用。

<a id="history-playback-source-rework-c3d0f244--22-查询所有源并发逐源发布"></a>
### 2.2 查询：所有源并发、逐源发布

`MediaSourceMediaFetcher`：

- 每个源一个 `MediaSourceFetchResult`，有自己的状态：`Idle / Working / Succeed / Failed / Paused / Disabled / RateLimited / CaptchaRequired`。
- 各源按“开查先后”启动（本地缓存最先，再按有效层级、历史成功率、预计耗时），由 `MediaSourceSearchLimiter` 发并发名额；默认不限并发，设备吃不消时自动降级。
- 网页/规则源每开完一个条目页就交一批结果（`BatchedSizedSource`），不必等整站查完。
- 开播后 `PauseMediaFetchWhilePlayingExtension` 暂停还没查完的源；切集、换源、打开选源面板或“完整搜索”时 `resumePausedSources()` 再放开。
- 限流会记录 `retryAt`，到点自动重试一次。

<a id="history-playback-source-rework-c3d0f244--23-匹配名字季集号"></a>
### 2.3 匹配：名字、季、集号

`SubjectSearchPlan`（`domain/mediasource/search/SubjectSearchPlan.kt`）是网页、规则、JSON API、直连 API、网盘共用的搜索计划：

- **关键词链**：先用 `searchUseSubjectNamesCount` 个条目名；只取首词的源在首词太弱时改用系列名或名字主体；都没搜到这一部时才依次试回退关键词。
- **认部**：`identify(name)` 判断站点上的条目名是不是这一部；名字表 `TitleIdentity` 认出是别的作品、只含着太短的条目名、季号是别的季、作品类别是剧场版/OVA 而当前要的是正片时，不打开或排除。
- **开页**：`pagesToOpen` 只打开可能是这一部的条目页；不是这一部的不发请求。
- **认集**：`WebSearchEpisodeMatching` 用规则里的集号正则、集名、时长、SP/OVA 规则把站点条目对到 Bangumi 的 `sort`/`ep`；支持拆分季、总集数编号、0 基编号等写法。

`SelectorMediaSourceEngine` 的自动管线：`fetch → searchSubjects → selectSubjects → doHttpGet → selectEpisodes → selectMedia`；`selectMedia` 产出带 `episodeRange`、线路名、字幕语言、分辨率的 `Media`，`mediaId` 在同一集多次查询间稳定。

<a id="history-playback-source-rework-c3d0f244--24-选择精确优先层级记忆源分阶段"></a>
### 2.4 选择：精确优先、层级、记忆源、分阶段

`MediaSelector` / `MediaAutoSelector`：

- 先按当前集过滤，再把资源分成“包含 / 排除”；WEB 资源按名字规则、季冲突、作品类别再过滤。
- 排序按有效层级 `tier`（`channelTiers` 可覆盖数据源层级），再按用户偏好（字幕、分辨率、字幕组）。
- 自动选择分阶段：
  1. 本地缓存就绪就选；
  2. 记忆源（本条目上次用的源）先查，精确匹配就选；
  3. “立即”档：有效层级 0 的精确匹配直接选；
  4. 5 秒后：任意层级的精确匹配；
  5. 15 秒后：模糊匹配兜底。
- 要 WebView 嗅探的源排在能直连取流的源后面，最多多等 2 秒（`webViewGrace`）；源都结束就提前做最终选择。
- 选定后立即暂停未完成的源；播放失败把当前 `mediaId` 拉黑，再用同一套选择器换下一个；用户拖入的本地文件保留报错，不自动换。

<a id="history-playback-source-rework-c3d0f244--25-解析先直连再浏览器"></a>
### 2.5 解析：先直连，再浏览器

`MediaResolver` 链：

- `WebVideo` 且 `apiParameters != null`：`ApiVideoMediaResolver` 找同 id 的数据源当场签发地址，不开页面。
- `WebVideo` 且 `apiParameters == null`：平台 web resolver。Android/桌面/iOS 都是**先试 `WebVideoDirectResolver`**（规则源/Selector 源配置的 `resolveVideo` 接口），拿不到再开 WebView/WKWebView/JCEF 嗅探。
- `HttpStreamingMediaResolver`：直接 HTTP 流；`TorrentMediaResolver`：种子；`CloudDriveMediaResolver`：网盘直链。
- 匹配器把最终地址包装成 `WebVideo(m3u8Url, headers)`，headers 至少包含 UA、Referer，以及 `Sec-Fetch-*`；播放器后续所有请求都带这组头。

<a id="history-playback-source-rework-c3d0f244--26-播放本地-hls-代理与失败处理"></a>
### 2.6 播放：本地 HLS 代理与失败处理

`PlayerSession.loadMedia`：

1. `resolve` 得到 `MediaDataProvider`；
2. `open` 得到 `UriMediaData`；
3. `PlatformHlsPlaybackPreparer` 在需要时起 `127.0.0.1` 本地 HLS 代理，改写播放列表/分片/密钥地址，转发时带上 `data.headers`；同时可做广告分片过滤和预缓存；
4. `player.setMediaData(...)`，起播位置随打开一并生效；
5. 播放错误按类型处理：打开阶段 401/403/404/410、DNS 失败不重试，坏链接约 1 秒内失败并自动换源；打开后按播放器默认重试；
6. 开播后拿到的时长与 Bangumi 记录差太多（小于 0.4 倍或大于 2.5 倍）时判定选错集，排除当前资源并在同源内先换；
7. 自动选中的资源与播放器时钟开始走时，暂停其余源，并记住本条目的源。

<a id="history-playback-source-rework-c3d0f244--3-doki-现状对照"></a>
## 3. Doki 现状对照

<a id="history-playback-source-rework-c3d0f244--31-逐项对照"></a>
### 3.1 逐项对照

| 环节 | izuko | Doki 当前 | 直接后果 |
|---|---|---|---|
| 订阅地址 | 自带 + 用户多订阅；GitHub 原地址失败后走镜像 | 只有 `raw.githubusercontent.com/MajoSissi/animeko-source/main/dist/online.json`，无镜像 | 当前网络直连超时，冷启动 0 源；更新只提示失败 |
| 订阅格式 | schemaVersion 2 + 两种旧格式；按 factory 解码 | 只认 `exportedMediaSourceDataList.mediaSources`；只解 `web-selector` v2 的 3 种条目格式和 2 种线路格式 | izuko 自带订阅 16 条只能解出 5 条网页源；JSON API/规则/RSS/网盘全部丢弃且不显示原因 |
| 数据源实例 | 持久化、启用/停用、排序、tier、tags、最近状态 | 只有内存数组 + 20 条“偏好源”顺序；无启停、无 tier、无状态 | 订阅更新改名即丢记忆；无法解释某个源为何不出结果 |
| 查询 | 条目级一次查询，所有源并发，逐源发布 | 每部作品临时查，4 并发，每站顺序“搜索→条目→解析” | 63 条规则在 45 秒内大多轮不到 |
| 标题匹配 | 全部名字、别名、季/系列、回退词、名字表 | 中文名/原名规范化后完全相等；同名多页直接放弃 | 站点写别名、季名、繁体、英文副标题时无候选 |
| 集号匹配 | `sort`/`ep`、季内序号、总集数、0 基、SP/OVA 规则 | `Double` 完全相等；正则只取 `ep` 命名组 | 站点编号与 Bangumi 不同即无候选 |
| 过滤 | `filterBySubjectName`、`filterByEpisodeSort`、作品类别、季冲突 | 未实现 | 误选剧场版/别的季，或把正确资源过滤掉 |
| 选择 | tier + 精确/模糊分阶段 + 记忆源 + 黑名单 | 先记住的源，再按“有接口取流”排序；无 tier/精确度/阶段 | 慢源拖住，早到的正确候选不选 |
| 直连接口 | `resolveVideo` 支持 GET/POST、变量、JSONPath/正则 | 支持，但自定义头只允许 4 种，失败静默回落 | 部分接口源解析不到也不报阶段 |
| HTML 解析 | 规则驱动 + 名字/集号匹配；WebView 兜底 | 只认 `<video>`、`player_xxx` JSON、字面 URL；iframe 只跟一层 | 大量站点播放页需要 JS/接口，直接失败 |
| 媒体请求头 | UA、Referer、Cookie、Sec-Fetch 全程带到播放器/代理 | 只把 UA 交给 AVAsset；Referer 非空直接拒绝 | 2 个明确要求 Referer 的源必失败；HLS 分片鉴权失败 |
| HLS | 本地代理改写播放列表/分片/密钥，可过滤广告/预缓存 | 无代理；只对 m3u8 做一次 GET 探针 | 分片/密钥需要 header、相对地址、加密流都容易失败 |
| 媒体判定 | 按实际内容/类型，允许无扩展名 | 先看扩展名，再看 `HEAD` 的 `content-type`；不匹配就拒绝 | CDN 返回 `application/octet-stream` 时误判 |
| 失败恢复 | 同线重解、跨源恢复、时长核对、黑名单 | 同线重解一次、最多两次跨源恢复；无时长核对 | 选到剧场版/总集篇时一直播错 |
| 诊断 | 每源状态、阶段时间线、自动选源 trace | 只有一句状态文案和最终错误 | 无法知道是“没搜到/没解析/没起播” |

<a id="history-playback-source-rework-c3d0f244--32-当前-63-条规则的静态统计"></a>
### 3.2 当前 63 条规则的静态统计

对 `MajoSissi/animeko-source` 当前 `dist/online.json` 的 63 条 `web-selector` 规则：

- 63 条都能通过 Doki 的 `supported` 检查（factory/版本/3 种条目格式/2 种线路格式）；
- 63 条都有 `matchVideoUrl`，0 条有 `resolveVideo`，即全部依赖页面里的视频地址或接口；
- 60 条开启 `enableNestedUrl`，需要跟嵌套播放页；
- 63 条都带 `quality=1080P` 之类的 Cookie，55 条带自定义 UA，2 条要求 Referer；
- 只有 10 条带 `tier`，其余按默认层级；
- 58 条集号正则使用 `第\s*(?<ep>.+)\s*[话集]`，捕获的是 `.+`；捕获文本带非数字（多话连写、附加说明）或 `SP` 时，`Double` 解析会失败，当前实现直接跳过该行。

这些数字说明：**“63 条规则都保留”不等于“63 条都能自动播”**。当前实现只有静态解析一条路，且不支持媒体 Referer/HLS 鉴权；多数站点需要更完整的解析或浏览器能力。

<a id="history-playback-source-rework-c3d0f244--33-调度预算的算术"></a>
### 3.3 调度预算的算术

当前 `OnlinePlaybackCoordinator`：并发 4、总预算 45 秒、每站查询 10 秒、单次解析 8 秒、最多尝试 8 个候选、记忆线路 8 秒。

- 4 个 worker × 45 秒 = 180 worker·秒；一条规则正常要“搜索 + 条目页 + 集列表 + 解析”，2～6 秒很常见，慢站 10 秒；
- 63 条规则 × 最多 2 个标题 = 最多 126 次搜索；180 worker·秒通常只够试 20～40 条规则，且候选解析还要占时间；
- 结果就是：用户看到“已尝试多条线路”，但大量源从未被查询；这不是源不可用，是预算和调度没让它们上场。

<a id="history-playback-source-rework-c3d0f244--4-目标方案"></a>
## 4. 目标方案

<a id="history-playback-source-rework-c3d0f244--41-边界"></a>
### 4.1 边界

- 只做 tvOS；不引入 Hub、Mac、iPhone 依赖。
- 不使用私有 WebKit/`AVURLAssetHTTPHeaderFieldsKey`；不执行不可信网页脚本；不绕过验证码/DRM。
- 不承诺 63 条全部可播；每条源的“可搜索/可解析/可起播”分别记录。
- 业务包不依赖 SwiftUI；网络、解析、代理、播放会话都在包内，页面只做展示与遥控器输入。

<a id="history-playback-source-rework-c3d0f244--42-分层"></a>
### 4.2 分层

```text
订阅与源目录（DokiSources）
  SubscriptionStore → SourceCatalog → SourceInstance(enabled/order/tier/lastResult)
        │
条目级查询（DokiSources）
  SearchPlan（名字/季/回退词）→ SourceSession（逐源状态/并发/提前结果）
        │
候选与选择（DokiSources）
  CandidateMatcher（集号/线路/名字/季/类别）→ SelectionPolicy（tier/精确度/记忆源/阶段）
        │
解析（DokiSources）
  ResolverChain：DirectAPI → PageExtractor(HTML/JSON/JS-lite) → NestedPage
        │  ResolvedAsset(url, headers, mediaType, expiresAt)
媒体传输（DokiTransport，平台层）
  LoopbackMediaProxy：请求头注入 / HLS 改写 / Range / 重定向 / 公网校验
        │  http://127.0.0.1:<port>/s/<token>/...
播放会话（DokiPlayback）
  PlaybackSession：准备、首帧预算、错误分类、同线重解、跨源恢复、时长核对、续播
```

建议新增 `Packages/DokiSources`（不依赖 SwiftUI/UIKit，含订阅/目录/搜索/匹配/解析）与 `Packages/DokiTransport`（Network.framework 本地代理，可在模拟器与 tvOS 复用）；`DokiPlayback` 扩为播放会话与恢复策略；`App/tvOS` 只做绑定。

<a id="history-playback-source-rework-c3d0f244--43-源目录层"></a>
### 4.3 源目录层

数据模型：

- `SourceSubscription`：`id`、`url`、`enabled`、`updatePeriod`、`lastUpdated`、`metadata`、`lastError`、`unsupportedCount`。
- `SourceInstance`：`id`、`subscriptionID`、`idInSubscription`、`factoryID`、`version`、`arguments`（原始 JSON）、`enabled`、`order`、`tier`、`tags`、`lastResult`。
- `SourceCompatibility`：`supported / unsupported(reason) / needsBrowser / needsLogin`，在 UI 与诊断里显示，不静默丢弃。

行为：

- 内置两条订阅：izuko 的 `weixianweide/sources/subscription.json` 与用户指定的 `MajoSissi/animeko-source/dist/online.json`；用户可再加 URL。
- 首次启动写入内置订阅；之后按 `id → name` 做差异更新，保留启用/顺序/用户改过的 tier；失败保留旧源，显示错误与重试。
- GitHub 原地址失败后按镜像清单重试（原地址 → `gh-proxy.com` → `gh-proxy.org` → `ghfast.top` → `gh.xxooo.cf`），每个 15 秒；镜像清单可远程更新，内置一份兜底。
- 订阅解码兼容新旧两种根格式；按 `factoryId + version` 分派 codec；未知 factory/版本保留旧配置并显示“需要更新客户端”。
- 首批 factory：`web-selector`（完整 v2）、`json-api`；第二批：`rule`、`rss`；网盘/媒体库不在首版。
- 迁移当前 `doki.online-rules` 缓存：首次运行时转成 `SourceInstance`，保留用户已确认的源偏好与绑定。

<a id="history-playback-source-rework-c3d0f244--44-查询与匹配层"></a>
### 4.4 查询与匹配层

**SearchPlan**（对应 izuko 的 `SubjectSearchPlan`，只做 tvOS 需要的部分）：

- 名字来源：Bangumi 条目名/原名/别名/infobox 别名；系列关系（前作/续作）能拿到时补“系列名 第N季”；没有系列表时至少用条目别名和季号解析。
- 关键词：主名前 N 个；`searchUseOnlyFirstWord` 时取首词，首词太弱时取系列名或名字主体；`searchRemoveSpecial` 去特殊符号；失败后依次试回退词（去季号的基础名、港台译名、去中日文空格写法）。
- 认部：规范化（大小写、全半角、繁简、标点、空白）后相等；允许“名字 + 年份”“两个别名连写”“只差一个普通汉字”等 izuko 已覆盖的写法；季号不同、作品类别为剧场版/OVA 而当前要正片时排除。
- 集号：优先用规则正则的命名组；没有命名组时取第一个捕获组或整个匹配；从文本里抽数字（支持 `1.5`、`SP` 不当作正片）；同时保留 `sort`/`ep` 与季内序号，匹配不到时按“同季偏移”尝试一次并记录。
- 开关：`filterBySubjectName`、`filterByEpisodeSort`、`preferShorterName`、`searchUseSubjectNamesCount` 按规则值执行；规则没写时用 izuko 默认值（均为开启/1 个名字）。
- 线路：保留 `channel` 名与顺序；同一集多线路都作为候选，不用列表下标当集号。

**SourceSession**：

- 每个条目一个会话，所有启用源并发启动；默认并发 8，按 tier/历史成功率排序；可设置“同时搜索的源”。
- 每源状态：`idle / working / succeeded / failed(reason) / rateLimited(retryAt) / needsBrowser / paused`；结果一到就发布，不等全部完成。
- 选中候选后立即暂停未完成源；切集/换源/打开选源面板时恢复；失败源不永久停用，只在本会话黑名单。
- 总预算改为“首候选预算 + 后台继续”：例如 12 秒内没有候选就向用户展示进度并允许继续等/手动选，不设 45 秒一刀切；用户返回时取消。

**SelectionPolicy**：

- 候选评分：精确匹配 > 模糊；tier 低 > 高；记忆源优先；最近成功源优先；要求嗅探/浏览器的源排后。
- 阶段：本地缓存 → 记忆源 → tier 0 精确（立即）→ 5 秒任意精确 → 15 秒模糊；源全部结束则提前决策。
- 失败换源：拉黑当前候选，重新走同一策略；同线重解一次，跨源最多两次，之后保留手动入口。
- 时长核对：拿到 `duration` 后与 Bangumi 集时长比较，小于 0.4 倍或大于 2.5 倍时判为错集，排除并在同源内先换。

<a id="history-playback-source-rework-c3d0f244--45-解析层"></a>
### 4.5 解析层

`ResolverChain` 顺序：

1. **DirectAPI**：规则有 `resolveVideo` 时，按页面 URL 变量、GET/POST、JSONPath/正则取地址；失败不抛给用户，进入下一 resolver，但记录阶段。
2. **PageExtractor**：拉播放页，按优先级提取：
   - `<video src>` / `<source src>`；
   - `player_aaaa` / `player_xxx` JSON（含 `encrypt` 0/1/2）；
   - DPlayer/Hls.js/Video.js 的 `url:`、`source:`、`file:` 字段；
   - 页面里符合 `matchVideoUrl` 的字面 URL（处理 `\/`、`&amp;`、URL 编码、base64）；
   - `matchVideoUrl` 的命名组 `v`。
3. **JSLite**（可选，Phase 5）：用 JavaScriptCore 执行**自包含**的取流片段（`atob`/`unescape`/简单字符串拼接/`player_*` 配置），不提供 DOM、网络、定时器；设置执行超时和结果大小上限。只作为补充，不作为通用浏览器。
4. **NestedPage**：`enableNestedUrl` 时按 `matchNestedUrl` 跟 iframe/播放页，最多 3 层；只允许源站和规则明确允许的 host；每层都重新跑 PageExtractor。
5. **媒体确认**：不再用扩展名做硬门槛；先 `GET Range: bytes=0-1`（失败再 `HEAD`），按 `content-type` + 首字节判断 `#EXTM3U`、`ftyp`、TS 同步字节；无法确认时返回“未确认媒体”，不直接判死。
6. 产出 `ResolvedAsset`：`url`、`headers`（UA/Referer/Cookie/Origin）、`mediaType`、`resolvedAt`、`expiresAt`（能解析 `Expires`/`token` 时）、`sourceEpisodeID`。

Cookie 策略：

- 每源一个内存 cookie jar（域/路径/Secure/过期），只对源站和解析链中明确允许的 host 发送；
- 媒体请求只带该源配置的 UA/Referer/Cookie，不带账号 Authorization、不带其他源 Cookie；
- 重定向后按新 host 重新判断，跨到 CDN 时只保留 UA/Referer，不转发源站 Cookie（除非规则明确声明）。

<a id="history-playback-source-rework-c3d0f244--46-传输层本机回环媒体代理核心"></a>
### 4.6 传输层：本机回环媒体代理（核心）

**为什么必须做**：AVPlayer 只能通过公开的 `AVURLAssetHTTPUserAgentKey` 设 UA；Referer/Cookie 没有公开入口，HLS 的子播放列表、分片、密钥请求也不会带自定义头。izuko 在 iOS 上用 mediamp 的 header 能力，Android 用 ExoPlayer 的 `DefaultHttpDataSource`；Doki 不用私有 key，就必须自己代理。

设计：

- `NWListener` 绑定 `127.0.0.1` + 随机端口，只接受本机连接；每条播放会话一个不可猜的 `token`，路径形如 `/s/<token>/master.m3u8`、`/s/<token>/seg/<id>`。
- 会话表只保存“允许访问的源 host/端口 + 请求头 + 资源 id”，不接受任意 URL 代理；未知 token/路径直接 403。
- 请求处理：
  - GET/HEAD；支持 `Range`、`If-Range`、`206`、`Content-Range`；
  - 转发前对 host 做 DNS 解析并按 `PublicNetworkPolicy` 拒绝私网/回环/保留地址；重定向每跳复验，最多 5 跳；
  - 只注入该会话的 UA/Referer/Cookie/Origin；不注入账号凭据；不把 Cookie 发到不同 host；
  - 超时、最大响应头、最大播放列表大小（如 2 MiB）有上限；分片流式转发，不整段进内存。
- HLS 改写：
  - master playlist：改写各 variant 的 URI；
  - media playlist：改写分片、`EXT-X-KEY`、`EXT-X-MAP`、`EXT-X-MEDIA` 的 URI；保留 `EXT-X-DISCONTINUITY`、`EXT-X-ENDLIST`、`EXT-X-BYTERANGE` 语义；
  - 密钥请求由代理带同一组头去取，返回字节；
  - 直播（无 ENDLIST）只做 URI 改写和透传，不做广告过滤；
  - 广告过滤作为后续可选能力（按 PTS 连续性，不按分片数量猜），首版不做。
- 播放器拿到 `http://127.0.0.1:<port>/s/<token>/...`；ATS 增加 `NSAllowsLocalNetworking`；代理启动失败时回退直连 URL（只带 UA），并在 UI 说明能力降级。
- 日志脱敏：只记录 host、状态码、字节数、耗时、阶段；不记录完整查询串、token、Cookie。
- 会话结束/退后台/切集时关闭 listener 与连接；同一时间只保留一个活动代理会话，避免端口与内存泄漏。

**AirPlay 限制**：代理地址是设备本机回环，AirPlay 接收端无法回连。检测到 `isExternalPlaybackActive` 时提示“此线路的鉴权头无法随 AirPlay 转发”，允许用户选择直连（可能因缺少 header 失败）或继续本机播放；不把这一点藏起来。

<a id="history-playback-source-rework-c3d0f244--47-播放会话层"></a>
### 4.7 播放会话层

- `PlaybackSession.prepare(asset)`：先起代理（需要时），再创建 `AVPlayerItem`；设置 `preferredForwardBufferDuration`。
- 首帧预算：8～10 秒没有首帧 → 记录阶段并失败；区分“准备失败/首帧超时/播放中断/403/404/410”。
- 错误策略：
  - 401/403/404/410、DNS 失败：不重试，立即换源；
  - 超时/网络中断：同线重解一次（地址可能过期），再失败换源；
  - 跨源自动恢复最多 2 次；之后保留“重试/换源/手动选择”。
- 起播位置：只有同一 `sourceEpisodeID` 且时长差在容忍范围内才继承秒数；换资源从头。
- 播放结束：记录进度、下一集入口；不强制自动连播。
- 弹幕/字幕独立：视频不等待弹幕；代理不影响字幕下载与渲染。

<a id="history-playback-source-rework-c3d0f244--48-ui-与诊断"></a>
### 4.8 UI 与诊断

- 自动准备面板：显示“正在查询 N 个源 / 已找到 M 个候选 / 正在解析 X / 正在缓冲”；可展开每源状态。
- 源面板：按“精确匹配/其他”分组，显示源名、线路、tier、集号、解析状态、失败原因；支持手动选择并记住。
- 失败文案按阶段：
  - “订阅未更新”（网络/镜像）；
  - “没有找到这一部”（名字/季）；
  - “没有这一集”（集号）；
  - “找到页面但没有视频地址”（需要浏览器/JS）；
  - “地址需要 Referer/Cookie”（代理能力）；
  - “视频起播失败”（媒体/编码）。
- 诊断页：最近一次播放的阶段时间线、每源状态、脱敏请求记录；可导出文本（不含 token/Cookie）。

<a id="history-playback-source-rework-c3d0f244--5-分批实施"></a>
## 5. 分批实施

> 工作量是粗估，不是承诺日期；每批都必须能独立回滚、独立验收。

| 批次 | 范围 | 主要改动 | 完成条件（DoD） |
|---|---|---|---|
| Phase 0 基线 | 先量后改 | 在诊断里记录每源阶段；固定 12 部样本跑一遍；统计“订阅/搜索/候选/解析/起播”漏斗 | 有一份脱敏基线；知道失败主要卡在哪一层；不改行为 |
| Phase 1 订阅与传输 | 最快恢复可用性 | 镜像回退、订阅持久化与错误展示；本地代理 + HLS 改写 + Range；Referer/Cookie 注入；媒体判定放宽；参考 2 个 Referer 源与 HLS 源验证 | 冷启动能取到订阅；此前“解析成功但起播失败”的样本能起播；代理单测/集成测试通过；安全边界通过 |
| Phase 2 匹配与调度 | 让正确候选出现 | SearchPlan（别名/季/回退词/集号）、规则开关、逐源并发与提前结果、tier/记忆源/分阶段选择、黑名单 | 固定样本的“有候选率”和“正确集率”相对基线提升；慢源不再拖住早到的正确候选；预算不再是 45 秒一刀切 |
| Phase 3 源目录与类型 | 扩大可用源 | 多订阅、`SourceInstance` 持久化、启用/顺序/tier、更新 diff；`json-api` factory；规则源/RSS 视情况 | izuko 自带订阅中可支持的源能进入目录；启停/顺序/改名不丢；不支持项有明确原因 |
| Phase 4 播放会话与 UI | 稳定与可解释 | 首帧/错误分类、同线重解、跨源恢复、时长核对、源面板与诊断 | 失败能定位阶段；错集能被时长核对拦下；模拟器完整集与切集通过 |
| Phase 5 受限 JS（可选） | 补最后一类静态解析不了的站 | JavaScriptCore 自包含片段执行、超时/大小限制、规则白名单 | 只对明确支持的规则开启；失败仍回落到“需要浏览器”；不执行页面 DOM/网络 |

建议顺序：**Phase 1 先做**（订阅 + 代理，立刻减少“搜到却播不了”）；**Phase 2 紧随**（否则代理再好也没有正确候选）；Phase 3/4 穿插；Phase 5 最后，避免一开始陷入通用浏览器。

首帧时延与选源排序的详细预算、算法和代码落点见 [SRC-003 · 首帧时延与选源决策专项](HISTORY.md#history-playback-latency-selection-261a6875)。

手动查找、下一集记忆还原、播放中换源保留进度与“还原上次手动线路”见 [SRC-003C · 手动选源、换源与还原方案](HISTORY.md#history-manual-source-memory-331c226d)。

<a id="history-playback-source-rework-c3d0f244--6-验收"></a>
## 6. 验收

<a id="history-playback-source-rework-c3d0f244--61-漏斗指标"></a>
### 6.1 漏斗指标

对固定样本（至少 12 部：新番、老番、剧场版、长番、别名多的作品）逐源记录：

1. 订阅：原地址/每个镜像的 HTTP 状态、耗时、解码条数；
2. 查询：每源“搜索请求数、开页数、条目名匹配结果、耗时”；
3. 候选：每源产出的精确/模糊候选数、集号是否命中；
4. 解析：直连接口/HTML/JS/嵌套各阶段的成功与失败原因；
5. 媒体：探针状态、content-type、是否 HLS、是否需要 header；
6. 起播：首帧时间、缓冲次数、播放 60 秒是否连续；
7. 失败：阶段、HTTP 状态、是否可换源。

不以“63/63 可播”为目标；以“每个失败都能说清阶段”为底线。

<a id="history-playback-source-rework-c3d0f244--62-测试"></a>
### 6.2 测试

- 单元：订阅新旧格式/差异/改名/禁用竞态；名字规范化与季/集匹配；HLS master/media/key/byterange 改写；Range/重定向/私网拒绝；Cookie 作用域；解析器各分支。
- 集成：本地 HTTP fixture 模拟源站与 CDN（含 302、403、HLS、加密 key、分片），验证代理转发与 AVPlayer 起播；不依赖真实站点。
- 模拟器：固定样本自动准备、切集、换源、失败恢复、续播；录屏用 `scripts/tv-record.sh`。
- 真机：Apple TV 上的长播、缓冲、AirPlay/PiP 边界；未做就不写“已验证”。
- 安全：代理只监听回环、token 不可猜、host allowlist、DNS 复验、日志无敏感串、账号 Cookie 不外发。

<a id="history-playback-source-rework-c3d0f244--63-文档与状态"></a>
### 6.3 文档与状态

- 每批更新 `CURRENT_STATE` / `WORK_LOG`，新增决策写 `DECISIONS.md`；`AUTOMATIC_PLAYBACK.md` 的 45 秒/4 并发/8 候选等预算在本方案落地后被替代。
- 源兼容性单独维护一张表（源、格式、搜索、解析、起播、日期、证据），不把“订阅里有”写成“可播放”。

<a id="history-playback-source-rework-c3d0f244--7-风险与取舍"></a>
## 7. 风险与取舍

| 风险 | 影响 | 处理 |
|---|---|---|
| tvOS 无公开 WebView | 需要 JS 挑战/验证码/动态播放器的源无法支持 | 明确标 `needsBrowser`；不伪装成功；优先直连接口与静态解析 |
| 本地代理与 AirPlay | AirPlay 接收端无法回连 127.0.0.1 | 检测外放时提示并提供直连回退；不承诺带鉴权头的 AirPlay |
| HLS 直播/加密/ByteRange | 改写可能破坏播放 | 只对点播做完整改写；直播透传；加密流按 key 转发；ByteRange 保留 |
| 63 源并发 | TV 内存/CPU/网络压力 | 默认并发 8，按 tier 排序，选中即暂停；设备告警时降级 |
| 站点反爬/验证码 | 大量源不可用 | 记录 `captcha/blocked`，不重试风暴；用户手动换源 |
| 订阅与规则许可证 | 再分发风险 | 只读规则、独立实现；记录来源/许可；不复制 AGPL 代码；MajoSissi 无根 LICENSE 的事实保留 |
| 代理被滥用 | SSRF/凭据泄漏 | 只允许会话内已解析 host；拒绝私网；不转发账号头；token 随机；请求上限 |

<a id="history-playback-source-rework-c3d0f244--8-需要确认的取舍"></a>
## 8. 需要确认的取舍

1. 内置订阅是否采用“izuko 精选 + MajoSissi 全量”两条？建议是；保留用户可加 URL。
2. 是否接受“部分源明确显示需要浏览器”而不是隐藏？建议是；这比静默失败更符合当前证据要求。
3. 首版是否把本地代理作为必需能力？建议是；没有它，Referer/Cookie/HLS 鉴权源无法稳定播放。AirPlay 作为已知限制说明。
4. 先做 Phase 1（订阅 + 代理）还是 Phase 2（匹配 + 调度）？建议 1 → 2 连续做，Phase 1 先用固定样本验证起播提升，再做匹配。

<a id="history-playback-source-rework-c3d0f244--附录-a--已核对的关键文件"></a>
## 附录 A · 已核对的关键文件

izuko（固定 `b77f8688f28836681514ecd6363bb7945a1f3bfd`）：

- 订阅：[BundledSubscriptions.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/mediasource/subscription/BundledSubscriptions.kt)、[MediaSourceSubscriptionUpdater.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/mediasource/subscription/MediaSourceSubscriptionUpdater.kt)、[MediaSourceSubscriptionRequester.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/mediasource/subscription/MediaSourceSubscriptionRequester.kt)
- 目录与实例：[MediaSourceManager.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/media/fetch/MediaSourceManager.kt)
- 查询：[MediaFetcher.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/media/fetch/MediaFetcher.kt)、[SourceStartOrder.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/media/fetch/SourceStartOrder.kt)
- 搜索与匹配：[SubjectSearchPlan.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/mediasource/search/SubjectSearchPlan.kt)、[SelectorMediaSourceEngine.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/mediasource/web/SelectorMediaSourceEngine.kt)
- 选择：[MediaAutoSelector.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/media/selector/MediaAutoSelector.kt)、[MediaSelector.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/media/selector/MediaSelector.kt)
- 解析：[MediaResolver.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/media/resolver/MediaResolver.kt)、[AndroidWebMediaResolver.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/androidMain/kotlin/domain/media/resolver/AndroidWebMediaResolver.kt)
- HLS 与播放：[PlatformHlsPlaybackPreparer.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/media/hls/PlatformHlsPlaybackPreparer.kt)、[PlayerSession.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/episode/PlayerSession.kt)

Doki：

- [OnlineSource.swift](../Packages/DokiCore/Sources/DokiCore/OnlineSource.swift)、[OnlinePlaybackCoordinator.swift](../Packages/DokiCore/Sources/DokiCore/OnlinePlaybackCoordinator.swift)、[DirectHTTP.swift](../Packages/DokiCore/Sources/DokiCore/DirectHTTP.swift)、`PublicNetworkPolicy.swift`（已按 ADR-099 删除，见 f26da47 历史版本）
- [PlayerViewModel.swift](../Packages/DokiAppCore/Sources/DokiAppCore/PlayerViewModel.swift)、[PlayerScreen.swift](../App/tvOS/Screens/Player/PlayerScreen.swift)、[DirectPlaybackModel.swift](../Packages/DokiAppCore/Sources/DokiAppCore/DirectPlaybackModel.swift)
- 现有预算与边界见 [AUTOMATIC_PLAYBACK.md](HISTORY.md#history-automatic-playback-75563d14)。

<a id="history-playback-source-rework-c3d0f244--附录-b--调研证据"></a>
## 附录 B · 调研证据

- 2026-11-03 21:4x（Asia/Shanghai），本机：`curl` 直连 `https://raw.githubusercontent.com/MajoSissi/animeko-source/main/dist/online.json` 20 秒超时；`https://gh-proxy.com/...`、`https://gh-proxy.org/...`、`https://ghfast.top/...` 均返回 HTTP 200 与 170663 字节；`https://raw.githubusercontent.com/weixianweide/sources/main/subscription.json` 直连超时，三个镜像均返回 HTTP 200 与 46437 字节。
- 同一时段读取两份快照：MajoSissi 63 条全部 `web-selector` v2；weixianweide 16 条（6 分享搜索网盘、1 网盘、5 网页、2 规则、1 JSON API、1 RSS）。
- 这些是开发主机网络事实，不是 tvOS 模拟器/真机或用户网络证据；不把镜像可用写成“订阅一定成功”。


<a id="history-refresh-cache-sync-9e35544f"></a>

## 原文件：docs/development/REFRESH_CACHE_SYNC.md

<a id="history-refresh-cache-sync-9e35544f--infra-001-刷新缓存与明确意图同步"></a>
# INFRA-001 刷新、缓存与明确意图同步

2026-11-03，状态 `implemented_unverified`；仅 tvOS + 必要 Hub。用户授权一次推进刷新、缓存、恢复、搜索历史、设置备份和明确收藏/已看写回。真机、真实账号写回、真实源播放分别验收；本批不关闭完整 SYNC-001。

> INFRA-003（2026-11-03）为当前规则：全自动、按数据分别过期；冷启动轻量更新，后台返回不强刷；热播/推荐后台更新先保存，下一次安全进入页面再应用。返回键遵守系统退出和逐层返回，不呼出导航。

<a id="history-refresh-cache-sync-9e35544f--用户可见功能"></a>
## 用户可见功能

- 导航只保留账号与五个目的地，无刷新/换批入口。根页面返回交还tvOS回系统主屏幕；侧栏、货架预览、详情/播放器/原生面板先关闭当前层，侧栏由头像或方向边缘呼出。
- 冷启动只对当前可见的热播/日历/账号做轻量重验证，不强制重算12小时推荐。短暂回后台再返回按新鲜度、缺失、失败判定。并发请求合流，不因另一次进入再排一轮。网络恢复同样按需检查。
- 独立周期：热播1小时、推荐12小时、日历名册6小时且跨天检查、追番/账号5分钟、详情/章节1小时、搜索5分钟、人物静态资料24小时、推荐候选响应6小时。移除固定每分钟扫描，前台按最近到期/重试/午夜时刻唤醒。重试间隔5秒递增至最多5分钟；底层响应缓存仍有30秒失败冷却，避免网络恢复检查重复请求。
- 已有内容立即展示；热播/推荐新结果只存待发布快照，保留当前轮播与货架，下一次安全进入发现页时应用（仍在浏览货架/详情时继续保留）。首次缺推荐时尽快发布，不会因已有“今日”行而延后整个推荐首屏。待发布热播的条目资料一并落盘，重启可恢复。
- 缓存新鲜度与失败统计按资源隔离，TaskLocal随结构化子任务传递；一类资料失败不导致另一类成功资料误判过期。独立请求重验证不使用全局强刷开关，避免热播冷启动连带重抓推荐候选。切换读取来源后旧结果不发布。
- 图片原始数据磁盘LRU预算默认256MB，可选128/256/512MB；内存80MB/120项，普通海报800px、横幅1600px解码，共用原始数据缓存；下载最多6路。有效期7天，失败可在30天窗口内沿用旧图片。系统回收磁盘文件后按缺失重建；内存警告释放内存图片。
- 公开接口数据磁盘预算32MB；搜索5分钟、详情/章节与普通资料1小时、日历与推荐候选6小时、人物类24小时。原始响应解码校验后才写入；坏文件重取，失败短期退避。后台任务归缓存仓库所有，焦点离开不反复取消同一条目资料；搜索及页面发布仍校验取消和来源身份。
- 目录/发现快照从大块UserDefaults迁到串行文件存储，临时文件原子替换；首次读兼容旧快照。章节保留相关条目的完整列表。偏好、进度、人工修正、凭据和同步队列不属于可清理缓存。
- 搜索成功后保存最近20个去重关键词，可再次搜索、管理单条删除或清空。
- 我的→缓存与同步：容量、清理图片、同步状态/冲突处理、设置备份。设置采用原生表单；遥控器焦点归原生Cell。
- 普通设置可由电视保存至Hub、从Hub恢复；Hub管理网页可下载/导入JSON。只备份外观、匿名资料线路、非凭据域名根和图片预算，不含token、Cookie、观看记录或待同步操作。解析/校验整份通过后才应用。

<a id="history-refresh-cache-sync-9e35544f--同步与数据边界"></a>
## 同步与数据边界

- 已绑定账号上的新收藏状态、手动已看/未看立即本机反馈，并将事件UUID、实体、目标值、预期revision持久排队。无账号时仍为本机操作，不自动把历史本机意图发送至随后绑定的账号。
- Hub迁移0003新增明确意图状态和幂等回执表。事务内锁定用户、凭据、比较实体revision，保存意图/回执/有序sync_change后确认。revision/cursor为十进制字符串；重复旧事件不重新写入新目标。
- Hub确认与Bangumi确认分开。后台最多一次处理8项，网络/429退避；401/其他明确4xx停止自动重试。失败状态可查看，用户可立即重试；Hub重启后从数据库恢复待办。
- 凭据按账号ID+凭据revision绑定；解绑/换账号后旧队列不能写入新账号。电视按Hub/绑定隔离人工覆盖，保留旧队列；同账号旧授权下尚未提交的电视事件可由用户明确重新确认。已经由Hub接受的旧绑定失败写回保留在数据库，需要恢复原意图后重新提交，不自动跨授权迁移。
- 多设备冲突409时保留本机意图，由用户选择使用本机修改或放弃冲突读取云端。客户端FIFO保留多次离线反向操作及事件ID；不会将较旧回执当作新的操作。
- 当前增量流只包含经Doki提交的明确收藏/已看意图；Bangumi网页上的收藏变更仍通过账号列表刷新读入，不把它称为完整上游变更订阅。网页上的章节已看全量导入、跨设备播放会话/epoch/秒级续播仍属SYNC-001后续部分；本批不为未接通的真实视频捏造会话。

<a id="history-refresh-cache-sync-9e35544f--hub片源缓存"></a>
## Hub片源缓存

现有单源技术预览接入Provider页缓存：搜索/章节页按provider ID、规则commit、快照哈希、查询或条目键识别；15分钟，确认空页1分钟；最多128项/16MB，写失败不影响解析。共享取数有15秒预算，调用者取消仍不取消其他消费者的缓存工作。ResolvedAsset、上游Cookie、临时媒体URL与签名relay不进入此缓存；每次仍重新resolve、创建播放入口。本批没有启用此前禁用的视频源，不把规则缓存fixture通过当作真实播放。

<a id="history-refresh-cache-sync-9e35544f--接口与验证"></a>
## 接口与验证

实际新增：`POST /v1/account/actions`、`GET /v1/account/sync`、`POST /v1/account/retry`、`GET/PUT /v1/account/settings-backup`。均需有效设备token。网页`GET/POST /settings-backup`需owner会话，导入还需CSRF和同源校验。精确Zod/OpenAPI以Server源码为准。

Bangumi写回按2026-11-03核对的官方OpenAPI 2026-07-24：条目收藏POST `/v0/users/-/collections/{subject_id}`，章节PUT `/v0/users/-/collections/-/episodes/{episode_id}`，仅向固定官方来源带令牌，不跟随重定向。

测试覆盖磁盘重启命中/损坏/容量/清理与在途竞态、FIFO持久顺序、PG并发CAS/幂等/分页/失败重启/账号切换、Fastify鉴权/备份白名单与片源页缓存。命令、通过数、首次失败与修正见WORK_LOG；证据仅在`.local/artifacts/INFRA-001/`。真实账号、Apple TV真机、真实视频及生产部署不在这些测试的证明范围。


<a id="history-roadmap-e48e416b"></a>

## 原文件：docs/development/ROADMAP.md

<a id="history-roadmap-e48e416b--开发任务与依赖"></a>
# 开发任务与依赖

> 2026-11-03 ADR-047最新修订优先：用户要求电视独立运行，无必需Hub。电视直接承担账号/源解析/服务鉴权/弹幕与本地同步；下文Hub、配对、relay、数据库及跨设备秒数方案为迁移前实现/规划，不再作为本轮运行依赖。执行与验收调整见[独立接入方案](HISTORY.md#history-izuko-integration-plan-d51299d9)。当前已完成TV-DIRECT-001独立实现及局部真实接口/模拟器实播，详见CURRENT_STATE与WORK_LOG；不构建/安装实体机，不将短时播放等同完整首版验收。

> 当前只实施独立tvOS客户端；iPhone/Mac 客户端全部后置，不创建 target/UI 或跨端验收门槛。第一批已执行；APP-001/HUB-001 有本地 verified 证据，UI-001 为模拟器 implemented_unverified，SRC-001/PLAY-001已有全量规则与局部真实模拟器播放；广告不再造成阻断，META-001 的匿名 Bangumi 读取与可选 TMDB 横幅已有实现；本轮已实现无 token 横幅与网页登录/配对，横幅有实际 TV 画面；真实账号和完整集成仍未验收。真实状态以 [CURRENT_STATE](HISTORY.md#history-current-state-f2c2031a) 为准。

<a id="history-roadmap-e48e416b--play-auto-001--自动播放调度"></a>
## PLAY-AUTO-001 · 自动播放调度

2026-11-03按用户授权实施ADR-050：记忆线路、并发准确候选、规则/接口解析、有限恢复与下一集，手动选择作为修正入口。实现细节见[自动播放调度](HISTORY.md#history-automatic-playback-75563d14)，验收状态以CURRENT_STATE与WORK_LOG为准；不关闭全源实播/真机门槛。

<a id="history-roadmap-e48e416b--src-003--play-002--源管线重构首版已实现未验收"></a>
## SRC-003 / PLAY-002 · 源管线重构（首版已实现，未验收）

2026-11-03 按用户“把 izuko 的播放逻辑全部看一遍再给方案”的要求，核对固定提交 `b77f868` 的订阅、查询、匹配、选择、解析与 HLS 代理，形成[源管线与播放重构方案](HISTORY.md#history-playback-source-rework-c3d0f244)。用户确认“按方案改、自定义源先不弄、先用现在的源”后，首版已实现订阅缓存/镜像并行、搜索节流拆分、20 秒/10 并发/前 4 并行解析、手动记忆与换源进度（见 CURRENT_STATE/WORK_LOG）。第二批已实现本地媒体代理/HLS 改写、候选面板、逐源状态、源健康度/熔断、逐源启停、空页冷却与片长核对；多订阅/实例、JSON API/规则源、网盘/BT、5s/15s 分阶段自动选择仍待实施；真实片源手选/起播与真机未验收。

时延与选源专项见[首帧时延与选源决策](HISTORY.md#history-playback-latency-selection-261a6875)：首次播放不再等订阅、搜索节流只作用于搜索、快车道/并行解析、候选排序与健康度熔断；以 p50/p90 漏斗验收，不把规划数字写成已达成。

手动选源与还原见[手动选源、换源与还原方案](HISTORY.md#history-manual-source-memory-331c226d)：手动记忆与自动偏好分离、按线路位置还原下一集、播放中换源保留进度、显式还原/清除；首版已实现（`implemented_unverified`），完整候选面板与真机待验。

<a id="history-roadmap-e48e416b--tv-direct-001--当前实现批次"></a>
## TV-DIRECT-001 · 当前实现批次

2026-11-03按ADR-047/048迁移到独立tvOS：原生Bangumi登录/令牌导入、Keychain、直接收藏/已看意图队列、图片增强、63条在线源导入/三种搜索格式、章节映射/直播放/续播、真实弹幕均已有代码。当前按模拟器与真实接口分别验收，真实账号与实体机保持未验；此批不关闭完整首版QA。广告不再是禁用条件，全部规则保留。

<a id="history-roadmap-e48e416b--episode-art-001--当前分集图修复"></a>
## EPISODE-ART-001 · 当前分集图修复

2026-11-03修复`tv/id`整部来源遗漏，明确季集映射及单一编号/日期锚点补图；《学生会也有洞！》前5集真实图片解码/模拟器画面已通过。状态implemented_unverified，全部番剧/真机另验收，证据见CURRENT_STATE与WORK_LOG。

<a id="history-roadmap-e48e416b--状态定义"></a>
## 状态定义

2026-11-03 接入执行补充：[按 izuko 机制推进真实服务接入](HISTORY.md#history-izuko-integration-plan-d51299d9)。使用现有 SRC/PLAY/AUTH/META/SYNC/DAN/OPS/QA 任务分批推进，恢复 DAN-001/003；当前TV-DIRECT-001已有实现和局部验收；完整账号写回、全源实播及真机仍待验证。

- `not_started`：尚无实现。
- `in_progress`：实现进行中，列出剩余事项。
- `implemented_unverified`：有实现但未满足验收，不能当作可用交付。
- `verified`：达到任务条件且有可复查证据。
- `blocked`：明确外部前提阻止该任务，写出所需输入；其他独立任务继续。

<a id="history-roadmap-e48e416b--任务清单"></a>
## 任务清单

| ID | 依赖 | 内容 | 完成条件与交付物 |
|---|---|---|---|
| DOC-001 | 无 | 原生设计、弹幕、工程约束和交接包 | 文档入口、当前状态、AGENTS、任务与契约一致；文档检查通过 |
| ENV-001 | DOC-001 | 本机/设备/Hub/签名调查 | 工具版本、开发主机、TV 设备/系统、签名条件、域名/证书/LAN（VPN 若启用）、Hub 硬件记录；锁定运行版本 |
| APP-001 | ENV-001 | XcodeGen 单个 tvOS target 与平台中立包 | project.yml、可重复生成、tvOS scheme/构建命令；TV 模拟器最小页面可启动 |
| HUB-001 | ENV-001 | API/Worker/数据库/配置骨架 | 配置 schema、迁移、health/readiness、错误/requestId、秘密加载、启动/停止说明 |
| UI-001 | APP-001 | tvOS 原生交互原型 | 五大内容目的地、详情/选集/播放器壳、收起式磨砂导航、平面控件与真实热门轮播；fixture 明确标注；浅深色截图和可取消导航录屏 |
| NAV-001 | UI-001、META-001 | 以统一原生容器替换各页焦点/视口控制 | izuko 固定版本源码记录；六个内容页面共享逻辑行列、布局后送焦点、可中断停位；三行/横向翻页/连按/菜单/详情/搜索/系统面板回归与录屏，真机另验收 |
| SRC-001 | APP-001 | 指定在线规则全量适配 | 快照、稳定身份、兼容性状态、三种搜索格式、节流与公开网络边界；全部源保留，逐源实播分别记录 |
| PLAY-001 | APP-001、HUB-001、SRC-001 | 单源播放闭环 | 固定正确映射；direct/relay、seek、暂停、退出续播；TV 真机完整集；无真机时只报告模拟器阶段结果；分阶段计时 |
| SRC-003 | PLAY-001 | 订阅镜像、源目录与匹配重构 | 多订阅/实例持久化与启用顺序；条目级并发查询、别名/季/集号匹配；失败阶段可解释；不把订阅数量写成实播数量 |
| PLAY-002 | SRC-003 | 媒体传输与播放会话 | Referer/Cookie/HLS 本地代理、首帧与错误分类、同线重解/跨源恢复、时长核对；模拟器与真机分别记录 |
| AUTH-001 | APP-001 | 电视原生Bangumi登录/令牌导入 | 验证码/短期Cookie、Keychain、固定官方线路、账号隔离与真实账号验收；退出只清本机，远程撤销另验 |
| SYNC-001 | PLAY-001、AUTH-001 | 事件、epoch、outbox、增量同步 | 主动回看、乱序/离线旧事件、手动取消已看、上游失败、并发游标不丢变更 |
| META-001 | UI-001、HUB-001、AUTH-001 | Bangumi 浏览和 TMDB 增强 | 搜索/追番/日历/详情、TV/movie 映射、缺图回退、可修正关联；前台刷新不闪空 |
| DISC-001 | NAV-001、META-001 | 六固定栏目、两周专题与精选列表 | 完整季度、评分人数、章节完结与系列关系规则；去重、每日稳定快照、失败保留；栏目列表/原生筛选和返回回归；真实直读与 Hub 出站分开记录，真机另验收 |
| DISC-002 | DISC-001、NAV-001 | 预览标题/底部停位与末卡长按查看全部 | 标题隐藏/恢复与焦点净空；短按取消/长按进入/返回末卡；辅助功能直接操作、浅深色减少效果与限时录屏，真机另验收 |
| DISC-003 | DISC-001、NET-002 | 今日放送双封面补齐与验证门槛 | 真实竖图/横图下载解码、尺寸方向核验、旧快照/换图失效、历史首页与全部列表一致（DISC-004取消展示门槛、仅保留尽力补图）；原始日历不删除；实际请求与模拟器证据，真机另验收 |
| DISC-004 | DISC-001～003、NAV-001 | 克制焦点/连续动效与完整目录分页 | 1.06倍焦点/动画反向/录屏；来源分页、排名日期续接、NSFW游标、取消/失败重试、第三页详情返回；首页和列表完整今日含缺图/超过12部，真实API与模拟器分开记录 |
| DISC-005 | DISC-004、NAV-001 | 每栏12部/今日全量、同栏查看全部与默认磨砂/粉色热播八部 | 同栏完整查询含首页12部、窗口分割与原页重试/取消；无筛选/加载按钮、底部自动续页；今日无入口、八部与真实人数、默认背景及浅深色原卡返回专项 |
| DISC-006 | DISC-005、NAV-001 | 至少两行整行批次、有限搜索结束、真实预览数据与双向背景动画 | 稀疏/去重/重试缓冲与实际列数、最终不足行/停止；未知数据省略、旧缓存事实更新；双向淡化/快速开关/减少效果录屏与真实数据核对 |
| DISC-007 | DISC-006、NAV-001 | 横幅内容换图闪烁回归 | 内容A/B及快速反向不露底色，默认往返/减少效果/旧首页返回回归；前后限时录屏与稳定UI图片适配层 |
| DETAIL-001 | NAV-001、META-001 | 历史精简详情与分集剧照增强（首屏由DETAIL-002替代） | 历史四卡首屏、长按/阅读/焦点返回、浅深色减少效果录屏；明确季集映射/缺图与无源回退；真实分集图与真机独立验收 |
| DETAIL-002 | NAV-001、META-001、DETAIL-001 | 完整封面首屏、下滚资料与只读Bangumi吐槽 | 首屏完整封面/底部资料标签、下滚/反向恢复与录屏；人物制作/短评全文/分页失败恢复，直读与Hub/真机证据分开 |
| DETAIL-003 | DETAIL-002、DISC-002 | 完整人物图、紧凑吐槽、系列推荐与统一全部入口 | 所有详情栏最多12项、末卡右键长按进入全量网格、返回原卡；系列按明确前传续集、推荐分页与失败/来源隔离；真实图片与模拟器动效单独记录 |
| DETAIL-004 | DETAIL-003、NAV-001 | 封面图片交接、全量选集、人物导航、追番状态及统一弹窗 | 图片动画录屏/减少效果、角色声优作品往返、所有sheet规格与原卡返回；本机状态持久化、Hub协议专项，真机另验收 |
| DETAIL-005 | DETAIL-004、NAV-001 | 单图柔边交接、封面滚动衔接、评分与人物焦点排版 | 进入/返回/滚动录屏逐帧、评分实网、人物左对齐往返、角色制作整卡焦点与减少效果；真机另验收 |
| DETAIL-006 | DETAIL-005、NAV-001 | 详情原图去遮罩、底部左右排版与冗余关闭操作清理 | 首屏/上下往返无底部横带；评分与资料不重叠；阅读、设置及样片遥控器返回原焦点；真机另验收 |
| DETAIL-007 | DETAIL-006、NAV-001 | 固定详情背景与同图清晰/高斯连续交叉 | 首屏自然柔边、上下与快速反向录屏、同构图/失败保留、图片交接端点、浅深色/减少效果与返回原卡；真机另验收 |
| INFRA-001 | NAV-001、META-001、AUTH-001；完整同步仍遵守PLAY-001依赖 | 统一刷新、磁盘缓存、历史、备份与明确收藏/已看同步 | 有界缓存/失败恢复/清理隔离、PG并发幂等与账号边界、原生设置遥控器及回归；真实账号/源/真机分别验收，见[实现说明](HISTORY.md#history-refresh-cache-sync-9e35544f) |
| INFRA-002 | INFRA-001 | 移除手动刷新与换批，生命周期自动更新 | 侧栏/详情/账号/设置无手动资料刷新；重新进入绕过TTL、并发及失败自动恢复，tvOS焦点/设置/返回回归 |
| INFRA-003 | INFRA-002、NAV-001 | 分资源新鲜度、稳定待发布快照与根返回系统退出 | 冷/热启动、独立TTL/失败隔离/合流/持久队列；根/侧栏/预览/详情/播放器返回回归，真机另验 |
| NET-002 | APP-001、META-001 | Bangumi/TMDB 慢网络恢复 | 短探测与图床回落、映射表多入口/过期缓存先用；失败与合并下载测试、tvOS 构建及真实网络证据；真机/大陆网络另验收 |
| NET-003 | APP-001、NET-002 | tvOS Bangumi ECH 传输与恢复 | 原生 ECHAccepted、配置/地址刷新、严格模式和图片同线路；失败/取消/凭据/配置切换测试、模拟器与设备构建；大陆裸网与真机独立验收 |
| DAN-001 | HUB-001、AUTH-001 | 弹幕协议、规范化与映射 | 自有应用配置、签名测试、Bangumi 候选/手动修正、int64、302、配额/错误、有限缓存；真实请求状态单独记录 |
| DAN-002 | APP-001、UI-001 | 媒体时钟弹幕渲染 | 复用绘制宿主、时间索引、轨道限制；自造 fixture 通过暂停/seek/倍速/字幕保留与尺寸变化 |
| DAN-003 | DAN-001、DAN-002、PLAY-001、META-001 | TV 真实弹幕集成 | Doki 凭据真实取数、映射/偏移、视频不等待弹幕、TV 录屏与系统播放模式下弹幕能力边界说明 |
| SRC-002 | PLAY-001、SYNC-001 | 第二源与受控恢复 | 第二个真实源、过期复验、错误恢复、不同剪辑换源边界；偏好不因订阅更新丢失 |
| OPS-001 | HUB-001、AUTH-001 | 部署、升级、备份与恢复 | Compose/证书/DNS/防火墙、迁移、Redis 丢失恢复、数据库+密钥恢复演练、脱敏日志 |
| QA-001 | UI-001、SYNC-001、META-001、DAN-003、SRC-002、OPS-001 | 首版综合验收 | [ACCEPTANCE](HISTORY.md#history-acceptance-c762fd72) 通过；TV/Hub 每项能力的证据和限制都可追溯；不要求其他客户端 |

依赖表示生产集成门槛；UI、弹幕绘制、协议 fixture 可用 mock 解耦推进。不得用 mock 通过代替 DAN-003/PLAY-001 的真实验证，也不让真实凭据缺失阻止独立的界面开发。

<a id="history-roadmap-e48e416b--开发批次"></a>
## 开发批次

<a id="history-roadmap-e48e416b--第一个批次可构建的-tv-原型"></a>
### 第一个批次：可构建的 TV 原型

1. 完成 ENV-001 的可本机调查部分，列出需要用户补充的设备/Hub 信息。
2. 创建 APP-001 的真实工程源与最小共享包，记录实际 tvOS scheme。
3. UI-001 先做发现、追番、详情、原生导航/玻璃和播放器壳；随后补日历、搜索、我的、设置。
4. 建立 HUB-001 配置/契约骨架和自造 fixture；密钥空值返回 notConfigured。
5. tvOS 构建/启动与遥控器导航证据交接；真机未运行时明确记录，不要求 iPhone/Mac 产物。

第一批已执行；工程、TV 原型、Hub 骨架和单源技术链路的实际结果见 CURRENT_STATE/WORK_LOG。无需先获取全部 API 凭据才能继续 UI/契约工作。

<a id="history-roadmap-e48e416b--第二个批次真实播放与账号"></a>
### 第二个批次：真实播放与账号

SRC-001 → PLAY-001；AUTH-001 与可独立的契约工作穿插完成。真实 TV 完整集、seek、重开续播是扩源前门槛。任何源站失败先定位阶段，不能一口气扩展几十个规则掩盖问题。

<a id="history-roadmap-e48e416b--第三个批次个人内容同步与弹幕"></a>
### 第三个批次：个人内容、同步与弹幕

SYNC-001、META-001、DAN-001/002 → DAN-003。保留 Doki 原生设计，不以重现上游页面收尾；将映射修正、同步问题与弹幕设置做成真实可操作入口。

<a id="history-roadmap-e48e416b--第四个批次恢复部署与交付"></a>
### 第四个批次：恢复、部署与交付

SRC-002、OPS-001 → QA-001。录屏验证 TV 返回、焦点和弹幕时钟；真实演练断网、过期、设备撤销和备份恢复。按照实际目标设备安装应用，不能只交 DerivedData 路径。

<a id="history-roadmap-e48e416b--排期方法"></a>
## 排期方法

v0.3 的工期区间已因设计方向与弹幕范围变化失效。先完成 APP-001/HUB-001/PLAY-001 的基线测量，再依据工作量和用户设备/凭据条件排期；当前不给未验证的完整交付日期。

<a id="history-roadmap-e48e416b--任务关闭时必须记录"></a>
## 任务关闭时必须记录

任务 ID、改动文件/迁移、实际执行命令、设备/系统/网络、结果、证据位置、未解决问题、下一依赖。状态与工作记录同步更新；无法满足条件的任务不能仅凭“代码写完”关闭。


<a id="history-setup-6b0234ab"></a>

## 原文件：docs/development/SETUP.md

<a id="history-setup-6b0234ab--环境与配置交接"></a>
# 环境与配置交接


本轮真实数据、凭据申请与 `node --env-file` 启动方式见 [INTEGRATIONS_SETUP](HISTORY.md#history-integrations-setup-fdd602ba)。正常 TV 浏览公开 Bangumi 资料不需要凭据；已匹配 TMDB 横幅/Logo 无需 token，搜索修正可选配置 Hub token。
> 当前已有 `project.yml`、单个 tvOS 应用 target、tvOS 测试 target、Swift 包、`Server/`、迁移和本地运行命令；Compose/生产部署仍未建立。以下命令区分“本轮实际执行”和“尚未验证”。

<a id="history-setup-6b0234ab--1-已核对环境"></a>
## 1. 已核对环境

2026-10-30 本机实际结果：

| 项目 | 结果 |
|---|---|
| Xcode / Swift | Xcode 27.1（27A9275）；Swift 6.4 |
| tvOS SDK | AppleTVOS 27.0；AppleTVSimulator 27.0 |
| tvOS Simulator runtime | tvOS 27.0（24J360），已下载安装 |
| XcodeGen | 2.46.0（`/opt/homebrew/bin/xcodegen`） |
| Node / pnpm | Node v24.22.1；pnpm 9.14.4 |
| Postgres | 18.6（Homebrew） |
| 模拟器 | Apple TV 4K 3rd gen (1080p)，UDID `A3FD875C-F0DC-4BCE-880D-C4F6680D3C97` |
| GUI Simulator | 已安装 Device Hub：`/Applications/Xcode.app/Contents/Applications/DeviceHub.app`；旧版 `Simulator.app` 路径不适用于本机 |
| Apple TV 真机 | 未连接；签名资格、型号和系统未知 |
| Hub 部署 | 未建立；本轮只有 `127.0.0.1:18080` 本地 API |

尚需用户补充：Apple TV 型号和系统、签名/开发者账号、Ubuntu/Hub 硬件、LAN/VPN 网段、域名/DNS/TLS、上行和磁盘，以及 Bangumi/TMDB/弹弹play 是否准备好。不要把这些事实写入聊天或文档中的秘密值。

当前 NET-003 新增原生 ECH 构建依赖：arm64 Mac 上安装 Go 1.27+（本轮 1.27.3）。`project.yml` 自动运行 `scripts/build-ech-library.sh`，在 `.local/ech/` 生成并缓存 tvOS 静态库；Go 标准库及 vendor 许可随 App 资源分发。没有新增 iPhone/Mac 客户端。连接层细节见 Native/ECH。

<a id="history-setup-6b0234ab--2-tvos-工程与模拟器"></a>
## 2. tvOS 工程与模拟器

在仓库根目录：

```sh
python3 scripts/check-docs.py

xcodegen generate --spec project.yml
xcodebuild -list -project Doki.xcodeproj

xcodebuild \
  -project Doki.xcodeproj \
  -scheme DokiTV \
  -configuration Debug \
  -destination 'generic/platform=tvOS Simulator' \
  -derivedDataPath .local/DerivedData/APP-001 \
  build CODE_SIGNING_ALLOWED=NO
```

本轮实际 scheme 为 `DokiTV`；构建产物：

```text
.local/DerivedData/APP-001/Build/Products/Debug-appletvsimulator/Doki.app
```

启动模拟器并安装（UDID 以本机 `simctl list` 为准）：

```sh
DEVICE=A3FD875C-F0DC-4BCE-880D-C4F6680D3C97
xcrun simctl boot "$DEVICE" || true
xcrun simctl bootstatus "$DEVICE" -b
xcrun simctl install "$DEVICE" \
  .local/DerivedData/APP-001/Build/Products/Debug-appletvsimulator/Doki.app
xcrun simctl launch "$DEVICE" com.doki.tv
open -a /Applications/Xcode.app/Contents/Applications/DeviceHub.app \
  --args -CurrentDeviceUDID "$DEVICE"
xcrun simctl io "$DEVICE" screenshot .local/artifacts/UI-001/discover.png
```

Debug 启动参数（仅 DEBUG，用于可复现截图，不替代真实交互）：

```sh
xcrun simctl launch --terminate-running-process "$DEVICE" com.doki.tv \
  --demo-light
xcrun simctl launch --terminate-running-process "$DEVICE" com.doki.tv \
  --demo-route source --demo-dark
xcrun simctl launch --terminate-running-process "$DEVICE" com.doki.tv \
  --demo-hub-url http://127.0.0.1:18080 \
  --demo-route real-source --demo-real-autoplay --demo-dark
```

`--demo-route` 支持 `source`、`danmaku`、`hub`、`auth`、`real-source`、`about`、`diagnostics`、`detail`、`player`；`--demo-subject` 可指定 fixture 条目，`--demo-episode` 可指定集数。真实源预览只有在 Hub 本地运行且环境变量正确时才可用。

<a id="history-setup-6b0234ab--21-tvos-ui-测试"></a>
### 2.1 tvOS UI 测试

`DokiTVUITests` 保留 `SmokeUITests` 和 `PlayerFlowUITests`。后者验证演示片起播、play/pause、Menu 返回和续播位置变化。

```sh
xcodebuild test \
  -project Doki.xcodeproj \
  -scheme DokiTV \
  -destination "platform=tvOS Simulator,id=$DEVICE" \
  -derivedDataPath .local/DerivedData/UITests \
  CODE_SIGNING_ALLOWED=NO \
  -only-testing:DokiTVUITests/PlayerFlowUITests
```

本轮工具链存在一个限制：测试断言通过后，`xcodebuild test` 有时不退出。测试结果可在日志中确认；如需截图，使用测试运行期间的 `simctl io`，不要把该现象当作 CI 通过。真实源 UI 测试需要外部站、本地 Hub 和本地数据库，已从默认测试目标移除。

<a id="history-setup-6b0234ab--22-验证产物的保留与清理"></a>
### 2.2 验证产物的保留与清理

验证产物只写被忽略的 `.local/artifacts/<任务ID>/`，不进 `/private/tmp`，也不提交。每个任务目录保留最新 2 个 `.xcresult`，`.local/artifacts` 预算 3 GB：单个 `.xcresult` 会内嵌约 98 MB 模拟器日志归档，一次密集 UI 验证可产生上百个包、数 GB 占用。

```sh
scripts/local-cleanup.sh           # 干跑：列出超出的 .xcresult 及可回收量
scripts/local-cleanup.sh --check   # 超预算时退出码 1，用于批次收尾
scripts/local-cleanup.sh --apply   # 按保留策略删除，并硬链去重重复截图
scripts/local-cleanup.sh --apply --derived   # 同时清 DerivedData（下次构建重建）
scripts/local-cleanup.sh --no-dedupe         # 跳过去重，只看保留策略
```

脚本只删 `.xcresult`，不动 `.local/postgres-hub`、`.local/logs`、截图、录屏和日志；删除前会确认 `.local` 解析后仍在仓库内。

去重是第二道防线：同一轮验证常把相同画面复制到 `FIX7-screens`、`FIX7-attachments`、`evidence-screens-final` 等多个目录。`--apply` 会把内容完全相同的 `.png`/`.jpg` 换成硬链接——**路径全部保留、内容不变、不删除任何文件**，只回收重复占用的磁盘块。2026-10-31 的 `REWORK-008` 批次里 1708 张截图仅有 462 张不同内容，去重回收 959 MB。

录屏必须走带硬超时的包装脚本，不能直接调无上限的 `simctl io recordVideo`：

```sh
scripts/tv-record.sh FOCUS-002 focus-motion 45   # 任务ID、文件名、最长秒数（默认 60，上限 600）
```

2026-10-31 清理时发现一个中断后无人回收的 `simctl` 录屏残留，单文件 19.9 GB（`/private/tmp/doki-focus-probe.mp4.sb-*`），并一直被模拟器渲染进程持有句柄。包装脚本的时长上限和固定输出目录就是为了不再产生这类孤儿文件。

<a id="history-setup-6b0234ab--3-hub-本地运行"></a>
## 3. Hub 本地运行

```sh
cd Server
pnpm install --frozen-lockfile
pnpm typecheck
pnpm openapi
pnpm build

# 本地 Postgres 测试集群（路径已忽略）
pg_ctl -D ../.local/postgres-hub -o "-p 55432" -l ../.local/postgres-hub.log start
createdb -p 55432 -U postgres doki_hub_test 2>/dev/null || true

TEST_DATABASE_URL='postgres://postgres@127.0.0.1:55432/doki_hub_test' pnpm test
```

启动 API（不要把这些值写进仓库；`CREDENTIAL_ENCRYPTION_KEY` 与 `STREAM_SIGNING_KEY` 必须各自为 32 字节 base64）：

```sh
export NODE_ENV=development
export HUB_HOST=127.0.0.1
export HUB_PORT=18080
export HUB_BASE_URL=http://127.0.0.1:18080
export DATABASE_URL='postgres://postgres@127.0.0.1:55432/doki_hub_test'
export CREDENTIAL_ENCRYPTION_KEY="$(openssl rand -base64 32)"
export STREAM_SIGNING_KEY="$(openssl rand -base64 32)"

node dist/db/migrate-cli.js
node dist/api/server.js
```

健康检查：

```sh
curl -sS http://127.0.0.1:18080/health
curl -sS http://127.0.0.1:18080/ready
curl -sS http://127.0.0.1:18080/v1/bootstrap
curl -sS http://127.0.0.1:18080/v1/openapi.json
```

本轮结果：health/ready/bootstrap/openapi 均 200；迁移前 ready 503，迁移后 200；真实 Postgres 测试 49 项通过。未验证生产部署、TLS、鉴权、Redis/BullMQ、备份恢复或公网访问。

<a id="history-setup-6b0234ab--4-真实源开发预览"></a>
## 4. 真实源开发预览

Hub 的运行环境还需要：

```sh
export NODE_ENV=development
export OUTBOUND_ALLOW_BENCHMARK_NETWORK=1
```

> 本机 DNS 把公网域名解析到 `198.18.0.0/15` 的透明代理。`OUTBOUND_ALLOW_BENCHMARK_NETWORK=1` 只用于这个本地验证环境；普通 LAN/生产必须删除该开关，否则出站政策不能按默认拒绝所有 benchmark 网段。该开关不是凭据。

请求：

```sh
curl -sS -X POST http://127.0.0.1:18080/v1/dev/source-preview \
  -H 'Content-Type: application/json' \
  -d '{"query":"葬送的芙莉莲","episodeNumber":1}'
```

本轮真实结果：preview 200（约 4.94 秒）；relay master/variant/segment 200/200/206；Range 206；坏签名 403。**该真实源视频含第三方赌博广告**，只能用于 adapter/relay 技术验证；不得把该源设为产品默认源、公开部署或作为内容交付。含广告/受版权画面的截图已删除。

<a id="history-setup-6b0234ab--5-秘密配置"></a>
## 5. 秘密配置

根目录 `.env.example` 是键名契约；实际代码读取环境变量。真实值放本地 `.env` 或进程环境，不进入源码、fixture、日志、截图或交接文档。应用读取和字段校验已在 `Server/src/config/config.ts` 实现；空凭据返回 `notConfigured`，配置但未验证返回 `unavailable`。

| 配置组 | 准备方式 | 未配置时 |
|---|---|---|
| Hub/数据库/签名 | 本地生成独立高熵秘密；签名与加密键分离 | 启动拒绝或 readiness 失败，不退化为默认值 |
| Bangumi Client ID/Secret/回调 | 注册自己的 OAuth 应用，回调与 Hub 地址精确一致 | 授权/写回未配置 |
| TMDB Read Access Token | 自己申请 API 访问 | 图片回退到 Bangumi/稳定底色 |
| 弹弹play AppId/AppSecret | 在 DevCenter 注册、审核应用 | 弹幕 fixture 可继续，真实接口待验证 |

本轮没有配置任何真实 Bangumi/TMDB/弹弹play凭据，也没有借用参考项目凭据。

<a id="history-setup-6b0234ab--6-尚未验证与用户需补充"></a>
## 6. 尚未验证与用户需补充

- Apple TV 真机、型号/系统、签名安装、遥控器手感和 PiP/AirPlay。
- 家庭 Hub 机器、LAN/VPN、域名/DNS/TLS、上行和磁盘。
- 真实账号和弹幕应用凭据；只能记录“是否具备”，不要把秘密发给模型或写入文档。
- 生产部署、备份恢复、鉴权和出站强制代理。

Mac 只是开发主机；没有创建 iPhone/Mac 客户端 target。模拟器截图和 build 成功不等于真机安装或完整集实播。


<a id="history-current-state-f2c2031a"></a>

## 原文件：docs/handoff/CURRENT_STATE.md

<a id="history-current-state-f2c2031a--当前状态"></a>
# 当前状态

<a id="history-current-state-f2c2031a--ui-rules-001--所有编码模型共用的原生ui规则2026-11-04"></a>
## UI-RULES-001 · 所有编码模型共用的原生UI规则（2026-11-04）

状态 `verified`（仅规则文档整理，未新增界面/实播验收）。用户要求修正规则文件，并明确指出Codex也需遵守Apple原生设计；当前仍只开发独立tvOS，不新增iPhone目标。

- AGENTS新增所有模型共同适用的原生组件/宿主/焦点/返回契约，要求动手前列出系统API与复用文件，完成后实际看图及验证相关入口；不以Material/圆角/List或build成功替代原生呈现验收。
- APPLE_NATIVE_UI重整为唯一当前规范：组件清单、自定义边界、现有内容布局、工作流程与验收。旧全文及迁出的根规则/旧视觉验收原文保存在APPLE_NATIVE_UI_HISTORY，仅追溯来源；不再在有效规范尾部追加相互覆盖的方案。
- DEEPSEEK_TV_PROMPT改为适用于所有编码环境的当前任务入口，移除必要Hub、顶栏TabView、从零建工程与第一批路线等过期指令。HANDOFF/README/v0.4入口及UI验收同步，不改变业务代码或功能验证状态。
- `python3 scripts/check-docs.py` 28份通过，`git diff --check`通过；已核对历史原文保留与当前入口一致性。不能据此保证外部编码工具自动加载规则，也不视为界面通过；启动时需确认实际读取。无本批commit/push。

> GitHub归档（2026-11-04，UI-SRC-009～012）：用户明确要求“提交到 github”，授权将当前播放器内原生选源、简洁准备页、人工作品/线路确认、取消/恢复、相关测试和文档提交并推送至既有origin/main。下文“未提交”保留为各实现批次当时事实；归档不升级实网、全源实播或真机验收，实际结果以Git记录为准。

> GitHub归档（2026-11-04）：用户明确要求“提交到 github”，授权将当前SRC-003手动线路记忆、媒体代理、候选/源健康度及UI-SRC-001～008选源和原生播放器控件相关实现、测试、工程与文档提交并推送至既有origin/main。各批“未提交”保留为当时事实，实际归档结果以Git记录为准；不升级全源实播、完整集、原生action逐项回调或真机验收。

> GitHub归档（2026-11-03）：用户明确要求“提交到 github”，授权将PLAY-AUTO-001自动播放调度、解析与恢复、tvOS测试及相关文档提交并推送至既有origin/main。本批下文“无Git提交/push”为实现验收时事实，归档结果以Git记录为准；不改变全源、完整集和真机验收状态。

<a id="history-current-state-f2c2031a--ui-src-012--准备播放页与原生选项菜单2026-11-04"></a>
## UI-SRC-012 · 准备播放页与原生选项菜单（2026-11-04）

状态 `implemented_unverified`：用户继续指出准备页仍为不合要求的双栏介绍页。本批覆盖UI-SRC-010的准备页、UI-SRC-011保留的首次播放双栏修正页，仅tvOS。

- 等待页只留左上片名/集数、居中系统进度指示与当前真实状态，右下为UIKit原生玻璃“片源”按钮。删除DOKI介绍、双栏大标题、流程说明、查询计数和粉色手动按钮；失败停止转圈，原因仍可读。
- 首次手动、失败重试及作品/线路/集数确认统一用 `UIButton.Configuration.glass()` + `UIMenu` / `UIAction`。无自绘菜单背景/边框/行；已删除不再使用的SourceListPicker。页面尚无媒体地址，因此不会创建空AVPlayer来冒充播放器。成功后仍由现有dismiss→AVKit播放器交接。
- 与播放器共用PlayerSourceMenu内容/查询逻辑；UIKit按钮是应用自有控制，可用公开contextMenuInteraction更新原生菜单，源→作品结果可留在同一菜单中。AVKit播放器UI-SRC-011的菜单选后收起边界保持，不混淆两者。
- 选源动作先废弃自动找源generation并取消页面自动任务；自动重试清理人工菜单状态与在途查询。菜单关闭由UIKit负责，按钮收到无菜单的Menu键时转回页面取消，离开页取消所有查询。
- 验证：tvOS27.2模拟器测试构建通过；分组模型/导航55通过、7跳过，播放器原生菜单2项和准备页2项UI通过；准备页原生菜单异步更新/减少效果/两次返回专项最终见remote.log，早期整组失败记录保留。文档27份通过。命令见WORK_LOG，证据`.local/artifacts/UI-SRC-012/`。自造规则/本地样片不等于实网或真机验收；未提交/push，保留已有未提交改动。

<a id="history-current-state-f2c2031a--ui-src-011--avkit-原生换源弹出菜单2026-11-04"></a>
## UI-SRC-011 · AVKit 原生换源弹出菜单（2026-11-04）

状态 `implemented_unverified`：用户否定 UI-SRC-010 的大号自绘换源面板，明确要求系统音频菜单同款。本批仅改 tvOS 播放器内换源，准备页/首次播放的完整人工修正页保持原用途。

- 删除 `PlayerSourcePicker` 和播放器换源sheet；换源改为 `AVPlayerViewController.transportBarCustomMenuItems` 中的 `UIMenu` + `UIAction`，由 AVKit 绘制尺寸、透色视频材质、分组标题、白色焦点条及勾选。不自绘背景/圆角/描边、不遍历系统控件或使用私有API。
- 片源、作品、线路/剧集均通过同一原生菜单分步确认，保留歧义人工决策与手动位置记忆。AVKit只承诺一层inline分组；选择动作按系统行为收起，异步查询期间视频保留，顶部给出查询/继续确认提示，重开换源可继续下一步。没有把多级菜单连续留屏写成已支持。
- 当前资源勾选同时核对当前route的源条目ID与本集绑定，不能把旧绑定标作正在播放；停用/不兼容仍保留为禁用条目。跨源默认从头，用户可在原生菜单选择沿用当前进度。失败保留原播放并可重新打开菜单重试。
- 验证：tvOS27.2模拟器测试构建、55项模型/导航与4项UI通过，7项opt-in跳过；文档27份通过。结果与命令见 WORK_LOG。原生菜单/分步确认使用自造规则和本地样片；不升级真实片源、完整集与实体机验收。证据 `.local/artifacts/UI-SRC-011/`。保留此前未提交改动，本批无commit/push。

<a id="history-current-state-f2c2031a--ui-src-010--换源确认与电视原生排版2026-11-04"></a>
## UI-SRC-010 · 换源确认与电视原生排版（2026-11-04）

状态 `implemented_unverified`，覆盖 UI-SRC-009 的精简换源与旧准备页。仅 tvOS 模拟器开发，保留本批开始时已有未提交修改；无 commit/push。

- 对照本地 izuko `74e4385bd8c6227d4a21a615142adb77eb5b50ff` 的 `TvSourcePanelModel.kt`，核对源/线路、当前资源、空结果、暂停与失败可恢复状态。独立 SwiftUI 实现，不移植 Android 代码。
- 换源改为宽幅双栏原生 List：左侧片源/筛选，右侧作品搜索结果→按线路分组的剧集。可修改作品查询，明确确认站点作品与集数后才解析；移除搜索第一项/唯一一集兜底。历史成功只标为记录，不宣称本集可播放；近期失败允许手动重试，格式不支持/用户停用仍明确不可选。
- 换源继续使用原 AVPlayer；失败保留原播放内容。默认新线路从头，可显式确认时间轴一致后沿用进度；修正 PlayerScreen 忽略新 route 起点的问题。确认后保存手动作品/线路位置供下集还原。
- 准备页为左右分栏：作品与集数 + 实际查询状态/候选数量/手动入口。移除猜测的三阶段步骤器、旧绑定假当前行及双转圈；失败停止转圈并重试，切手动立即废弃自动查询 generation，返回由系统管理。
- 远距离字号 22～58pt，原生列表焦点与系统按钮，不重复叠加自绘焦点；换源面板 1420×840，减少透明度采用蓝灰实色背景。
- 验证：tvOS27.2模拟器测试构建通过；模型/导航54通过、7个opt-in跳过，UI4通过（歧义作品/线路确认、原生播放器、Menu返回、准备失败转手动），文档27份通过。结果见 WORK_LOG；仍未完成全源实播、真机、完整 VoiceOver 与真实观看距离验收。证据 `.local/artifacts/UI-SRC-010/`。

<a id="history-current-state-f2c2031a--play-auto-001--自动找源与播放决策2026-11-03"></a>
## PLAY-AUTO-001 · 自动找源与播放决策（2026-11-03）

状态 `implemented_unverified`：按用户授权将真实详情/续播/选集从默认手动选站改为自动准备。优先本集/同作品线路映射，有限并发查询准确标题与集号候选，规则/接口取流后进入AVKit；同名歧义、模糊作品和明确SP/OVA/特别篇不自动当正片。全部在线规则仍保留，手动选择为修正入口。临时地址不缓存；下一集复用作品及集号映射。失败同线重解一次、最多两次自动跨资源恢复，排除本次失败资源，不继承未确认时间轴的秒数。

补齐matchVideoUrl/命名捕获、受限接口GET/POST、源站Cookie作用域与公开媒体UA；保留tvOS无WebView、任意媒体Referer/Cookie及部分格式不兼容的边界。播放器操作区使用原生默认焦点/分区，方向键可到换源/下一集；AVKit有焦点时使用系统播放按键，应用按钮有焦点时转给同一播放器，不增加延迟导航。

Core122项、tvOS模型35项与4项UI最终通过；真实模拟器从详情一次选择→米粒源《葬送的芙莉莲》第1话自动解析、暂停/恢复、遥控器下一集→第2话媒体时钟前进、手动源入口/设置，以及浅色减少效果取消查询均通过。完整复跑结果与命令见[WORK_LOG](handoff/WORK_LOG.md)。实网验收只将已有实播源排首，不删除其他规则；不能据此宣称全源、完整集或真机通过。证据`.local/artifacts/PLAY-AUTO-001/`，设计/预算见[自动播放调度](HISTORY.md#history-automatic-playback-75563d14)、ADR-050。无实体机构建/安装、Git提交/push、账号写回或系统网络修改。

<a id="history-current-state-f2c2031a--src-003--play-002--播放源管线方案2026-11-03proposed"></a>
## SRC-003 / PLAY-002 · 播放源管线方案（2026-11-03，`proposed`）

用户要求先完整核对 izuko 的源加载与播放逻辑，再给方案。已读固定提交 `b77f868` 的订阅、实例、查询、匹配、选择、解析与 HLS 代理，并对照当前 Doki 实现，形成[源管线与播放重构方案](HISTORY.md#history-playback-source-rework-c3d0f244)。**只给方案，未改实现，未把方案写成已修复。**

核对结论：当前主要断点为（1）订阅只有 `raw.githubusercontent.com` 且无镜像，本机该域名超时、`gh-proxy` 三个镜像可取到同一份 63 条规则；（2）自动匹配只做标题/集号完全相等，规则里的别名、季、回退词、tier 等未生效；（3）解析后只带 UA，无 Referer/Cookie、无 HLS 代理，媒体判定还被扩展名/HEAD 类型卡住；（4）63 条规则在 4 并发/45 秒/8 候选的预算下大多轮不到。方案建议分六批：基线测量、订阅与媒体代理、匹配与调度、源目录与类型、播放会话与 UI、可选受限 JS；tvOS 不移植 WebView，需浏览器验证的源明确标注。

针对“源加载太慢、选源逻辑不行”另出[首帧时延与选源决策专项](HISTORY.md#history-playback-latency-selection-261a6875)：首次播放不再等订阅、搜索节流与页内请求拆分、快车道/后台并发、前 3 候选并行解析、候选排序/健康度/熔断/升级窗口，以及 p50/p90 验收目标。**仍为方案，未改实现。**

手动查找与还原另出[手动选源、换源与还原方案](HISTORY.md#history-manual-source-memory-331c226d)：按 izuko 的浏览记忆核对，主张手动记忆与自动偏好分离、按线路位置（不是站点集号）还原下一集、换源保留当前进度、显式“还原上次手动线路/清除记忆”，并给出 CAS、结构失效缓存、冷却与旧数据迁移。**仍为方案，未改实现。**

<a id="history-current-state-f2c2031a--src-003--首版实现2026-11-03"></a>
## SRC-003 · 首版实现（2026-11-03）

状态 `implemented_unverified`：按用户“就按这个方案改、自定义源先不弄、继续用现在的源”的授权，落地播放源管线的第一批实现。

- 订阅与时延：App 启动从磁盘读缓存规则；有缓存时播放不再等待 `raw.githubusercontent.com`；无缓存时原地址与镜像（gh-proxy 等）并行取，播放路径 3.5 秒/镜像；设置页新增“刷新订阅”。搜索请求仍按 `requestInterval` 节流，同一规则的条目/剧集/播放页只保留 250ms 间隔；搜索页结果缓存 15 分钟/60 条。
- 调度：总预算 45→20 秒，并发 4→10，每站 10→8 秒，记忆线路 8→6 秒，最多尝试 16 个候选，同一规则最多 6 个候选并行解析；规则按“最近成功源 → tier → 有接口取流 → 要求媒体 Referer 靠后”排序。
- 手动还原：新增 `ManualSourceMemory`（源、站点条目、线路下标/名称、线路内位置、播放时的 Bangumi 集号），下一集按线路内位置 `k + (t-p)` 还原，不比较站点集号；线路按下标+名称匹配；CAS 写回；越界保留，空页/线路消失失效；连续解析失败冷却 10 分钟。自动选择只写本集绑定与自动偏好，不覆盖手动记忆。
- 手动面板：新增“记住这条线路”“使用上次手动线路”“清除手动记忆”；手动换源可勾选“换源后继续当前进度”，默认对上一线路/当前线路继承秒数，不同线路默认从头。`DirectSourceBinding` 增加来源字段（auto/manual/memoryRestore/autoRecovery/manualTemporary）。
- 未实现：本地媒体代理与 HLS/Referer/Cookie 注入；完整三组候选源面板与播放器内一键还原；持久化源健康度/熔断/分阶段升级；JSON API/规则源目录；自定义/精选源按用户要求暂不做。

验证：Core 130 项（23 suites）、DokiPlayback 4 项、tvOS 模型/导航 59 项（7 项 opt-in 跳过）通过；tvOS 模拟器构建、安装与启动通过。未做实网片源手选/起播、完整集、真机或 Apple TV 网络；模拟器截图仅证明页面可启动。证据 `.local/artifacts/SRC-003-manual/`，细节与命令见 WORK_LOG。

<a id="history-current-state-f2c2031a--ui-src-001--播放器与选源页视觉重做2026-11-03"></a>
## UI-SRC-001 · 播放器与选源页视觉重做（2026-11-03）

状态 `implemented_unverified`：用户截图指出播放器、自动准备、手动选源三页无 tvOS 风格、排版散乱。

- 播放器改为“顶部信息 + AVKit 原生底部控制”：不再自绘第二条底部栏；顶部左侧标题/集名/时间状态，右侧源/弹幕状态与三个 84×68 操作按钮；移除胶囊徽标和方向键教学文案。`player-clock` 只包含时间，暂停时不会因状态文字改变而影响媒体时钟断言。
- 自动准备页改为居中三阶段面板：查询片源 → 解析线路 → 准备视频；显示当前线路、候选前 3 条、手动/上次手动/重试/取消。
- 手动选源改为三步向导：片源（两列卡）→ 作品（两列卡）→ 剧集（三列卡）；左侧栏放当前线路、上次手动、记住/继续进度、已确认线路；去掉纵向黑色胶囊列表和系统 Toggle 大粉色条。
- 验证：tvOS 模拟器构建/安装/启动；两张非实网设置 UI 测试通过；截图 `.local/artifacts/UI-SRC-001/`（播放器、自动准备、手动选源）。仅模拟器视觉抽查，真实源、真机、完整焦点/VoiceOver 与观看距离未验收；广告水印属于视频内容，不是自绘 UI。

<a id="history-current-state-f2c2031a--ui-src-002--ios-玻璃与高斯模糊重做2026-11-03"></a>
## UI-SRC-002 · iOS 玻璃与高斯模糊重做（2026-11-03）

状态 `implemented_unverified`：用户明确要求 iOS 风格的高斯模糊背景与液态玻璃，覆盖 UI-SRC-001 的平面控件方向。

- 新增 `App/tvOS/Components/GlassComponents.swift`：`GlassBackdrop` 对当前条目真实横图做 52pt 高斯模糊、饱和度/彩色光斑和暗角；`GlassCard` 用公开 `.glassEffect(.regular.tint(...))` + 内高光/描边；`GlassActionButtonStyle`、`GlassCardButtonStyle`、`GlassField`、`GlassCheckRow` 统一玻璃焦点与按压。
- 选源页：sheet 背景改为 `.presentationBackground(.clear)`；步骤指示为玻璃胶囊；当前线路/上次手动/片源/作品/剧集卡均为玻璃卡；输入框为玻璃 field。播放器右上状态为玻璃胶囊，弹幕/换源/下一集为玻璃按钮；自动准备页当前线路与动作使用玻璃组件。
- 旧 UI-SRC-001 的“平面控件/无玻璃”只作为历史；本轮按用户最新要求恢复公开 Liquid Glass，仅限播放器、自动准备、选源页。
- 验证：tvOS 模拟器构建/安装/启动；非实网设置/账号 UI 测试 2 项通过；截图 `.local/artifacts/UI-SRC-002/`（manual-bright / auto-bright / player-final3）。未重跑 Core/模型测试（纯 UI）；未验证真实源、真机、浅色/减少透明度/完整 VoiceOver。

<a id="history-current-state-f2c2031a--ui-src-003--按-izuko-播放器选源面板重做2026-11-03"></a>
## UI-SRC-003 · 按 izuko 播放器/选源面板重做（2026-11-03）

状态 `implemented_unverified`：用户要求按 izuko 的三个页面设计重做，覆盖 UI-SRC-002 的 iOS 玻璃方向。

- 播放器：左侧标题/集号/数据源/时间状态，右侧系统时钟、弹幕状态与白色胶囊行（弹幕/换源/下一集）；胶囊未聚焦白 14%、聚焦白底黑字；保留 AVKit 原生底部控制（与 izuko 自绘进度条的唯一刻意差异）。
- 选源页：黑色半透明覆盖面板，34pt 标题与步骤胶囊；右侧片源/作品/剧集改为单列行（黑 38%、圆角 10、白 12% 描边，聚焦白底黑字）；左侧当前线路/上次手动/记住/继续进度；输入框黑 35%。去掉彩色玻璃、模糊插画和两列卡片。
- 自动准备：黑色半透明面板、三阶段指示、当前源行、黑白胶囊动作；不再使用彩色玻璃卡片。
- 验证：模拟器构建/安装/启动；截图 `.local/artifacts/UI-SRC-003/`（`player-izuko.png`、`manual-izuko.png`、`auto-prep2.png`）；一次 DEBUG 自动找源实际进入播放器（源画面时间前进）。非实网设置/账号 UI 测试此前 2 项通过；未重跑 Core/模型（纯 UI），未验证真机、完整集、浅色/减少透明度/VoiceOver。视频广告水印属于片源画面。

<a id="history-current-state-f2c2031a--ui-src-004--高斯模糊--霜面玻璃2026-11-03"></a>
## UI-SRC-004 · 高斯模糊 + 霜面玻璃（2026-11-03）

状态 `implemented_unverified`：用户最终要求高斯模糊背景 + 玻璃效果、tvOS 风格，覆盖 UI-SRC-003 的黑色实底。

- 背景：当前条目横图 46pt 高斯模糊 + 暗角，sheet 透明；顶部暗渐变保证标题可读。
- 面板/行：`.thinMaterial` + 黑色 16–22% 加深 + 白 14–16% 描边；聚焦纯白底黑字。卡片圆角 14，源/作品/剧集行圆角 10。
- 按钮/输入：`.thinMaterial` 胶囊或 10pt 圆角，聚焦白底、未聚焦白字；播放器右上操作胶囊同样材质。
- 布局：保留 izuko 的紧凑标题、步骤胶囊、单列源/媒体行和左侧当前线路/手动记忆栏；未回到两列大卡片。
- 整页模糊：sheet 是 1280×820 的固定面板，模糊底原本只覆盖面板内部；`RootTabView` 在 source selection 打开时对根内容加 26pt blur，使面板上下的页面也虚化。
- 验证：模拟器构建/安装/启动；截图 `.local/artifacts/UI-SRC-004/`（`player-thin.png`、`manual-rootblur.png`、`auto-rootblur.png`）。未重跑 Core/模型（纯 UI）；未验真机、完整集、浅色/减少透明度/VoiceOver；广告水印属于视频画面。

<a id="history-current-state-f2c2031a--ui-src-005--选源面板全屏化2026-11-03"></a>
## UI-SRC-005 · 选源面板全屏化（2026-11-03）

状态 `implemented_unverified`：用户红框指出，sheet 的上下边缘导致“上下还是不模糊/还是卡片”。

- 根因：`GlassBackdrop` 固定在 1280×820 sheet 内，外层 root blur 只能模糊卡片外页面，卡片边界仍在。
- 处理：`RootTabView` 的 source selection 从 `.sheet` 改为 `.fullScreenCover`，去掉 `dokiFormPresentation` 的固定 frame；模糊背景铺满整屏。手动内容限制 1360pt 居中，行仍是 thinMaterial/暗层/白描边；自动准备也全屏。
- 验证：构建/安装/启动；DEBUG 自动准备 dismiss 后成功 present 播放器（`auto-to-player.png`）；截图 `.local/artifacts/UI-SRC-005/`（`manual-narrow.png`、`auto-full2.png`、`auto-to-player.png`、`player-thin.png`）。未重跑 Core/模型（纯 UI）；未验真机、完整集、浅色/减少透明度/VoiceOver。

<a id="history-current-state-f2c2031a--ui-src-006--播放器操作移到进度条上方2026-11-03"></a>
## UI-SRC-006 · 播放器操作移到进度条上方（2026-11-03）

状态 `implemented_unverified`：用户指出播放器按钮在右上不符合 izuko/电视习惯。

- 顶部只保留标题/集号/数据源/时间/状态与右上时钟、弹幕状态；弹幕/换源/下一集改为底部左对齐胶囊行。
- 胶囊位于 AVKit 原生进度条上方，为原生控制区预留 150pt 底部内边距；新增底部渐变 scrim。与 izuko 的 16pt 间距不同，因为 Doki 保留 AVKit 原生控制。
- 验证：模拟器构建/安装/启动；截图 `.local/artifacts/UI-SRC-006/player-pills-bottom.png`。本批纯 UI，未重跑 Core/模型；未验真机、完整集、暂停时原生控制重叠、弹幕/字幕叠加。

<a id="history-current-state-f2c2031a--ui-src-007--播放器改用-avkit-原生控件2026-11-04"></a>
## UI-SRC-007 · 播放器改用 AVKit 原生控件（2026-11-04）

状态 `implemented_unverified`：用户给出 tvOS 系统播放器截图，要求原生控件样式。

- 删除自绘底部胶囊、右上操作/时钟和底部 scrim；进度、时间、音频路由、字幕/音轨交给 `AVPlayerViewController`。
- 弹幕/换源/下一集改用公开 `contextualActions`（tvOS 15+），系统在控制层出现时把它们渲染在进度条上方，使用系统焦点/按压/自动隐藏；控制层收起时随系统隐藏。
- 顶部保留非交互作品名/集名/数据源/时间状态；`player-clock` 与 `弹幕已加载` 无障碍文本保留。
- 验证：模拟器构建/安装/启动；截图 `.local/artifacts/UI-SRC-007/`（`player-native-actions.png` 控制层出现、`player-native-final.png` 控制层收起）。本批纯 UI，未重跑 Core/模型；未验真机、完整集、遥控器逐项操作/contextual action 回调。

<a id="history-current-state-f2c2031a--ui-src-008--原生圆形操作按钮2026-11-04"></a>
## UI-SRC-008 · 原生圆形操作按钮（2026-11-04）

状态 `implemented_unverified`（模拟器 UI 测试通过，真机/完整集未验）：`contextualActions` 的胶囊样式不符合用户截图，改用 `transportBarCustomMenuItems`。

- 三个 `UIAction`（弹幕/换源/下一集）由 AVKit 渲染成 66×66 原生圆形按钮，位于进度条上方右侧，和系统音频圆钮同一行；控制层收起时随系统隐藏。
- 新增 `NativePlayerControlsUITests`：`app.cells["弹幕"/"换源"/"下一集"]` 存在并截图，`test` 通过（7.4s）。
- 证据：`.local/artifacts/UI-SRC-007/player-native-2s.png`。未验真机、完整集、逐项 action 回调。

<a id="history-current-state-f2c2031a--ui-src-009--播放器内换源--精简源列表2026-11-04"></a>
## UI-SRC-009 · 播放器内换源 + 精简源列表（2026-11-04）

状态 `implemented_unverified`（模拟器构建与 2 条 UI 测试通过；真实源切换未验）：用户要求换源不退出播放器，并精简源页。

- 新增 `PlayerSourcePicker`：760×520 ultraThinMaterial 玻璃浮层，`sheet` 覆盖在播放器上，视频不退出；选定源后 `resolveInlineSource` 解析当前集，`PlayerScreen.activeRoute` 在原 AVPlayer 中 load 新地址。
- 新增 `SourceListPicker`：只保留筛选与分组；当前线路/最近成功 → 可播放；未测试 → 中间；不支持/停用/熔断/连续失败 → 不可用。不可用行黑底低对比、禁用。
- 全屏手动选源复用同一列表，删除了当前线路/上次手动/记住/继续进度/步骤器/作品与剧集编辑。代价是不再支持修正作品名/集号，按 Bangumi 标题+集号自动匹配。
- 验证：`NativePlayerControlsUITests` 2 项通过（原生圆形操作、播放器内 picker 出现且标题仍在）；截图 `.local/artifacts/UI-SRC-008/`。未验真实源切换、真机、完整集、失败态。

<a id="history-current-state-f2c2031a--src-003--第二批--媒体代理候选与健康度2026-11-03"></a>
## SRC-003 · 第二批 · 媒体代理、候选与健康度（2026-11-03）

状态 `implemented_unverified`：继续按“全部有用逻辑”补齐可落地的部分。

- 媒体代理：新增 `DokiPlayback/MediaProxy.swift`，POSIX 回环监听 + 随机 token；按 `ResolvedAsset` 的 UA/Referer 转发播放列表、分片和密钥；改写 HLS master/media 的 variant、segment、`EXT-X-KEY`、`EXT-X-MAP`、`EXT-X-MEDIA` URI；只允许会话内 host，最终重定向 host 复验公网地址；5 秒 socket 超时；响应上限 128 MiB。`PlayerViewModel` 在 headers 非空时自动起代理，停止/切集关闭。
- 候选面板：源面板显示“当前线路 / 上次手动线路 / 已找到候选”和逐源查询状态；点候选只播一次并清除手动记忆（同 izuko `onUserSelect`）。
- 健康度：`SourceHealth` 持久化 attempts/success/failure/连续失败/熔断；连续 2 次失败熔断 10 分钟，熔断源不进入自动搜索；规则排序加入 health score。
- 其他：逐源启用/停用持久化（设置页开关）；手动记忆空页冷却 10 分钟；播放片长与 Bangumi 集时长差 <0.4 倍或 >2.5 倍判为错集并换源；首帧/准备/播放错误阶段沿用现有分类。
- 测试：DokiCore 133 项/26 suites、DokiPlayback 8 项（含本地 origin 的代理转发/HLS 改写/头注入）、tvOS 模型/导航 60 项（7 项 opt-in 跳过）通过；tvOS 模拟器构建、安装、启动通过；代理在 tvOS 模拟器绑定 127.0.0.1 的测试通过。
- 未验证/限制：没有真实片源通过代理的 AVPlayer 实播，没有完整集或真机；代理整段读入内存，大 MP4 可能被 128 MiB 限制拒绝；AirPlay 接收端无法回连回环代理；媒体 Cookie/DRM 仍不支持；5s/15s 分阶段自动选择、JSON API/规则源/多订阅/网盘/BT 未实施。证据 `.local/artifacts/SRC-003-full/`，命令与失败边界见 WORK_LOG。

方案阶段“代理、匹配、目录、搜索会话与排序均未实现”的记录已由上方SRC-003两批实现部分覆盖；剩余缺项以上方第二批的未验证/限制为准。本机镜像连通性不代表模拟器/真机或用户网络；63条规则全量实播、完整集、真机与AirPlay边界仍待验证。


> GitHub归档（2026-11-03）：用户明确要求“提交 github”，本次授权将TV-DIRECT-001独立电视接入/全部在线源与EPISODE-ART-001分集图片修复，以及相关测试、工程和文档提交并推送至既有origin/main。下文“未提交/未推送”为实施批次当时事实，实际归档结果以Git记录为准；不升级真实账号、全源实播或真机验收。

<a id="history-current-state-f2c2031a--episode-art-001--分集剧照修复2026-11-03"></a>
## EPISODE-ART-001 · 分集剧照修复（2026-11-03）

状态 `implemented_unverified`（模拟器专项通过、真机待验）：修复独立TMDB实现遗漏公共对应表`tv/<id>`整部来源，按明确映射只请求相关季；保留`tv/<id>/season/<n>`限制，SP/OP/ED等不混用正片集号。映射暂未更新的新集仅在同季已知锚点编号差与日期差唯一且一致（日期差不超过1天）时补图，缺日期/多候选/无图保持占位；不按两个列表的位置配对。变更配置触发重新加载，旧线路/旧凭据异步结果不能发布，失败保留已有图。

《学生会也有洞！》BGM554779 / TMDB283938前5集：tvOS真实下载并解码5张横图、选集页实际显示通过。Core112项通过；tvOS模型/导航54项中47通过、7项opt-in跳过，真实剧照模型项已另行通过；2项详情浅色/减少效果/阅读弹窗返回UI通过。证据`.local/artifacts/EPISODE-ART-001/`（live-stills、regression日志/xcresult与verification截图），详见[WORK_LOG](handoff/WORK_LOG.md)。已更新模拟器，无实体机构建/安装、Git提交/push或系统网络变更；不据此升级所有番剧分集图或全部首版验收。

<a id="history-current-state-f2c2031a--tv-direct-001--当前独立电视实现2026-11-03"></a>
## TV-DIRECT-001 · 当前独立电视实现（2026-11-03）

状态 `implemented_unverified`：正常入口已迁至独立tvOS，无需启动Hub、数据库、配对网页或其他Doki客户端。用户最新要求为**保留指定订阅全部在线源，不因广告禁用**；此前“仅1～2源/内容安全阻断”的产品要求由ADR-048覆盖。当前快照63条规则全部保留并通过格式检查；不宣称63个站点均已实播。

- 已实现：原生Bangumi邮箱/密码/验证码登录与个人令牌导入；短期Cookie、Keychain、退出本机；直接读取追番/章节状态，收藏和手动已看按账号隔离排队、绝对状态写回及重试。真实账号登录/写回尚未验收，未改动用户收藏；退出不会撤销官网个人令牌。
- 已实现：TMDB直接搜索、唯一精确匹配/人工修正、明确季集映射剧照与失败保留；公开对应表优先。已使用自有本地凭据完成真实TV客户端TMDB搜索（12候选），不将候选数当图片全链路验收。
- 已实现：全量在线规则、三种搜索格式、受限JSONPath、线路/集号选择、稳定绑定、静态iframe/player配置解析、原生HLS/MP4、过期重新解析与切源；详情真实条目可进入选源。全部源可选择，浏览器挑战、任意媒体请求头及不支持的解析会明确失败。
- 已实现：单电视续播、主动回退检查点与旧会话隔离；资源改变从头播放。直接弹弹play签名、精确章节候选/人工修正、真实评论缓存、int64字符串ID和媒体时钟渲染，保留开关/密度/字号/透明度/偏移。正片集数不误匹配S/C特别篇；真实弹幕失败不阻塞视频，不替换成fixture。
- 凭据：仅将.env三个白名单API字段导入模拟器Keychain，成功后删除0600中转文件；未打印密钥、未打包整份.env。模拟器ad-hoc签名修复Keychain -34018，官方账号请求不向镜像/片源发凭据。未改系统代理、DNS或Surge。
- 已有局部证据：Core108、Playback4、Danmaku9测试通过；真实TV客户端弹弹play取得正确正片候选1项/评论2268条；米粒源《葬送的芙莉莲》BGM400602第1话在线HLS模拟器时间持续前进并加载真实弹幕。最终4项实网（真实详情选源入口、视频/弹幕、暂停恢复、90→30秒seek/较低检查点与服务读取）通过；模型53项中47通过/6项opt-in跳过，另3项UI回归通过。命令见工作记录，不把主机探针、合成协议或短时模拟器播放冒充真机完整集。
- 产物与记录：`.local/artifacts/TV-DIRECT-001/`、[WORK_LOG](handoff/WORK_LOG.md)的同任务条目；配置/启动见[INTEGRATIONS_SETUP](HISTORY.md#history-integrations-setup-fdd602ba)。未构建/安装实体机，无Git commit/push或公开部署。

下一步：由用户在原生界面完成真实Bangumi登录并明确允许测试的收藏/已看操作；逐源验证常看番剧，补完整集、倍速/切集、PiP/AirPlay与未来真机验收。跨设备秒数同步未实现，保留Server仅作历史研究。下文旧批次与旧Hub任务证据是历史，不再构成当前运行依赖。

<a id="history-current-state-f2c2031a--历史批次记录"></a>
## 历史批次记录

> Git归档更新（2026-11-03）：用户明确要求“提交到 github”，授权将本聊天INFRA-001～003的tvOS自动刷新、缓存/恢复、明确意图同步与必要Hub、返回键修复、测试及文档提交并推送至既有`origin/main`。下文“未提交/未推送”为各批次当时事实；实际提交及远端结果以Git记录为准，功能验收状态不因归档升级。

> 最新批次：2026-11-03 · INFRA-003（`implemented_unverified`）：按用户接受的izuko机制拆为独立热播1小时/推荐12小时/日历6小时/追番5分钟/详情1小时；冷启动轻量更新，回前台复用新鲜数据，前台按到期/退避/午夜唤醒，移除固定分钟扫描。新热播/推荐后台结果落盘并待下一安全入口发布，首批缺数据立即可用，来源/失败统计隔离。根返回键交还tvOS回系统主屏幕，侧栏/预览/详情/播放器先逐层返回，不再呼出侧栏。Core94、tvOS模型43通过（另4项opt-in跳过），9个不同UI场景通过，含系统后台状态和本地样片暂停/返回；命令、复跑及录屏见WORK_LOG。仅tvOS与Core；真机/真实账号/源/Hub实网边界不变，未提交/推送。本批覆盖INFRA-002的每次回前台强刷和返回键打开导航行为。


> 最新批次：2026-11-03 · INFRA-002（`implemented_unverified`）：按用户截图移除侧栏刷新本页/推荐换批，侧栏恢复账号与五目的地；同时移除详情/账号/设置的手动资料刷新和发现/日历/搜索整页重取按钮。启动或回前台主动更新，平时按新鲜度/跨天/联网自动处理，失败冷却重试保留原内容；已配对账号页自动等待网页登录。重入绕过页面和响应TTL，在途请求结束后仍执行一次；失败缓存不再被误当新鲜数据。真机/实播/账号写回验证范围不变，未提交/推送。证据与最终验证见WORK_LOG，本条覆盖INFRA-001的手动刷新方向。


> 最新批次：2026-11-03 · INFRA-001（`implemented_unverified`）：统一本页/前台/联网/跨天刷新、推荐换批、图片与公开资料磁盘有界缓存、文件快照迁移、搜索历史、原生缓存设置和无凭据设置备份；新增绑定隔离的收藏/手动已看持久队列、PG幂等/CAS/增量流与上游失败恢复。Core 89、Hub 97（1个实网用例未启用）、tvOS模型39通过（4个opt-in跳过）及6个UI场景通过；主机公开Bangumi强制实网读取另1项通过。详情/列表与新设置回归、限时录屏见WORK_LOG。真实账号写回、Hub真实上游、真实视频源、Apple TV真机和跨设备秒级续播/epoch未验收或未实现；完整SYNC-001不因此关闭。未提交/推送。


> Git归档更新（2026-11-03）：用户明确要求“提交到 github”，授权将当前DETAIL-004～007的tvOS实现、必要Hub人物接口、测试和文档一起提交并推送至既有`origin/main`。下文“未提交/未推送”保留各批次当时事实；提交及远端结果以Git记录为准，功能验证状态不因归档升级。

> 最新批次：2026-11-03 · DETAIL-007（`implemented_unverified`）：详情清晰封面移出第一section成为固定视口背景，与同图同构图高斯层连续交叉；450ms下翻/340ms返回从当前可见状态接续，柔边与首页/货架图片交接端点匹配。保留DETAIL-004～006选集、人物、左右资料评分及关闭清理；NAV-001容器不变。10个不同tvOS模拟器UI场景与5项导航测试最终通过，含真实轻音少女、图片连接失败、浅深色/减少效果及返回焦点；限时录屏与40ms采样见WORK_LOG。未验真机/真实播放，未提交/推送。

> 最新批次：2026-11-03 · DETAIL-006（`implemented_unverified`）：按三图纠正彻底移除详情封面的底缘遮罩、整幅压暗和随首屏状态切换的渐隐；底部改为左资料/操作与右紧凑评分，移除重复分数。全应用自绘纯关闭/完成/返回按钮清理，短简介面板适配高度，遥控器返回保留。10个不同tvOS模拟器UI场景最终通过，含真实公开资料、阅读/设置返回及本地样片暂停/退出；截图与限时录屏见WORK_LOG。本批覆盖DETAIL-005的详情遮罩和底部排版，未改Hub协议、未验真机/真实视频，未提交/推送。

> 最新批次：2026-11-03 · DETAIL-005（`implemented_unverified`）：按七图纠正重做单图封面交接、滚动磨砂衔接和首屏底缘，加入真实Bangumi评分分布，人物页左对齐并整合阅读入口，角色/制作整卡白底与放大焦点。仅tvOS UI；实网资料与模拟器回归见WORK_LOG，真机/实播仍未验收，未提交/推送。DETAIL-004的转场视觉及人物布局结论由本批覆盖。


> 最新批次：2026-11-02 · DETAIL-004（`implemented_unverified`）：封面从预览右上图扩展至完整详情，选集全量横排，紧凑人物卡及角色/声优/作品导航，首屏下移、五种本机追番状态，所有应用弹窗统一尺寸与操作样式。20 Hub专项、39 tvOS模型/导航、9个不同UI场景通过；模拟器实网人物往返通过，真机/Hub实网/实播未验；未提交/推送。详见WORK_LOG同任务记录。


> Git 归档更新（2026-11-02）：用户最新明确要求“提交到 github”，本次授权覆盖 DETAIL-001～003 的 tvOS 详情、必要 Hub、测试和文档，提交至既有 `origin/main`。下文“未提交/无授权”保留各批次当时事实；本次提交与远端结果以 Git 记录为准，功能状态不因归档升级。

> 最新批次：2026-11-02 · DETAIL-003（`implemented_unverified`）：人物完整适配、紧凑吐槽、系列/更多推荐；详情各栏最多12项，末卡右键长按进入全部网格并返回原卡。84 Core、27 Hub专项、30个tvOS模型/导航及8个不同UI场景最终通过，含真实系列/推荐/人物图片与只读吐槽。仅模拟器，真机/真实分集剧照/实播待验，未提交/推送。

> 最新批次：2026-11-02 · DETAIL-002（`implemented_unverified`）：按用户否定上一版后的新要求改为完整大封面首屏，底部标题/简介/标签，下键滚动到选集、角色声优、制作与只读Bangumi吐槽。真实《轻音少女》封面和吐槽全文/返回已通过模拟器，七个不同UI场景最终通过；真机与真实分集剧照仍待验收，未提交/推送。

> 最新批次：2026-11-02 · DETAIL-001（`implemented_unverified`）：详情改为精简首屏、四张完整 16:9 选集卡、原生阅读/更多面板与轻量整卡焦点动效；Hub 新增按明确季集映射取分集剧照和 w780 图片代理。模拟器含真实 Bangumi 详情/无片源反馈与录屏检查完成；本地未配置 TMDB 凭据，真实分集图、真机与实播未验；未提交/推送。

> 最新批次：2026-11-02 · DISC-007（`implemented_unverified`）：修复番剧横幅之间换图闪底色的回归。磨砂/清晰图改用持久原生图片表面，新图叠在当前画面上淡入，快速反向从正在显示的混合帧接续；仍保留默认↔番剧背景动画。tvOS模拟器4项UI与前后录屏对照通过，设备未验；未提交/推送。

> 更新：2026-11-02，DISC-004 缩小焦点、连续动画与完整目录分页已完成模拟器专项；今日首页与全部列表取消缺图过滤及12部上限（真实14部全展示，8部有双图增强）。DISC-003 今日放送新增双图补全/解码/方向门槛（真实14部保留8部），DISC-002 预览标题隐藏、货架贴底与末卡右键长按入口已完成模拟器专项；DISC-001 发现内容重编排完成实现与模拟器/直读验证（Hub 实网 TLS 重置，真机未验收）；HOME-011 紧凑侧栏并移除时间；HOME-010 统一横幅/左右换图与导航焦点修正；HOME-009 根据用户回复改为官网首页热播来源；HOME-008 首页截图纠正已完成模拟器回归；HOME-008～011 已获用户本次“提交到 github”授权，纳入 main 归档批次，具体提交与远端状态以 Git 记录为准。NAV-001 原生焦点/视口容器整体替换已完成模拟器阶段验收。此前 QA/FOCUS 修复已推送 `d5177b2`；NAV-001 按用户明确授权提交并归档到 GitHub，具体提交以 Git 记录为准。当前仅 tvOS + 必要 Hub，历史批次见 [WORK_LOG](handoff/WORK_LOG.md)。

> Git 归档：用户于2026-11-02明确要求“提交到 github”，授权将本聊天DISC-001～004发现页、必要Hub、测试及文档一起提交并推送到既有`origin/main`。历史批次中的“未提交/无授权”描述的是当时状态，当前提交及远端结果以Git记录为准；功能验收状态不因归档升级。

<a id="history-current-state-f2c2031a--1-当前结论"></a>
## 1. 当前结论

- DETAIL-007（`implemented_unverified`）：固定背景、同图高斯、首屏72%～100%柔化到12%清晰图不透明度，不用灰黑色scrim。双层准备成功才原子发布、失败保留成功图；减少动态效果直接到位，减少透明度实色底。NAV-001已有onViewport在视口开始移动时驱动视觉alpha，不增加滚动完成等待、页面送焦点或手动滚动。10项不同模拟器UI及5项公共导航测试最终通过，录屏检查覆盖快速反向/图片交接、真实封面进入内容及缺图。新增失败用例首轮启动参数重复，修正测试后通过；日志如实保留。文档、设计、ADR-042与验收已同步，证据`.local/artifacts/DETAIL-007/`。仅tvOS；真机性能/手感、完整VoiceOver与真实播放仍未验收，未提交/推送。下方DETAIL-002/005/006关于背景随section滚动的描述为历史，由本批替代。

- DETAIL-006（`implemented_unverified`）：详情首屏仅完整适配原封面，不再使用状态相关的透明遮罩/整幅压暗；文字投影与局部标签/按钮背景保证可读性。左侧资料收窄、标题与字号收紧，右侧评分图置上、分数人数置下并与资料对齐，操作上移34pt、留足底部88pt。清理阅读、选图、源/弹幕面板和设置页、自绘播放器的纯关闭按钮；确认保存/重试/重播/取消匹配保留，原生AVKit不改。10个不同UI场景通过，设置入口用例先前停留账号/菜单焦点的进入步骤已修正并复跑；实际失败与复跑记录见WORK_LOG。仅tvOS UI，证据`.local/artifacts/DETAIL-006/`，真机与真实视频未验收，未提交/推送。

- DETAIL-005（`implemented_unverified`）：最新七图纠正已实现单图软边封面进出、静止底部原图与下滚磨砂衔接、真实评分分布、左对齐人物资料/阅读入口、角色与制作整卡高对比焦点。七个不同模拟器UI场景最终通过，初始焦点测试误用动态查询的断言修正后复跑；滚动边缘按录屏发现问题再修正、专项复录。证据`.local/artifacts/DETAIL-005/`与WORK_LOG；仅tvOS UI，无新的Hub实网/真机/实播结论。DETAIL-004对应视觉不再作为当前验收结论；未提交/推送。

- DETAIL-003（`implemented_unverified`）：在完整封面首屏上整理六类详情货架。人物/公司图fit完整显示，修正无效large字段遮蔽中小图；真正缺图仍为简洁占位。吐槽缩为416×216pt、三行摘要/原生全文。新增明确动画前传续集系列和匿名Bangumi条目推荐；Hub只读推荐代理Zod/OpenAPI、固定10条窗口，原始offset/防环队列/来源revision隔离/失败保留。每栏预览最多12项，去掉独立全部/更多/加载按钮，统一发现页末卡持续右键圆环进全部原生网格，近尾续页、下键重试、返回原卡。84 Core、27 Hub专项/typecheck、29模型导航+1真实推荐协议通过；8个不同UI场景最终通过（先前实网用例误等未驻留的深层原生cell，改为先滚到目标栏再断言，未屏蔽数据失败）。实网1424系列显示本番/二季，推荐原始9项排除二季后8项；角色完整头脚、制作照片/真实缺图、紧凑吐槽与推荐海报均截图抽查。95秒硬超时录屏见`.local/artifacts/DETAIL-003/`，只证明对应模拟器动作。真机帧率/手感/完整VoiceOver、Hub实网出站、真实分集剧照与实播未新验收。仅tvOS + 必要Hub；未提交/推送。

- DETAIL-002（`implemented_unverified`）：覆盖DETAIL-001的紧凑四卡首屏，仅tvOS + 必要Hub。详情第一section占满视口，完整横图适配、底部Logo/评分年份/两行简介/最多六标签与有效操作，下方不露选集；下键以NAV-001原生容器滚到四卡选集，再到角色声优/制作/吐槽，上键回原行和完整封面。共享容器新增可选section背景与160pt视觉停位，封面/文字/操作共用位移、边缘渐隐接持续高斯层，不新增SwiftUI spacer/焦点等待或独立滚动器。匿名只读吐槽直读next.bgm.tv官方接口，Hub有对应Zod/OpenAPI代理；20条/页，按请求页宽推进raw offset、稳定ID去重、失败保留与原页重试、Hub/线路/revision隔离，支持靠近末端续页与更多/全文阅读/原条返回。没有发表/回复/点赞。81 Core、25 Hub目录/分集图/吐槽/OpenAPI与typecheck通过；36个不同tvOS模型/导航中33通过、3个opt-in实网模型跳过；7个不同UI场景最终通过，包含真实Bangumi条目1424的完整封面、角色/制作数据、匿名真实短评与全文/关闭恢复，最终停位另复跑四场景。动画限时录屏与截图分开检查，证据`.local/artifacts/DETAIL-002/`。直接curl访问next.bgm.tv的TLS握手失败，但模拟器既有Bangumi线路实际读取成功，不视为Hub实网通过。真实每话剧照仍缺本地Hub TMDB配置，真机手感/帧率/完整VoiceOver与真实番剧播放没有新结论。未提交/推送；见ADR-037。

- DETAIL-001（`implemented_unverified`）：仅 tvOS + 必要 Hub。精简 Logo/评分年份/两行简介/三标签，真实目录只保留追番和有内容的更多；删除重复选集/源/返回/已看按钮与技术提示。选集为 384×216 独立剧照、304pt 总高、四卡完整可见、32pt 间距，缺图固定几何大号集数，进度/已看按记录展示；原生容器提供 1.045 倍协调缩放、描边/阴影与可中断视口动画，长按/辅助功能菜单和阅读返回保留原集。简介/评分在原生面板，长文分有限长度段落。Hub 只按公开对应表明确的正篇整数映射取最多四季/1000章节，返回 Bangumi episode ID 与同 Hub 相对 still 路径；无凭据 `notConfigured`，缺映射不猜。客户端按 Hub/revision 隔离异步结果、失败保留成功图片，最多64条目图片元数据。78 Core 测试、23 Hub 目录/分集图/OpenAPI 测试与 typecheck、32 个不同 tvOS 模型/导航测试通过（另3个实网模型测试跳过）；6个不同UI场景最终通过，包括真实公开 Bangumi《轻音少女》详情/横幅/Logo/章节和无源弹窗后恢复原卡。55秒上限录屏及40ms间隔片段采样检查；浅色测试修正了冲突启动参数后复验，实网弹窗断言修正系统附加标点后复验。证据 `.local/artifacts/DETAIL-001/`，仅保留最新2个xcresult及单套可读截图，正常模拟器构建/覆盖安装启动。没有本地 TMDB token，因此真实分集剧照仍未取到，图卡图片验证使用明确 self-made fixture；特别篇/多季选择未增加，无新的真实视频源/账号/弹幕/Hub实网/真机手感、帧率或完整辅助功能结论。未提交/推送；见 ADR-036。

- DISC-007（`implemented_unverified`）：用户指出番剧之间横向封面切换“闪一下”。DISC-006依赖`.id`重建两层图片、同时出入场，实录中间帧露出页面底色；下一部横图元数据尚未就绪时Root还会把它当成显式退出。现将已解码UIImage交给DokiUI适配层的持久UIImageView，旧的可见混合画面快照保持不透明，新图0.35秒淡入并保留28pt方向位移；快速反向先取当前呈现再取消旧动画，completion有revision隔离且最多一张旧快照，元数据更新不重建图片表面。Root区分“未就绪”和“已确认缺横图/退出”，暂未就绪保留旧图，真正退出仍0.45秒淡回默认。4项tvOS UI通过（货架/轮播左右、快速反向、默认往返、减少动态效果/透明度及旧首页详情返回），前后各40秒上限录屏并采样比较，修复前可见RGB约0.867/0.881/0.912底色闪帧，修复后对应换图为连续中间值。文件移入UI Adapters后正常配置构建、覆盖安装/启动；证据`.local/artifacts/DISC-007/`。仅tvOS UI，不改Hub/领域/协议；无新的真实网络或Apple TV真机手感/帧率/完整辅助功能/播放验收，未提交/推送。


- DISC-006（`implemented_unverified`）：列数与TVContentWall同源计算（当前6列），新条目缓冲到至少两行再整行追加；失败保留旧列表/缓冲，重试失败页，最终不足行只在来源结束后发布。普通栏目不再拆日期续接，按同查询total与最多1000原始结果结束，移除末行加载动画。Subject.catalogFacts格式化实际评分人数/正数排名或在看人数，未知省略；预览忽略旧reason中的门槛区间/通用评价，并通过条目详情接口刷新元数据、5分钟复用；关于/追番状态文案与真实模式一致。默认和内容磨砂/清晰横幅保留持久图层并双向0.45秒淡化，图片准备成功才换入，取消旧任务，减少效果保留原回退；简介收窄至590pt、最多6行（有前作提示时5行），自然换行，海报停位不变。75 Core、18 Hub协议/OpenAPI与typecheck、34项tvOS模型/导航通过，前后12个不同UI场景通过；最终简介/真实数据/持久背景相关场景另复跑，一次模拟器截图服务超时后浅色减少效果单独复跑通过。真实搜索offset0/984/1000返回20/16/0，total1000；ARIA第三季条目接口实际2988评分/第20名，缓存读取可能与实时条目差一条，预览现会刷新而不伪造相同数字。最终动画以本地自造图片专项录屏逐帧核对（真实接口与真实UI事实另验，慢图场景不当作动画已验证）；正常模拟器覆盖安装/启动，证据`.local/artifacts/DISC-006/`。仅tvOS + 必要Hub，没有Hub实网新验收、Apple TV真机/完整辅助功能/播放新结论，未提交/推送。


- DISC-005（`implemented_unverified`）：普通推荐栏每行12部，先跨栏避重复再用本栏合格作品补齐，逐页补全至至少24候选或来源结束；今日放送完整保留且移除末卡“查看全部”。继续观看有足够真实记录时最多12部，续播元数据保留上限同步为12。其余查看全部先展示首页12部，保持当前栏目日期/主题/质量/系列/完结资格再续页，标题为当前栏目；搜索1000窗口按连续播出日期区间分割，安全原始ID推进游标，失败/离页保留内容与原游标。移除筛选、计数/提示、加载按钮，末行非聚焦动画与接近末两行自动续页。普通页面无已激活真实横图时使用原创蓝灰/青/粉/浅杏色64pt高斯背景；系统tint与紫色强调统一#FB7299，官网热播取8部，显示真实Bangumi在看人数。74 Core报告、18 Hub目录/OpenAPI测试与typecheck、32项tvOS模型/导航（含真实今日14部与本季12→24条）以及7个不同UI场景通过；真实Core七普通栏均12部，热门8部直读与模拟器人数/默认背景/详情返回分别验证。证据`.local/artifacts/DISC-005/`，正常配置模拟器覆盖安装启动。仅tvOS + 必要Hub；没有Hub实网新验收、Apple TV真机手感/完整辅助功能/播放结论，未提交/推送。详见ADR-033及[内容规范](HISTORY.md#history-discovery-content-bb964b89)。


- DISC-004（`implemented_unverified`）：按最新截图将共享原生海报焦点1.15→1.06倍、减轻描边/阴影；视口动画从当前presentation几何接续、减少反向跳动，分页追加不打断滚动，相同版本海报不重复重建；邻卡限量预热、清晰横幅等替换图片就绪后再切换。普通“查看全部”独立读取Bangumi公开动画目录，每页24条、末两行自动预取，排名后接日期/年份分区以绕开搜索1000条与全局offset9999上限；原始分页元数据与安全内容分开，失败保留旧列表/原游标，筛选和离页取消过期回复。今日首页与全部列表读取完整当天日历，不要求封面/评分，取消12部上限，覆盖DISC-003双图门槛；图片补全仍尽力进行。69 Core报告、16 Hub协议/OpenAPI与typecheck、25个不同tvOS模型及8个不同UI场景分别通过，另一次快速反向录屏专项通过；真实直读两页/深offset通过，模拟器真实目录加载到第三页并从详情返回原卡，完整今日首页与列表14条均展示，含1条无竖图，8条有双图增强。证据`.local/artifacts/DISC-004/`，正常配置覆盖安装/启动。仅tvOS + 必要Hub；未进行全库离线抓取、Hub实网新验收、Apple TV真机帧率/手感/完整辅助功能或播放验收，未提交/推送。

- DISC-003（`implemented_unverified`）：用户要求“每日放送”同时有真实竖/横封面。本批按发现页今日放送执行，先用完整Bangumi条目回补海报、现有公开映射/已配置Hub补横图，再通过既有图片线路实际下载解码并核验方向/尺寸；当时首页和该栏全部列表共用门槛（首页和全部列表现已由DISC-004取消该门槛）。旧快照未验证行不漏出，证明绑定URL、换图失效并持久保存；临时网络失败不清除同地址的成功记录，浏览时替换仍暂存。62 Core报告通过，21模型测试（含实网图片）及2个UI场景分别通过；真实当天14条中3条缺横图、1条缺竖图、另2条所谓海报实际是横图，最终8条入选。实际图片、列表/预览/长按返回、缓存与替换测试和截图见`.local/artifacts/DISC-003/`。正常配置模拟器已覆盖安装/启动；无真机、Hub实网或播放新验收，未提交/推送；栏目进一步重构仍为建议，没有擅自替换既有栏目。


- DISC-002（`implemented_unverified`）：按用户三色圈图修改发现页。预览时隐藏当前栏目标题，海报行延伸至底部安全区并按屏幕底边停位，留 34pt 的焦点外框净空与两行番名空间。移除“查看全部”整卡，最后一张海报旁显示小圆环；连续右键长按约 0.84 秒填满后进入，短按/松开取消、不能累计；填满后向右轻微放大淡出，取消时进度回退/箭头回弹，减少动态效果关闭额外移动。进入/返回记住末卡，菜单/换行/页面失活/后台使旧动作失效；末卡提供辅助功能“查看全部”操作。5 项原生导航/长按状态测试及 5 项 UI 场景整组通过，含标题隐藏/底部净空、短按取消/长按进入/返回、八栏与原生筛选、浅色减少效果和旧侧栏/详情回归；截图与限时录屏在 `.local/artifacts/DISC-002/`。仅 tvOS UI，未改 Hub/数据/播放；真机长按/触控板/完整 VoiceOver 未验收，未提交/推送。


- DISC-001（`implemented_unverified`）：按用户批准完成六固定栏目（本季值得追、今日放送、近期完结佳作、经典补番、动画电影、值得被看见）和两组周轮换专题，官网热播保留。DokiCore 统一完整季度、评分人数/贝叶斯可信度、正篇完结日期、动画系列与前作提示、跨栏去重和每日稳定排序。每栏最多十二部，过薄隐藏；“查看全部”网格与原生题材/年份/评分筛选、入选理由、真实本地继续观看和有限续播元数据快照已实现。浏览期间延后替换、断网/空响应保留旧内容。60 项 Core 报告通过，真实直读七栏单独通过；15 项 Hub 目录/OpenAPI 与类型检查通过；22 个不同模型/导航测试及 5 个 UI 场景通过（含八栏、浅色减少动态效果/透明度、真实目录与旧导航回归）。正常配置构建/覆盖安装启动、截图与限时录屏在 `.local/artifacts/DISC-001/`。Hub SafeFetcher 真实调用失败，本机 Node 匿名请求同样 `ECONNRESET`（TLS 前断开），不改网络/安全政策，不标为 Hub 实网通过。无 Apple TV 真机、真实账号、完整 VoiceOver/性能或实播验收；仅 tvOS + 必要 Hub，没有提交/推送授权。详见 [内容规则](HISTORY.md#history-discovery-content-bb964b89)、ADR-029 和 WORK_LOG。


- HOME-011（`implemented_unverified`）：用户指出导航过大并要求移除时间。侧栏宽420→360pt，高度从接近整屏改为内容计算的472pt；菜单行78→64pt、字29→25pt、图标24→22pt、选中条328×64pt。移除 TimelineView 和时间，头部仅头像/昵称。紧凑几何复测发现返回内容时根焦点目标可能被清空，公共祖先现分别持有内容/导航弱引用，关闭导航后仍保留活跃内容目标。四项 tvOS UI 专项最终通过（反复左键/左右轮播、账号菜单、浅色减少动态效果/透明度、日历切页返回原卡）；模拟器构建、正常配置启动、截图抽查与文档检查通过，证据 `.local/artifacts/HOME-011/`。未新增测试、未复跑全量 UI/真机/前后台专项；仅 tvOS，纳入本次用户授权的 GitHub 归档。

- HOME-010（`implemented_unverified`）：按用户最新四图将首页/货架预览统一为图一的完整横图尺寸与740pt清晰层；播放按钮左键前一部、右键后一部，保留焦点并加入方向位移，减少动态效果直接换图。导航头像/昵称仅一个持久绘制节点，面板尺寸动画与菜单可聚焦几何分离；侧栏复用原生 TVContentWall。每次展开有独立身份，关闭永久使旧容器失效；公共祖先优先活动菜单，根层统一菜单键，修复底部反复左键丢焦点/落“我的”和跨页恢复竞争。十项 tvOS 模拟器 UI 最终整组通过，最后两项重复左键/跨页生命周期专项也通过（含动画/减少动态效果重复左键、左右轮播、账号行/菜单、横向翻页/详情/日历返回、原生面板）。最新正常配置安装/启动、截图与限时录屏见 `.local/artifacts/HOME-010/`；无真机手感/帧率或完整辅助功能验收，未改 Hub/视频源/账号/弹幕；纳入本次用户授权的 GitHub 归档。

- HOME-009（`implemented_unverified`）：用户回复选择“Bangumi 首页正在热播”，覆盖 HOME-008 的近一年默认值。Hub 与 tvOS 直读统一使用 `next.bgm.tv/p1/trending/subjects?type=2`，保持官网顺序、过滤非动画/NSFW、去重取六部，v0 详情补全不会重排；Hub 缓存 15 分钟。旧 heat 榜单缓存不复用，刷新失败保留已有同来源热播。51 Core、11 Hub 目录与类型检查、1 项 tvOS 缓存来源迁移专项通过；真实匿名接口与直读结果六个 ID 一致，模拟器构建/正常配置安装启动和截图抽查通过。证据 `.local/artifacts/HOME-009/`。本批未重跑整套 UI、未验证 Hub 真实出站和 Apple TV 真机；上游 p1 标注为 Private API，结构变更可能导致保留旧榜单并显示刷新失败。纳入本次用户授权的 GitHub 归档。

- HOME-008（`implemented_unverified`）：按用户三张截图调整完整右上横图、持续整图磨砂、统一导航材质与连续尺寸动画；首页播放按钮左键停留、确认进入详情；修复货架预览退出后页点透明度未恢复和放大海报遮挡标题。本批最初默认近一年开播，后经用户回复由 HOME-009 改为官网首页热播来源。Logo 缓存即时读取/提前预热与最长 1.2 秒文字回退预算，封面失败最多三次加载。51 Core、10 Hub 目录、6 tvOS UI 回归通过；7 项目录专项含一次真实网络请求通过；tvOS 模拟器 build-for-testing、正常配置启动、截图及 55 秒上限录屏与导航专项补录抽查通过。证据 `.local/artifacts/HOME-008/`；纳入本次用户授权的 GitHub 归档，无真机手感/性能或弱网全路径保证，缺上游图片仍可显示占位，慢 Logo 超过预算仍会文字回退。未改视频源、账号或弹幕。

- NAV-001（`implemented_unverified`）：按用户要求重新核对 izuko 固定版本源码，独立实现统一 UIKit 内容容器与公共焦点祖先，替换发现、追番、日历、搜索、我的和详情的分散焦点/视口控制；移除旧 spacer、scrollTo、定时送焦点和并存隐藏页面。原生搜索/面板/AVKit 保留。17 项 tvOS 模型/导航测试、24 个不同 UI 场景最终通过（含真实目录场景；网络错误时保留缓存，不代表接口刷新全通）；涵盖三行、快速反向、横向翻页、菜单/详情返回、浅色减少动态效果、原生面板与 AVKit 暂停/恢复/退出。模拟器与未签名设备目标构建通过，59.72 秒限时录屏与截图已抽查，最新版本正常配置覆盖安装并启动。详见 [迁移说明](HISTORY.md#history-native-wall-migration-aec56666)。无真机或 Android 逐帧对照，不扩大真实源/账号验收。

- 2026-11-01 · FOCUS-002（`implemented_unverified`）：用户现场指出发现页焦点消失、一次上下跳两行，旧 QA-003 的单行推荐 fixture 没覆盖该路径。三行普通模式在旧代码实测越过中间行，展开模式无按钮持焦点。已将上下命令移到原卡片处理，避免读系统移动后的焦点再跳一次；普通首行回横幅也显式完成无动画轨道时的恢复。新增 dense 自造数据和真实目录专项：3 离线 + 1 live 共 4 项零失败，旧动画/上下 2 项通过；模拟器/设备目标编译通过。截图 `verified-review/`、日志与限时录屏在 `.local/artifacts/FOCUS-002/`；仍不代表真机或其他页面全部无缺陷，已推送 `d5177b2`。

- 2026-11-01 · QA-003（`implemented_unverified`）：继续审查 tvOS 页面/模型、播放器、DokiCore、Hub 与 ECH。修复筛选/日期返回错误控件、导航容器 90pt 跳动、滚动头像/搜索标题遮挡、旧恢复任务抢焦点、遥控器播放/暂停失效、搜索跨关键词分页/空页循环、章节目标保持、观看意图与续播、演示重置误删真实进度、源启停一致性、健康检查误报、上游 401 误删电视配对、解绑期间旧收藏响应、稀疏元数据覆盖和过期焦点/转场任务。Core 50 / Playback 4 / Danmaku 9 / Hub 73 / Go race 测试、13 项 tvOS 模型测试、28 项不同离线 UI 场景及 2 项真实网络 UI 场景已通过；模拟器与未签名设备目标构建通过。fixture 与真实网络 UI 测试配置均独立保存。仍无真机、真实账号、大陆裸网、可用真实视频源或完整播放验收；已推送 `d5177b2`。证据 `.local/artifacts/QA-003/`，失败与复跑细节见 WORK_LOG。

- 2026-11-01 · QA-002（缺陷审查 `implemented_unverified`）：对 tvOS 客户端、DokiCore/DokiUI、Hub 与 Go ECH 做了构建/测试/静态审查，修复了会影响真实浏览、播放续播和服务端长期运行的一批缺陷。DokiCore 47 项、Playback 4 项、Danmaku 9 项、Hub 69 项（含 PG 集成）与 Go ECH 测试通过；tvOS 模拟器构建通过；离线 UI 4 项、播放器 1 项和真实网络目录/ECH 2 项通过。修复未在 Apple TV 真机、真实 Bangumi 账号、大陆裸网或真实视频源上验收；修复已推送 `d5177b2`。证据在 `.local/artifacts/QA-002/`。


- 2026-11-01 · FOCUS-001（焦点/视口/操作 `implemented_unverified`）：针对“仍有一堆 bug”集中审查遥控器焦点运动、侧栏、页面切换、详情返回、滚动视口和操作逻辑。初始焦点从头像改为“立即播放”；隐藏的搜索页不再保留键盘/焦点；侧栏下移可进入“我的”、账号行下移可到搜索；菜单关闭、详情返回、切页后恢复各页记忆焦点；播放结束/失败把焦点放到可见按钮；Library/Calendar/Search/Detail 允许焦点放大溢出；货架预览背景遮罩连续变化。16 项焦点+旧回归、最新 5 项端点烟测和 2 项真实网络回归通过；真机/辅助功能仍未验收，修复已推送 `d5177b2`。证据在 `.local/artifacts/FOCUS-001/`。

- 2026-11-01 · APP-002（模拟器安装 `verified`）：当时基线 `b3d30ac` 经 Xcode 27.2 / tvOS Simulator 27.2 SDK 构建通过，覆盖安装并启动于既有 Apple TV 4K（第三代、1080p）/ tvOS 27.0 模拟器；Device Hub 已打开，首页横幅、Logo 与文字已显示，首张截图中的货架海报仍为加载占位。保留应用数据，未传 fixture/测试启动参数；只证明本次构建、安装与启动，不扩大 UI、账号、真机或实播验收。证据在 `.local/artifacts/APP-002/`，命令见 WORK_LOG。

- 按用户最新截图与圈图纠正：**移除顶部标签，左上角头像展开通透大圆角磨砂侧栏、白色胶囊选中条；移除全部自定义 Liquid Glass，改为平面操作控件**。保留系统焦点、NavigationStack、搜索和 AVKit，发现/详情分开高斯背景与右上清晰封面。
- 发现页保留独立 Bangumi 首页热播轮播（最多八部、8 秒自动/右键手动切换），首页保留“立即播放”按钮与居中页点，正文由 DISC-001 六固定栏目和两组专题接替旧季度拆行；有真实本地续播记录时额外显示继续观看。热门按官网 p1 trending 顺序，经 `/v1/popular` 或无 Hub 官方直读，与评分推荐分开；轮播/菜单/详情的暂停与焦点恢复见本轮证据。全宽横幅、真实标题 Logo、竖版海报货架；详情展示真实收藏人数、评分分布、简介、章节和角色/制作人员。货架 Hero 触发/换卡/返回与无压黑分轨时序先对齐 izuko，SwiftUI 实现独立编写。
- Bangumi 公开资料正常读取，无需密钥。公开 bangumi-tmdb-map 已接入，匹配到的 TMDB 横幅和 Logo **无需 token**，实际 TV 浅深色画面均已显示。缺记录时可选配置 TMDB token 搜索修正；不拿竖图冒充横幅。
- 无 Hub 的公开 Bangumi 读取新增线路层：官方优先，连接失败/5xx/API 返回网页时依次尝试 ECH、自建与镜像 `bangumi.lat`；匿名请求才允许走镜像，带 `Authorization` 的请求仍只走官方/自建。3 秒探测（NET-002 从 6 秒缩短）、30 分钟粘性、4xx 不换线；封面按当前线路映射并在官方/镜像间抢跑。设置页可切自动/官方/仅 ECH/镜像/自建；仅 ECH 失败不降级，Hub 模式未改。
- NET-003 已接入 Go 标准库 TLS 1.3 ECH：配置引导/刷新、服务器 retry config 恢复、公开 IP 清单后台刷新、取消和总期限；ECH 生效时 Bangumi 图片同线路，应用初始化先安装图片路由。主机详情/图片/搜索与模拟器严格模式均确认 ECHAccepted。tvOS 设备目标编译通过；真机运行及大陆裸网未验收。构建新增 Go 1.27+，许可证已随 App 打包。
- 已实现 Hub 浏览器邮箱/密码/验证码登录、自动创建个人令牌、AES-GCM 加密保存；不需要 OAuth 应用密钥，不保存密码或 Cookie。验证码已从官网实际取回；完整登录/账号追番读取尚无真实账号验收。
- 已实现 owner 浏览器登记、TV 六位码批准、一次性领取设备 token、Keychain 保存和账号追番只读导入。DB 并发测试通过；TV 已验证真实 Hub 配对码展示。INFRA-001已新增明确收藏/手动已看写回代码与持久恢复，真实账号未验；完整播放同步、远端令牌撤销或设备管理界面仍未完成。
- 弹弹play已按2026-11-03用户要求恢复接入计划，尚无Doki凭据审核/真实接口验收证据；自造弹幕仅开发fixture，不冒充真实数据。
- 当前没有产品可用视频源。既有 yinghua 技术验证流含赌博广告，继续禁用；本轮未启用新源或扩张实播结论。

详见[INFRA-001实现说明](HISTORY.md#history-refresh-cache-sync-9e35544f)，当前实现与旧批次“仅本机”描述冲突时以此批为准；验证范围不会因代码新增而升级。

<a id="history-current-state-f2c2031a--2-任务状态"></a>
## 2. 任务状态

| 任务 | 状态 | 证据 / 剩余条件 |
|---|---|---|
| DOC-001 | verified | 当前批次文档与配置说明通过结构检查 |
| ENV-001 | implemented_unverified | 本机工具/模拟器；缺 TV 真机、签名与 LAN 部署 |
| APP-001 | verified | 单 tvOS XcodeGen 工程构建、安装与模拟器启动 |
| DISC-004 | implemented_unverified | 1.06倍焦点、连续动效、公开动画目录连续分页、今日完整列表含缺图；Core/Hub回放/真实直读/模拟器通过，无真机或Hub实网新验收。 |
| DISC-001 | implemented_unverified | 八栏、质量/系列/完结规则、栏目列表/原生筛选与快照已实现；Core/Hub 回放/模拟器及直读真实接口通过，Hub 本机 TLS 重置，真机另验收。 |
| NAV-001 | implemented_unverified | 六页统一原生容器；17 模型/导航与 24 个不同 UI 场景最终通过，模拟器/设备编译、限时录屏与正常配置启动通过；按用户授权归档，真机另验收。 |
| UI-001 | implemented_unverified | 真实高斯背景、连续展开/收起、上下行焦点与整卡焦点已实现（DISC-004将1.15改为1.06倍）；模拟器专项证据见 REWORK-007与DISC-004；缺真机完整辅助功能/性能验收 |
| HUB-001 | verified | 本地 API、迁移、Worker、PG 测试；不是部署验收 |
| AUTH-001 | implemented_unverified | 电视原生验证码登录/令牌导入、短期Cookie与Keychain已实现；合成协议/安全存储通过；真实账号登录与远程撤销待验 |
| SYNC-001 | in_progress | 直接Bangumi收藏/已看队列、账号隔离、远端章节状态和单电视进度已实现；真实写回/失效恢复待验，跨设备秒数同步未实现 |
| META-001 | implemented_unverified | 直接Bangumi及公开图表；自有TMDB真实TV搜索12候选已通过；明确季集剧照与人工修正已实现，真实账号追番/全部图片待验 |
| NET-001 | implemented_unverified | 电视端公开 Bangumi 线路回落、图床映射和图片抢跑已实现；DokiCore 25 项测试与模拟器强制镜像/自动诊断画面通过。未在真机/大陆网络验收，未接远端镜像清单，Hub 端线路层未做。 |
| NET-002 | implemented_unverified | 3 秒探测、自动模式图片备用修复、TMDB 双图床、映射表多入口与过期缓存先用；31 项离线/32 项显式真实网络测试与 tvOS 构建通过。真机/大陆裸网、ECH、Hub 路由仍未验收。 |
| NET-003 | implemented_unverified | tvOS ECH 与严格模式、配置/地址刷新、取消/凭据隔离、图片同线路已实现；39 项 Core 测试、8 项 Go race/显式网络测试、2 项模拟器回归及模拟器/设备目标构建通过。真机/大陆裸网、Hub 出站仍未验收。 |
| QA-002 | implemented_unverified | 全量缺陷审查与修复；47 Core / 4 Playback / 9 Danmaku / 69 Hub / Go 测试、模拟器构建、5 项离线/播放器 UI 与 2 项真实网络回归通过。真机、真实账号、大陆裸网和实播仍未验收；已推送 `d5177b2`。 |
| FOCUS-001 | implemented_unverified | 焦点/侧栏/视口/操作逻辑审查与修复；16 项焦点+旧回归、最新 5 项端点烟测、2 项真实网络回归和 tvOS 构建通过。真机辅助功能/性能、真实账号和大陆裸网仍未验收；已推送 `d5177b2`。 |
| QA-003 | implemented_unverified | 继续全流程审查与修复；50 Core / 73 Hub / 13 tvOS 模型 / 28 不同离线 UI / 2 真实网络 UI 场景、包测试/Go race 和模拟器/设备目标构建通过。未验收真机、真实账号或完整实播；已推送 `d5177b2`。 |
| FOCUS-002 | implemented_unverified | 现场发现页三行连跳/丢焦点专项修复；旧代码 2 项失败复现，修复后 3 离线 + 1 live 通过，另 2 旧货架回归通过；无真机验收，已推送 `d5177b2`。 |
| SRC-001 / PLAY-001 | implemented_unverified | 63条全量在线规则/三种搜索格式通过；单源真实HLS及弹幕模拟器短时通过，全部源/完整集/真机待验；广告不再禁用源 |
| SRC-002 | implemented_unverified | 全部订阅源已列出与适配；第二个独立源真实播放仍待验证 |
| DAN-001 | implemented_unverified | 直接签名、302隔离、int64解析和缓存已实现；真实TV匹配/2268评论通过，完整配额与恢复待验 |
| DAN-002 | implemented_unverified | 真实媒体时钟渲染、显示设置/偏移和清理已接入；模拟器视频/弹幕通过，完整操作与真机待验 |
| DAN-003 | implemented_unverified | 真实源正确正片章节与真实弹幕已联动，解除旧凭据/广告阻断；完整集及倍速/切集/真机待验 |
| OPS-001 / QA-001 | not_started | 无公开部署、备份恢复、真机综合验收 |

<a id="history-current-state-f2c2031a--3-已修复与边界"></a>
## 3. 已修复与边界

- FOCUS-001 修复：启动默认焦点改为“立即播放”；五个常驻 tab 中隐藏的 Library/Search/Profile 不再在 onAppear 抢焦点，隐藏 Search 不保留 searchable 键盘；搜索页只在当前 tab 安装搜索框，进入时键盘随焦点出现。
- FOCUS-001 修复：侧栏不再用容器级 onMoveCommand 在下移时提前关闭（此前从“日历”下移到“我的”会直接关栏，账号行下移也会关栏）；改为每个菜单项在自身焦点上处理右/下边缘。账号行下移现在到“搜索”，Profile 行下移或任意行右移关闭。
- FOCUS-001 修复：Library 筛选选择不再把焦点抢到结果网格；Calendar/Search 在卡片获得焦点时记录，而不是只在进入详情时记录；Library/Calendar/Search/Profile/Discover 的详情返回与菜单关闭焦点恢复都会等布局稳定，并在菜单打开或路径未清空时放弃旧任务。
- FOCUS-001 修复：播放器 ended/failed 时禁用隐藏 chrome 并隐藏系统播放控件，把焦点交给“重新播放/重试”；关闭播放器后焦点回到播放胶囊；DokiControlButton 不再叠系统焦点底板；头像/账号行有可见焦点描边；详情/库/日历/搜索/剧集网格禁用滚动裁剪以显示 1.15 倍焦点卡；货架预览的右上清晰区高度随进度插值，避免跳变。
- FOCUS-001 修复：详情页恢复“匹配弹幕”和章节确认的焦点入口；Search“载入更多”在加载中保持可见并防重复触发；自建 Bangumi 线路“应用”先校验域名根，非法输入不再静默回落官方。
- QA-002 修复：播放器不再在初始 seek 前把续播位置写回 0；准备 15 秒/首帧 8 秒会失败并可重试，重试从当前已知位置续播；旧 prepare/seek 回调不能改写新会话；AirPlay 外部播放隐藏自绘弹幕；Reduce Motion 下不绘制滚动弹幕并显示提示；Reduce Transparency 加深播放器遮罩。详情页章节确认和右键菜单重新提供“匹配弹幕”；播放器设置到匹配面板改用 onDismiss，不再依赖 320ms 时序。
- QA-002 修复：无 Hub 路由中粘性成功的线路获得完整请求超时；官方 5xx/3xx/HTML 进入冷却，4xx 清除冷却；非 retryable 请求不跨线路重放。中文日期恢复“9月21日/星期一”；`24:00` 归入次日；Bangumi 日期按 12:00 UTC 解析以避免设备时区偏一天；重复 episode 的进度合并保留较新样本。
- QA-002 修复：fixtures 的“今日放送”改用本地库，搜索不再常驻“上一次结果”提示；空首页响应不清空目录；账号收藏 ID 随快照保存，离线或 Hub 暂时不可达时保留同源缓存；真实源预解析在离开页面时取消，过期 relay 地址不再播放；`--demo-route player` 改为首帧后呈现。应用新增分层 tvOS App Icon / Top Shelf 图标。
- QA-002 Hub 修复：OpenAPI 测试补上 `/v1/popular`；配对缺凭据返回 401；relay 子资源签名不超过会话到期，HLS 更多 URI 标签走 relay，416/304 透传；worker 不再因过期重排越过 `max_attempts`，状态写入按 worker 隔离并定期清理 stale；`HUB_BASE_URL` 拒绝非根路径；IPv6 兼容/NAT64/6to4/Teredo 字面量被出站策略阻止；pg 空闲连接错误有监听器；恢复 owner 撤销活动设备，解绑删除本地 profile 快照；迁移按数值版本排序。
- 根层保留五个独立 NavigationStack，去掉 TabView 顶部栏。头像上/左边缘呼出，侧栏右侧离开/下方离开收起；菜单内上下用于选择，菜单打开时内容禁用焦点。普通卡片保留竖版比例。
- 自定义控件无 `glassEffect`、glass 按钮或玻璃容器；导航用透色系统 Material 和克制烟色遮罩维持文字对比，减少透明度时蓝灰实色。系统 AVKit/输入/面板保持原生。
- 热门请求独立失败/缓存，旧快照兼容，失败不清空旧目录；热门图片预热后再一起切换标题与背景，过期任务不得覆盖手动预览。导航/详情/播放/后台/横幅滚离时暂停；减少动态效果与 VoiceOver 时不自动轮播。
- 首页海报首次选择进入屏幕上方固定 Hero，聚焦行停在简介下方，上方行及卡片番名淡出；Hero 内方向换卡直接更新预览，再确认进入详情，详情返回仍在 Hero，菜单键再收起。首页/货架统一真实 Logo/文字回退，普通海报下方只有番名。
- 章节选择先打开操作确认，不再直接改变已看状态；手动标记才修改本机状态。切换手动横幅时清除旧标题 Logo，避免错误搭配。
- 保留已显示图片和目录直到替换成功；Hub 断连不清空缓存。没有清理观看记录或扩大缓存操作范围。
- 账号网页同源/CSRF/一次性登记 nonce，登录响应不跟随跨域重定向；个人令牌只发固定官方 API。设备和浏览器会话只存哈希，数据库令牌密文带独立随机 nonce；旧登录完成不能覆盖显式解除绑定。
- 网页“解除本机绑定”只删 Hub 凭据，不声称已撤销 Bangumi 上游令牌。个人令牌申请 365 天，不把申请值当作官网实际到期证明；失效后需重新登录。OAuth 回调、refresh token 流程仍未实现。
- INFRA-001新增明确收藏/已看同步及账号绑定隔离，但不等于完整同步；真实账号、旧授权已接受但失败的写回恢复、秒级续播仍待专项完善。当前不可宣称多账号完整支持。
- 无 Hub 的 Bangumi 公开读取只走匿名线路：镜像不接收 `Authorization`，官方/自建才可带凭证；图片同时向官方与镜像发起、先成功者赢，失败保留旧图。`bangumi.lat` 是第三方反代，速度和可用性会波动；不能把它当成官方 SLA 或账号通道。

<a id="history-current-state-f2c2031a--4-本机环境与证据"></a>
## 4. 本机环境与证据

<a id="history-current-state-f2c2031a--focus-002当前批次implemented_unverified"></a>
### FOCUS-002（当前批次，implemented_unverified）

2026-11-01 15:30 起，北京时间；Xcode 27.2 / tvOS Simulator 27.2 SDK，既有 Apple TV 4K（第三代、1080p）/ tvOS 27.0。仅 tvOS 发现页、DEBUG 多行 fixture、UI 测试与交接；无 Hub/源/依赖/数据库变动。依据用户当前画面，不用旧 fixture 的通过代替真实多行行为。

- `three-row-reproduction.log`：两项均失败。普通模式期望 `season-demo-subject-10`，实际 `today-demo-subject-01`；展开模式实际聚焦按钮为 `[]`。
- `live-and-dense-regression.log`：4 tests / 0 failures、TEST SUCCEEDED；连续三行上下循环保持原列、展开预览保持焦点、未展开首行 Up 回横幅并再次 Down、真实目录三行逐次移动。`three-row-regression.log` 的旧动画/两行 2 项也通过，但其真实测试的初始索引查询失败，不能把中间整轮写成通过。
- 模拟器与 `generic/platform=tvOS` 未签名构建通过；实际命令、失败说明、图片与录屏见 WORK_LOG 和 `.local/artifacts/FOCUS-002/`。没有新增任何正常浏览数据或启用播放源，DEBUG dense 只复用自造库。


<a id="history-current-state-f2c2031a--qa-003上一批implemented_unverified"></a>
### QA-003（上一批，implemented_unverified）

2026-11-01，北京时间；Mac 开发主机，Xcode 27.2（27B52）/ tvOS Simulator 27.2 SDK；既有 Apple TV 4K（第三代、1080p）/ tvOS 27.0 模拟器 `A3FD875C-F0DC-4BCE-880D-C4F6680D3C97`。沿用原网络/代理和本机测试数据库；没有真实账号登录、启用视频源、签名安装真机或部署。起始 HEAD `0f50e46`，保留 QA-002/FOCUS-001 未提交工作树。

- 搜索：跨词加载更多先从 offset 0 替换；清空关键词重置 offset/total/已完成词；空页终止分页。稀疏条目按字段合并，缺少评分/集数/日期/封面/统计时保留成功资料，有新字段则更新。
- 操作/焦点：章节面板使用独立选中 ID；恢复焦点检查当前 tab/path/menu；菜单展开/离开 Discover 取消待执行详情转场。来源选择自动启用该源，全部关闭后不伪造当前源，重新启用恢复有效选择。
- 进度/数据：手动已看/未看参与下一集和继续观看；正常看完仍继续后续章节；重置 demo 进度保留 real-preview 与 Bangumi 标记。手动标记使用传入的 UserDefaults。fixture suite 为 `com.doki.tv.fixtures.v1`；`DOKI_UI_TESTING=1` 的非 fixture suite 为 `com.doki.tv.ui-tests.v1`；不迁移/清除正常存储。
- 账号/Hub：健康响应必须包含 `status: ok` / `hubVersion`；非法根地址先拒绝。Bangumi 过期保留设备 token；未知上游 401 不触发设备解绑；已有配对不循环生成新码。Hub 慢 body 读完后复验 credential revision，变化/无绑定返回 `409 ACCOUNT_CHANGED`。补齐带 `_` / `-` 的 TMDB 图片名，provider 节流尊重预先取消并移除完成后的取消监听器。
- 播放：新增真实本地样片暂停/继续断言，抓到 Play/Pause 无效；根视图用公开命令转给同一 AVPlayer，复跑通过。重播 seek 失败/关闭后退出旧任务，避免已停止播放器回到 playing。
- 验证：Core 50（真实网络 opt-in 默认跳过）/ Playback 4 / Danmaku 9 / Hub 73（含 PG）/ Go race 通过；13 模型测试通过。`tvos-regression.log` 20 离线 Catalog 场景通过（另外 7 live 跳过）；`final-regression.log` 的 3 个 Smoke 与 2 个 live 场景通过，但新 native pause 测试失败，不能将该整轮称为通过；修复后 `playback-regression.log` 13 模型 + 5 UI 零失败。合并不同场景为 24 离线 UI + 2 live UI 通过，不把重复运行相加。
- 证据：`.local/artifacts/QA-003/` 内保留日志、最新两个 xcresult；`navigation-regression.mp4`（120s）/ `playback-controls.mp4`（90s）均由 `scripts/tv-record.sh` 限时生成。`selection/` 有选中第 2 话的面板截图；`player-diagnostic/` 为暂停失败的原始诊断，后续成功截图在 playback 的 xcresult 中。
- 用户追加“所有页面的操作逻辑视角焦点都有问题，动画也是”后，新增 4 项逐页交互测试。控件记忆两项先失败后修复；`interaction-regression` 9 项通过。最新 `viewport-regression` 13 模型 + 8 UI 全部通过：五根页各走 7 步检查屏幕内焦点、筛选/日期、下方设置行的视口和返回、搜索原生输入、切页与原生播放控制。截图复查确认 Search 不再有头像下重叠的标题、Profile 滚动内容不再被头像遮住。头像焦点并入材质边框，避免内外两套不同圆角白框。不同离线 UI 场景增至 28 项，真实网络仍为单独 2 项。记录和图片在 `header-review/`，最新动画录屏 `header-viewport.mp4`（限时 180s）。
- 收尾：`navigation-controls` 2 项通过，最新模拟器与设备目标均编译通过。Device Hub 普通启动（无测试参数）已显示真实横幅/Logo 与竖版货架。文档与 diff 检查通过；按脚本保留 `viewport-regression.xcresult` / `navigation-controls.xcresult` 两个结果，产物预算复查 2511 MB / 3072 MB。
- 未验收：真机遥控器/辅助功能/性能/PiP/AirPlay、真实账号、可用真实视频源完整播放、大陆裸网及 Hub LAN/生产恢复。既有 DNS pinning 与长 job lease heartbeat 缺口继续留在 OPS-001；不把本轮审查称为“全软件无 bug”。


<a id="history-current-state-f2c2031a--focus-001上一批implemented_unverified"></a>
### FOCUS-001（上一批，implemented_unverified）

2026-11-01 13:37–14:20（北京时间），同一 Mac 开发主机、Xcode 27.2 / tvOS Simulator 27.2 SDK、Apple TV 4K（第三代、1080p）模拟器 `A3FD875C-F0DC-4BCE-880D-C4F6680D3C97` / tvOS 27.0。用户第二轮反馈“仍有一堆 bug，重点检查焦点运动、视角和操作逻辑”；仅改 tvOS/DokiUI 与 UI 测试、文档，无 Hub/API/迁移/依赖/播放源变更。

- 构建：最终 `xcodebuild ... DokiTV build` `BUILD SUCCEEDED`，只有 AppIntents 元数据跳过警告。
- 全量焦点/旧回归：`focus-all-final` 16 项通过，包含初始焦点、侧栏切换、账号下移/右移、筛选焦点、搜索字段、搜索/日历/库/Profile/详情返回、播放结束/关闭、货架展开/上下行/旧导航。另 `offline-after-focus` 四项旧 UI 回归通过。
- 最新端点烟测：`focus-final2` 5 项通过（初始焦点、菜单切 tab、头像/侧栏可达、账号下移/右移、播放失败焦点）；此前 `focus-avatar` 单独复测通过。`focus-smoke-latest` 5 项通过。
- 真实网络：`live-focus` 两项通过，真实 Bangumi 目录进入详情并返回、严格 ECH 诊断/首页可用；未改网络层。
- 失败记录：`focus-latest` 中 `testAvatarOrSidebarReachableFromHero` 因测试先查询已不存在的 avatar 而失败；实际左边缘已打开侧栏。测试改为先判断 sidebar/avatar 存在再断言，复跑通过，不是产品失败。更早一次菜单测试因固定焦点查询时序误按 Down 关闭菜单，改为固定步数与当前 tab 焦点断言后通过。
- 未验收：Apple TV 真机遥控器/辅助功能/帧率、真实账号、播放 HLS 实播、AirPlay/PiP、Hub LAN；截图/UI 测试只证明模拟器对应场景。

<a id="history-current-state-f2c2031a--qa-002上一批implemented_unverified"></a>
### QA-002（上一批，implemented_unverified）


2026-11-01 12:16–13:16（北京时间），Mac 开发主机，Xcode 27.2（27B52）/ tvOS Simulator 27.2 SDK；Apple TV 4K（第三代、1080p）模拟器 `A3FD875C-F0DC-4BCE-880D-C4F6680D3C97` / tvOS 27.0。系统 HTTP/HTTPS 6152 代理沿用，未改 Hub/代理/数据库；没有 app 数据或凭据写入生产。仅涉及 tvOS/DokiCore/DokiUI、Hub/Server、Go ECH 测试和文档；未新增视频源、依赖版本或平台。

- 测试：`swift test --package-path Packages/DokiCore` 47 tests / 7 suites；Playback 4 / Danmaku 9；`cd Server && TEST_DATABASE_URL=... pnpm typecheck && pnpm test` 69 tests（含 PG 集成）；`go -C Native/ECH test ./...` 通过；`python3 scripts/check-docs.py` PASS。
- 构建：最终 `xcodebuild ... DokiTV build` `BUILD SUCCEEDED`；新增 tvOS 分层 App Icon/Top Shelf brandassets，`actool` 无图标错误；新建模拟器与重启后的 1080p 模拟器 Home 均显示 D 图标。
- UI：`CatalogUITests` 离线四项通过；新增 `testDemoPlayerOpensAndReturns` 通过（真实打开本地样片，截图 05:18/24:00，退出后本机进度由 312s 增至约 319s，未在 prepare 阶段写回 0）；`testLiveCatalogDetailAndReturn` 与 `testStrictECHCatalogAndDiagnostics`（`DOKI_LIVE_UI=1`）通过：真实 Bangumi 目录进入详情并返回，严格 ECH 诊断/首页可用。播放器与离线证据 `.local/artifacts/QA-002/ui-final-qa.xcresult`，真实网络 `.local/artifacts/QA-002/ui-live-final.xcresult`，构建日志 `build-qa3.log`。
- 模拟器手工画面：fixtures 首页、fixture 搜索结果（无“上一次结果”提示）、`--demo-route player` 延迟呈现的播放器、最终 App Icon 在 Home 的截图。均只证明对应模拟器状态。
- 未验收：真机安装/签名、真实 Bangumi 账号配对与收藏导入、大陆裸网/ECH 真机、可接受视频源完整播放、AirPlay/PiP、VoiceOver 全流程；未 commit/push，未部署。

<a id="history-current-state-f2c2031a--net-003上一批implemented_unverified"></a>
### NET-003（上一批，implemented_unverified）

2026-11-01，用户授权“都补”，接续 NET-002 未提交工作树。仅 tvOS + 本机必要构建/验证；没有 Hub/API/账号/播放源、数据库或系统代理改动。批次结束时用户要求提交到 GitHub，已推送 `299c361` 到既有 origin/main。

- `Native/ECH`：Go 1.27 标准库 crypto/tls 的 ECH 经 C ABI 接 Swift 平台适配器；无外部 Go 模块、私有 Apple API 或证书跳过。只请求固定官方 Bangumi HTTPS host 的公开读取/搜索，拒绝重定向、Cookie 与代理认证头，只有 ECHAccepted 才发送 HTTP。TMDB 保持 NET-002 双图床；账号仍走 Hub。
- 三个固定 HTTPS DoH 配置入口并发合并引导（3s），配置缓存 2h、失败退避 60s；TLS 已验证的 retry config 可重试一次。内置 Cloudflare 公网 IP，并每天后台刷新地址清单、过滤私网/保留网段，失败保留旧表。原生连接不使用 HTTP 代理，沿用底层 OS/VPN IP 路由，不修改主机设置；不声称绕过 TUN。
- 自动顺序官方 → ECH → 自建 → 匿名镜像，原 3s 前置探测/18s 最终期限与 30min 粘性保留。新增“仅 ECH”，无普通/镜像回落；官方、镜像、自建模式保留既有显式含义。ECH 活跃时封面也用同传输，图片路由在创建 View 前安装。设置更新有 generation，旧异步结果不能改新线路状态。
- XcodeGen `project.yml` 添加 Go 静态库构建与桥接；当前 arm64 tvOS 模拟器/设备 slice 均编译、链接通过，Go 标准库与 vendor 许可证随资源打包。使用 GOOS=ios + tvOS SDK 目标，不等于 Go 官方独立支持 tvOS；尚无真实设备运行证据，构建需 Go 1.27+。
- 验证：Core 39 tests / 6 suites 通过（默认关闭的真实接口 opt-in 单独记录）；Go 8 项含 race 检查通过，真实详情 200 / 8125 bytes、图片 200 / 135203 bytes、搜索 POST 200，均 ECHAccepted；最终 `ech-routing.xcresult` 两项（普通目录详情返回、严格 ECH/诊断）通过。诊断真实确认 6 次 ECH 握手。证据 `.local/artifacts/NET-003/`。
- 限制：主机系统 HTTP/HTTPS 6152 代理仍启用，底层网络/透明 VPN 沿用；模拟器和开发主机样本不代表大陆裸网、Apple TV 真机、运营商覆盖或首屏性能统计。没有给 Hub 登录/令牌/可选 TMDB API 增加 ECH，不扩大实播结论。

<a id="history-current-state-f2c2031a--net-002上一批implemented_unverified"></a>
### NET-002（上一批，implemented_unverified）

2026-11-01，Mac 开发主机，Xcode 27.2 / tvOS Simulator 27.2 SDK；现有 Apple TV 4K（第三代、1080p）模拟器 / tvOS 27.0。主机系统 HTTP/HTTPS 代理启用（本机 6152 端口），沿用原网络，未修改代理配置。只涉及 tvOS/DokiCore/DokiUI 与验证；无 Hub、凭据、依赖版本、数据库或视频源改动。

- Bangumi 未命中线路的短探测由 6 秒减为 3 秒；后备线路正常预算仍为 18 秒，保留 30 分钟粘性与 4xx 不换线。修复自动模式尚在官方时没有产生镜像图片备用地址的问题；强制官方模式不会主动使用镜像。
- TMDB 图片在图片加载层优先请求 `images.tmdb.org`，350ms 后启动 `image.tmdb.org` 备用；先成功解码者获胜并取消另一请求，两域名共享内存缓存身份，旧快照无需清理。只识别受限的公开图片路径，不重写 Hub 图片或 API/token 请求。
- 公开映射表采用 gcore / testingcf jsDelivr / GitHub raw 三个固定入口，间隔 500ms 启动，首个校验成功者胜出；请求/资源预算 8s/12s。6 小时刷新周期；过期本地表立即可查，后台单次合并刷新，失败保留表并退避 60 秒。拒绝 HTML/错误格式/缩水到本地一半以下的表，原子写盘；不下载参考项目代码或打包映射数据。
- 详情图片与角色/人员不再等待章节分页完成才启动。资料、图片保持各自失败边界。
- 已完成：DokiCore 31 项离线测试通过；显式启用真实网络时 32 项通过，含生产传输冷下载（约 1.79s）与 Bangumi 往返；tvOS 构建通过；真实目录进入详情/返回 UI 回归 1 项、零失败，TEST SUCCEEDED，返回恢复原卡片。正常启动截图在 `home.png`；命令与限制见 WORK_LOG。
- 本机一次独立探测：Bangumi 官方日历 0.91s、镜像 1.47s；TMDB 两图床小图 0.44–0.49s、SHA-256 一致；映射表 raw 4.09s、gcore 1.76s，cdn.jsdelivr.net 返回 403（未内置该入口）。证据在 `.local/artifacts/NET-002/`，只是主机代理网络样本，不是大陆裸网、真机、首屏端到端或 p50/p95 提速证明。
- 仍未实现/验证：tvOS ECH 传输、远端线路清单、Hub 端同等优化、真机/大陆裸网与多运营商效果、真实 TMDB token API。不存在产品视频源或实播结论变化。

<a id="history-current-state-f2c2031a--net-001上一批"></a>
### NET-001（上一批）

2026-10-30 19:06–19:24，同一 Mac 开发主机、Xcode 27.1、Apple TV 4K (3rd generation, 1080p) 模拟器 `A3FD875C-F0DC-4BCE-880D-C4F6680D3C97` / tvOS 27.0，沿用主机网络（公网域名解析到 198.18/15 透明代理）。本批只改 tvOS/DokiCore/DokiUI 与本机验证；无 Hub、数据库迁移、依赖版本或播放源变化；用户随后明确授权本批提交并推送至既有 origin/main（`ac746e0`），本地与远端一致。

- 新增 `BangumiRoute`/`BangumiRoutePolicy`：官方、镜像、自建通配反代；按顺序尝试，连接失败/3xx/5xx/API 返回 HTML 才换线，4xx 原样返回；官方不是最后一站时 6 秒探测、最后一站 18 秒；非官方成功后粘 30 分钟，官方连接失败后 60 秒内不再先试官方。
- 带 `Authorization` 的请求过滤掉第三方镜像；当前没有账号请求，但边界先写死。设置默认“自动”（官方优先，失败切 `bangumi.lat`），可手动选官方/镜像/自建；`--bangumi-route` 与 `DOKI_BANGUMI_ROUTE` 可覆盖本机启动，`--bangumi-mirror`/`DOKI_BANGUMI_MIRROR` 填自建根。
- 图片按当前线路映射 `lain.*` host；切换线路时重写模型和快照里的图床地址。`ArtworkLoader` 改为一次性读取响应体（原逐字节循环会让 1 MB 海报像卡死），并让官方/镜像两个图床抢跑，先解码成功者赢；超时从 15 秒放宽到 30 秒。
- 设置页“我的 → 数据服务与配置 → Bangumi 线路”有自动/官方/镜像/自建与“重新加载”；诊断页显示当前线路和最近耗时。Hub 模式仍走 Hub，未在本批加入 Hub 端线路层。

验证与证据（`.local/artifacts/NET-001/`）：

- `swift test --package-path Packages/DokiCore`：25 tests / 4 suites 全部通过，新增 9 项线路/图床/凭证/粘性测试。
- `xcodebuild ... DokiTV ... build`：BUILD SUCCEEDED。
- 强制镜像：启动参数 `--bangumi-route mirror`，首页真实目录 128 条；快照 127 张 `lain.bangumi.lat` 海报 + 30 张 TMDB 图；诊断显示“镜像 bangumi.lat”，一次请求 2,680 ms；首页 8 张海报实际显示，截图 `mirror-home.png`、`mirror-diagnostics.png`、`route-card.png`。
- 自动：`--bangumi-route auto`，诊断显示“官方”，一次请求 3,267 ms；快照重新映射回 127 张 `lain.bgm.tv`，截图 `auto-diagnostics.png`。本机透明代理能到官方，所以自动模式没有触发回落；回落分支由单元测试覆盖。
- 镜像可达性：`api.bangumi.lat/calendar`、`/v0/subjects/554779`、搜索 POST 和 `lain.bangumi.lat` 图片均返回 200；`bangumi.lat` 主站是反爬挑战页，不能用于登录。观测到镜像 API 1.2–10.7 s、图片 0.4–15.6 s 的波动，不能把本机数值当作大陆速度。
- 未覆盖：Apple TV 真机、大陆裸网、真实账号、远端镜像清单、镜像失效切换、角色/声优头像（仍只认官方 `lain.bgm.tv`/`lain.bangumi.tv`）、Hub 已配置时的同线路层。`bangumi.vip` 会 301 到 `bangumi.lat`，未加入内置清单。

下一步：真机/大陆网络复测首屏回落耗时；提供自建反代示例；把同一策略加到 Hub `CatalogService`（登录/令牌仍只走官方/自建）；再决定是否接公开镜像清单。

<a id="history-current-state-f2c2031a--rework-007上一批"></a>
### REWORK-007（上一批）

2026-10-30，同一 Mac 开发主机、Xcode 27.1、Apple TV 4K (3rd generation, 1080p) 模拟器 `A3FD875C-F0DC-4BCE-880D-C4F6680D3C97` / tvOS 27.0，沿用主机网络。仅 tvOS/DokiUI 与对应 UI 测试/文档；无 Hub、依赖、协议或迁移变化；实现交接时未 commit/push，随后用户授权归档见本文末尾。

- 按用户追加两图修正上一批：模糊图片持续铺底，去掉洗灰材质叠层，保留内容色与蓝灰亮度；清晰封面只在右上，文字区/货架后方不叠清晰副本。缺独立横幅时海报仅作为模糊色源，不作为清晰横幅；减少透明度仍为蓝灰实色。
- 共享展开占位保持节点身份，动画覆盖父层并双向弹簧改变高度，按稳定内容坐标滚动且保证整卡可见；文字增加进入/退出位移，横幅轻微位移/缩放。Hero 内上下命令改在滚动容器统一处理，按行/列切换，左右由原生焦点一次移动一张卡；第一行向上收起 Hero 并回播放入口，使用原生焦点范围和绝对顶部滚动，头部重新可见后更新播放按钮的焦点身份，交接时旧卡片暂不抢焦点。
- 发现、追番、搜索和日历共用卡片整卡放大到 1.15 倍、10pt 抬升、白色 3.5pt 海报描边。详情转场来源移到缩放层内，解决放大被原始来源边界裁掉的问题；海报下方仍只留番名。
- tvOS 构建通过；最终 `ui-final-adjacent.log / xcresult` 五项全部通过，TEST SUCCEEDED（含一次右键仅移动相邻卡）：动画中取消/换卡/详情返回、真实资料与菜单、浅色减少动态/透明度、上下行/第一行回首页/尺寸与整卡边界、导航与追番。最终截图和录屏见 WORK_LOG。UI-001 仍 `implemented_unverified`，真机观看距离、完整辅助功能与帧率没有完成，不宣称 Apple TV/Android 性能对比或逐帧复刻。
- 证据在 `.local/artifacts/REWORK-007/`。旧 REWORK-006 的通过记录只证明旧场景，不代替本轮新增的高斯、位移与跨行验收。

<a id="history-current-state-f2c2031a--rework-006上一批"></a>
### REWORK-006（上一批）

2026-10-30，Mac 开发主机、Xcode 27.1、Apple TV 4K (3rd generation, 1080p) 模拟器 `A3FD875C-F0DC-4BCE-880D-C4F6680D3C97` / tvOS 27.0，沿用主机网络。真实资料匿名直读 Bangumi/公开 TMDB 图片；无真实账号、视频播放、真机或部署验收。无 Hub、API、依赖或迁移变更；当前批次未 commit/push。

- 磨砂底层持续存在，文字区和海报货架背景不随菜单或预览被清晰图覆盖；清晰图仅在右上横幅羽化显示，前景海报不磨砂。保留系统减少透明度的实色回退。
- 修复货架另写 Text 导致标题样式不一致，首页/货架复用 DokiTitleArtwork；真实“学生会也有洞！”Logo 和横幅均在模拟器显示。普通卡片下方只留番名。
- 重新读取固定 izuko 版本的 HeroTimeline/Stage/RowWall/WallFocus/WallBackdrop，按无压黑磨砂模式分轨实现可中断的进入/退出；Hero 内焦点换卡直接换预览，上方行淡出；二次确认卡片/简介 200ms 淡出，400ms 交接到系统详情转场，返回倒放并在淡入后恢复焦点。持续保留磨砂，不采用整屏去磨砂对焦；tvOS 滚动/系统转场未与 Android 做逐帧对照。
- XcodeGen 生成工程，build-for-testing/build 通过。初始两项 fixture、后续动画与真实目录各两项通过；全屏源修正后的真实目录和浅色减少动态/透明度通过。新增详情淡出后的焦点恢复曾两次失败，原始日志保留；显式清除/恢复 FocusState 后，最终 ui-delivery 两项（动画完整返回与真实目录/菜单）均通过，TEST EXECUTE SUCCEEDED。UI-001 继续 `implemented_unverified`，真机/完整辅助功能/帧率未完成。
- 证据目录 `.local/artifacts/REWORK-006/`：构建日志、UI xcresult/截图、模拟器交互录屏。检查只证明对应场景；文档检查不证明实播。

<a id="history-current-state-f2c2031a--rework-005上一批"></a>
### REWORK-005（上一批）

2026-10-30，同一下述 tvOS 27.0 模拟器与 Mac 开发主机网络；只改 tvOS/DokiUI 首页、导航、浏览文案与 UI 测试，没有新接口、依赖、数据库迁移或播放源。工作树起始干净，原暂停对话未留下改动。用户随后明确授权本批提交并推送至既有 GitHub origin/main；归档不扩大功能验收结论。

- 首页单一“立即播放”平面胶囊，居中轮播页点；移除来源标签、数量、左右箭头与普通浏览操作教学。未登录不显示继续观看，fixture 仍明确标注。真实条目没有可用源时只反馈“暂无可用播放源”，不会播放演示片。
- 海报货架首次选择在当前行上方展开文本/横幅预览，顶部轮播身份保留；预览可见时使用全宽页面背景，避免矩形边界；重复选择详情，返回原海报，菜单键收起。图片仍由现有图片层保留成功结果与异步加载。
- 头像昵称胶囊原位扩展为磨砂面板，同一尺寸动画双向可中断；下方焦点隐藏胶囊，左边缘呼出独立于可见性。收起胶囊用系统 Material，展开侧栏沿用公开 UIKit 轻磨砂；右侧横幅无全屏模糊。
- tvOS build 与三项 fixture 交互通过；最终全宽背景后的货架复测通过，真实目录/菜单与浅色减少动态透明度两项通过且 TEST SUCCEEDED。真实首页横幅显示；该轮部分海报/Logo/选中条目横幅仍为缺图回退，网络探测成功不代替 App 图片成功。截图/录屏与命令见 WORK_LOG 和 `.local/artifacts/REWORK-005/`；UI-001 继续保持 implemented_unverified，真机完整辅助功能/帧率、真实账号与实播不在本批验收事实中。

<a id="history-current-state-f2c2031a--rework-004上一批"></a>
### REWORK-004（上一批）

2026-10-30，同一下述 tvOS 27.0 模拟器与 Mac 开发主机网络；只改 tvOS/DokiUI 视觉与 UI 专项测试，没有新 API、依赖或数据库迁移。正常浏览仍使用真实 Bangumi，焦点几何测试使用明确自造 fixture。

- 修复根因：部分自绘控件仍用 tvOS `.plain`，聚焦时额外产生系统白色底板。筛选/日期/设置行/弹幕选项/源选择统一改为自有 ButtonStyle 与公开 focusEffectDisabled；筛选使用固定高度和单一填充，不再两层胶囊遮字。
- 普通背景改为蓝灰基底与原始内容色扩散，移除磨砂前的近黑压暗渐变；发现页滚到货架后切为彩色磨砂。菜单 420pt 宽、44pt 圆角、白色胶囊焦点条，采用半透明轻磨砂，保留背景颜色与轮廓；磨砂只在侧栏内，右侧横幅/文字/海报保持清晰，无全屏 blur 或遮挡。减少透明度使用实体蓝灰底。
- tvOS build-for-testing 通过（build.log）。ui-colored.log / ui-colored.xcresult 三项通过：筛选焦点与不重叠几何、导航、浅色减少动态透明度手动轮播。ui-controls-live.log / ui-controls-live.xcresult 两项通过：真实热门/菜单暂停/详情返回、日期与浅色设置行焦点。导航色调/发现货架最终回归通过（ui-shelf-navigation-2.log）；用户圈图纠正后右侧内容清晰回归通过（ui-clear-content.log）；轻磨砂采用公开 UIKit blur 强度插值，避免清晰文字与磨砂副本混叠；最终真实回归通过（ui-light-frost-native.log，TEST SUCCEEDED）。
- 证据：`.local/artifacts/REWORK-004/screens/` 聚焦按钮、日期、浅色设置行、彩色背景与透色导航截图；测试命令见 WORK_LOG。截图仅证明对应模拟器状态，完整 VoiceOver、真机帧率/遥控器和实播仍未验收。



<a id="history-current-state-f2c2031a--rework-003上一批旧背景导航视觉已由-rework-004-修正"></a>
### REWORK-003（上一批；旧背景/导航视觉已由 REWORK-004 修正）

2026-10-30，同一下述 Mac/tvOS 27.0 模拟器、开发主机网络；本地 Hub 127.0.0.1:18080 为验证临时启动，非 LAN/公开部署。真实 Bangumi 热门响应 12 条，前六 ID：10380、328609、400602、9717、27364、265。未登录，没有真实账号头像或视频播放验收。

- `xcodegen generate --spec project.yml --project .` 后 tvOS build-for-testing 通过；修正 project.yml 注释中会生成嵌套工程的旧命令，没有手改 pbxproj。
- `DOKI_LIVE_METADATA=1 swift test --package-path Packages/DokiCore`：16 项通过（core-tests-2.log），含真实热门/公开资料/横幅；首次上游超时失败保留在 core-tests.log。
- `cd Server && pnpm typecheck && pnpm openapi && pnpm test -- test/catalog.test.ts test/openapi.test.ts && pnpm build`：通过，12 项测试；无依赖、数据库迁移或源变更。
- tvOS 三项界面测试全部通过（ui-matte-2.log，TEST SUCCEEDED）：导航、真实热门自动轮播/菜单暂停/详情返回，以及浅色减少动态透明度/手动轮播。之前的焦点时序失败已保留；导航容器覆盖子控件 accessibilityIdentifier 的问题已修复。
- 证据在 `.local/artifacts/REWORK-003/`：原始构建/测试日志、截图与 navigation-matte.mp4。截图证明对应模拟器画面，录屏只证明对应交互，不证明真机帧率或实播。

<a id="history-current-state-f2c2031a--rework-002上一批以下证据不证明本轮样式"></a>
### REWORK-002（上一批，以下证据不证明本轮样式）

2026-10-30；Mac 开发主机原有网络，Xcode 27.1 / Swift 6.4 / tvOS 27.0；Apple TV 4K (3rd generation, 1080p) 模拟器 `A3FD875C-F0DC-4BCE-880D-C4F6680D3C97`。Node 24.22.1、pnpm 9.14.4、PostgreSQL 18.6。

REWORK-002 命令与结果：

- `DOKI_LIVE_METADATA=1 swift test --package-path Packages/DokiCore`：16 项通过，含真实 Bangumi 首页/详情/章节/角色/人员/搜索和无密钥横幅/Logo。
- `cd Server && pnpm typecheck && pnpm openapi && pnpm build`：通过；无依赖版本变更，新增迁移 0002。
- `TEST_DATABASE_URL=postgres://postgres@127.0.0.1:55432/doki_hub_test pnpm test`：65 项通过，含真实 PG 并发领取/撤销鉴权；账号协议使用明确自造 fixture，无真实账号秘密。
- tvOS CatalogUITests 三项真实网络测试通过：详情/返回、浅色日历/搜索/减少透明度与动态效果、Hub 失败保留目录。追加顶部布局与真实 Hub 配对页面测试的最终结果见 WORK_LOG。
- HTTP `/health`、`/ready`、`/`、条目横幅均 200，横幅 state=ready；未配对 `/v1/account` 为 401。
- 官网只读登录探测成功返回 3470 字节 GIF 验证码，没有提交账号密码或创建真实上游令牌。

证据：`.local/artifacts/REWORK-002/`，构建/测试日志、浅深色顶部全宽图、详情/日历/搜索附件与导航录屏。截图证明该画面，录屏仅证明对应模拟器交互；不证明真机帧率或实播。此前数据库端口与迁移测试预期错误已修正后重跑通过，失败记录没有删除。

根目录 `.env` 已用初始化脚本创建（0600），只含本机随机加密/签名密钥，第三方项为空。当前开发 Hub 绑定 `127.0.0.1:18080`，数据库 55432；为本机透明代理显式启用 benchmark 出站开关，仅本地开发，不是 LAN 部署。真实账号尚未登记/登录。

<a id="history-current-state-f2c2031a--5-使用与下一步"></a>
## 5. 使用与下一步

1. 普通浏览与命中横幅无需配置。TV“我的 → Bangumi 账号”配置 Hub 后显示配对码；在运行 Hub 的 Mac 浏览器打开 `http://127.0.0.1:18080`，登记、批准并用自己的 Bangumi 邮箱/密码/验证码登录。秘密不发聊天。完整步骤见 [配置指南](HISTORY.md#history-integrations-setup-fdd602ba)。
2. 可选 TMDB 在线搜索：在 [账户 API 设置](https://www.themoviedb.org/settings/api) 获取 Read Access Token，填本机 `.env` 的 `TMDB_READ_ACCESS_TOKEN`；不是显示现有横幅的前提。
3. 弹弹play已恢复计划。需在 [开发者中心](https://dev.dandanplay.com/) 为 Doki 申请自己的 AppId/AppSecret，审核通过后填本机配置，之后仍要集成和验收；具体材料与批次见接入方案。
4. 视频源、完整同步、真实账号/真机、LAN HTTPS、备份恢复分别推进。当前没有用密钥就能解除的通用播放限制。
5. FOCUS-001 真机复测：从左/上/右边缘、菜单账号/我的、各 tab 切页、详情返回、筛选/搜索、播放结束/失败和滚动边界逐项检查遥控器焦点；模拟器 UI 测试不能代替真机距离/辅助功能/帧率。
6. QA-002 修复的真机复测顺序：真实 Apple TV 上验证续播/暂停/退出/失败重试与 AirPlay 弹幕隐藏；真实账号完成 Hub 配对、登录、追番恢复与解绑；大陆网络验证官方/ECH/镜像线路与首帧耗时；Hub 侧复测 PG 重启、worker stale job、relay 长会话和 HLS 多音轨。修复已按用户授权归档至 `d5177b2`；归档不改变上述真机复测要求。

用户已在本轮明确授权将 REWORK-003/004 提交并推送至 GitHub origin/main；归档以远端 main 与本地 HEAD 一致为交付核验。未发布 PR 或部署。代码版本管理已初始化，远端为 GitHub 私有仓库 [Yaronluo/Doki](https://github.com/Yaronluo/Doki)，主分支 `main`。用户已明确授权本批次初始 commit/push；未发布 PR 或公开部署，未创建 iPhone/Mac 客户端。`.env`、`.local/`、依赖、构建产物和 Xcode 用户状态不纳入版本控制；`.env.example` 保留空凭据模板。生产出站 IP 固定和强制代理仍待 OPS-001；本批次归档不扩大现有功能验收结论。


<a id="history-current-state-f2c2031a--2026-10-30--rework-006007-github-归档"></a>
## 2026-10-30 · REWORK-006/007 GitHub 归档

用户明确要求“提交到 github”，授权将当前高斯背景、统一 Logo/卡片标题、货架双向动画、上下行与相邻卡焦点、对应 UI 测试和文档提交并推送到既有私有仓库 Yaronluo/Doki 的 origin/main。归档前 fetch 确认 HEAD 与 origin/main 无分歧；21 个变更文件均属于本批。已核对最终五项模拟器回归成功记录，文档检查和差异空白检查通过；本地秘密配置、截图/录屏、xcresult、构建缓存均保持忽略。归档以远端 main 与本地 HEAD 一致及工作树清洁为交付核验；不发布 PR 或部署，不扩大真机、账号或实播验证结论。

<a id="history-current-state-f2c2031a--2026-11-01--qafocus-github-归档"></a>
## 2026-11-01 · QA/FOCUS GitHub 归档

用户明确要求“提交到 github”。QA-002、FOCUS-001、QA-003、FOCUS-002 合为修复提交 `d5177b2249fb9defcd2c1f0831d5a18e5339648c`，已推送至既有 `origin/main`。本节更新交付状态；上文各批次的“未提交”仅描述当时验证结束的历史状态。提交前复跑 Core 50 / Playback 4 / Danmaku 9 / Hub 73、Hub typecheck、Go ECH race、文档和 diff 检查均通过；UI/模拟器/设备构建沿用对应批次证据，没有新增真机或完整实播结论。仅归档源码、测试、应用图标和文档，未发布 PR 或部署；本地秘密配置、验证截图/录屏和构建产物保持忽略。


<a id="history-deepseek-tv-prompt-7c9e28c1"></a>

## 原文件：docs/handoff/DEEPSEEK_TV_PROMPT.md

<a id="history-deepseek-tv-prompt-7c9e28c1--编码模型执行提示词doki-当前任务"></a>
# 编码模型执行提示词：Doki 当前任务

适用于DeepSeek、Codex及其他能读写 `<REPO_ROOT>` 的编码环境；规则对模型一视同仁。本文件是启动入口，详细约束引用AGENTS和当前UI规范，不维护第二套设计方案。确认工具实际加载了这些文件；不能访问本地文件时先说明缺少的上下文，不能假设已阅读。

复制下面整段，并在末尾附上本次任务和参考图。历史首次搭建/Hub提示词已撤换，按实际仓库接续。

```text
你是Doki项目的实现工程师。工作目录 <REPO_ROOT>。
完成用户本次授权的任务，不重建已有工程，不自动扩展到整个首版或其他平台。

一、先读实际规则
1. AGENTS.md：所有模型共同遵守的工程、原生UI和授权边界。
2. docs/README.md、docs/handoff/CURRENT_STATE.md：权威入口与当前真实状态。
3. UI任务必须读 docs/design/APPLE_NATIVE_UI.md：唯一有效UI规范。
4. 按任务读 docs/development/ROADMAP.md、docs/development/ACCEPTANCE.md，
   架构参考 docs/Doki-设计方案-v0.4.md 的ADR-047电视独立修订；
   弹幕任务另读 docs/integrations/DANDANPLAY.md。
只按需查历史；APPLE_NATIVE_UI_HISTORY、旧版本方案、旧WORK_LOG条目不是当前指令。
若历史文字与用户当前要求冲突，以用户当前要求为准并同步有效规范。

二、当前产品边界
- 首版仅独立Apple TV / tvOS，日常不依赖Hub、Mac、NAS或云后台。
- iPhone/Mac客户端全部后置，不创建target、页面、适配层或测试门槛。
  Mac是开发主机；当前只构建/验证tvOS模拟器，不构建/安装实体机。
- 账号、源解析、播放、弹幕与本地同步由电视承担；保留Server历史代码，
  不以旧Hub配对、Worker、relay或部署作为日常使用的先决条件。
- Bangumi是条目/章节基准，TMDB是可失败图片增强；IMDb不直接接入。
- 指定animeko-source的dist/online.json全量保留，不因广告过滤；
  导入、搜索/选集、解析、实播分别报告，不能宣称全量源都已实播。
- 弹弹play观看/匹配修正/显示参数/时间偏移属于首版，发送后置。
- 不做BT/PT、磁力、做种、转码或ASS烧录；tvOS无公开WebView，
  需浏览器的源明确说明限制，不承诺全部Android网页源兼容。

三、UI实施纪律
- “iOS/苹果原生”按当前tvOS平台的系统控件与交互落实，不照搬手机布局。
- 改UI前用不超过6行列出“场景→系统API/复用文件→必要自定义范围”，
  然后直接实施；常规复用不需要额外等待批准。
- 先按当前UI规范复用现有组件；播放器菜单用AVKit原生入口，
  准备页复用应用自有UIKit菜单。搜索/输入/表单/确认使用适当系统组件。
- 系统拥有的菜单容器、材质、尺寸、焦点、勾选、隐藏和返回交给系统。
  原生List/按钮装进自绘大卡片，不能作为原生菜单交付。
- 只自定义规范允许的内容布局、封面、既有侧栏和弹幕。
  不擅自把所有页面变玻璃，不恢复顶栏TabView或旧双栏选源大面板。
- 系统公开能力不足时说明限制，继续完成可行部分，不能假装支持；
  不用自绘替代或私有API掩盖能力差异。
- 参考图明确指定系统控件时，匹配该组件与宿主的行为。
  若任务包含多张图/多个入口，逐个处理，不只修第一张图。

四、工程与状态正确性
- 先检查git状态和现有实现，保留已有改动；XcodeGen管理工程，
  按project.yml源目录规则生成，不手改pbxproj。
- 网络、解析、存储不写入View；平台桥接集中于适配层，严格并发检查。
- 人工选择优先，旧请求/会话/回调不得覆盖新意图；切源先核对资源与时间轴。
- 已显示内容/成功图片保留到替换成功，失败有明确恢复路径。
- 凭据只放本机秘密配置或Keychain，不进源码、日志、截图或聊天；
  不借用参考项目密钥。凭据未配置如实报告，弹幕失败不阻止视频。
- 按AGENTS执行访问/凭据范围限制，不泄露跨站Cookie。

五、验收和交接
- UI完成后必须实际打开模拟器并查看最终截图；检查与用户参考的呈现层级、
  信息密度、位置及系统焦点。build成功、元素存在和主观自评均不能替代看图。
- 验证遥控器选择/返回、加载/成功/空/失败/重试/取消，确认无重复焦点，
  取消后旧任务不恢复播放；多入口均覆盖。动效用仓库限时录屏脚本。
- 按影响范围检查浅深色、缺图/长标题、减少效果和辅助功能。
  无法查看图片或无法运行时明确标为未验，不虚报通过。
- 测试按风险选择，不写镜像实现的凑数测试；文档变更只做适当文档检查。
- 文档、fixture、构建、模型测试、截图/录屏、真实API、模拟器实播、
  真机完整集各自报告，不相互替代。
- 更新CURRENT_STATE与WORK_LOG；设计/架构改变追加DECISIONS并更新有效规范，
  旧过程移历史，不能在有效规范尾部再追加相互冲突的方案。
- 证据只放.local/artifacts/<任务ID>/；每任务保留最新2份xcresult、总预算3GB，
  结束执行scripts/local-cleanup.sh --check，按AGENTS处理必要清理。
- 运行python3 scripts/check-docs.py；未完成项准确用状态说明。
- 不自行commit/push、发布PR或部署；已有明确授权按原范围执行。

现在读取仓库并完成下面的本次任务：
```


<a id="history-handoff-8fefdcec"></a>

## 原文件：docs/handoff/HANDOFF.md

<a id="history-handoff-8fefdcec--开发交接指南"></a>
# 开发交接指南

<a id="history-handoff-8fefdcec--1-接续当前任务"></a>
## 1. 接续当前任务

1. 读根目录 [AGENTS](../AGENTS.md)：规则约束所有模型与开发者。
2. 读 [文档入口](README.md) 与 [CURRENT_STATE](HISTORY.md#history-current-state-f2c2031a)：先核对实际工作区、用户本次任务和已验证范围，不重新搭建已有工程。
3. UI任务读 [当前UI规范](HISTORY.md#history-apple-native-ui-df35de7f)；这是一份有效规则，不需要自行合并历次设计。改动前简短列出系统API/复用文件和自定义边界，然后实施。
4. 按任务读 [ROADMAP](HISTORY.md#history-roadmap-e48e416b)、[ACCEPTANCE](HISTORY.md#history-acceptance-c762fd72)、[v0.4电视独立修订](HISTORY.md#history-doki-v0-4-207367d7)。弹幕另读 [DANDANPLAY](HISTORY.md#history-dandanplay-28293843)，源任务按需读[参考与接入记录](HISTORY.md#history-document-20e3f645)。

[旧UI批次](HISTORY.md#history-apple-native-ui-history-a64d0728)、v0.2/v0.3和过去WORK_LOG只是历史事实，不能覆盖当前规则。新工具不一定自动读取AGENTS；启动时确认实际加载，而非仅凭文件存在推定规则生效。

<a id="history-handoff-8fefdcec--2-当前产品与实现边界"></a>
## 2. 当前产品与实现边界

- 首版为独立tvOS App，无必需Hub；iPhone/Mac客户端后置。Mac是开发主机，当前只构建/验证tvOS模拟器，不构建/安装实体机。
- 电视独立负责账号、服务凭据、源解析、播放、弹幕与本地同步。Server历史代码保留，不要求用户部署；旧Hub配对、网页登录、Worker/relay不是当前日常使用前提。
- Bangumi管理条目/章节与账号资料，TMDB尽力增强图片，弹弹play属于首版观看功能。真实账号/完整同步、逐源实播与真机状态只看CURRENT_STATE。
- 全量保留指定online.json，不因广告停用或过滤；63条规则不是63源播放验收通过。受限格式/浏览器能力要说明，不承诺Android网页源全部兼容。
- 参考izuko的机制；内容布局按已定Doki规范，系统控件按tvOS原生方式呈现，不机械移植Android页面或iPhone底部栏。

<a id="history-handoff-8fefdcec--3-原生ui的交接要求"></a>
## 3. 原生UI的交接要求

- 播放器使用AVPlayerViewController公开控制层；换源复用PlayerSourceMenu提供UIMenu/UIAction给AVKit。
- 准备/首次手动/失败恢复复用DirectSourceSelectionView的UIKit原生选项菜单。没有媒体URL时不创建空AVPlayer冒充系统播放器，不恢复旧双栏介绍页或选源大面板。
- 输入、选择、确认和设置使用适合任务的原生组件；List/系统按钮装进自绘圆角面板，不等于整个菜单已原生化。
- 导航与内容焦点复用NAV-001公共容器；已确定内容封面/货架/侧栏可自定义，系统菜单/焦点/返回不重画。
- 对所有本批入口实际看最终截图；遥控器检查选择/返回及加载/空/失败/重试/取消。工具无法运行或看图时明示未验，不能以build或类名存在代替。
- 规则文档更新不证明界面验收，截图也不证明真实接口/完整集/实体机已通过。原生能力限制要核对当前SDK并如实报告。

<a id="history-handoff-8fefdcec--4-状态与证据"></a>
## 4. 状态与证据

工程、账号/源/播放/弹幕已有实现和局部证据，不能当作从零开始，也不能当作完整首版通过。按本次用户任务与依赖推进，待验项以CURRENT_STATE为准。

没有真机或真实凭据时，继续已授权的模拟器、领域测试及明确标注的自造fixture；当前不以真机作为构建目标。业务未完成保持implemented_unverified或其他实际状态，不删除产品要求。

普通开发不自动授权Git发布、PR、外部发信或部署；先前明确授权仅按其范围执行。凭据不进入源码、聊天、截图和交接文件；构建/证据/清理遵守AGENTS的仓库内边界。

<a id="history-handoff-8fefdcec--5-每批更新"></a>
## 5. 每批更新

| 文件 | 更新内容 |
|---|---|
| CURRENT_STATE | 实际状态、验证结果、限制和下一步 |
| WORK_LOG | 任务ID、改动、命令、设备/网络、证据与未覆盖项 |
| APPLE_NATIVE_UI | 有设计变化时直接更新当前相应条目，不追加另一套平行规范 |
| DECISIONS | 设计/架构取舍与取代关系 |
| ROADMAP / ACCEPTANCE / 相关接口文档 | 依赖、验收或契约变化时同步 |

验证产物放被忽略的.local/artifacts/<任务ID>/，不提交凭据和原始私密日志。结束运行文档检查及local-cleanup检查；文档工作无需重跑无关编译/实播。

<a id="history-handoff-8fefdcec--6-可复制启动入口"></a>
## 6. 可复制启动入口

使用 [DEEPSEEK_TV_PROMPT](HISTORY.md#history-deepseek-tv-prompt-7c9e28c1)，适用于DeepSeek、Codex和其他编码环境。它引用同一套AGENTS/当前UI规范，不单独维护另一套设计或Hub依赖。附上用户本次任务及参考图，从CURRENT_STATE接续。


<a id="history-dandanplay-28293843"></a>

## 原文件：docs/integrations/DANDANPLAY.md

<a id="history-dandanplay-28293843--弹弹play弹幕接入设计"></a>
# 弹弹play弹幕接入设计

> 2026-11-03 ADR-047最新修订优先：用户要求电视独立运行，无必需Hub。电视直接承担账号/源解析/服务鉴权/弹幕与本地同步；下文Hub、配对、relay、数据库及跨设备秒数方案为迁移前实现/规划，不再作为本轮运行依赖。执行与验收调整见[独立接入方案](HISTORY.md#history-izuko-integration-plan-d51299d9)。当前仅模拟器联调，不构建/安装实体机；尚无新增功能验证。

> 首版功能：观看弹幕、匹配修正和显示设置，当前仅覆盖 Apple TV / tvOS，其他客户端后置。发送弹幕后置。
> 查阅日期：2026-10-29。已核对官方指南和 Swagger，尚未获得 Doki 凭据、调用受应用鉴权保护的接口或真实渲染弹幕。

> 2026-11-03：用户要求按 izuko 机制推进，恢复此前暂缓的真实弹幕接入计划；本批复核官方申请/签名说明，执行顺序与所需材料见[接入方案](HISTORY.md#history-izuko-integration-plan-d51299d9)。尚未因本次方案新增真实取数或渲染证据，发送仍后置。

<a id="history-dandanplay-28293843--tv-direct-001--当前电视直连实现"></a>
## TV-DIRECT-001 · 当前电视直连实现

2026-11-03：DirectDanmakuClient已实现设备侧签名、Bangumi作品映射/标题搜索、正片编号校验、候选确认、评论规范化与有界缓存；DirectPlaybackModel连接现有媒体时钟绘制。自有凭据在设备Keychain，AppSecret不通过Hub；下文Hub REST分工是旧架构协议背景。

已用Doki自有凭据完成主机及tvOS模拟器原生客户端实网读取；模拟器正片候选与真实弹幕同屏的最终结果见WORK_LOG。API的episodeNumber区分正片1与S1/C1，避免迷你动画/Opening条目混入正片候选；Int64精度、无效时间/未知模式、重复cid有领域测试。偏移按已确认媒体资源保存，旧加载revision/取消匹配不能重新绘制；没有真实映射时不使用自造fixture替代真实番剧。发送功能未纳入。

<a id="history-dandanplay-28293843--1-已确认的接入事实"></a>
## 1. 已确认的接入事实

使用[弹弹play开放弹幕网络](https://doc.dandanplay.com/open/)，在[开发者中心](https://dev.dandanplay.com/)申请 Doki 自己的 AppId/AppSecret。官方允许服务端保存秘密并转发客户端请求；应用认证与用户登录是不同概念。存在应用层级/额度管理，不能理解为无限调用；按需请求、缓存，并在 README/关于页标明服务来源。[指南](https://doc.dandanplay.com/open/)、[变动日志](https://doc.dandanplay.com/open/changelog.html)。

Hub 采用签名模式，按官方定义构造：

```text
X-AppId: 应用编号
X-Timestamp: UTC Unix 秒
X-Signature: Base64(SHA256(UTF8(AppId + Timestamp + Path + AppSecret)))
```

Path 不包含域名或 query，Base64 编码 SHA256 的二进制结果；这不是 HMAC 或十六进制摘要。Secret 不进入 App 包和日志。应用未配置时准确返回 notConfigured，不伪装成空弹幕。

<a id="history-dandanplay-28293843--2-上游协议与匹配"></a>
## 2. 上游协议与匹配

本次核对的[官方 Swagger](https://api.dandanplay.net/swagger/v2/swagger.json)包括：

| 接口 | Doki 使用方式 |
|---|---|
| `GET /api/v2/bangumi/bgmtv/{bgmtvSubjectId}` | 先用 Bangumi 条目找弹幕作品；上游人工映射可能缺失/错误，仍需章节校验 |
| `GET /api/v2/search/episodes` | 条目映射失败后用标题/集号或 TMDB ID 寻找候选，留手动确认 |
| `GET /api/v2/comment/{episodeId}` | 取得弹幕；处理 302 到加速服务、withRelated、简繁参数和实际响应 |

评论数据使用 `cid`、`p`、`m`；`p` 的四段是出现秒数、模式、颜色、用户标识。首版支持模式 1 滚动、4 底部、5 顶部，未知模式跳过。弹幕库编号和 cid 为 int64，内部 API 用十进制字符串表达。[Swagger](https://api.dandanplay.net/swagger/v2/swagger.json)。

上游 `bangumi` 路径不意味着 Bangumi API；所有字段使用明确的 `bgmEpisodeId`、`danmakuEpisodeId` 名称。在线 HLS 不天然具有完整文件 Hash，不用 m3u8 文本或第一分片伪造文件匹配。

<a id="history-dandanplay-28293843--3-doki-数据流"></a>
## 3. Doki 数据流

```text
播放会话 / Bangumi 章节
  → Hub 查已确认 episode_danmaku_mapping
  → 没有映射：Bangumi 条目映射 + 章节候选校验
  → 仍有歧义：标题/TMDB 搜索 + 用户手动确认
  → 用户开启弹幕时按需获取 / 命中缓存
  → Hub 验签、受控重定向、校验/规范化
  → 客户端按 AVPlayer 媒体时间调度与渲染
```

弹幕是播放旁路。视频起播不等待匹配或弹幕取数；没有正确映射时显示待选择，不自动把第一条候选画在视频上。

<a id="history-dandanplay-28293843--31-持久状态"></a>
### 3.1 持久状态

| 实体 | 必要字段与约束 |
|---|---|
| episode_danmaku_mapping | userId、bgmEpisodeId、danmakuEpisodeId、来源、verified、revision；人工修正优先 |
| danmaku_timing | userId、bgmEpisodeId、mediaId/剪辑版本、offsetSeconds、revision；不同源不共享未经验证的偏移 |
| danmaku_preferences | 用户/设备、enabled、density、fontScale、opacity、area、modes；服务端存偏好，本地即时生效 |
| danmaku_cache | 弹幕库 ID、withRelated、简繁参数、内容版本、抓取时间和有效期；不保存上游鉴权头 |

TMDB season 或 Bangumi sort 不能直接当作弹幕库 ID。特别篇、总集篇、跨季等沿用显式映射规则；改弹幕映射不改变视频章节和已看记录。

<a id="history-dandanplay-28293843--32-请求与缓存策略doki-初始值"></a>
### 3.2 请求与缓存策略（Doki 初始值）

- 仅在用户开启或明确预览该集弹幕时请求；关闭时不遍历整季获取。
- 同键请求合并；当季热门初始 TTL 1h、普通条目 6h、完结旧作 24h，按真实配额和更新规律调整。
- 获取失败可使用已缓存且明确标注的版本，后台复验；不能因暂时错误清空已有弹幕。
- 解析前限制响应体、条数、文本长度与时间范围；规范化后按时间/cid 排序并去重。
- 请求前检查 HTTP 与业务成功字段，区分 401/403、额度、429、timeout 和空库，不对永久鉴权错误无限重试。
- 302 只跟随已批准的官方加速域名，限制跳数；不向不同 origin 盲目转发 AppSecret/Authorization/签名头。
- Hub 面向已配对设备提供有限用途 API，不暴露任意 URL 代理或批量数据库下载功能。

<a id="history-dandanplay-28293843--4-客户端渲染架构doki-决策"></a>
## 4. 客户端渲染架构（Doki 决策）

新增 `DokiDanmaku` 包。模型、文本过滤与时间索引可共享；当前只实现 tvOS UIKit 绘制宿主，不实现 AppKit/iPhone 专属适配。调度不为每条弹幕创建长期 SwiftUI timer，不在每帧刷新整页 View。

建议实现：时间索引 + 有界轨道调度 + 复用文本图层/纹理 + 平台绘制宿主。先用可测的轻量 CALayer/绘制方案验证，实测瓶颈再考虑更复杂渲染器，不预先承诺 Metal 或引用不明许可证引擎。

<a id="history-dandanplay-28293843--41-时间轴定义"></a>
### 4.1 时间轴定义

以 AVPlayer 的实际媒体时间为唯一播放时钟，墙钟只用于帧节奏。时间偏移定义为：

```text
videoDisplayTime = commentTime + offsetSeconds
正偏移：弹幕更晚出现。
查当前应显示弹幕时：commentTime = playerTime - offsetSeconds。
```

- 暂停时所有弹幕冻结；继续时从当前媒体时间恢复，不按暂停经过的墙钟补跑。
- 倍速改变时与媒体时间一致，不将 elapsed wall time 当作视频进度。
- seek、切集、切映射先提升 generation、清空在屏轨道、二分定位新的时间窗口；旧请求返回不能重新绘制。
- 切源后重新读取该 mediaId 的偏移；时间轴不兼容时提示调整，不自动继承上一源偏移。
- 从后台或系统播放器模式恢复时重新定位，不能把离开期间的弹幕全部一次性发射。

<a id="history-dandanplay-28293843--42-可读性与边界"></a>
### 4.2 可读性与边界

- 渲染区域跟随实际视频可见矩形，扣除黑边、原生控件和字幕保留区；旋转、窗口缩放与视频比例改变时重新排轨。
- 初始默认上部约三分之一、适中密度、可调字号和透明度；轨道数/在屏数量有上限，超载按确定性采样降密度。
- 默认不碰撞追尾；顶部/底部固定弹幕有独立轨道和展示时长。用户禁用的模式不占轨道。
- 弹幕是纯文本，不执行 HTML/脚本；不显示不可控超长文本，也不向日志输出用户弹幕正文。
- 原生 VTT 字幕继续由播放器负责，弹幕不能挤占字幕轨道或把字幕转换为弹幕。
- 开关、密度、字号、透明度、区域和时间偏移通过平台原生设置面板操作，避免大面积玻璃覆盖视频。

<a id="history-dandanplay-28293843--43-pip--airplay"></a>
### 4.3 PiP / AirPlay

首版自绘弹幕只在 Doki 的正常播放宿主显示。PiP 或远端 AirPlay 不承诺携带弹幕，仍保留视频与支持的原生字幕；回到 App 后重新按媒体时钟定位。不为弹幕引入视频烧录或重编码。

这是一项明确能力边界，不影响“首版含观看弹幕”的交付要求。界面只在相关模式中说明，普通播放不反复提示限制。

<a id="history-dandanplay-28293843--5-内部接口草案"></a>
## 5. 内部接口草案

规范及示例位于 [API_CONTRACTS](HISTORY.md#history-api-contracts-0be506d5)，路由计划为：

- `GET /v1/episodes/{id}/danmaku/mapping`：获取映射状态，读取不触发无界搜索。
- `POST /v1/episodes/{id}/danmaku/searches`、`GET /v1/danmaku/searches/{id}`：用户发起候选搜索，任务有界且可复用。
- `PUT /v1/episodes/{id}/danmaku/mapping`：带 expectedRevision 保存选择。
- `POST /v1/playback/sessions/{id}/danmaku/loads`、`GET /v1/danmaku/loads/{id}`：按需取数/缓存，返回规范化数据或受控内容资源。
- `PUT /v1/episodes/{id}/danmaku/timing`：按 mediaId 保存时间偏移；设置型写入幂等。
- `PATCH /v1/preferences/danmaku`：显示偏好，版本化更新。

用户首次开启时允许先显示“正在准备弹幕”，视频继续播放；配置未完成或候选错误时入口能恢复操作。

<a id="history-dandanplay-28293843--6-验收与凭据准备"></a>
## 6. 验收与凭据准备

先用自造 fixture 完成渲染：0s/长集、密集文本、滚动/顶/底、未知模式、非法 p、超大 ID、重复 cid、极端文本、倒序数据。随后用 Doki 自己的应用凭据验证真实请求和 TV 播放。

必测：签名固定向量、query 不参与签名、302 与跨域头处理、配额/业务错误、Bangumi 映射缺失、手动修正、暂停/seek/倍速/切源/切集/后台恢复、字幕保留、PiP/AirPlay 降级、无凭据状态。

配置项为 `DANDANPLAY_APP_ID`、`DANDANPLAY_APP_SECRET`，见根目录 [.env.example](../.env.example)。凭据未配置时相关真实接口验收保持待验证；文档和 fixture 开发可以继续，不借用其他项目凭据。

<a id="history-dandanplay-28293843--7-官方参考与证据边界"></a>
## 7. 官方参考与证据边界

- [官网](https://www.dandanplay.com/)：服务身份与对外署名。
- [开放网络指南](https://doc.dandanplay.com/open/)：应用认证、调用约定和缓存。
- [Swagger JSON](https://api.dandanplay.net/swagger/v2/swagger.json)：当次请求字段、响应与精度。
- [变动日志](https://doc.dandanplay.com/open/changelog.html)：额度机制与接口更新。

本方案使用只读弹幕能力；发送、账号体系和收费商业使用不自动进入范围。以后扩展前单独核对当时权限和额度。当前没有真实 API 请求成功、实播或性能达标证据。

<a id="history-dandanplay-28293843--8-当前实现状态2026-10-30"></a>
## 8. 当前实现状态（2026-10-30）

DAN-002 的 TV 自造 fixture 渲染已在模拟器落地：`DokiDanmaku` 提供时间索引/确定性密度采样/偏移语义，tvOS 宿主用 `CADisplayLink` 读取 AVPlayer 媒体时间，暂停冻结、seek 后重新定位；播放器设置使用 tvOS 原生 Toggle/Picker/自定义 ChoiceChip（tvOS 没有 SwiftUI Slider），支持开关、密度、字号、透明度、区域、模式和时间偏移。fixture 明确标注自造，不冒充弹弹play数据。

仍未完成：DAN-001 真实签名/302/额度/候选映射、DAN-003 真实取数与 TV 录屏、真实 int64 fixture、字幕避让的真机验证，以及 PiP/AirPlay 边界测试。本轮没有 Doki AppId/AppSecret，真实接口状态保持未验证；真实源视频画面因内容安全原因未保留。真实渲染能力不能由本轮 fixture 截图替代验收。


<a id="history-document-20e3f645"></a>

## 原文件：docs/参考实现与数据源接入.md

<a id="history-document-20e3f645--参考实现与数据源接入"></a>
# 参考实现与数据源接入

> 2026-11-03 ADR-047/048：当前独立tvOS直连，指定online.json全部源保留，不因广告禁用；历史“有限启用/Hub统一解析”的记录不再是当前运行要求。TV-DIRECT-001使用SwiftSoup 2.14.3（MIT）独立实现原生HTTP/HTML/有界JSONPath，许可证随App打包，未复制Android网页执行层；局部实际结果见CURRENT_STATE/WORK_LOG。

> 更新：2026-10-29。本文保留源码核对和源格式事实，当前实施依据为 [v0.4](HISTORY.md#history-doki-v0-4-207367d7) 与 [Apple 原生设计规范](HISTORY.md#history-apple-native-ui-df35de7f)。
> 用户指定：特别喜欢 izuko-tv 的界面与动画；可使用 MajoSissi/animeko-source 的数据源。
> 2026-10-30 最新四图：货架横幅的触发、焦点行停位、换卡、返回和分轨时序先对齐 izuko；其他页面仍独立设计。旧 Liquid Glass 要求已被平面控件/持续磨砂更新，见当前设计规范。
> 最新平台范围：首版只做 Apple TV / tvOS + 必要 Hub；本文保留的三端对比属于后续研究，不要求当前实现 iPhone/Mac 客户端。
> 本次完成 GitHub 源码和订阅格式核对、方案更新。没有运行 Android 应用、对照全部页面录屏，也没有访问源站验证视频解析或三端实际播放。

<a id="history-document-20e3f645--1-三个参考库的分工"></a>
## 1. 三个参考库的分工

| 参考库 | Doki 采用的方向 | 实现方式 |
|---|---|---|
| [GrahamZen/izuko-tv](https://github.com/GrahamZen/izuko-tv) | 交互机制参考：内容连续性、背景保持、动画取消、焦点恢复 | 提取解决的问题，由 Doki 独立设计原生布局/材质/动效；当前按 TV 录屏验收，其他平台仅作后续研究 |
| [open-ani/animeko](https://github.com/open-ani/animeko) | 条目级源查询、浏览与匹配分层、稳定资源身份、临时地址解析与上下文隔离 | Hub 统一 provider 契约；针对选定配置核对上游执行语义 |
| [MajoSissi/animeko-source](https://github.com/MajoSissi/animeko-source) | 首选在线规则集合 | 首版适配 `dist/online.json` 的已测规则，固定版本、有限启用、可回滚 |

Animeko 的源规则与资源模型不直接充当 Doki UI；在线源集合也不替代 Bangumi/TMDB 元数据 API。当前 TV 的发现、追番、日历、搜索、详情/选集、播放器和设置需要实际实现；其他客户端后置。

<a id="history-document-20e3f645--2-本次核对版本"></a>
## 2. 本次核对版本

| 仓库 | 当次 main 的版本 |
|---|---|
| izuko-tv | `9d9cba2ad0ef7e443ffa3542cee91fba345edafa` |
| animeko | `8ca97e5d54f9a97dddb1a4fb2ec89d411e1b7802` |
| animeko-source | `d2f58217e6614c2e279d6f461e278d665c2b234b` |

以下固定链接用于复查当次观察，后续上游更新不自动改变 Doki 行为。订阅正式导入时另外保存原始字节摘要、来源和抓取时间。

<a id="history-document-20e3f645--3-izuko-tv已核对的动效实现"></a>
## 3. izuko-tv：已核对的动效实现

主要源码目录为 `app/shared/ui-tv/src/commonMain/kotlin/ui/`。

| 已读文件 | 观察到的行为 | Doki 的交付要求 |
|---|---|---|
| [TvNativeHeroTimeline.kt](https://github.com/GrahamZen/izuko-tv/blob/9d9cba2ad0ef7e443ffa3542cee91fba345edafa/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/tv/nativeview/TvNativeHeroTimeline.kt) | 货架、底色、内容、文字分轨运行；中途反向从当前进度继续 | Hero 为可中断状态机，避免连按导致旧动画完成后覆盖新状态 |
| [TvNativeHeroStage.kt](https://github.com/GrahamZen/izuko-tv/blob/9d9cba2ad0ef7e443ffa3542cee91fba345edafa/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/tv/nativeview/TvNativeHeroStage.kt) | 将 Hero 时间线、压黑策略、文字与背景状态组合 | 背景、标题、当前选择都属于同一内容 revision，异步完成时校验身份 |
| [TvNativeBackdropView.kt](https://github.com/GrahamZen/izuko-tv/blob/9d9cba2ad0ef7e443ffa3542cee91fba345edafa/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/tv/nativeview/TvNativeBackdropView.kt) | 新旧图层交叉过渡、清晰度升级、点击压暗、背景与转场层交接 | 旧图保持到新图可用；焦点快速移动取消过期加载，缺图可降级 |
| [TvNativeWallFocus.kt](https://github.com/GrahamZen/izuko-tv/blob/9d9cba2ad0ef7e443ffa3542cee91fba345edafa/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/tv/nativeview/TvNativeWallFocus.kt) | 点开时卡片淡出、背景变清晰；返回倒放；等待清晰图有上限，返回可取消点开 | 点击立即反馈，转场有期限；缺图或提前取消时正确进入/恢复页面 |
| [TvNativeCardView.kt](https://github.com/GrahamZen/izuko-tv/blob/9d9cba2ad0ef7e443ffa3542cee91fba345edafa/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/tv/nativeview/TvNativeCardView.kt) | 缩放、抬升、标签亮度由聚焦进度驱动；详情进出期间保持聚焦外观 | 导航暂时移交焦点时卡片保持外观，返回不先缩小再放大 |
| [TvNavigationSideRail.kt](https://github.com/GrahamZen/izuko-tv/blob/9d9cba2ad0ef7e443ffa3542cee91fba345edafa/app/shared/ui-tv/src/commonMain/kotlin/ui/foundation/session/TvNavigationSideRail.kt) | 侧栏聚焦展开，文字与羽化底衬呈现；侧栏有进入方向约束 | 侧栏展开不抢内容焦点，离开后回到原条目 |

同时查看了 `TvNativeWallStyle.kt`、`TvPosterWall.kt` 和 `TvNativeWallOpenEffects.kt`，确认焦点样式、页面底色与返回恢复具有独立职责。上游实现和功能仍在变化，本次不是整仓逐文件审计。

<a id="history-document-20e3f645--31-hero-原型的时序起点"></a>
### 3.1 Hero 原型的时序起点

下列数值来自固定版本 HeroTimeline；REWORK-006 按最新要求采用不压黑的磨砂模式进出时序。焦点滚动和详情仍由 tvOS 公开能力实现，未运行 Android 对照录屏，不能宣称逐帧一致。

| 阶段 | 上游时长与先后 |
|---|---|
| 进入时货架弱化 | 150ms，与底色轨同时开始 |
| 底色轨进入 | 压黑时 300ms；其他情况 150ms |
| 背景内容进入 | 底色轨结束后 400ms |
| 文字进入 | 内容起步后延迟 100ms，再运行 300ms；中断恢复时可省去延迟 |
| 退出时文字与背景 | 同时收起：文字 150ms，背景 250ms |
| 退出后货架与底色恢复 | 背景收起后开始：货架 250ms，底色 350ms 或 250ms |

Doki 不把“每次焦点变化都先黑屏”作为要求。背景等待策略、旧图保持和 Hero 压黑轨分别处理；先保证条目身份和焦点稳定，再比较观感。

<a id="history-document-20e3f645--32-后续多平台研究当前只实施-tv"></a>
### 3.2 后续多平台研究（当前只实施 TV）

| 平台 | 保留的体验 | 适配方式 |
|---|---|---|
| Apple TV | 货架选择、内容连续性、详情进出与返回保持 | 系统标签导航/焦点起步；遥控器方向、确认、返回和长按分别验证 |
| iPhone | 背景和内容层次、卡片到详情的连续性、选集反馈 | 触控点击/按压触发；保留原生 TabView 与手势返回，不模拟持续遥控器焦点 |
| Mac | 同一内容视觉语言、背景切换、卡片反馈、详情连续性 | 指针悬停和键盘选择分别处理，原生侧栏与窗口自适应，不强制全屏 TV 排版 |

内容连续性与可取消交互是首版质量要求，具体布局和动效按 Doki 当前设计规范。自动预告片和额外主题仍后置；系统导航与自绘效果协调，避免重复缩放。

<a id="history-document-20e3f645--33-必须覆盖的动画回归"></a>
### 3.3 必须覆盖的动画回归

上游的 [TvNativeCardFocusHoldTest.kt](https://github.com/GrahamZen/izuko-tv/blob/9d9cba2ad0ef7e443ffa3542cee91fba345edafa/app/shared/ui-tv/src/androidDeviceTest/kotlin/ui/foundation/tv/nativeview/TvNativeCardFocusHoldTest.kt) 验证焦点返回时外观不回缩；[TvNativeHeroTitleHandoffTest.kt](https://github.com/GrahamZen/izuko-tv/blob/9d9cba2ad0ef7e443ffa3542cee91fba345edafa/app/shared/ui-tv/src/androidDeviceTest/kotlin/ui/foundation/tv/nativeview/TvNativeHeroTitleHandoffTest.kt) 验证标题在过渡层交还时恢复可见。Doki 采用相应行为作为自己的验收场景：

1. 连续切换多张卡，停止后背景、Logo/标题和操作按钮属于最后一张。
2. 图片晚到、请求失败或缺 Logo 时，不闪空、不回退到已离开的条目。
3. 动画进行一半按返回或改方向，从当前视觉状态恢复，不累加过时 completion。
4. 从详情页返回，原卡片和货架滚动位置恢复，卡片不先回缩再放大。
5. 标题交接期间不会双重显示，也不会永久消失。
6. 浅/深色、减少动态效果、减少透明度与低性能设备均有可用状态。

<a id="history-document-20e3f645--4-animeko采用的资源与解析语义"></a>
## 4. Animeko：采用的资源与解析语义

已核对当次 [MediaSource 文档](https://github.com/open-ani/animeko/blob/8ca97e5d54f9a97dddb1a4fb2ec89d411e1b7802/docs/contributing/code/media/media-source.md)。其关键约束包括条目级查询、浏览与自动匹配分层、稳定 mediaId、播放时再解析短期地址，以及接口凭据与视频请求头分开。

Doki 对应 `search → listEpisodes → resolve`，把稳定资源、短期解析和播放会话分离。某个源不能自动匹配不等于不能手动浏览；源返回的默认清晰度是配置提示，不直接作为播放器真实能力徽章。

订阅规则执行语义仍需按具体格式测试。本次没有运行 Animeko 引擎，也没有宣称 TypeScript 适配器已与其结果一致。

<a id="history-document-20e3f645--5-animeko-source输入与观察"></a>
## 5. animeko-source：输入与观察

首选 [固定版本 online.json](https://github.com/MajoSissi/animeko-source/blob/d2f58217e6614c2e279d6f461e278d665c2b234b/dist/online.json)，同时核对了 [README](https://github.com/MajoSissi/animeko-source/blob/d2f58217e6614c2e279d6f461e278d665c2b234b/README.md)、`scripts/config.js` 与 `source/online/ani-yuan.json`。

| 当次快照事实 | 结果 |
|---|---|
| 外层结构 | `exportedMediaSourceDataList.mediaSources` |
| 规则条数 | 63 |
| factoryId / version | 全部为 `web-selector` / `2` |
| 源 ID | 条目未提供统一 `id`，需 Doki 维护内部身份 |
| subjectFormatId | `a` 41 条、`indexed` 21 条、`json-path-indexed` 1 条 |
| channelFormatId | `index-grouped` 59 条、`no-channel` 4 条 |
| 许可记录 | 根目录未见 LICENSE，GitHub 元数据未识别主许可证；规则来自多个上游集合 |

这些数据只描述当次配置，不代表存活源数量或成功率。README 的代理订阅地址不自动列入信任链；先使用官方仓库固定版本。

<a id="history-document-20e3f645--51-首版适配面"></a>
### 5.1 首版适配面

| 配置字段或行为 | 处理要求 |
|---|---|
| 外层、factoryId、version | 识别版本和未知工厂；给出可查看的兼容性状态 |
| `searchUrl`、`rawBaseUrl`、关键词配置 | 正确编码变量、处理相对地址；不将整份 JSON 作为可执行脚本 |
| `subjectFormatId`、`selectorSubjectFormat*` | 从实际启用格式选配置；CSS 与 JSONPath 各自测试 |
| `channelFormatId`、`selectorChannelFormat*` | 保留线路身份、顺序和剧集归属；格式名与配置对象按上游语义映射 |
| 季/集正则与命名捕获组 | 检查 Kotlin/Java 正则与 JS 的差异；不支持的表达式明确报告 |
| `matchVideo`、嵌套 URL 和 iframe 页面 | 有界解析，HTTP 优先、必要时浏览器；按捕获语义识别地址，禁止无限递归 |
| Cookie、Referer、User-Agent | 站点会话隔离、视频域名授权；凭据不盲目跟随跨域请求 |
| `requestInterval` | 同源请求共享节流与并发边界，交互请求优先于预热 |
| tier / channelTiers / 缺省值 | 已提供则保留，缺省则使用明确回退；配置排序与真实健康度分别维护 |
| 清晰度、语言等默认配置 | 作为候选提示，实播探测后再确认 |

CSS 选择器可能依赖原解析器的扩展语义，不能保证浏览器 `querySelector` 原样可用。相对地址、空字段和缺省对象也要进入 fixture，不能只对一个成功样本做字符串转换。

<a id="history-document-20e3f645--52-无源-id-的更新规则"></a>
### 5.2 无源 ID 的更新规则

1. 首次导入为条目分配内部 providerId，保存订阅来源、初始 origin、名称、配置摘要和身份线索。
2. 新快照用已有注册信息匹配原条目；普通规则修复只更新 revision，不改变 providerId。
3. 名称/域名/模板大改、重复候选或匹配不唯一时标记待确认，不按数组下标或名称强行继承。
4. 临时 CDN 域名不参与稳定身份；配置全文摘要用于版本，不作为永久 providerId。
5. 保留用户启停、选线、映射和健康记录；订阅更新不静默覆盖人工修正。

<a id="history-document-20e3f645--53-导入与启用步骤"></a>
### 5.3 导入与启用步骤

```text
指定仓库固定版本
  → 拉取并保存来源 / 版本 / 原始摘要
  → 结构解码与兼容性检查
  → 内部稳定身份注册 / 更新差异
  → 显示规则及 disabled / 待验证状态
  → 筛选 1～2 个候选源
  → fixture 回放与真实搜索 / 解析 / relay / seek 验证
  → TV 实际播放验收
  → 标记当前环境可用，再逐步扩展
```

不读取 `dist/all.json` 或 `dist/bt.json`。更新不在未验证时替换正在播放会话的请求上下文；已验证快照可回滚。导入成功、搜索成功、解析成功与实际可播放分别记状态。

<a id="history-document-20e3f645--6-交付影响与尚未验证项"></a>
## 6. 交付影响与尚未验证项

指定订阅的基础适配保留在首批源任务；当前 TV 原生界面、Liquid Glass 与弹弹play弹幕按 ROADMAP 交付，iPhone/Mac 不实施。旧 M0/M2 排期与“izuko-tv 风格复现”定位已被 v0.4 取代。

下一阶段验证源站和真实播放器后，才确定默认启用的源。不需要用户再手工整理一个源库，但用户仍可指定常看的条目以增加样本代表性。

Animeko/izuko-tv 的仓库元数据标识 AGPL-3.0；Doki 独立实现。指定订阅是多方聚合，公开打包/再分发前按实际条目来源核对授权，不假定同一个仓库许可证覆盖所有输入。本地方案和适配设计继续推进。

本次没有导入到运行中的 Hub，没有执行源站脚本，没有真实账号授权或视频播放；63 条规则不能作为已完成接入的交付数字。

<a id="history-document-20e3f645--7-2026-10-30-实际适配与单源技术验证"></a>
## 7. 2026-10-30 实际适配与单源技术验证

本轮固定下载 `dist/online.json`，sha256 为 `7e54969e4d8de3535242927af3c27e09a8e8d47f65ab9649a84a2163c975535c`，仍为 63 条 `web-selector`/v2 规则。只适配了其中一条，不批量启用。

| 项目 | 实际结果 |
|---|---|
| 内部 provider ID | `yinghua`（樱花动漫）；不是上游 ID |
| 配置入口 | `https://www.yinghua2.com`，实际重定向到 `www.yinghuabb.com` |
| 条目搜索 | `.title > a` 在真实搜索页命中“葬送的芙莉莲” |
| 章节 | `.playlist .stui-pannel__head > h3.title` + `.stui-content__playlist`，按线路和 `第…集` 解析 |
| 播放页 | `player_aaaa` 的 `encrypt: 0`，`url` 为真实 HLS master |
| 媒体校验 | master/media playlist 200；首分片 206/TS（首字节 0x47） |
| Hub relay | 签名 session/resource、URI 重写、Range/HEAD、坏签名 403 |
| TV 实播 | 模拟器 AVPlayer 经 Hub relay 起播、seek、退出/重开续播；**不是真机完整集** |
| 内容安全 | 真实流在约 03:03 出现第三方赌博广告，不能作为产品源或公开部署 |

实现位置：`Server/src/providers/yinghua.ts`、`safe-fetch.ts`、`Server/src/media/relay.ts`、`Server/src/api/routes/source-preview.ts` 与 `media-relay.ts`。provider 使用固定常量和最小规则字段；完整快照只在本机 `.local` 保留，不假设聚合库许可覆盖全部条目。

未完成：无上游 ID 的稳定注册表/更新差异/回滚；没有浏览器解析路径，`encrypt=3` 明确拒绝；只验证一个源，第二源、真实电视、长期健康和内容授权未通过。真实源画面和原始抓取媒体不进入仓库；技术结果以脱敏日志和 summary 记录。


<a id="history-document-20e3f645--2026-10-30--rework-006-补充核对"></a>
## 2026-10-30 · REWORK-006 补充核对

通过 GitHub 文件工具重新读取固定版本 `9d9cba2ad0ef7e443ffa3542cee91fba345edafa` 的 TvNativeHeroTimeline、TvNativeHeroStage、TvNativeRowWallView、TvNativeWallFocus、TvNativeWallBackdropView。确认 Hero 中焦点换卡直接更新预览、详情返回保留 Hero、无压黑模式采用 150/400/100+300ms 进入和 150/250+250ms 退出。WallFocus 的二次确认还有整屏对焦及卡片 200ms 淡出；本批保留卡片/简介 200ms 淡出与 400ms 交接，按用户“背景一直磨砂”保留磨砂底层和 tvOS 系统详情转场，没有启用整屏去磨砂。未运行 Android 应用或进行两平台逐帧比较。来源许可证仍按上文 AGPL-3.0 记录。


<a id="history-document-20e3f645--2026-11-01--net-002-网络参考复核"></a>
## 2026-11-01 · NET-002 网络参考复核

本轮固定读取 izuko `b77f8688f28836681514ecd6363bb7945a1f3bfd`（与上文动效研究的旧版本分开记录）：

| 源码 | 已核对机制 / Doki 采用边界 |
|---|---|
| [TmdbImageEndpoints.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/data/network/TmdbImageEndpoints.kt) / [图床清单](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/tmdb-image-hosts.json) | `images.tmdb.org` 优先、`image.tmdb.org` 备用；上游运营商拨测结论不是 Doki 实测。本轮仅用主机代理网络验证同一小图内容一致。Doki 图片层独立实现延时竞速和共享缓存身份。 |
| [TmdbSubjectMapRepository.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/data/network/TmdbSubjectMapRepository.kt) | 本地表优先、后台更新、失效保留、拒绝异常缩水；Doki 沿用自己的 6 小时周期、三个固定入口与格式校验。 |
| [RepoHostedList.kt / GitHubFileSources](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/foundation/RepoHostedList.kt) | 上游依次用 testingcf/gcore/cdn jsDelivr 和 GitHub raw。Doki 本机 gcore 成功、cdn 返回 403，内置 gcore/testingcf/raw，间隔 500ms 启动。没有接可远端修改的任意代理模板。 |
| [BangumiRoutingFeature.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/foundation/BangumiRoutingFeature.kt) / [BangumiRoute.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/foundation/BangumiRoute.kt) | 官方/ECH/自建/镜像能力分开；凭据过滤、短连接/读超时、非官方线路粘性。Doki 本轮仅将既有前置总预算 6s 减为 3s 并修复自动模式图片备用；不是照搬上游的连接/读超时参数。 |
| [BangumiEch.kt](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/app-data/src/commonMain/kotlin/domain/foundation/BangumiEch.kt) | 官方 ECH 需要平台传输支持、地址与配置刷新；本批 tvOS 未实现，不把域名改写称为加密直连。 |

上游代码标注 AGPL-3.0；本批研究机制并独立写 Swift，没有复制 Kotlin、引入参考项目依赖或捆绑公开映射数据。映射仓库及图片各自授权条件仍按原记录处理。真实请求与局部回归见 CURRENT_STATE / WORK_LOG；本机代理网络成功不代表大陆裸网、Apple TV 真机或所有运营商可用。


<a id="history-document-20e3f645--2026-11-01--net-003-ech-实施来源与依赖"></a>
## 2026-11-01 · NET-003 ECH 实施来源与依赖

- [Go crypto/tls](https://pkg.go.dev/crypto/tls)：采用 EncryptedClientHelloConfigList、ECHRejectionError 与 ConnectionState.ECHAccepted，TLS 1.3、真实服务器名与系统根证书验证。实际 Go 版本 1.27.3，`Native/ECH/go.mod` 无外部模块。Go 标准库/vendor 的 BSD LICENSE 与 PATENTS 汇总随 App 的 GoRuntime-LICENSE.txt 分发；没有引入 OpenSSL、Conscrypt 或私有 Apple API。
- izuko ECH 机制、IP 数据与固定源码版本沿用上节列明的 `b77f8688f28836681514ecd6363bb7945a1f3bfd`；[地址清单](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/bangumi-ech-addresses.json) 仅提供公开 IP，运行时后台刷新 main 版本，始终真实域名 TLS 校验；没有打包上游 Kotlin 或参考项目凭据。
- 同机自有 Bgmori 的 `Native/ECH/main.go`、Go/C ABI 与构建实践作为可行性参照（当时文件最近提交 `c347152da01b5145f4cbd3e4dbada172cf326050`）。Doki 单独实现更窄的公开读取/搜索传输，没有移植物理网卡绑定、网页登录、Cookie 交换或其他客户端。
- 本机 tvOS 27.2 SDK 的 SecProtocolOptions.h 将 ECH 开关标为 API_UNAVAILABLE(tvos)。使用 Go 的 ios c-archive 模式配 tvOS SDK target，模拟器/设备 Mach-O slice 编译链接通过；Go 未声明独立 tvOS GOOS，真机运行与大陆网络仍需验收。新增构建依赖与边界见 Native/ECH。

协议、源码研究、主机 ECHAccepted、模拟器 UI、设备目标编译与真机运行分开记录，证据见 CURRENT_STATE / WORK_LOG。没有把公开映射表、上游素材或代码许可合并成同一个授权结论。


<a id="history-document-20e3f645--2026-11-01--nav-001-原生容器源码复核"></a>
## 2026-11-01 · NAV-001 原生容器源码复核

按用户“整体替换方案”要求重新查询 main；最新返回 `b77f8688f28836681514ecd6363bb7945a1f3bfd`。读取 RowWallView 的 dispatchKeyEvent、navigateVertical/Horizontal、resolvePending、onLayout，GridPage 的共享 stage/焦点停放，ExploreList 的原生回收/禁用自动滚动，StripView 的布局后定列，并复核 HeroStage/WallFocus 及实际 LICENSE.txt（AGPLv3）。代码依赖 Android 原生视图，不能直接用于 tvOS。

Doki 独立重写为 Swift/UIKit 的统一内容容器，采用稳定行列、待落点、可中断停位和原生焦点公共祖先；没有打包上游 Kotlin/资源或运行 Android。旧 SwiftUI 逐处补丁与定时恢复由本批替换，源码文件与机制对照见 [NAV-001](HISTORY.md#history-native-wall-migration-aec56666)。这不声称具备 izuko 的全部模式，也没有两平台逐帧一致性结论。


<a id="history-document-20e3f645--detail-004-详情人物与封面参考"></a>
### DETAIL-004 详情人物与封面参考

固定读取izuko `b77f8688f28836681514ecd6363bb7945a1f3bfd` 的 `app/shared/ui-subject/src/commonMain/kotlin/ui/subject/details/components/PersonCard.kt`、`app/shared/ui-tv/src/commonMain/kotlin/ui/subject/details/layout/SubjectDetailsTvPage.kt` 和 `api_v0.yaml`。人物采用紧凑头像/姓名/职责、详情链接；横幅按来源矩形过渡到完整封面。Doki独立实现Swift/UIKit图片交接、方形头像和原生人物导航，不引入Kotlin或上游素材。相关文件快照只保存在本地DETAIL-004/reference验证目录；协议以Bangumi官方接口定义为准，参考仓库API快照不作为实网证据。


<a id="history-document-20e3f645--detail-005-对照七图纠正"></a>
### DETAIL-005 对照七图纠正

继续读取本地固定izuko `b77f8688f28836681514ecd6363bb7945a1f3bfd` 的 `SubjectDetailsTvPage.kt`：3500～3688附近说明将图片/明暗/羽化作为整层变换、在同一份渐变描述上插值；5320～5355附近为评分直方图与评分摘要布局。Doki只参考机制与信息层级，以Swift/UIKit独立实现；没有把固定源码注释中的性能数字当成Doki实测，也不声称逐帧相同。新的复录与验收见DETAIL-005。


<a id="history-document-20e3f645--2026-11-03--detail-007-重新核对详情背景"></a>
## 2026-11-03 · DETAIL-007 重新核对详情背景

以固定提交[b77f8688f28836681514ecd6363bb7945a1f3bfd 的详情页](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/ui-tv/src/commonMain/kotlin/ui/subject/details/layout/SubjectDetailsTvPage.kt)及[模糊背景](https://github.com/GrahamZen/izuko-tv/blob/b77f8688f28836681514ecd6363bb7945a1f3bfd/app/shared/ui-tv/src/commonMain/kotlin/ui/subject/details/layout/TvDetailsBlurredBackdrop.kt)重新读取源码。确认固定清晰层、同图模糊层、连续背景进度、首屏底缘72%开始到末端88%擦除、450ms下翻/340ms返回及模糊准备成功后换入。上游还包含页面压暗、Android分页/焦点实现；本批只独立实现所需背景行为，未采用其压暗与Android容器，不把上游行为当tvOS运行证据。两文件头为AGPLv3，未复制Kotlin实现或素材到Doki。Doki取舍与证据见ADR-042、WORK_LOG的DETAIL-007。


<a id="history-document-20e3f645--2026-11-03--infra-001-刷新缓存与恢复机制研究"></a>
## 2026-11-03 · INFRA-001 刷新、缓存与恢复机制研究

通过GitHub读取当时main对应的固定提交`b77f8688f28836681514ecd6363bb7945a1f3bfd`，重点文件：TvPageRefresh.kt、TvCollectionAutoRefresh.kt、StaleKeyedFetcher.kt、StaleRefreshGate.kt、LocalFirstRefresh.kt、JsonFileCache.kt、AniImageDiskCache.kt、AsyncImageRetry.kt、WriteLocalFirst.kt、CollectionListRefresh.kt、RecentAiringScheduleCache.kt、SelectorMediaSourceEpisodeCacheRepository.kt、SubjectSearchHistoryRepository.kt、SettingsBackupCodec.kt、RecommendationCatalogRepository.kt及SubjectRecommendationsCache.kt。

研究结论：可借鉴按页动作注册/刷新与换批分开、仓库拥有合流任务、文件原子替换、磁盘LRU、失败退避、明确本地意图优先及片源页/临时解析分层。Doki独立实现Swift/TypeScript，不引入Kotlin、Android组件、Sketch磁盘格式或上游素材。未照搬进程内仅一次过期刷新、永久负缓存或包含Bangumi凭据的普通备份。源码事实不证明上游网络现状或Doki运行效果，实际范围见[INFRA-001](HISTORY.md#history-refresh-cache-sync-9e35544f)。


<a id="history-document-20e3f645--2026-11-03--infra-003-分资源刷新复核"></a>
## 2026-11-03 · INFRA-003 分资源刷新复核

再次读取当时main（仍为`b77f8688f28836681514ecd6363bb7945a1f3bfd`）：TrendsService.kt的磁盘热播首屏1小时、过期后台取数但不替换正在播放的轮播；RecommendationRepository.kt的成品12小时/候选6小时、画像/登录变化、首帧宽限、互斥重算；SubjectCollectionRepository.kt的分类首次进程访问/5分钟闸门及详情默认1小时；BangumiScheduleSource.kt实际直读路径为名册6小时/章节1天/规则月文件7天。AnimeScheduleRepository中的updatePeriod参数未使用，不能据此声称该路径每小时全量刷新。ExplorationPageViewModel的热播失败退避5秒翻倍至5分钟。

Doki保留自己的固定栏目/公开Bangumi模型，独立实现资源TTL、延后发布、失败隔离与系统退出；不把izuko的个性化推荐算法、Android Room/协程代码或手动菜单照搬入target。Doki的日历是既有星期放送资料读取，不宣称等价于izuko的逐集两周日历。具体差异和验证见INFRA-003/ADR-045。
