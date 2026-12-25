# Doki 三端生态协同与客户端开发方案（MULTI-PLATFORM-PLAN）

> **历史蓝图说明（2026-12-16 更新）**：本文为 2026-11-19 的三端总体设计蓝图；M0–M7 已实施落地，其中 **Doki Connect 与发送弹幕后续已全端移除**。当前有效规范与最新事实一律以 [PROJECT_SPEC](../PROJECT_SPEC.md) 和 [CURRENT_STATE](../handoff/CURRENT_STATE.md) 为准。

> 2026-11-19 · 基于 `38a733a`（origin/main）的仓库实际代码、[CURRENT_STATE](../handoff/CURRENT_STATE.md)、[PROJECT_SPEC](../PROJECT_SPEC.md)，以及本机 Xcode 27.2 / iOS 27.0、tvOS 27.0 运行时 / macOS 27.2.1 SDK 与硬件实况核对。
> 本方案**不只是把 tvOS 界面迁移到手机和电脑**，而是以「**共享同一颗核心引擎 + 释放 iPhone 17 / MacBook Air M2 独有能力（突破 tvOS 物理限制） + 三端局域网与家用服务器无缝接力协同**」为目标，涵盖三端互通生态的完整设计。
> §9 是交给执行模型的操作手册；实际功能/UI/验收规范以 [PROJECT_SPEC](../PROJECT_SPEC.md) 及 [ADR-154 / ADR-155](../architecture/DECISIONS.md) 为准。

---

## 1. 核心定位：为什么不只是迁移

如果只是把 TV 页面缩小搬到 iPhone 和 Mac，价值太低。三端硬件权限与交互完全不同——很多 **tvOS 物理做不到** 的事情，正是 iPhone 17 和 MacBook Air M2 的强项；同时三端还能反过来**互相补位**：

1. **硬件范围严格锁定你手头的设备，做深不做杂**：
   - **客厅端**：现有 Apple TV 4K（保护现有功能与 `verified` 回归基线，不倒退）。
   - **移动端**：基础版 **iPhone 17（`iPhone18,3`）**，6.3 寸 `1206×2622 @3x`（`402×874pt`，P3 色域，灵动岛；模拟器与真机 UDID 见 `simctl`/`devicectl`）。
   - **桌面端**：**2022 MacBook Air M2（`Mac14,2`）**，13.6 寸 Liquid Retina `2560×1664 @2x`（默认 `1470×956pt` / `1280×832pt`，16:10.4 刘海屏，60Hz，无风扇，24 GB 内存）。
   - **不做**：iPad、SE/mini/Pro Max 尺寸、Intel Mac、1x 非 Retina 屏。
2. **补齐 tvOS 物理做不到的 5 大 iPhone/Mac 独有能力**（详见 §3）：
   - **离线番剧 + 弹幕快照打包下载**（通勤/飞机无网照样看弹幕，联网后进度自动补回 Bangumi 与 `192.0.2.10:8790`）；
   - **`WKWebView` 隐式网页源嗅探引擎 + 帮电视「破盾投播」**（tvOS 物理缺少 `WebKit.framework`，手机和 Mac 替电视解出网页播放器流地址并中继投到客厅大屏）；
   - **实时发送弹幕 + 含弹幕合成截图分享 + 快捷吐槽评分**；
   - **Mac 专属：置顶无边框带弹幕迷你悬浮窗**（边写代码边看带弹幕番剧）、菜单栏 `MenuBarExtra`、本地 `.mp4`/`.mkv` 视频直挂弹幕、Spotlight (`⌘Space`) 搜番；
   - **iPhone 17 专属：桌面/锁屏 Widget + 灵动岛下载/播放进度 + `bgmlist` 追番开播推送**。
3. **打通三端深度协同（`Apple TV` ↔ `iPhone 17` ↔ `MacBook Air M2`）**（详见 §4）：
   - 在 [LocalWebRemoteServer.swift](../../App/tvOS/Services/LocalWebRemoteServer.swift) 与 [SyncServer/server.py](../../SyncServer/server.py) 基础上升级 **`Doki Connect`（Bonjour 自动发现 + 双向接力）** 与 **全状态同步**：做到手机/Mac 与客厅 Apple TV **一键接力流转当前画面和精确秒数**、把手机/Mac 变成**原生电视伴侣遥控台**（替电视打字搜番、换源、调弹幕时间轴、替电视发弹幕）、以及**人工选源记忆 / 弹幕匹配 / 屏蔽规则**三端自动共享。
4. **iPhone 播放器已通过 SDK 核对直接落定为 B 方案**：已核查 `iPhoneOS27.0.sdk` 的 `AVPlaybackUserInterfaceControllable.h`，确认其仅包含基础播放控制，无任何自定义工具栏/菜单扩展点且仅限 iOS 27（与 iOS 26.0 目标冲突），故直接排除 C 方案，锁定 B 方案（系统零件 + `UIButton.menu` 复用 tvOS 成熟的嵌套换源/弹幕菜单）。

---

## 2. 现状盘点：底座与耦合点

| 层 | 现有位置 | 复用策略 | 必须处理的技术耦合 |
|---|---|---|---|
| 领域与网络 | [DokiCore](../../Packages/DokiCore/Package.swift)（约 1.6 万行） | ✅ 直接复用 + 扩展 | 已声明 `.macOS(.v15)`，M1 补 `.iOS(.v26)`；参数化 `DirectBangumi.swift` 中写死的 `"personal tvOS"` / `"Doki TV"`；M5/M6 扩展弹幕发送接口与全状态偏好同步接口 |
| 媒体代理 / 播放状态 | [DokiPlayback](../../Packages/DokiPlayback/Sources/DokiPlayback/MediaProxy.swift) | ✅ 直接复用 + 扩展 | POSIX BSD socket 回环代理（已设 `SO_NOSIGPIPE`）在三端共用；M1 补 `.iOS(.v26)`；M6 增加可选局域网监听模式供手机/Mac 替 TV 中继 `WKWebView` 破盾流 |
| 弹幕调度 | [DokiDanmaku](../../Packages/DokiDanmaku/Sources/DokiDanmaku/DanmakuScheduler.swift) | ✅ 直接复用 | 纯 Swift 媒体时钟与轨道调度；M1 补 `.iOS(.v26)` |
| 业务模型（根目录） | `App/tvOS/*.swift` | ⚠️ 原子迁入 `DokiAppCore` | 其中 23 个文件（`AccountModel`、`CatalogModel`、`DiscoveryModel`、`DirectPlaybackModel`、`RefreshModel`、`ProgressSyncModel` 等）均为 `extension AppModel`，必须先解耦再随 `AppModel.swift` **一次性原子迁入** |
| 误放在界面目录的 4 个核心模型 | `App/tvOS/Screens/` & `Components/` | ⚠️ 必须一并迁入 `DokiAppCore` | ① [PlayerViewModel.swift](../../Packages/DokiAppCore/Sources/DokiAppCore/PlayerViewModel.swift)（660 行播放内核）② [LibraryModel.swift](../../Packages/DokiAppCore/Sources/DokiAppCore/LibraryModel.swift)（`LibraryEntry` 与派生逻辑，仅留 `LibraryCategoryMetrics` 在 tvOS）③ [AppModelProfile.swift](../../Packages/DokiAppCore/Sources/DokiAppCore/AppModelProfile.swift) ④ [PosterPreviewWall.swift](../../App/tvOS/Components/PosterPreviewWall.swift#L130-L173) 的 `preheatDetailChapters(_:)` |
| 视觉组件 | [DokiUI](../../Packages/DokiUI/Package.swift) | ⚠️ 多平台化 | 抽 `PlatformImage`（UIImage/NSImage）与屏幕 scale 注入；`DokiType` 用 `#if os(tvOS)` 保持电视固定大字号、`#if os(iOS) \|\| os(macOS)` 改动态字体；`accent(hex:)` 适配 `NSColor` |
| 弹幕绘制 | [DanmakuOverlayView.swift](../../App/tvOS/Screens/Player/DanmakuOverlayView.swift) | ⚠️ **iOS 直接复用**，Mac 重写 `CATextLayer` | 纯 UIKit 实现可直接给 iPhone 17 复用（增设视口自适应基准字号）；Mac 用 `NSView` + `CATextLayer` 复用池（含 3 条硬约束，§6.2） |
| ECH | build-ech-library.sh | ⚠️ 补切片 + 锁 `arm64` | 补 `iphoneos` / `iphonesimulator` 并对齐 `macos26.0`；`project.yml` 设 `ARCHS: arm64` 防 generic simulator 报 `x86_64` 链接失败 |
| 跨端服务 | [SyncServer/server.py](../../SyncServer/server.py) & [LocalWebRemoteServer.swift](../../App/tvOS/Services/LocalWebRemoteServer.swift) | ✅ 升级为三端协同中枢 | `SyncServer` 增加源记忆/弹幕映射/规则偏好同步；`LocalWebRemoteServer` 升级支持 Bonjour 发现、伴侣控制与双向接力信令 |

---

## 3. iPhone 17 与 MacBook Air M2 独有能力（tvOS 做不到的核心差异化）

以下 5 项能力全部纳入正式路线（M3–M7），而非模糊的「以后再说」：

### 3.1 离线番剧 + 弹幕快照下载缓存（Offline Downloads + Offline Danmaku）
- **为什么 TV 没有**：tvOS 没有持久本地存储空间保证（系统随时清理 Caches），也不存在离线通勤场景。
- **三端互补设计**：
  - 在基础版 iPhone 17 与 2022 Air M2 上支持单集勾选或「整季剩余未看一键缓存」。
  - **支持两类流离线**：MP4 直连/Range 并发下载为本地 `.mp4`；HLS（`.m3u8`）并发拉取经过 `HLSManifestFilter` 去广告后的全部 TS/fMP4 分片与解密 Key 落盘为本地可播离线包（复用 `AVAssetDownloadURLSession` 或本地受控下载器 + 回环代理本地文件映射）。
  - **弹幕与资料同包离线**：下载视频时自动快照保存该集的弹弹play `DanmakuTimeline`（含多来源计数与本集资源偏移）、封面剧照与章节信息。地铁/飞机断网时**照样边看边加载滚动弹幕**，离线看完后把观看进度与「已看」事件放进本地队列，恢复联网自动推给 Bangumi 与 `192.0.2.10:8790`。
  - **iPhone 17 灵动岛**：下载期间在灵动岛和锁屏实时展示进度、剩余话数与暂停/取消按钮。

### 3.2 `WKWebView` 隐式网页源嗅探引擎 + 「帮电视破盾投播」
- **为什么 TV 没有**：tvOS SDK 物理不含 `WebKit.framework`，只能跑静态 HTTP、原生加密和受限 `JavaScriptCore`（无 DOM/Cookie/环境验证），因此部分站点在 TV 上注定无法直解。
- **三端互补设计**：
  - iPhone 17 与 MacBook Air M2 内置无头静音 `WKWebView` 媒体嗅探器（`WebKitSourceSniffer`）：仅作为独立可选规则能力或常规解析失败后的**受控兜底通道**（挂载 `WKContentRuleList` 屏蔽广告与弹窗，拦截 XHR/Fetch/Resource 请求中的真实 `.m3u8`/`.mp4` 及配套 `Referer`/`Cookie`/`User-Agent`）。
  - **保持默认维护目录一致性**：不破坏现有 15 条随包直连规则的纯高速路径，需要浏览器环境的扩展规则通过字段显式声明 `requiresWebView: true`。
  - **帮电视破盾投播**：当用户在客厅 Apple TV 想看某部只有网页源能解的番时，在 iPhone 17 或 Air M2 上用 `WKWebView` 解出流地址后，点击**「由本机中继投播到 Apple TV」**——手机/Mac 的 `MediaProxyServer` 临时绑定局域网 IP 代理转发所需 `Referer`/`Cookie`，把可播 URL 推给客厅 Apple TV 直接开播。

### 3.3 实时发送弹幕 + 含弹幕高清截图分享 + 快捷吐槽
- **为什么 TV 没有**：遥控器打字体验差，且 tvOS 没有系统相册、`UIActivityViewController` 或剪贴板截图分享流程。
- **能力设计**：
  - **实时弹幕发送**：接入弹弹play 评论发送接口（`POST /api/v2/comment/{episodeId}`，带时间戳、滚动/顶部/底部模式、颜色），发送后**立即在本地调度器乐观上屏**，无需等刷新。iPhone 支持单手底部弹出紧凑发送条；Mac 支持播放时按 `Return` 快速呼出极简悬浮输入框、回车即发。
  - **一键截图（可选合成弹幕）**：通过 `AVAssetImageGenerator`（或精确视频帧采样）截取当前原始帧，并按用户开关决定是否用 `ImageRenderer`/`CGContext` 把当前时刻在屏弹幕合成为一张完整截图——iPhone 一键存相册/系统分享给朋友，Mac 一键进剪贴板（`⌘⇧S`）或存桌面。
  - **快捷短评与评分**：集末或退出时在手机/电脑弹出轻量入口，可顺手改评分（1–10 分）和写一段 Bangumi 短评/吐槽。

### 3.4 MacBook Air M2 专属桌面生产力追番
- **带弹幕的置顶无边框迷你悬浮窗（Floating Danmaku Window）**：macOS 系统原生 PiP 窗口不支持挂载自定义弹幕渲染层。Doki Mac 提供独立「迷你悬浮模式」（`NSWindow.level = .floating`、无标题栏、可贴屏幕四角吸附缩放），让你在 13.6 寸 Air M2 上**一边写代码/看文档，一边看带有完整滚动弹幕的小窗番剧**。
- **顶部菜单栏常驻助手（`MenuBarExtra`）**：不占 Dock 空间即可快速下拉查看「今日放送更新」「最近继续观看一键续播」「三端 Sync 状态与 Apple TV 当前播放」。
- **本地视频直接挂载弹幕**：把硬盘/NAS 里的 `.mp4` / `.mkv`（`AVFoundation` 原生支持容器内直接播放）或下载好的文件拖入 Doki Mac，自动通过文件名匹配（或手动选集）拉取 Bangumi 资料与弹弹play 弹幕实时叠加播放。
- **Spotlight 检索（`CoreSpotlight`）**：把「我的追番」和「播放历史」索引进 macOS Spotlight，随时 `⌘Space` 搜番名直达详情或续播。

### 3.5 iPhone 17 专属移动与锁屏生态
- **桌面 / 锁屏小组件（`WidgetKit`）**：小尺寸显示「最近续播」一键直达；中尺寸显示「今日放送时刻表（`bgmlist` 北京时间）」，点击直接跳到该番详情。
- **追番开播本地提醒（`UNUserNotificationCenter`）**：根据 `bgmlist` 精准周播时间与「我的追番 → 在看」列表，在番剧开播准点（或延迟 30 分钟熟肉窗口，用户可调）推送本地通知提醒。
- **灵动岛与锁屏实时控制（`ActivityKit` + `MPNowPlayingInfoCenter`）**：后台听番/PiP 或离线下载时，灵动岛展示实时状态。

---

## 4. 三端深度互联与互相适配方案（`Apple TV` ↔ `iPhone 17` ↔ `MacBook Air M2`）

三端不是孤立的三座孤岛，而是通过 **「局域网实时发现与控制（`Doki Connect`）」+「家用服务器全状态同步（`192.0.2.10:8790`）」+「Apple 原生 Handoff」** 结成一个整体：

```mermaid
flowchart LR
    TV["Apple TV 4K<br/>（tvOS 26+）"] <-->|"Doki Connect (Bonjour _doki._tcp)<br/>接力流转 · 伴侣遥控 · WKWebView中继投播"| IOS["基础版 iPhone 17<br/>（iOS 26+）"]
    TV <-->|"Doki Connect"| MAC["2022 MacBook Air M2<br/>（macOS 26+）"]
    IOS <-->|"Apple Handoff (NSUserActivity)<br/>+ Doki Connect"| MAC
    TV <-->|"进度 / 选源记忆 / 弹幕映射 / 屏蔽词"| SYNC["家用 Ubuntu SyncServer<br/>192.0.2.10:8790"]
    IOS <-->|"LAN / WireGuard"| SYNC
    MAC <-->|"LAN / WireGuard"| SYNC
```

### 4.1 局域网 `Doki Connect`（基于现有 `LocalWebRemoteServer` 升级，保留网页向后兼容）
仓库里已经有了 [LocalWebRemoteServer.swift](../../App/tvOS/Services/LocalWebRemoteServer.swift)（目前提供扫码后的简陋 HTML 网页）。我们把它的能力升级为三端原生双向协议，同时保留原有网页入口给访客使用：
- **零配置自动发现**：tvOS 端广播 Bonjour 服务 `_doki._tcp`（可通过 `NWBrowser` 在 iPhone 17 / Air M2 自动发现，配对一次后把 token 存入钥匙串，**之后打开 App 即自动连上客厅电视，无需每次扫码**）。
- **三端跨屏一键接力播放（Handoff & Cast）**：
  - **iPhone / Mac → Apple TV**：下班回家或电脑看到一半，点播放器右上「投送到客厅电视」，直接把 `subjectID`、`episodeID`、当前线路 `sourceID`、弹幕偏移和精确秒数发给 TV；TV 收到后立即在对应秒数起播并自动暂停手机/电脑。
  - **Apple TV → iPhone / Mac**：当客厅电视正在播放时，iPhone 17 与 Air M2 的发现页顶部或工具栏自动亮出横幅「客厅 Apple TV 正在播放《xxx》第 N 话 · 12:15」，点击**「接力到本机继续看」**即拉取同一集与当前秒数在本机起播，同时自动暂停电视（方便夜深转场卧室或电脑继续看）。
  - **iPhone 17 ↔ MacBook Air M2**：额外注册 Apple 原生 `NSUserActivity` Handoff，手机和 Mac 靠近时系统 Dock / 应用切换器直接浮现图标一键接力。
- **原生「电视伴侣遥控台」（彻底取代扫码网页）**：
  - 在 iPhone 17 / Air M2 发现 TV 在线时，可随时拉开伴侣遥控面板：
    1. **代电视输文字搜番**：手机/电脑键盘直接搜并让电视跳到目标页；
    2. **代电视选源与换线**：直接在手机/电脑上帮电视切换当前集线路（包括用手机/Mac 的 `WKWebView` 替电视破盾解流后推给 TV 播）；
    3. **直播间式弹幕控制台**：不打断电视画面，直接在手机上滑动调电视端的弹幕密度/字号/时间轴偏移（±0.5s），甚至直接**用手机打字替电视往屏幕上发弹幕**；
    4. **一键同步三端凭据**：在 Mac 或 iPhone 上配好 Bangumi Token / TMDB / 弹弹play 密钥 / 自定义片源规则 JSON 后，局域网一键下发给另外两台设备保存，无需对着电视遥控器输入一长串 Token。

### 4.2 家用服务器 `192.0.2.10:8790` 全状态同步升级
目前 [SyncServer/server.py](../../SyncServer/server.py) 已实现按 Bangumi 账号（`bgm:<id>`）隔离的「播放进度 + 播放历史」增量同步。在此基础上扩充一个轻量表/端点 `/v1/sync/preferences`（同样零第三方依赖、SQLite WAL + LWW 时间戳合并），同步以下 4 类高价值状态：
1. **人工选源记忆（`ManualSourceMemory`）**：在电脑/手机上帮某部番锁定了某站特定线路或集数修正，电视打开同部番直接复用，不用再手动找一遍；
2. **弹幕匹配修正（`DanmakuMapping`）与分集偏移**：在任意一端手动修正过弹幕匹配或调过「-2.5 秒」时间轴，另外两端立刻同步一致；
3. **弹幕屏蔽词、正则规则与自定义源订阅 URL**：手机/Mac 端导入的屏蔽正则与片源目录同步给电视；
4. **防干扰隔离**：三端分别保留各自平台的视觉设置（例如电视大字号、手机省流档、Mac 浅/深色），**不跨端覆盖UI偏好**。

---

## 5. 共享内核架构（先解决已有代码的 5 个阻塞点）

```mermaid
flowchart TD
    subgraph Shells["三端原生外壳 + 独有系统扩展"]
        TV["App/tvOS<br/>焦点墙 · AVKit工具栏菜单 · TopShelf · Doki Connect广播"]
        IOS["App/iOS（基础版 iPhone 17）<br/>TabView · B方案播放器 · WKWebView嗅探 · 离线包 · Widget/灵动岛"]
        MAC["App/macOS（2022 Air M2）<br/>SplitView · AVPlayerView · 悬浮小窗 · MenuBarExtra · 本地弹幕"]
        SH["App/AppleShared<br/>iOS+Mac共用视图 · WKWebView嗅探器 · 离线下载管理器 · DokiConnectClient"]
    end
    subgraph Pkg["Packages（全平台共享）"]
        APP["DokiAppCore（新）<br/>AppModel及其23个扩展 · PlayerViewModel · LibraryModel<br/>PlatformEnvironment 注入协议"]
        UI["DokiUI（多平台）<br/>主题token · ArtworkLoader · PlatformImage · 动态字体"]
        CORE["DokiCore"]
        PB["DokiPlayback"]
        DM["DokiDanmaku"]
    end
    TV --> APP
    IOS --> SH --> APP
    MAC --> SH
    IOS --> APP
    MAC --> APP
    APP --> CORE
    APP --> PB
    APP --> DM
    TV --> UI
    SH --> UI
    UI --> CORE
```

### 5.1 修正的目录拆分与资源管理
1. **`Packages/DokiAppCore`（新建）**：
   - 先分批迁入独立类型：`TVUserProfile`、`ServiceConnectionCheckModel`、`CreditDetailModel`、`DiscoveryBrowseModel`、`BangumiLoginFlowModel`、`CatalogLibraryModel`、`RealSourceClient`、`PlayerViewModel`。
   - 再解耦并**一次性原子迁入** `AppModel.swift` + 全部 23 个业务 `extension AppModel` + `LibraryModel`（数据部分，仅 `LibraryCategoryMetrics` 留 tvOS）+ `AppModelProfile` + `PosterPreviewWall.swift` 中的 `preheatDetailChapters(_:)`。
2. **`PlatformEnvironment` 必须补齐的 2 个关键协议**（解开隐式反向依赖）：
   - **`ArtworkCacheControlling`**：桥接 `DokiArtworkView.prefetch*` / `prefetchTitleLogo` / `prefetchToDisk` / `clearMemoryCache` / `DokiArtworkRouting`，避免 `DokiAppCore` 反向依赖 `DokiUI`。
   - **`ResourceBundleProvider`**：替代 `SourceAvailabilityModel.swift` 与 `AppModel.swift` 写死的 `Bundle.main`，确保主机跑 `swift test` 时不因 `Bundle.main` 是 `xctest` 而找不到 `maintained-sources.json` 和示例 MP4。
   - **其余注入协议**：`CredentialStore`（iOS 模拟器配 `Simulator.entitlements` 防 `-34018`；Mac 沙盒用 `kSecUseDataProtectionKeychain: true` 或经典钥匙串/无签名主机测试内存实现）、`SharedSnapshotWriter`（tvOS TopShelf / iOS Widget）、`NetworkStateProvider`（`NWPathMonitor`）、`MediaInspector`、`ECHTransportFactory`、`AppearanceProvider`。
3. **`App/SharedResources/`（新）与 `App/tvOSTests` 保护**：
   - 将 `maintained-sources.json`、`GoRuntime-LICENSE.txt`、`SwiftSoup-LICENSE.txt`、`DemoMedia/` 以及共享资产（`poster-01..12`、`backdrop-01..12`、`profile-orb`、`tmdb-logo`）移至 `App/SharedResources/` 供三端共用；把 tvOS 专属的 `.brandassets` 与 iOS/Mac 的 `.appiconset` 分开。
   - **`App/tvOSTests` 现有 18 个测试文件全部保留不动**，仅追加 `@testable import DokiAppCore` 与包依赖，确保 tvOS `verify` 测试通过数 100% 不缩水、[acceptance.py](../../scripts/acceptance.py) 中的 `DokiTVTests/...` 路径不断裂；新增主机纯模型测试写在 `Packages/DokiAppCore/Tests/DokiAppCoreTests/`。
4. **`project.yml` 构建修正**：`settings.base` 加入 `ARCHS: arm64` 与 `EXCLUDED_ARCHS[sdk=*simulator*]: x86_64`，解决 `generic/platform=iOS Simulator` 链接 `arm64` `libDokiECH.a` 时报 `x86_64` 错误的问题。

---

## 6. 双端硬件精准适配设计（iPhone 17 + 2022 Air M2）

### 6.1 基础版 iPhone 17（`402×874pt @3x` · 灵动岛 `62pt`）
- **布局与栅格**：`TabView`（发现 / 番剧库 / 追番 / 日历 / `Tab(role: .search)` 搜索，`.tabBarMinimizeBehavior(.onScrollDown)`）+ `NavigationStack`（`.navigationTransition(.zoom)`，单击直接进详情，长按系统 `contextMenu`）。番剧库/追番/搜索/日历**固定 3 列**（`16pt` 左右边距、`10pt` 间距 → `116.6×175pt` 封面）；发现页 Hero 高 `236pt`，继续观看 `232×130pt`，货架海报 `132×198pt`。
- **资源与内存优化**：针对 117pt 卡片宽度，封面统一请求 Bangumi `/r/400/` 并按 `480px` 解码（比 tvOS 4K 的 `/r/600/` + `800px` 省一半以上流量与内存），内存缓存上限 **`48 MB`**。
- **播放器（锁定 B 方案）**：
  - 起播配置 `AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)` + `UIBackgroundModes: [audio]`（确保静音键开启时有声，后台/PiP 期间回环代理与离线流不停）。
  - **竖屏内联**：灵动岛下方 `402×226pt`（16:9）播放画布 + 紧贴下方的原生 `.glass` 控制栏（换源、弹幕、发弹幕、截图、投送 TV、离线/选集），单手竖屏不用全屏即可换源发弹幕；下方承接选集与简介。
  - **横屏全屏（`874×402pt`）**：左右控制区避让 `62pt` 灵动岛安全区；用 `UIViewRepresentable` 挂载带 `UIButton.Configuration.glass()` 的 **`UIButton.menu` 直接复用 [PlayerSourceMenu](../../App/tvOS/Screens/Player/PlayerSourceMenu.swift) 与 [PlayerDanmakuMenu](../../App/tvOS/Screens/Player/PlayerDanmakuMenu.swift)**（保留 3 层嵌套菜单与 `.keepsMenuPresented` + `updateVisibleMenu` 原位刷新）；底部系统 `Slider` + `AVRoutePickerView`（代理线路提示不可 AirPlay）+ `AVLegibleMediaOptionsMenuController`（`menu(contents: .all)`）。支持单击显隐、双击 ±10s、长按 2.5×、横滑 seek、左亮右音。
  - **弹幕**：直接复用 [DanmakuOverlayView.swift](../../App/tvOS/Screens/Player/DanmakuOverlayView.swift)，基准字号随视口高度自适应：**竖屏内联 `14pt × fontScale`**（同屏上限 `0.6×`），**横屏全屏 `18pt × fontScale`**。
- **原生表单与登录**：筛选/排序/收藏编辑/设置恢复使用原生 `Form`、`Picker`、`Toggle`。Bangumi 登录支持「邮箱验证码（直生 365 天令牌）」「个人令牌粘贴 + 一键打开 `next.bgm.tv/demo/access-token`」「可选 `ASWebAuthenticationSession` OAuth（配本地凭据时启用并实现 7 天 `refresh_token` 续期）」「Doki Connect 局域网一键接收另一端凭据」。

### 6.2 2022 MacBook Air M2（`Mac14,2` · `2560×1664 @2x` · 刘海屏 · 60Hz · 无风扇）
- **窗口与栅格**：默认 `1200×780pt`（最小 `960×620pt`），`NavigationSplitView` 侧栏宽 `200pt`，海报网格按窗口分三档：**4 列（`960pt`）→ 5 列（`1200pt`）→ 6 列（`1470pt` 全屏）**；顶部工具栏搜索（`⌘F`）、`Settings` 场景（`⌘,`）、`onHover` 悬停播放提示、右键 `contextMenu`。
- **播放器（`AVPlayerView` + 悬浮窗 + 全快捷键）**：
  - 默认 `.resizeAspect` 适配 16:10.4 屏幕，全屏时 16:9 画面自然避开顶部 `37pt` 刘海区域，静止 3 秒隐藏指针；
  - 抽取菜单描述符映射至 `AVPlayerView.actionPopUpButtonMenu`（`NSMenu` + `NSMenuDelegate`），结合顶部菜单栏 `Commands` 与快捷键：`Space` 播放/暂停、`←/→` ±5s、`Option+→` 跳过片头 85s、`↑/↓` 音量、`D` 开关弹幕、`Return` 发弹幕、`S` 换源、`[/]` 上/下一集、`⌘⇧S` 含弹幕截图、`P` 切换「置顶带弹幕迷你悬浮窗」、`F`/`⌃⌘F` 全屏。
- **`CATextLayer` 弹幕与无风扇 M2 热控三项硬约束**：
  1. 每帧位置更新与池回收必须包在 `CATransaction.begin(); CATransaction.setDisableActions(true); ... CATransaction.commit()` 中（消除默认 0.25s 隐式动画导致的倒飞）；
  2. 宿主 `NSView` 必须覆写 `override var isFlipped: Bool { true }`（防 macOS 左下角坐标系让顶部/底部弹幕和底部 12% 字幕安全带上下颠倒）；
  3. 必须同步 `layer.contentsScale = window?.backingScaleFactor ?? 2.0` 并在 `viewDidChangeBackingProperties()` 更新（防止 Retina 屏 1x 糊字）。
  - **温控省电**：帧率锁定 `60Hz`（低电量模式自动降 `30fps`）；暂停、最小化或 `NSWindow.occlusionState` 不可见时**立即停用 `NSView.displayLink` 与后台源探测**；模糊 Hero 底图按封面缓存复用，窗口拖拽时不逐帧重算模糊。

---

## 7. 完整分阶段路线（M0 – M8）

> **并行原则**：M1 必须单线串行做完；M2 起可用 `workspace: share` 分 iPhone 17 与 Air M2 两条工作树并行开发。

| 阶段 | 任务 ID | 核心交付 | 关闭与验收条件 |
|---|---|---|---|
| **M0** | `MULTI-000` | **规范切换 + 5 项底层验证**：更新 `AGENTS` / `PROJECT_SPEC` / `SETUP` / `DECISIONS`（ADR-154 & ADR-155）；不进正式 target 完成 S1（iPhone 17 `UIButton.menu` + `.keepsMenuPresented` + `AVAudioSession`）、S2（iOS 后台/PiP 下 `MediaProxyServer` 存活）、S3（Mac 沙盒 bind `127.0.0.1`）、S4（`build-ech-library.sh` 补 iOS 切片并对齐 `macos26.0`）、S5（Mac DataProtectionKeychain 与主机回退） | `check-docs.py` 通过；5 项 Spike 均有命令与结论写进 `WORK_LOG` |
| **M1** | `SHARED-CORE-001` | **共享核心抽取（tvOS 零回归）**：建 `Packages/DokiAppCore` 与 `PlatformEnvironment`（含 `ArtworkCacheControlling` / `ResourceBundleProvider`）；第一波迁独立类型含 `PlayerViewModel`；第二波解耦后**原子迁入** `AppModel` + 23 个扩展 + `LibraryModel` + `AppModelProfile` + `PosterPreviewWall` 预热；`DokiUI` 多平台化；拆 `App/SharedResources/`；**保留 `App/tvOSTests` 18 文件不动**，建 `DokiAppCoreTests` | 4 个 Package `swift test` 全过；`tv-lane.sh verify` 通过数与迁移前基线 100% 一致；四页前后截图零差异；1 次实网短播 |
| **M2** | `IOS-MAC-SHELL-001`（✅ 2026-11-19 verified） | **双端工程骨架与工具链**：`project.yml` 已建 `DokiiOS`/`DokiMac`（Tests/UITests）、`App/AppleShared`、`ios-lane`/`mac-lane`/`ios-record`/`mac-record`、`acceptance.py` 多端路由；双端登录/游客 → 发现页真实热播 | iPhone 17 模拟器 `5686F794` 与本机 Air M2 冷启出图；tvOS Interaction 回归通过；实体机未装 |
| **M3** | `IOS-MAC-BROWSE-001`（✅ + `MULTI-REMEDIATION-001` 补齐） | **双端原生浏览 + 平台专属浏览增强**：`AppleShared` 已补全 Connect 直播横幅、6 条 Hero 轮播、16:9 继续观看、`discoveryHomepage` 货架与查看全部、`SharedSubjectDetailView` 评分吐槽 `SharedCollectionEditorSheet` / 离线菜单 / 分集操作、完整过滤字段与 [`SharedExtendedSettingsViews`](../../App/AppleShared/Screens/SharedExtendedSettingsViews.swift) 原生设置子页；iPhone `AiringReminderScheduler`；Mac `SpotlightIndexer` + 激活路由 | iPhone 17 模拟器与本机 Air M2 入口截图 + Browse 模型/Smoke（Mac UI 改用 [`MacDebugTour`](../../App/macOS/MacDebugTour.swift) 仅单窗 `cacheDisplay` 截图）；tvOS 零退化；真机通知/OAuth/Spotlight 可见性归 M8 |
| **M4** | `IOS-MAC-PLAY-001`（✅ + `MULTI-REMEDIATION-001` 补齐） | **双端播放与桌面生产能力**：iPhone B 方案锁定 `sizeThatFits` 34pt 紧凑 `IOSGlassMenuButton` + 3 级 `PlayerSourceMenu` + `startSourceAudit`、竖屏详情、横屏灵动岛 62pt 避让与 ±10s/2.5×/滑屏手势；Mac 悬浮窗挂载 `MacDanmakuOverlayHost` + 悬停控制 + 四角磁吸、`MacSourceMenuButton`、`MacLocalVideoImporter.parseFilename` 自动配弹幕及 `PlaybackScreenshotComposer` 合帧截图 | iOS PlaySmoke/PlayModel + 10s `ios-offline-playback.mp4` 抽帧、Mac PlayModel + 6 页单窗截图（含 `mac-player-composed.png`/`mac-floating.png`）、tvOS 零退化；真机 PiP/外站实测归 M8 |
| **M5** | `IOS-MAC-DAN-001`（✅ 2026-11-19 verified + 合成截图/悬浮窗补齐） | **双端弹幕渲染 + 发送 API/乐观上屏/UI**：iPhone 复用 `DanmakuOverlayView`+`PlayerDanmakuMenu`；Mac `CATextLayer` 池（主播放窗+悬浮窗共用）+`NSMenu`；`DirectDanmaku.sendComment` + mock 验收；`PlaybackScreenshotComposer` 像素级弹幕合成 | 密集录屏 `dense-pause-seek.mp4` + mock 发送单测/UI + `ios-player-portrait`/`mac-player-composed`/`mac-floating`；实网 POST 归真凭据验收 |
| **M6** | `MULTI-CONNECT-001`（✅ + `MULTI-REMEDIATION-001` 协议/中继补齐） | **三端深度互联与全状态同步**：`SyncServer`（`/v1/sync/preferences` LWW 4 类偏好）；`LocalWebRemoteServer` 新增 `/api/danmaku/control`、`/api/source/switch` 及增强 `/api/handoff`（`relayURL` 直连与自动 `loadDetail`）；`WebKitSourceSniffer`（`WKContentRuleListStore` + `MediaProxyServer(allowLANConnections: true)` 破盾中继）+ `DokiHandoffActivity`（`deepLink` 存 `userInfo`） | `SyncServer` 3/3 + `LocalPackAndRelayTests` + `DokiTVTests/LocalWebRemoteServerTests` 3/3 + iOS/Mac Handoff 模型测试通过；跨实体设备局域网互投归 M8 |
| **M7** | `MULTI-EXCLUSIVE-001`（✅ + `MULTI-REMEDIATION-001` HLS 实装） | **离线下载与移动/桌面原生小件**：修复 [`IOSRootView`](../../App/iOS/IOSRootView.swift) sheet 退场阻塞后播放离线包直达 `IOSPlayerScreen`；[`OfflinePackStore`](../../Packages/DokiAppCore/Sources/DokiAppCore/OfflinePack.swift) 支持真实 MP4 与 `HLSManifestFilter` + `MPEGTSPrefixStripper` 去广告 HLS 落盘及 [`LocalPackHTTPServer`](../../Packages/DokiPlayback/Sources/DokiPlayback/LocalPackHTTPServer.swift) 206 Range 回放；`DokiWidget` + `ActivityKit` + Mac `MenuBarExtra` | `OfflinePackTests` + `LocalPackAndRelayTests` + iOS `ExclusiveSmokeUITests`（设置进离线缓存→安装→退场起播）+ `mac` 窗截；实体灵动岛/飞行模式矩阵归 M8 |
| **M8** | `QA-MULTI-001`（⏸️ 依用户要求跳过） | **三端真机联调与最终 QA**：经用户授权通过 `devicectl` 安装实体 iPhone 17 与实体 Apple TV；实测 5G WireGuard、真实外站 `WKWebView` 破盾投播、灵动岛/PiP/Mac 无风扇长播功耗 | 用户明确指示本次暂不做 iPhone 实体机测试；入口保留待再开 |

---

## 8. 必须停下来问你的情况

1. **M0 底层校验失败**：S2（iOS 后台/PiP 代理）、S3（Mac 沙盒 bind）、S5（Keychain）中任何一项存在不可绕过的系统限制。
2. **M1 tvOS 回归偏离**：迁移后 tvOS 测试数量或画面与基线出现差异。
3. **凭据与写回**：需要 Bangumi OAuth Client 密钥、弹弹play 发送权限/实网发弹幕、或对你真实 Bangumi 账号执行写回验收时。
4. **真机安装与发布**：安装到实体 iPhone 17、修改 `.local/artifacts` 3 GB 预算、或任何 `git commit/push`。

---

## 9. 执行手册（交给编码模型）

### 9.1 启动上下文

```text
在仓库根目录实施 Apple TV / 基础版 iPhone 17 / 2022 MacBook Air M2 三端协同与客户端开发。
方案文件：docs/design/MULTIPLATFORM_PLAN.md。
1. 先实际读取 AGENTS.md、docs/handoff/CURRENT_STATE.md 前 60 行、方案全文；按需读 docs/PROJECT_SPEC.md 相关章节和 docs/SETUP.md。
2. 硬件严格锁定基础版 iPhone 17（iPhone18,3）与 2022 MacBook Air M2（Mac14,2），iPhone 播放器已锁定 B 方案 + UIButton.menu，同时包含 §3/§4 定义的离线番剧+弹幕、WKWebView 嗅探投播、发送弹幕、Mac 悬浮小窗、Doki Connect 三端接力等差异化能力。
3. M0 完成前不要建 iOS/Mac target。一次只做一个阶段（M0→M1→M2…），每阶段先 `python3 scripts/acceptance.py plan <任务ID>`，结束 `check <任务ID>`，并更新 CURRENT_STATE 与 WORK_LOG。
4. 改了 Packages/ 下任何代码，必须跑主机包测试和 tvOS 回归；App/tvOSTests 18 个现有测试文件保留不动；tvOS 行为不得变化。
5. 不 commit/push；不把凭据写进源码、日志或文档；遇到 §8 停止点停下并向用户报告。
```

### 9.2 阶段执行细则（M0 – M8）

- **M0 `MULTI-000`**：修改 `AGENTS.md`、`PROJECT_SPEC.md`（§1 范围与目标机型、§2 架构、§4 分端 UI、§8 多端验收、§9 新增任务组）、`SETUP.md`、`DECISIONS.md`（ADR-154 & ADR-155）、`docs/README.md`，运行 `check-docs.py`；在 `.local/spikes/` 完成 S1–S5 技术验证并把命令与结论记入 `WORK_LOG`。
- **M1 `SHARED-CORE-001`**：跑 `tv-lane.sh verify` 记录基线 → 建 `DokiAppCore` 与 `PlatformEnvironment`（含 `ArtworkCacheControlling`、`ResourceBundleProvider`）→ 在 `App/tvOS` 解耦 `ColorScheme` / `DokiArtworkView` / Keychain / `Bundle.main` → 第一波迁独立类型含 `PlayerViewModel` → 第二波原子迁入 `AppModel` + 23 个扩展 + `LibraryModel` + `AppModelProfile` + `PosterPreviewWall` 预热 → 多平台化 `DokiUI`（`#if os(tvOS)` 保持电视字号）→ 拆 `App/SharedResources/` → 保留 `App/tvOSTests` 18 文件加 `@testable import DokiAppCore` 并补 `DokiAppCoreTests` → 跑全量 `swift test` + `tv-lane.sh verify` + 4 页截图对比 + 实网短播。
- **M2 `IOS-SHELL-001` / `MAC-SHELL-001`**：更新 `project.yml`（`ARCHS: arm64`、`DokiiOS`、`DokiMac`、Tests/UITests、`SharedResources`、iOS `Simulator.entitlements`、Mac Sandbox）→ 建 `ios-lane.sh`/`mac-lane.sh`/`ios-record.sh`/`mac-record.sh` → 扩展 `acceptance.py`（`--kind swift-test`、多端 lane 路由与新 profile）→ 跑通双端登录/游客到发现页冷启。
- **M3–M8**：严格按 §7 表格与 §3/§4/§6 的详细设计分步实现与验收；每个阶段结束时按「任务 ID / 状态 / 改动文件 / 分层证据 / 首次失败及修正 / 未验项 / 下一阶段入口」格式报告并更新 `CURRENT_STATE` 与 `WORK_LOG`。
