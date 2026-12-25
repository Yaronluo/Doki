# 贡献与协作开发指南（CONTRIBUTING）

欢迎一起参与 **Doki** 的开源共建！无论你是用 **AI 编程工具（Claude Code / Codex / Cursor / Antigravity 等）** 协同开发，还是手动在 Xcode 中编写 Swift 代码，这份手册都会帮你从零配好环境、服务、测试与提交流程。

> **文档分工**：本文面向**新加入的开源协作者**，串起完整上手路径；详细工程红线见 [AGENTS.md](AGENTS.md)，完整功能与原生 UI 规范见 [docs/PROJECT_SPEC.md](docs/PROJECT_SPEC.md)，命令行速查见 [docs/SETUP.md](docs/SETUP.md)，当前进度与缺口见 [docs/handoff/CURRENT_STATE.md](docs/handoff/CURRENT_STATE.md)。

---

## 目录

1. [用 AI 编程工具快速参与开发](#1-用-ai-编程工具快速参与开发)
2. [本地开发环境与编译搭建](#2-本地开发环境与编译搭建)
3. [TMDB 与弹弹play 配置（直连 / 自建 Cloudflare Relay）](#3-tmdb-与弹弹play-配置直连--自建-cloudflare-relay)
4. [可选服务端部署（SyncServer 同步 & Bangumi 归档加速）](#4-可选服务端部署syncserver-同步--bangumi-归档加速)
5. [片源规则与分仓协作](#5-片源规则与分仓协作)
6. [架构红线与开发注意事项](#6-架构红线与开发注意事项)
7. [测试、视觉验收与提交 PR 规范](#7-测试视觉验收与提交-pr-规范)

---

## 1. 用 AI 编程工具快速参与开发

Doki 从一开始就为 **AI + 人类协同开发** 设计了规范化的上下文与自动验收体系。如果你使用任意 AI Coding Agent 参与开发，只需按以下两步启动：

### 第一步：给 AI 喂标准启动上下文

打开仓库后，直接让 AI 读取 [AGENTS.md](AGENTS.md) 与 [docs/handoff/CURRENT_STATE.md](docs/handoff/CURRENT_STATE.md)，或直接复制以下提示词：

```text
请先实际读取 AGENTS.md 与 docs/handoff/CURRENT_STATE.md，按需查阅 docs/PROJECT_SPEC.md 与 docs/SETUP.md。
本次任务目标：<在这里描述你想修的 Bug 或新增的功能>
要求：
1. 动手前用 scripts/acceptance.py plan 建立验收清单（纯重构/文档加 --refactor）。
2. 严守 Swift 6 严格并发、Packages/ 零 UI 依赖与三端原生 Apple UI 约束，改工程结构走 project.yml + xcodegen generate。
3. 改完后跑受影响包的 swift test 与对应端定向回归；若改了 UI，必须导出并实看终图（浅/深色、边界态）。
4. 结束前运行 scripts/check-docs.py、scripts/sync-opt-in-tests.py --check、git diff --check 与 acceptance.py check，并更新 CURRENT_STATE 与 WORK_LOG。
```

### 第二步：核心协作原则

- **唯一实时事实源**：所有模型统一从 [docs/handoff/CURRENT_STATE.md](docs/handoff/CURRENT_STATE.md)（严格 ≤ 250 行）了解最新状态，批次细节记在 [docs/handoff/WORK_LOG.md](docs/handoff/WORK_LOG.md)，历史文件在 `docs/archive/` 仅供追溯、不覆盖现行规范。
- **按需读规范**：[docs/PROJECT_SPEC.md](docs/PROJECT_SPEC.md) 涵盖三端协议与 UI 契约，只需让 AI 读本次涉及的章节，节省上下文。
- **不以编译替代验收**：涉及界面修改时，必须实际查看受影响入口的最终截图或录屏抽帧；涉及网络与播放时，区分单元测试、模拟器夹具与真实联网验证层级。

---

## 2. 本地开发环境与编译搭建

### 2.1 工具链要求

| 工具 | 最低版本 | 说明 |
|---|---|---|
| **macOS & 硬件** | Apple Silicon Mac（`arm64`） | 暂不支持 Intel Mac |
| **Xcode** | `27.3+` | 需含 iOS 27.3 / tvOS 27.3 Simulator 运行时（最低部署目标统一 `26.0`） |
| **XcodeGen** | `2.43+` | `brew install xcodegen`（工程唯一真源为 `project.yml`） |
| **Python 3** | `3.10+` | 运行文档校验、验收脚本、SyncServer 与构建辅助脚本（全仓纯 Swift，无需 Go/Node） |

下载 Apple Silicon 模拟器运行时（如尚未安装）：

```sh
xcodebuild -downloadPlatform iOS -architectureVariant arm64
xcodebuild -downloadPlatform tvOS -architectureVariant arm64
```

### 2.2 生成工程与首次编译

```sh
git clone https://github.com/Yaronluo/Doki.git
cd Doki

# 根据 project.yml 生成 Doki.xcodeproj（严禁手改 project.pbxproj）
xcodegen generate --spec project.yml

# 快速仅编译 Mac App（增量编译通常仅需数秒）
scripts/mac-lane.sh build-app

# 编译优化版并安装到本机 ~/Applications/Doki.app 体验
scripts/mac-lane.sh install-personal --launch
```

也可以直接 `open Doki.xcodeproj`，选择 `DokiMacApp`（推荐日常开发，只编 App 不编测试目标）、`DokiiOS` 或 `DokiTV` Scheme 运行。

### 2.3 真机签名与无风扇 Mac 限核

- **模拟器与本机 Mac 调试**：无需任何 Apple Developer Team 配置即可直接编译运行。
- **真机安装 / Release 打包（可选）**：复制签名模板至 git 忽略的 `.local/` 目录：
  ```sh
  cp Config/Signing.local.example.xcconfig .local/Signing.xcconfig
  chmod 600 .local/Signing.xcconfig
  # 编辑 .local/Signing.xcconfig，将 YOUR_APPLE_TEAM_ID 替换为你的 Apple Team ID
  ```
- **温控与并发控制**：仓库脚本默认 `-jobs ${DOKI_BUILD_JOBS:-4}` + `nice -n 10`（对无风扇 MacBook Air 友好）；多核 MacBook Pro / Mac Studio 可在终端设置 `export DOKI_BUILD_JOBS=8` 提速。

---

## 3. TMDB 与弹弹play 配置（直连 / 自建 Cloudflare Relay）

开源代码仓库本身**不包含任何 TMDB 或弹弹play 密钥**。协作者与自编译用户有**两种**接入方式：

### 方式 A：客户端直接填写个人密钥（零服务器，2 分钟搞定）

1. **获取 TMDB API Read Access Token（免费）**：
   - 登录 [TMDB](https://www.themoviedb.org) → 个人设置 → API → 申请免费开发者权限，复制 **API Read Access Token**（以 `eyJ...` 开头的 v4 Bearer Token）。
2. **获取弹弹play 开放平台凭据（免费）**：
   - 前往 [弹弹play 开放平台](https://doc.dandanplay.com/open/) 申请个人开发用的 `AppId` 与 `AppSecret`。
3. **填入 Doki 客户端**：
   - 打开 Doki → **设置 → 自定义凭据覆盖**（iOS / macOS / tvOS 均支持），填入 TMDB Token 与弹弹play `AppId` / `AppSecret` 即可。所有凭据仅保存在设备系统 Keychain，不会落盘或同步出本机。

### 方式 B：自建个人 Cloudflare Worker Relay（代签 + 边缘缓存 + 多设备免手填）

如果你想在自编译安装包里自动内置自己的中继、隐藏真实上游密钥，并借助 Cloudflare 全球节点缓存加速 TMDB / 弹弹play / Bangumi 公开接口，可以直接部署仓库自带的 [`scripts/cloudflare/doki-relay-worker.js`](scripts/cloudflare/doki-relay-worker.js)（Cloudflare Workers 免费版每天 100,000 次请求，个人开发与多端自用绰绰有余）：

1. **准备 Cloudflare 资源**：
   - 在 Cloudflare 控制台创建一个名为 `doki-relay`（或自定义名称）的 Worker，绑定你的自定义域名路由（例如 `tmdb.example.com`、`dandan.example.com`，可选 `bgm.example.com`）。
   - 如需持久化二级缓存，可选创建一个 KV 命名空间并绑定为 `BGM_CACHE`（不绑定也能正常工作，自动使用免费的 L1 边缘缓存）。
2. **准备本机私密配置（均已 git 忽略，必须 `chmod 600`）**：
   - 复制 [`.env.example`](.env.example) 为 `.env` 并填入：
     - `CLOUDFLARE_ACCOUNT_ID`、`CLOUDFLARE_API_TOKEN`（Workers Edit 权限）
     - `TMDB_READ_ACCESS_TOKEN`、`DANDANPLAY_APP_ID`、`DANDANPLAY_APP_SECRET`
   - 在 `.local/doki-relay.json` 记录你的 Worker 名、自定义域与随机生成的 `relayKey` / `publicRelayKey`。
   - 复制 [`docs/build-config.example.json`](docs/build-config.example.json) 为 `.local/build-config.json`（权限 `0600`），按需填写 `personal` / `friends` / `public` 各档位。
3. **一键部署 Worker 并上传 Secrets（不经终端回显密钥）**：
   ```sh
   python3 scripts/cloudflare/deploy-relay.py
   python3 scripts/cloudflare/upload-relay-secrets.py
   python3 scripts/cloudflare/upload-relay-secrets.py --check
   ```
4. **编译期分级注入说明（[`scripts/embed-build-config.py`](scripts/embed-build-config.py)）**：
   - `DOKI_BUILD_PROFILE=auto`（默认）：本地有 `.local/build-config.json` 时按其 `defaultProfile` 混淆生成 `DokiBuiltInConfig.bin`；其他开发者 clone 后没有该文件则自动跳过，零阻碍编译。
   - `personal`：自用包，可包含个人 Relay、可选 `SyncServer` 与可选默认片源订阅。
   - `friends`：亲友包，自动剥离 `SyncServer`。
   - `public`：公开发行包，脚本硬拦截任何私有字段与真实上游密钥，只允许公开限流 `PUBLIC_RELAY_KEY` 与可选默认订阅链接。
   - `none`：强制不嵌入任何内置配置。

> **安全提醒**：切勿将你自用的 `personal` Cloudflare 账号免费额度直接分享给大范围公开安装包——Workers 免费 10 万次/天按账号共享，公开爆量会连带触发自用限流。若要对外提供公开 Relay，建议单独使用独立账号并开启 `PUBLIC_RELAY_KEY` 限流。

---

## 4. 可选服务端部署（SyncServer 同步 & Bangumi 归档加速）

客户端日常运行**完全不依赖任何自建服务器**；如果你希望体验跨端进度同步或极速 Bangumi 搜索，仓库内置了两套**零外部依赖的 Python 3 + SQLite** 服务：

### 4.1 跨端进度与偏好同步服务（`SyncServer` v4）

用于按 Bangumi 账号在 Apple TV / iPhone / Mac 间同步播放秒数、历史墓碑、片源订阅与绑定、弹幕偏移与按条屏蔽规则（完整部署细节见 [SyncServer/README.md](SyncServer/README.md)）：

```sh
# 1. 本地运行单测并启动（零第三方依赖）
python3 -m unittest discover -s SyncServer -p 'test_*.py'
python3 SyncServer/server.py --host 127.0.0.1 --port 8790 --db ./doki-sync.db

# 2. 为每台设备签发独立的 SHA-256 设备令牌（只绑定允许的 Bangumi UID）
python3 SyncServer/server.py device add --label "My Mac" --user bgm:<YOUR_UID> --db ./doki-sync.db
```

- **推荐公网暴露方式**：服务仅监听 `127.0.0.1:8790`，用 **Cloudflare Tunnel (`cloudflared`)** 映射到自有 HTTPS 域名，服务器无需开放 80/443。
- **异地定时备份**：使用 [`SyncServer/pull-backup.sh`](SyncServer/pull-backup.sh)，通过环境变量 `DOKI_BACKUP_SSH_HOST`、`DOKI_BACKUP_SSH_KEY`、`DOKI_BACKUP_DEST` 拉取只读备份并自动执行 SQLite `PRAGMA integrity_check`。

### 4.2 可选 Bangumi 本地归档加速源站（`scripts/bgm-archive`）

当 Bangumi 官方接口出现偶发慢响应或超时时，可在自有 Linux VPS 上部署零依赖的 SQLite + FTS5 归档源站，配合 Cloudflare Worker 为公开读请求提供毫秒级响应（私密账号请求 `/v0/me`、`/v0/users/*`、`/login`、`/oauth/*` 永远直连官方、绝不经过归档源站）：

```sh
# 1. 流式下载并导入最新 bangumi/Archive 与 bgmlist 构建只读 FTS5 索引库
python3 scripts/bgm-archive/ingest.py --output /var/lib/doki-bgm-archive/archive.db

# 2. 启动归档 HTTP 服务（务必设置随机密钥 DOKI_ORIGIN_KEY，缺省访问返回 404）
DOKI_ORIGIN_KEY="<YOUR_RANDOM_KEY>" \
  python3 scripts/bgm-archive/server.py \
  --host 127.0.0.1 --port 8791 \
  --archive-db /var/lib/doki-bgm-archive/archive.db \
  --cache-db /var/lib/doki-bgm-archive/cache.db
```

随后在 Cloudflare `doki-relay` Worker 中配置环境变量 `BGM_ARCHIVE_ORIGIN`（如 `https://archive.example.com`）与 Secret `BGM_ARCHIVE_ORIGIN_KEY`，即可无感接入；源站重启或不可达时 Worker 会自动回退 Bangumi 官方。

---

## 5. 片源规则与分仓协作

- **主仓零内置真实站点规则**：`Sources/OnlineRules/` 仅保留格式规范文档，禁止向主仓提交任何真实视频站点规则 JSON 或打包后的 `maintained-sources.json`（[`scripts/check-docs.py`](scripts/check-docs.py) 会直接拦截）。
- **独立规则分仓**：官方示例聚合订阅托管在 **[Yaronluo/doki-sources](https://github.com/Yaronluo/doki-sources)**；如果你维护自己的规则目录，可用仓库内置工具校验并打包成单文件聚合 JSON：
  ```sh
  python3 scripts/build-source-catalog.py \
    --source-dir /path/to/your-rules \
    --output /path/to/doki-sources.json \
    --name "我的聚合片源"
  ```
- 兼容格式与解析工厂说明详见 [Sources/OnlineRules/README.md](Sources/OnlineRules/README.md)。

---

## 6. 架构红线与开发注意事项

提交代码前请务必遵守以下硬性约束（完整版见 [AGENTS.md](AGENTS.md) 与 [docs/PROJECT_SPEC.md](docs/PROJECT_SPEC.md)）：

1. **工程生成规范**：所有 Target、依赖、构建设置统一改 [`project.yml`](project.yml) 后运行 `xcodegen generate --spec project.yml`，**严禁手改 `Doki.xcodeproj/project.pbxproj`**。
2. **严格的模块隔离**：
   - `Packages/` 下的核心业务包（`DokiCore` / `DokiAI` / `DokiPlayback` / `DokiDanmaku` / `DokiAppCore`）**严禁依赖 SwiftUI / UIKit / AppKit**；网络请求、解析与 SQLite 持久化不得写进 View。
   - 跨平台共享 UI 放在 `Packages/DokiUI` 或 `App/AppleShared`；各端页面保持原生独立。
3. **Swift 6 严格并发与状态不变式**：
   - 全仓开启 `SWIFT_VERSION: 6.0` 与 `SWIFT_STRICT_CONCURRENCY: complete`，不靠随意 `@unchecked Sendable` 掩盖数据竞争。
   - 异步请求必须防旧 epoch / 旧账号覆盖新状态；后台刷新失败时保留界面上已成功展示的内容与图片，不闪空 UI。
4. **Apple 原生 UI 原则**：
   - 按目标平台选用原生容器与控件（tvOS 遥控器焦点墙 & AVKit 原生菜单、iOS 4+1 Liquid Glass `TabView` & Zoom 转场、macOS `NavigationSplitView` & `.inspector`），不强行三端套用同一套布局，不把普通内容卡全部玻璃化。
   - `.layerEffect`（如 Metal 微晶格加载）只施加于纯 SwiftUI 节点，不包裹 `UIViewRepresentable` 或系统原生按钮；所有自定义动效必须支持减少动态效果与降低透明度降级。
5. **播放、弹幕与安全底线**：
   - 仅使用 AVPlayer / AVKit / Metal 公开 API，禁止私有 header key。
   - 账号 `Authorization` / `Cookie` **绝不**转发至第三方片源站或公共归档源站；跨源重定向（最多 3 跳）丢弃凭据与签名头。
   - 弹幕由媒体时钟驱动并以 CoreText 位图精灵渲染，加载失败永不阻塞视频起播；**全端不提供发送弹幕功能**，不做 BT/PT、磁力、做种或服务端转码。
6. **零隐私与零密钥入库**：
   - 严禁在源码、测试、脚本、文档或截图中写入真实 API Key、Token、Apple Team ID、个人域名、VPS IP、Bangumi UID、设备 UDID 或 `/Users/<name>/` 绝对路径。[`scripts/check-docs.py`](scripts/check-docs.py) 已对全仓文档与源码/脚本启用自动拦截。

---

## 7. 测试、视觉验收与提交 PR 规范

### 7.1 分级测试命令

```sh
# 1. 开工建单（默认精准模式；纯重构/文档/工具改动加 --refactor）
python3 scripts/acceptance.py plan MY-TASK-001 --mode targeted --touch <改动路径> \
  --expect '预期效果' --repro '复现或验证步骤'

# 2. L0 秒级单测（改动哪个 Swift 包就先跑哪个）
swift test --package-path Packages/DokiCore -j 4 --filter ProgressSyncTests

# 3. L1 受影响共享包全量主机单测（自动按依赖顺序串行测试）
python3 scripts/acceptance.py test MY-TASK-001 --host

# 4. 平台定向回归（--skip-opt-in 自动排除需真实账号/网络的用例）
scripts/mac-lane.sh --task MY-TASK-001 verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests
scripts/ios-lane.sh --task MY-TASK-001 verify --skip-opt-in -- -only-testing:DokiiOSTests
scripts/tv-lane.sh --task MY-TASK-001 verify --skip-opt-in -- -only-testing:DokiTVTests

# 5. Python 工具脚本与 SyncServer 单测
python3 -m unittest discover -s scripts/tests
python3 -m unittest discover -s SyncServer -p 'test_*.py'
```

- **Mac 无抢鼠标验收**：优先用纯逻辑单测（`BrowseModelTests`）+ 离屏多态快照（`BrowseRenderingSnapshotTests` / `DetailAndStudioSnapshotTests`）+ `cua-driver` 后台交互与截图（`acceptance.py record-cua`），避免日常触发会抢占真实鼠标的 `DokiMacUITests`。
- **真数据与 Fixture 分工**：边界态（空态、报错、401、并发竞态）用 fixture；凡涉及真实内容排版、海报/剧照/厂牌或联网链路，最终看图请使用真实联网构建（不带 `--demo-fixtures`）。

### 7.2 提交 PR 前必跑门禁

```sh
python3 scripts/check-docs.py
python3 scripts/sync-opt-in-tests.py --check
git diff --check
python3 scripts/acceptance.py check MY-TASK-001
```

### 7.3 PR 与提交说明

- 推荐使用 Conventional Commits 风格（如 `feat(ios): ...`、`fix(playback): ...`、`docs: ...`、`refactor(core): ...`）。
- 在 PR 描述中如实写明**已验证层级**（主机单测 / 编译构建 / 模拟器截图 / 真实联网 / 实体机）与**未验项**，UI 改动请附上浅/深色前后对比截图。
- 维护文档时请保持 [docs/handoff/CURRENT_STATE.md](docs/handoff/CURRENT_STATE.md) 精炼在 250 行以内，详细过程写进 [docs/handoff/WORK_LOG.md](docs/handoff/WORK_LOG.md)，重要架构变更补充 ADR 至 [docs/architecture/DECISIONS.md](docs/architecture/DECISIONS.md)。
