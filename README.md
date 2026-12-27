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
  <a href="#必看如何解锁完整功能与最佳体验">完整体验配置</a> ·
  <a href="#小白零门槛复制给任意-ai-手把手带你配好">小白 AI 配置</a> ·
  <a href="#开箱缺失版-vs-完整配置版对照">两版本对照</a> ·
  <a href="#界面预览">界面预览</a> ·
  <a href="#特色功能一览">特色功能</a> ·
  <a href="#三端专属体验">三端体验</a> ·
  <a href="#常见问题faq">常见问题</a> ·
  <a href="#参与开源共建与源码构建">参与开发</a> ·
  <a href="#致谢与免责声明">致谢与声明</a>
</p>

</div>

---

打开 **Doki**，就像推开一间专属于你的私人动画放映厅——三端均基于 Apple **Liquid Glass** 与 **Metal** 从零原生打造，**不需要 NAS、不需要电脑常驻后台**，让你在 **iPhone**、**Apple Silicon Mac** 与 **Apple TV 4K** 上畅享高清无字剧照、动态氛围溶色、**Bangumi** 追番管理、高帧率 **弹弹play 弹幕**、**ArtCNN 2× 实时画质超分**，以及覆盖三端的 **AI 看板娘与聚合搜索**。

---

## 必看：如何解锁完整功能与最佳体验

> [!IMPORTANT]
> **请先完成下方配置再开始使用！**
> Doki 是一款干净纯粹的开源纯客户端，**主仓源码零内置真实片源站点规则，公开版本也零内置第三方 API 密钥、默认账号或公共云端服务器**（注：**GitHub Releases 预编译安装包**已默认预置公开维护的 [doki-sources](https://github.com/Yaronluo/doki-sources) 聚合订阅链接，下载打开即可刷新在线片源，也可随时删除；**源码自行编译**则需手动添加一次）。
> **只有完成下方列出的全部配置步骤，你才能体验到 Doki 的完整功能，获得下文截图所展示的最佳影院使用体验；如果直接开箱不配置，你只能体验到缺失高清无字剧照、实时弹幕、追番同步、AI 看板娘与跨端接力等核心能力（源码自编译还无在线片源）的功能残缺版本。**

### 为什么要你自己配置，而不是软件直接全部内置？

- **为什么不把真实片源写死在源码里？** — 保持开源主仓干净合规，不托管、不绑定任何第三方视频站点；同时把片源拆分到独立的外部聚合订阅（如 [doki-sources](https://github.com/Yaronluo/doki-sources)）后，站点失效时只需在 App 内点一次「刷新」即可热更新，不用重新编译或重装软件。为方便普通用户，**GitHub Releases 预编译包**已默认预置公开订阅链接（可随时移除或替换）。
- **为什么不内置 TMDB / 弹弹play / AI 密钥与公共中继？** — 这些上游服务的免费接口额度与 Cloudflare Relay 流量均按个人账号严格限流，AI 大模型 API 更是按 Token 实时计费。一旦把作者个人密钥打进公开包或开源仓库，很快会被爬刷耗尽甚至封禁，导致所有人都无法正常使用。
- **为什么不内置公共账号或官方云同步服务器？** — 你的 Bangumi 追番记录、AI 对话记忆与个人 API Key 均属于隐私数据；Doki 不设任何官方中转服务器，所有凭据只保存在你自己的 Apple 系统钥匙串中，跨端同步（`SyncServer`）也完全由你自己掌控。

### 小白零门槛：复制给任意 AI，手把手带你配好

**不会代码、看不懂英文页面、不想自己研究步骤？完全没关系！**
下面这段提示词已经把所有网址、App 菜单位置和防踩坑要点都写进去了。你只需要：

1. 点击下方代码块右上角的 **Copy（复制）** 按钮
2. 打开你平时用的**任意 AI**（手机或电脑上的 **DeepSeek / 豆包 / ChatGPT / Kimi / Claude** 都行，完全不需要装任何编程工具）
3. 直接粘贴发给它——AI 会像 1 对 1 客服一样，**一次只教 1 小步、全程说人话**，遇到页面看不懂或报错直接截图发给它，5 分钟带你全部配齐！

```text
你好！我是纯新手，刚装了苹果追番软件 Doki，想在你的带领下把完整功能配齐（全部零代码，只在网页注册免费账号并把密钥填进 App）。

请你严格遵守以下带教规则：
1. 全程说大白话，不要讲命令行、代码或程序员术语，除非我主动问多设备同步。
2. 一次只教 1 个小步骤！不要一口气发长篇大论。每一步讲清「打开哪个网址 → 点哪里 → 复制哪一串 → 粘到 Doki 的哪个菜单」，然后等我回复「好了」或发截图/报错，再教下一步。
3. 安全第一：提醒我绝对不要把真实的密码、Token 或 API Key 发到聊天框里，我自己复制直接贴进 Doki 即可。

以下是 Doki 的准确配置信息（直接按这个教我，不用猜菜单名）：
- 三端设置菜单对应位置：
  · iPhone：片源在「设置 → 片源与播放策略」；TMDB 和弹弹play 在「设置 → 服务与凭据」；Bangumi 在「设置 → Bangumi」；AI 在「设置 → 看板娘」。
  · Mac：片源在「设置 → 片源与播放策略」；TMDB 和弹弹play 在「设置 → 服务」；Bangumi 在「设置 → 账号」；AI 在「设置 → 看板娘」。
  · Apple TV：片源在「设置 → 播放源」；TMDB 和弹弹play 在「设置 → 服务与连接」；Bangumi 在「设置 → Bangumi 账号」；AI 在「设置 → 看板娘」（支持用手机扫码一键推密钥，不用遥控器打字）。
- 第 1 步（在线看番片源）：如果我是直接下载的 GitHub Releases 安装包，已经自带公开片源，点一次刷新就行；如果里面是空的，教我点「添加聚合订阅链接」，粘贴 https://cdn.jsdelivr.net/gh/Yaronluo/doki-sources@main/doki-sources.json（连不上时换 https://raw.githubusercontent.com/Yaronluo/doki-sources/main/doki-sources.json），点「获取并预览」确认即可。
- 第 2 步（高清无字剧照 & 透明 Logo，免费）：带我去 https://www.themoviedb.org 注册/登录 → 点头像进「设置 → API」免费申请开发者权限（用途填个人非商用整理番剧）→ 重点提醒我复制以 eyJ 开头的长串「API Read Access Token」（不是短的 API Key！）→ 粘贴到 Doki 的「TMDB 图片增强」里保存并点「测试连接」。
- 第 3 步（高帧率实时弹幕，免费）：带我去 https://doc.dandanplay.com/open/ 免费申请个人的 AppId 和 AppSecret → 填到 Doki 的「弹弹play 弹幕」里保存并点「测试连接」。
- 第 4 步（追番记录与评分同步，免费）：教我在 Doki 里直接用 Bangumi 邮箱验证码登录（没账号就先去 https://bgm.tv 免费注册）。
- 第 5 步（AI 看板娘 + AI 搜梗 + 日文翻译）：帮我按预算选一个最省心的模型（如 DeepSeek 充几块钱能用很久，或我手头已有的 OpenAI / Claude / Gemini / 本地 Ollama），教我去对应官网生成 API Key 填进 Doki 的「看板娘」设置里并测试。

现在请先用轻松友好的语气跟我打个招呼，只问我两个问题再开始第一步：
1. 你是在 iPhone、Mac 还是 Apple TV 上用 Doki？
2. 你是直接下载的安装包，还是自己编译的？想一步到位全配齐，还是先配最核心的「看番 + 高清图 + 弹幕」？
```

> **安全提醒**：跟聊天 AI 对话时，**永远不要把你的真实账号密码、API Key 或 Token 直接发到聊天框里**；只在网页里复制后直接粘贴进 Doki App 即可（Doki 会安全保存在你自己的 Apple 系统钥匙串中）。

<details>
<summary><b>进阶全自动：如果你在用本地 AI 编程工具（Claude Code / Codex / Antigravity / Cursor / Gemini CLI），点此展开一键全自动部署与打包提示词</b></summary>

如果你熟悉开发工具，想让 AI **直接接管本地终端**，自动帮你部署免费 **Cloudflare Worker Relay**（多设备免手填 + 加速）、可选部署 **`SyncServer` v4** 跨端同步，并把你的私人配置直接编译进本机 Mac App（或准备好 Xcode 一键装到 iPhone / Apple TV）：

1. 在电脑终端运行 `git clone https://github.com/Yaronluo/Doki.git`
2. 用 **Claude Code / Codex / Antigravity / Cursor / Gemini CLI** 打开仓库目录，复制下方提示词直接发送：

```text
请先阅读本仓库的 README.md、CONTRIBUTING.md、docs/SETUP.md、docs/build-config.example.json 和 SyncServer/README.md，作为我的自动化部署与配置助手，帮我把 Doki 满血私享版全自动配好。

先问我 3 个简短问题，再按我的选择执行：
1. 我要在哪些设备上用（Apple Silicon Mac / iPhone / Apple TV）？
2. 是否需要你帮我部署免费的 Cloudflare Worker Relay（统一代签 TMDB + 弹弹play 并缓存加速）以及可选的 SyncServer v4（三端进度与 AI 同步）？
3. 我已经有哪些现成凭据（TMDB / 弹弹play / Cloudflare / VPS / AI API Key），哪些需要你先给我链接一步步申请？

硬性安全与执行要求：
- 需要网页注册或生成密钥的步骤，先给我直达链接和最简指引，由我本地填入后再继续。
- 所有私钥/凭据只能写入 git 忽略且权限 0600 的本地文件（.env、.local/doki-relay.json、.local/build-config.json、.local/Signing.xcconfig），严禁在终端日志或对话中回显明文密钥，也严禁提交到 git。
- 复用仓库内置脚本完成部署与打包：scripts/cloudflare/deploy-relay.py、scripts/cloudflare/upload-relay-secrets.py --check、xcodegen generate --spec project.yml、scripts/mac-lane.sh install-personal --launch 等，并逐项校验连通性。
```

</details>

---

如果你想自己对照步骤手动配置，按下方顺序只需约 **3–5 分钟** 即可一次配齐（所有密钥与账号令牌均只保存在设备系统钥匙串，完全由你自己掌控）：

### 第 1 步（核心必配 · Release 包已预置）· 添加在线片源订阅 → 解锁在线追番播放

- **如果你下载的是 GitHub Releases 预编译包**：安装包已默认预置公开维护的 **[Yaronluo/doki-sources](https://github.com/Yaronluo/doki-sources)** 聚合订阅链接（仅预置订阅链接，不含硬编码站点代码，可随时在设置里停用或删除），直接刷新即可使用，**可跳过此步**。
- **如果你是自行克隆源码编译（或想添加更多片源）**：
  1. 打开 Doki → **设置 → 片源与播放策略**（Apple TV 为 **播放源**）→ **添加聚合订阅链接**
  2. 复制下方任意一条链接粘贴，点击 **「获取并预览」** 确认即可全站起播：

```text
# 国内加速（jsDelivr，推荐）
https://cdn.jsdelivr.net/gh/Yaronluo/doki-sources@main/doki-sources.json

# GitHub Raw 原链（备选）
https://raw.githubusercontent.com/Yaronluo/doki-sources/main/doki-sources.json
```

> **提示**：iPhone / Mac 也可在 [doki-sources 仓库页](https://github.com/Yaronluo/doki-sources) 通过 `doki://subscribe` 链接一键唤起预览；除官方聚合外，Doki 同样原生兼容社区 **Kazumi 规则仓（`index.json`）**、**Animeko 聚合包**与 **苹果 CMS JSON**，详见 [片源订阅规范](Sources/OnlineRules/README.md)。

### 第 2 步（核心必配）· 配置 TMDB API Token → 解锁 4K 无字剧照、透明 Logo 与动态溶色

1. 前往 [TMDB](https://www.themoviedb.org) 免费注册并进入 **设置 → API**，申请免费开发者权限，复制 **API Read Access Token**（以 `eyJ...` 开头的 v4 Bearer Token）。
2. 打开 Doki → **设置 → 服务与凭据**（Mac 为 **服务**，Apple TV 为 **服务与连接**）→ **TMDB 图片增强**，粘贴保存并可点击「测试连接」验证。

### 第 3 步（核心必配）· 配置弹弹play 凭据 → 解锁高帧率实时弹幕与高能曲线

1. 前往 [弹弹play 开放平台](https://doc.dandanplay.com/open/) 免费申请个人使用的 `AppId` 与 `AppSecret`。
2. 在同一设置页（**服务与凭据 / 服务 / 服务与连接**）的 **弹弹play 弹幕** 区域填入并保存即可自动匹配全站剧集弹幕。

> **多设备省心方案（可选）**：如果你有多台 Apple 设备，或希望获得更快的边缘缓存加速，可花 5 分钟免费部署仓库自带的 **Cloudflare Worker Relay**（Workers 免费版每日 10 万次请求，详见 [CONTRIBUTING §3](CONTRIBUTING.md#3-tmdb-与弹弹play-配置直连--自建-cloudflare-relay) 与 [Relay 配置模板](docs/build-config.example.json)），统一代签 TMDB + 弹弹play 并加速 Bangumi，无需每台设备反复手填密钥。

### 第 4 步（强烈推荐）· 登录 Bangumi 账号 → 解锁追番台账、评分与厂牌巡礼

- 打开 Doki → **设置 → Bangumi**（Mac 为 **账号**，Apple TV 为 **Bangumi 账号**），使用原生邮箱验证码或个人令牌登录。
- 登录后立即同步你的在看 / 想看 / 看过、分集已看进度、半星评分与短评，并在 20 家动画厂牌殿堂实时统计你的个人巡礼打卡进度（详见 [SETUP §3](docs/SETUP.md#3-服务凭据与账号)）。

### 第 5 步（强烈推荐）· 配置 AI API Key → 解锁三端 AI 看板娘、AI 聚合搜索与日文翻译

- 打开 Doki → **设置 → 看板娘**（Apple TV 支持用手机扫码一键推送 API Key，告别遥控器输入），填入你自己的 **DeepSeek / OpenAI / Claude / Gemini / OpenAI 兼容网关 / 本地 Ollama** 密钥。
- 配置后立即解锁：iPhone & Mac **完整 AI 看板娘**（随时唤出聊番推番、角色契约、双角色茶话会、播放器截帧陪看与微吐槽）、Apple TV **客厅 AI 导览与微吐槽**、三端 **AI 聚合搜索**（外号、梗、圣地巡礼、主题曲、名台词都能联想直达），以及**全站日文简介与整季分集名一键翻译**。

### 第 6 步（多设备进阶推荐）· 部署 `SyncServer` v4 → 解锁三端秒级跨端接力与 AI 同步

- 如果你同时使用多台 Apple 设备（iPhone / Mac / Apple TV），可部署零外部依赖的 Python 3 + SQLite 轻量同步服务 **`SyncServer` v4**（推荐 VPS + Cloudflare Tunnel，详见 [SyncServer 部署手册](SyncServer/README.md)）。
- 开启后在 **设置 → 同步中心**（Mac 为 **同步**）填入地址与设备令牌，即可毫秒同步精确播放秒数、观看历史、片源订阅、弹幕偏移与屏蔽词，以及 **AI 偏好、契约人设、长期羁绊记忆、日文译文缓存、主对话时间线**（还可按需单独开启 API Key 跨端同步，默认关闭）。

---

### 开箱缺失版 vs 完整配置版对照

下面的对照表直观列出**「不配置直接用（开箱缺失版）」**与**「完成上述配置（完整体验版）」**的全部差异——如果你发现某些画面或按钮与截图不一致，通常就是对应配置尚未完成：

| 体验维度 | 开箱默认版（未配置 / 功能缺失） | 完整配置版（完成上述配置 / 最佳体验） | 对应配置 |
|---|---|---|---|
| **在线追番与播放** | ⚠️ **Release 预编译包**已预置公开 `doki-sources` 订阅链接，刷新即可播；**源码自行编译**则 ❌ 无法在线播放（仅能浏览资料或 Mac 本地视频） | ✅ **全站即点即播**（支持多订阅源自由扩展）、后台自动测速与保进度无缝换源、自动跳 OP/ED（防误跳彩蛋）、iPhone 离线缓存打包 | 第 1 步（片源订阅） |
| **画质观感、剧照与氛围溶色** | ⚠️ **视觉大幅降级**：仅显示 Bangumi 基础封面，缺少无字 4K 剧照、分集剧照、官方作品与厂牌透明 Logo，影院感与动态溶色不完整 | ✅ **完整影院级视觉**：TMDB 无字 4K 剧照、分集剧照、官方作品 & 20 家厂牌透明 Logo 与整页实时动态氛围溶色（即下方截图真实效果） | 第 2 步（TMDB / Relay） |
| **实时弹幕与高能曲线** | ❌ **无任何弹幕**，无进度条弹幕高能曲线，无法导出含弹幕截图 | ✅ **弹弹play 高帧率弹幕**：自动匹配剧集、字幕防挡、来源开关与 `±300s` 偏移、刷屏折叠、简繁转换、关键词/正则屏蔽、高能曲线与含弹幕截图 | 第 3 步（弹弹play / Relay） |
| **追番管理与厂牌巡礼** | ⚠️ **仅游客浏览**：只能看公开榜单、搜索与放送表，无法记录/同步在看、看过、评分短评与厂牌打卡 | ✅ **完整个人追番台账**：双向同步 Bangumi 在看/想看/看过、分集进度、半星评分与短评，自动计算 20 家厂牌个人巡礼进度 | 第 4 步（Bangumi 登录） |
| **AI 看板娘、AI 搜梗与日文翻译** | ❌ **AI 功能全关**：无看板娘陪聊/推番/角色契约/茶话会/截帧陪看，仅支持关键词常规搜索，日文简介与分集名无 AI 翻译 | ✅ **三端 AI 全面解锁**：iPhone/Mac 完整看板娘与播放器截帧陪看、Apple TV 客厅 AI 导览与微吐槽、外号/梗/圣地巡礼 AI 聚合搜索、全站日文简介与分集一键翻译 | 第 5 步（AI API Key） |
| **跨设备无缝接力与 AI 同步** | ⚠️ **单机孤立**：iPhone、Mac、Apple TV 各自独立，换设备需手动找进度，片源、屏蔽词、AI 人设与对话无法互通 | ✅ **三端毫秒接力**：同步精确播放秒数、历史、片源订阅、弹幕屏蔽词、AI 偏好/契约人设/长期羁绊记忆/译文/主对话流与（可选）API Key | 第 6 步（SyncServer v4） |
| **实时超分（ArtCNN 2×）与原生界面** | ⚠️ 原生液态玻璃界面、放送日历与超分引擎可用（源码自编译无片源时仅可在 Mac 本地视频体验超分） | ✅ 在线番剧与本地视频全面启用 Apple Silicon **ArtCNN 2× 实时超分**、轻锐化、去色带、HDR 高光增强与实时分屏对比 | 第 1 步 + Apple Silicon |
| **封面与搜索响应速度** | ⚠️ 纯直连上游公开接口，部分网络环境下可能偶发图片加载偏慢或超时 | ✅ 搭配可选 **Cloudflare Relay** 边缘缓存与 Bangumi 归档加速，剧照与检索毫秒响应 | 可选 Cloudflare Relay |

### 使用前须知（支持设备、维护优先级与安装方式）

- **支持设备**：全系 **iPhone（`iOS 26.0+`）**、**Apple Silicon Mac（`macOS 26.0+`，M 系列芯片）**、**Apple TV（`tvOS 26.0+`）**；暂未适配 iPad 专属多栏布局、Intel Mac 与非 Retina 屏。
- **维护优先级：`iPhone > Mac >> Apple TV`** — **iPhone 端**与 **Mac 端**是当前主力开发方向，Bug 较少、体验稳定；**Apple TV（tvOS）端**不是现阶段主力方向，当前 Bug 可能较多，后续仍会慢慢修复——如果你急需稳定使用 TV 端，欢迎自行拉取源码修复或提交 PR。
- **安装方式** — **目前只有 Mac 端可以直接安装即用**；**iPhone 端与 Apple TV 端**暂未上架 App Store，需要自行通过 Xcode 编译安装或使用侧载工具自签安装。
- **三端 AI 覆盖说明** — **iPhone 端与 Mac 端已实现 100% 对等的完整 AI 看板娘套件**；**Apple TV 端**提供面向遥控器优化的**客厅 10-foot AI 套件**（扫码推密钥、AI 联想搜索、日文资料翻译、播放器微吐槽与 Info 面板「AI 导览」）。

---

## 界面预览

> 全部截图均取自**完成完整配置后的真实联网数据**（Bangumi + TMDB + 弹弹play + AI），支持随 GitHub 浅色 / 深色主题自动切换。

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

- **一部番，一种专属氛围色**：自动从剧照与海报提取色彩，让整页柔和晕染出贴合作品气质的渐变画布，浅色明亮通透、深色深邃高级（还支持纯黑 OLED 模式）。
- **无字高清剧照 + 官方透明 Logo**：将 **Bangumi** 的权威评分、口碑短评与 **TMDB** 的高清无字封面、分集剧照和作品透明 Logo 融为一体，每一屏都干净耐看。
- **细腻克制的原生动效**：原生适配 Apple **Liquid Glass 液态玻璃**、卡片缩放转场与独创的圆角微晶格加载动效，并且完整支持系统「减少动态效果」与「降低透明度」。

### 2. 不止能看番，还能「逛」动画世界

- **20 家精选动画厂牌殿堂**：为京都动画、ufotable、MAPPA、BONES、MADHOUSE 等经典动画工作室打造专属展厅——官方透明 Logo、镇社代表作、社史档案、创作基因标签，以及实时计算的**个人巡礼打卡进度**。
- **搜一次，找全所有关联**：统一搜索同时覆盖 **番剧 / 厂牌 / 声优 / 导演与制作人员 / 角色**；点进喜欢的声优或监督，沿着「影人编年史」按年份一路补完 TA 的全部作品。
- **告别枯燥表格的放送日历**：三端各自重做放送页——Apple TV 是 **4K 客厅放映大厅**，iPhone 配有单手拨转的 **扇形日期转盘与发光时间轴**，Mac 配有鼠标滑过就能实时预览的 **24 小时放送光轨与一周排片矩阵**。

### 3. 覆盖三端的 AI 看板娘、聚合搜索与陪看伴侣

- **随时唤出，自带页面上下文（iPhone & Mac 100% 对等）**：iPhone 顶栏轻点玻璃头像球拉出全屏磨砂聊天舞台，Mac 支持侧栏主视图与随页右侧 `.inspector` 抽屉（支持粘贴/拖放图片）；采用 **Muse 式全局单一主时间线**，支持原地轻搜索与软切新话题，她直接知道你正在看哪部作品或厂牌。
- **推番、排补番顺序、融合档案卡直达**：结合你的 Bangumi 全量追番台账精准挑番与算交集，梳理「本篇 → 续作 → 剧场版」入坑路线；推荐的番剧、声优与厂牌以精美实图档案卡呈递，点一下直达详情页。
- **角色契约、长期羁绊与双角色茶话会**：内置贴心的「Doki 酱」，也可与任意喜欢的动画角色签下「契约」、上传自定义头像并沉淀长期羁绊记忆，甚至同时邀请两位角色开启**茶话会**聊剧情。
- **播放器截帧陪看、微吐槽 & Apple TV 客厅 AI**：看番遇到名场面或伏笔，在播放器里一键截帧发给看板娘一起聊，或开启轻盈的实时微吐槽气泡；Apple TV 支持手机扫码一键推送 API Key，提供 Info 面板第 4 Tab **「AI 导览」**与微吐槽。
- **AI 聚合搜索 & 全站日文一键翻译**：开启搜索栏 AI 玻璃球，输入**外号、剧情描述、圣地巡礼地名、主题曲、名台词或梗**即可联想并经 Bangumi 实名核验直达条目；详情页与分集列表支持一键翻译日文简介与整季标题。支持 DeepSeek / OpenAI / Claude / Gemini / 兼容网关 / 本地 Ollama，API Key 仅存系统钥匙串。

### 4. 影院级沉浸播放、高帧率弹幕与老番超分

- **顺手稳定的播放体验**：支持自动跳过片头/片尾（智能识别片尾彩蛋不误跳）、播中后台自动测速与**保进度无缝换源**、倍速与长按加速、A-B 循环、逐帧步进、外挂 `.srt/.vtt` 字幕、实时帧率防定格自愈与系统隔空播放（AirPlay）。
- **丝滑不遮挡的弹弹play 弹幕**：自动匹配对应剧集弹幕库，高帧率流畅渲染且智能避开底部字幕区；支持逐来源开关、微调时间偏移（`±300s`）、刷屏重复折叠、简繁转换以及关键词/正则屏蔽（专注安静观影，全端不提供发弹幕功能）。
- **老番也能看清每一帧**：依托 Apple 芯片 GPU 硬件加速，播放时可实时开启**二次元 2× 超分辨率（ArtCNN）**、轻锐化、去色带与 HDR 高光增强，让 720P/1080P 老番画面瞬间清晰通透，还支持分屏实时对比前后效果。

### 5. 零后台即开即用，三端也能无缝接力

- **日常零负担**：不需要 NAS，不需要在家挂电脑，配好片源与凭据即可独立运行；绑定 **Bangumi** 同步追番与评分，不想登录也能游客浏览。
- **自由开放的片源订阅**：主仓零内置片源，支持添加公开 HTTPS 聚合订阅链接，广泛兼容 **Doki 目录**、**Kazumi 规则**、**Animeko 聚合包**与 **苹果 CMS**，遇到不支持格式自动宽容跳过；也支持 `doki://subscribe` 一键预览确认导入。
- **三端进度与 AI 分层同步（可选）**：可选自建零依赖 `SyncServer` v4，让 Apple TV、iPhone 和 Mac 毫秒同步精确播放秒数、历史记录、片源订阅、弹幕屏蔽词，以及 **AI 偏好、契约人设、长期羁绊记忆、日文译文、主对话时间线与（默认关闭的可选）API Key**。

---

## 三端专属体验

Doki 从不「一套界面硬套三个平台」，而是为掌心、书桌和客厅分别打磨最舒服的原生交互：

| 设备 | 当前状态与安装方式 | 最适合的场景 | 专属贴心设计 |
|---|---|---|---|
| **iPhone** (`iOS 26.0+`) | **第一主力** · Bug 较少<br/>需自行侧载 / Xcode 自签安装 | 通勤、睡前、随手追更 | 4+1 液态玻璃底部导航与独立悬浮搜索球；**单手扇形日期转盘**；横屏深色液态玻璃播放器（进度条融合**弹幕高能曲线**、滑动调光/音量/快进、长按 2×、液态玻璃 AI 陪看抽屉）；**完整 AI 看板娘 + AI 聚合搜索**；**离线缓存连弹幕一起打包**；桌面/锁屏小组件、灵动岛、开播提醒与含弹幕截图 |
| **Apple Silicon Mac** (`macOS 26.0+`) | **主力方向** · Bug 较少<br/>**直接安装即可使用** | 边工作边追番 / 桌面影音 | 原生分栏导航 + `Space` 空格键快速预览；**24h 广播导播台**与一周排片矩；**100% 对等 AI 看板娘套件**（侧栏主视图 + 随页 `.inspector` 抽屉 + 播放器 4-Tab AI 陪看/超分截帧 + 拖放传图 + AI 聚合搜索）；**置顶悬浮带弹幕小窗**；菜单栏常驻今晚新番助手；**拖进本地视频直接挂弹幕**；Spotlight 全局搜番与完整键盘快捷键 |
| **Apple TV** (`tvOS 26.0+`) | **非主力维护** · Bug 可能较多（慢慢修，欢迎自提 PR）<br/>需自行侧载 / Xcode 自签安装 | 窝在沙发看 4K 大屏 | 极简透色侧栏与顺滑遥控器焦点流；**4K 放映大厅**按 Play 键直播；原生播放器传输栏菜单 + 方向下键呼出「章节 / 本集 / 选集 / **AI 导览**」；**客厅 10-foot AI 套件**（手机扫码一键推 API Key、AI 联想搜索、日文资料翻译与微吐槽）；主屏 TopShelf 续播直达；支持 HLG 高光增强 |

---

## 常见问题（FAQ）

<details open>
<summary><b>展开 / 收起常见问题解答</b></summary>

- **为什么刚装好打开后画面和截图不一样，或者源码编译后不能在线看番？**
  **GitHub Releases 预编译包**已默认预置公开维护的 [doki-sources](https://github.com/Yaronluo/doki-sources) 聚合订阅链接（可随时停用或删除），但出于接口限流、费用与隐私考虑，**不内置任何第三方 TMDB / 弹弹play / AI 密钥或公共同步服务器**；而**自行克隆源码编译**则连默认订阅链接也不预置。请按页面最顶部的 **[完整体验配置](#必看如何解锁完整功能与最佳体验)** 补齐配置即可获得与截图完全一致的完整体验；差异对照见上方 **[开箱缺失版 vs 完整配置版对照](#开箱缺失版-vs-完整配置版对照)**。
- **不填任何密钥或账号也能用吗？**
  可以打开，但只能体验**功能缺失版**：仅支持游客浏览 Bangumi 公开榜单、搜索与放送表（以及在 Mac 端拖放本地视频观看）。想要在线追番、看 4K 无字剧照、加载实时弹幕、同步追番进度或使用 AI 看板娘，请务必按顶部清单配齐对应项。
- **目前怎么安装到 Mac / iPhone / Apple TV？**
  **Mac 端可以直接安装（或源码编译）即用**；**iPhone 端与 Apple TV 端**目前未上架 App Store，需要自行使用侧载工具（自签）或通过 Xcode 填入个人 Apple Team ID 编译安装。
- **三个平台的稳定性和 AI 支持一样吗？**
  维护优先级为 **iPhone > Mac >> Apple TV**：iPhone 与 Mac 为主力方向、Bug 较少；Apple TV 端目前 Bug 可能较多且非主力方向，但会慢慢持续修复（急用欢迎拉源码自修或提 PR）。AI 能力方面，**iPhone 与 Mac 均已拥有 100% 对等的完整看板娘套件**，Apple TV 提供面向客厅遥控器优化的 10-foot AI 套件（扫码配密钥、AI 联想搜索、日文翻译、播放器 AI 导览与微吐槽）。
- **为什么要求 OS 26.0+，且暂不支持 iPad 专属分栏或 Intel Mac？**
  三端核心界面深度使用 OS 26 原生 Liquid Glass 材质与 Apple Silicon Metal 实时画质增强管线，为了保持纯粹流畅的体验暂不维护旧系统与 Intel 分支。
- **支持发弹幕、BT 磁力下载或连接 Emby / Jellyfin / NAS 吗？**
  暂不计划支持。Doki 定位是零后台的轻量原生追番客户端，全端专注纯净观影体验，不提供发送弹幕、BT/PT、做种或服务端转码功能。

</details>

---

## 参与开源共建与源码构建

欢迎开发者与使用 **AI 编程工具** 的开源协作者一起共建 Doki！如果你准备克隆源码、配置 TMDB / 弹弹play / Cloudflare Relay、自建可选服务端或提交 PR，请先阅读完整协作手册 **[CONTRIBUTING.md](CONTRIBUTING.md)**（含 AI 启动提示词、服务配置、架构红线与测试验收全流程）。

Doki 全仓使用 **Swift 6** 编写，开启严格并发检查（`SWIFT_STRICT_CONCURRENCY: complete`），通过 [`project.yml`](project.yml) + XcodeGen 声明式生成工程。三端共用 7 个平台中立的纯 Swift 核心包：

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

# 2. 用 Xcode 打开，选择 DokiMacApp / DokiiOS / DokiTV 直接运行
open Doki.xcodeproj
```

也可以直接使用仓库内置的命令行构建脚本（默认限制 4 核编译，对无风扇 MacBook Air 友好；高配 Mac 可传 `DOKI_BUILD_JOBS=8`）：

```sh
# Mac 快速仅编译 App（增量编译仅数秒）
scripts/mac-lane.sh build-app

# 一键编译优化版并安装到 ~/Applications/Doki.app
scripts/mac-lane.sh install-personal --launch

# 运行共享核心 Swift 包单元测试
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
- Doki 是一款纯客户端软件，**不托管、不提供、不分发任何音视频内容**，主仓库与官方构建产物**零内置真实片源站点规则**，亦不提供 BT/PT、磁力下载、做种或服务端转码功能。
- 用户自行添加的任何外部片源订阅链接、API 凭据与解析内容均由用户本人负责，请严格遵守所在地区法律法规及版权方服务条款，支持正版动画作品。
- 截图中展示的动画海报、剧照及标题商标版权均归各自版权方与制作委员会所有，仅用于开源客户端界面演示；Apple / Apple TV / iPhone / macOS 等商标归 Apple Inc. 所有，本项目与 Apple、Bangumi、TMDB、弹弹play 无官方隶属关系。
- 本项目仅供学习交流 Apple 原生多端开发与合法个人使用。
