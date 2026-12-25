# 本地开发、构建与测试配置

> 面向 **Apple TV（tvOS 26.0+）**、**iPhone（iOS 26.0+）** 与 **Apple Silicon Mac（macOS 26.0+）** 三端客户端，基于 **Xcode 27.3 / OS 27.3** SDK 构建验证。当前实时状态看 [CURRENT_STATE](handoff/CURRENT_STATE.md)，产品与 UI 规范看 [PROJECT_SPEC](PROJECT_SPEC.md)，历史环境与旧 Hub 命令归档在 [HISTORY](HISTORY.md)。

## 1. 本机环境、签名与限核配置

- **工具链**：Xcode `27.3+`（含最新 iOS 27.3 / tvOS 27.3 Simulator runtime）、XcodeGen `2.43+`、Python 3（全仓客户端为纯 Swift 工程，无需 Go 工具链）。
- **下载/更新 Simulator 运行时（Apple Silicon 推荐仅下载 `arm64`）**：

```sh
xcodebuild -downloadPlatform iOS -architectureVariant arm64
xcodebuild -downloadPlatform tvOS -architectureVariant arm64
```

- **可选真机签名配置（开源零硬编码）**：`project.yml` 通过 [`Config/Signing.xcconfig`](../Config/Signing.xcconfig) 可选加载 `.local/Signing.xcconfig`（git 忽略）。Simulator 与 Mac `Debug`/`Personal` 无需配置即可编译；需要真机安装或 `Release` 签名时：

```sh
cp Config/Signing.local.example.xcconfig .local/Signing.xcconfig
chmod 600 .local/Signing.xcconfig
# 编辑 .local/Signing.xcconfig，将 YOUR_APPLE_TEAM_ID 替换为你的 Apple Developer Team ID
```

- **无风扇 Mac（如 M2 Air）限核配置（推荐）**：限制并发编译为 4 核避免热节流；高配多核 Mac 可按需提高 `DOKI_BUILD_JOBS`：

```sh
defaults write com.apple.dt.Xcode IDEBuildOperationMaxNumberOfConcurrentCompileTasks 4
defaults write com.apple.dt.Xcode ShowBuildOperationDuration -bool YES
```

- 检查本机工具与可用设备：

```sh
xcodebuild -version && xcodegen --version
xcrun simctl list devices available
xcrun devicectl list devices
xcodebuild -list -project Doki.xcodeproj
```

<a id="12-iphone-17--macbook-air-m2-通道m2-ios-mac-shell-001"></a>

### 1.2 三端通道脚本（自动选最新模拟器 + 统一限核）

`scripts/tv-lane.sh`、`scripts/ios-lane.sh`、`scripts/mac-lane.sh` 共用 `scripts/lib/lane-common.sh`，默认透传 `-jobs ${DOKI_BUILD_JOBS:-4}`、`COMPILER_INDEX_STORE_ENABLE=NO`、`nice -n 10`，并通过 `lockf(1)` 防止多工作树并发冲突；未指定 `--device` / `DOKI_IOS_DEVICE` / `DOKI_TV_DEVICE` 时自动选择本机最新可用模拟器：

```sh
# Mac 快速仅编 App（不编测试目标，增量约 2.8 秒）
scripts/mac-lane.sh build-app

# Mac 纯逻辑单测（零窗口、不抢鼠标，约 0.1 秒）
scripts/mac-lane.sh --task TASK-ID verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests

# iOS / tvOS 模拟器定向验收（自动匹配最新可用模拟器，--skip-opt-in 排除实网用例）
scripts/ios-lane.sh --task TASK-ID verify --skip-opt-in -- -only-testing:DokiiOSTests
scripts/tv-lane.sh --task TASK-ID verify --skip-opt-in -- -only-testing:DokiTVTests

# 实网 UI 用例（DOKI_LIVE_UI）必须作为 xcodebuild build setting 放在 -- 之后
scripts/tv-lane.sh --task TASK-ID verify --skip-build -- \
  -only-testing:DokiTVUITests/StudioLogoUITests DOKI_LIVE_UI=1
```

---

## 2. 工程生成、构建与安装

```sh
# 1. 修改 project.yml 或增删文件后重新生成工程（严禁手改 project.pbxproj）
xcodegen generate --spec project.yml

# 2. 日常 Mac 增量开发构建（推荐在 Xcode 直接选 DokiMacApp scheme）
scripts/mac-lane.sh build-app

# 3. 本机 Mac 自用优化包一键编译 + 验签 + 原子安装到 ~/Applications/Doki.app（增量 -O + dwarf）
scripts/mac-lane.sh install-personal           # 加 --launch 可安装后直接启动

# 4. 纯编译检查 tvOS / iOS（不占模拟器锁）
nice -n 10 xcodebuild -project Doki.xcodeproj -scheme DokiTV -configuration Debug \
  -destination "generic/platform=tvOS Simulator" -derivedDataPath .local/DerivedData \
  -jobs 4 COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO build
nice -n 10 xcodebuild -project Doki.xcodeproj -scheme DokiiOS -configuration Debug \
  -destination "generic/platform=iOS Simulator" -derivedDataPath .local/DerivedData-ios \
  -jobs 4 COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build
```

- **实体机安装（需用户明确授权）**：使用独立 DerivedData（如 `.local/DerivedData-device`），通过 `xcrun devicectl device install app` / `process launch` / `capture screenshot` 操作，勿与模拟器 lane 混用产物目录。
- **外部片源聚合工具与别名种子**：
  - 主仓库不内置真实片源站点规则（格式规范见 [Sources/OnlineRules/README.md](../Sources/OnlineRules/README.md)）；如需将外部独立规则目录打包为可托管的聚合 JSON，执行：`python3 scripts/build-source-catalog.py --source-dir <规则目录> --output <输出.json>`。
  - 搜索别名种子来自 `bangumi-data`（CC BY 4.0），校验：`python3 scripts/build-alias-seed.py --check`；更新：`python3 scripts/build-alias-seed.py --write`。

---

## 3. 服务凭据与账号

| 服务 | 配置方式与边界 |
|---|---|
| Bangumi 公开资料 / 映射表 | 免密钥直连；账号请求不走公共镜像 |
| Bangumi 账号 | 三端原生邮箱/验证码登录或个人令牌导入，令牌存系统 Keychain，密码不落盘 |
| TMDB / 弹弹play | 默认经内置 Cloudflare Relay 代签，或在设置「自定义凭据覆盖」手填自有 Token / AppId+AppSecret |
| 在线片源订阅 | 主仓库与开源包零内置源；用户按 [Sources/OnlineRules/README.md](../Sources/OnlineRules/README.md) 添加公开 HTTPS 聚合链接（兼容 Doki / Animeko 在线源 / MacCMS）或通过 `.local/build-config.json` 为构建包注入默认聚合链接 |
| SyncServer（可选） | 自建轻量 Python + SQLite WAL 同步服务（`/v2/sync`），不依赖亦可完全离线/单端运行 |

### 3.1 自用设备配置与 SyncServer v4

- 本机开发秘密模板见 [.env.example](../.env.example)（真实 `.env` 与 `.local/build-config.json` 权限 `0600` 且已 git 忽略）。
- 自用设备可通过 [`scripts/provision-private-services.py`](../scripts/provision-private-services.py) 导入本机 `.env` 与自建 SyncServer 口令：

```sh
python3 scripts/provision-private-services.py --sync-host <YOUR_SSH_HOST> \
  --sync-url https://sync.example.com --mac --iphone <YOUR_IPHONE_UDID> --tv <YOUR_TV_UDID>
```

- 云端 SyncServer 部署参考 [SyncServer/README.md](../SyncServer/README.md)，设备独立令牌用服务端 `server.py device add --label "..." --user bgm:<YOUR_UID>` 签发并管理（`device list` / `device revoke`）。

### 3.2 内置 Cloudflare Relay 分级配置档

构建后置脚本 [`scripts/embed-build-config.py`](../scripts/embed-build-config.py) 从 `.local/build-config.json`（模板见 [build-config.example.json](build-config.example.json)）生成混淆资源 `DokiBuiltInConfig.bin`（永不包含 Bangumi 账号令牌）：

- `DOKI_BUILD_PROFILE=auto`（默认）：本地存在 `.local/build-config.json` 时按其 `defaultProfile` 注入，他人克隆无该文件时跳过，直接可编译。
- `personal`：自用包，含个人 Relay、可选 SyncServer 与可选 `defaultSourceSubscriptionURL`。
- `friends`：亲友包，含 Relay 与可选 `defaultSourceSubscriptionURL`，自动剥离 SyncServer。
- `public`：公开包，含公开限流 Relay 与可选 `defaultSourceSubscriptionURL`，脚本硬校验禁止任何私有字段。
- `none`：强制不嵌入配置。

上传 Worker 密钥（本机直传 Cloudflare API，不经聊天或日志）：

```sh
export CLOUDFLARE_ACCOUNT_ID="<YOUR_ACCOUNT_ID>"
export CLOUDFLARE_API_TOKEN="<YOUR_WORKERS_EDIT_TOKEN>"
python3 scripts/cloudflare/upload-relay-secrets.py
python3 scripts/cloudflare/upload-relay-secrets.py --check
```

---

## 4. 网络与诊断边界

- 不修改本机 Surge、系统代理或 DNS。账号凭据仅发往官方域，绝不转发给公开镜像或片源站。
- 仅当本机透明代理将公网域名解析为 `198.18/15` 时，DEBUG 允许传 `DOKI_ALLOW_BENCHMARK_DNS=1`（Release 永不放行）。
- 只读连通探针：`python3 scripts/probe-direct-services.py`（输出自动脱敏）。

---

## 5. 测试、验收与产物清理

### 5.1 L0 / L1 / L2 分级测试命令

```sh
# 1. 开工建立精准验收计划（默认 schema 4 + --mode targeted；纯结构/构建重构加 --refactor）
python3 scripts/acceptance.py plan TASK-ID --touch <改动文件> --lane mac \
  --test DokiMacTests/BrowseModelTests --expect '...' --repro '...'
# 纯重构/构建/工具改动（不改界面/播放行为）：
python3 scripts/acceptance.py plan TASK-ID --refactor --touch <改动文件> --expect '...' --repro '纯重构无视觉变更'
# 编码中发现新影响面时追加：
python3 scripts/acceptance.py amend TASK-ID --touch <新文件> --test <新用例> --note '...'

# 2. L0 秒级内循环（单包过滤 / 调试试跑不阻塞收口）
swift test --package-path Packages/DokiAppCore -j 4 --filter SomeSuite
scripts/mac-lane.sh --task TASK-ID verify --diagnostic -- -only-testing:DokiMacTests/BrowseModelTests

# 3. L1 主机包单测（自动按依赖顺序跑受影响包，含 DokiUITests，-j 4 --no-parallel）
python3 scripts/acceptance.py test TASK-ID --host

# 4. 工具脚本与 SyncServer 回归
python3 scripts/sync-opt-in-tests.py --check
PYTHONDONTWRITEBYTECODE=1 python3 scripts/acceptance.py run TASK-ID --kind unittest --timeout 180 -- \
  python3 -m unittest discover -s scripts/tests
python3 -m unittest discover -s SyncServer -p 'test_*.py'

# 5. L2 核心底座 / 收口全量回归
scripts/tv-lane.sh --task TASK-ID verify --skip-opt-in -- -only-testing:DokiTVTests
scripts/ios-lane.sh --task TASK-ID verify --skip-opt-in -- -only-testing:DokiiOSTests
scripts/mac-lane.sh --task TASK-ID verify --skip-opt-in -- -only-testing:DokiMacTests
```

### 5.2 Mac 端无抢鼠标三层验收（推荐）

macOS 没有模拟器，跑 `DokiMacUITests` 会直接接管真实鼠标指针并触发 ad-hoc 签名 `SecurityAgent` 弹窗。日常 Mac 验收按以下三层进行，**全程不抢鼠标、不切前台**：

1. **纯逻辑单测（0.1 秒，无窗口）**：
   `scripts/mac-lane.sh --task TASK-ID verify --skip-opt-in -- -only-testing:DokiMacTests/BrowseModelTests`
2. **多态静态画面快照（后台离屏 `orderBack` 渲染，不抢焦点）**：
   `scripts/mac-lane.sh --task TASK-ID verify --skip-build --skip-opt-in -- -only-testing:DokiMacTests/BrowseRenderingSnapshotTests`
   （详情/厂牌/菜单栏/历史用 `DetailAndStudioSnapshotTests`，截图自动写入 `.xcresult` 附件，可用 `scripts/export-xcresult-screens.sh` 导出）
3. **真实交互与动态截屏/录屏（优先 `cua-driver` 后台驱动）**：
   使用 `cua-driver` 的 `launch_app`（自带 `FocusRestoreGuard`）→ `get_window_state` → `run_steps`（`element_token` / `invoke_menu`）→ `start_recording`/`stop_recording` 在后台操作 Doki 窗口并验证状态，再用 `record-cua` 直接登记为 Mac 验收执行记录（**不动用户鼠标、不抢前台、无需跑 `DokiMacUITests`**）：
   ```sh
   python3 scripts/acceptance.py record-cua TASK-ID \
     --evidence screens/mac/after.png --note 'cua-driver 后台验证窗口缩放、深浅色与交互通过'
   ```
   仅当明确需要验证 XCUITest 前台事件时才运行 `DokiMacUITests`。

### 5.3 证据导出、审阅与清理

```sh
# 导出 xcresult 截图与限时录屏抽帧
scripts/export-xcresult-screens.sh TASK-ID .local/artifacts/TASK-ID/verify-....xcresult screens/mac
swift scripts/extract-frames.swift .local/artifacts/TASK-ID/motion.mp4 .local/artifacts/TASK-ID/screens/motion 2,4,6

# 实看截图后合并登记 1 项 visual 审阅（--run 可指向 runs/cua-xxxx.json 或 runs/xctest-xxxx.json）
python3 scripts/acceptance.py review TASK-ID visual --result passed \
  --run runs/cua-xxxx.json --evidence screens/mac/after.png --note '已实看各态终图'
python3 scripts/acceptance.py check TASK-ID

# 文档与产物预算检查（每任务保留最新 2 份 xcresult，总预算 3 GB）
python3 scripts/check-docs.py
scripts/local-cleanup.sh --check          # 超限时加 --apply；清 DerivedData 加 --derived --apply
```

- 模拟器录屏统一用 `scripts/tv-record.sh` / `scripts/ios-record.sh` / `scripts/mac-record.sh`（默认 60s 硬超时，上限 600s）。
- 增删任何 `XCTSkipUnless` 实网用例后，运行 `python3 scripts/sync-opt-in-tests.py --write` 保持三端 `*-opt-in-tests.txt` 同步。

---

## 6. 历史 Server 维护

`Server/` 目录仅为保留的历史 Hub 参考代码，日常客户端完全不依赖。若需单独维护，遵循 [Server/README.md](../Server/README.md) 与其 `package.json` 脚本，不得恢复客户端对 Hub 的运行依赖。
