<div align="center">

<img src="docs/assets/doki-icon.png" width="116" height="116" alt="Doki App Icon" />

# Doki

**把追番变成一场专属的 Apple 影院体验**

*为 Apple TV、iPhone 与 Apple Silicon Mac 量身打造的原生追番客户端*

<p>
  <b>简体中文</b> · <a href="README.en.md">English</a>
</p>

<p>
  <img src="https://img.shields.io/badge/Platform-tvOS%2026%2B%20%7C%20iOS%2026%2B%20%7C%20macOS%2026%2B-0A84FF?style=flat-square&logo=apple&logoColor=white" alt="Platforms" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Design-Liquid%20Glass%20%26%20Metal-AF52DE?style=flat-square" alt="Liquid Glass & Metal" />
  <img src="https://img.shields.io/badge/Sources-Zero%20Built--in%20Rules-34C759?style=flat-square" alt="Zero Built-in Rules" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-5856D6?style=flat-square" alt="MIT License" /></a>
</p>

<p>
  <a href="#界面预览">界面预览</a> ·
  <a href="#特色功能一览">特色功能</a> ·
  <a href="#三端专属体验">三端体验</a> ·
  <a href="#上手与服务配置">上手使用</a> ·
  <a href="#参与开源共建与源码构建">参与开发</a> ·
  <a href="#致谢与免责声明">致谢与声明</a>
</p>

</div>

---

打开 **Doki**，就像推开一间专属于你的私人动画放映厅。

每一部番剧都会随着高清剧照与海报自动晕染出独有的主题氛围色；从客厅里的 **Apple TV 4K**、随身携带的 **iPhone** 到书桌上的 **Mac**，三端都按各自最顺手的方式从零原生打造，完美融入 Apple **Liquid Glass** 液态玻璃质感。

**不需要 NAS、不需要电脑挂后台**——打开就能刷高分番剧、逛京都动画等厂牌殿堂、直连 **Bangumi** 管理追番与评分、看丝滑的 **弹弹play 弹幕**、开启 **实时画质超分**，iPhone 端还能随时唤出懂番的 **AI 看板娘** 陪你挑番、聊剧情、看新番。

> [!NOTE]
> **干净纯粹 · 零内置片源**：Doki 主仓库与开源源码**不包含任何真实在线视频站点规则**。你可以直接订阅独立维护的 [doki-sources](https://github.com/Yaronluo/doki-sources) 聚合仓库，或添加任意公开 HTTPS 聚合链接（兼容 Doki、Kazumi、Animeko 与苹果 CMS 格式），详见 [片源订阅指南](Sources/OnlineRules/README.md)。

### 使用前须知（平台优先级、安装方式与功能范围）

- **维护优先级：`iPhone > Mac >> Apple TV`** — **iPhone 端**与 **Mac 端**是当前主力开发方向，Bug 较少、体验相对稳定；**Apple TV（tvOS）端**不是现阶段主力方向，当前 Bug 可能较多，后续仍会慢慢修复——如果你急需稳定使用 TV 端，欢迎自行拉取源码修复或提交 PR。
- **安装方式** — **目前只有 Mac 端可以直接安装即用**；**iPhone 端与 Apple TV 端**暂未上架 App Store，需要自行通过 Xcode 编译安装或使用侧载工具自签安装。
- **AI 看板娘范围** — **AI 看板娘（Doki 酱）目前仅支持 iPhone 端**，Mac 端与 Apple TV 端暂未提供。

---

## 界面预览

> 全部截图均取自 **Bangumi + TMDB + 弹弹play** 真实联网数据，支持随 GitHub 浅色 / 深色主题自动切换。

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

### 3. 真正懂番的 AI 看板娘 & 陪看伴侣（目前仅支持 iPhone 端）

- **随时唤出，自带上下文**：从首页、放送、番剧详情或厂牌页右上角轻点图标即可拉出**全屏磨砂透底聊天舞台**，她直接知道你正在看哪部作品，无需手动报剧名。
- **推番、排补番顺序、卡片直达**：可结合你的 Bangumi 追番记录为你挑番，自动梳理「本篇 → 续作 → 剧场版」入坑路线；回复中的推荐番剧与厂牌以精美卡片呈递，点一下直接跳进详情页。
- **角色契约 & 双角色茶话会**：不仅内置贴心的「Doki 酱」，还可以与任意喜欢的动画角色签下「契约」、上传自定义头像，甚至同时邀请两位角色开启**茶话会**聊剧情。
- **边看边聊的播放器陪看**：看番遇到名场面或没看懂的伏笔？在播放器里直接一键截帧发给看板娘一起聊；支持自由接入你自己的 DeepSeek、OpenAI、Claude、Gemini、兼容网关或本地 Ollama，API Key 仅存于系统钥匙串。

### 4. 影院级沉浸播放、高帧率弹幕与老番超分

- **顺手省心的播放体验**：支持自动跳过片头/片尾（智能识别片尾彩蛋不误跳）、播中后台自动测速与**保留进度无缝换源**、倍速与长按加速、A-B 循环、逐帧步进、外挂 `.srt/.vtt` 字幕以及系统隔空播放（AirPlay）。
- **丝滑不遮挡的弹弹play 弹幕**：自动匹配对应剧集弹幕库，高帧率流畅渲染且智能避开底部字幕区；支持逐来源开关、微调时间偏移（`±300s`）、刷屏重复折叠、简繁转换以及关键词/正则屏蔽（专注安静观影，不提供发弹幕功能）。
- **老番也能看清每一帧**：依托 Apple 芯片 GPU 硬件加速，播放时可实时开启**二次元 2× 超分辨率（ArtCNN）**、轻锐化、去色带与 HDR 高光增强，让 720P/1080P 老番画面瞬间清晰通透，还支持分屏实时对比前后效果。

### 5. 零后台即开即用，三端也能无缝接力

- **日常零负担**：不需要 NAS，不需要在家挂电脑，装上就能直接用；绑定 **Bangumi** 即可同步你的在看、想看、看过、评分（支持半星）与短评，不想登录也能游客模式畅用。
- **自由开放的片源订阅**：软件本身零内置片源，支持在设置里添加公开 HTTPS 聚合订阅链接，广泛兼容 **Doki 目录**、**Kazumi 规则**、**Animeko 聚合包**与 **苹果 CMS**，遇到不支持的格式自动宽容跳过；也支持 `doki://subscribe` 一键预览确认导入。
- **三端进度无缝衔接（可选）**：同时拥有 Apple TV、iPhone 和 Mac？可选自建超轻量 `SyncServer`，让三端的精确播放秒数、历史记录、片源订阅与弹幕屏蔽词毫秒同步，在客厅看到一半，出门掏出手机接着看。

---

## 三端专属体验

Doki 从不「一套界面硬套三个平台」，而是为客厅、掌心和书桌分别打磨最舒服的交互：

| 设备 | 当前状态与安装方式 | 最适合的场景 | 专属贴心设计 |
|---|---|---|---|
| **iPhone** (`iOS 26.0+`) | **第一主力** · Bug 较少<br/>需自行侧载 / Xcode 自签安装 | 通勤、睡前、随手追更 | 4+1 液态玻璃底部导航与独立悬浮搜索球；**单手扇形日期转盘**；横屏深色液态玻璃播放器（进度条融合**弹幕高能曲线**、滑动调光/音量/快进、长按 2×）；**独占 AI 看板娘**；**离线缓存连弹幕一起打包**；桌面/锁屏小组件、灵动岛、开播提醒与含弹幕截图 |
| **Apple Silicon Mac** (`macOS 26.0+`) | **主力方向** · Bug 较少<br/>**直接安装即可使用** | 边工作边追番 / 桌面影音 | 原生分栏导航 + `Space` 空格键快速预览；**24h 广播导播台**与一周排片矩；**置顶悬浮带弹幕小窗**（多任务神技）；菜单栏常驻今晚新番助手；**拖进本地视频直接挂弹幕**；Spotlight 全局搜番与完整键盘快捷键 |
| **Apple TV** (`tvOS 26.0+`) | **非主力维护** · Bug 可能较多（慢慢修，欢迎自提 PR）<br/>需自行侧载 / Xcode 自签安装 | 窝在沙发看 4K 大屏 | 极简透色侧栏与顺滑遥控器焦点流；**4K 放映大厅**按 Play 键直播；原生播放器传输栏菜单 + 方向下键呼出「章节 / 本集 / 选集」；主屏 TopShelf 续播直达；支持 HLG 高光增强 |

---

## 上手与服务配置

### 支持的设备与系统

- **支持**：Apple TV（`tvOS 26.0+`）、全系 iPhone（`iOS 26.0+`）、Apple Silicon Mac（`macOS 26.0+`，M 系列芯片）
- **暂未适配**：iPad 专属多栏布局、Intel 芯片 Mac、非 Retina 屏

### 10 秒添加在线片源

Doki 主仓库本身不内置片源规则；我们提供了独立维护的公开聚合订阅仓库 **[Yaronluo/doki-sources](https://github.com/Yaronluo/doki-sources)**，规则更新后客户端直接刷新即可生效，无需重新安装 App：

1. 打开 Doki → **设置 → 播放源 → 片源订阅 → 添加聚合订阅链接**
2. 复制下方任意一条链接粘贴，点击**「获取并预览」**确认后即可立即使用：

```text
# 国内加速（jsDelivr，推荐）
https://cdn.jsdelivr.net/gh/Yaronluo/doki-sources@main/doki-sources.json

# GitHub Raw 原链（备选）
https://raw.githubusercontent.com/Yaronluo/doki-sources/main/doki-sources.json
```

> **提示**：iPhone / Mac 也可以在 [doki-sources 仓库页](https://github.com/Yaronluo/doki-sources) 直接使用 `doki://subscribe` 链接一键唤起预览；除了官方聚合链接外，Doki 同样兼容社区现成的 **Kazumi 规则仓（`index.json`）**、**Animeko 聚合包**与 **苹果 CMS JSON**。

### 按需开启各项服务（全部自主可控）

| 想用什么功能 | 怎么配置 | 说明文档 |
|---|---|---|
| **在线播放片源** | 添加上方 [doki-sources](https://github.com/Yaronluo/doki-sources) 链接或任意兼容的 HTTPS 聚合订阅链接 | [片源订阅规范](Sources/OnlineRules/README.md) |
| **追番同步 & 评分短评** | 打开即看公开榜单与资料；登录后同步 Bangumi 追番台账（支持邮箱验证码或个人令牌，存系统钥匙串） | [SETUP §3](docs/SETUP.md#3-服务凭据与账号) |
| **高清剧照 & 弹幕** | 在「设置 → 自定义凭据覆盖」填入自有 TMDB / 弹弹play 密钥，或部署个人 Cloudflare Relay 代签与边缘缓存 | [Relay 配置模板](docs/build-config.example.json) |
| **AI 看板娘（仅 iPhone 端）** | 在 iPhone 端「设置 → 看板娘」填入自有 API Key（支持 DeepSeek / OpenAI / Claude / Gemini / 本地 Ollama） | [功能规范](docs/PROJECT_SPEC.md) |
| **三端秒级同步（可选）** | 部署零外部依赖的 Python 3 + SQLite 轻量同步服务 `SyncServer`（推荐 VPS + Cloudflare Tunnel） | [SyncServer 部署手册](SyncServer/README.md) |

<details>
<summary><b>常见问题（FAQ）</b></summary>

- **装好打开后为什么搜不到在线播放源？**
  Doki 主仓与开源代码本身不内置任何视频站点规则。按上方「10 秒添加在线片源」在设置中添加 [doki-sources](https://github.com/Yaronluo/doki-sources) 或任意社区兼容链接（Kazumi / Animeko / 苹果 CMS）即可。
- **没有 Bangumi、TMDB 或弹弹play 账号/密钥也能用吗？**
  可以。Bangumi 公开榜单、搜索与放送表无需登录即可直接浏览；填写免费的 TMDB Token 与弹弹play 密钥（或自建 Cloudflare Relay）后即可解锁完整无字高清剧照、厂牌 Logo 与实时弹幕。
- **目前怎么安装到 Mac / iPhone / Apple TV？**
  **Mac 端可以直接安装（或源码编译）即用**；**iPhone 端与 Apple TV 端**目前未上架 App Store，需要自行使用侧载工具（自签）或通过 Xcode 填入个人 Apple Team ID 编译安装。
- **三个平台的稳定性和更新节奏一样吗？**
  不一样。当前开发优先级为 **iPhone > Mac >> Apple TV**：iPhone 端与 Mac 端为主力方向，Bug 较少；Apple TV 端目前 Bug 可能较多且不是主力方向，但会慢慢持续修复。如果你急需稳定使用 TV 端，欢迎直接拉取源码自行修复或提交 PR。另外，AI 看板娘目前仅在 iPhone 端提供。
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
| `App/AppleShared` | iOS/macOS 共享适配层（Metal 着色器、动态取色、`WKWebView` 嗅探、含弹幕截图、外挂字幕） |
| `Packages/DokiCore` | 领域模型、Bangumi/TMDB/弹弹play 客户端、片源规则解析与 SQLite WAL 持久化 |
| `Packages/DokiAppCore` | 跨端应用与播放器状态机（零 SwiftUI/UIKit/AppKit 依赖） |
| `Packages/DokiAI` | 多主流 LLM 协议客户端、SSE 流解析、Markdown 解析器与寻源/翻译工具 |
| `Packages/DokiPlayback` | 播放会话状态机、片头片尾调度、HLS 去广告与本机回环媒体代理 |
| `Packages/DokiDanmaku` | 弹幕规范化、来源分桶偏移、碰撞轨道调度与媒体时钟平滑 |
| `Packages/DokiUI` | 跨端共享视觉组件、动态溶色与加载动效底座 |
| `Packages/DokiVideoEnhance` | 原生 FP16 Metal 实时画质增强、ArtCNN 分块超分与 HDR 管线 |
| `SyncServer/` | 可选零依赖 Python 3 + SQLite WAL 跨端同步服务端（`/v2/sync`） |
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
