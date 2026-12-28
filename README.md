<div align="center">

<img src="docs/assets/doki-icon.png" width="116" height="116" alt="Doki App Icon" />

# Doki

**把追番变成一场专属的 Apple 影院体验**

*为 iPhone、Apple Silicon Mac 与 Apple TV 量身打造的原生追番客户端*

<p>
  <b>简体中文</b> · <a href="README.en.md">English</a>
</p>

<p>
  <img src="https://img.shields.io/badge/Platform-iOS%2026%2B%20%7C%20macOS%2026%2B%20%7C%20tvOS%2026%2B-0A84FF?style=flat-square&logo=apple&logoColor=white" alt="Platforms" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Design-Liquid%20Glass%20%26%20Metal-AF52DE?style=flat-square" alt="Liquid Glass & Metal" />
  <img src="https://img.shields.io/badge/Sources-Zero%20Built--in%20Rules-34C759?style=flat-square" alt="Zero Built-in Rules" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-5856D6?style=flat-square" alt="MIT License" /></a>
</p>

<p>
  <a href="#必看配置完整功能与两版对照">配置与两版对照</a> ·
  <a href="#方式一一键交给-ai-帮你配好推荐">交给 AI 配置</a> ·
  <a href="#界面预览">界面预览</a> ·
  <a href="#特色功能一览">特色功能</a> ·
  <a href="#三端专属体验">三端体验</a> ·
  <a href="#反馈-bug提建议与交流">反馈 Bug</a> ·
  <a href="#参与开源共建与源码构建">参与开发</a> ·
  <a href="#致谢与免责声明">致谢与声明</a>
</p>

</div>

---

打开 **Doki**，就像推开一间专属于你的私人动画放映厅。三端均基于 Apple **Liquid Glass** 与 **Metal** 从零原生打造，**不需要 NAS、不需要电脑常驻后台**——支持高清无字剧照、动态氛围溶色、**Bangumi** 追番管理、高帧率 **弹弹play 弹幕**、**ArtCNN 2× 实时画质超分**，以及覆盖三端的 **AI 看板娘与聚合搜索**。

---

## 必看：配置完整功能与两版对照

> [!IMPORTANT]
> **只有完成下方配置，才能体验到 Doki 的全部完整功能并获得最佳影院使用体验！**
> 开源主仓**零内置真实片源站点规则**，公开版本也**零内置第三方 API 密钥、默认账号或公共同步服**（**GitHub Releases 预编译包**已默认预置公开维护的 [doki-sources](https://github.com/Yaronluo/doki-sources) 订阅链接，刷新即可播且可随时移除；**源码自行编译**则需手动加一次）。
> **如果不做配置直接开箱使用，你只能体验到缺失高清无字剧照、实时弹幕、追番同步、AI 看板娘与跨端接力（源码编译还无在线片源）的功能残缺版本。**

### 开箱缺失版 vs 完整配置版对照

| 体验维度 | 开箱默认版（未配置 / 功能缺失） | 完整配置版（完成配置 / 最佳体验） | 对应步骤 |
|---|---|---|---|
| **在线追番与播放** | ⚠️ **Release 预编译包**已预置公开 `doki-sources` 订阅（刷新可播）；**源码编译**则 ❌ 无法在线播放（仅看资料或 Mac 本地视频） | ✅ **全站即点即播**（自由扩展多源）、自动测速无缝换源、智能跳 OP/ED（防误跳彩蛋）、iPhone 离线缓存打包 | 第 1 步 |
| **画质、剧照与氛围溶色** | ⚠️ 仅 Bangumi 基础封面，缺无字 4K 剧照、分集剧照与官方透明 Logo，影院感大打折扣 | ✅ **TMDB 4K 无字剧照**、分集剧照、官方作品 & 20 家厂牌透明 Logo 与整页实时动态氛围溶色（即下方截图效果） | 第 2 步 |
| **实时弹幕与高能曲线** | ❌ **无弹幕**，无进度条高能曲线，无法导出含弹幕截图 | ✅ **弹弹play 高帧率弹幕**：自动匹配、字幕防挡、来源开关与 `±300s` 偏移、刷屏折叠、简繁转换、关键词/正则屏蔽与高能曲线 | 第 3 步 |
| **追番台账与厂牌巡礼** | ⚠️ **仅游客浏览**公开榜单、搜索与放送表，无法同步在看/看过/评分与厂牌打卡 | ✅ **Bangumi 双向同步**在看/想看/看过、分集进度、半星评分短评，实时计算 20 家动画厂牌个人巡礼进度 | 第 4 步 |
| **AI 看板娘、搜梗与翻译** | ❌ **AI 功能全关**：无聊番/陪看/截帧/微吐槽，仅支持常规关键词搜索，日文资料无翻译 | ✅ **三端 AI 全开**：iPhone/Mac 完整看板娘、角色契约/茶话会、播放器截帧陪看、TV 客厅 AI 导览、外号/梗/圣地巡礼 AI 聚合搜索、全站日文一键翻译 | 第 5 步 |
| **三端无缝接力与 AI 同步** | ⚠️ **单机孤立**：换设备需手动找进度，片源、屏蔽词与 AI 人设/记忆无法互通 | ✅ **`SyncServer` v4 毫秒接力**：同步播放秒数、历史、片源订阅、弹幕屏蔽词、AI 人设/羁绊记忆/译文/对话与（可选）API Key | 第 6 步 |
| **超分画质 & 访问速度** | ⚠️ 源码无源时仅可在 Mac 本地视频试超分；纯直连上游公开接口偶发慢加载 | ✅ 在线/本地全面启用 **ArtCNN 2× 实时超分**与 HDR 增强；搭配可选 **Cloudflare Relay** 边缘缓存，封面与检索毫秒响应 | 第 1 步 + 可选 Relay |

### 费用与前置条件一览（哪些免费 / 哪些需付费 / 需要已有什么）

核心看番、4K 剧照、弹幕与追番同步**全部免费**；仅 **AI 看板娘**（云端模型按量计费）与**多设备进阶云服务**（自建同步服 / 加速域名）及**免 7 天续签侧载**可能涉及低成本付费：

| 项目 | 费用情况 | 需要你提前准备好什么 |
|---|---|---|
| **在线片源订阅** | 🆓 **免费** | 无前置要求（Release 预编译包已预置公开源；源码编译粘贴 1 条链接即可） |
| **TMDB（4K 剧照 & Logo）** | 🆓 **免费** | 免费 [TMDB](https://www.themoviedb.org) 账号，在设置中申请免费个人开发者 Token |
| **弹弹play（实时弹幕）** | 🆓 **免费** | 在 [弹弹play 开放平台](https://doc.dandanplay.com/open/) 申请免费个人 `AppId` 与 `AppSecret` |
| **Bangumi（追番同步）** | 🆓 **免费** | 免费 [Bangumi](https://bgm.tv) 账号（邮箱注册即可） |
| **AI 看板娘 / 搜梗 / 翻译** | 💰 **云端按量付费**<br/>*(也有 🆓 免费方案)* | ① **云端 API（推荐）**：拥有 DeepSeek / OpenAI / Claude / Gemini 等账号并开通 API（按 Token 计费，例如 DeepSeek 充几块钱个人可用很久）；<br/>② **零费用方案**：使用部分服务商免费额度，或在本机 Mac / 局域网电脑运行 **本地 Ollama** |
| **Cloudflare Relay（可选加速）** | 🆓 **Worker 免费**<br/>💰 **需自有域名** | ① 免费 Cloudflare 账号（Workers 免费版每天 10 万次请求）；<br/>② **一个托管在 Cloudflare 上的自有域名**（用于绑定如 `tmdb.example.com` 自定义域） |
| **SyncServer v4（可选三端同步）** | 💰 **公网需 VPS + 域名**<br/>*(局域网 🆓 免费)* | ① **随地公网同步**：一台 Linux VPS / 云服务器 + 一个托管在 Cloudflare 的域名（通过免费 Cloudflare Tunnel 映射 HTTPS）；<br/>② **仅在家局域网同步**：免费，直接用家里闲置电脑 / Mac / NAS 跑 Python 3 即可 |
| **iPhone / Apple TV 侧载安装** | 🆓 **免费（7 天续签）**<br/>💰 **长期免续签需付费** | ① **免费方案**：普通免费 Apple ID + 一台 Windows 或 Mac 电脑（用 AltStore / SideStore / Sideloadly / Xcode 侧载，SideStore 支持手机端无线自动续签）；<br/>② **免 7 天续签**：官方 Apple Developer 开发者账号（99 美元/年）或第三方付费个人签名证书（Mac 端本身完全免费直接安装） |

### 为什么软件不直接内置这些配置？

- **版权合规与热更新（片源拆分外部订阅）**：保持开源主仓干净纯粹，不托管、不绑定第三方视频站点；站点失效时只需在 App 内点一次「刷新」即可生效，无需重编重装（Release 预编译包已默认预置公开订阅链接方便即用）。
- **额度、成本与防滥用（不内置 TMDB / 弹弹play / AI 密钥与公共中继）**：免费接口额度与 Cloudflare Relay 流量均按个人账号限流，AI 大模型更按 Token 实时计费，将个人密钥打进公开仓库或安装包很快会被刷爆封禁，导致所有人不可用。
- **隐私与数据自主（不设官方中转或公共同步服）**：追番记录、AI 记忆与个人 API Key 均属隐私数据，客户端所有凭据仅保存在你自己的 Apple 系统钥匙串，跨端同步完全由你自己掌控。

### 方式一：一键交给 AI 帮你配好（推荐）

不想自己对照文档一步步折腾？直接复制下方提示词交给你的 AI（支持 **Claude Code / Codex / Antigravity / Cursor / Gemini CLI** 等本地编程工具，也支持 **ChatGPT / DeepSeek / Claude / 豆包** 等对话 AI）：

- **已有安装包 / 只有 Windows（无需 Mac、无需编译）**：下载 GitHub Releases 预编译包（iPhone / Apple TV 可在 Windows 用 Sideloadly / AltStore / SideStore 侧载），把下方提示词发给任意 AI，即可带你完成 100% 完整功能配置（所有密钥、自建 TMDB/Bangumi Relay 与 `SyncServer` v4 均可直接在 App 设置中填入，Windows 本地 AI 也可直接运行仓库 Python 脚本部署免费 Cloudflare Relay 与 `SyncServer`）。
- **有 Mac 且想要「编译期内置满血私享版」**：本机 `git clone https://github.com/Yaronluo/Doki.git` 后用本地 AI 编程工具打开仓库并粘贴下方提示词，AI 除自动部署免费 **Cloudflare Worker Relay** / 可选 **`SyncServer` v4** 外，还能直接将私人配置混淆打进本机 Mac App（或准备好 Xcode 一键真机装入 iPhone / Apple TV），打开即零手填满血版。

```text
请帮我把开源追番客户端 Doki（https://github.com/Yaronluo/Doki）的完整版全部配好。如果你在本地仓库目录中，请先阅读 README.md、CONTRIBUTING.md、docs/SETUP.md、docs/build-config.example.json 和 SyncServer/README.md；如果你是纯聊天 AI，直接按下方内置的准确路径与链接带我一步步完成即可。

开始前请先问我 3 个简短问题，再按我的选择全程带我 / 帮我自动完成：
1. 我是「下载预编译包直接使用（含仅 Windows 侧载 iPhone / Apple TV，无需编译源码）——带我配齐 App 内全部配置并按需用 Python 脚本部署 Cloudflare Relay / SyncServer v4」，还是「在 Mac 上从源码编译打包内置我私人配置的零手填满血版 App」？
2. 我会在哪些设备上使用（Apple Silicon Mac / iPhone / Apple TV）？
3. 我是否已有 Cloudflare 账号（用于免费 Relay 加速）、VPS（用于可选跨端同步 SyncServer）以及想接入的 AI 模型（DeepSeek / OpenAI / Claude / Gemini / Ollama）？

关键准确信息（配置时直接以此为准）：
- 片源订阅：Release 预编译包已预置公开源（点刷新即可）；源码编译或手动添加时在「设置 → 片源与播放策略（TV 为播放源）→ 添加聚合订阅链接」填入 https://cdn.jsdelivr.net/gh/Yaronluo/doki-sources@main/doki-sources.json（备选 raw.githubusercontent.com）。
- TMDB（高清无字剧照 & Logo）：https://www.themoviedb.org 设置 → API 免费申请以 eyJ 开头的 API Read Access Token（非短 API Key），填入「设置 → 服务与凭据（Mac 为服务 / TV 为服务与连接）→ TMDB 图片增强」。
- 弹弹play（高帧率弹幕）：https://doc.dandanplay.com/open/ 免费申请 AppId 与 AppSecret，填入同一设置页的「弹弹play 弹幕」。
- Bangumi：在「设置 → Bangumi（Mac 为账号 / TV 为 Bangumi 账号）」用邮箱验证码或个人令牌登录（https://bgm.tv）。
- AI 看板娘与 AI 搜索：在「设置 → 看板娘」填入自有 API Key（Apple TV 支持手机扫码一键推送）。

执行与安全要求：
- 凡是需要我在网页注册/申请免费密钥或登录的步骤，给我直达链接与最简步骤，一次推进一个清晰阶段，等我确认后再继续。
- 如果是本地仓库自动化配置：所有密钥只写入权限 0600 且已被 .gitignore 忽略的 .env、.local/doki-relay.json、.local/build-config.json 与 .local/Signing.xcconfig，严禁在日志/对话中回显明文密钥或提交到 git；按仓库内置脚本（scripts/cloudflare/deploy-relay.py、upload-relay-secrets.py --check、xcodegen generate --spec project.yml、scripts/mac-lane.sh install-personal --launch 等）完成部署、编译与连通性校验。
- 每完成一步都帮我确认是否生效，直到全部功能就绪。
```

> **安全提醒**：使用网页版公共 AI 聊天时**请勿在对话框粘贴真实密钥或密码**；使用本地 AI 编程工具时可让 AI 先生成 `0600` 模板，你本机填好密钥后再由 AI 执行部署与打包脚本。

### 方式二：手动 3–5 分钟配齐清单

所有密钥与账号令牌均只保存在设备系统钥匙串，按顺序完成以下几步即可：

| 步骤 | 推荐度 | 操作路径与获取方式 | 解锁能力 |
|---|---|---|---|
| **1. 在线片源订阅** | 核心必配<br/>*(Release 包已预置)* | Release 包直接刷新即可；源码编译或加更多源：打开 **设置 → 片源与播放策略**（TV 为 **播放源**）→ **添加聚合订阅链接**，粘贴下方链接点「获取并预览」（兼容 Doki / Kazumi / Animeko / 苹果 CMS，详见 [订阅规范](Sources/OnlineRules/README.md)） | 全站在线追番、测速换源、跳过片头片尾、iPhone 离线缓存 |
| **2. TMDB Token** | 核心必配 | 前往 [TMDB](https://www.themoviedb.org) **设置 → API** 免费申请 **API Read Access Token**（`eyJ...` 开头），填入 **设置 → 服务与凭据**（Mac **服务** / TV **服务与连接**）→ **TMDB 图片增强** 并测试连接 | 4K 无字剧照、分集剧照、官方透明 Logo 与动态溶色 |
| **3. 弹弹play 凭据** | 核心必配 | 前往 [弹弹play 开放平台](https://doc.dandanplay.com/open/) 免费申请 `AppId` 与 `AppSecret`，填入同一设置页的 **弹弹play 弹幕** 并保存 | 高帧率实时弹幕、字幕防挡与弹幕高能曲线 |
| **4. Bangumi 登录** | 强烈推荐 | 在 **设置 → Bangumi**（Mac **账号** / TV **Bangumi 账号**）用邮箱验证码或个人令牌登录（详见 [SETUP §3](docs/SETUP.md#3-服务凭据与账号)） | 追番进度、半星评分短评与 20 家厂牌个人巡礼进度 |
| **5. AI API Key** | 强烈推荐 | 在 **设置 → 看板娘**（Apple TV 支持手机扫码一键推密钥）填入自有 **DeepSeek / OpenAI / Claude / Gemini / 兼容网关 / 本地 Ollama** 密钥 | 三端 AI 看板娘、截帧陪看、AI 聚合搜索与日文一键翻译 |
| **6. SyncServer / Relay** | 多设备可选 | ① 免费部署仓库自带 **Cloudflare Worker Relay**（[CONTRIBUTING §3](CONTRIBUTING.md#3-tmdb-与弹弹play-配置直连--自建-cloudflare-relay)）统一代签并缓存加速；② 部署零依赖 **`SyncServer` v4**（[部署手册](SyncServer/README.md)）并在 **设置 → 同步中心** 连接 | 多设备免重复填密钥、接口边缘加速、三端毫秒进度与 AI 分层同步 |

**常用公开聚合片源订阅链接（[Yaronluo/doki-sources](https://github.com/Yaronluo/doki-sources)，亦支持页内 `doki://subscribe` 一键唤起预览）：**

```text
# 国内加速（jsDelivr，推荐）
https://cdn.jsdelivr.net/gh/Yaronluo/doki-sources@main/doki-sources.json

# GitHub Raw 原链（备选）
https://raw.githubusercontent.com/Yaronluo/doki-sources/main/doki-sources.json
```

---

## 支持设备、维护优先级与安装方式

- **系统要求**：全系 **iPhone（`iOS 26.0+`）**、**Apple Silicon Mac（`macOS 26.0+`，M 系列芯片）**、**Apple TV（`tvOS 26.0+`）**；暂未适配 iPad 专属多栏布局、Intel Mac 与非 Retina 屏。
- **维护优先级：`iPhone > Mac >> Apple TV`** — **iPhone** 与 **Mac** 为主力开发方向，Bug 较少、体验稳定；**Apple TV** 非现阶段主力，Bug 可能较多但会慢慢修复（急用欢迎拉源码自修或提 PR）。
- **安装方式**：**目前仅 Mac 端可直接安装即用**；**iPhone 与 Apple TV 端**未上架 App Store，需使用侧载工具自签（Windows 可用 Sideloadly / AltStore / SideStore，无需 Mac）或通过 Xcode 编译安装。**没有 Mac 也能 100% 完成全部完整功能配置**——所有凭据、自建 Relay 与同步服均支持在 App 内直接填写，无需编译源码。
- **三端 AI 覆盖**：**iPhone 与 Mac 均已拥有 100% 对等的完整 AI 看板娘套件**；**Apple TV** 提供面向遥控器优化的 **客厅 10-foot AI 套件**（扫码推密钥、AI 联想搜索、日文翻译、播放器微吐槽与「AI 导览」）。
- **遇到 Bug 或有建议**：欢迎直接前往 [Issues](https://github.com/Yaronluo/Doki/issues/new/choose) 反馈，配置求助与日常交流请前往 [Discussions](https://github.com/Yaronluo/Doki/discussions)。

---

## 界面预览

> 全部截图均取自**完成完整配置后的真实联网数据**（Bangumi + TMDB + 弹弹play + AI），支持随 GitHub 浅色 / 深色主题自动切换。

### iPhone（揣进兜里的液态玻璃影院）

<table>
  <tr>
    <td width="25%" align="center">
      <img src="docs/assets/screenshots/ios-detail-frieren.jpg" alt="iPhone 深彩影院番剧详情页" width="100%" />
      <br />
      <sub><b>深彩影院详情</b><br />全出血艺术剧照与通透液态玻璃</sub>
    </td>
    <td width="25%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/ios-broadcast-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/ios-broadcast-light.jpg" />
        <img src="docs/assets/screenshots/ios-broadcast-dark.jpg" alt="iPhone ON-AIR 放映台放送页" width="100%" />
      </picture>
      <br />
      <sub><b>ON-AIR 放映台</b><br />发光时间轴与单手扇形日期转盘</sub>
    </td>
    <td width="25%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/ios-catalog-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/ios-catalog-light.jpg" />
        <img src="docs/assets/screenshots/ios-catalog-dark.jpg" alt="iPhone 番剧片库" width="100%" />
      </picture>
      <br />
      <sub><b>清爽高分片库</b><br />洁净海报墙，支持 2/3 列自由切换</sub>
    </td>
    <td width="25%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/ios-ai-chat-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/ios-ai-chat-light.jpg" />
        <img src="docs/assets/screenshots/ios-ai-chat-dark.jpg" alt="iPhone AI 看板娘玻璃舞台" width="100%" />
      </picture>
      <br />
      <sub><b>AI 看板娘</b><br />磨砂透底随叫随到，聊番推番超懂你</sub>
    </td>
  </tr>
</table>

### Apple Silicon Mac（桌面效率与沉浸兼得）

<table>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/mac-detail-frieren-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/mac-detail-frieren-light.jpg" />
        <img src="docs/assets/screenshots/mac-detail-frieren-dark.jpg" alt="macOS 动态溶色番剧详情页" width="100%" />
      </picture>
      <br />
      <sub><b>每一部番都有专属配色</b> · 随剧照实时晕染整页氛围色，分集剧照与弹幕库自动就位</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/mac-studio-kyoani-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/mac-studio-kyoani-light.jpg" />
        <img src="docs/assets/screenshots/mac-studio-kyoani-dark.jpg" alt="macOS 动态溶色动画厂牌殿堂" width="100%" />
      </picture>
      <br />
      <sub><b>动画厂牌殿堂</b> · 柔和品牌溶色画幕、代表作横幅与社史档案，顺藤摸瓜挖宝藏神作</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/mac-broadcast-desk-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/mac-broadcast-desk-light.jpg" />
        <img src="docs/assets/screenshots/mac-broadcast-desk-dark.jpg" alt="macOS 广播导播台放送页" width="100%" />
      </picture>
      <br />
      <sub><b>24 小时放送导播台</b> · 鼠标滑过光轨实时预览新番，也可一键切换整周排片全景</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/mac-catalog-inspector-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/mac-catalog-inspector-light.jpg" />
        <img src="docs/assets/screenshots/mac-catalog-inspector-dark.jpg" alt="macOS 番剧库与原生 Inspector 快速预览" width="100%" />
      </picture>
      <br />
      <sub><b>高效率桌面番剧库</b> · 多维筛选秒出结果，按一下 <code>Space</code> 空格键即刻在右侧展开预览</sub>
    </td>
  </tr>
</table>

### Apple TV（客厅 4K 大屏）

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/assets/screenshots/tv-detail-frieren.jpg" alt="Apple TV 4K 影院番剧详情" width="100%" />
      <br />
      <sub><b>客厅里的 4K 私人影院</b> · 无字高清剧照铺满屏幕，搭配官方透明 Logo 与柔和氛围光</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/assets/screenshots/tv-studio-kyoani.jpg" alt="Apple TV 动画厂牌殿堂" width="100%" />
      <br />
      <sub><b>像逛展一样逛动画厂牌</b> · 官方透明厂牌 Logo、镇社代表作与个人巡礼进度一览无余</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/tv-broadcast-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/tv-broadcast-light.jpg" />
        <img src="docs/assets/screenshots/tv-broadcast-dark.jpg" alt="Apple TV 4K 客厅放映大厅放送日历" width="100%" />
      </picture>
      <br />
      <sub><b>今晚播什么，一眼看清</b> · 遥控器轻划切换全屏剧照舞台，按一下播放键直接开看</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/tv-catalog-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/tv-catalog-light.jpg" />
        <img src="docs/assets/screenshots/tv-catalog-dark.jpg" alt="Apple TV 番剧库焦点墙" width="100%" />
      </picture>
      <br />
      <sub><b>丝滑顺手的遥控器海报墙</b> · 按题材、年代、口碑随心筛选，找番毫无阻碍</sub>
    </td>
  </tr>
</table>

<details>
<summary><b>展开查看更多实机精选（iPhone 京都动画厂牌画幕 &amp; Apple TV 紫罗兰永恒花园 4K 详情）</b></summary>
<br />
<table>
  <tr>
    <td width="30%" align="center">
      <img src="docs/assets/screenshots/ios-studio-kyoani.jpg" alt="iPhone 京都动画厂牌画幕" width="100%" />
      <br />
      <sub><b>iPhone 动画厂牌画幕</b> · 柔焦氛围画幕与 16:9 镇社代表作横滑展卷</sub>
    </td>
    <td width="70%" align="center">
      <img src="docs/assets/screenshots/tv-detail-violet.jpg" alt="Apple TV 紫罗兰永恒花园影院详情" width="100%" />
      <br />
      <sub><b>Apple TV 经典影院详情</b> · 无字 4K 剧照与大屏沉浸排版，像翻开一本会动的画册</sub>
    </td>
  </tr>
</table>
</details>

---

## 特色功能一览

### 1. 像翻开画册一样赏心悦目

- **一部番，一种专属氛围色**：自动从剧照与海报提取色彩，让整页柔和晕染出贴合作品气质的渐变画布，浅色明亮通透、深色深邃高级（支持纯黑 OLED 模式）。
- **无字高清剧照 + 官方透明 Logo**：融合 **Bangumi** 权威评分短评与 **TMDB** 高清无字封面、分集剧照和作品透明 Logo，每一屏都干净耐看。
- **细腻克制的原生动效**：原生适配 Apple **Liquid Glass 液态玻璃**、卡片缩放转场与圆角微晶格加载动效，完整支持「减少动态效果」与「降低透明度」。

### 2. 不止能看番，还能「逛」动画世界

- **20 家精选动画厂牌殿堂**：为京都动画、ufotable、MAPPA、BONES、MADHOUSE 等经典工作室打造专属展厅——官方透明 Logo、镇社代表作、社史档案、创作基因标签与实时计算的**个人巡礼打卡进度**。
- **搜一次，找全所有关联**：统一搜索同时覆盖 **番剧 / 厂牌 / 声优 / 导演与制作人员 / 角色**；点进喜欢的声优或监督，沿着「影人编年史」按年份一路补完 TA 的全部作品。
- **告别枯燥表格的放送日历**：iPhone 配有单手拨转的 **扇形日期转盘与发光时间轴**，Mac 配有鼠标滑过实时预览的 **24 小时放送光轨与一周排片矩**，Apple TV 则是 **4K 客厅放映大厅**。

### 3. 覆盖三端的 AI 看板娘、聚合搜索与陪看伴侣

- **随时唤出，自带页面上下文（iPhone & Mac 100% 对等）**：iPhone 顶栏轻点玻璃头像球拉出全屏磨砂聊天舞台，Mac 支持侧栏主视图与随页右侧 `.inspector` 抽屉（支持粘贴/拖放图片）；采用 **Muse 式全局单一主时间线**，支持原地轻搜索与软切新话题，无需手动报剧名。
- **推番、排补番顺序、融合档案卡直达**：结合你的 Bangumi 全量追番台账精准挑番与算交集，梳理「本篇 → 续作 → 剧场版」入坑路线；推荐的番剧、声优与厂牌以精美实图档案卡呈递，点一下直达详情页。
- **角色契约、长期羁绊与双角色茶话会**：内置贴心的「Doki 酱」，也可与任意动画角色签下「契约」、上传自定义头像并沉淀长期羁绊记忆，甚至同时邀请两位角色开启**茶话会**聊剧情。
- **播放器截帧陪看、微吐槽 & Apple TV 客厅 AI**：播放器内一键截帧发给看板娘一起聊或开启实时微吐槽；Apple TV 支持手机扫码一键推密钥，提供 Info 面板第 4 Tab **「AI 导览」**与微吐槽。
- **AI 聚合搜索 & 全站日文一键翻译**：开启搜索栏 AI 玻璃球，输入**外号、剧情描述、圣地巡礼地名、主题曲、名台词或梗**即可联想并经 Bangumi 实名核验直达；详情页与分集列表支持一键翻译日文简介与整季标题。支持 DeepSeek / OpenAI / Claude / Gemini / 兼容网关 / 本地 Ollama，API Key 仅存系统钥匙串。

### 4. 影院级沉浸播放、高帧率弹幕与老番超分

- **顺手稳定的播放体验**：支持自动跳过片头/片尾（智能识别片尾彩蛋不误跳）、播中后台测速与**保进度无缝换源**、倍速与长按加速、A-B 循环、逐帧步进、外挂 `.srt/.vtt` 字幕、实时帧率防定格自愈与隔空播放（AirPlay）。
- **丝滑不遮挡的弹弹play 弹幕**：自动匹配剧集弹幕库，高帧率流畅渲染且智能避开字幕区；支持逐来源开关、微调时间偏移（`±300s`）、刷屏折叠、简繁转换以及关键词/正则屏蔽（专注安静观影，全端不提供发弹幕功能）。
- **老番也能看清每一帧**：依托 Apple 芯片 GPU 硬件加速，播放时可实时开启**二次元 2× 超分辨率（ArtCNN）**、轻锐化、去色带与 HDR 高光增强，支持分屏实时对比前后效果。

### 5. 零后台即开即用，三端也能无缝接力

- **日常零负担**：不需要 NAS，不需要在家挂电脑，配好凭据与片源即可独立运行；绑定 **Bangumi** 同步追番与评分，不登录也可游客浏览。
- **开放的外部片源订阅**：兼容 **Doki 目录**、**Kazumi 规则**、**Animeko 聚合包**与 **苹果 CMS**，自动宽容跳过不支持格式；支持 `doki://subscribe` 一键预览确认导入。
- **三端进度与 AI 分层同步（可选）**：自建零依赖 `SyncServer` v4 后，Apple TV、iPhone 和 Mac 可毫秒同步精确播放秒数、历史记录、片源订阅、弹幕屏蔽词，以及 **AI 偏好、契约人设、长期羁绊记忆、日文译文、主对话时间线与（默认关闭的可选）API Key**。

---

## 三端专属体验

Doki 从不「一套界面硬套三个平台」，而是为掌心、书桌和客厅分别打磨最顺手的原生交互：

| 设备 | 最适合的场景 | 专属原生设计 |
|---|---|---|
| **iPhone** (`iOS 26.0+`) | 通勤、睡前、随手追更 | 4+1 液态玻璃底部导航与独立悬浮搜索球；**单手扇形日期转盘**；横屏深色液态玻璃播放器（进度条融合**弹幕高能曲线**、滑动调光/音量/快进、长按 2×、液态玻璃 AI 陪看抽屉）；**完整 AI 看板娘 + AI 聚合搜索**；**离线缓存连弹幕一起打包**；桌面/锁屏小组件、灵动岛、开播提醒与含弹幕截图 |
| **Apple Silicon Mac** (`macOS 26.0+`) | 边工作边追番 / 桌面影音 | 原生分栏导航 + `Space` 空格键快速预览；**24h 广播导播台**与一周排片矩；**100% 对等 AI 看板娘套件**（侧栏主视图 + 随页 `.inspector` 抽屉 + 播放器 4-Tab AI 陪看/超分截帧 + 拖放传图 + AI 聚合搜索）；**置顶悬浮带弹幕小窗**；菜单栏常驻今晚新番助手；**拖进本地视频直接挂弹幕**；Spotlight 全局搜番与完整键盘快捷键 |
| **Apple TV** (`tvOS 26.0+`) | 窝在沙发看 4K 大屏 | 极简透色侧栏与顺滑遥控器焦点流；**4K 放映大厅**按 Play 键直播；原生播放器传输栏菜单 + 方向下键呼出「章节 / 本集 / 选集 / **AI 导览**」；**客厅 10-foot AI 套件**（手机扫码一键推密钥、AI 联想搜索、日文翻译与微吐槽）；主屏 TopShelf 续播直达；支持 HLG 高光增强 |

---

## 常见问题（FAQ）

<details>
<summary><b>展开查看常见问题解答</b></summary>

- **为什么刚装好打开后画面和截图不一样，或者源码编译后不能在线看番？**
  **GitHub Releases 预编译包**已默认预置公开维护的 [doki-sources](https://github.com/Yaronluo/doki-sources) 订阅链接，但不内置第三方 TMDB / 弹弹play / AI 密钥或公共同步服；**自行克隆源码编译**则连默认订阅链接也不预置。请按页面最顶部的 **[配置与两版对照](#必看配置完整功能与两版对照)** 完成配置，即可获得与截图完全一致的体验。
- **不填任何密钥或账号也能用吗？**
  可以打开，但只能体验**功能缺失版**（游客浏览公开榜单/搜索/放送表，Release 包可播公开源、Mac 可播本地视频），无法使用 4K 无字剧照、实时弹幕、追番同步、AI 看板娘与跨端接力。
- **为什么要求 OS 26.0+，且暂不支持 iPad 专属分栏或 Intel Mac？**
  三端核心界面深度使用 OS 26 原生 Liquid Glass 材质与 Apple Silicon Metal 实时画质增强管线，为了保持纯粹流畅的体验暂不维护旧系统与 Intel 分支。
- **支持发弹幕、BT 磁力下载或连接 Emby / Jellyfin / NAS 吗？**
  暂不计划支持。Doki 定位是零后台的轻量原生追番客户端，全端专注纯净观影体验，不提供发送弹幕、BT/PT、做种或服务端转码功能。

</details>

---

## 反馈 Bug、提建议与交流

使用过程中遇到闪退、界面异常、播放问题或有好点子，欢迎随时反馈：

| 场景 | 入口 | 说明 |
|---|---|---|
| **🐛 反馈 Bug** | [提交 Bug Report](https://github.com/Yaronluo/Doki/issues/new?template=bug_report.yml) | 反馈 iPhone / Mac / Apple TV 异常、闪退或界面问题；建议附上设备型号、系统版本、复现步骤与截图（App 内「设置 → 备份、缓存与诊断」可查看脱敏诊断日志；**切勿粘贴个人 Token / API Key / Cookie**） |
| **💡 功能建议** | [提交 Feature Request](https://github.com/Yaronluo/Doki/issues/new?template=feature_request.yml) | 提出新功能想法、交互打磨或 Apple 原生体验优化建议 |
| **💬 配置求助与交流** | [GitHub Discussions](https://github.com/Yaronluo/Doki/discussions) | 配置疑问、使用心得、自建 Relay / `SyncServer` 交流与问题互助 |
| **🎬 片源规则反馈** | [doki-sources Issues](https://github.com/Yaronluo/doki-sources/issues) | 公开片源聚合订阅规则失效排查与反馈（主仓不讨论具体第三方视频站点） |
| **🔒 安全漏洞上报** | [Security Advisory](https://github.com/Yaronluo/Doki/security/advisories/new) | 发现安全或凭据边界问题请通过私密通道反馈，勿公开发 Issue |

---

## 参与开源共建与源码构建

欢迎开发者与使用 **AI 编程工具** 的开源协作者一起共建 Doki！克隆源码、配置服务或提交 PR 前，请先阅读完整协作手册 **[CONTRIBUTING.md](CONTRIBUTING.md)**（含 AI 启动提示词、服务配置、架构红线与测试验收全流程）。

Doki 全仓使用 **Swift 6** 编写（`SWIFT_STRICT_CONCURRENCY: complete`），通过 [`project.yml`](project.yml) + XcodeGen 声明式生成工程，三端共用 7 个纯 Swift 核心包：

```mermaid
flowchart TB
    subgraph Clients["Apple 原生客户端"]
        TV["DokiTV + TopShelf<br/>tvOS 26.0+"]
        IOS["DokiiOS + Widget / 灵动岛<br/>iOS 26.0+"]
        MAC["DokiMac + 菜单栏助手<br/>macOS 26.0+ (arm64)"]
    end

    subgraph Packages["Packages/ 纯 Swift 6 共享内核"]
        AppCore["DokiAppCore<br/>跨端业务与播放状态机"]
        UI["DokiUI<br/>视觉令牌 · 厂牌画幕 · 微晶格动效"]
        Core["DokiCore<br/>Bangumi · TMDB · 片源解析 · SQLite WAL"]
        AI["DokiAI<br/>多模型协议 · SSE 流 · Agent 工具箱"]
        Play["DokiPlayback<br/>时间轴 · HLS 去广告 · Range 代理"]
        DM["DokiDanmaku<br/>轨道调度 · 时钟平滑 · 屏蔽/简繁"]
        VE["DokiVideoEnhance<br/>FP16 Metal · ArtCNN 超分 · HDR"]
    end

    subgraph Services["外部接口与可选自建服务"]
        BGM["Bangumi & bgmlist<br/>条目 · 收藏 · 放送表"]
        TMDB["TMDB & 弹弹play<br/>直连或 Cloudflare Relay"]
        SUB["用户 HTTPS 聚合片源<br/>Doki / Kazumi / Animeko / MacCMS"]
        SYNC["SyncServer v4 (可选)<br/>Python 3 + SQLite WAL"]
    end

    TV & IOS & MAC --> AppCore
    TV & IOS & MAC --> UI
    TV & IOS & MAC --> VE
    AppCore --> Core & AI & Play & DM
    Core --> BGM & TMDB & SUB & SYNC
```

### 从源码编译运行

环境要求：**Xcode `27.3+`**（含对应 iOS / tvOS 模拟器运行时）、**[XcodeGen](https://github.com/yonaskolb/XcodeGen) `2.43+`**、**Python 3**。

```sh
# 1. 克隆仓库并生成 Xcode 工程（请勿手改 project.pbxproj）
git clone https://github.com/Yaronluo/Doki.git
cd Doki
xcodegen generate --spec project.yml

# 2. 用 Xcode 打开运行，或使用命令行限核脚本（默认 4 核，高配可传 DOKI_BUILD_JOBS=8）
open Doki.xcodeproj
scripts/mac-lane.sh install-personal --launch   # 编译优化版并安装到 ~/Applications/Doki.app
swift test --package-path Packages/DokiCore -j 4
```

<details>
<summary><b>真机签名配置、仓库目录结构与开发文档入口</b></summary>

#### 真机签名配置（可选）

模拟器与本机 Mac `Debug`/`Personal` 无需签名配置即可直接编译；如需安装至实体 iPhone / Apple TV 或打包 `Release`：

```sh
cp Config/Signing.local.example.xcconfig .local/Signing.xcconfig
chmod 600 .local/Signing.xcconfig
# 将 .local/Signing.xcconfig 中的 YOUR_APPLE_TEAM_ID 替换为你的 Apple Developer Team ID
```

#### 仓库目录结构

| 目录 | 职责说明 |
|---|---|
| `App/tvOS` + `App/TopShelf` | Apple TV 客户端与 TopShelf 扩展 |
| `App/iOS` + `App/Widget` | iPhone 客户端、桌面/锁屏 Widget 与灵动岛 |
| `App/macOS` | Apple Silicon Mac 桌面客户端与菜单栏助手 |
| `App/AppleShared` | iOS/macOS 共享适配层（AI 看板娘组件、Metal 着色器、动态取色、`WKWebView` 嗅探、含弹幕截图、外挂字幕） |
| `Packages/DokiCore` | 领域模型、Bangumi/TMDB/弹弹play 客户端、片源规则解析与 SQLite WAL 持久化 |
| `Packages/DokiAppCore` | 跨端应用与播放器状态机（零 SwiftUI/UIKit/AppKit 依赖） |
| `Packages/DokiAI` | 多主流 LLM 协议客户端、SSE 流解析、Markdown 解析器与寻源/翻译工具 |
| `Packages/DokiPlayback` | 播放会话状态机、片头片尾调度、HLS 去广告与本机回环媒体代理 |
| `Packages/DokiDanmaku` | 弹幕规范化、来源分桶偏移、碰撞轨道调度与媒体时钟平滑 |
| `Packages/DokiUI` | 跨端共享视觉组件、动态溶色与加载动效底座 |
| `Packages/DokiVideoEnhance` | 原生 FP16 Metal 实时画质增强、ArtCNN 分块超分与 HDR 管线 |
| `SyncServer/` | 可选零依赖 Python 3 + SQLite WAL 跨端同步服务端（`/v2/sync`，含 AI 分层同步） |
| `scripts/cloudflare/` | 可选 Cloudflare Worker 中继代签与边缘 SWR 缓存脚本 |
| `Sources/OnlineRules/` | 片源聚合订阅格式规范文档（仓库零内置真实片源规则） |
| `docs/` | 统一项目规范、构建配置手册与实时交付状态 |

#### 更多开发文档

- **[贡献与协作开发指南](CONTRIBUTING.md)**（新协作者与 AI 工具必读）：环境搭建、TMDB/弹弹play/Relay 配置、可选服务端部署、开发红线与 PR 验收
- [开发与构建配置](docs/SETUP.md)：工具链安装、真机签名、限核构建、三端测试通道与 Cloudflare Relay 配置
- [统一项目规范](docs/PROJECT_SPEC.md)：产品范围、三端架构边界、Apple 原生 UI 契约、播放与同步协议
- [当前状态摘要](docs/handoff/CURRENT_STATE.md)：三端实时交付进度、验证基线与当前已知缺口
- [工程协作约束](AGENTS.md)：面向贡献者与 AI 编码工具的统一工程规范与验收纪律
- [文档索引与历史归档](docs/README.md)：全部活跃文档与只读历史归档索引

</details>

---

## 致谢与免责声明

### 数据源与开源致谢

Doki 站在众多优秀开源项目与二次元社区基础设施的肩膀上，详细许可与归属请参阅 [NOTICE.md](NOTICE.md)：

- **[Bangumi 番组计划](https://bgm.tv)** & **[bangumi/Archive](https://github.com/bangumi/Archive)**：动画条目、分集、社区评分、收藏与归档数据基准
- **[TMDB](https://www.themoviedb.org)**：高质量剧照、无字海报、厂牌 Wordmark 与中文元信息（*This product uses the TMDB API but is not endorsed or certified by TMDB.*）
- **[弹弹play](https://www.dandanplay.com)**：开放弹幕网络与作品剧集匹配服务
- **[bangumi-data](https://github.com/bangumi-data/bangumi-data)** & **[bgmlist](https://bgmlist.com)**：放送时刻表与多语言搜索别名种子（CC BY 4.0）
- **[TheIntroDB](https://theintrodb.org)**、**[AniSkip](https://aniskip.com)** & **[ARM](https://arm.haglund.dev)**：社区片头/片尾跳过时间点与条目映射接口
- **[ArtCNN](https://github.com/Artoriuz/ArtCNN)** & **[Anime4K](https://github.com/bloc97/Anime4K)**：实时二次元超分权重与着色器架构灵感（MIT）
- **[SwiftSoup](https://github.com/scinfu/SwiftSoup)**：纯 Swift HTML/CSS 解析引擎（MIT）
- **[Kazumi](https://github.com/Predidit/Kazumi)** & **[Animeko](https://github.com/open-ani/animeko)**：社区订阅规则格式兼容与跨端追番生态启发（未引入上游代码）

### 开源协议、安全与免责声明

- 本项目源代码基于 [MIT License](LICENSE) 开源；第三方组件与外部数据源的归属及许可条款详见 [NOTICE.md](NOTICE.md)；安全漏洞请按 [SECURITY.md](SECURITY.md) 私下反馈。
- Doki 是一款纯客户端软件，**不托管、不提供、不分发任何音视频内容**，主仓库与开源源码**零内置真实片源站点规则**，亦不提供 BT/PT、磁力下载、做种或服务端转码功能。
- 用户自行添加的任何外部片源订阅链接、API 凭据与解析内容均由用户本人负责，请严格遵守所在地区法律法规及版权方服务条款，支持正版动画作品。
- 截图中展示的动画海报、剧照及标题商标版权均归各自版权方与制作委员会所有，仅用于开源客户端界面演示；Apple / Apple TV / iPhone / macOS 等商标归 Apple Inc. 所有，本项目与 Apple、Bangumi、TMDB、弹弹play 无官方隶属关系。
- 本项目仅供学习交流 Apple 原生多端开发与合法个人使用。
