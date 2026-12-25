# Doki 开发约束

适用范围：整个仓库。用户最新指示优先；不以历史归档文档覆盖现行规范与用户新要求。

## 开始前阅读

1. [docs/README.md](docs/README.md)：文档索引、活跃/归档边界与维护纪律。
2. [docs/handoff/CURRENT_STATE.md](docs/handoff/CURRENT_STATE.md)：唯一实时状态摘要（≤ 250 行）、验证基线与当前缺口。
3. [docs/PROJECT_SPEC.md](docs/PROJECT_SPEC.md)：唯一有效的功能、架构、Apple 原生 UI、协议与验收规范（只读本次相关章节）。
4. 需要构建、配置或运行测试时读 [docs/SETUP.md](docs/SETUP.md)；历史决策与旧批次按需在 `docs/archive/` 与 `docs/HISTORY.md` 追溯。

## 产品与平台边界

- **三端独立架构与设备/系统边界**：面向开源发布，覆盖所有支持 **tvOS 26.0+ 的 Apple TV**（1080p/4K）、所有支持 **iOS 26.0+ 的 iPhone**（自适应各机型尺寸与横竖屏）与所有支持 **macOS 26.0+ 的 Apple Silicon Mac（`arm64`）**，并以最新正式版 **Xcode 27.3 / OS 27.3** SDK 构建验证（保留 OS 26.0 为最低版本以原生使用 Liquid Glass 与低延迟超分 API；作者本机主测硬件为 Apple TV 4K、iPhone 17 标准版与无风扇 2022 MacBook Air M2）。三端共用 `Packages/` 纯 Swift 核心，日常运行不依赖 Hub、NAS 或常驻电脑；`Server/` 仅为保留的历史研究代码，不作为客户端运行前提。**暂不适配 iPad 专属布局（保持 `TARGETED_DEVICE_FAMILY: "1"`）、Intel Mac 与 1x 非 Retina 屏。**
- **数据与服务分工**：条目/分集身份、社区数据与追番台账以 **Bangumi** 为基准；视觉封面/剧照/厂牌 Logo 与中文元信息采用 **TMDB-First**（支持自建 Cloudflare Relay 代签与边缘 SWR）；弹幕使用 **弹弹play 开放网络**（三端支持观看、匹配修正、显示/速度/区域/来源/屏蔽词/时间偏移，**全端不提供发送弹幕功能**）；跨端进度与观影偏好通过可选自建 **`SyncServer` v4（`/v2/sync`）** 同步；**全端已移除 Doki Connect**（投屏使用系统隔空播放 `AVRoutePickerView`）。
- **片源边界**：主仓库与开源安装包**零内置真实片源站点规则**（订阅格式规范与外部聚合打包脚本见 [Sources/OnlineRules/README.md](Sources/OnlineRules/README.md) 与 `scripts/build-source-catalog.py`）；客户端通过多聚合 HTTPS 订阅链接（兼容 Doki 目录、Animeko 在线源 `mediaSources` 与 MacCMS，自动跳过 BT/RSS）、`doki://subscribe` 预览确认链接、SyncServer 订阅同步或构建期 `.local/build-config.json` 可选默认聚合链接加载片源。未实际起播验证的规则不得宣称可播。不做 BT/PT、磁力、做种、视频转码或 ASS 烧录。

## Apple 原生 UI 强制约束

- 按**所在目标平台**选用系统原生控件与容器：
  - **tvOS**：原生焦点墙 `TVContentWall`、AVKit 播放器原生传输栏菜单（带当前值）与 Info 面板「章节 / 本集 / 选集」Tab、`NavigationStack`、系统搜索 `UISearchContainerViewController`；设置目的地允许复用既有自绘 `SettingsPage`/`SettingsPanel` 分组行（避开 tvOS `.sheet + Form` 隐式 `Picker`/`Toggle` 缺陷），其余表单/菜单/确认走系统组件。
  - **iOS（iPhone）**：原生 4+1 `TabView`（含独立悬浮搜索球 `Tab(role: .search)`）、`NavigationStack` + `.navigationTransition(.zoom)`、系统 `Form`/`Picker`/`Toggle` 与 B 方案液态玻璃播放器（复用 `UIButton.menu`），所有布局与测试按容器尺寸自适应（不硬编码单一机型像素）。
  - **macOS（Apple Silicon）**：原生 `NavigationSplitView`、`Settings` 场景、`AVPlayerView` + 右侧 3-Tab 抽屉、`NSMenu`、悬浮小窗与菜单栏助手（不把 tvOS 的控件禁用规则外推到 iOS/macOS）。
- 动手改 UI 前简短列出“场景 → 系统 API / 复用文件 → 必要自定义范围”，随后直接实施；不把系统按钮包进自绘大卡片冒充原生菜单，也不把所有普通卡片玻璃化。
- 改完 UI 必须实际查看受影响入口的最终截图（动效看限时录屏抽帧），验证浅/深色、加载/空/失败/重试/取消、减少动态效果/透明度与焦点/键盘流；build 成功或单测存在不能替代视觉验收。

## 工程与 M2 Air 构建纪律

- **工程生成**：用 XcodeGen 管理工程；先改 `project.yml` 或源目录再执行 `xcodegen generate --spec project.yml`，严禁手改 `Doki.xcodeproj/project.pbxproj`。
- **无风扇 M2 Air 限核与减负**：
  - 本机 Xcode 并发编译上限设为 `4`（`IDEBuildOperationMaxNumberOfConcurrentCompileTasks = 4`）；所有 lane 脚本通过 `scripts/lib/lane-common.sh` 默认透传 `-jobs ${DOKI_BUILD_JOBS:-4}`、`COMPILER_INDEX_STORE_ENABLE=NO` 与 `nice -n 10`。
  - 日常 Mac 开发优先使用只编 App 的 **`DokiMacApp`** scheme（`scripts/mac-lane.sh build-app`）；`Personal` 自用包使用 `SWIFT_COMPILATION_MODE: singlefile` + `dwarf` 增量 `-O`；仅 `Release` 保留 `wholemodule` + `dwarf-with-dsym`。
  - 未引入 `#Preview` 或 `.xcstrings` 前，保持 `ENABLE_PREVIEWS: NO`、`ENABLE_DEBUG_DYLIB: NO`、`SWIFT_EMIT_LOC_STRINGS: NO`。
- **模块隔离与并发安全**：`Packages/` 下业务包（`DokiCore` / `DokiPlayback` / `DokiDanmaku` / `DokiAppCore`）严禁依赖 SwiftUI/UIKit/AppKit 页面；网络/解析/持久化不写进 View；全局启用 Swift 6 与 `SWIFT_STRICT_CONCURRENCY: complete`。
- **状态与缓存不变式**：稳定章节 ID、外部映射、播放会话、同步 revision 与弹幕时间轴严格分层；旧 epoch/generation、过期异步响应与旧账号队列不得覆写新状态；后台刷新/失败保留已成功展示的图片与内容，不清空 UI。

## 播放、画质增强与弹幕

- 仅使用 AVPlayer/AVKit/Metal 公开能力与原生字幕，禁用私有 header key。片源会话按域隔离，跨源重定向（最多 3 跳）丢弃凭据与签名头，绝不向片源站泄漏账号 `Authorization`/`Cookie`。
- `SourceEpisode`、`ResolvedAsset`、`PlaybackSession` 清晰分层；切源仅在时间轴校验通过时自动沿用进度。
- 弹幕不是字幕，由媒体时钟驱动并以 CoreText 位图精灵渲染；seek、倍速、暂停、切源、切集须正确清理重建；弹幕失败不阻塞起播。PiP/AirPlay 保留原生视频路径，不承诺烧录弹幕。
- `DokiVideoEnhance` 仅在真实硬件能力满足时解锁对应档位，不虚报不支持的 HDR/超分能力。

## 凭据与访问边界

- **自用与公开发行分离**：个人自用设备按 [SETUP](docs/SETUP.md#3-服务凭据与账号) 配齐并核验 Bangumi、TMDB、弹弹play 与可选 SyncServer；真机签名通过 git 忽略的 `.local/Signing.xcconfig`（模板见 [Config/Signing.local.example.xcconfig](Config/Signing.local.example.xcconfig)）提供 `DOKI_DEVELOPMENT_TEAM`，严禁在 `project.yml` 硬编码个人 Team ID；构建期中继配置通过 `.local/build-config.json`（权限 `0600`，git 忽略）按 `DOKI_BUILD_PROFILE`（`personal`/`friends`/`public`/`none`）注入 `DokiBuiltInConfig.bin`。
- **零秘密与零个人标识入库**：密码、Token、AppSecret、签名密钥及个人域名、Bangumi UID、SSH 别名、实体设备名/UDID 严禁写入受跟踪源码、文档、截图、日志或提交历史（活跃文档由 `check-docs.py` 强制拦截）。
- 服务请求仅允许 HTTPS；片源请求允许 HTTP/自定义端口/字面地址（ADR-097/099），不修改用户 Surge/系统代理/DNS。
- Git `commit`/`push`、PR 发布、真机安装与公开部署不由普通实现请求自动授权；常规可逆开发无需反复请示。

## 验证、验收与交接

- **开工建单（Schema 4 风险分级）**：实现任务前运行 `python3 scripts/acceptance.py plan <任务ID> --mode targeted --touch ...`；纯结构拆分/构建/工具/文档改动加 `--refactor`（只要求编译、单测、文档与 opt-in 检查，不强卡 UI 人工打卡）；编码中扩展范围用 `amend` 追加；纯 UI 小修误命中 `LIVE_PATHS` 可用 `--skip-live service:lane:原因` 排除；调试试错用 `--diagnostic` 不卡收口。
- **分级测试（L0 / L1 / L2）**：
  - **共享包**：改 `Packages/` 后运行受影响包及依赖包主机测试（`python3 scripts/acceptance.py test <任务ID> --host`，内置 `-j 4 --no-parallel`，含 `DokiUITests`）；能写主机单测的逻辑不写进重型 UITest。
  - **Mac 端（无抢鼠标优先）**：① 纯逻辑跑 `scripts/mac-lane.sh --task <ID> verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`（零窗口、0.1 秒）；② 静态/深浅色/窄窗布局跑离屏快照 `BrowseRenderingSnapshotTests` / `DetailAndStudioSnapshotTests`（后台 `orderBack` 不抢焦点）；③ **真机交互与动态截屏/录屏优先使用 `cua-driver` 后台驱动，并用 `python3 scripts/acceptance.py record-cua <任务ID> --evidence ... --note ...` 直接入账闭环（不抢鼠标、不抢前台、无 `SecurityAgent` 弹窗）**；仅在用户明确要求或必须验证真实前台指针事件时才跑 `DokiMacUITests`。
  - **iOS / tvOS 端**：模拟器安装、测试、截图、录屏统一走 `scripts/ios-lane.sh` 与 `scripts/tv-lane.sh`（单测自动切 `*Unit` scheme，实网用例由 `scripts/sync-opt-in-tests.py` 同步并在日常全量中 `--skip-opt-in` 排除；纯编译用 `generic/platform=*Simulator` 不占锁）。
  - **UI 人工审阅（按平台合并为 1 项 `visual`）**：真正改了界面时只需 1 次 `review <任务ID> visual`（按实际平台核对：tvOS 查遥控器焦点、iOS 查触控安全区、Mac 查窗口缩放与键盘流），涉及动效/实播时再补 `motion`/`playback`。
  - **真数据与 Fixture 分工**：自动化回归与边界态（空态、报错重试、缺图、超长标题、401、并发竞态）用 fixture；凡涉及真实内容展示（封面/剧照/Logo/简介/榜单/厂牌/人物/搜索/日历）或联网链路，最终看图默认直接启动真实联网 App（Mac 经 `cua-driver` 后台启动，不带 `--demo-fixtures`），并在交付中如实标注截图来源是真实数据还是 fixture。
  - 仅触及核心底座或阶段/合并收口（L2）时用 `--full` 跑全量回归。
- **收尾与交接**：
  - 运行 `python3 scripts/acceptance.py check <任务ID>`、`python3 scripts/check-docs.py`、`python3 scripts/sync-opt-in-tests.py --check`、`git diff --check` 与 `scripts/local-cleanup.sh --check`。
  - 如实标注状态（`not_started / in_progress / implemented_unverified / verified / blocked`），区分构建、单测、模拟器、实网与真机层级。
  - 更新 `docs/handoff/CURRENT_STATE.md`（严守 ≤ 250 行 / 25 KB 摘要预算，批次详文只写 `docs/handoff/WORK_LOG.md`）；架构决策追加至 `docs/architecture/DECISIONS.md`；规范变更直接原地更新 `docs/PROJECT_SPEC.md`。
  - 验证产物只写 `.local/artifacts/<任务ID>/`（每任务保留最新 2 份 `.xcresult`，总预算 3 GB）；清理严格限于仓库内 `.local/` 与构建临时目录，严禁触碰仓库外 Xcode/CoreSimulator 系统资源。

<a id="startup"></a>

## 给所有编码工具的启动与交接入口

所有模型与开发者统一按以下上下文启动，不再另行维护独立提示词：

```text
在仓库根目录完成用户本次任务。
先实际读取 AGENTS.md 与 docs/handoff/CURRENT_STATE.md，
再按需读取 docs/PROJECT_SPEC.md 相关章节；构建、配置与测试命令见 docs/SETUP.md。
目标平台为独立 tvOS（Apple TV，tvOS 26.0+）、iOS（全系 iPhone，iOS 26.0+）与 macOS（Apple Silicon Mac，macOS 26.0+），以最新正式版 Xcode 27.3 / OS 27.3 SDK 构建验证，共用 Packages/ 纯 Swift 内核（暂不适配 iPad 专属布局、Intel Mac；全端已移除 Doki Connect 与发送弹幕）。
构建遵守默认 4 核并发上限（DOKI_BUILD_JOBS=4，避免无风扇 M2 Air 过热）与 DokiMacApp / *-lane.sh 规范；改共享包跑受影响包主机测试（含 DokiUITests）与对应端定向回归；Mac GUI 交互验收优先用 cua-driver 后台无抢鼠标驱动（避免默认触发抢鼠标的 DokiMacUITests）。
改 UI 前先列系统 API/复用文件与自定义范围，改后实看终图/录屏。
实现前建 acceptance 清单，结束跑 check-docs.py、sync-opt-in-tests.py --check 与 acceptance.py check；更新 CURRENT_STATE（短摘要）与 WORK_LOG，规范变更直接更新 PROJECT_SPEC 并记录 ADR。
```
